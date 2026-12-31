import AppKit
import KartoCore
@testable import KartoLauncher
import KartoModel
import SwiftUI
import XCTest

final class BilingualVisualWalkthroughTests: XCTestCase {
    @MainActor
    func testBilingualVisualWalkthroughCapture() async throws {
        guard let outDirPath = ProcessInfo.processInfo.environment["KARTO_BILINGUAL_SCREENS_DIR"],
              !outDirPath.isEmpty else {
            throw XCTSkip("Set KARTO_BILINGUAL_SCREENS_DIR to render bilingual macOS walkthrough snapshots.")
        }
        let prevPref = KartoL10n.selectedPreference
        defer { _ = KartoL10n.setLanguage(prevPref) }

        let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-bilingual-visual-\(UUID().uuidString)", isDirectory: true)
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

        let defaultSize = NSSize(width: 1200, height: 750)
        let minSize = NSSize(width: 980, height: 640)

        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 60, y: 60), size: defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(srgbRed: 0.043, green: 0.051, blue: 0.071, alpha: 1.0)
        let hosting = NSHostingView(rootView: KartoRootView(store: store))
        hosting.frame = NSRect(origin: .zero, size: defaultSize)
        window.contentView = hosting
        var currentSize = defaultSize

        func resizeWindow(_ size: NSSize) {
            currentSize = size
            window.setContentSize(size)
            hosting.frame = NSRect(origin: .zero, size: size)
        }

        window.orderFront(nil)
        defer { window.close() }

        func snapWindow(_ name: String) async throws {
            try await Task.sleep(nanoseconds: 350_000_000)
            window.contentView?.layoutSubtreeIfNeeded()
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
            guard let view = window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds),
                  let png = { view.cacheDisplay(in: view.bounds, to: rep); return rep.representation(using: .png, properties: [:]) }() else {
                XCTFail("Failed to capture \(name) at \(currentSize)")
                return
            }
            try png.write(to: dest)
        }

        func snapSheet<V: View>(_ view: V, size: NSSize, name: String) async throws {
            let sw = NSWindow(
                contentRect: NSRect(origin: NSPoint(x: 120, y: 100), size: size),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            sw.isReleasedWhenClosed = false
            sw.titleVisibility = .hidden
            sw.titlebarAppearsTransparent = true
            sw.appearance = NSAppearance(named: .darkAqua)
            sw.backgroundColor = NSColor(srgbRed: 0.06, green: 0.07, blue: 0.10, alpha: 1.0)
            let sh = NSHostingView(
                rootView: view
                    .environment(\.kartoLanguage, store.resolvedLanguage)
                    .environment(\.locale, store.resolvedLanguage.locale)
            )
            sh.frame = NSRect(origin: .zero, size: size)
            sw.contentView = sh
            sw.orderFront(nil)
            defer { sw.close() }
            try await Task.sleep(nanoseconds: 350_000_000)
            sh.layoutSubtreeIfNeeded()
            let dest = outDir.appendingPathComponent(name)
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

        // 1. English Empty State (1200x750 & 980x640)
        store.setLanguage(.en, persist: false)
        try await snapWindow("en-01-home-empty-1200.png")
        resizeWindow(minSize)
        try await snapWindow("en-01-home-empty-980.png")
        resizeWindow(defaultSize)

        // Seed synthetic games (mix of English & Chinese + Switch 2 + long title stress test)
        let files: [(String, Data)] = [
            ("OCTOPATH TRAVELER II [0100A3501946E000][v1.1.1].nsp", Data("demo".utf8)),
            ("The Legend of Zelda Tears of the Kingdom [0100F2C0115B6000][v1.2.1].nsp", Data("demo".utf8)),
            ("Metroid Dread [010093801237C000][v2.1.0].nsp", Data("demo".utf8)),
            ("Mario Kart World [0400C3F00006E000][v1.8.0].nup", Data("demo".utf8)),
            ("塞尔达传说：时之笛 [0400486024DEC000].nup", Data("demo".utf8)),
        ]
        var urls: [URL] = []
        for (name, data) in files {
            let u = tmp.appendingPathComponent(name)
            try data.write(to: u)
            urls.append(u)
        }
        store.handleDroppedURLs(urls)
        store.toastMessage = nil

        // Seed simulated Apple device for iOS Shared Shell testing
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

        let ot2 = try XCTUnwrap(store.library.entries.first(where: { $0.titleID == "0100A3501946E000" }))
        let dread = try XCTUnwrap(store.library.entries.first(where: { $0.titleID == "010093801237C000" }))
        store.selectedGameID = ot2.titleID

        // 2. English Home Populated (1200x750 & 980x640)
        try await snapWindow("en-02-home-populated-1200.png")
        resizeWindow(minSize)
        try await snapWindow("en-03-home-populated-980.png")

        // 3. English Library Overview (1200x750)
        resizeWindow(defaultSize)
        store.activeScreen = .library
        try await snapWindow("en-04-library-overview-1200.png")
        store.openHome()

        // 4. English Export Page with Engine Drawer expanded (1200x750 & 980x640)
        store.openExport(for: dread)
        store.exportSession.drawerExpanded = true
        store.exportSession.macEngineOverride = .macNativeGames
        store.exportSession.iosSelected = true
        try await snapWindow("en-05-export-drawer-1200.png")
        resizeWindow(minSize)
        try await snapWindow("en-06-export-drawer-980.png")

        // 5. English Signing Key Modal (choose step)
        resizeWindow(defaultSize)
        store.exportSession.openSigningKeyModal()
        try await snapWindow("en-07-signing-modal-en.png")
        store.exportSession.closeSigningKeyModal()

        // 6. English Export Session Progress
        store.activeScreen = .session
        store.exportSession.applySimulatedSession(
            game: ot2,
            phase: .running,
            platforms: [.macOS, .android, .iOS],
            currentPlatform: .android,
            milestones: [
                .macOS: [
                    .checkProfileAndExtract: .completed(detail: "Done"),
                    .rewriteGameCode: .completed(detail: "Done"),
                    .translateShaders: .completed(detail: "Done"),
                    .linkAndPackage: .completed(detail: "Done"),
                ],
                .android: [
                    .checkProfileAndExtract: .completed(detail: "Reused"),
                    .rewriteGameCode: .completed(detail: "Done"),
                    .translateShaders: .completed(detail: "13,980 / 13,980"),
                    .linkAndPackage: .completed(detail: "Done"),
                    .installAndPushData: .running(detail: "Pushing .romfs 37.7 MiB/s", fraction: 0.62),
                ],
            ],
            artifacts: [
                .macOS: ExportPlatformArtifacts(platform: .macOS, macAppURL: tmp.appendingPathComponent("exports/mac/OCTOPATH TRAVELER II.app")),
            ],
            reusedSeedForAndroid: true,
            elapsedSeconds: 214,
            transferSpeedMiBPerSec: 37.7,
            logs: ["[preflight] All checks passed", "[macOS] ✓ Export complete"]
        )
        try await snapWindow("en-08-session-running-en.png")

        // 7. English Save Center & Free Space sheets
        let saveDir = try paths.macAccountSaveDirectory(for: ot2.titleID)
        try FileManager.default.createDirectory(at: saveDir, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 65536).write(to: saveDir.appendingPathComponent("MJSaveData1"))
        let workDir = tmp.appendingPathComponent("build-work/\(ot2.titleID)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        try Data(repeating: 0x42, count: 262_144).write(to: workDir.appendingPathComponent("shaders.bin"))

        store.openSaveCenter(for: ot2)
        await store.saveCenter.refresh()
        _ = await store.saveCenter.createLocalMacSnapshot()
        try await snapSheet(
            SaveCenterView(game: ot2, appStore: store),
            size: NSSize(width: 720, height: 610),
            name: "en-09-save-center.png"
        )
        store.closeSaveCenter()

        store.openFreeSpace(for: ot2, overview: false)
        store.storageStore.toggleSelection(.buildWork)
        try await snapSheet(
            FreeSpaceView(appStore: store, gameID: ot2.titleID, startsInOverview: false),
            size: NSSize(width: 700, height: 680),
            name: "en-10-free-space.png"
        )
        store.closeFreeSpace()

        // 8. Switch live back to Simplified Chinese and capture ZH Home at 1200x750 & 980x640
        store.activeScreen = .home
        store.setLanguage(.zhHans, persist: false)
        resizeWindow(defaultSize)
        try await Task.sleep(nanoseconds: 650_000_000)
        try await snapWindow("zh-01-home-populated-1200.png")
        resizeWindow(minSize)
        try await snapWindow("zh-02-home-populated-980.png")
    }
}
