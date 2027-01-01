import Foundation
@testable import KartoCore
import KartoModel
import XCTest

@MainActor
final class RuntimeCatalogTests: XCTestCase {
    func testSwitchAndRestoreRefreshBadgesWithoutChangingLibraryOrExports() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let paths = KartoPaths(root: dir)
        try paths.ensureBaseDirectories()
        defer {
            CompatibilityCatalog.select(nil)
            try? FileManager.default.removeItem(at: dir)
        }
        let app = AppStore(paths: paths, includeSystemToolchains: false)
        let tid = "0100A3501946E000"
        let file = dir.appendingPathComponent("fixture [\(tid)].nsp")
        try Data("PFS0".utf8).write(to: file)
        XCTAssertEqual(app.library.importDroppedURLs([file]).count, 1)
        let disconnected = dir.appendingPathComponent("disconnected/fixture.apk")
        app.library.recordExportedArtifacts(titleID: tid, artifacts: .init(platform: .android, androidAPKURL: disconnected))
        let old = try Data(contentsOf: paths.catalogFile)
        XCTAssertTrue(try XCTUnwrap(app.library.entries.first).androidPlatformCompat.isVerifiedPlayable)

        let design = dir.appendingPathComponent("design")
        try FileManager.default.createDirectory(at: design, withIntermediateDirectories: true)
        let index = """
        {"schema":1,"engineCommit":"test","policy":"test","labels":{},"profiles":{},
         "summary":{"totalProfiles":0,"switch1Profiles":0,"switch2Profiles":0,"verifiedCounts":{}}}
        """
        try Data(index.utf8).write(to: design.appendingPathComponent("profiles_index.json"))
        let next = RuntimeSnapshot(root: dir.path, launcherVersion: "1.0.0", runtimeVersion: "1.0.1",
                                   catalogVersion: "1.0.2", engineId: "test", stampKey: "test", cacheFormat: 1)
        try app.engineStatus.selectRuntime(next)
        let game = try XCTUnwrap(app.library.entries.first)
        XCTAssertEqual(game.androidCompat.tier, .genericMode)
        XCTAssertEqual(game.androidPlatformCompat.tier, .genericMode)
        XCTAssertEqual(game.androidApkPath, disconnected.path)
        XCTAssertTrue(game.hasAndroidBuild)
        try app.engineStatus.selectRuntime(nil)
        XCTAssertTrue(try XCTUnwrap(app.library.entries.first).androidPlatformCompat.isVerifiedPlayable)
        XCTAssertEqual(try Data(contentsOf: paths.catalogFile), old)
    }
}
