import KartoCore
import Combine
import Foundation

public enum KartoScreen: Equatable, Sendable {
    case home
    case library
    case export
    case session
}

/// Root `@MainActor` coordinator binding library, engine readiness, ADB device discovery,
/// export preflight, mandatory signing key backup gate, and live build sessions.
@MainActor
public final class AppStore: ObservableObject {
    public let paths: KartoPaths
    public let library: LibraryStore
    @Published public var runtimeOffer: RuntimeOffer?
    @Published public internal(set) var runtimeBusy = false
    public let engineStatus: EngineStatusStore
    public let deviceStore: AndroidDeviceStore
    public let appleDeviceStore: AppleDeviceStore
    public let artworkStore: ArtworkStore
    public let exportSession: ExportSessionStore
    public let saveCenter: SaveCenterStore
    public let storageStore: StorageStore

    @Published public var activeScreen: KartoScreen = .home
    @Published public var selectedGameID: String?
    @Published public var selectedPlatform: PlatformTarget = .android
    @Published public var toastMessage: String?
    @Published public var saveCenterSheetGameID: String?
    @Published public var freeSpaceSheetGameID: String?
    @Published public var freeSpaceStartsInOverview: Bool = false
    @Published public private(set) var uiLanguage: AppLanguage = KartoL10n.selectedPreference
    @Published public private(set) var resolvedLanguage: ResolvedLanguage = KartoL10n.current
    @Published public private(set) var languageRevision: UInt64 = 0

    private let preferencesStore: KeystoreManager
    private var toastTask: Task<Void, Never>?

    public init(
        paths: KartoPaths = .resolved(),
        repoRoot: URL? = nil,
        fileManager: FileManager = .default,
        commandRunner: any CommandRunning = SystemCommandRunner(),
        artworkTransport: any ArtworkTransport = URLSessionArtworkTransport(),
        titleDBTransport: (any TitleDBTransport)? = nil,
        toolchainFetcher: any ToolchainNetworkFetching = URLSessionToolchainFetcher(),
        includeSystemToolchains: Bool = true,
        xcodeAppPaths: [String]? = nil
    ) {
        self.paths = paths
        self.preferencesStore = KeystoreManager(paths: paths, runner: commandRunner)
        self.library = LibraryStore(paths: paths, fileManager: fileManager)
        self.engineStatus = EngineStatusStore(
            paths: paths,
            repoRoot: repoRoot,
            fileManager: fileManager,
            runner: commandRunner,
            toolchainFetcher: toolchainFetcher,
            includeSystemToolchains: includeSystemToolchains,
            xcodeAppPaths: xcodeAppPaths
        )
        self.deviceStore = AndroidDeviceStore(paths: paths, runner: commandRunner)
        self.appleDeviceStore = AppleDeviceStore(paths: paths, runner: commandRunner)
        self.artworkStore = ArtworkStore(
            paths: paths,
            transport: artworkTransport,
            titleDBTransport: titleDBTransport
        )
        self.exportSession = ExportSessionStore(
            paths: paths,
            library: library,
            engineStatus: engineStatus,
            deviceStore: deviceStore,
            appleDeviceStore: appleDeviceStore,
            artworkStore: artworkStore
        )
        self.saveCenter = SaveCenterStore(
            paths: paths,
            deviceStore: deviceStore,
            runner: commandRunner
        )
        self.storageStore = StorageStore(
            paths: paths,
            library: library,
            engineStatus: engineStatus
        )

        self.engineStatus.onCheckRuntime = { [weak self] in self?.checkRuntime() }
        self.engineStatus.onRuntimeChanged = { [weak self] in
            guard let self else { return }
            self.exportSession.lastToolchain = nil
            self.library.refreshCompatibilityAndArtifacts(engineRoot: self.engineStatus.engineDirectory)
            self.objectWillChange.send()
        }
        self.exportSession.bindCallbacks(
            onNavigateToSession: { [weak self] in
                self?.activeScreen = .session
            },
            onToast: { [weak self] message in
                self?.showToast(message)
            }
        )

        self.storageStore.onCoverCacheCleared = { [weak self] titleID, removedURLs in
            guard let self else { return }
            let entry = self.library.entries.first(where: { $0.titleID == titleID })
            let shouldRefetch = (entry?.effectiveCoverSelectionMode ?? .auto) == .auto
            self.artworkStore.handleDiskCacheCleared(
                for: titleID,
                removedURLs: removedURLs,
                lookupTitleIDs: entry?.artworkLookupTitleIDs,
                shouldAutoRefetch: shouldRefetch
            )
        }

        self.artworkStore.onTitleDBSynced = { [weak self] _ in
            guard let self else { return }
            _ = self.library.enrichMetadataFromTitleDB(self.artworkStore.titleDB)
            guard self.artworkStore.automaticMatching else { return }
            // Re-evaluate `.auto` games that lacked a verified official banner and now exist in TitleDB.
            for entry in self.library.entries where entry.effectiveCoverSelectionMode == .auto {
                let tier = self.artworkStore.metadata(for: entry.titleID)?.banner?.qualityTier ?? .legacyUnverified
                guard tier < .verifiedOfficialHD else { continue }
                let preferSw2 = entry.switchGeneration == .switch2
                if self.artworkStore.titleDB.lookup(
                    titleIDs: entry.artworkLookupTitleIDs,
                    preferSwitch2: preferSw2
                ) != nil {
                    Task { [weak self] in
                        _ = await self?.artworkStore.refreshArtwork(
                            for: entry.titleID,
                            lookupTitleIDs: entry.artworkLookupTitleIDs
                        )
                    }
                }
            }
        }
    }

    /// Only games in `.auto` mode participate in automatic background matching; user-locked covers stay untouched.
    public var autoMatchableArtworkRequests: [(titleID: String, lookupTitleIDs: [String])] {
        library.entries
            .filter { $0.effectiveCoverSelectionMode == .auto }
            .map { ($0.titleID, $0.artworkLookupTitleIDs) }
    }

    public func bootstrap(
        startDevicePolling: Bool = true,
        fetchArtwork: Bool = true,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        try? paths.ensureBaseDirectories()
        engineStatus.refresh()
        library.load(engineRoot: engineStatus.engineDirectory)
        _ = library.enrichMetadataFromTitleDB(artworkStore.titleDB)
        let allRequests = library.entries.map { ($0.titleID, $0.artworkLookupTitleIDs) }
        artworkStore.preloadCached(requests: allRequests)
        if fetchArtwork {
            artworkStore.ensureArtwork(requests: autoMatchableArtworkRequests)
            artworkStore.ensureTitleDBSynced()
        }
        if selectedGameID == nil {
            selectedGameID = library.entries.first?.titleID
        }
        if let envLanguage = KartoL10n.environmentOverride(environment: environment) {
            applyLanguageState(envLanguage, preferredLanguages: Locale.preferredLanguages)
        } else if let savedLanguage = preferencesStore.loadPreferences().uiLanguage {
            applyLanguageState(savedLanguage, preferredLanguages: Locale.preferredLanguages)
        }
        if startDevicePolling {
            deviceStore.startPolling(intervalSeconds: 3.0)
            appleDeviceStore.startPolling(intervalSeconds: 6.0)
        }
    }

    /// Initializes the interactive desktop app language from `KARTO_LANG` override, saved `preferences.json`,
    /// or OS preferred languages (`AppLanguage.system`) when launched as a user-facing app.
    public func applyLaunchLanguage(
        preferredLanguages: [String] = Locale.preferredLanguages,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        if let envOverride = KartoL10n.environmentOverride(environment: environment) {
            applyLanguageState(envOverride, preferredLanguages: preferredLanguages)
            return
        }
        let saved = preferencesStore.loadPreferences().uiLanguage ?? .system
        applyLanguageState(saved, preferredLanguages: preferredLanguages)
    }

    /// Switches UI language immediately without restart and persists the choice in `config/preferences.json`.
    public func setLanguage(
        _ language: AppLanguage,
        persist: Bool = true,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) {
        applyLanguageState(language, preferredLanguages: preferredLanguages)
        if persist {
            do {
                var prefs = try preferencesStore.readPreferences()
                prefs.uiLanguage = language
                try preferencesStore.savePreferences(prefs)
            } catch {
                showToast(L("无法保存语言设置，本次切换仅在退出前生效", "Could not save language preference; applies until quit"))
            }
        }
        refreshLocalizedDynamicState()
    }

    private func applyLanguageState(_ language: AppLanguage, preferredLanguages: [String]) {
        let resolved = KartoL10n.setLanguage(language, preferredLanguages: preferredLanguages)
        uiLanguage = language
        resolvedLanguage = resolved
        languageRevision &+= 1
    }

    private func refreshLocalizedDynamicState() {
        engineStatus.refresh()
        if let gid = freeSpaceSheetGameID {
            if gid == "__overview__" {
                storageStore.loadOverview()
            } else {
                storageStore.loadGameSurvey(for: gid)
            }
        }
        if saveCenterSheetGameID != nil {
            Task { await saveCenter.refresh() }
        }
    }

    public var selectedGame: GameCatalogEntry? {
        if let id = selectedGameID, let match = library.entries.first(where: { $0.titleID == id }) {
            return match
        }
        return library.filteredEntries.first ?? library.entries.first
    }

    public func openHome() {
        if activeScreen == .library {
            library.searchQuery = ""
            library.filterGroup = .all
        }
        activeScreen = .home
    }

    public func openLibrary() {
        activeScreen = .library
    }

    public func chooseFromLibrary(_ game: GameCatalogEntry) {
        selectedGameID = game.titleID
        openHome()
    }

    public func openExport(for game: GameCatalogEntry? = nil) {
        guard let target = game ?? selectedGame else { return }
        selectedGameID = target.titleID
        exportSession.prepareForExport(game: target)
        activeScreen = .export
    }

    public func openSaveCenter(for game: GameCatalogEntry? = nil) {
        guard let target = game ?? selectedGame else {
            showToast(L("请先在游戏库中选中一款游戏", "Select a game in your library first"))
            return
        }
        if activeScreen != .library { selectedGameID = target.titleID }
        saveCenter.open(for: target)
        saveCenterSheetGameID = target.titleID
    }

    public func closeSaveCenter() {
        saveCenterSheetGameID = nil
    }

    public func openFreeSpace(for game: GameCatalogEntry? = nil, overview: Bool = false) {
        let target = game ?? selectedGame
        freeSpaceStartsInOverview = overview || target == nil
        if let target {
            selectedGameID = target.titleID
            storageStore.loadGameSurvey(for: target.titleID)
            freeSpaceSheetGameID = target.titleID
        } else {
            storageStore.loadOverview()
            freeSpaceSheetGameID = "__overview__"
        }
    }

    public func closeFreeSpace() {
        freeSpaceSheetGameID = nil
        storageStore.clearBanner()
    }

    public func selectAdjacentGame(delta: Int) {
        let list = library.entries
        guard !list.isEmpty else { return }
        let currentIndex = list.firstIndex(where: { $0.titleID == selectedGame?.titleID }) ?? 0
        let nextIndex = min(max(currentIndex + delta, 0), list.count - 1)
        selectedGameID = list[nextIndex].titleID
    }

    @discardableResult
    public func handleDroppedURLs(_ urls: [URL]) -> DropImportOutcome {
        var importedKeysURL: URL?
        var warningMessages: [String] = []

        for url in urls where url.lastPathComponent.lowercased() == "prod.keys" {
            do {
                let res = try engineStatus.importProdKeys(from: url)
                importedKeysURL = url
                showToast(L("prod.keys 导入成功：\(res.summary)", "prod.keys imported: \(res.summary)"))
            } catch {
                let msg = error.localizedDescription
                warningMessages.append(msg)
                showToast(msg)
            }
        }

        let sources = urls.filter { $0.lastPathComponent.lowercased() != "prod.keys" }
        let groups = sources.isEmpty ? [] : library.importDroppedURLs(sources, engineRoot: engineStatus.engineDirectory)
        if !groups.isEmpty {
            artworkStore.ensureArtwork(requests: groups.map { ($0.baseTitleID, $0.identity.artworkLookupTitleIDs) })
        }
        if let first = groups.first {
            selectedGameID = first.baseTitleID
            if groups.count == 1 {
                if first.requiresProdKeys && !engineStatus.hasProdKeys {
                    showToast(L("已入库「\(first.displayName)」（出包前将提示补导入 prod.keys）", "Added \"\(first.displayName)\" (prod.keys required before export)"))
                } else {
                    showToast(L("已按 TitleID 归组入库「\(first.displayName)」", "Added \"\(first.displayName)\" grouped by TitleID"))
                }
            } else {
                showToast(L("已按 TitleID 归组入库 \(groups.count) 款游戏", "Added \(groups.count) games grouped by TitleID"))
            }
        } else if importedKeysURL == nil && warningMessages.isEmpty {
            showToast(L("未识别到受支持的 Switch 游戏文件或 prod.keys", "No supported Switch game files or prod.keys found"))
        }

        return DropImportOutcome(
            importedGames: groups,
            importedProdKeysURL: importedKeysURL,
            warnings: warningMessages
        )
    }

    public func showToast(_ message: String) {
        toastMessage = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }
}
