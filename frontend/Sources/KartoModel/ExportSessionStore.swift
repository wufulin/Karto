import KartoCore
import Combine
import Foundation

public enum ExportSessionPhase: Equatable, Sendable {
    case idle
    case running
    case failed(ExportFailureInfo)
    case completed
}

public enum SigningKeyModalStep: Equatable, Sendable {
    case choose
    case generateBackup
    case importExisting
}

/// `@MainActor` store coordinating the Export Page, inline Preflight, Mandatory Signing Key Modal (D-004),
/// and live Mac + Android build progress session (`P1.3` / `P1.5` / `P1.6`).
@MainActor
public final class ExportSessionStore: ObservableObject {
    // MARK: - Export Page Configuration
    @Published public var macSelected: Bool = true
    @Published public var androidSelected: Bool = true
    @Published public var iosSelected: Bool = false
    @Published public var macEngineOverride: MacEngineOption?
    @Published public var drawerExpanded: Bool = false
    @Published public var androidExportOnly: Bool = false
    @Published public var androidForceExternalRomfs: Bool = false
    @Published public var androidBundleTurnip: Bool = false
    @Published public var androidTurnipDriver: TurnipDriverInfo?
    @Published public var androidTurnipError: String?
    @Published public var iosExportOnly: Bool = false

    // MARK: - Inline Preflight State
    var preflightID = UUID()
    public var preflightBusy: Bool { preflightRunning || isFixingPreflight }

    @Published public var showPreflight: Bool = false {
        didSet {
            if !showPreflight {
                preflightID = UUID()
                preflightRunning = false
                isFixingPreflight = false
                activePreflightFixKind = nil
            }
        }
    }

    public func dismissPreflight() {
        guard !preflightBusy else { return }
        showPreflight = false
    }

    @Published public var preflightRunning: Bool = false
    @Published public var preflightPassed: Bool = false
    @Published public var preflightItems: [PreflightCheckItem] = []
    @Published public var isFixingPreflight: Bool = false
    @Published public var activePreflightFixKind: ToolchainFixKind?

    // MARK: - Signing Key Modal State (D-004)
    @Published public var showSigningKeyModal: Bool = false
    @Published public var signingModalStep: SigningKeyModalStep = .choose
    @Published public var selectedBackupLocationLabel: String?
    @Published public var selectedImportKeyURL: URL?
    @Published public var importBackupAcknowledged: Bool = false
    @Published public var signingModalBusy: Bool = false
    @Published public var signingModalError: String?

    // MARK: - Live Build Session State
    @Published public private(set) var phase: ExportSessionPhase = .idle
    @Published public internal(set) var activeGame: GameCatalogEntry?
    @Published public private(set) var activeRequest: ExportBuildRequest?
    @Published public private(set) var platformQueue: [PlatformTarget] = []
    @Published public private(set) var currentPlatform: PlatformTarget?
    @Published public private(set) var milestoneStates: [PlatformTarget: [ExportMilestoneKind: MilestoneRunState]] = [:]
    @Published public private(set) var artifactsByPlatform: [PlatformTarget: ExportPlatformArtifacts] = [:]
    @Published public private(set) var reusedSeedForAndroid: Bool = false
    @Published public private(set) var elapsedSeconds: Int = 0
    @Published public private(set) var transferSpeedMiBPerSec: Double?
    @Published public private(set) var logs: [String] = []
    @Published public var logExpanded: Bool = false

    let paths: KartoPaths
    let library: LibraryStore
    let engineStatus: EngineStatusStore
    let deviceStore: AndroidDeviceStore
    let appleDeviceStore: AppleDeviceStore
    let artworkStore: ArtworkStore?

    private var activeRunner: ExportPipelineRunner?
    private var buildTask: Task<Void, Never>?
    private var timerTask: Task<Void, Never>?
    private var sessionStartDate: Date?
    var lastToolchain: ResolvedToolchainPaths?
    private var activeMilestoneByPlatform: [PlatformTarget: ExportMilestoneKind] = [:]
    private var onNavigateToSession: (() -> Void)?
    private var onToast: ((String) -> Void)?

    public init(
        paths: KartoPaths,
        library: LibraryStore,
        engineStatus: EngineStatusStore,
        deviceStore: AndroidDeviceStore,
        appleDeviceStore: AppleDeviceStore? = nil,
        artworkStore: ArtworkStore? = nil
    ) {
        self.paths = paths
        self.library = library
        self.engineStatus = engineStatus
        self.deviceStore = deviceStore
        self.appleDeviceStore = appleDeviceStore ?? AppleDeviceStore(paths: paths)
        self.artworkStore = artworkStore
    }

    public func bindCallbacks(
        onNavigateToSession: @escaping () -> Void,
        onToast: @escaping (String) -> Void
    ) {
        self.onNavigateToSession = onNavigateToSession
        self.onToast = onToast
    }

    // MARK: - Export Page Helpers

    public func prepareForExport(game: GameCatalogEntry) {
        activeGame = game
        macEngineOverride = nil
        showPreflight = false
        preflightItems = []
        preflightPassed = false
        preflightRunning = false
        androidForceExternalRomfs = game.isLargeGameOver2GiB
    }

    public var selectedPlatforms: [PlatformTarget] {
        var list: [PlatformTarget] = []
        if macSelected { list.append(.macOS) }
        if androidSelected { list.append(.android) }
        if iosSelected { list.append(.iOS) }
        return list
    }

    public func effectiveMacEngine(for game: GameCatalogEntry) -> MacEngineOption {
        let available = EngineCatalog.availableMacEngines(for: game.titleID)
        if let override = macEngineOverride, available.contains(override) {
            return override
        }
        return EngineCatalog.defaultMacEngine(
            for: game.titleID,
            macSelected: macSelected,
            androidSelected: androidSelected
        )
    }

    public func drawerSummary(for game: GameCatalogEntry) -> String {
        var parts: [String] = []
        if macSelected {
            parts.append("Mac \(effectiveMacEngine(for: game).shortName)")
        }
        if androidSelected {
            if effectiveAndroidTurnipDriverURL != nil {
                parts.append(L("Android 通用引擎 + Turnip", "Android Universal Engine + Turnip"))
            } else {
                parts.append(L("Android 通用引擎", "Android Universal Engine"))
            }
        }
        if iosSelected {
            parts.append(L("iOS 26+ 共享壳", "iOS 26+ Shared Shell"))
        }
        if library.customAppIconURL(for: game) != nil {
            parts.append(L("自定义图标", "Custom Icon"))
        }
        return parts.isEmpty ? L("未选择平台", "No platforms selected") : parts.joined(separator: " · ")
    }

    public func customAppIconURL(for game: GameCatalogEntry) -> URL? {
        let live = library.entries.first(where: { $0.titleID == game.titleID }) ?? game
        return library.customAppIconURL(for: live)
    }

    @discardableResult
    public func setCustomAppIcon(for titleID: String, imageData: Data) -> String? {
        do {
            try library.setCustomAppIcon(for: titleID, imageData: imageData)
            if let updated = library.entries.first(where: { $0.titleID == titleID }) {
                activeGame = updated
            }
            onToast?(L("已指定独立应用图标（不影响游戏库封面）", "Custom app icon saved (library cover unchanged)"))
            return nil
        } catch {
            let msg = error.localizedDescription
            onToast?(msg)
            return msg
        }
    }

    public func clearCustomAppIcon(for titleID: String) {
        do {
            try library.clearCustomAppIcon(for: titleID)
            if let updated = library.entries.first(where: { $0.titleID == titleID }) {
                activeGame = updated
            }
            onToast?(L("已恢复默认游戏原生图标", "Restored default game icon"))
        } catch {
            onToast?(error.localizedDescription)
        }
    }

    public func togglePlatform(_ target: PlatformTarget) {
        guard !preflightBusy else { return }
        switch target {
        case .macOS: macSelected.toggle()
        case .android: androidSelected.toggle()
        case .iOS: iosSelected.toggle()
        case .windowsX64: return
        }
        macEngineOverride = nil
        showPreflight = false
    }

    public var isTurnipBlockedByTargetDevice: Bool {
        guard !androidExportOnly, let dev = deviceStore.activeDevice else { return false }
        return !dev.gpuVendor.supportsTurnip
    }

    public var effectiveAndroidTurnipDriverURL: URL? {
        guard androidSelected, androidBundleTurnip, !isTurnipBlockedByTargetDevice else { return nil }
        return androidTurnipDriver?.sourceURL
    }

    @discardableResult
    public func selectTurnipDriver(at url: URL) -> Bool {
        do {
            let info = try TurnipDriverValidator.inspect(at: url)
            androidTurnipDriver = info
            androidTurnipError = nil
            androidBundleTurnip = true
            return true
        } catch {
            androidTurnipError = error.localizedDescription
            return false
        }
    }

    public func clearTurnipDriver() {
        androidTurnipDriver = nil
        androidTurnipError = nil
        androidBundleTurnip = false
    }

    // MARK: - Inline Preflight Helpers (Steps live in ExportSessionPreflight.swift)

    public func repairPreflightToolchain(_ fix: ToolchainFixKind) async {
        guard showPreflight, !preflightBusy, let game = activeGame else { return }
        if fix == .syncEngine, engineStatus.repoRoot == nil {
            engineStatus.onCheckRuntime?()
            return
        }
        let id = preflightID
        isFixingPreflight = true
        activePreflightFixKind = fix
        let res = await engineStatus.repairToolchain(fix)
        guard preflightID == id else { return }
        isFixingPreflight = false
        activePreflightFixKind = nil

        if fix.requiresManualCompletion {
            let trimmedOut = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let note = res.succeeded
                ? (trimmedOut.isEmpty
                    ? L("请完成安装并首次启动 Xcode 后点击「重新检查」", "Finish installing and launching Xcode once, then click Re-check.")
                    : trimmedOut)
                : (Self.conciseErrorLine(from: res)
                    ?? L("未能自动打开，请手动前往 App Store 安装完整版 Xcode", "Could not open automatically; please install full Xcode from the App Store."))
            let retryTitle = fix == .openXcodeFirstLaunch
                ? L("已完成初始化，重新检查", "Setup Done, Re-check")
                : L("已安装，重新检查", "Installed, Re-check")
            updateFirstFailedPreflightItem(message: note, primaryAction: .retryCheck(buttonTitle: retryTitle))
            onToast?(note)
            return
        }

        if !res.succeeded {
            let reason = Self.conciseErrorLine(from: res)
                ?? L("请检查网络连接后重试", "Check your network connection and try again")
            updateFirstFailedPreflightItem(
                message: L("自动修复未完成：\(reason)", "Automatic repair did not finish: \(reason)"),
                primaryAction: .repairToolchain(fix, buttonTitle: L("重试安装", "Retry Install"))
            )
            onToast?(L("组件修复未完成：\(reason)", "Component repair did not finish: \(reason)"))
            return
        }

        startPreflight(for: game)
    }

    private func updateFirstFailedPreflightItem(message: String, primaryAction: PreflightFixAction) {
        guard let idx = preflightItems.firstIndex(where: {
            if case .failed = $0.status { return true }
            return false
        }) else { return }
        if case .failed(_, _, let allowExportOnly) = preflightItems[idx].status {
            preflightItems[idx].status = .failed(
                message: message,
                primaryAction: primaryAction,
                allowExportOnlyFallback: allowExportOnly
            )
        }
    }

    private static func conciseErrorLine(from result: CommandResult) -> String? {
        let lines = result.combinedOutput
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let tail = lines.last else { return nil }
        return tail.count > 160 ? String(tail.prefix(157)) + "…" : tail
    }

    public func switchToExportOnlyAndRecheck() {
        if androidSelected { androidExportOnly = true }
        if iosSelected { iosExportOnly = true }
        if let game = activeGame {
            startPreflight(for: game)
        }
    }

    func proceedAfterPreflight(for game: GameCatalogEntry) {
        engineStatus.refresh()
        if androidSelected && !engineStatus.keystoreStatus.canProceedWithAndroidExport {
            // Mandatory D-004 Signing Key Backup Gate!
            showPreflight = false
            openSigningKeyModal()
            return
        }
        showPreflight = false
        beginSession(for: game, experimentalBuild: false, installOnlyRetry: false)
    }

    // MARK: - Mandatory Signing Key Modal (P1.5, D-004)

    public func openSigningKeyModal() {
        signingModalStep = .choose
        selectedBackupLocationLabel = nil
        selectedImportKeyURL = nil
        importBackupAcknowledged = false
        signingModalError = nil
        showSigningKeyModal = true
    }

    public func closeSigningKeyModal() {
        showSigningKeyModal = false
        signingModalError = nil
    }

    public func generateAndBackupKeystore(to backupURL: URL, label: String) async {
        signingModalBusy = true
        signingModalError = nil
        defer { signingModalBusy = false }
        do {
            _ = try await engineStatus.generateAndBackupKeystore(
                to: backupURL,
                locationLabel: label,
                keytoolPath: lastToolchain?.keytoolPath
            )
            selectedBackupLocationLabel = label
        } catch {
            signingModalError = error.localizedDescription
        }
    }

    public func confirmImportKeystoreAndContinue() {
        guard let url = selectedImportKeyURL else {
            signingModalError = L("请先选择 .p12 或 .jks 密钥文件", "Choose a .p12 or .jks key file first")
            return
        }
        signingModalError = nil
        do {
            _ = try engineStatus.importExistingKeystore(from: url, backupAcknowledged: importBackupAcknowledged)
            completeSigningGateAndStartBuild()
        } catch {
            signingModalError = error.localizedDescription
        }
    }

    public func completeSigningGateAndStartBuild() {
        guard engineStatus.keystoreStatus.canProceedWithAndroidExport else {
            signingModalError = L("请先完成签名密钥备份确认后再继续出包", "Confirm your signing key backup before continuing")
            return
        }
        showSigningKeyModal = false
        if let game = activeGame {
            beginSession(for: game, experimentalBuild: false, installOnlyRetry: false)
        }
    }

    // MARK: - Live Build Session Execution (P1.6)

    public func beginSession(
        for game: GameCatalogEntry,
        experimentalBuild: Bool,
        installOnlyRetry: Bool
    ) {
        guard let sourceDir = game.sourceDirectory else {
            onToast?(L("游戏源文件目录无效，请重新拖入游戏文件", "Game source folder is invalid; drop the game files again"))
            return
        }
        let platforms = selectedPlatforms
        guard !platforms.isEmpty else { return }

        // Hard D-004 guard even if called programmatically
        if platforms.contains(.android) && !engineStatus.keystoreStatus.canProceedWithAndroidExport {
            openSigningKeyModal()
            return
        }

        let lease: OperationLease
        do { lease = try OperationCoordinator(paths: paths).acquire(.export) }
        catch {
            onToast?(error as? UpdateError == .busy
                ? L("出包或更新尚未结束，请稍后重试", "An export or update is pending. Try again later.")
                : L("无法锁定出包目录，请检查更新目录和权限", "Cannot lock the export session. Check the update folder and its permissions."))
            return
        }
        let liveGame = library.entries.first(where: { $0.titleID == game.titleID }) ?? game
        let customAppIconURL = library.customAppIconURL(for: liveGame)
        let fallbackAppIconURL: URL? = customAppIconURL == nil
            ? artworkStore?.artwork(for: liveGame.titleID).coverURL
            : nil

        let request = ExportBuildRequest(
            titleID: liveGame.titleID,
            targetTitleID: liveGame.exportTargetTitleID,
            programIndex: liveGame.programIndex,
            displayName: liveGame.title,
            sourceDirectory: sourceDir,
            switchGeneration: liveGame.switchGeneration,
            requiresProdKeys: liveGame.requiresProdKeys,
            platforms: platforms,
            macEngine: effectiveMacEngine(for: liveGame),
            androidExportOnly: androidExportOnly,
            androidExternalRomfs: androidForceExternalRomfs || liveGame.isLargeGameOver2GiB,
            targetDeviceSerial: deviceStore.activeDevice?.serial,
            targetDeviceName: deviceStore.activeDevice?.displayName,
            exportRootDirectory: engineStatus.exportRootDirectory,
            experimentalBuild: experimentalBuild,
            iosExportOnly: iosExportOnly,
            iosDeviceID: appleDeviceStore.activeDevice?.id,
            iosDeviceName: appleDeviceStore.activeDevice?.displayName,
            iosSigningTeamID: appleDeviceStore.activeSigningTeam?.id,
            iosShellBundleID: appleDeviceStore.shellBundleID,
            androidTurnipDriverURL: effectiveAndroidTurnipDriverURL,
            customAppIconURL: customAppIconURL,
            fallbackAppIconURL: fallbackAppIconURL
        )

        activeGame = game
        activeRequest = request
        platformQueue = platforms
        currentPlatform = platforms.first
        reusedSeedForAndroid = engineStatus.runtime == nil && platforms.contains(.macOS) && platforms.contains(.android)
        artifactsByPlatform = [:]
        milestoneStates = [:]
        for p in platforms {
            var map: [ExportMilestoneKind: MilestoneRunState] = [:]
            for ms in ExportMilestoneKind.milestones(for: p) {
                map[ms] = .pending
            }
            milestoneStates[p] = map
        }

        logs = [L(
            "[preflight] 全部检查通过，准备开始出包（\(platforms.map(\.displayName).joined(separator: " + "))）",
            "[preflight] All checks passed; starting export (\(platforms.map(\.displayName).joined(separator: " + ")))"
        )]
        elapsedSeconds = 0
        transferSpeedMiBPerSec = nil
        phase = .running
        sessionStartDate = Date()

        onNavigateToSession?()
        startElapsedClock()

        buildTask = Task { [weak self] in
            defer { lease.release() }
            guard let self else { return }
            if !Task.isCancelled {
                await executePipeline(request: request, installOnlyRetry: installOnlyRetry)
            }
            activeRunner = nil
            buildTask = nil
            if Task.isCancelled {
                stopElapsedClock()
                phase = .idle
                onToast?(L("已取消出包", "Export cancelled"))
            }
        }
    }

    private func executePipeline(request: ExportBuildRequest, installOnlyRetry: Bool) async {
        let work: RuntimeSnapshot?
        do {
            if let snapshot = engineStatus.runtime {
                work = try await ManagedRuntime(paths: paths).workspace(for: snapshot)
            } else { work = nil }
        } catch {
            failSession(ExportFailureInfo(kind: .toolDownloadFailed, platform: request.platforms.first ?? .macOS,
                milestone: .checkProfileAndExtract, headline: L("运行时已变更或损坏", "Runtime changed or damaged"),
                detail: L("请重新检查运行时后再出包", "Check the runtime before exporting again")))
            return
        }
        defer { if let work { try? FileManager.default.removeItem(at: work.directory) } }
        guard let root = work?.directory ?? engineStatus.repoRoot else {
            failSession(ExportFailureInfo(
                kind: .toolDownloadFailed,
                platform: request.platforms.first ?? .macOS,
                milestone: .checkProfileAndExtract,
                headline: L("未找到 Karto 引擎目录", "Karto engine directory not found"),
                detail: L("请先检查或修复 Karto 运行时", "Check or repair the Karto runtime first")
            ))
            return
        }

        let toolchain: ResolvedToolchainPaths
        if work == nil, let cached = lastToolchain {
            toolchain = cached
        } else {
            let report = await engineStatus.probeToolchain(
                forMac: request.platforms.contains(.macOS),
                forAndroid: request.platforms.contains(.android),
                forIOS: request.platforms.contains(.iOS),
                needsNsz: activeGame?.containsCompressedContainer ?? false
            )
            toolchain = report.resolved
            lastToolchain = toolchain
        }

        let runner = ExportPipelineRunner(paths: paths, repoRoot: root, runtime: work)
        activeRunner = runner

        for platform in request.platforms {
            if Task.isCancelled || runner.isCancelled { return }
            currentPlatform = platform
            activeMilestoneByPlatform[platform] = .checkProfileAndExtract
            markMilestone(.checkProfileAndExtract, on: platform, state: .running(detail: nil, fraction: 0))

            do {
                let artifacts = try await runner.runPlatformBuild(
                    platform,
                    request: request,
                    toolchain: toolchain,
                    installOnlyRetry: installOnlyRetry && (platform == .android || platform == .iOS),
                    onLine: { [weak self] line in
                        Task { @MainActor [weak self] in
                            self?.ingestBuildLine(line, platform: platform)
                        }
                    }
                )
                // Mark remaining milestones completed
                for ms in ExportMilestoneKind.milestones(for: platform) {
                    if case .completed = milestoneStates[platform]?[ms] { continue }
                    let detail: String?
                    if platform == .android && ms == .checkProfileAndExtract && reusedSeedForAndroid {
                        detail = L("已复用", "Reused")
                    } else if platform == .android && ms == .installAndPushData && request.androidExportOnly {
                        detail = L("只导出文件，跳过安装", "Export only — skipped install")
                    } else if platform == .iOS && ms == .installAndPushData && request.iosExportOnly {
                        detail = L("只导出框架与镜像，跳过安装", "Export only — skipped install")
                    } else {
                        detail = L("完成", "Done")
                    }
                    markMilestone(ms, on: platform, state: .completed(detail: detail))
                }
                artifactsByPlatform[platform] = artifacts
                library.recordExportedArtifacts(titleID: request.titleID, artifacts: artifacts)
                do { try work?.record(paths: paths, titleID: request.titleID, platform: platform) }
                catch { logs.append(L("未能保存运行时版本记录", "Could not save the runtime version record")) }
                if platform == .iOS {
                    appleDeviceStore.refreshShellLibrary()
                }
                logs.append(L("[\(platform.rawValue)] ✓ 出包完成", "[\(platform.rawValue)] ✓ Export complete"))
            } catch ExportPipelineError.cancelled {
                stopElapsedClock()
                phase = .idle
                return
            } catch {
                logs.append("[\(platform.rawValue)] ✕ \(error.localizedDescription)")
                let lastMilestone = activeMilestoneByPlatform[platform] ?? .checkProfileAndExtract
                let classified = BuildLogParser.classifyFailure(
                    logs: logs,
                    platform: platform,
                    lastMilestone: lastMilestone
                )
                markMilestone(classified.milestone, on: platform, state: .failed(reason: classified.headline))
                failSession(classified)
                return
            }
        }

        stopElapsedClock()
        transferSpeedMiBPerSec = nil
        currentPlatform = nil
        phase = .completed
        logs.append(L("[done] 全部目标平台已完成", "[done] All target platforms finished"))
        engineStatus.refresh()
    }

    private func ingestBuildLine(_ line: String, platform: PlatformTarget) {
        guard let update = BuildLogParser.parseLine(line, platform: platform) else { return }
        var currentMilestone = activeMilestoneByPlatform[platform] ?? .checkProfileAndExtract
        if let displayLine = update.displayLogLine {
            logs.append(displayLine)
            if logs.count > 2000 {
                logs.removeFirst(logs.count - 2000)
            }
        }
        if update.reusedSeed && platform == .android {
            reusedSeedForAndroid = true
        }
        if let speed = update.transferSpeedMiBPerSec {
            transferSpeedMiBPerSec = speed
        }
        if let targetMs = update.milestone, targetMs.rawValue >= currentMilestone.rawValue {
            if targetMs.rawValue > currentMilestone.rawValue {
                for ms in ExportMilestoneKind.milestones(for: platform) where ms.rawValue < targetMs.rawValue {
                    if case .completed = milestoneStates[platform]?[ms] { continue }
                    let reused = (platform == .android && ms == .checkProfileAndExtract && reusedSeedForAndroid)
                    markMilestone(ms, on: platform, state: .completed(detail: reused ? L("已复用", "Reused") : L("完成", "Done")))
                }
            }
            currentMilestone = targetMs
            activeMilestoneByPlatform[platform] = targetMs
            if let frac = update.fraction, frac >= 1.0 {
                markMilestone(targetMs, on: platform, state: .completed(detail: update.detailText ?? L("完成", "Done")))
            } else {
                markMilestone(targetMs, on: platform, state: .running(detail: update.detailText, fraction: update.fraction))
            }
        } else if let detail = update.detailText {
            markMilestone(currentMilestone, on: platform, state: .running(detail: detail, fraction: update.fraction))
        }
    }

    private func markMilestone(_ ms: ExportMilestoneKind, on platform: PlatformTarget, state: MilestoneRunState) {
        var map = milestoneStates[platform] ?? [:]
        map[ms] = state
        milestoneStates[platform] = map
    }

    private func failSession(_ info: ExportFailureInfo) {
        stopElapsedClock()
        transferSpeedMiBPerSec = nil
        phase = .failed(info)
    }

    public func cancelSession() {
        activeRunner?.cancel()
        buildTask?.cancel()
        // The runner waits for EOF and process exit. Keep the session busy until it returns.
        if buildTask == nil {
            stopElapsedClock()
            phase = .idle
        }
    }

    public func retryFromFailure() {
        guard let game = activeGame else { return }
        switch phase {
        case .failed(let info):
            switch info.kind {
            case .noProfile:
                beginSession(for: game, experimentalBuild: true, installOnlyRetry: false)
            case .installDeniedByUser, .phoneOutOfSpace, .iosDeveloperModeRequired, .iosSigningFailed:
                beginSession(for: game, experimentalBuild: false, installOnlyRetry: true)
            case .toolDownloadFailed, .buildOrLinkFailed:
                beginSession(for: game, experimentalBuild: false, installOnlyRetry: false)
            }
        default:
            beginSession(for: game, experimentalBuild: false, installOnlyRetry: false)
        }
    }

    // MARK: - Real Progress Metrics (Never Fabricated)

    public var overallProgressFraction: Double {
        if phase == .completed { return 1.0 }
        let totalSteps = platformQueue.reduce(0.0) { $0 + Double(ExportMilestoneKind.milestones(for: $1).count) }
        guard totalSteps > 0 else { return 0 }
        var doneSteps = 0.0
        for p in platformQueue {
            for ms in ExportMilestoneKind.milestones(for: p) {
                switch milestoneStates[p]?[ms] ?? .pending {
                case .completed:
                    doneSteps += 1.0
                case .running(_, let frac):
                    doneSteps += min(max(frac ?? 0.2, 0.05), 0.95)
                case .pending, .failed:
                    break
                }
            }
        }
        return min(max(doneSteps / totalSteps, 0), 1)
    }

    public var formattedElapsed: String {
        let mins = elapsedSeconds / 60
        let secs = elapsedSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    /// Only displays an ETA once real throughput data exists (`fraction >= 0.12` and `elapsed >= 5s`).
    public var formattedETA: String {
        guard phase == .running else { return "—" }
        let frac = overallProgressFraction
        guard frac >= 0.12, elapsedSeconds >= 5 else {
            return L("正在估算", "Estimating")
        }
        let remainingSec = Double(elapsedSeconds) * (1.0 - frac) / frac
        let remainingMin = max(1, Int(ceil(remainingSec / 60.0)))
        return L("约 \(remainingMin) 分钟", "~\(remainingMin) min")
    }

    public var formattedTransferSpeed: String {
        guard let speed = transferSpeedMiBPerSec, speed > 0 else { return "—" }
        return String(format: "%.1f MiB/s", speed)
    }

    public func sanitizedDiagnosticSummary() -> String {
        let serials = deviceStore.activeDevice.map { [$0.serial] } ?? []
        let header = [
            "Karto Diagnostic Summary",
            "Game: \(activeGame?.title ?? "N/A") (\(activeGame?.titleID ?? "N/A"))",
            "Platforms: \(platformQueue.map(\.rawValue).joined(separator: ", "))",
            "Elapsed: \(formattedElapsed)",
            "---",
        ]
        return BuildLogParser.sanitizeDiagnosticLog((header + logs).joined(separator: "\n"), knownSerials: serials)
    }

    private func startElapsedClock() {
        stopElapsedClock()
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, let start = self.sessionStartDate, self.phase == .running else { continue }
                self.elapsedSeconds = max(0, Int(Date().timeIntervalSince(start)))
            }
        }
    }

    private func stopElapsedClock() {
        timerTask?.cancel()
        timerTask = nil
    }

    /// Deterministic state injection for unit tests and visual layout verification.
    public func applySimulatedSession(
        game: GameCatalogEntry,
        phase: ExportSessionPhase,
        platforms: [PlatformTarget],
        currentPlatform: PlatformTarget?,
        milestones: [PlatformTarget: [ExportMilestoneKind: MilestoneRunState]],
        artifacts: [PlatformTarget: ExportPlatformArtifacts] = [:],
        reusedSeedForAndroid: Bool = false,
        elapsedSeconds: Int = 0,
        transferSpeedMiBPerSec: Double? = nil,
        logs: [String] = []
    ) {
        self.activeGame = game
        self.phase = phase
        self.platformQueue = platforms
        self.currentPlatform = currentPlatform
        self.milestoneStates = milestones
        self.artifactsByPlatform = artifacts
        self.reusedSeedForAndroid = reusedSeedForAndroid
        self.elapsedSeconds = elapsedSeconds
        self.transferSpeedMiBPerSec = transferSpeedMiBPerSec
        self.logs = logs
    }
}
