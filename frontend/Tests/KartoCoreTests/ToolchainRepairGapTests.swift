import CryptoKit
import Foundation
import KartoCore
import XCTest

final class ToolchainRepairGapTests: XCTestCase {
    private var previousLanguage: AppLanguage = .zhHans

    override func setUp() {
        super.setUp()
        previousLanguage = KartoL10n.selectedPreference
        _ = KartoL10n.setLanguage(.zhHans)
    }

    override func tearDown() {
        _ = KartoL10n.setLanguage(previousLanguage)
        super.tearDown()
    }
    private final class RecordedCommands: @unchecked Sendable {
        private let lock = NSLock()
        var entries: [(executable: String, arguments: [String], environment: [String: String]?)] = []

        func append(_ executable: String, _ arguments: [String], _ environment: [String: String]?) {
            lock.lock()
            entries.append((executable, arguments, environment))
            lock.unlock()
        }
    }

    private struct ScriptedRunner: CommandRunning {
        let recorded: RecordedCommands
        let handler: @Sendable (String, [String], [String: String]?) -> CommandResult

        func run(
            executable: String,
            arguments: [String],
            environment: [String: String]?,
            workingDirectory: URL?,
            timeoutSeconds: TimeInterval?
        ) async -> CommandResult {
            recorded.append(executable, arguments, environment)
            return handler(executable, arguments, environment)
        }
    }

    private struct MockFetcher: ToolchainNetworkFetching {
        let dataByURL: [String: Data]
        let filesByURL: [String: Data]

        func fetchData(from url: URL) async throws -> Data {
            if let data = dataByURL[url.absoluteString] {
                return data
            }
            throw ToolchainInstallError.networkFailure("Mock URL not found: \(url.absoluteString)")
        }

        func downloadFile(from url: URL, to destination: URL) async throws {
            guard let data = filesByURL[url.absoluteString] else {
                throw ToolchainInstallError.networkFailure("Mock file not found: \(url.absoluteString)")
            }
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destination, options: [.atomic])
        }
    }

    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeTarGz(from sourceDir: URL, topFolderName: String?) throws -> Data {
        let tmp = try makeTempDir("karto-tar-src")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let out = tmp.appendingPathComponent("archive.tar.gz")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        if let top = topFolderName {
            let staged = tmp.appendingPathComponent(top, isDirectory: true)
            try FileManager.default.copyItem(at: sourceDir, to: staged)
            proc.arguments = ["-czf", out.path, "-C", tmp.path, top]
        } else {
            let items = try FileManager.default.contentsOfDirectory(atPath: sourceDir.path)
            proc.arguments = ["-czf", out.path, "-C", sourceDir.path] + items
        }
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)
        return try Data(contentsOf: out)
    }

    private func makeZip(from sourceDir: URL, topFolderName: String) throws -> Data {
        let tmp = try makeTempDir("karto-zip-src")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let staged = tmp.appendingPathComponent(topFolderName, isDirectory: true)
        try FileManager.default.copyItem(at: sourceDir, to: staged)
        let out = tmp.appendingPathComponent("archive.zip")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-c", "-k", "--keepParent", staged.path, out.path]
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)
        return try Data(contentsOf: out)
    }

    private func sha1Hex(_ data: Data) -> String {
        Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func sha512Hex(_ data: Data) -> String {
        SHA512.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func makeExecutable(_ url: URL, contents: String = "#!/bin/sh\nexit 0\n") throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    // MARK: - Gap 1 & 4: Official Metadata Parsing & Arch Selection

    func testOfficialMetadataParsersSelectCorrectMacOSArchitectureAndDigests() throws {
        let dotnetJSON = """
        {
          "latest-sdk": "10.0.405",
          "releases": [
            {
              "sdk": {
                "version": "10.0.405",
                "files": [
                  {"name": "dotnet-sdk-osx-x64.tar.gz", "rid": "osx-x64", "url": "https://builds.dotnet.microsoft.com/dotnet/Sdk/10.0.405/dotnet-sdk-10.0.405-osx-x64.tar.gz", "hash": "AAAA"},
                  {"name": "dotnet-sdk-osx-arm64.tar.gz", "rid": "osx-arm64", "url": "https://builds.dotnet.microsoft.com/dotnet/Sdk/10.0.405/dotnet-sdk-10.0.405-osx-arm64.tar.gz", "hash": "BBBB"}
                ]
              }
            }
          ]
        }
        """
        let armDotnet = try ToolchainInstaller.parseDotnet10Release(from: Data(dotnetJSON.utf8), arch: .arm64)
        XCTAssertEqual(armDotnet.url.lastPathComponent, "dotnet-sdk-10.0.405-osx-arm64.tar.gz")
        XCTAssertEqual(armDotnet.checksum, "bbbb")
        XCTAssertEqual(armDotnet.algorithm, .sha512)

        let x64Dotnet = try ToolchainInstaller.parseDotnet10Release(from: Data(dotnetJSON.utf8), arch: .x86_64)
        XCTAssertEqual(x64Dotnet.url.lastPathComponent, "dotnet-sdk-10.0.405-osx-x64.tar.gz")

        let jdkSum = "dfdde2116c13f8f6674d595753e70095f42085bf243195923e2e09d4c6cb06b8  microsoft-jdk-21.0.13.1-macos-aarch64.tar.gz\n"
        XCTAssertEqual(
            try ToolchainInstaller.parseMicrosoftJdk21Checksum(from: jdkSum),
            "dfdde2116c13f8f6674d595753e70095f42085bf243195923e2e09d4c6cb06b8"
        )

        let androidXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <sdk:sdk-repository xmlns:sdk="http://schemas.android.com/sdk/android/repo/repository2/03">
          <remotePackage path="cmdline-tools;latest">
            <archives>
              <archive>
                <complete><size>100</size><checksum>1111111111111111111111111111111111111111</checksum><url>commandlinetools-mac_x86_64-17093898_latest.zip</url></complete>
                <host-os>macosx</host-os><host-arch>x64</host-arch>
              </archive>
              <archive>
                <complete><size>100</size><checksum>2222222222222222222222222222222222222222</checksum><url>commandlinetools-mac_arm64-17093898_latest.zip</url></complete>
                <host-os>macosx</host-os><host-arch>aarch64</host-arch>
              </archive>
            </archives>
          </remotePackage>
        </sdk:sdk-repository>
        """
        let armAndroid = try ToolchainInstaller.parseAndroidCmdlineTools(from: Data(androidXML.utf8), arch: .arm64)
        XCTAssertEqual(armAndroid.url.lastPathComponent, "commandlinetools-mac_arm64-17093898_latest.zip")
        XCTAssertEqual(armAndroid.checksum, "2222222222222222222222222222222222222222")
        XCTAssertEqual(armAndroid.algorithm, .sha1)

        let x64Android = try ToolchainInstaller.parseAndroidCmdlineTools(from: Data(androidXML.utf8), arch: .x86_64)
        XCTAssertEqual(x64Android.url.lastPathComponent, "commandlinetools-mac_x86_64-17093898_latest.zip")

        let pyArm = ToolchainInstaller.pinnedStandalonePythonAsset(for: .arm64)
        XCTAssertEqual(pyArm.algorithm, .sha256)
        XCTAssertEqual(pyArm.checksum?.count, 64)
    }

    // MARK: - Gap 1: Checksum Mismatch Protection & Homebrew-Free Dotnet + XcodeGen Install

    func testDotnetAndXcodegenInstallWithoutHomebrewAndChecksumMismatchIsRejected() async throws {
        let tmp = try makeTempDir("karto-gap1")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let paths = KartoPaths(root: tmp)
        try paths.ensureBaseDirectories()

        // Build real test archives for dotnet & xcodegen
        let dotnetStage = try makeTempDir("karto-dotnet-stage")
        defer { try? FileManager.default.removeItem(at: dotnetStage) }
        try makeExecutable(dotnetStage.appendingPathComponent("dotnet"))
        try FileManager.default.createDirectory(
            at: dotnetStage.appendingPathComponent("host/fxr/10.0.405", isDirectory: true),
            withIntermediateDirectories: true
        )
        let dotnetArchive = try makeTarGz(from: dotnetStage, topFolderName: nil)
        let dotnetURL = "https://example.invalid/dotnet-sdk-10.0.405-osx-arm64.tar.gz"
        let dotnetJSON = """
        {"latest-sdk":"10.0.405","releases":[{"sdk":{"version":"10.0.405","files":[{"name":"dotnet-sdk-osx-arm64.tar.gz","rid":"osx-arm64","url":"\(dotnetURL)","hash":"\(sha512Hex(dotnetArchive))"}]}}]}
        """

        let xgStage = try makeTempDir("karto-xg-stage")
        defer { try? FileManager.default.removeItem(at: xgStage) }
        try makeExecutable(xgStage.appendingPathComponent("bin/xcodegen"))
        try FileManager.default.createDirectory(at: xgStage.appendingPathComponent("share/xcodegen"), withIntermediateDirectories: true)
        let xgArchive = try makeZip(from: xgStage, topFolderName: "xcodegen")

        // 1. Corrupt hash must fail and never create dotnet dir
        let badJSON = dotnetJSON.replacingOccurrences(of: sha512Hex(dotnetArchive), with: String(repeating: "0", count: 128))
        let badFetcher = MockFetcher(
            dataByURL: [ToolchainInstaller.dotnet10MetadataURL.absoluteString: Data(badJSON.utf8)],
            filesByURL: [dotnetURL: dotnetArchive]
        )
        let badProbe = ToolchainProbe(
            paths: paths,
            fetcher: badFetcher,
            architecture: .arm64,
            includeSystemPaths: false
        )
        let badRes = await badProbe.runFix(.installDotnet10)
        XCTAssertFalse(badRes.succeeded)
        XCTAssertTrue(badRes.stderr.contains("校验失败"))
        XCTAssertNil(badProbe.findDotnet10(env: [:]))

        // 2. Valid downloads install cleanly without Homebrew
        let goodFetcher = MockFetcher(
            dataByURL: [ToolchainInstaller.dotnet10MetadataURL.absoluteString: Data(dotnetJSON.utf8)],
            filesByURL: [
                dotnetURL: dotnetArchive,
                ToolchainInstaller.xcodegenReleaseZipURL.absoluteString: xgArchive,
            ]
        )
        let probe = ToolchainProbe(
            paths: paths,
            fetcher: goodFetcher,
            architecture: .arm64,
            includeSystemPaths: false
        )
        let dotnetRes = await probe.runFix(.installDotnet10)
        XCTAssertTrue(dotnetRes.succeeded, dotnetRes.combinedOutput)
        let foundDotnet = probe.findDotnet10(env: [:])
        XCTAssertEqual(foundDotnet, paths.toolchainsDirectory.appendingPathComponent("dotnet/dotnet").path)

        let xgRes = await probe.runFix(.installXcodegen)
        XCTAssertTrue(xgRes.succeeded, xgRes.combinedOutput)
        let foundXcodegen = probe.findXcodegen()
        XCTAssertEqual(foundXcodegen, paths.toolchainsDirectory.appendingPathComponent("xcodegen/bin/xcodegen").path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: paths.toolchainsDirectory.appendingPathComponent("xcodegen/share/xcodegen").path))

        // 3. ExportPipelineRunner sets self-contained DOTNET_ROOT (not .../libexec), PATH for xcodegen, and DEVELOPER_DIR
        let runner = ExportPipelineRunner(paths: paths, repoRoot: tmp)
        let resolved = ResolvedToolchainPaths(
            dotnetPath: foundDotnet,
            xcodegenPath: foundXcodegen,
            developerDir: "/Applications/Xcode.app/Contents/Developer"
        )
        let env = runner.buildEnvironment(toolchain: resolved)
        XCTAssertEqual(env["DOTNET_ROOT"], paths.toolchainsDirectory.appendingPathComponent("dotnet").path)
        XCTAssertTrue((env["PATH"] ?? "").contains(paths.toolchainsDirectory.appendingPathComponent("xcodegen/bin").path))
        XCTAssertEqual(env["DEVELOPER_DIR"], "/Applications/Xcode.app/Contents/Developer")
    }

    // MARK: - Gap 2: Python 3.12+ Never Uses macOS 3.9 Stub & Rebuilds Legacy 3.9 Venv

    func testPythonNeverUsesSystem39StubAndRebuildsOld39VenvWithStandalone313() async throws {
        let tmp = try makeTempDir("karto-gap2")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let paths = KartoPaths(root: tmp)
        try paths.ensureBaseDirectories()

        // Plant a legacy broken 3.9 venv (simulating pre-fix macOS installation)
        let legacyVenvPy = paths.toolchainsDirectory.appendingPathComponent("venv/bin/python")
        try makeExecutable(legacyVenvPy)

        // Build a mock standalone python archive matching the pinned SHA-256? Instead test via real installer
        // for candidate exclusion + mock runner verifying version check & rebuild using private standalone python.
        let standalonePy = paths.toolchainsDirectory.appendingPathComponent("python/bin/python3")
        try makeExecutable(standalonePy)

        let recorded = RecordedCommands()
        let runner = ScriptedRunner(recorded: recorded) { exe, args, _ in
            // Legacy venv reports 3.9
            if exe == legacyVenvPy.path {
                if args.contains(where: { $0.contains("TOO_OLD") }) {
                    return CommandResult(exitCode: 0, stdout: "TOO_OLD:3.9\n", stderr: "")
                }
                if args.contains(where: { $0.contains("sys.version_info[0]") }) {
                    let rebuilt = FileManager.default.fileExists(atPath: legacyVenvPy.path + ".rebuilt")
                    return CommandResult(exitCode: 0, stdout: rebuilt ? "3.13" : "3.9", stderr: "")
                }
                return CommandResult(exitCode: 0, stdout: "", stderr: "")
            }
            if exe == standalonePy.path {
                if args.contains(where: { $0.contains("sys.version_info[0]") }) {
                    return CommandResult(exitCode: 0, stdout: "3.13\n", stderr: "")
                }
                if args.first == "-m" && args.dropFirst().first == "venv", let venvPath = args.last {
                    let newPy = URL(fileURLWithPath: venvPath).appendingPathComponent("bin/python")
                    try? FileManager.default.createDirectory(at: newPy.deletingLastPathComponent(), withIntermediateDirectories: true)
                    XCTAssertTrue(args.contains("--clear"))
                    try? Data().write(to: newPy.appendingPathExtension("rebuilt"))
                    try? Data("#!/bin/sh\nexit 0\n".utf8).write(to: newPy)
                    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: newPy.path)
                    return CommandResult(exitCode: 0, stdout: "", stderr: "")
                }
            }
            return CommandResult(exitCode: 0, stdout: "", stderr: "")
        }

        let probe = ToolchainProbe(
            paths: paths,
            runner: runner,
            architecture: .arm64,
            includeSystemPaths: false
        )

        // Ensure `/usr/bin/python3` is NEVER in candidate list even when system paths are enabled
        let systemProbe = ToolchainProbe(paths: paths, includeSystemPaths: true)
        XCTAssertFalse(systemProbe.pythonCandidates(includeVenv: true).contains("/usr/bin/python3"))
        XCTAssertFalse(systemProbe.pythonCandidates(includeVenv: false).contains("/usr/bin/python3"))

        // Run setupPythonVenv: must delete legacy 3.9 venv, recreate with 3.13, and invoke `<venv>/bin/python -m pip` with backports.zstd
        let fixRes = await probe.runFix(.setupPythonVenv)
        XCTAssertTrue(fixRes.succeeded, fixRes.combinedOutput)

        let venvCalls = recorded.entries.filter { $0.executable == standalonePy.path && $0.arguments.prefix(2) == ["-m", "venv"] }
        XCTAssertEqual(venvCalls.count, 1, "Must recreate legacy 3.9 venv using Python 3.13")

        let pipCall = recorded.entries.first { $0.executable == legacyVenvPy.path && $0.arguments.prefix(3) == ["-m", "pip", "install"] }
        XCTAssertNotNil(pipCall, "Must invoke `<venv>/bin/python -m pip` directly to avoid spaces in Application Support shebang")
        XCTAssertTrue(pipCall?.arguments.contains("backports.zstd") == true, "Python 3.13 must also install backports.zstd")
        XCTAssertTrue(pipCall?.arguments.contains("--prefer-binary") == true)
    }

    // MARK: - Gap 3: Xcode Probing Distinguishes Missing App, First Launch, Missing Metal, and Old SDK

    func testXcodeProbeCoversAllFourStatesAndNeverRunsXcodeSelectInstall() async throws {
        let tmp = try makeTempDir("karto-gap3")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let paths = KartoPaths(root: tmp)
        let fakeXcode = tmp.appendingPathComponent("Xcode.app", isDirectory: true)
        let fakeDevDir = fakeXcode.appendingPathComponent("Contents/Developer", isDirectory: true)

        // State A: No Xcode.app installed -> must recommend App Store, never xcode-select --install
        let recA = RecordedCommands()
        let runnerA = ScriptedRunner(recorded: recA) { exe, args, _ in
            if exe == "/usr/bin/xcode-select" && args == ["-p"] {
                return CommandResult(exitCode: 0, stdout: "/Library/Developer/CommandLineTools\n", stderr: "")
            }
            return CommandResult(exitCode: 0, stdout: "", stderr: "")
        }
        let probeA = ToolchainProbe(paths: paths, runner: runnerA, includeSystemPaths: false, xcodeAppPaths: [])
        let reportA = await probeA.probe(forMac: true, forAndroid: false, forIOS: true)
        let macA = try XCTUnwrap(reportA.components.first { $0.name == "Xcode Metal 工具链" })
        let iosA = try XCTUnwrap(reportA.components.first { $0.name == "Xcode iOS 26+ SDK" })
        XCTAssertFalse(macA.isReady)
        XCTAssertEqual(macA.fixKind, .installXcodeApp)
        XCTAssertEqual(iosA.fixKind, .installXcodeApp)
        let openStoreRes = await probeA.runFix(.installXcodeApp)
        XCTAssertTrue(openStoreRes.succeeded)
        XCTAssertTrue(recA.entries.contains { $0.executable == "/usr/bin/open" && $0.arguments == [ToolchainInstaller.xcodeAppStoreURL] })
        XCTAssertFalse(recA.entries.contains { $0.executable == "/usr/bin/xcode-select" && $0.arguments.contains("--install") })

        // Create fake Xcode.app/Contents/Developer on disk
        try FileManager.default.createDirectory(at: fakeDevDir, withIntermediateDirectories: true)

        // State B: Xcode.app installed, first launch incomplete
        let recB = RecordedCommands()
        let runnerB = ScriptedRunner(recorded: recB) { exe, args, _ in
            if exe == "/usr/bin/xcodebuild" && args == ["-checkFirstLaunchStatus"] {
                return CommandResult(exitCode: 69, stdout: "", stderr: "Agreeing to the Xcode license requires...")
            }
            return CommandResult(exitCode: 0, stdout: "", stderr: "")
        }
        let probeB = ToolchainProbe(paths: paths, runner: runnerB, includeSystemPaths: false, xcodeAppPaths: [fakeXcode.path])
        let reportB = await probeB.probe(forMac: true, forAndroid: false)
        let macB = try XCTUnwrap(reportB.components.first { $0.name == "Xcode Metal 工具链" })
        XCTAssertEqual(macB.fixKind, .openXcodeFirstLaunch)
        _ = await probeB.runFix(.openXcodeFirstLaunch)
        XCTAssertTrue(recB.entries.contains { $0.executable == "/usr/bin/open" && $0.arguments == ["-a", fakeXcode.path] })

        // State C: Xcode initialized, but MetalToolchain component missing -> downloads via xcodebuild
        let recC = RecordedCommands()
        let runnerC = ScriptedRunner(recorded: recC) { exe, args, _ in
            if args.contains("--show-sdk-version") { return CommandResult(exitCode: 0, stdout: "27.3", stderr: "") }
            if exe == "/usr/bin/xcrun" && args.suffix(2) == ["metal", "--version"] {
                return CommandResult(exitCode: 1, stdout: "", stderr: "missing Metal Toolchain")
            }
            if args.contains("--find") { return CommandResult(exitCode: 0, stdout: "/stub/metal", stderr: "") }
            return CommandResult(exitCode: 0, stdout: "", stderr: "")
        }
        let probeC = ToolchainProbe(paths: paths, runner: runnerC, includeSystemPaths: false, xcodeAppPaths: [fakeXcode.path])
        let reportC = await probeC.probe(forMac: true, forAndroid: false, forIOS: true)
        XCTAssertEqual(reportC.components.filter { $0.fixKind == .downloadMetalToolchain }.count, 2)
        for sdk in ["macosx", "iphoneos"] {
            XCTAssertTrue(recC.entries.contains { $0.arguments == ["-sdk", sdk, "metal", "--version"] })
        }
        let macC = try XCTUnwrap(reportC.components.first { $0.name == "Xcode Metal 工具链" })
        XCTAssertEqual(macC.fixKind, .downloadMetalToolchain)
        let dlRes = await probeC.runFix(.downloadMetalToolchain)
        XCTAssertTrue(dlRes.succeeded)
        XCTAssertTrue(recC.entries.contains {
            $0.executable == "/usr/bin/xcodebuild"
                && $0.arguments == ["-downloadComponent", "MetalToolchain"]
                && $0.environment?["DEVELOPER_DIR"] == fakeDevDir.path
        })

        // State D: xcode-select points to CLT, but Xcode.app has Metal + iOS 27.3 SDK -> auto-passes with DEVELOPER_DIR
        let recD = RecordedCommands()
        let runnerD = ScriptedRunner(recorded: recD) { exe, args, env in
            if exe == "/usr/bin/xcode-select" && args == ["-p"] {
                return CommandResult(exitCode: 0, stdout: "/Library/Developer/CommandLineTools\n", stderr: "")
            }
            if exe == "/usr/bin/xcrun" && args == ["-sdk", "macosx", "metal", "--version"] {
                XCTAssertEqual(env?["DEVELOPER_DIR"], fakeDevDir.path)
                return CommandResult(exitCode: 0, stdout: "Apple metal version 32023", stderr: "")
            }
            if exe == "/usr/bin/xcrun" && args == ["--sdk", "iphoneos", "--show-sdk-version"] {
                return CommandResult(exitCode: 0, stdout: "27.3\n", stderr: "")
            }
            if exe == "/usr/bin/xcrun" && args == ["-sdk", "iphoneos", "metal", "--version"] {
                return CommandResult(exitCode: 0, stdout: "Apple metal version 32023", stderr: "")
            }
            if exe == "/usr/bin/xcrun" && args == ["--find", "devicectl"] {
                return CommandResult(exitCode: 0, stdout: "/usr/bin/devicectl\n", stderr: "")
            }
            return CommandResult(exitCode: 0, stdout: "", stderr: "")
        }
        let probeD = ToolchainProbe(paths: paths, runner: runnerD, includeSystemPaths: false, xcodeAppPaths: [fakeXcode.path])
        let reportD = await probeD.probe(forMac: true, forAndroid: false, forIOS: true)
        XCTAssertEqual(reportD.components.first { $0.name == "Xcode Metal 工具链" }?.isReady, true)
        XCTAssertEqual(reportD.components.first { $0.name == "Xcode iOS 26+ SDK" }?.isReady, true)
        XCTAssertEqual(reportD.resolved.developerDir, fakeDevDir.path)
        XCTAssertEqual(reportD.resolved.iosSDKVersion, "27.3")
    }

    // MARK: - Gap 4: Android Auto-Bootstraps Google cmdline-tools + Private OpenJDK 21 Without Homebrew

    func testAndroidRepairBootstrapsCmdlineToolsAndPrivateJdk21WithoutHomebrew() async throws {
        let tmp = try makeTempDir("karto-gap4")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let paths = KartoPaths(root: tmp.appendingPathComponent("data", isDirectory: true))
        try paths.ensureBaseDirectories()

        // Create fake repo with JDK-free DEX template + mkapk/apksign
        let fakeRepo = tmp.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeRepo.appendingPathComponent("tools/dex_template"), withIntermediateDirectories: true)
        try Data("dex".utf8).write(to: fakeRepo.appendingPathComponent("tools/dex_template/classes.dex"))
        let engineTools = fakeRepo.appendingPathComponent("engine/dm/android/tools", isDirectory: true)
        try FileManager.default.createDirectory(at: engineTools, withIntermediateDirectories: true)
        try Data("#".utf8).write(to: engineTools.appendingPathComponent("mkapk.py"))
        try Data("#".utf8).write(to: engineTools.appendingPathComponent("apksign.py"))

        // Build cmdline-tools zip (with sdkmanager only, forcing JDK 21 bootstrap)
        let cmdStage = try makeTempDir("karto-cmdline-stage")
        defer { try? FileManager.default.removeItem(at: cmdStage) }
        try makeExecutable(cmdStage.appendingPathComponent("bin/sdkmanager"))
        let cmdZip = try makeZip(from: cmdStage, topFolderName: "cmdline-tools")
        let cmdFileName = "commandlinetools-mac_arm64-test_latest.zip"
        let cmdURL = ToolchainInstaller.androidRepositoryBaseURL + cmdFileName
        let repoXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <sdk:sdk-repository xmlns:sdk="http://schemas.android.com/sdk/android/repo/repository2/03">
          <remotePackage path="cmdline-tools;latest">
            <archives>
              <archive>
                <complete><size>\(cmdZip.count)</size><checksum>\(sha1Hex(cmdZip))</checksum><url>\(cmdFileName)</url></complete>
                <host-os>macosx</host-os><host-arch>aarch64</host-arch>
              </archive>
            </archives>
          </remotePackage>
        </sdk:sdk-repository>
        """

        // Build mock Microsoft OpenJDK 21 macOS tarball (with Contents/Home/bin/java & keytool)
        let jdkStage = try makeTempDir("karto-jdk-stage")
        defer { try? FileManager.default.removeItem(at: jdkStage) }
        try makeExecutable(jdkStage.appendingPathComponent("Contents/Home/bin/java"))
        try makeExecutable(jdkStage.appendingPathComponent("Contents/Home/bin/keytool"))
        let jdkTar = try makeTarGz(from: jdkStage, topFolderName: "jdk-21.0.13.1")
        let jdkURL = ToolchainInstaller.microsoftJdk21ArchiveURL(for: .arm64).absoluteString
        let jdkSumURL = ToolchainInstaller.microsoftJdk21ChecksumURL(for: .arm64).absoluteString
        let jdkSumText = "\(sha256Hex(jdkTar))  microsoft-jdk-21.tar.gz\n"

        let fetcher = MockFetcher(
            dataByURL: [
                ToolchainInstaller.androidRepositoryXMLURL.absoluteString: Data(repoXML.utf8),
                jdkSumURL: Data(jdkSumText.utf8),
            ],
            filesByURL: [
                cmdURL: cmdZip,
                jdkURL: jdkTar,
            ]
        )

        let recorded = RecordedCommands()
        let realRunner = SystemCommandRunner()
        let runner = ScriptedRunner(recorded: recorded) { exe, args, env in
            if exe == "/usr/bin/ditto" || exe == "/usr/bin/tar" {
                return SystemCommandRunner.runSync(executable: exe, arguments: args, environment: env, timeoutSeconds: 60)
            }
            // Intercept zsh sdkmanager execution
            return CommandResult(exitCode: 0, stdout: "sdkmanager ok", stderr: "")
        }
        _ = realRunner

        let probe = ToolchainProbe(
            paths: paths,
            repoRoot: fakeRepo,
            runner: runner,
            fetcher: fetcher,
            architecture: .arm64,
            includeSystemPaths: false
        )

        let res = await probe.runFix(.installAndroidComponents)
        XCTAssertTrue(res.succeeded, res.combinedOutput)

        // Verify cmdline-tools unpacked into Karto private android-sdk/cmdline-tools/latest/bin/sdkmanager
        let expectedSdkmanager = paths.toolchainsDirectory.appendingPathComponent("android-sdk/cmdline-tools/latest/bin/sdkmanager")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: expectedSdkmanager.path))

        // Verify private OpenJDK 21 was auto-installed and wired into sdkmanager's JAVA_HOME
        let expectedJavaHome = paths.toolchainsDirectory.appendingPathComponent("jdk/Contents/Home").path
        let sdkCall = recorded.entries.first { $0.executable == "/bin/zsh" && ($0.arguments.last?.contains("sdkmanager") == true) }
        XCTAssertNotNil(sdkCall)
        XCTAssertEqual(sdkCall?.environment?["JAVA_HOME"], expectedJavaHome)
        let cmdline = sdkCall?.arguments.last ?? ""
        XCTAssertTrue(cmdline.contains("platform-tools"))
        XCTAssertTrue(cmdline.contains("cmake;3.22.1"))
        XCTAssertTrue(cmdline.contains("ndk;28.2.13676358"))
        XCTAssertFalse(cmdline.contains("build-tools"), "JDK-free mode must skip downloading build-tools")
    }

    func testAppleBuildCommandsRequireRunnableToolsAndUseResolvedDirectories() async throws {
        let tmp = try makeTempDir("Karto tools")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let paths = KartoPaths(root: tmp)
        let probe = ToolchainProbe(paths: paths, includeSystemPaths: false, xcodeAppPaths: [])
        let bin = paths.toolchainsDirectory.appendingPathComponent("zstd/bin/zstd")
        try makeExecutable(bin, contents: "#!/bin/sh\nexit 1\n")
        let missing = await probe.probe(forMac: false, forAndroid: false, forIOS: true)
        XCTAssertTrue(missing.components.contains { $0.fixKind == .installZstd })
        XCTAssertTrue(missing.components.contains { $0.fixKind == .installGlslang })
        let android = await probe.probe(forMac: false, forAndroid: true)
        XCTAssertFalse(android.components.contains { $0.fixKind == .installZstd || $0.fixKind == .installGlslang })
        try makeExecutable(bin)
        try makeExecutable(paths.toolchainsDirectory.appendingPathComponent("glslangValidator/bin/glslangValidator"))
        let ready = await probe.probe(forMac: true, forAndroid: false)
        let env = ExportPipelineRunner(paths: paths, repoRoot: tmp).buildEnvironment(toolchain: ready.resolved)
        for name in ["zstd", "glslangValidator"] {
            XCTAssertTrue(ready.components.contains { $0.name == name && $0.isReady })
            let lookup = await SystemCommandRunner().run(executable: "/usr/bin/which", arguments: [name], environment: env)
            XCTAssertEqual(lookup.stdout.trimmingCharacters(in: .newlines), paths.toolchainsDirectory.path + "/\(name)/bin/\(name)")
        }
    }

    func testInvalidExtractedArchivePreservesInstalledTreeAndValidUpdateSwapsIt() async throws {
        let tmp = try makeTempDir("karto-replacement")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let paths = KartoPaths(root: tmp)
        let old = paths.toolchainsDirectory.appendingPathComponent("xcodegen/bin/xcodegen")
        try makeExecutable(old, contents: "old")
        let stage = tmp.appendingPathComponent("stage")
        try makeExecutable(stage.appendingPathComponent("bin/unrelated"))
        for code in [nil, 1, 0] as [Int?] {
            let script = "#!/bin/sh\nexit \(code ?? 1)\n"
            if code != nil { try makeExecutable(stage.appendingPathComponent("bin/xcodegen"), contents: script) }
            let valid = code == 0
            let data = try makeZip(from: stage, topFolderName: "xcodegen")
            let fetcher = MockFetcher(dataByURL: [:], filesByURL: [ToolchainInstaller.xcodegenReleaseZipURL.absoluteString: data])
            let result = await ToolchainProbe(paths: paths, fetcher: fetcher).runFix(.installXcodegen)
            XCTAssertEqual(result.succeeded, valid, result.combinedOutput)
            XCTAssertEqual(try String(contentsOf: old, encoding: .utf8), valid ? script : "old")
        }
    }

    func testPythonUsesVenvVersionWhenBaseDiffers() async throws {
        let tmp = try makeTempDir("karto-python")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let paths = KartoPaths(root: tmp)
        let py = paths.toolchainsDirectory.appendingPathComponent("venv/bin/python")
        try makeExecutable(py)
        try makeExecutable(paths.toolchainsDirectory.appendingPathComponent("python/bin/python3"))
        for venv in ["3.13", "3.14"] {
            let recorded = RecordedCommands()
            let runner = ScriptedRunner(recorded: recorded) { exe, _, _ in
                let base = venv == "3.13" ? "3.14" : "3.13"
                return CommandResult(exitCode: 0, stdout: exe == py.path ? venv : base, stderr: "")
            }
            let probe = ToolchainProbe(paths: paths, runner: runner, includeSystemPaths: false)
            let result = await probe.runFix(.setupPythonVenv)
            XCTAssertTrue(result.succeeded)
            let pip = try XCTUnwrap(recorded.entries.first { $0.arguments.contains("pip") })
            XCTAssertEqual(pip.executable, py.path)
            XCTAssertEqual(pip.arguments.contains("backports.zstd"), venv == "3.13")
        }
    }

    func testDeveloperDirectoryFollowsDiscoveryInstallTransferAndLaunch() async {
        let recorded = RecordedCommands()
        let runner = ScriptedRunner(recorded: recorded) { _, _, _ in
            CommandResult(exitCode: 0, stdout: "", stderr: "")
        }
        let dev = "/Applications/Xcode Custom.app/Contents/Developer"
        let discovery = AppleDeviceDiscovery(runner: runner, developerDir: dev)
        _ = await discovery.probeDevices()
        let control = discovery.control
        let file = URL(fileURLWithPath: "/tmp/fixture")
        _ = await control.installApp(deviceID: "id", appURL: file)
        _ = await control.listFiles(deviceID: "id", bundleID: "app.karto", subdirectory: "files")
        _ = await control.copyToDevice(deviceID: "id", bundleID: "app.karto", sourceURL: file, destinationPath: "files")
        _ = await control.copyFromDevice(deviceID: "id", bundleID: "app.karto", sourcePath: "files", destinationURL: file)
        _ = await control.launchApp(deviceID: "id", bundleID: "app.karto", childEnvironment: ["PLAY": "1"])
        XCTAssertEqual(recorded.entries.count, 7)
        XCTAssertTrue(recorded.entries.allSatisfy { $0.environment?["DEVELOPER_DIR"] == dev })
        XCTAssertEqual(recorded.entries.last?.environment?["DEVICECTL_CHILD_PLAY"], "1")
    }
}
