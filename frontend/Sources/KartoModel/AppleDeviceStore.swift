import KartoCore
import Combine
import Foundation

/// `@MainActor` store tracking paired physical iPhone / iPad devices (`xcrun devicectl`),
/// available Apple Development signing teams, and Karto's embedded iOS Shared Shell library.
@MainActor
public final class AppleDeviceStore: ObservableObject {
    @Published public private(set) var state: AppleDeviceConnectionState = .noDevice
    @Published public private(set) var devices: [AppleDeviceInfo] = []
    @Published public var selectedDeviceID: String?
    @Published public private(set) var signingTeams: [AppleSigningTeam] = []
    @Published public var selectedTeamID: String?
    @Published public private(set) var shellState: IOSShellState = IOSShellState()
    @Published public private(set) var isRefreshing: Bool = false

    private let paths: KartoPaths
    private let runner: any CommandRunning
    private var control: AppleDeviceControl
    private var refreshID = UUID()
    private let shellLibrary: IOSShellLibrary
    private var pollTask: Task<Void, Never>?

    public init(
        paths: KartoPaths = .resolved(),
        runner: any CommandRunning = SystemCommandRunner()
    ) {
        self.paths = paths
        self.runner = runner
        self.control = AppleDeviceControl(runner: runner)
        self.shellLibrary = IOSShellLibrary(paths: paths)
        self.shellState = shellLibrary.load()
        self.selectedTeamID = shellState.lastTeamID
        self.selectedDeviceID = shellState.lastDeviceID
    }

    public var activeDevice: AppleDeviceInfo? {
        if let id = selectedDeviceID, let match = devices.first(where: { $0.id == id }) {
            return match
        }
        return devices.first
    }

    public var activeSigningTeam: AppleSigningTeam? {
        if let id = selectedTeamID, let match = signingTeams.first(where: { $0.id == id }) {
            return match
        }
        return signingTeams.first
    }

    public var shellBundleID: String {
        shellState.bundleID.isEmpty ? BrandConfig.iosShellBundleID : shellState.bundleID
    }

    public var topBarSummary: String {
        switch state {
        case .ready:
            if let dev = activeDevice {
                return dev.name
            }
            return L("iOS 已连接", "iOS Connected")
        case .needsPairing:
            return L("iOS 待信任", "Trust Required")
        case .needsDeveloperMode:
            return L("需开开发者模式", "Dev Mode Off")
        case .osTooOld:
            return L("需 iOS 26+", "Needs iOS 26+")
        case .noXcode, .noDevice:
            return L("未连 iOS", "No iOS Device")
        }
    }

    public func refresh(developerDir: String? = nil) async {
        // An explicit preflight takes precedence over a background poll.
        guard !isRefreshing || developerDir != nil else { return }
        let id = UUID()
        refreshID = id
        isRefreshing = true
        defer { if refreshID == id { isRefreshing = false } }
        let selected: String?
        if let developerDir { selected = developerDir }
        else { selected = await ToolchainProbe(paths: paths, runner: runner).resolveXcodeDeveloperDir() }
        guard refreshID == id else { return }
        let discovery = AppleDeviceDiscovery(runner: runner, developerDir: selected)

        shellState = shellLibrary.load()
        async let deviceProbe = discovery.probeDevices()
        async let teamsProbe = discovery.discoverSigningTeams()

        let probedState = await deviceProbe
        let teams = await teamsProbe

        guard refreshID == id else { return }
        control = discovery.control
        state = probedState
        devices = probedState.readyDevices
        signingTeams = teams

        if let currentDev = selectedDeviceID, !devices.contains(where: { $0.id == currentDev }) {
            selectedDeviceID = devices.first?.id
        } else if selectedDeviceID == nil {
            selectedDeviceID = devices.first?.id
        }

        if let currentTeam = selectedTeamID, !teams.contains(where: { $0.id == currentTeam }) {
            selectedTeamID = teams.first?.id
        } else if selectedTeamID == nil {
            selectedTeamID = teams.first?.id
        }
    }

    public func refreshShellLibrary() {
        shellState = shellLibrary.load()
    }

    public func startPolling(intervalSeconds: TimeInterval = 6.0) {
        stopPolling()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                let nanos = UInt64(max(2.0, intervalSeconds) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
            }
        }
    }

    public func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    public func launchShellOnActiveDevice(autoPlayTitleID: String? = nil) async -> CommandResult {
        guard let dev = activeDevice else {
            return CommandResult(exitCode: 1, stdout: "", stderr: L("未连接可用的 iPhone / iPad 设备", "No available iPhone / iPad connected"))
        }
        var env: [String: String] = [:]
        if let tid = autoPlayTitleID, tid.count == 16 {
            env["DM_SHELL_PLAY"] = tid.uppercased()
        }
        return await control.launchApp(
            deviceID: dev.id,
            bundleID: shellBundleID,
            childEnvironment: env
        )
    }

    /// Deterministic state injection for unit tests and visual layout verification.
    public func applySimulatedState(
        state: AppleDeviceConnectionState,
        signingTeams: [AppleSigningTeam] = [],
        shellState: IOSShellState? = nil
    ) {
        self.state = state
        self.devices = state.readyDevices
        self.selectedDeviceID = self.devices.first?.id
        self.signingTeams = signingTeams
        self.selectedTeamID = signingTeams.first?.id
        if let shellState {
            self.shellState = shellState
        }
    }
}
