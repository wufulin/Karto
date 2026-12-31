import Foundation
import KartoCore
import XCTest

final class Stage4AppIconExportTests: XCTestCase {
    private var tmpDir: URL!

    override func setUpWithError() throws {
        tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-stage4-core-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tmpDir { try? FileManager.default.removeItem(at: tmpDir) }
    }

    func testExportPipelinePassesFallbackIconByDefaultAndCustomIconWhenSpecified() throws {
        let paths = KartoPaths(root: tmpDir.appendingPathComponent("Karto", isDirectory: true))
        try paths.ensureBaseDirectories()

        // Fake repo root matching locked karto-engine@c3396c3a (build_ipa supports --icon/--fallback-icon, build_android does not yet)
        let repo = tmpDir.appendingPathComponent("repo", isDirectory: true)
        let scriptsDir = repo.appendingPathComponent("engine/scripts", isDirectory: true)
        try FileManager.default.createDirectory(at: scriptsDir, withIntermediateDirectories: true)
        try Data("p.add_argument('--icon')\np.add_argument('--fallback-icon')\n".utf8)
            .write(to: scriptsDir.appendingPathComponent("build_ipa_from_nsp.py"))
        try Data("p.add_argument('--game-apk')\n".utf8)
            .write(to: scriptsDir.appendingPathComponent("build_android_from_nsp.py"))

        let srcDir = tmpDir.appendingPathComponent("game", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let fallbackIcon = tmpDir.appendingPathComponent("fallback-cover.png")
        let customIcon = tmpDir.appendingPathComponent("custom-icon.png")
        try Data([1, 2, 3]).write(to: fallbackIcon)
        try Data([4, 5, 6]).write(to: customIcon)

        let runner = ExportPipelineRunner(paths: paths, repoRoot: repo)
        let tc = ResolvedToolchainPaths(pythonPath: "/usr/bin/python3")

        // 1. Default mode: fallback icon only -> --fallback-icon on Mac & iOS, nothing unsupported on Android
        let defaultReq = ExportBuildRequest(
            titleID: "0100F2C0115B6000",
            displayName: "TotK",
            sourceDirectory: srcDir,
            switchGeneration: .switch1,
            requiresProdKeys: false,
            platforms: [.macOS, .iOS, .android],
            macEngine: .generic,
            androidExportOnly: true,
            androidExternalRomfs: false,
            targetDeviceSerial: nil,
            targetDeviceName: nil,
            exportRootDirectory: paths.exportsDirectory,
            fallbackAppIconURL: fallbackIcon
        )

        let macDefault = try runner.commandForPlatform(.macOS, request: defaultReq, toolchain: tc)
        XCTAssertTrue(macDefault.arguments.contains("--fallback-icon"))
        XCTAssertTrue(macDefault.arguments.contains(fallbackIcon.path))
        XCTAssertFalse(macDefault.arguments.contains("--icon"))

        let iosDefault = try runner.commandForPlatform(.iOS, request: defaultReq, toolchain: tc)
        XCTAssertTrue(iosDefault.arguments.contains("--fallback-icon"))
        XCTAssertTrue(iosDefault.arguments.contains(fallbackIcon.path))
        XCTAssertFalse(iosDefault.arguments.contains("--icon"))

        let androidDefault = try runner.commandForPlatform(.android, request: defaultReq, toolchain: tc)
        XCTAssertFalse(androidDefault.arguments.contains("--fallback-icon"))
        XCTAssertFalse(androidDefault.arguments.contains("--icon"))

        // 2. Custom app icon explicitly set -> --icon overrides --fallback-icon on Mac & iOS
        let customReq = ExportBuildRequest(
            titleID: "0100F2C0115B6000",
            displayName: "TotK",
            sourceDirectory: srcDir,
            switchGeneration: .switch1,
            requiresProdKeys: false,
            platforms: [.macOS, .iOS, .android],
            macEngine: .generic,
            androidExportOnly: true,
            androidExternalRomfs: false,
            targetDeviceSerial: nil,
            targetDeviceName: nil,
            exportRootDirectory: paths.exportsDirectory,
            customAppIconURL: customIcon,
            fallbackAppIconURL: fallbackIcon
        )

        let macCustom = try runner.commandForPlatform(.macOS, request: customReq, toolchain: tc)
        XCTAssertTrue(macCustom.arguments.contains("--icon"))
        XCTAssertTrue(macCustom.arguments.contains(customIcon.path))
        XCTAssertFalse(macCustom.arguments.contains("--fallback-icon"))

        let iosCustom = try runner.commandForPlatform(.iOS, request: customReq, toolchain: tc)
        XCTAssertTrue(iosCustom.arguments.contains("--icon"))
        XCTAssertTrue(iosCustom.arguments.contains(customIcon.path))
        XCTAssertFalse(iosCustom.arguments.contains("--fallback-icon"))

        let androidUnsupported = try runner.commandForPlatform(.android, request: customReq, toolchain: tc)
        XCTAssertFalse(androidUnsupported.arguments.contains("--icon"))

        // 3. When a future karto-engine build_android_from_nsp.py advertises --icon / --fallback-icon, it is forwarded automatically
        try Data("p.add_argument('--game-apk')\np.add_argument('--icon')\np.add_argument('--fallback-icon')\n".utf8)
            .write(to: scriptsDir.appendingPathComponent("build_android_from_nsp.py"))
        let androidSupportedCustom = try runner.commandForPlatform(.android, request: customReq, toolchain: tc)
        XCTAssertTrue(androidSupportedCustom.arguments.contains("--icon"))
        XCTAssertTrue(androidSupportedCustom.arguments.contains(customIcon.path))

        let androidSupportedFallback = try runner.commandForPlatform(.android, request: defaultReq, toolchain: tc)
        XCTAssertTrue(androidSupportedFallback.arguments.contains("--fallback-icon"))
        XCTAssertTrue(androidSupportedFallback.arguments.contains(fallbackIcon.path))
    }

    func testStorageManagerProtectsPersonalCoversAndPersonalAppIcons() throws {
        let paths = KartoPaths(root: tmpDir.appendingPathComponent("Karto", isDirectory: true))
        try paths.ensureBaseDirectories()
        try FileManager.default.createDirectory(at: paths.personalCoversDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: paths.personalAppIconsDirectory, withIntermediateDirectories: true)

        let tid = "0100F2C0115B6000"
        let cachedBanner = paths.coversDirectory.appendingPathComponent("\(tid)-banner.jpg")
        let personalCover = paths.personalCoversDirectory.appendingPathComponent("11111111-2222-3333-4444-555555555555.jpg")
        let personalIcon = paths.personalAppIconsDirectory.appendingPathComponent("aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee.png")
        try Data([1, 2, 3]).write(to: cachedBanner)
        try Data([4, 5, 6]).write(to: personalCover)
        try Data([7, 8, 9]).write(to: personalIcon)

        let mgr = StorageManager(paths: paths)
        let descriptor = StorageGameDescriptor(
            titleID: tid,
            title: "TotK",
            macAppPath: nil,
            androidExportDir: nil,
            sourcePaths: []
        )
        let result = try mgr.freeSpace(descriptor: descriptor, selectedPartIDs: [.coverCache], isBusy: false)
        XCTAssertEqual(result.removedParts, [.coverCache])
        XCTAssertFalse(FileManager.default.fileExists(atPath: cachedBanner.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: personalCover.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: personalIcon.path))

        // Direct runtime barrier must reject personal-covers/, personal-app-icons/, and titledb/
        XCTAssertThrowsError(try mgr.validateDeletableURL(personalCover))
        XCTAssertThrowsError(try mgr.validateDeletableURL(personalIcon))
        XCTAssertThrowsError(try mgr.validateDeletableURL(paths.titleDBDirectory.appendingPathComponent("HK.zh-index.json")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: personalIcon.path))
    }
}
