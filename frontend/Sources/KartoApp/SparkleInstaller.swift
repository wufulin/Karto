import AppKit
import KartoCore
import KartoModel
import Sparkle

/// One user-initiated cycle at a time. Production stays on U1 until the signed GU3 run.
@MainActor
final class SparkleInstaller: NSObject, UpdateInstalling {
    let app: AppStore
    let updates: UpdateStore
    let coordinator: OperationCoordinator
    private let key: String?
    private var updater: SPUUpdater?
    private var transaction: PendingInstall?
    private var lease: OperationLease?
    private var source: InstalledApp?
    private var target: UpdateTarget?
    private var pin: SparkleTarget?
    private var approvedItem: SUAppcastItem?
    private var task: Task<Void, Never>?
    private var cancelAction: (() -> Void)?
    private var ready: ((SPUUserUpdateChoice) -> Void)?
    private var outcome: InstallPresentation?
    private var received: UInt64 = 0
    private var handoff = false
    private var retryQuit: (() -> Void)?

    init(app: AppStore, updates: UpdateStore) {
        self.app = app
        self.updates = updates
        coordinator = OperationCoordinator(paths: app.paths)
        #if KARTO_GU3 && arch(arm64)
        key = Bundle.main.infoDictionary?["SUPublicEDKey"] as? String
        #else
        key = nil
        #endif
    }

    func supports(_ target: UpdateTarget) -> Bool {
        guard let key else { return false }
        return updates.client.sparkleTarget(target, publicKey: key) != nil
    }

    func retryRecovery() {
        guard task == nil, target == nil else { return }
        task = Task {
            defer { task = nil }
            do {
                let status = try coordinator.recover(current: nil)
                guard status != .none else { return }
                guard status != .busy, app.library.lastError == nil else {
                    updates.showInstall(.unresolved)
                    return
                }
                let current = try? await InstalledLauncher.verified()
                switch try coordinator.recover(current: current) {
                case .installed: updates.showInstall(.installed)
                case .repaired: updates.showInstall(.repaired)
                case .busy, .unresolved: updates.showInstall(.unresolved)
                case .none: break
                }
            } catch { updates.showInstall(.failed(.state)) }
        }
    }

    func begin(_ target: UpdateTarget) {
        guard self.target == nil, task == nil, let key,
              let pin = updates.client.sparkleTarget(target, publicKey: key) else { return }
        self.target = target
        self.pin = pin
        outcome = nil
        received = 0
        updates.showInstall(.checking)
        task = Task {
            do {
                let source = try await InstalledLauncher.verified()
                try Task.checkCancellation()
                self.source = source
                try await review()
                let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
                self.updater = updater
                updater.automaticallyChecksForUpdates = false
                updater.automaticallyDownloadsUpdates = false
                updater.sendsSystemProfile = false
                updater.userAgentString = BrandConfig.appName
                try updater.start()
                guard updater.feedURL?.absoluteString == pin.appcastURL else { throw UpdateError.invalid }
                task = nil
                updater.checkForUpdates()
            } catch { finish(error) }
        }
    }

    private var hasSheet: Bool {
        NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
    }

    private func review() async throws {
        guard let target, let pin, let source else { throw UpdateError.invalid }
        guard !app.blocksInstall else { throw UpdateError.busy }
        app.closeInformationalSheets()
        guard try await InstalledLauncher.verified() == source else { throw UpdateError.system }
        try await updates.client.reviewInstall(target, pin: pin)
        try Task.checkCancellation()
        guard !hasSheet, !app.blocksInstall, outcome == nil else {
            outcome = outcome ?? .blocked
            throw UpdateError.busy
        }
    }

    func confirmRestart() {
        if handoff {
            guard !hasSheet, !app.blocksInstall, let retryQuit else { return }
            updates.showInstall(.restarting)
            retryQuit()
            return
        }
        guard let reply = ready, task == nil else { return }
        ready = nil
        updates.showInstall(.checking)
        task = Task {
            do {
                try await review()
                try app.library.save()
                handoff = true
                task = nil
                updates.showInstall(.restarting)
                reply(.install)
            } catch {
                outcome = outcome ?? .failed(error as? UpdateError ?? .state)
                task = nil
                reply(.skip)
            }
        }
    }

    func cancel() {
        guard target != nil, !handoff, outcome == nil else { return }
        outcome = .cancelled
        updates.showInstall(.cancelling)
        task?.cancel()
        let action = cancelAction
        cancelAction = nil
        if let reply = ready {
            ready = nil
            reply(.skip) // dismiss would still allow installation on quit
        } else { action?() }
    }

    func allowTermination() -> Bool {
        if app.exportSession.phase == .running {
            app.showToast(L("请先完成或取消出包，再退出", "Finish or cancel the export before quitting."))
            return false
        }
        guard target != nil else { return true }
        if handoff {
            if !hasSheet && !app.blocksInstall { return true }
            updates.showInstall(.quitBlocked)
            return false
        }
        cancel()
        return false
    }

    private func finish(_ error: Error?) {
        guard target != nil else { return }
        var status = outcome ?? .failed(error as? UpdateError ?? .invalid)
        if handoff {
            status = .unresolved
        } else if let transaction, let lease {
            do { try coordinator.cancelInstall(transaction, lease: lease) }
            catch { status = .failed(.state) }
        }
        lease?.release()
        lease = nil
        transaction = nil
        handoff = false
        retryQuit = nil
        target = nil
        source = nil
        pin = nil
        approvedItem = nil
        updater = nil
        ready = nil
        cancelAction = nil
        task = nil
        updates.showInstall(status)
    }
}

extension SparkleInstaller: SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? { pin?.appcastURL }
    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }
    func allowedSystemProfileKeys(for updater: SPUUpdater) -> [String]? { [] }
    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool { false }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard self.updater === updater, updateCheck == .updates, outcome == nil,
              pin != nil, !updater.automaticallyChecksForUpdates, !updater.automaticallyDownloadsUpdates,
              !updater.sendsSystemProfile else { throw UpdateError.unsupported }
    }

    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        approvedItem = nil
        guard self.updater === updater, appcast.signingValidationStatus == .succeeded,
              appcast.items.count == 1 else { return }
        approvedItem = appcast.items.first
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem,
                 updateCheck: SPUUpdateCheck) throws {
        guard self.updater === updater, updateCheck == .updates, outcome == nil,
              item === approvedItem, let pin, item.signingValidationStatus == .succeeded,
              item.isMacOsUpdate, !item.isInformationOnlyUpdate, !item.isDeltaUpdate,
              item.deltaUpdates?.isEmpty != false, item.installationType == "application",
              item.infoURL == nil, item.releaseNotesURL == nil, item.fullReleaseNotesURL == nil,
              item.channel == nil, item.versionString == pin.bundleVersion, item.displayVersionString == pin.version,
              item.fileURL?.absoluteString == pin.url, item.contentLength == pin.size,
              let fields = item.propertiesDictionary["enclosure"] as? [String: String],
              pin.matches(enclosure: fields) else { throw UpdateError.invalid }
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        if self.updater === updater { finish(error) }
    }
}

extension SparkleInstaller: SPUUserDriver {
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, automaticUpdateDownloading: false, sendSystemProfile: false))
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        if outcome != nil { cancellation() } else { cancelAction = cancellation }
    }
    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        cancelAction = nil
        guard let target, let source, item === approvedItem, state.userInitiated,
              state.stage == .notDownloaded, outcome == nil else { reply(.skip); return }
        task = Task {
            do {
                let record = PendingInstall(from: source, target: target)
                lease = try coordinator.beginInstall(record)
                transaction = record
                try await review()
                task = nil
                reply(.install)
            } catch {
                outcome = outcome ?? .failed(error as? UpdateError ?? .state)
                task = nil
                reply(.dismiss)
            }
        }
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}
    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        if outcome != nil { cancellation(); return }
        cancelAction = cancellation
        updates.showInstall(.downloading(0))
    }
    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        if let target, length != target.size { cancel() }
    }
    func showDownloadDidReceiveData(ofLength length: UInt64) {
        guard outcome == nil, let pin else { return }
        guard length <= UInt64(pin.size) - received else { cancel(); return }
        received += length
        updates.showInstall(.downloading(received))
    }
    func showDownloadDidStartExtractingUpdate() {
        cancelAction = nil
        if outcome == nil { updates.showInstall(.extracting) }
    }
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard outcome == nil, lease != nil, !hasSheet, !app.blocksInstall else {
            outcome = outcome ?? .blocked
            reply(.skip)
            return
        }
        ready = reply
        updates.showInstall(.confirm)
    }
    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {
        retryQuit = applicationTerminated ? nil : retryTerminatingApplication
    }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
    }
    func dismissUpdateInstallation() {}
}
