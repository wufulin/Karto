import KartoCore
import Foundation
import XCTest

final class PhaseE3TurnipTests: XCTestCase {
    private func makeSyntheticElf64SharedObject(machine: UInt16 = 183, type: UInt16 = 3) -> Data {
        var bytes = [UInt8](repeating: 0, count: 128)
        bytes[0] = 0x7F
        bytes[1] = 0x45 // 'E'
        bytes[2] = 0x4C // 'L'
        bytes[3] = 0x46 // 'F'
        bytes[4] = 2    // ELFCLASS64
        bytes[5] = 1    // ELFDATA2LSB
        bytes[6] = 1    // EV_CURRENT
        bytes[16] = UInt8(type & 0xFF)
        bytes[17] = UInt8((type >> 8) & 0xFF)
        bytes[18] = UInt8(machine & 0xFF)
        bytes[19] = UInt8((machine >> 8) & 0xFF)
        return Data(bytes)
    }

    private func buildZipArchive(in dir: URL, archiveName: String, storedOnly: Bool, files: [(String, Data)]) throws -> URL {
        let stage = dir.appendingPathComponent("stage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        var relNames: [String] = []
        for (name, content) in files {
            let fileURL = stage.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: fileURL)
            relNames.append(name)
        }
        let outZip = dir.appendingPathComponent(archiveName)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        proc.currentDirectoryURL = stage
        proc.arguments = (storedOnly ? ["-0", "-q", outZip.path] : ["-6", "-q", outZip.path]) + relNames
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)
        return outZip
    }

    func testTurnipValidatorAcceptsStoredAndDeflatedAdpkgZipAndStandaloneArm64So() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-e3-core-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let arm64So = makeSyntheticElf64SharedObject(machine: 183)
        let rawURL = tmp.appendingPathComponent("vulkan.adreno.so")
        try arm64So.write(to: rawURL)
        let rawInfo = try TurnipDriverValidator.inspect(at: rawURL)
        XCTAssertEqual(rawInfo.libraryName, "vulkan.adreno.so")
        XCTAssertEqual(rawInfo.byteCount, 128)

        let metaJSON = Data("""
        {
          "schemaVersion": 1,
          "name": "Mesa Turnip",
          "vendor": "Mesa",
          "driverVersion": "25.1.0-R2",
          "minApi": 30,
          "libraryName": "libvulkan_freedreno.so"
        }
        """.utf8)

        for (idx, stored) in [true, false].enumerated() {
            let zipURL = try buildZipArchive(
                in: tmp,
                archiveName: "turnip-\(idx).adpkg.zip",
                storedOnly: stored,
                files: [
                    ("meta.json", metaJSON),
                    ("libvulkan_freedreno.so", arm64So),
                ]
            )
            let info = try TurnipDriverValidator.inspect(at: zipURL)
            XCTAssertEqual(info.displayName, "Mesa Turnip")
            XCTAssertEqual(info.driverVersion, "25.1.0-R2")
            XCTAssertEqual(info.vendor, "Mesa")
            XCTAssertEqual(info.minApi, 30)
            XCTAssertEqual(info.libraryName, "libvulkan_freedreno.so")
            XCTAssertEqual(info.byteCount, 128)
            XCTAssertTrue(info.summaryText.contains("Mesa Turnip"))
            XCTAssertTrue(info.summaryText.contains("libvulkan_freedreno.so"))
        }
    }

    func testTurnipValidatorRejectsX86DriverAndMissingLibrary() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-e3-reject-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let x64URL = tmp.appendingPathComponent("libvulkan_x86_64.so")
        try makeSyntheticElf64SharedObject(machine: 62).write(to: x64URL)
        XCTAssertThrowsError(try TurnipDriverValidator.inspect(at: x64URL)) { err in
            XCTAssertEqual(err as? TurnipDriverError, .wrongArchitecture(foundMachine: 62))
        }

        let brokenZip = try buildZipArchive(
            in: tmp,
            archiveName: "broken.adpkg.zip",
            storedOnly: false,
            files: [("meta.json", Data(#"{"name":"Broken","libraryName":"missing.so"}"#.utf8))]
        )
        XCTAssertThrowsError(try TurnipDriverValidator.inspect(at: brokenZip)) { err in
            guard case .missingDriverLibrary? = err as? TurnipDriverError else {
                XCTFail("Expected missingDriverLibrary, got \(err)")
                return
            }
        }
    }

    func testExportPipelineRunnerPassesVkDriverArgumentWhenConfigured() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-e3-cmd-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let paths = KartoPaths(root: tmp.appendingPathComponent("data", isDirectory: true))
        let runner = ExportPipelineRunner(paths: paths, repoRoot: tmp.appendingPathComponent("repo", isDirectory: true))
        let drvURL = tmp.appendingPathComponent("turnip-25.1.0.adpkg.zip")
        let req = ExportBuildRequest(
            titleID: "0100A3501946E000",
            displayName: "OCTOPATH TRAVELER II",
            sourceDirectory: tmp.appendingPathComponent("src", isDirectory: true),
            switchGeneration: .switch1,
            requiresProdKeys: false,
            platforms: [.android],
            macEngine: .generic,
            androidExportOnly: true,
            androidExternalRomfs: true,
            targetDeviceSerial: nil,
            targetDeviceName: nil,
            exportRootDirectory: tmp.appendingPathComponent("exports", isDirectory: true),
            androidTurnipDriverURL: drvURL
        )
        let tc = ResolvedToolchainPaths(pythonPath: "/usr/bin/python3", androidHome: "/opt/android-sdk")
        let cmd = try runner.commandForPlatform(.android, request: req, toolchain: tc)
        XCTAssertTrue(cmd.arguments.contains("--vk-driver"))
        XCTAssertTrue(cmd.arguments.contains(drvURL.path))
    }
}
