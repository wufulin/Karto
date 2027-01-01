import XCTest
@testable import KartoCore

final class ManagedRuntimeTests: XCTestCase {
    func testQueueUsesOnlySelectedFilesAndCompatibleInputs() throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let paths = KartoPaths(root: temp)
        try paths.ensureBaseDirectories()
        let work = temp.appendingPathComponent("workspace")
        func write(_ file: URL, _ body: String) throws {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(body.utf8).write(to: file)
        }
        let dex = work.appendingPathComponent("tools/dex_template/classes.dex")
        try write(dex, "test")
        try write(work.appendingPathComponent("engine/.runtime-patches.json"), "[]")
        let fake = temp.appendingPathComponent("external.dex")
        try write(fake, "unrelated")
        let tid = "0100A3501946E000"
        let source = temp.appendingPathComponent("inputs")
        let input = source.appendingPathComponent("game.nsp")
        try write(input, "synthetic")
        func snapshot(_ revision: String) -> RuntimeSnapshot {
            RuntimeSnapshot(root: work.path, launcherVersion: "1.0.0", runtimeVersion: revision, catalogVersion: "1.1.0",
                            engineId: String(repeating: "a", count: 40) + "-bbbbbbbbbbbb",
                            stampKey: String(repeating: "b", count: 64), cacheFormat: 1)
        }
        let first = snapshot("1.0.0")
        XCTAssertTrue(first.syncState.isReady)
        let report = ToolchainProbe(paths: paths, runtime: first)
        XCTAssertEqual(report.findDexTemplate(env: ["KARTO_DEX_TEMPLATE": fake.path]), dex.path)
        let request = ExportBuildRequest(titleID: tid, displayName: "Synthetic", sourceDirectory: source,
            switchGeneration: .switch1, requiresProdKeys: true, platforms: [.macOS, .android, .iOS], macEngine: .generic,
            androidExportOnly: true, androidExternalRomfs: false, targetDeviceSerial: nil, targetDeviceName: nil,
            exportRootDirectory: paths.exportsDirectory, iosExportOnly: true)
        let runner = ExportPipelineRunner(paths: paths, repoRoot: temp, runtime: first)
        let tools = ResolvedToolchainPaths(pythonPath: "/test/python")
        XCTAssertEqual(runner.buildEnvironment(toolchain: tools)["KARTO_DEX_TEMPLATE"], dex.path)
        try write(paths.buildSeedDirectory(for: tid).appendingPathComponent("seed.json"), "{}")
        for platform in request.platforms {
            let cmd = try runner.commandForPlatform(platform, request: request, toolchain: tools)
            XCTAssertTrue(cmd.arguments.contains { $0.hasPrefix(work.path + "/engine/scripts/") })
            XCTAssertFalse(cmd.reusedSeed)
        }
        let seed = try XCTUnwrap(first.seedRoot(paths: paths, request: request, platform: .android)).appendingPathComponent(tid)
        try write(seed.appendingPathComponent("seed.json"),
                  "{\"schema\":1,\"title_id\":\"\(tid)\",\"pkg_ver\":\"v1\",\"versions\":{\"v1\":{}}}")
        XCTAssertFalse(runner.resolvedInputDirectory(for: request, platform: .android).reusedSeed)
        try write(seed.appendingPathComponent("extract/v1/ExeFS/main"), "test")
        try write(seed.appendingPathComponent("extract/v1/RomFS.img"), "test")
        XCTAssertTrue(runner.resolvedInputDirectory(for: request, platform: .android).reusedSeed)
        XCTAssertFalse(runner.resolvedInputDirectory(for: request, platform: .iOS).reusedSeed)
        let next = ExportPipelineRunner(paths: paths, repoRoot: temp, runtime: snapshot("1.0.1"))
        XCTAssertFalse(next.resolvedInputDirectory(for: request, platform: .android).reusedSeed)
        try write(input, "modified synthetic")
        XCTAssertFalse(runner.resolvedInputDirectory(for: request, platform: .android).reusedSeed)
        try first.record(paths: paths, titleID: tid, platform: .android)
        let record = try Data(contentsOf: temp.appendingPathComponent("build-records/\(tid)/android.json"))
        XCTAssertEqual(try JSONDecoder().decode(RuntimeSnapshot.self, from: record), first)
    }

    func testExportLeaseBlocksRuntimeRollbackBeforeStateAccess() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let paths = KartoPaths(root: dir)
        let lease = try OperationCoordinator(paths: paths).acquire(.export)
        defer { lease.release() }
        do {
            _ = try await ManagedRuntime(paths: paths).rollback()
            XCTFail("Rollback raced an export")
        } catch UpdateError.busy {}
    }
}
