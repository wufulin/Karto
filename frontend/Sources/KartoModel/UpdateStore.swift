import Combine
import Foundation
import KartoCore

@MainActor
public final class UpdateStore: ObservableObject {
    public enum Phase: Equatable { case idle, checking, available, downloading, ready, failed(UpdateError) }
    @Published public private(set) var phase: Phase = .idle
    @Published public private(set) var offer: UpdateOffer?
    @Published public private(set) var automatic = true
    @Published public var visible = false
    @Published public var compact = false
    public weak var installer: (any UpdateInstalling)?
    @Published public private(set) var installation: InstallPresentation?
    public var canInstall: Bool {
        guard phase == .ready, installation?.active != true, let target = offer?.target else { return false }
        return installer?.supports(target) == true
    }

    public func install() {
        guard canInstall, let target = offer?.target else { return }
        installer?.begin(target)
    }

    public func showInstall(_ status: InstallPresentation) {
        visible = true
        compact = false
        installation = status
        if status == .failed(.invalid) || status == .failed(.state) {
            phase = .failed(status == .failed(.state) ? .state : .invalid)
        }
        if status == .failed(.changed) {
            offer = nil
            phase = .idle
            check()
        }
    }

    public let client: StableUpdate
    private var task: Task<Void, Never>?
    private var background = false
    private var epoch = 0
    private var started = false

    public init(client: StableUpdate) {
        self.client = client
        do { automatic = try client.preferences().autoCheck ?? true }
        catch { automatic = false; phase = .failed(.state) }
    }

    public func start() async {
        guard !started else { return }
        started = true
        try? await Task.sleep(for: .seconds(4))
        guard !Task.isCancelled, !visible, automatic, epoch == 0 else { return }
        check(auto: true)
    }

    public func check(auto: Bool = false) {
        guard installation?.active != true else { return }
        installation = nil
        if !auto {
            visible = true
            compact = false
            if phase == .downloading || (phase == .checking && !background) { return }
        }
        let previous = task
        previous?.cancel()
        epoch += 1
        let token = epoch
        background = auto
        offer = nil
        phase = .checking
        task = Task {
            do {
                await previous?.value
                try Task.checkCancellation()
                let found = try await client.check(automatic: auto)
                guard token == epoch else { return }
                offer = found
                phase = found?.target == nil ? .idle : .available
                if auto, found?.target != nil || found?.notices.isEmpty == false {
                    compact = true
                    visible = true
                }
            } catch {
                guard token == epoch else { return }
                phase = auto ? .idle : .failed(error as? UpdateError ?? .invalid)
            }
        }
    }

    private func preference(_ change: (inout UpdatePreferences) -> Void) {
        do { automatic = try client.updatePreferences(change).autoCheck ?? true }
        catch { phase = .failed(.state); visible = true }
    }

    public func setAutomatic(_ value: Bool) {
        if !value && background && phase == .checking { cancel() }
        preference { $0.autoCheck = value }
    }

    public func dismiss(skip: Bool = false) {
        if installation?.active == true {
            installer?.cancel()
            return
        }
        cancel()
        visible = false
        if skip || offer?.notices.isEmpty == false {
            preference {
                if skip { $0.skippedVersion = offer?.target?.version }
                $0.seenNoticeIDs = Array(Set(($0.seenNoticeIDs ?? []) + (offer?.notices.map(\.id) ?? [])))
            }
        }
    }

    public func cancel() {
        epoch += 1
        task?.cancel()
        if phase == .checking || phase == .downloading { phase = offer?.target == nil ? .idle : .available }
    }

    public func download(reveal: @escaping @MainActor (URL) -> Bool) {
        guard installation?.active != true, phase != .downloading, let target = offer?.target else { return }
        installation = nil
        let previous = task
        epoch += 1
        let token = epoch
        phase = .downloading
        task = Task {
            do {
                await previous?.value
                try Task.checkCancellation()
                let path = try await client.download(target)
                guard token == epoch else { return }
                phase = reveal(path) ? .ready : .failed(.busy)
            } catch {
                guard token == epoch else { return }
                let failure = error as? UpdateError ?? .invalid
                if failure == .changed { check(); return }
                if failure == .system || failure == .invalid { offer = nil }
                phase = .failed(failure)
            }
        }
    }
}
