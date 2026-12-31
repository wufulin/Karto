import Foundation
import KartoCore
import KartoModel
import XCTest

@MainActor
final class BilingualModelTests: XCTestCase {
    func testAppStorePersistsAndSwitchesLanguageLive() throws {
        let prevPref = KartoL10n.selectedPreference
        defer { _ = KartoL10n.setLanguage(prevPref) }

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-model-lang-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let paths = KartoPaths(root: tmp)
        let store = AppStore(paths: paths, repoRoot: repoRoot)
        store.bootstrap(startDevicePolling: false)

        let initialRev = store.languageRevision
        store.setLanguage(.en, persist: true)
        XCTAssertEqual(store.uiLanguage, .en)
        XCTAssertEqual(store.resolvedLanguage, .en)
        XCTAssertEqual(KartoL10n.current, .en)
        XCTAssertEqual(store.languageRevision, initialRev + 1)
        XCTAssertEqual(LibraryFilterGroup.all.title, "All")
        XCTAssertEqual(LibraryFilterGroup.macPlayable.title, "Playable on Mac")

        // Verify persistence and fresh-launch restore
        let reloaded = AppStore(paths: paths, repoRoot: repoRoot)
        reloaded.applyLaunchLanguage()
        XCTAssertEqual(reloaded.uiLanguage, .en)
        XCTAssertEqual(reloaded.resolvedLanguage, .en)

        // Switch to Simplified Chinese
        reloaded.setLanguage(.zhHans, persist: true)
        XCTAssertEqual(reloaded.resolvedLanguage, .zhHans)
        XCTAssertEqual(LibraryFilterGroup.all.title, "全部")
        XCTAssertEqual(LibraryFilterGroup.macPlayable.title, "Mac 可玩")
    }

    func testEnvironmentOverrideWinsOverSavedPreferencesDuringBootstrap() throws {
        let prevPref = KartoL10n.selectedPreference
        defer { _ = KartoL10n.setLanguage(prevPref) }

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-model-lang-env-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let paths = KartoPaths(root: tmp)
        try paths.ensureBaseDirectories()
        let km = KeystoreManager(paths: paths)
        try km.savePreferences(KartoPreferences(automaticArtworkMatching: false, uiLanguage: .zhHans))

        let store = AppStore(paths: paths, repoRoot: repoRoot)
        let env = ["KARTO_LANG": "en"]
        store.applyLaunchLanguage(preferredLanguages: ["zh-Hans-CN"], environment: env)
        XCTAssertEqual(store.resolvedLanguage, .en)

        // Calling bootstrap() afterwards must preserve KARTO_LANG=en instead of clobbering it with saved zh-Hans.
        store.bootstrap(startDevicePolling: false, fetchArtwork: false, environment: env)
        XCTAssertEqual(store.resolvedLanguage, .en)
        XCTAssertEqual(KartoL10n.current, .en)
    }
}
