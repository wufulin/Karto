import CryptoKit
import Foundation

public struct RuntimeSnapshot: Codable, Sendable, Equatable {
    public let root: String
    public let launcherVersion, runtimeVersion, catalogVersion, engineId, stampKey: String
    public let cacheFormat: Int
    public var directory: URL { URL(fileURLWithPath: root, isDirectory: true) }
    public var syncState: EngineSyncState {
        let file = directory.appendingPathComponent("engine/.runtime-patches.json")
        guard let data = try? Data(contentsOf: file),
              let patches = try? JSONDecoder().decode([[String]].self, from: data)
        else { return .invalidRepository(reason: L("请修复运行时", "Repair the runtime")) }
        return .upToDate(pin: String(engineId.prefix(40)), key: stampKey, patchCount: patches.count)
    }

    public func seedRoot(paths: KartoPaths, request: ExportBuildRequest, platform: PlatformTarget) -> URL? {
        let source = request.sourceDirectory.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: Array(keys)) else { return nil }
        var fields = [stampKey, engineId, runtimeVersion, String(cacheFormat), platform.rawValue,
                      request.titleID, request.targetTitleID, String(request.programIndex ?? 0), source.path]
        let packages = files.filter { ["nsp", "xci", "nsz", "xcz", "dnsp", "nup", "nx"].contains($0.pathExtension.lowercased()) }
        guard !packages.isEmpty else { return nil }
        for file in packages.sorted(by: { $0.path < $1.path }) {
            guard let info = try? file.resourceValues(forKeys: keys), info.isRegularFile == true,
                  let size = info.fileSize, let date = info.contentModificationDate else { return nil }
            fields += [file.lastPathComponent, String(size), String(date.timeIntervalSince1970)]
        }
        let id = SHA256.hash(data: Data(fields.joined(separator: "\0").utf8)).map { String(format: "%02x", $0) }.joined()
        return paths.buildSeedsDirectory.appendingPathComponent("runtime/\(id)", isDirectory: true)
    }

    public func record(paths: KartoPaths, titleID: String, platform: PlatformTarget) throws {
        let tid = try BrandConfig.normalizeTitleID(titleID)
        let dir = paths.root.appendingPathComponent("build-records/\(tid)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: dir.appendingPathComponent("\(platform.rawValue).json"), options: .atomic)
    }
}

public struct RuntimeOffer: Decodable, Sendable, Identifiable {
    public struct Target: Decodable, Sendable {
        public let runtimeVersion, catalogVersion, engineId: String
    }
    struct Archive: Decodable, Sendable {
        let url, sha256: String
        let size: Int
    }
    public let id: String
    public let target: Target
    let missing: [Archive]
}

private struct RuntimeSelection: Decodable, Sendable {
    struct Pointer: Codable, Sendable {
        let active, highest: String
        let previous: String?
    }
    let snapshot: RuntimeSnapshot
    let pointer: Pointer
    let recovered: Bool
    let observation: String
    let validUntil: Int64?
}

/// Rust validates the same signed bytes and ZIP format as the Windows host.
/// Only this native client can publish the proposed pointer, under the U3 lease.
public struct ManagedRuntime: Sendable {
    public let paths: KartoPaths
    private let source: any UpdateSource
    private let runner: any CommandRunning
    private let version: String
    private let helper: URL?
    private let enabled: Bool
    private var directory: URL { paths.root.appendingPathComponent("runtimes/macos-arm64") }
    private var active: URL { directory.appendingPathComponent("active.json") }
    public var hasPointer: Bool { FileManager.default.fileExists(atPath: active.path) }

    public init(paths: KartoPaths) {
        let file = CompatibilityCatalog.resolveResourceBundle().url(forResource: "runtime-keys", withExtension: "json")
        let keys = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(UpdateKeys.self, from: $0) }
        self.init(paths: paths, version: Bundle.main.object(forInfoDictionaryKey: "KartoReleaseVersion") as? String ?? "dev",
                  helper: Bundle.main.url(forAuxiliaryExecutable: "karto-runtime"),
                  enabled: MacHostArchitecture.current == .arm64 && keys?.count == 3 && keys?.values.allSatisfy { !$0.isEmpty } == true,
                  source: DesktopUpdateSource(), runner: SystemCommandRunner())
    }

    init(paths: KartoPaths, version: String, helper: URL?, enabled: Bool,
         source: any UpdateSource, runner: any CommandRunning) {
        self.paths = paths
        self.version = version
        self.helper = helper
        self.enabled = enabled
        self.source = source
        self.runner = runner
    }

    private func run<T: Decodable>(_ action: String, feed: Data? = nil, id: String? = nil) async throws -> T {
        guard enabled, let helper else { throw UpdateError.unsupported }
        var args = [paths.root.path, version, action]
        let scratch = directory.appendingPathComponent(UUID().uuidString)
        defer { if feed != nil { try? FileManager.default.removeItem(at: scratch) } }
        if let feed {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try feed.write(to: scratch, options: .withoutOverwriting)
            args.append(scratch.path)
        }
        if let id { args.append(id) }
        let result = await runner.run(executable: helper.path, arguments: args, timeoutSeconds: 180)
        guard result.succeeded else { throw result.exitCode == 2 ? UpdateError.unsupported : UpdateError.invalid }
        return try JSONDecoder().decode(T.self, from: Data(result.stdout.utf8))
    }

    private func fetch() async throws -> Data {
        guard enabled, helper != nil else { throw UpdateError.unsupported }
        return try await source.get("https://wufulin.github.io/Karto/updates/v1/runtime-macos-arm64.json", limit: 1 << 20)
    }

    public func check() async throws -> RuntimeOffer { try await run("check", feed: fetch()) }

    private func commit(_ selection: RuntimeSelection) throws -> RuntimeSnapshot {
        try Task.checkCancellation()
        _ = try CompatibilityCatalog.load(from: selection.snapshot.directory.appendingPathComponent("design/profiles_index.json"))
        // Serialize only the revision record with the validator's check writer.
        let fd = open(directory.appendingPathComponent("observed.lock").path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw UpdateError.state }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw UpdateError.busy }
        let head = try Data(contentsOf: directory.appendingPathComponent("observed.json"))
        let digest = SHA256.hash(data: head).map { String(format: "%02x", $0) }.joined()
        guard digest == selection.observation, selection.recovered || (selection.validUntil ?? 0) > Int64(Date().timeIntervalSince1970) else { throw UpdateError.changed }
        try JSONEncoder().encode(selection.pointer).write(to: active, options: .atomic)
        return selection.snapshot
    }

    public func current() async throws -> RuntimeSnapshot? {
        guard hasPointer else { return nil }
        let result: RuntimeSelection = try await run("current")
        if !result.recovered { return result.snapshot }
        let lease = try OperationCoordinator(paths: paths).acquire(.runtimeSwitch)
        defer { lease.release() }
        let fresh: RuntimeSelection = try await run("current")
        return fresh.recovered ? try commit(fresh) : fresh.snapshot
    }

    public func workspace(for snapshot: RuntimeSnapshot) async throws -> RuntimeSnapshot {
        let selection: RuntimeSelection = try await run("work")
        let work = selection.snapshot
        guard !selection.recovered, selection.pointer.active == snapshot.directory.lastPathComponent,
              work.engineId == snapshot.engineId, work.stampKey == snapshot.stampKey,
              work.runtimeVersion == snapshot.runtimeVersion, work.catalogVersion == snapshot.catalogVersion else {
            try? FileManager.default.removeItem(at: work.directory)
            throw UpdateError.changed
        }
        return work
    }

    public func rollback() async throws -> RuntimeSnapshot {
        let lease = try OperationCoordinator(paths: paths).acquire(.runtimeSwitch)
        defer { lease.release() }
        return try await commit(run("rollback"))
    }

    public func install(_ confirmed: RuntimeOffer, python: String) async throws -> RuntimeSnapshot {
        let raw = try await fetch()
        let offer: RuntimeOffer = try await run("check", feed: raw)
        guard offer.id == confirmed.id else { throw UpdateError.changed }
        for part in offer.missing {
            let bytes = try await source.get(part.url, limit: part.size)
            let sha = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard bytes.count == part.size, sha == part.sha256 else { throw UpdateError.invalid }
            try bytes.write(to: directory.appendingPathComponent(sha), options: .atomic)
        }
        let staged: RuntimeSnapshot = try await run("stage", feed: raw, id: confirmed.id)
        defer {
            if staged.directory.lastPathComponent.hasPrefix("work-") {
                try? FileManager.default.removeItem(at: staged.directory)
            }
        }
        try await probe(staged, python: python)
        try Task.checkCancellation()
        let lease = try OperationCoordinator(paths: paths).acquire(.runtimeSwitch)
        defer { lease.release() }
        let selection: RuntimeSelection = try await run("proposal", feed: fetch(), id: confirmed.id)
        guard selection.pointer.active == confirmed.id else { throw UpdateError.changed }
        return try commit(selection)
    }

    private func probe(_ snapshot: RuntimeSnapshot, python: String) async throws {
        func check(_ tool: String, _ args: [String]) async throws {
            let result = await runner.run(executable: tool, arguments: args, workingDirectory: snapshot.directory, timeoutSeconds: 20)
            guard result.succeeded else { throw UpdateError.system }
        }
        try await check(python, ["-I", "-B", "-c", """
            import pathlib,sys
            if sys.version_info < (3,12): sys.exit(1)
            for p in list(pathlib.Path('engine/scripts').glob('build_*_from_nsp.py')) + list(pathlib.Path('engine/dm/android/tools').glob('*.py')):
                compile(p.read_bytes(), str(p), 'exec')
            """])
        try await check("/bin/bash", ["-n", "ios-shell/build_shell.sh"])
        for file in ["dm/tools/nx_extract_bin/nx_extract", "dm/gfx/tools/dmsh_xlate_bin/dmsh_xlate",
                     "dm/gfx/tools/spirv_cross_bin/spirv-cross"] {
            let path = snapshot.directory.appendingPathComponent("engine/\(file)").path
            try await check("/usr/bin/lipo", [path, "-verify_arch", "arm64"])
            try await check("/usr/bin/codesign", ["--verify", "--strict", "-R", "anchor apple generic", path])
            try await check("/usr/sbin/spctl", ["--assess", "--type", "execute", path])
            try await check(path, [file.hasSuffix("spirv-cross") ? "--help" : "--source-sha"])
        }
    }
}
