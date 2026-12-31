import Foundation
import KartoCore
import KartoModel
import XCTest

@MainActor
final class PreflightRepairFlowTests: XCTestCase {
    nonisolated(unsafe) private var previousLanguage: AppLanguage = .zhHans

    override func setUp() {
        super.setUp()
        previousLanguage = KartoL10n.selectedPreference
        _ = KartoL10n.setLanguage(.zhHans)
    }

    override func tearDown() {
        _ = KartoL10n.setLanguage(previousLanguage)
        super.tearDown()
    }
    private struct MockRunner: CommandRunning {
        let handler: @Sendable (String, [String]) -> CommandResult

        func run(
            executable: String,
            arguments: [String],
            environment: [String: String]?,
            workingDirectory: URL?,
            timeoutSeconds: TimeInterval?
        ) async -> CommandResult {
            handler(executable, arguments)
        }
    }

    private struct FailingFetcher: ToolchainNetworkFetching {
        func fetchData(from url: URL) async throws -> Data {
            throw ToolchainInstallError.networkFailure("网络已断开（测试模拟）")
        }

        func downloadFile(from url: URL, to destination: URL) async throws {
            throw ToolchainInstallError.networkFailure("网络已断开（测试模拟）")
        }
    }

    private func makeSyncedFakeRepo(at root: URL) throws {
        let fm = FileManager.default
        let pin = String(repeating: "a", count: 40)
        try fm.createDirectory(at: root.appendingPathComponent("patches"), withIntermediateDirectories: true)
        try Data("\(pin)\n".utf8).write(to: root.appendingPathComponent(BrandConfig.upstreamPinFilename))
        try Data("".utf8).write(to: root.appendingPathComponent("patches/series"))
        let key = try EngineLayout.stampKey(repoRoot: root)
        let gitDir = root.appendingPathComponent("engine/.git", isDirectory: true)
        try fm.createDirectory(at: gitDir, withIntermediateDirectories: true)
        try Data("pin \(pin)\nkey \(key)\n".utf8).write(to: gitDir.appendingPathComponent(BrandConfig.engineStampFilename))
    }

    func testManualXcodeAppStoreActionSwitchesToRetryCheckWithoutFlashingOldFailure() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-preflight-xcode-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let repo = tmp.appendingPathComponent("repo", isDirectory: true)
        try makeSyncedFakeRepo(at: repo)
        let paths = KartoPaths(root: tmp.appendingPathComponent("data", isDirectory: true))
        try paths.ensureBaseDirectories()

        // Plant valid python + dotnet so preflight reaches Xcode check!
        let py = paths.toolchainsDirectory.appendingPathComponent("venv/bin/python")
        let dotnet = paths.toolchainsDirectory.appendingPathComponent("dotnet/dotnet")
        for url in [py, dotnet] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }

        let runner = MockRunner { exe, args in
            if exe == py.path {
                if args.contains(where: { $0.contains("TOO_OLD") }) {
                    return CommandResult(exitCode: 0, stdout: "OK\n", stderr: "")
                }
                return CommandResult(exitCode: 0, stdout: "3.13\n", stderr: "")
            }
            if exe == "/usr/bin/xcode-select" && args == ["-p"] {
                return CommandResult(exitCode: 0, stdout: "/Library/Developer/CommandLineTools\n", stderr: "")
            }
            if exe == "/usr/bin/open" {
                return CommandResult(exitCode: 0, stdout: "", stderr: "")
            }
            return CommandResult(exitCode: 0, stdout: "", stderr: "")
        }

        let appStore = AppStore(
            paths: paths,
            repoRoot: repo,
            commandRunner: runner,
            toolchainFetcher: FailingFetcher(),
            includeSystemToolchains: false,
            xcodeAppPaths: []
        )
        appStore.bootstrap(startDevicePolling: false, fetchArtwork: false)

        let nup = tmp.appendingPathComponent("Test [0400486024DEC000].nup")
        try Data("demo".utf8).write(to: nup)
        appStore.handleDroppedURLs([nup])
        let game = try XCTUnwrap(appStore.library.entries.first)

        appStore.openExport(for: game)
        appStore.exportSession.androidSelected = false
        appStore.exportSession.macSelected = true
        appStore.exportSession.startPreflight(for: game)

        for _ in 0..<40 where appStore.exportSession.preflightRunning {
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        let item = try XCTUnwrap(appStore.exportSession.preflightItems.first { $0.kind == .toolchain })
        guard case .failed(let msg, let action, _) = item.status else {
            return XCTFail("Expected toolchain preflight failure when Xcode is missing")
        }
        XCTAssertTrue(msg.contains("完整版 Xcode"))
        XCTAssertEqual(action, .repairToolchain(.installXcodeApp, buttonTitle: "前往 App Store 安装 Xcode"))

        await appStore.exportSession.repairPreflightToolchain(.installXcodeApp)

        let updated = try XCTUnwrap(appStore.exportSession.preflightItems.first { $0.kind == .toolchain })
        guard case .failed(let postMsg, let postAction, _) = updated.status else {
            return XCTFail("Expected manual completion guidance state")
        }
        XCTAssertTrue(postMsg.contains("App Store"))
        XCTAssertEqual(postAction, .retryCheck(buttonTitle: "已安装，重新检查"))
    }

    func testOfflineAutoRepairFailureRetainsRealReasonAndOffersRetry() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-preflight-offline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let repo = tmp.appendingPathComponent("repo", isDirectory: true)
        try makeSyncedFakeRepo(at: repo)
        let paths = KartoPaths(root: tmp.appendingPathComponent("data", isDirectory: true))
        try paths.ensureBaseDirectories()

        let py = paths.toolchainsDirectory.appendingPathComponent("venv/bin/python")
        try FileManager.default.createDirectory(at: py.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: py)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: py.path)

        let runner = MockRunner { exe, args in
            if exe == py.path {
                return args.contains(where: { $0.contains("TOO_OLD") })
                    ? CommandResult(exitCode: 0, stdout: "OK\n", stderr: "")
                    : CommandResult(exitCode: 0, stdout: "3.13\n", stderr: "")
            }
            return CommandResult(exitCode: 0, stdout: "", stderr: "")
        }

        let appStore = AppStore(
            paths: paths,
            repoRoot: repo,
            commandRunner: runner,
            toolchainFetcher: FailingFetcher(),
            includeSystemToolchains: false,
            xcodeAppPaths: []
        )
        appStore.bootstrap(startDevicePolling: false, fetchArtwork: false)

        let nup = tmp.appendingPathComponent("Test [0400486024DEC000].nup")
        try Data("demo".utf8).write(to: nup)
        appStore.handleDroppedURLs([nup])
        let game = try XCTUnwrap(appStore.library.entries.first)

        appStore.openExport(for: game)
        appStore.exportSession.androidSelected = false
        appStore.exportSession.macSelected = true
        appStore.exportSession.startPreflight(for: game)

        for _ in 0..<40 where appStore.exportSession.preflightRunning {
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        let item = try XCTUnwrap(appStore.exportSession.preflightItems.first { $0.kind == .toolchain })
        guard case .failed(_, let action, _) = item.status else {
            return XCTFail("Expected missing .NET 10 preflight failure")
        }
        XCTAssertEqual(action, .repairToolchain(.installDotnet10, buttonTitle: "自动安装 .NET 10"))

        await appStore.exportSession.repairPreflightToolchain(.installDotnet10)

        let updated = try XCTUnwrap(appStore.exportSession.preflightItems.first { $0.kind == .toolchain })
        guard case .failed(let failMsg, let retryAction, _) = updated.status else {
            return XCTFail("Expected in-place failure reason to be preserved")
        }
        XCTAssertTrue(failMsg.contains("网络已断开"))
        XCTAssertEqual(retryAction, .repairToolchain(.installDotnet10, buttonTitle: "重试安装"))
    }

    func testEnglishLocalizationForManualXcodeAndOfflineFailureFlows() async throws {
        _ = KartoL10n.setLanguage(.en)
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-preflight-en-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let repo = tmp.appendingPathComponent("repo", isDirectory: true)
        try makeSyncedFakeRepo(at: repo)
        let paths = KartoPaths(root: tmp.appendingPathComponent("data", isDirectory: true))
        try paths.ensureBaseDirectories()

        let py = paths.toolchainsDirectory.appendingPathComponent("venv/bin/python")
        let dotnet = paths.toolchainsDirectory.appendingPathComponent("dotnet/dotnet")
        for url in [py, dotnet] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }

        let runner = MockRunner { exe, args in
            if exe == py.path {
                return args.contains(where: { $0.contains("TOO_OLD") })
                    ? CommandResult(exitCode: 0, stdout: "OK\n", stderr: "")
                    : CommandResult(exitCode: 0, stdout: "3.13\n", stderr: "")
            }
            if exe == "/usr/bin/xcode-select" && args == ["-p"] {
                return CommandResult(exitCode: 0, stdout: "/Library/Developer/CommandLineTools\n", stderr: "")
            }
            return CommandResult(exitCode: 0, stdout: "", stderr: "")
        }

        let appStore = AppStore(
            paths: paths,
            repoRoot: repo,
            commandRunner: runner,
            toolchainFetcher: FailingFetcher(),
            includeSystemToolchains: false,
            xcodeAppPaths: []
        )
        appStore.bootstrap(startDevicePolling: false, fetchArtwork: false)

        let nup = tmp.appendingPathComponent("Test [0400486024DEC000].nup")
        try Data("demo".utf8).write(to: nup)
        appStore.handleDroppedURLs([nup])
        let game = try XCTUnwrap(appStore.library.entries.first)

        appStore.openExport(for: game)
        appStore.exportSession.androidSelected = false
        appStore.exportSession.macSelected = true
        appStore.exportSession.startPreflight(for: game)
        for _ in 0..<40 where appStore.exportSession.preflightRunning {
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        let item = try XCTUnwrap(appStore.exportSession.preflightItems.first { $0.kind == .toolchain })
        guard case .failed(let msg, let action, _) = item.status else {
            return XCTFail("Expected English missing Xcode preflight failure")
        }
        XCTAssertTrue(msg.contains("full Xcode"))
        XCTAssertEqual(action, .repairToolchain(.installXcodeApp, buttonTitle: "Install Xcode in App Store"))

        await appStore.exportSession.repairPreflightToolchain(.installXcodeApp)
        let updated = try XCTUnwrap(appStore.exportSession.preflightItems.first { $0.kind == .toolchain })
        guard case .failed(let postMsg, let postAction, _) = updated.status else {
            return XCTFail("Expected English retry state")
        }
        XCTAssertTrue(postMsg.contains("App Store"))
        XCTAssertEqual(postAction, .retryCheck(buttonTitle: "Installed, Re-check"))
    }

    private actor HeldDownload: ToolchainNetworkFetching {
        private var gate: CheckedContinuation<Void, Never>?
        var waiting: Bool { gate != nil }

        func fetchData(from url: URL) async throws -> Data {
            await withCheckedContinuation { gate = $0 }
            throw ToolchainInstallError.networkFailure("stale download")
        }

        func downloadFile(from url: URL, to destination: URL) async throws {
            throw ToolchainInstallError.networkFailure("unexpected download")
        }

        func release() {
            gate?.resume()
            gate = nil
        }
    }

    func testRepairBlocksDismissAndReentryAndIgnoresOldResultForSameGame() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let paths = KartoPaths(root: tmp)
        try paths.ensureBaseDirectories()
        let download = HeldDownload()
        let store = AppStore(
            paths: paths, repoRoot: tmp, commandRunner: MockRunner { _, _ in
                CommandResult(exitCode: 1, stdout: "", stderr: "")
            }, toolchainFetcher: download, includeSystemToolchains: false
        )
        store.bootstrap(startDevicePolling: false, fetchArtwork: false)
        let file = tmp.appendingPathComponent("Test [0400486024DEC000].nup")
        try Data("demo".utf8).write(to: file)
        store.handleDroppedURLs([file])
        let game = try XCTUnwrap(store.library.entries.first)
        store.openExport(for: game)
        let session = store.exportSession
        session.macSelected = true
        session.showPreflight = true
        let row = PreflightCheckItem(kind: .toolchain, label: "original", status: .failed(
            message: "missing", primaryAction: .repairToolchain(.installDotnet10, buttonTitle: "Install"),
            allowExportOnlyFallback: false
        ))
        session.preflightItems = [row]
        let repair = Task { await session.repairPreflightToolchain(.installDotnet10) }
        for _ in 0..<100 {
            if await download.waiting { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(session.preflightBusy)
        session.dismissPreflight()
        session.togglePlatform(.macOS)
        session.startPreflight(for: game)
        XCTAssertTrue(session.showPreflight)
        XCTAssertTrue(session.macSelected)
        XCTAssertEqual(session.preflightItems, [row])
        XCTAssertFalse(session.preflightRunning)
        // A forced navigation can still recreate the page for the same title.
        session.prepareForExport(game: game)
        session.startPreflight(for: game)
        for _ in 0..<100 where session.preflightRunning {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertFalse(session.preflightBusy)
        let fresh = session.preflightItems
        XCTAssertFalse(fresh.isEmpty)
        await download.release()
        await repair.value
        XCTAssertEqual(session.preflightItems, fresh)
        session.dismissPreflight()
        XCTAssertFalse(session.showPreflight)
    }
}
