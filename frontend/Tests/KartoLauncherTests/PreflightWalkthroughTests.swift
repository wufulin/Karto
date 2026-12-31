import AppKit
import Foundation
import KartoCore
@testable import KartoLauncher
import KartoModel
import SwiftUI
import XCTest

@MainActor
final class PreflightWalkthroughTests: XCTestCase {
    func testPreflightRepairStatesVisualWalkthroughCapture() async throws {
        guard let outDirPath = ProcessInfo.processInfo.environment["KARTO_CAPTURE_PREFLIGHT_DIR"],
              !outDirPath.isEmpty else {
            throw XCTSkip("Set KARTO_CAPTURE_PREFLIGHT_DIR to render preflight repair walkthrough snapshots.")
        }
        let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-preflight-visual-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let paths = KartoPaths(root: tmp)
        let store = AppStore(paths: paths, repoRoot: nil, includeSystemToolchains: false, xcodeAppPaths: [])
        store.bootstrap(startDevicePolling: false, fetchArtwork: false)

        let nup = tmp.appendingPathComponent("塞尔达传说：时之笛 Switch 2 特别加强重制超长标题测试版 [0400486024DEC000].nup")
        try Data("demo".utf8).write(to: nup)
        store.handleDroppedURLs([nup])
        store.toastMessage = nil

        let game = try XCTUnwrap(store.library.entries.first)
        store.openExport(for: game)
        store.exportSession.showPreflight = true
        store.exportSession.preflightRunning = false
        store.exportSession.preflightPassed = false

        func render(_ name: String, width: CGFloat, height: CGFloat) async throws {
            let size = NSSize(width: width, height: height)
            let window = NSWindow(
                contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(srgbRed: 0.043, green: 0.051, blue: 0.071, alpha: 1.0)
            let hosting = NSHostingView(rootView: KartoRootView(store: store).frame(width: size.width, height: size.height))
            hosting.frame = NSRect(origin: .zero, size: size)
            window.contentView = hosting
            window.orderFront(nil)
            defer { window.close() }

            try await Task.sleep(nanoseconds: 350_000_000)
            hosting.layoutSubtreeIfNeeded()
            let dest = outDir.appendingPathComponent(name)

            let wid = window.windowNumber
            if wid > 0 {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                proc.arguments = ["-x", "-o", "-l", String(wid), dest.path]
                if (try? proc.run()) != nil {
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0,
                       let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path),
                       let bytes = attrs[.size] as? NSNumber, bytes.intValue > 1024 {
                        return
                    }
                }
            }

            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
                XCTFail("Failed to allocate bitmap rep for \(name)")
                return
            }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                XCTFail("Failed to encode PNG for \(name)")
                return
            }
            try png.write(to: dest)
        }

        // 1. Default 1200x750: Missing full Xcode -> App Store CTA
        store.exportSession.isFixingPreflight = false
        store.exportSession.activePreflightFixKind = nil
        store.exportSession.preflightItems = [
            PreflightCheckItem(
                kind: .toolchain,
                label: "工具链",
                status: .failed(
                    message: "需要完整版 Xcode（仅命令行工具不含 Apple Metal 编译器），请前往 App Store 安装",
                    primaryAction: .repairToolchain(.installXcodeApp, buttonTitle: "前往 App Store 安装 Xcode"),
                    allowExportOnlyFallback: false
                )
            ),
            PreflightCheckItem(kind: .freeSpace, label: "这台 Mac 剩余空间", status: .pending),
            PreflightCheckItem(kind: .prodKeys, label: "Switch 2 解包检查", status: .pending),
        ]
        try await render("01-xcode-appstore-1200x750.png", width: 1200, height: 750)

        // 2. Default 1200x750: Post App Store launch -> manual completion guidance + retry CTA
        store.exportSession.preflightItems = [
            PreflightCheckItem(
                kind: .toolchain,
                label: "工具链",
                status: .failed(
                    message: "已在 App Store 打开 Xcode 页面；安装完成并首次启动 Xcode 后，请点击「重新检查」",
                    primaryAction: .retryCheck(buttonTitle: "已安装，重新检查"),
                    allowExportOnlyFallback: false
                )
            ),
            PreflightCheckItem(kind: .freeSpace, label: "这台 Mac 剩余空间", status: .pending),
            PreflightCheckItem(kind: .prodKeys, label: "Switch 2 解包检查", status: .pending),
        ]
        try await render("02-xcode-retry-1200x750.png", width: 1200, height: 750)

        // 3. Default 1200x750: Homebrew-free automatic Android SDK / NDK install in progress
        store.exportSession.isFixingPreflight = true
        store.exportSession.activePreflightFixKind = .installAndroidComponents
        store.exportSession.preflightItems = [
            PreflightCheckItem(
                kind: .toolchain,
                label: "工具链",
                status: .failed(
                    message: "缺少：adb / NDK / CMake（将自动下载 Google 官方命令行工具并补齐）",
                    primaryAction: .repairToolchain(.installAndroidComponents, buttonTitle: "自动安装 Android 组件"),
                    allowExportOnlyFallback: false
                )
            ),
            PreflightCheckItem(kind: .deviceAuth, label: "设备授权", status: .pending),
            PreflightCheckItem(kind: .freeSpace, label: "手机与 Mac 剩余空间", status: .pending),
            PreflightCheckItem(kind: .prodKeys, label: "Switch 2 解包检查", status: .pending),
        ]
        try await render("03-fixing-in-progress-1200x750.png", width: 1200, height: 750)

        // 4. Min window 980x640: Offline failure with long error + 3 buttons wrapping cleanly
        store.exportSession.isFixingPreflight = false
        store.exportSession.activePreflightFixKind = nil
        store.exportSession.preflightItems = [
            PreflightCheckItem(kind: .toolchain, label: "工具链", status: .passed(detail: "Mac 与 Android 构建组件已就绪")),
            PreflightCheckItem(
                kind: .deviceAuth,
                label: "Android 与 iOS 设备授权",
                status: .failed(
                    message: "自动修复未完成：下载失败：无法连接到 builds.dotnet.microsoft.com（网络已断开或代理不可用，请检查网络后重试）",
                    primaryAction: .repairToolchain(.installAndroidComponents, buttonTitle: "重试安装 Android 组件"),
                    allowExportOnlyFallback: true
                )
            ),
            PreflightCheckItem(kind: .freeSpace, label: "手机与 Mac 剩余空间", status: .pending),
            PreflightCheckItem(kind: .prodKeys, label: "Switch 2 解包检查", status: .pending),
        ]
        try await render("04-failure-three-buttons-980x640.png", width: 980, height: 640)

        // 5. English UI at minimum 980x640: verify long English CTAs wrap cleanly without clipping
        let prevLang = KartoL10n.selectedPreference
        defer { _ = KartoL10n.setLanguage(prevLang) }
        _ = KartoL10n.setLanguage(.en)
        store.setLanguage(.en)
        store.exportSession.isFixingPreflight = false
        store.exportSession.activePreflightFixKind = nil
        store.exportSession.preflightItems = [
            PreflightCheckItem(kind: .toolchain, label: "Toolchain", status: .passed(detail: "Mac & Android tools ready")),
            PreflightCheckItem(
                kind: .deviceAuth,
                label: "Android & iOS Device Auth",
                status: .failed(
                    message: "Automatic repair did not finish: Download failed: unable to reach builds.dotnet.microsoft.com. Check your network and retry.",
                    primaryAction: .repairToolchain(.installXcodeApp, buttonTitle: "Install Xcode in App Store"),
                    allowExportOnlyFallback: true
                )
            ),
            PreflightCheckItem(kind: .freeSpace, label: "Phone & Mac Free Space", status: .pending),
        ]
        try await render("05-english-three-buttons-980x640.png", width: 980, height: 640)
    }
}
