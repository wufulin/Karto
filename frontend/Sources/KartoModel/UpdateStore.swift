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
        guard phase != .downloading, let target = offer?.target else { return }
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
