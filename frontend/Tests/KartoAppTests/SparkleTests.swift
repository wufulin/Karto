import XCTest
@testable import KartoApp
@testable import KartoCore
import KartoModel

final class SparkleTests: XCTestCase {
    func testFormalLocationOnly() {
        let id = BrandConfig.macLauncherBundleID
        let path = "/Applications/Karto.app"
        XCTAssertTrue(InstalledLauncher.eligible(path: path, writable: true, readOnly: false, bundleID: id))
        for (name, writable, readOnly, bundle) in [
            (path, true, true, id), (path, false, false, id), (path, true, false, "wrong"),
            ("/Volumes/Karto/Karto.app", true, false, id), ("/tmp/Karto.app", true, false, id)
        ] {
            XCTAssertFalse(InstalledLauncher.eligible(path: name, writable: writable, readOnly: readOnly, bundleID: bundle))
        }
    }

    @MainActor
    func testManualBridgeAndSheetProtection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = AppStore(paths: KartoPaths(root: root))
        let updates = UpdateStore(client: StableUpdate(paths: app.paths))
        let driver = SparkleInstaller(app: app, updates: updates)
        updates.installer = driver
        XCTAssertFalse(updates.canInstall)
        XCTAssertTrue(driver.allowTermination())
        app.exportSession.showSigningKeyModal = true
        XCTAssertTrue(app.blocksInstall)
        app.exportSession.showSigningKeyModal = false
        app.deviceStore.showUsbGuideSheet = true
        app.saveCenterSheetGameID = "demo"
        app.freeSpaceSheetGameID = "demo"
        XCTAssertFalse(app.blocksInstall)
        app.closeInformationalSheets()
        XCTAssertFalse(app.deviceStore.showUsbGuideSheet)
        XCTAssertNil(app.saveCenterSheetGameID)
        XCTAssertNil(app.freeSpaceSheetGameID)
        updates.showInstall(.confirm)
        updates.check()
        XCTAssertEqual(updates.installation, .confirm)
        updates.dismiss()
        XCTAssertTrue(updates.visible)
        updates.showInstall(.cancelled)
        updates.dismiss()
        XCTAssertFalse(updates.visible)
    }
}
