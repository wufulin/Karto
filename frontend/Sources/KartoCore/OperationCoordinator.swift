import Foundation

/// Every instance opens the same inode for the data root. Never unlink the lock file.
public struct OperationCoordinator: Sendable {
    public enum Operation: Sendable { case export, install, runtimeSwitch }
    private let directory: URL
    private var pending: URL { directory.appendingPathComponent("pending-install.json") }

    public init(paths: KartoPaths) {
        directory = paths.root.appendingPathComponent("updates")
    }

    private func lock() throws -> OperationLease {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("operations.lock")
        let fd = open(path.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw UpdateError.state }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let busy = errno == EWOULDBLOCK
            close(fd)
            throw busy ? UpdateError.busy : UpdateError.state
        }
        return OperationLease(fd)
    }

    private func record() throws -> PendingInstall? {
        do { return try JSONDecoder().decode(PendingInstall.self, from: Data(contentsOf: pending)) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        catch { throw UpdateError.state }
    }

    public func acquire(_ operation: Operation) throws -> OperationLease {
        let lease = try lock()
        // Sparkle can outlive its host. Releasing the process lock alone never proves completion.
        guard try record() == nil else { throw UpdateError.busy }
        return lease
    }

    public func beginInstall(_ transaction: PendingInstall) throws -> OperationLease {
        let lease = try acquire(.install)
        try JSONEncoder().encode(transaction).write(to: pending, options: .atomic)
        return lease
    }

    /// Called with the install lease still held, only after Sparkle has ended the cycle.
    public func cancelInstall(_ transaction: PendingInstall, lease: OperationLease) throws {
        guard lease.isHeld, try record() == transaction else { throw UpdateError.state }
        try archive(transaction, result: "cancelled")
    }

    private func archive(_ record: PendingInstall, result: String) throws {
        let file = directory.appendingPathComponent("install-\(record.id)-\(result).json")
        try FileManager.default.moveItem(at: pending, to: file)
    }

    public enum Recovery: Equatable, Sendable { case none, busy, installed, unresolved, repaired }

    public func recover(current: InstalledApp?) throws -> Recovery {
        guard try record() != nil else { return .none }
        let lease: OperationLease
        do { lease = try lock() } catch UpdateError.busy { return .busy }
        defer { lease.release() }
        guard let value = try record() else { return .none }
        guard let current, current.team == value.team, current.path == value.path,
              current.bundleID == BrandConfig.macLauncherBundleID,
              current.installerType == value.installerType else { return .unresolved }
        if current.version == value.version && current.build == value.build {
            try FileManager.default.removeItem(at: pending)
            return .installed
        }
        // Only a verified newer manual repair may retire an ambiguous transaction.
        guard current.build > value.build, try ReleaseVersion(current.version) > ReleaseVersion(value.version)
        else { return .unresolved }
        try archive(value, result: "manual-repair")
        return .repaired
    }
}

public final class OperationLease: @unchecked Sendable {
    private let lock = NSLock()
    private var descriptor: Int32?
    fileprivate init(_ descriptor: Int32) { self.descriptor = descriptor }
    fileprivate var isHeld: Bool { lock.withLock { descriptor != nil } }

    public func release() {
        lock.withLock {
            if let descriptor { close(descriptor) }
            descriptor = nil
        }
    }

    deinit { release() }
}

/// Produced only after verifying the running signed application and its installation location.
public struct InstalledApp: Equatable, Sendable {
    public let version, team, path, bundleID: String
    public let build: Int
    let installerType = "sparkle-dmg"

    public init(version: String, build: Int, team: String, path: String, bundleID: String) {
        self.version = version
        self.build = build
        self.team = team
        self.path = path
        self.bundleID = bundleID
    }
}

public struct PendingInstall: Codable, Equatable, Sendable {
    public let id: UUID
    public let started: Date
    public let sourceVersion, version, sha256, team, path, installerType: String
    public let sourceBuild, build: Int

    public init(from source: InstalledApp, target: UpdateTarget) {
        id = UUID()
        started = Date()
        sourceVersion = source.version
        sourceBuild = source.build
        version = target.version
        build = target.build
        sha256 = target.file.sha256
        team = source.team
        path = source.path
        installerType = source.installerType
    }
}
