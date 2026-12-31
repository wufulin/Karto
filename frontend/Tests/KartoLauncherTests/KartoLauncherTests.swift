import AppKit
import KartoCore
@testable import KartoLauncher
import KartoModel
import SwiftUI
import XCTest

final class KartoLauncherTests: XCTestCase {
    func testBundledManropeFontLoadsFromModuleBundle() {
        XCTAssertTrue(
            KartoTypography.isBundledManropeLoaded,
            "Bundled Manrope-Variable.ttf (SIL OFL 1.1) must load cleanly from KartoLauncher Bundle.module"
        )
        XCTAssertNotNil(KartoTypography.ctFont(size: 16, weight: .bold))
        XCTAssertNotNil(KartoTypography.ctFont(size: 34, weight: .heavy))
    }

    func testBundledBrandLogoAndDockIconLoad() {
        XCTAssertNotNil(KartoBrandAssets.topBarLogoImage, "KartoLogo.png must load from KartoLauncherResources.bundle")
        XCTAssertNotNil(KartoBrandAssets.dockIconImage, "KartoDockIcon.png must load from KartoLauncherResources.bundle")
    }

    func testResourceBundleResolvesFromMacOSAppContentsResources() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-bundle-lookup-\(UUID().uuidString)", isDirectory: true)
        let resourcesDir = tmp.appendingPathComponent("Karto.app/Contents/Resources", isDirectory: true)
        let fakeBundle = resourcesDir.appendingPathComponent(KartoLauncherResources.bundleName, isDirectory: true)
        try FileManager.default.createDirectory(at: fakeBundle, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Data("ok".utf8).write(to: fakeBundle.appendingPathComponent("marker.txt"))

        let resolved = KartoLauncherResources.resolveResourceBundle(searchRoots: [
            tmp.appendingPathComponent("Karto.app", isDirectory: true),
            resourcesDir,
        ])
        XCTAssertEqual(resolved?.bundleURL.standardizedFileURL, fakeBundle.standardizedFileURL)
    }

    func testThemeMetricsMatchDesignTokens() {
        XCTAssertEqual(KartoTheme.Metrics.defaultWindowWidth, CGFloat(DesignTokens.Window.defaultWidth))
        XCTAssertEqual(KartoTheme.Metrics.defaultWindowHeight, CGFloat(DesignTokens.Window.defaultHeight))
        XCTAssertEqual(KartoTheme.Metrics.minWindowWidth, CGFloat(DesignTokens.Window.minWidth))
        XCTAssertEqual(KartoTheme.Metrics.minWindowHeight, CGFloat(DesignTokens.Window.minHeight))
        XCTAssertEqual(KartoTheme.Metrics.modalWidth, 560)
        XCTAssertEqual(KartoTheme.Radii.window, 26)
    }

    func testLauncherSourcesArePureMITWithoutS2ArmOrApacheHeaders() throws {
        let sourcesDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources", isDirectory: true)

        let enumerator = try XCTUnwrap(
            FileManager.default.enumerator(at: sourcesDir, includingPropertiesForKeys: nil)
        )
        var inspectedCount = 0
        for case let fileURL as URL in enumerator where fileURL.pathExtension == "swift" {
            inspectedCount += 1
            let text = try String(contentsOf: fileURL, encoding: .utf8)
            XCTAssertFalse(
                text.localizedCaseInsensitiveContains("Apache-2.0"),
                "\(fileURL.lastPathComponent) must not contain Apache-2.0 headers after clean-room MIT rewrite"
            )
            XCTAssertFalse(
                text.localizedCaseInsensitiveContains("S2Arm"),
                "\(fileURL.lastPathComponent) must not carry S2Arm copyright or ported-code attributions"
            )
        }
        XCTAssertGreaterThan(inspectedCount, 20, "Expected to audit all Swift source files under frontend/Sources")
    }

    @MainActor
    func testVisualWalkthroughScreenshotCapture() async throws {
        guard let outDirPath = ProcessInfo.processInfo.environment["KARTO_CAPTURE_SCREENS_DIR"],
              !outDirPath.isEmpty else {
            throw XCTSkip("Set KARTO_CAPTURE_SCREENS_DIR to render Karto UI walkthrough snapshots.")
        }
        let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-visual-\(UUID().uuidString)", isDirectory: true)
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
        await store.deviceStore.refresh()

        let size = NSSize(width: 1200, height: 750)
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

        func pumpAndSnapshot(_ name: String) async throws {
            try await Task.sleep(nanoseconds: 380_000_000)
            hosting.layoutSubtreeIfNeeded()
            let dest = outDir.appendingPathComponent(name)

            // Prefer real WindowServer compositing so macOS 26 Tahoe corners, unified titlebar
            // chrome, and Metal-backed frosted ScrollViews render identically to live usage.
            let wid = window.windowNumber
            if wid > 0 {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                proc.arguments = ["-x", "-o", "-l", String(wid), dest.path]
                if (try? proc.run()) != nil {
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0,
                       let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path),
                       let size = attrs[.size] as? NSNumber, size.intValue > 1024 {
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

        // 1. Home Empty State (with live Find X10 status in top bar)
        try await pumpAndSnapshot("01-home-empty.png")

        // 2. Import real local games + prod.keys if present (plus Switch 2 & TOTK & Dread demos)
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        var dropList: [URL] = []
        for name in ["prod.keys", "[歧路旅人2].OCTOPATH TRAVELER II", "P剑"] {
            let candidate = downloads.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: candidate.path) {
                dropList.append(candidate)
            }
        }
        let s2Demo = tmp.appendingPathComponent("塞尔达传说：时之笛 [0400486024DEC000].nup")
        try Data("demo".utf8).write(to: s2Demo)
        dropList.append(s2Demo)
        let totkDemo = tmp.appendingPathComponent("塞尔达传说：王国之泪 [0100F2C0115B6000][v1.2.1].nsp")
        try Data("demo".utf8).write(to: totkDemo)
        dropList.append(totkDemo)
        let dreadDemo = tmp.appendingPathComponent("密特罗德 生存恐惧 [010093801237C000][v2.1.0].nsp")
        try Data("demo".utf8).write(to: dreadDemo)
        dropList.append(dreadDemo)

        store.handleDroppedURLs(dropList)
        store.toastMessage = nil
        await store.artworkStore.waitForAllFetches()
        if let ot2 = store.library.entries.first(where: { $0.titleID == "0100A3501946E000" }) {
            store.selectedGameID = ot2.titleID
        }
        try await pumpAndSnapshot("02-home-populated.png")

        // 3. Export Page with expanded Engine Drawer on Metroid Dread + standalone MNG selected (shows save-interop warning!)
        if let dread = store.library.entries.first(where: { $0.titleID == "010093801237C000" }) {
            store.openExport(for: dread)
            store.exportSession.drawerExpanded = true
            store.exportSession.macEngineOverride = .macNativeGames
        }
        try await pumpAndSnapshot("03-export-drawer-warn.png")

        // 4. Export Page + Signing Key Modal (choose step -> generateBackup step -> import step)
        store.exportSession.openSigningKeyModal()
        try await pumpAndSnapshot("04-signing-modal-choose.png")
        store.exportSession.signingModalStep = .generateBackup
        try await pumpAndSnapshot("05-signing-modal-backup.png")
        store.exportSession.signingModalStep = .importExisting
        try await pumpAndSnapshot("06-signing-modal-import.png")
        store.exportSession.closeSigningKeyModal()

        // 5. Export Page + Live Preflight Overlay on OCTOPATH TRAVELER II
        if let ot2 = store.library.entries.first(where: { $0.titleID == "0100A3501946E000" }) {
            store.openExport(for: ot2)
            store.exportSession.drawerExpanded = false
            store.exportSession.startPreflight(for: ot2)
            try await Task.sleep(nanoseconds: 1_800_000_000)
            try await pumpAndSnapshot("07-preflight.png")
        }

        // 6. Export Session View snapshots (running, failed recovery, completed delivery)
        if let ot2 = store.library.entries.first(where: { $0.titleID == "0100A3501946E000" }) {
            store.activeScreen = .session
            store.exportSession.applySimulatedSession(
                game: ot2,
                phase: .running,
                platforms: [.macOS, .android],
                currentPlatform: .android,
                milestones: [
                    .macOS: [
                        .checkProfileAndExtract: .completed(detail: "完成"),
                        .rewriteGameCode: .completed(detail: "完成"),
                        .translateShaders: .completed(detail: "完成"),
                        .linkAndPackage: .completed(detail: "完成"),
                    ],
                    .android: [
                        .checkProfileAndExtract: .completed(detail: "已复用"),
                        .rewriteGameCode: .completed(detail: "完成"),
                        .translateShaders: .completed(detail: "13,980 / 13,980"),
                        .linkAndPackage: .completed(detail: "完成"),
                        .installAndPushData: .running(detail: "推送 .romfs 37.7 MiB/s", fraction: 0.62),
                    ],
                ],
                artifacts: [
                    .macOS: ExportPlatformArtifacts(platform: .macOS, macAppURL: tmp.appendingPathComponent("exports/mac/OCTOPATH TRAVELER II.app")),
                ],
                reusedSeedForAndroid: true,
                elapsedSeconds: 214,
                transferSpeedMiBPerSec: 37.7,
                logs: ["[preflight] 全部通过", "[macOS] ✓ 出包完成", "[android] ① 检查 Profile 与解包：已复用 build-seeds/0100A3501946E000", "[android] ⑤ 推送 .romfs 37.7 MiB/s"]
            )
            try await pumpAndSnapshot("08-session-running.png")

            let failure = ExportFailureInfo(
                kind: .installDeniedByUser,
                platform: .android,
                milestone: .installAndPushData,
                headline: "安装未在手机端确认（或已超时取消）",
                detail: "请解锁手机，点击「重新安装」后在 ColorOS 安装页点击「继续安装」"
            )
            store.exportSession.applySimulatedSession(
                game: ot2,
                phase: .failed(failure),
                platforms: [.macOS, .android],
                currentPlatform: .android,
                milestones: [
                    .macOS: [
                        .checkProfileAndExtract: .completed(detail: "完成"),
                        .rewriteGameCode: .completed(detail: "完成"),
                        .translateShaders: .completed(detail: "完成"),
                        .linkAndPackage: .completed(detail: "完成"),
                    ],
                    .android: [
                        .checkProfileAndExtract: .completed(detail: "已复用"),
                        .rewriteGameCode: .completed(detail: "完成"),
                        .translateShaders: .completed(detail: "完成"),
                        .linkAndPackage: .completed(detail: "完成"),
                        .installAndPushData: .failed(reason: failure.headline),
                    ],
                ],
                artifacts: [
                    .macOS: ExportPlatformArtifacts(platform: .macOS, macAppURL: tmp.appendingPathComponent("exports/mac/OCTOPATH TRAVELER II.app")),
                ],
                reusedSeedForAndroid: true,
                elapsedSeconds: 264,
                logs: ["[android] ✕ Failure [-99] confirmation timed out"]
            )
            try await pumpAndSnapshot("09-session-failed.png")

            store.exportSession.applySimulatedSession(
                game: ot2,
                phase: .completed,
                platforms: [.macOS, .android],
                currentPlatform: nil,
                milestones: [:],
                artifacts: [
                    .macOS: ExportPlatformArtifacts(platform: .macOS, macAppURL: tmp.appendingPathComponent("exports/mac/OCTOPATH TRAVELER II.app")),
                    .android: ExportPlatformArtifacts(
                        platform: .android,
                        androidAPKURL: tmp.appendingPathComponent("exports/android/0100A3501946E000/OCTOPATH TRAVELER II.apk"),
                        androidRomfsURL: tmp.appendingPathComponent("exports/android/0100A3501946E000/OCTOPATH TRAVELER II.romfs"),
                        androidPackageID: "app.karto.game.t0100a3501946e000",
                        installedDeviceName: "OPPO Find X10"
                    ),
                ],
                reusedSeedForAndroid: true,
                elapsedSeconds: 412,
                logs: ["[done] 全部目标平台已完成"]
            )
            try await pumpAndSnapshot("10-session-completed.png")

            // 7. Phase P2.2 Save Center & Free Space (per-game locked saves + global overview)
            func captureSheet<V: View>(_ view: V, size sheetSize: NSSize, filename: String) async throws {
                let sw = NSWindow(
                    contentRect: NSRect(origin: NSPoint(x: 160, y: 120), size: sheetSize),
                    styleMask: [.titled, .closable, .fullSizeContentView],
                    backing: .buffered,
                    defer: false
                )
                sw.isReleasedWhenClosed = false
                sw.titleVisibility = .hidden
                sw.titlebarAppearsTransparent = true
                sw.appearance = NSAppearance(named: .darkAqua)
                sw.backgroundColor = NSColor(srgbRed: 0.06, green: 0.07, blue: 0.10, alpha: 1.0)
                let sh = NSHostingView(rootView: view)
                sh.frame = NSRect(origin: .zero, size: sheetSize)
                sw.contentView = sh
                sw.orderFront(nil)
                defer { sw.close() }
                try await Task.sleep(nanoseconds: 450_000_000)
                sh.layoutSubtreeIfNeeded()
                let dest = outDir.appendingPathComponent(filename)
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                proc.arguments = ["-x", "-o", "-l", String(sw.windowNumber), dest.path]
                if (try? proc.run()) != nil {
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0,
                       let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path),
                       let sz = attrs[.size] as? NSNumber, sz.intValue > 1024 {
                        return
                    }
                }
                if let rep = sh.bitmapImageRepForCachingDisplay(in: sh.bounds) {
                    sh.cacheDisplay(in: sh.bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try png.write(to: dest)
                    }
                }
            }

            let saveDir = try paths.macAccountSaveDirectory(for: ot2.titleID)
            try FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
            try Data(repeating: 0x41, count: 65536).write(to: saveDir.appendingPathComponent("MJSaveData1"))
            let workDir = tmp.appendingPathComponent("build-work/\(ot2.titleID)", isDirectory: true)
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            try Data(repeating: 0x42, count: 262_144).write(to: workDir.appendingPathComponent("shaders.bin"))
            let androidDir = try paths.androidExportDirectory(for: ot2.titleID)
            try FileManager.default.createDirectory(at: androidDir, withIntermediateDirectories: true)
            try Data(repeating: 0x43, count: 524_288).write(to: androidDir.appendingPathComponent("OCTOPATH TRAVELER II.apk"))

            store.openSaveCenter(for: ot2)
            await store.saveCenter.refresh()
            _ = await store.saveCenter.createLocalMacSnapshot()
            try await captureSheet(
                SaveCenterView(game: ot2, appStore: store),
                size: NSSize(width: 720, height: 610),
                filename: "11-save-center.png"
            )
            store.closeSaveCenter()

            store.openFreeSpace(for: ot2, overview: false)
            store.storageStore.toggleSelection(.buildWork)
            try await captureSheet(
                FreeSpaceView(appStore: store, gameID: ot2.titleID, startsInOverview: false),
                size: NSSize(width: 700, height: 680),
                filename: "12-free-space-game.png"
            )

            store.storageStore.loadOverview()
            try await captureSheet(
                FreeSpaceView(appStore: store, gameID: ot2.titleID, startsInOverview: true),
                size: NSSize(width: 700, height: 680),
                filename: "13-free-space-overview.png"
            )
            store.closeFreeSpace()

            // 8. Phase I1 iOS 26+ Shared Shell Export Page & Completion Delivery Card
            let samplePhone = AppleDeviceInfo(
                id: "11111111-2222-3333-4444-555555555555",
                udid: "00008120-0011223344556677",
                name: "Test iPhone",
                modelName: "iPhone 15",
                productType: "iPhone15,4",
                osVersion: "27.2.1",
                transport: .wifi,
                developerModeEnabled: true,
                isPaired: true
            )
            let sampleTeam = AppleSigningTeam(
                id: "TEAM123456",
                displayName: "Karto Team",
                identityName: "Apple Development: user@example.com (CERT000001)",
                supportsIncreasedMemory: true
            )
            store.appleDeviceStore.applySimulatedState(state: .ready([samplePhone]), signingTeams: [sampleTeam])
            store.openExport(for: ot2)
            store.exportSession.macSelected = false
            store.exportSession.androidSelected = false
            store.exportSession.iosSelected = true
            store.exportSession.drawerExpanded = true
            try await pumpAndSnapshot("14-export-ios-shell.png")

            store.activeScreen = .session
            store.exportSession.applySimulatedSession(
                game: ot2,
                phase: .completed,
                platforms: [.macOS, .iOS],
                currentPlatform: nil,
                milestones: [:],
                artifacts: [
                    .macOS: ExportPlatformArtifacts(platform: .macOS, macAppURL: tmp.appendingPathComponent("exports/mac/OCTOPATH TRAVELER II.app")),
                    .iOS: ExportPlatformArtifacts(
                        platform: .iOS,
                        iosFrameworkURL: paths.iosShellFrameworksDirectory.appendingPathComponent("DmGame0100A3501946E000.framework"),
                        iosRomfsImageURL: paths.iosShellImagesDirectory.appendingPathComponent("0100A3501946E000/romfs.img"),
                        iosShellBundleID: BrandConfig.iosShellBundleID,
                        installedDeviceName: "iPhone 15（Test iPhone）"
                    ),
                ],
                elapsedSeconds: 318,
                logs: ["[iOS] ✓ Karto 共享壳安装成功", "[iOS] ✓ romfs.img + DMMSLTR1 推送完成"]
            )
            try await pumpAndSnapshot("15-session-ios-completed.png")
        }
    }

    /// Stage 4 visual capture: ExportView + expanded ExportEngineDrawerView with independent App Icon
    /// (both default native-icon mode and custom designated app-icon mode) at 1200x750 and 980x640.
    @MainActor
    func testStage4ExportAppIconDrawerVisualCapture() async throws {
        guard let outDirPath = ProcessInfo.processInfo.environment["KARTO_CAPTURE_SCREENS_DIR"],
              !outDirPath.isEmpty else {
            throw XCTSkip("Set KARTO_CAPTURE_SCREENS_DIR to render Stage 4 export app icon snapshots.")
        }
        let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-stage4-visual-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let paths = KartoPaths(root: tmp.appendingPathComponent("Karto", isDirectory: true))
        try paths.ensureBaseDirectories()

        let gameDir = tmp.appendingPathComponent("TotK", isDirectory: true)
        try FileManager.default.createDirectory(at: gameDir, withIntermediateDirectories: true)

        let store = AppStore(paths: paths)
        let entry = GameCatalogEntry(
            titleID: "0100F2C0115B6000",
            title: "塞尔达传说 王国之泪",
            englishTitle: "The Legend of Zelda: Tears of the Kingdom",
            switchGeneration: .switch1,
            baseVersion: "v1.0.0",
            updateVersion: "v1.2.1",
            sourcePaths: [gameDir.path],
            requiresProdKeys: true,
            hasBase: true,
            hasUpdate: true,
            dlcCount: 0,
            totalSizeBytes: 17_600_000_000,
            containsCompressedContainer: false,
            warnings: [],
            exportedPlatforms: [.macOS],
            macAppPath: tmp.appendingPathComponent("exports/mac/TotK.app").path,
            androidApkPath: nil,
            androidRomfsPath: nil,
            androidCompat: AndroidCompatBadge(tier: .playable, label: "droidplay 可玩", detail: nil),
            addedAt: Date()
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try enc.encode([entry]).write(to: paths.catalogFile, options: .atomic)
        store.library.load()

        let fallbackSquare = makeTestGradientPNG(size: 160, r1: 30, g1: 90, b1: 110, r2: 18, g2: 45, b2: 68)
        let customIcon = makeTestGradientPNG(size: 160, r1: 215, g1: 138, b1: 42, r2: 120, g2: 52, b2: 24)
        try fallbackSquare.write(to: paths.coversDirectory.appendingPathComponent("0100F2C0115B6000-cover.png"))
        store.artworkStore.preloadCached(requests: [(entry.titleID, [entry.titleID])])
        store.openExport(for: entry)
        store.exportSession.macSelected = true
        store.exportSession.androidSelected = true
        store.exportSession.iosSelected = false
        store.exportSession.androidExportOnly = true
        store.exportSession.iosExportOnly = true
        store.exportSession.drawerExpanded = true

        @MainActor
        func snapWindow(_ name: String, width: CGFloat, height: CGFloat) async throws {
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

            try await Task.sleep(nanoseconds: 380_000_000)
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
                       let sz = attrs[.size] as? NSNumber, sz.intValue > 1024 {
                        return
                    }
                }
            }
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds),
                  let png = {
                      hosting.cacheDisplay(in: hosting.bounds, to: rep)
                      return rep.representation(using: .png, properties: [:])
                  }() else {
                XCTFail("Failed to snapshot \(name)")
                return
            }
            try png.write(to: dest)
        }

        @MainActor
        func snapDrawer(_ name: String, width: CGFloat) throws {
            let live = store.library.entries.first(where: { $0.titleID == entry.titleID }) ?? entry
            let view = ExportEngineDrawerView(
                game: live,
                session: store.exportSession,
                deviceStore: store.deviceStore,
                library: store.library,
                artworkStore: store.artworkStore
            )
            .padding(24)
            .frame(width: width)
            .background(KartoTheme.canvas)
            .environment(\.colorScheme, .dark)

            let renderer = ImageRenderer(content: view)
            renderer.scale = 2.0
            guard let cgImg = renderer.cgImage else {
                XCTFail("ImageRenderer failed for \(name)")
                return
            }
            let rep = NSBitmapImageRep(cgImage: cgImg)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                XCTFail("PNG encoding failed for \(name)")
                return
            }
            try png.write(to: outDir.appendingPathComponent(name))
        }

        // State A: Default native icon mode
        try await snapWindow("stage4-mac-export-default-icon-1200x750.png", width: 1200, height: 750)
        try snapDrawer("stage4-mac-drawer-default-1152.png", width: 1152)
        try snapDrawer("stage4-mac-drawer-default-932.png", width: 932)

        // State B: User explicitly designated custom independent app icon (all 3 platforms enabled)
        store.exportSession.iosSelected = true
        XCTAssertNil(store.exportSession.setCustomAppIcon(for: entry.titleID, imageData: customIcon))
        try await snapWindow("stage4-mac-export-custom-icon-980x640.png", width: 980, height: 640)
        try snapDrawer("stage4-mac-drawer-custom-1152.png", width: 1152)
        try snapDrawer("stage4-mac-drawer-custom-932.png", width: 932)
    }

    /// Outer-loop regression guard: when FlowWrapHStack wraps onto multiple rows at minimum window width (980x640),
    /// ExportEngineDrawerView must grow vertically so wrapped Mac engine chips never overlap the Android row below.
    @MainActor
    func testExportEngineDrawerGrowsCleanlyAtMinimumWidthWithoutRowOverlap() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-drawer-layout-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let paths = KartoPaths(root: tmp)
        try paths.ensureBaseDirectories()

        let store = AppStore(paths: paths)
        let entry = GameCatalogEntry(
            titleID: "0100F2C0115B6000",
            title: "塞尔达传说 王国之泪",
            sourcePaths: [tmp.path],
            requiresProdKeys: true,
            hasUpdate: false,
            dlcCount: 0
        )
        store.openExport(for: entry)
        store.exportSession.macSelected = true
        store.exportSession.androidSelected = true
        store.exportSession.iosSelected = false
        store.exportSession.drawerExpanded = true

        func measureHeight(width: CGFloat) -> CGFloat {
            let renderer = ImageRenderer(
                content: ExportEngineDrawerView(
                    game: entry,
                    session: store.exportSession,
                    deviceStore: store.deviceStore,
                    library: store.library,
                    artworkStore: store.artworkStore
                )
                .frame(width: width)
            )
            renderer.scale = 1.0
            return CGFloat(renderer.cgImage?.height ?? 0)
        }

        let wideHeight = measureHeight(width: 1136)
        let narrowHeight = measureHeight(width: 820)
        // At narrower width where TotK's 3 Mac engine chips wrap to a second line, drawer height must expand by >= 28pt
        XCTAssertGreaterThanOrEqual(
            narrowHeight - wideHeight,
            28,
            "FlowWrapHStack wrapped chips did not expand drawer height (wide=\(wideHeight), narrow=\(narrowHeight))"
        )
    }

    /// Outer-loop regression guard: prevents macOS Tahoe four-corner white crescent halos by ensuring
    /// UnifiedTitlebarChrome configures an opaque Dark Aqua window with dark canvas background (never clear/light).
    @MainActor
    func testUnifiedTitlebarChromeConfiguresOpaqueDarkCanvasWindowWithoutWhiteCornerHalos() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-window-chrome-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let paths = KartoPaths(root: tmp)
        try paths.ensureBaseDirectories()

        let store = AppStore(paths: paths)
        let size = NSSize(width: 1200, height: 750)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 100), size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        // Start with default Aqua + white background to simulate macOS Light Mode launch
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = .white
        let hosting = NSHostingView(rootView: KartoRootView(store: store).frame(width: size.width, height: size.height))
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.orderFront(nil)
        defer { window.close() }

        try await Task.sleep(nanoseconds: 250_000_000)
        hosting.layoutSubtreeIfNeeded()

        XCTAssertEqual(window.appearance?.name, .darkAqua)
        XCTAssertTrue(window.isOpaque)
        let bg = try XCTUnwrap(window.backgroundColor.usingColorSpace(.sRGB))
        XCTAssertLessThan(bg.redComponent, 0.1)
        XCTAssertLessThan(bg.greenComponent, 0.1)
        XCTAssertLessThan(bg.blueComponent, 0.12)
        XCTAssertGreaterThan(bg.alphaComponent, 0.99)

        // Verify left titlebar accessory dynamically expands without truncating "游戏库 N" when library count grows.
        let initialLeftWidth = window.titlebarAccessoryViewControllers.first?.view.frame.width ?? 0
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let entries = [
            GameCatalogEntry(
                titleID: "010012345678A000", title: "游戏一", sourcePaths: [tmp.path],
                requiresProdKeys: true, hasUpdate: false, dlcCount: 0
            ),
            GameCatalogEntry(
                titleID: "010012345678B000", title: "游戏二", sourcePaths: [tmp.path],
                requiresProdKeys: true, hasUpdate: false, dlcCount: 0
            ),
        ]
        try enc.encode(entries).write(to: paths.catalogFile, options: .atomic)
        store.library.load()
        try await Task.sleep(nanoseconds: 250_000_000)
        let updatedLeftWidth = window.titlebarAccessoryViewControllers.first?.view.frame.width ?? 0
        XCTAssertGreaterThan(
            updatedLeftWidth,
            initialLeftWidth + 6,
            "Left titlebar accessory must expand asynchronously to fit the library count badge without truncating"
        )
    }

    @MainActor
    func testFoldHomeMiddleSpineOverlayConsistencyAcrossSelectionChanges() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-fold-spine-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let paths = KartoPaths(root: tmp)
        try paths.ensureBaseDirectories()

        let store = AppStore(paths: paths)
        store.artworkStore.automaticMatching = false

        let ids = ["010012345678A000", "010012345678B000", "010012345678C000"]
        let names = ["游戏一 Alpha", "萨尔达传说 王国之泪", "歧路旅人 II"]
        let entries = zip(ids, names).map { id, name in
            GameCatalogEntry(
                titleID: id, title: name, sourcePaths: [tmp.path],
                requiresProdKeys: false, hasUpdate: false, dlcCount: 0
            )
        }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(entries).write(to: paths.catalogFile, options: .atomic)
        // Bright uniform 16:9 cyan banners so both top dim (y=0.25) and bottom gradient (y=0.88) are testable
        let cyanPNG = makeTestGradientPNG(width: 960, height: 540, r1: 110, g1: 235, b1: 245, r2: 110, g2: 235, b2: 245)
        for id in ids {
            try cyanPNG.write(to: paths.coversDirectory.appendingPathComponent("\(id)-banner.jpg"))
        }
        store.library.load()
        store.artworkStore.preloadCached(requests: ids.map { ($0, [$0]) })
        store.selectedGameID = ids[0]

        let size = NSSize(width: 1000, height: 659)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 120, y: 120), size: size),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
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

        let captureDir = ProcessInfo.processInfo.environment["KARTO_FOLD_DEBUG_DIR"]
        func sample(
            _ label: String,
            spineMidLeft: Double,
            spineMidRight: Double
        ) throws -> (topLeftG: CGFloat, topRightG: CGFloat, botLeftG: CGFloat, botRightG: CGFloat) {
            let wid = window.windowNumber
            let pngPath = (captureDir ?? tmp.path) + "/\(label).png"
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-x", "-o", "-l", String(wid), pngPath]
            try proc.run()
            proc.waitUntilExit()
            let img = try XCTUnwrap(NSImage(contentsOfFile: pngPath))
            let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(img.tiffRepresentation)))
            func sampleRow(_ yf: Double) throws -> (CGFloat, CGFloat) {
                let shift = 0.048 * (1 - 2 * yf)
                let y = Int(Double(rep.pixelsHigh) * yf)
                let lx = Int(Double(rep.pixelsWide) * (spineMidLeft + shift + 0.02))
                let rx = Int(Double(rep.pixelsWide) * (spineMidRight + shift - 0.02))
                return (try XCTUnwrap(rep.colorAt(x: lx, y: y)).greenComponent,
                        try XCTUnwrap(rep.colorAt(x: rx, y: y)).greenComponent)
            }
            let (tl, tr) = try sampleRow(0.25)
            let (bl, br) = try sampleRow(0.88)
            print("FOLD_SAMPLE \(label): top=(\(tl), \(tr)) bot=(\(bl), \(br))")
            return (tl, tr, bl, br)
        }

        try await Task.sleep(nanoseconds: 450_000_000)
        let s1 = try sample("fold-01-initial", spineMidLeft: 0.753, spineMidRight: 0.8765)

        store.selectedGameID = ids[1]
        try await Task.sleep(nanoseconds: 700_000_000)
        store.selectedGameID = ids[0]
        try await Task.sleep(nanoseconds: 700_000_000)
        let s2 = try sample("fold-01-after-02", spineMidLeft: 0.753, spineMidRight: 0.8765)

        store.selectedGameID = ids[2]
        try await Task.sleep(nanoseconds: 700_000_000)
        let s3 = try sample("fold-03-after-01", spineMidLeft: 0.1235, spineMidRight: 0.247)

        for (name, s) in [("initial", s1), ("after-02->01", s2), ("after-01->03", s3)] {
            XCTAssertLessThan(abs(s.topLeftG - s.topRightG), 0.06, "\(name) top split shadow: \(s)")
            XCTAssertLessThan(abs(s.botLeftG - s.botRightG), 0.06, "\(name) bottom split shadow: \(s)")
            XCTAssertLessThan(s.botLeftG, 0.25, "\(name) bottom left missing dark gradient: \(s)")
            XCTAssertLessThan(s.botRightG, 0.25, "\(name) bottom right missing dark gradient: \(s)")
        }
    }

    @MainActor
    func testSimplifiedDevicePopoverVisualCapture() async throws {
        guard let outDirPath = ProcessInfo.processInfo.environment["KARTO_CAPTURE_SCREENS_DIR"],
              !outDirPath.isEmpty else {
            throw XCTSkip("Set KARTO_CAPTURE_SCREENS_DIR to render device popover walkthrough snapshots.")
        }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-device-popover-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let paths = KartoPaths(root: tmp)
        try paths.ensureBaseDirectories()
        let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let android = AndroidDeviceStore(paths: paths)
        let apple = AppleDeviceStore(paths: paths)
        let device = AppleDeviceInfo(
            id: "11111111-2222-3333-4444-555555555555",
            udid: "00008120-0011223344556677",
            name: "franklin",
            modelName: "iPhone 15",
            productType: "iPhone15,4",
            osVersion: "27.2.1",
            transport: .wifi,
            developerModeEnabled: true,
            isPaired: true
        )
        let team = AppleSigningTeam(
            id: "6M5J2RABCD",
            displayName: "Beijing Changwei Shilai Management Consulting Co., Ltd",
            identityName: "Apple Development: Test (6M5J2RABCD)",
            supportsIncreasedMemory: true
        )
        apple.applySimulatedState(state: .ready([device]), signingTeams: [team])

        let pill = TopBarDevicePillView(
            deviceStore: android,
            appleDeviceStore: apple,
            activeTitleID: "0100F2C0115B6000",
            onInstallAdb: {},
            onOpenSaveCenter: {},
            onToast: { _ in }
        )

        let card = pill.devicePopoverContent
            .frame(width: 384)
            .padding(15)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(KartoTheme.surfacePopover)
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14)))
            )
            .padding(24)
            .background(KartoTheme.canvas)
            .preferredColorScheme(.dark)

        let renderer = ImageRenderer(content: card)
        renderer.scale = 2.0
        let cg = try XCTUnwrap(renderer.cgImage)
        let dest = outDir.appendingPathComponent("device-popover-simplified.png")
        let out = NSMutableData()
        let imgDest = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(imgDest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(imgDest))
        try (out as Data).write(to: dest)
    }

    private func makeTestGradientPNG(size: Int, r1: UInt8, g1: UInt8, b1: UInt8, r2: UInt8, g2: UInt8, b2: UInt8) -> Data {
        makeTestGradientPNG(width: size, height: size, r1: r1, g1: g1, b1: b1, r2: r2, g2: g2, b2: b2)
    }

    private func makeTestGradientPNG(width: Int, height: Int, r1: UInt8, g1: UInt8, b1: UInt8, r2: UInt8, g2: UInt8, b2: UInt8) -> Data {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let t = Double(y) / Double(max(1, height - 1))
            let r = UInt8(Double(r1) * (1 - t) + Double(r2) * t)
            let g = UInt8(Double(g1) * (1 - t) + Double(g2) * t)
            let b = UInt8(Double(b1) * (1 - t) + Double(b2) * t)
            for x in 0..<width {
                let idx = (y * width + x) * 4
                pixels[idx] = r; pixels[idx + 1] = g; pixels[idx + 2] = b; pixels[idx + 3] = 255
            }
        }
        return pixels.withUnsafeMutableBytes { buf in
            let ctx = CGContext(
                data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            let img = ctx.makeImage()!
            let out = NSMutableData()
            let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, img, nil)
            CGImageDestinationFinalize(dest)
            return out as Data
        }
    }
}
