import KartoCore
import KartoModel
import Foundation
import XCTest

@MainActor
final class PhaseE3TurnipModelTests: XCTestCase {
    private func makeArm64So(at url: URL) throws {
        var bytes = [UInt8](repeating: 0, count: 96)
        bytes[0] = 0x7F; bytes[1] = 0x45; bytes[2] = 0x4C; bytes[3] = 0x46
        bytes[4] = 2; bytes[5] = 1; bytes[6] = 1
        bytes[16] = 3; bytes[18] = 183
        try Data(bytes).write(to: url)
    }

    func testExportSessionAutoBlocksTurnipOnLiveMaliInstallButAllowsExportOnlyAndAdreno() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-e3-model-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let paths = KartoPaths(root: tmp.appendingPathComponent("data", isDirectory: true))
        try paths.ensureBaseDirectories()

        let maliDeviceStore = AndroidDeviceStore(paths: paths)
        maliDeviceStore.applySimulatedState(.ready(AndroidDeviceInfo(
            serial: "3B169C0062X00000",
            displayName: "OPPO Find X10",
            shortName: "Find X10",
            soc: "MT6993",
            androidVersion: "17",
            gpuModel: "Mali-G1-Ultra MC12",
            gpuVendor: .mali,
            freeDataBytes: 150 * 1024 * 1024 * 1024
        )))
        XCTAssertEqual(maliDeviceStore.activeDevice?.gpuVendor, .mali)

        let library = LibraryStore(paths: paths)
        let engineStatus = EngineStatusStore(paths: paths, repoRoot: nil)
        let session = ExportSessionStore(paths: paths, library: library, engineStatus: engineStatus, deviceStore: maliDeviceStore)

        let drvURL = tmp.appendingPathComponent("vulkan.adreno.so")
        try makeArm64So(at: drvURL)
        XCTAssertTrue(session.selectTurnipDriver(at: drvURL))
        XCTAssertNotNil(session.androidTurnipDriver)

        // Installing directly to Mali device -> auto-blocked (effective URL is nil)
        session.androidExportOnly = false
        XCTAssertTrue(session.isTurnipBlockedByTargetDevice)
        XCTAssertNil(session.effectiveAndroidTurnipDriverURL)

        // Switching to "只导出文件" -> unblocked so user can pack an APK for another Snapdragon device
        session.androidExportOnly = true
        XCTAssertFalse(session.isTurnipBlockedByTargetDevice)
        XCTAssertEqual(session.effectiveAndroidTurnipDriverURL, drvURL.standardizedFileURL)

        // Connected Adreno device -> unblocked even in live-install mode
        let adrenoDeviceStore = AndroidDeviceStore(paths: paths)
        adrenoDeviceStore.applySimulatedState(.ready(AndroidDeviceInfo(
            serial: "SNAPDRAGON8ELITE",
            displayName: "Snapdragon Test Phone",
            shortName: "SD8E",
            soc: "SM8750",
            androidVersion: "16",
            gpuModel: "Adreno (TM) 830",
            gpuVendor: .adreno,
            freeDataBytes: 150 * 1024 * 1024 * 1024
        )))
        XCTAssertEqual(adrenoDeviceStore.activeDevice?.gpuVendor, .adreno)
        let adrenoSession = ExportSessionStore(paths: paths, library: library, engineStatus: engineStatus, deviceStore: adrenoDeviceStore)
        XCTAssertTrue(adrenoSession.selectTurnipDriver(at: drvURL))
        adrenoSession.androidExportOnly = false
        XCTAssertFalse(adrenoSession.isTurnipBlockedByTargetDevice)
        XCTAssertEqual(adrenoSession.effectiveAndroidTurnipDriverURL, drvURL.standardizedFileURL)
    }
}
