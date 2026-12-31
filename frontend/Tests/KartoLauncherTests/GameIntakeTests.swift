// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import AppKit
import KartoCore
@testable import KartoLauncher
import KartoModel
import SwiftUI
import XCTest

@MainActor
final class GameIntakeTests: XCTestCase {
    private let paths = KartoPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))

    private func fixture() throws -> (AppStore, URL, URL) {
        try paths.ensureBaseDirectories()
        let store = AppStore(paths: paths, repoRoot: paths.root)
        store.artworkStore.automaticMatching = false
        let a = paths.root.appendingPathComponent("First [010012345678A000].nsp")
        let b = paths.root.appendingPathComponent("Second [010012345678C000].nsp")
        for file in [a, b] { try Data("PFS0".utf8).write(to: file) }
        return (store, a, b)
    }

    func testSelectionCommitDuplicateAndRemove() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (store, a, b) = try fixture()
        let controller = GameIntakeController()
        store.library.searchQuery = "Old"
        store.library.filterGroup = .androidBuilt
        controller.receive([a, b], appStore: store)
        await controller.operation?.value
        XCTAssertTrue(store.library.entries.isEmpty)
        XCTAssertFalse(controller.canReceive)
        let first = try XCTUnwrap(controller.rows.first)
        let second = try XCTUnwrap(controller.rows.last)
        first.selected = false
        second.draft.title = " "
        XCTAssertFalse(controller.canSave)
        second.draft.title = "  自定义名称  "
        controller.save(appStore: store)
        XCTAssertEqual(store.library.filteredEntries.map(\.title), ["自定义名称"])
        XCTAssertEqual(store.selectedGameID, second.id)
        controller.receive([b], appStore: store)
        await controller.operation?.value
        XCTAssertFalse(controller.isPresented)
        XCTAssertEqual(store.library.entries.count, 1)
        controller.presentEdit(try XCTUnwrap(store.selectedGame), appStore: store)
        await controller.operation?.value
        controller.askToRemove()
        controller.cancel()
        XCTAssertTrue(controller.canSave)
        XCTAssertEqual(store.library.entries.count, 1)
        controller.askToRemove()
        controller.remove(appStore: store)
        XCTAssertTrue(store.library.entries.isEmpty)
        XCTAssertNil(store.selectedGameID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
    }

    func testCancelledImportDoesNotReopenOverAnotherSession() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (store, a, b) = try fixture()
        let controller = GameIntakeController()
        controller.receive([a], appStore: store)
        let previous = controller.operation
        controller.cancel()
        controller.receive([b], appStore: store)
        await previous?.value
        await controller.operation?.value
        XCTAssertEqual(controller.rows.map(\.id), ["010012345678C000"])
        controller.cancel()
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.catalogFile.path))
    }

    func testCoverValidationAndManualChoiceSurviveReload() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (store, a, b) = try fixture()
        let controller = GameIntakeController()
        let cover = a.deletingPathExtension().appendingPathExtension("png")
        let source = try XCTUnwrap(KartoLauncherResources.bundle.url(forResource: "KartoLogo", withExtension: "png"))
        try FileManager.default.copyItem(at: source, to: cover)
        controller.receive([a], appStore: store)
        await controller.operation?.value
        let row = try XCTUnwrap(controller.rows.first)
        XCTAssertNotNil(row.localImage)
        XCTAssertEqual(row.draft.coverSelectionMode, .auto)
        XCTAssertNil(row.draft.coverData, "Auto-extracted sidecar image must not occupy personal-covers coverData")
        XCTAssertTrue(try XCTUnwrap(row.draft.extractedFallbackCoverData).starts(with: [0xff, 0xd8]))
        controller.replaceCover(from: b)
        await controller.operation?.value
        XCTAssertNotNil(controller.message)
        XCTAssertEqual(row.draft.coverSelectionMode, .auto)
        XCTAssertFalse(row.draft.prefersLocalCover)
        controller.replaceCover(from: cover)
        XCTAssertFalse(controller.canSave)
        await controller.operation?.value
        XCTAssertNil(controller.message)
        XCTAssertEqual(row.draft.coverSelectionMode, .customLocal)
        let arrivingBanner = try XCTUnwrap(KartoBrandAssets.foldArtwork(index: 2))
        XCTAssertTrue(row.image(matched: arrivingBanner) === row.localImage)
        row.draft.coverFocus = 0.32
        controller.save(appStore: store)
        let library = LibraryStore(paths: paths)
        library.load()
        let saved = try XCTUnwrap(library.entries.first)
        XCTAssertEqual(saved.effectiveCoverSelectionMode, .customLocal)
        XCTAssertTrue(saved.prefersLocalCover)
        XCTAssertEqual(saved.coverFocus, 0.32)
        let local = try XCTUnwrap(library.coverURL(for: saved))
        XCTAssertNotNil(NSImage(contentsOf: local))
        XCTAssertNotEqual(local, cover)
    }

    /// Outer-loop regression guard: batch editor height must stay bounded so its ScrollView never stretches the modal.
    func testBatchEditorStaysCompactWithoutStretchingScrollView() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (store, a, b) = try fixture()
        let controller = GameIntakeController()
        controller.receive([a, b], appStore: store)
        await controller.operation?.value
        let view = GameIntakeEditor(controller: controller, appStore: store, artwork: store.artworkStore, save: {})
        let hosting = NSHostingView(rootView: view.frame(width: 850))
        hosting.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(hosting.fittingSize.height, 344, "Batch GameIntakeEditor must stay bounded and never stretch vertically")
    }

    func testStage1IdentityConflictAndInferredBadgeVisualCapture() async throws {
        guard let outDirPath = ProcessInfo.processInfo.environment["KARTO_CAPTURE_SCREENS_DIR"],
              !outDirPath.isEmpty else {
            throw XCTSkip("Set KARTO_CAPTURE_SCREENS_DIR to render Stage 1 intake walkthrough snapshots.")
        }
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.ensureBaseDirectories()
        let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let store = AppStore(paths: paths, repoRoot: paths.root)
        store.artworkStore.automaticMatching = false

        // 1. Wrong-ID NUP (triggers identityConflict warning + embedded verified identity)
        let wrongNup = paths.root.appendingPathComponent("误标游戏名 [0100999999999000].nup")
        var nup = Data(count: 128 + 48 + 64)
        nup.replaceSubrange(0..<4, with: "NUP\u{1}".utf8)
        nup[4] = 128
        nup[8] = 128
        nup[72] = 1
        nup.replaceSubrange(128..<132, with: "TOC\u{1}".utf8)
        nup[132] = 1
        var tidLE = UInt64(0x0400_1510_0B51_4001).littleEndian
        withUnsafeBytes(of: &tidLE) { nup.replaceSubrange((128 + 48)..<(128 + 56), with: $0) }
        try nup.write(to: wrongNup)

        // 2. Filename-inferred Switch 1 NSP with long title (triggers "按文件名识别" badge)
        let sw1Long = paths.root.appendingPathComponent("超级马力欧兄弟 惊奇 特别收藏版 Super Mario Bros Wonder Long Title [010015100B514000][v0].nsp")
        try Data("PFS0".utf8).write(to: sw1Long)

        // Copy wide bundled artwork as cached banner so wide-image controls + conflict warning render together.
        if let wideImg = KartoBrandAssets.foldArtwork(index: 0),
           let tiff = wideImg.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) {
            try jpg.write(to: paths.coversDirectory.appendingPathComponent("040015100B514001-banner.jpg"))
        }

        func snapshot<V: View>(_ view: V, size: NSSize, name: String) async throws {
            let window = NSWindow(
                contentRect: NSRect(origin: NSPoint(x: 90, y: 90), size: size),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(srgbRed: 0.043, green: 0.051, blue: 0.071, alpha: 1.0)
            let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            hosting.frame = NSRect(origin: .zero, size: size)
            window.contentView = hosting
            window.orderFront(nil)
            defer { window.close() }
            try await Task.sleep(nanoseconds: 350_000_000)
            hosting.layoutSubtreeIfNeeded()
            let dest = outDir.appendingPathComponent(name)
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
                XCTFail("Failed to allocate bitmap rep for \(name)")
                return
            }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: dest)
        }

        // Single conflict item at default 1200x750 and minimum 980x640
        let singleCtrl = GameIntakeController()
        singleCtrl.receive([wrongNup], appStore: store)
        await singleCtrl.operation?.value
        XCTAssertEqual(singleCtrl.rows.first?.draft.identityConfidence, .conflicting)
        try await snapshot(
            GameIntakeOverlay(controller: singleCtrl, appStore: store),
            size: NSSize(width: 1200, height: 750),
            name: "stage1-conflict-single-1200x750.png"
        )
        try await snapshot(
            GameIntakeOverlay(controller: singleCtrl, appStore: store),
            size: NSSize(width: 980, height: 640),
            name: "stage1-conflict-single-980x640.png"
        )

        // Batch intake: conflict item + inferred Switch 1 item at default 1200x750 and minimum 980x640
        let batchCtrl = GameIntakeController()
        batchCtrl.receive([wrongNup, sw1Long], appStore: store)
        await batchCtrl.operation?.value
        XCTAssertEqual(batchCtrl.rows.count, 2)
        if let sw1Idx = batchCtrl.rows.firstIndex(where: { $0.id == "010015100B514000" }) {
            batchCtrl.cursor = sw1Idx
        }
        try await snapshot(
            GameIntakeOverlay(controller: batchCtrl, appStore: store),
            size: NSSize(width: 1200, height: 750),
            name: "stage1-batch-inferred-1200x750.png"
        )
        if let conflictIdx = batchCtrl.rows.firstIndex(where: { $0.id == "040015100B514001" }) {
            batchCtrl.cursor = conflictIdx
        }
        try await snapshot(
            GameIntakeOverlay(controller: batchCtrl, appStore: store),
            size: NSSize(width: 980, height: 640),
            name: "stage1-batch-conflict-980x640.png"
        )
    }

    // MARK: - Stage 2 Regression & Visual Walkthrough Tests

    private func solidJPEG(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            bytes[i] = r; bytes[i + 1] = g; bytes[i + 2] = b; bytes[i + 3] = 255
        }
        let ctx = try XCTUnwrap(CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let cg = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private func centerRGB(of image: NSImage) throws -> (r: UInt8, g: UInt8, b: UInt8) {
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (px[0], px[1], px[2])
    }

    func testSameFilenameOverwriteUpdatesKartoArtworkImageCacheImmediately() throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.ensureBaseDirectories()
        let url = paths.coversDirectory.appendingPathComponent("010012345678A000-banner.jpg")
        let redJPEG = try solidJPEG(width: 640, height: 360, r: 230, g: 30, b: 30)
        let greenJPEG = try solidJPEG(width: 640, height: 360, r: 30, g: 220, b: 50)

        try redJPEG.write(to: url, options: [.atomic])
        let first = try XCTUnwrap(KartoArtworkImageCache.image(at: url))
        let firstRGB = try centerRGB(of: first)
        XCTAssertGreaterThan(firstRGB.r, 180)
        XCTAssertLessThan(firstRGB.g, 80)

        // Overwrite exact same filename atomically and invalidate -> immediate green bitmap with no restart!
        try greenJPEG.write(to: url, options: [.atomic])
        KartoArtworkImageCache.invalidate(url: url)
        let second = try XCTUnwrap(KartoArtworkImageCache.image(at: url))
        let secondRGB = try centerRGB(of: second)
        XCTAssertGreaterThan(secondRGB.g, 170)
        XCTAssertLessThan(secondRGB.r, 80)

        // Deleting the file immediately evicts stale cached image and returns nil.
        try FileManager.default.removeItem(at: url)
        XCTAssertNil(KartoArtworkImageCache.image(at: url))
    }

    func testCandidatePinningCancelRollbackRematchDraftAndRestoreAuto() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.ensureBaseDirectories()

        let tid = "0100F2C0115B6000"
        let hkImg = try solidJPEG(width: 1280, height: 720, r: 220, g: 50, b: 50)
        let jpImg = try solidJPEG(width: 1280, height: 720, r: 40, g: 190, b: 80)
        let usImg = try solidJPEG(width: 1280, height: 720, r: 45, g: 90, b: 225)

        actor StubTransport: ArtworkTransport {
            let tid: String
            let hkImg: Data
            let jpImg: Data
            let usImg: Data
            init(tid: String, hkImg: Data, jpImg: Data, usImg: Data) {
                self.tid = tid; self.hkImg = hkImg; self.jpImg = jpImg; self.usImg = usImg
            }
            func fetch(url: URL, userAgent: String?, timeout: TimeInterval) async -> (data: Data, statusCode: Int, finalURL: URL)? {
                switch url.absoluteString {
                case "https://ec.nintendo.com/apps/\(tid)/HK":
                    return (Data(#"<meta property="og:image" content="https://img-eshop.cdn.nintendo.net/i/hk.jpg">"#.utf8),
                            200, URL(string: "https://ec.nintendo.com/HK/zh/titles/70010000063714")!)
                case "https://img-eshop.cdn.nintendo.net/i/hk.jpg":
                    return (hkImg, 200, url)
                case "https://ec.nintendo.com/apps/\(tid)/JP":
                    return (Data(#"<meta property="og:image" content="https://store-jp.nintendo.com/dw/image/v2/products/D70010000063713/hero.jpg">"#.utf8),
                            200, URL(string: "https://store-jp.nintendo.com/item/software/D70010000063713")!)
                case "https://store-jp.nintendo.com/dw/image/v2/products/D70010000063713/hero.jpg":
                    return (jpImg, 200, url)
                case "https://ec.nintendo.com/apps/\(tid)/US":
                    let html = #"<script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"product":{"nsuid":"70010000063714","productImage":"ncom/software/switch/70010000063714/ushero"}}}}</script>"#
                    return (Data(html.utf8), 200, URL(string: "https://www.nintendo.com/us/store/products/totk-switch/")!)
                case "https://assets.nintendo.com/image/upload/c_fill,w_1200/q_auto/f_auto/ncom/software/switch/70010000063714/ushero":
                    return (usImg, 200, url)
                default:
                    return (Data(), 404, url)
                }
            }
        }

        let transport = StubTransport(tid: tid, hkImg: hkImg, jpImg: jpImg, usImg: usImg)
        let store = AppStore(paths: paths, repoRoot: paths.root, artworkTransport: transport)
        store.artworkStore.automaticMatching = false
        let pkg = paths.root.appendingPathComponent("王国之泪 [\(tid)].nsp")
        try Data("PFS0".utf8).write(to: pkg)

        let controller = GameIntakeController()
        controller.receive([pkg], appStore: store)
        await controller.operation?.value

        // Open candidate picker -> pick JP official cover -> save.
        controller.openCandidatePicker(appStore: store)
        await controller.candidateOperation?.value
        let jpCandidate = try XCTUnwrap(controller.candidates.first { $0.region == .jp })
        controller.selectCandidate(jpCandidate)
        XCTAssertFalse(controller.showingCandidatePicker)
        XCTAssertEqual(controller.currentRow?.draft.coverSelectionMode, .pinnedOnline)
        XCTAssertEqual(controller.currentRow?.draft.pinnedCoverSource?.label, L("日版官方", "JP Official"))
        controller.save(appStore: store)

        let reloaded = LibraryStore(paths: paths)
        reloaded.load()
        let saved = try XCTUnwrap(reloaded.entries.first)
        XCTAssertEqual(saved.effectiveCoverSelectionMode, .pinnedOnline)
        XCTAssertEqual(saved.pinnedCoverSource?.region, .jp)
        let lockedFile = try XCTUnwrap(reloaded.coverURL(for: saved))
        XCTAssertEqual(try Data(contentsOf: lockedFile), jpImg)
        let catalogBeforeCancel = try Data(contentsOf: paths.catalogFile)

        // Open edit -> rematch & restore auto -> CANCEL -> catalog, locked cover, and covers cache stay 100% unchanged!
        controller.presentEdit(saved, appStore: store)
        await controller.operation?.value
        controller.rematchCurrentCover(appStore: store)
        await controller.rematchOperation?.value
        XCTAssertNotNil(controller.currentRow?.stagedRematchImage)
        XCTAssertEqual(controller.currentRow?.draft.coverSelectionMode, .auto)
        controller.cancel()
        XCTAssertFalse(controller.isPresented)
        XCTAssertEqual(try Data(contentsOf: paths.catalogFile), catalogBeforeCancel)
        XCTAssertTrue(FileManager.default.fileExists(atPath: lockedFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.coversDirectory.appendingPathComponent("\(tid)-banner.jpg").path))

        // Open edit -> rematch -> SAVE -> switches to auto, deletes personal cover, writes HK banner to covers/!
        controller.presentEdit(saved, appStore: store)
        await controller.operation?.value
        controller.rematchCurrentCover(appStore: store)
        await controller.rematchOperation?.value
        controller.save(appStore: store)
        let afterSave = try XCTUnwrap(store.library.entries.first)
        XCTAssertEqual(afterSave.effectiveCoverSelectionMode, .auto)
        XCTAssertNil(afterSave.coverID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lockedFile.path))
        let committedBanner = paths.coversDirectory.appendingPathComponent("\(tid)-banner.jpg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: committedBanner.path))
        XCTAssertEqual(try Data(contentsOf: committedBanner), hkImg)
    }

    /// Outer-loop regression guard (Round 1 visual walkthrough finding):
    /// Offline manual rematch on a game with an existing 16:9 banner must NEVER replace the banner preview
    /// with a locally synthesized 1:1 `fallbackCrop` or falsely report a match success.
    func testOfflineRematchPreservesExistingBannerAndReportsFailureInsteadOfFallbackCrop() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.ensureBaseDirectories()

        actor OfflineTransport: ArtworkTransport {
            func fetch(url: URL, userAgent: String?, timeout: TimeInterval) async -> (data: Data, statusCode: Int, finalURL: URL)? {
                nil
            }
        }

        let tid = "040015100B514001"
        let bannerData = try solidJPEG(width: 1280, height: 720, r: 40, g: 120, b: 220)
        try bannerData.write(to: paths.coversDirectory.appendingPathComponent("\(tid)-banner.jpg"))

        let store = AppStore(paths: paths, repoRoot: paths.root, artworkTransport: OfflineTransport())
        store.artworkStore.automaticMatching = false
        let pkg = paths.root.appendingPathComponent("惊奇 [\(tid)].nsp")
        try Data("PFS0".utf8).write(to: pkg)

        let controller = GameIntakeController()
        controller.receive([pkg], appStore: store)
        await controller.operation?.value

        controller.rematchCurrentCover(appStore: store)
        await controller.rematchOperation?.value

        let row = try XCTUnwrap(controller.currentRow)
        XCTAssertNil(row.stagedRematchImage, "Offline rematch must not stage a local fallbackCrop over an existing banner")
        XCTAssertNil(row.draft.stagedRematch)
        XCTAssertTrue(row.rematchFeedbackIsError)
        XCTAssertTrue(
            row.rematchFeedback?.contains(L("保留原有封面", "Kept your existing cover")) == true
        )
    }

    func testStage2CoverWorkflowVisualCapture() async throws {
        guard let outDirPath = ProcessInfo.processInfo.environment["KARTO_CAPTURE_SCREENS_DIR"],
              !outDirPath.isEmpty else {
            throw XCTSkip("Set KARTO_CAPTURE_SCREENS_DIR to render Stage 2 cover workflow snapshots.")
        }
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.ensureBaseDirectories()
        let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        func bundledJPEG(index: Int) throws -> Data {
            let img = try XCTUnwrap(KartoBrandAssets.foldArtwork(index: index))
            let tiff = try XCTUnwrap(img.tiffRepresentation)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
            return try XCTUnwrap(rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]))
        }

        let tid = "0100F2C0115B6000"
        let hkData = try bundledJPEG(index: 0)
        let jpData = try bundledJPEG(index: 1)
        let usData = try bundledJPEG(index: 2)
        let euData = try solidJPEG(width: 1280, height: 720, r: 34, g: 92, b: 146)
        let iconData = try solidJPEG(width: 256, height: 256, r: 214, g: 168, b: 64)

        actor VisualTransport: ArtworkTransport {
            let tid: String
            let hkData: Data
            let jpData: Data
            let usData: Data
            let euData: Data
            var offline = false

            init(tid: String, hkData: Data, jpData: Data, usData: Data, euData: Data) {
                self.tid = tid; self.hkData = hkData; self.jpData = jpData; self.usData = usData; self.euData = euData
            }
            func setOffline(_ flag: Bool) { offline = flag }
            func fetch(url: URL, userAgent: String?, timeout: TimeInterval) async -> (data: Data, statusCode: Int, finalURL: URL)? {
                if offline { return nil }
                switch url.absoluteString {
                case "https://ec.nintendo.com/apps/\(tid)/HK":
                    return (Data(#"<meta property="og:image" content="https://img-eshop.cdn.nintendo.net/i/hk.jpg">"#.utf8),
                            200, URL(string: "https://ec.nintendo.com/HK/zh/titles/70010000063714")!)
                case "https://img-eshop.cdn.nintendo.net/i/hk.jpg":
                    return (hkData, 200, url)
                case "https://ec.nintendo.com/apps/\(tid)/JP":
                    return (Data(#"<meta property="og:image" content="https://store-jp.nintendo.com/dw/image/v2/products/D70010000063713/hero.jpg">"#.utf8),
                            200, URL(string: "https://store-jp.nintendo.com/item/software/D70010000063713")!)
                case "https://store-jp.nintendo.com/dw/image/v2/products/D70010000063713/hero.jpg":
                    return (jpData, 200, url)
                case "https://ec.nintendo.com/apps/\(tid)/US":
                    let html = #"<script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"product":{"nsuid":"70010000063714","productImage":"ncom/software/switch/70010000063714/ushero"}}}}</script>"#
                    return (Data(html.utf8), 200, URL(string: "https://www.nintendo.com/us/store/products/totk-switch/")!)
                case "https://assets.nintendo.com/image/upload/c_fill,w_1200/q_auto/f_auto/ncom/software/switch/70010000063714/ushero":
                    return (usData, 200, url)
                case "https://ec.nintendo.com/apps/\(tid)/GB":
                    return (Data(#"<meta property="og:image" content="https://www.nintendo.com/eu/media/images/gb.jpg">"#.utf8),
                            200, URL(string: "https://www.nintendo.com/en-gb/Games/Nintendo-Switch-games/Zelda-2000000.html")!)
                case "https://www.nintendo.com/eu/media/images/gb.jpg":
                    return (euData, 200, url)
                default:
                    return (Data(), 404, url)
                }
            }
        }

        let transport = VisualTransport(tid: tid, hkData: hkData, jpData: jpData, usData: usData, euData: euData)
        let store = AppStore(paths: paths, repoRoot: paths.root, artworkTransport: transport)
        store.artworkStore.automaticMatching = false

        let gameFile = paths.root.appendingPathComponent("塞尔达传说 王国之泪 [\(tid)].nsp")
        try Data("PFS0".utf8).write(to: gameFile)
        try iconData.write(to: paths.coversDirectory.appendingPathComponent("\(tid)-embedded.jpg"))
        try hkData.write(to: paths.coversDirectory.appendingPathComponent("\(tid)-banner.jpg"))
        store.artworkStore.cache.writeMetadata(GameArtworkMetadata(
            titleID: tid,
            banner: ArtworkSlotMetadata(
                source: .nintendoStore,
                region: .hk,
                nsuID: "70010000063714",
                pixelSize: ArtworkPixelSize(width: 1280, height: 720),
                qualityTier: .verifiedOfficialHD
            )
        ))

        func snapshot<V: View>(_ view: V, size: NSSize, name: String) async throws {
            let window = NSWindow(
                contentRect: NSRect(origin: NSPoint(x: 90, y: 90), size: size),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(srgbRed: 0.043, green: 0.051, blue: 0.071, alpha: 1.0)
            let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            hosting.frame = NSRect(origin: .zero, size: size)
            window.contentView = hosting
            window.orderFront(nil)
            defer { window.close() }
            try await Task.sleep(nanoseconds: 350_000_000)
            hosting.layoutSubtreeIfNeeded()
            let dest = outDir.appendingPathComponent(name)
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
                XCTFail("Failed to allocate bitmap rep for \(name)")
                return
            }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: dest)
        }

        // 1. Editor in auto mode with verified HK official banner (1200x750)
        let ctrl = GameIntakeController()
        ctrl.receive([gameFile], appStore: store)
        await ctrl.operation?.value
        try await snapshot(
            GameIntakeOverlay(controller: ctrl, appStore: store),
            size: NSSize(width: 1200, height: 750),
            name: "stage2-editor-auto-1200x750.png"
        )

        // 2. Candidate picker open with 5 versions (1200x750 & 980x640)
        ctrl.openCandidatePicker(appStore: store)
        await ctrl.candidateOperation?.value
        if let jp = ctrl.candidates.first(where: { $0.region == .jp }) {
            ctrl.selectCandidate(jp)
        }
        // Snapshot locked JP state in editor (1200x750)
        try await snapshot(
            GameIntakeOverlay(controller: ctrl, appStore: store),
            size: NSSize(width: 1200, height: 750),
            name: "stage2-editor-locked-jp-1200x750.png"
        )
        // Re-open picker to verify selected ring on JP card at 1200x750 and 980x640
        ctrl.openCandidatePicker(appStore: store)
        await ctrl.candidateOperation?.value
        try await snapshot(
            GameIntakeOverlay(controller: ctrl, appStore: store),
            size: NSSize(width: 1200, height: 750),
            name: "stage2-candidate-picker-1200x750.png"
        )
        try await snapshot(
            GameIntakeOverlay(controller: ctrl, appStore: store),
            size: NSSize(width: 980, height: 640),
            name: "stage2-candidate-picker-980x640.png"
        )
        ctrl.closeCandidatePicker()

        // 3. Offline rematch error feedback + minimum window 980x640
        await transport.setOffline(true)
        ctrl.rematchCurrentCover(appStore: store)
        await ctrl.rematchOperation?.value
        try await snapshot(
            GameIntakeOverlay(controller: ctrl, appStore: store),
            size: NSSize(width: 980, height: 640),
            name: "stage2-editor-offline-feedback-980x640.png"
        )

        // 4. Offline empty candidate picker state (remove local embedded file first)
        try? FileManager.default.removeItem(at: paths.coversDirectory.appendingPathComponent("\(tid)-embedded.jpg"))
        ctrl.openCandidatePicker(appStore: store)
        await ctrl.candidateOperation?.value
        try await snapshot(
            GameIntakeOverlay(controller: ctrl, appStore: store),
            size: NSSize(width: 1200, height: 750),
            name: "stage2-candidate-picker-offline-1200x750.png"
        )
        ctrl.closeCandidatePicker()

        // 5. Batch editor at 980x640 with conflict + locked + long title
        let wrongNup = paths.root.appendingPathComponent("误标游戏名 [0100999999999000].nup")
        var nup = Data(count: 128 + 48 + 64)
        nup.replaceSubrange(0..<4, with: "NUP\u{1}".utf8)
        nup[4] = 128; nup[8] = 128; nup[72] = 1
        nup.replaceSubrange(128..<132, with: "TOC\u{1}".utf8)
        nup[132] = 1
        var tidLE = UInt64(0x0400_1510_0B51_4001).littleEndian
        withUnsafeBytes(of: &tidLE) { nup.replaceSubrange((128 + 48)..<(128 + 56), with: $0) }
        try nup.write(to: wrongNup)
        try hkData.write(to: paths.coversDirectory.appendingPathComponent("040015100B514001-banner.jpg"))

        let batchCtrl = GameIntakeController()
        batchCtrl.receive([wrongNup, gameFile], appStore: store)
        await batchCtrl.operation?.value
        if let idx = batchCtrl.rows.firstIndex(where: { $0.id == "040015100B514001" }) {
            batchCtrl.cursor = idx
            batchCtrl.rematchCurrentCover(appStore: store)
            await batchCtrl.rematchOperation?.value
        }
        try await snapshot(
            GameIntakeOverlay(controller: batchCtrl, appStore: store),
            size: NSSize(width: 980, height: 640),
            name: "stage2-batch-stress-980x640.png"
        )
    }

    func testTitleDBImportPrefillsRawTitleAndOffersAdoptableChineseTitleSuggestion() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.ensureBaseDirectories()

        let rawCN = #"""
        {
          "70010000020001": {
            "id": "0100000000010000",
            "name": "超级马力欧 奥德赛",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/odyssey-cn.jpg"
          }
        }
        """#
        let rawUS = #"""
        {
          "70010000001130": {
            "id": "0100000000010000",
            "name": "Super Mario Odyssey™",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/odyssey-us.jpg"
          }
        }
        """#

        actor LocalTDBTransport: TitleDBTransport {
            let rawCN: String; let rawUS: String
            init(rawCN: String, rawUS: String) { self.rawCN = rawCN; self.rawUS = rawUS }
            func fetch(url: URL, etag: String?, timeout: TimeInterval) async -> TitleDBFetchResponse? {
                if url.lastPathComponent == "CN.zh.json" { return TitleDBFetchResponse(statusCode: 200, data: Data(rawCN.utf8), etag: "c1") }
                if url.lastPathComponent == "US.en.json" { return TitleDBFetchResponse(statusCode: 200, data: Data(rawUS.utf8), etag: "u1") }
                return TitleDBFetchResponse(statusCode: 404, data: nil, etag: nil)
            }
        }

        let store = AppStore(paths: paths, repoRoot: paths.root, titleDBTransport: LocalTDBTransport(rawCN: rawCN, rawUS: rawUS))
        _ = await store.artworkStore.titleDB.syncAllIfNeeded(regions: [.cn, .us])
        store.artworkStore.automaticMatching = false

        // 1. Raw TitleID filename -> auto pre-fills official Chinese title & englishTitle
        let rawNamed = paths.root.appendingPathComponent("[0100000000010000].nsp")
        try Data("PFS0".utf8).write(to: rawNamed)
        let ctrl1 = GameIntakeController()
        ctrl1.receive([rawNamed], appStore: store)
        await ctrl1.operation?.value
        XCTAssertEqual(ctrl1.currentRow?.draft.title, "超级马力欧 奥德赛")
        XCTAssertEqual(ctrl1.currentRow?.draft.englishTitle, "Super Mario Odyssey")
        ctrl1.cancel()

        // 2. Messy English filename -> keeps filename title + offers 1-click official Chinese title suggestion!
        let messyNamed = paths.root.appendingPathComponent("MarioOdyssey_v0 [0100000000010000].nsp")
        try Data("PFS0".utf8).write(to: messyNamed)
        let ctrl2 = GameIntakeController()
        ctrl2.receive([messyNamed], appStore: store)
        await ctrl2.operation?.value
        XCTAssertEqual(ctrl2.currentRow?.draft.title, "MarioOdyssey_v0")
        XCTAssertEqual(ctrl2.currentRow?.draft.suggestedOfficialTitle, "超级马力欧 奥德赛")
        XCTAssertEqual(ctrl2.currentRow?.draft.englishTitle, "Super Mario Odyssey")
    }

    func testStage3TitleDBSuggestionAndCandidateVisualCapture() async throws {
        guard let outDirPath = ProcessInfo.processInfo.environment["KARTO_CAPTURE_SCREENS_DIR"],
              !outDirPath.isEmpty else {
            throw XCTSkip("Set KARTO_CAPTURE_SCREENS_DIR to render Stage 3 walkthrough snapshots.")
        }
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.ensureBaseDirectories()
        let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        func bundledJPEG(index: Int) throws -> Data {
            let img = try XCTUnwrap(KartoBrandAssets.foldArtwork(index: index))
            let tiff = try XCTUnwrap(img.tiffRepresentation)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
            return try XCTUnwrap(rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]))
        }

        let tid = "0100000000010000"
        let hkData = try bundledJPEG(index: 0)
        let cnData = try bundledJPEG(index: 1)
        let usData = try bundledJPEG(index: 2)
        let icon1024 = try solidJPEG(width: 1024, height: 1024, r: 224, g: 162, b: 68)

        let rawCN = #"""
        {"70010000020001":{"id":"0100000000010000","name":"超级马力欧 奥德赛","bannerUrl":"https://img-eshop.cdn.nintendo.net/i/cn.jpg"}}
        """#
        let rawHK = #"""
        {"70010000001129":{"id":"0100000000010000","name":"超級瑪利歐 奧德賽","bannerUrl":"https://img-eshop.cdn.nintendo.net/i/hk.jpg","iconUrl":"https://img-eshop.cdn.nintendo.net/i/icon1024.jpg"}}
        """#
        let rawUS = #"""
        {"70010000001130":{"id":"0100000000010000","name":"Super Mario Odyssey™","bannerUrl":"https://img-eshop.cdn.nintendo.net/i/us.jpg"}}
        """#

        actor VisTDBTransport: TitleDBTransport {
            let rawCN: String; let rawHK: String; let rawUS: String
            init(rawCN: String, rawHK: String, rawUS: String) { self.rawCN = rawCN; self.rawHK = rawHK; self.rawUS = rawUS }
            func fetch(url: URL, etag: String?, timeout: TimeInterval) async -> TitleDBFetchResponse? {
                switch url.lastPathComponent {
                case "CN.zh.json": return TitleDBFetchResponse(statusCode: 200, data: Data(rawCN.utf8), etag: "c")
                case "HK.zh.json": return TitleDBFetchResponse(statusCode: 200, data: Data(rawHK.utf8), etag: "h")
                case "US.en.json": return TitleDBFetchResponse(statusCode: 200, data: Data(rawUS.utf8), etag: "u")
                default: return TitleDBFetchResponse(statusCode: 404, data: nil, etag: nil)
                }
            }
        }
        actor VisArtTransport: ArtworkTransport {
            let hkData: Data; let cnData: Data; let usData: Data; let icon1024: Data
            init(hkData: Data, cnData: Data, usData: Data, icon1024: Data) {
                self.hkData = hkData; self.cnData = cnData; self.usData = usData; self.icon1024 = icon1024
            }
            func fetch(url: URL, userAgent: String?, timeout: TimeInterval) async -> (data: Data, statusCode: Int, finalURL: URL)? {
                switch url.absoluteString {
                case "https://img-eshop.cdn.nintendo.net/i/hk.jpg": return (hkData, 200, url)
                case "https://img-eshop.cdn.nintendo.net/i/cn.jpg": return (cnData, 200, url)
                case "https://img-eshop.cdn.nintendo.net/i/us.jpg": return (usData, 200, url)
                case "https://img-eshop.cdn.nintendo.net/i/icon1024.jpg": return (icon1024, 200, url)
                default: return (Data(), 404, url)
                }
            }
        }

        let store = AppStore(
            paths: paths,
            repoRoot: paths.root,
            artworkTransport: VisArtTransport(hkData: hkData, cnData: cnData, usData: usData, icon1024: icon1024),
            titleDBTransport: VisTDBTransport(rawCN: rawCN, rawHK: rawHK, rawUS: rawUS)
        )
        _ = await store.artworkStore.titleDB.syncAllIfNeeded(regions: [.cn, .hk, .us])
        store.artworkStore.automaticMatching = false
        try hkData.write(to: paths.coversDirectory.appendingPathComponent("\(tid)-banner.jpg"))
        store.artworkStore.cache.writeMetadata(GameArtworkMetadata(
            titleID: tid,
            banner: ArtworkSlotMetadata(
                source: .titleDB,
                region: .hk,
                nsuID: "70010000001129",
                pixelSize: ArtworkPixelSize(width: 1920, height: 1080),
                qualityTier: .verifiedOfficialHD
            )
        ))

        let messyFile = paths.root.appendingPathComponent("SMO_Switch_Dump_v130 [\(tid)].nsp")
        try Data("PFS0".utf8).write(to: messyFile)

        func snapshot<V: View>(_ view: V, size: NSSize, name: String) async throws {
            let window = NSWindow(
                contentRect: NSRect(origin: NSPoint(x: 90, y: 90), size: size),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(srgbRed: 0.043, green: 0.051, blue: 0.071, alpha: 1.0)
            let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            hosting.frame = NSRect(origin: .zero, size: size)
            window.contentView = hosting
            window.orderFront(nil)
            defer { window.close() }
            try await Task.sleep(nanoseconds: 350_000_000)
            hosting.layoutSubtreeIfNeeded()
            let dest = outDir.appendingPathComponent(name)
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
                XCTFail("Failed to allocate bitmap rep for \(name)")
                return
            }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: dest)
        }

        // 1. Editor showing official Chinese title suggestion chip at 1200x750 & 980x640
        let ctrl = GameIntakeController()
        ctrl.receive([messyFile], appStore: store)
        await ctrl.operation?.value
        try await snapshot(
            GameIntakeOverlay(controller: ctrl, appStore: store),
            size: NSSize(width: 1200, height: 750),
            name: "stage3-editor-title-suggestion-1200x750.png"
        )
        try await snapshot(
            GameIntakeOverlay(controller: ctrl, appStore: store),
            size: NSSize(width: 980, height: 640),
            name: "stage3-editor-title-suggestion-980x640.png"
        )

        // 2. Candidate picker showing TitleDB regional editions including 国行官方 & 1024x1024 square icon
        ctrl.openCandidatePicker(appStore: store)
        await ctrl.candidateOperation?.value
        try await snapshot(
            GameIntakeOverlay(controller: ctrl, appStore: store),
            size: NSSize(width: 1200, height: 750),
            name: "stage3-candidate-picker-titledb-cn-1200x750.png"
        )
        ctrl.closeCandidatePicker()

        // 3. Worst-case 980x640 batch stress: batch queue + official title chip + conflict warning + wide slider
        let wrongNup = paths.root.appendingPathComponent("WrongLabel_SMO [0100999999999000].nup")
        var nup = Data(count: 128 + 48 + 64)
        nup.replaceSubrange(0..<4, with: "NUP\u{1}".utf8)
        nup[4] = 128; nup[8] = 128; nup[72] = 1
        nup.replaceSubrange(128..<132, with: "TOC\u{1}".utf8)
        nup[132] = 1
        var tidLE = UInt64(0x0100_0000_0001_0000).littleEndian
        withUnsafeBytes(of: &tidLE) { nup.replaceSubrange((128 + 48)..<(128 + 56), with: $0) }
        try nup.write(to: wrongNup)
        let secondGame = paths.root.appendingPathComponent("Zelda [0100F2C0115B6000].nsp")
        try Data("PFS0".utf8).write(to: secondGame)

        let batchCtrl = GameIntakeController()
        batchCtrl.receive([wrongNup, secondGame], appStore: store)
        await batchCtrl.operation?.value
        if let idx = batchCtrl.rows.firstIndex(where: { $0.id == tid }) {
            batchCtrl.cursor = idx
        }
        try await snapshot(
            GameIntakeOverlay(controller: batchCtrl, appStore: store),
            size: NSSize(width: 980, height: 640),
            name: "stage3-batch-stress-title-conflict-980x640.png"
        )
    }

    // MARK: - Plan B Direct-Drag Cover Framing Tests

    func testCoverFramingDirectPanMathCenterSnapAndClamping() {
        let wide16x9 = CGSize(width: 1920, height: 1080)
        let singleCanvas = CGSize(width: 318, height: 228)
        let batchCanvas = CGSize(width: 248, height: 228)

        XCTAssertTrue(CoverFramingMetrics.isWideAdjustable(image: wide16x9))
        XCTAssertFalse(CoverFramingMetrics.isWideAdjustable(image: CGSize(width: 512, height: 512)))
        XCTAssertFalse(CoverFramingMetrics.isWideAdjustable(image: CGSize(width: 320, height: 180)))
        XCTAssertFalse(CoverFramingMetrics.isWideAdjustable(image: CGSize(width: 800, height: 600)))

        let singleOverflow = CoverFramingMetrics.horizontalOverflow(image: wide16x9, canvas: singleCanvas)
        let batchOverflow = CoverFramingMetrics.horizontalOverflow(image: wide16x9, canvas: batchCanvas)
        XCTAssertEqual(singleOverflow, 87.3333, accuracy: 0.1)
        XCTAssertEqual(batchOverflow, 157.3333, accuracy: 0.1)

        XCTAssertTrue(CoverFramingMetrics.canPanHorizontally(image: wide16x9, canvas: singleCanvas, contain: false))
        XCTAssertFalse(CoverFramingMetrics.canPanHorizontally(image: wide16x9, canvas: singleCanvas, contain: true))
        XCTAssertFalse(CoverFramingMetrics.canPanHorizontally(image: CGSize(width: 512, height: 512), canvas: singleCanvas, contain: false))

        // Direct 1:1 tracking: dragging the image rightward (+overflow/2) shifts frame.minX from -overflow/2 to 0 (focus = 0).
        let startPlan = ArtworkPlacement(image: wide16x9, canvas: singleCanvas, focus: 0.5, contain: false, bottomReserve: 0)
        let dragRight = singleOverflow / 2
        let focusAfterRight = CoverFramingMetrics.adjustedFocus(
            startingAt: 0.5, dragTranslationX: dragRight, image: wide16x9, canvas: singleCanvas
        )
        XCTAssertEqual(focusAfterRight, 0.0, accuracy: 0.0001)
        let rightPlan = ArtworkPlacement(image: wide16x9, canvas: singleCanvas, focus: focusAfterRight, contain: false, bottomReserve: 0)
        XCTAssertEqual(rightPlan.frame.minX - startPlan.frame.minX, dragRight, accuracy: 0.1)

        // Dragging leftward (-overflow/2) shifts focus to 1.0 (image moves left by overflow/2).
        let focusAfterLeft = CoverFramingMetrics.adjustedFocus(
            startingAt: 0.5, dragTranslationX: -singleOverflow / 2, image: wide16x9, canvas: singleCanvas
        )
        XCTAssertEqual(focusAfterLeft, 1.0, accuracy: 0.0001)

        // Over-dragging clamps strictly to [0, 1].
        XCTAssertEqual(
            CoverFramingMetrics.adjustedFocus(startingAt: 0.5, dragTranslationX: 600, image: wide16x9, canvas: singleCanvas),
            0.0, accuracy: 0.0001
        )
        XCTAssertEqual(
            CoverFramingMetrics.adjustedFocus(startingAt: 0.5, dragTranslationX: -600, image: wide16x9, canvas: singleCanvas),
            1.0, accuracy: 0.0001
        )

        // Gentle magnetic snap back to exact center when dragging within ±0.025 of 0.5.
        let nearCenter = CoverFramingMetrics.adjustedFocus(
            startingAt: 0.5, dragTranslationX: 1.5, image: wide16x9, canvas: singleCanvas
        )
        XCTAssertEqual(nearCenter, 0.5, accuracy: 0.0001)
        XCTAssertTrue(CoverFramingMetrics.isCentered(nearCenter))
        XCTAssertEqual(CoverFramingMetrics.positionLabel(for: 0.5), L("已居中", "Centered"))
        XCTAssertEqual(CoverFramingMetrics.positionLabel(for: 0.15), L("偏左", "Left"))
        XCTAssertEqual(CoverFramingMetrics.positionLabel(for: 0.85), L("偏右", "Right"))
    }

    func testPlanBDirectDragCoverFramingVisualCapture() async throws {
        guard let outDirPath = ProcessInfo.processInfo.environment["KARTO_CAPTURE_SCREENS_DIR"],
              !outDirPath.isEmpty else {
            throw XCTSkip("Set KARTO_CAPTURE_SCREENS_DIR to render Plan B cover framing snapshots.")
        }
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.ensureBaseDirectories()
        let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let store = AppStore(paths: paths, repoRoot: paths.root)
        store.artworkStore.automaticMatching = false

        let tidWide = "0100F2C0115B6000"
        let tidSquare = "010012345678A000"
        let wideFile = paths.root.appendingPathComponent("塞尔达传说 王国之泪 [\(tidWide)].nsp")
        let squareFile = paths.root.appendingPathComponent("像素冒险 [\(tidSquare)].nsp")
        try Data("PFS0".utf8).write(to: wideFile)
        try Data("PFS0".utf8).write(to: squareFile)

        if let wideImg = KartoBrandAssets.foldArtwork(index: 0),
           let tiff = wideImg.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9]) {
            try jpg.write(to: paths.coversDirectory.appendingPathComponent("\(tidWide)-banner.jpg"))
        }
        let squareData = try solidJPEG(width: 512, height: 512, r: 58, g: 132, b: 196)
        try squareData.write(to: paths.coversDirectory.appendingPathComponent("\(tidSquare)-embedded.jpg"))

        func snapshot<V: View>(_ view: V, size: NSSize, name: String) async throws {
            let window = NSWindow(
                contentRect: NSRect(origin: NSPoint(x: 90, y: 90), size: size),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(srgbRed: 0.043, green: 0.051, blue: 0.071, alpha: 1.0)
            let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
            hosting.frame = NSRect(origin: .zero, size: size)
            window.contentView = hosting
            window.orderFront(nil)
            defer { window.close() }
            try await Task.sleep(nanoseconds: 350_000_000)
            hosting.layoutSubtreeIfNeeded()
            let dest = outDir.appendingPathComponent(name)
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
                XCTFail("Failed to allocate bitmap rep for \(name)")
                return
            }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: dest)
        }

        // 1. Single wide banner centered fill (1200x750)
        let ctrl = GameIntakeController()
        ctrl.receive([wideFile], appStore: store)
        await ctrl.operation?.value
        try await snapshot(
            GameIntakeOverlay(controller: ctrl, appStore: store),
            size: NSSize(width: 1200, height: 750),
            name: "planb-single-fill-centered-1200x750.png"
        )

        // 2. Single wide banner panned off-center -> shows "恢复居中" button + updated hint pill (1200x750)
        ctrl.currentRow?.draft.coverFocus = 0.08
        try await snapshot(
            GameIntakeOverlay(controller: ctrl, appStore: store),
            size: NSSize(width: 1200, height: 750),
            name: "planb-single-fill-panned-1200x750.png"
        )

        // 3. Single wide banner in "显示全图" contain mode -> no pan overlay pill (1200x750)
        ctrl.currentRow?.draft.coverContain = true
        try await snapshot(
            GameIntakeOverlay(controller: ctrl, appStore: store),
            size: NSSize(width: 1200, height: 750),
            name: "planb-single-contain-1200x750.png"
        )

        // 4. Square 1:1 icon -> neither framing toggle nor drag pill shown (1200x750)
        let sqCtrl = GameIntakeController()
        sqCtrl.receive([squareFile], appStore: store)
        await sqCtrl.operation?.value
        try await snapshot(
            GameIntakeOverlay(controller: sqCtrl, appStore: store),
            size: NSSize(width: 1200, height: 750),
            name: "planb-single-square-icon-1200x750.png"
        )

        // 5. Minimum 980x640 batch worst-case stress: conflict + long title + panned 16:9 + "恢复居中"
        let wrongNup = paths.root.appendingPathComponent("误标游戏名 [0100999999999000].nup")
        var nup = Data(count: 128 + 48 + 64)
        nup.replaceSubrange(0..<4, with: "NUP\u{1}".utf8)
        nup[4] = 128; nup[8] = 128; nup[72] = 1
        nup.replaceSubrange(128..<132, with: "TOC\u{1}".utf8)
        nup[132] = 1
        var tidLE = UInt64(0x0100_F2C0_115B_6000).littleEndian
        withUnsafeBytes(of: &tidLE) { nup.replaceSubrange((128 + 48)..<(128 + 56), with: $0) }
        try nup.write(to: wrongNup)

        let batchCtrl = GameIntakeController()
        batchCtrl.receive([wrongNup, squareFile], appStore: store)
        await batchCtrl.operation?.value
        if let idx = batchCtrl.rows.firstIndex(where: { $0.id == tidWide }) {
            batchCtrl.cursor = idx
            batchCtrl.rows[idx].draft.coverFocus = 0.88
            batchCtrl.rows[idx].draft.suggestedOfficialTitle = "塞尔达传说：王国之泪"
        }
        try await snapshot(
            GameIntakeOverlay(controller: batchCtrl, appStore: store),
            size: NSSize(width: 980, height: 640),
            name: "planb-batch-panned-stress-980x640.png"
        )
    }
}
