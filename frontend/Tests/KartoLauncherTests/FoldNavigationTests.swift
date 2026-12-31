// SPDX-License-Identifier: MIT
import KartoCore
@testable import KartoLauncher
import KartoModel
import SwiftUI
import XCTest

final class FoldNavigationTests: XCTestCase {
    func testEveryPageIsReachableWithAtMostFourViews() {
        for count in [1, 2, 3, 4, 5, 48, 120] {
            var anchor = 0
            for index in Array(0..<count) + (0..<count).reversed() {
                let spread = FoldSpread(count: count, selected: index, anchor: anchor)
                XCTAssertEqual(spread.range.count, min(4, count))
                XCTAssertTrue(spread.range.contains(index))
                XCTAssertGreaterThanOrEqual(spread.range.lowerBound, 0)
                XCTAssertLessThanOrEqual(spread.range.upperBound, count)
                XCTAssertEqual(spread.boundary(spread.range.lowerBound), 0)
                XCTAssertEqual(spread.boundary(spread.range.upperBound), 1)
                for i in spread.range {
                    let x = spread.boundary(i)
                    let w = spread.boundary(i + 1) - x
                    XCTAssertEqual(w, index == i ? spread.expandedWidth : FoldSpread.spine, accuracy: 0.00001)
                    XCTAssertEqual(spread.slot(at: x + w / 2), i)
                    XCTAssertGreaterThan(w, FoldSpread.bevel * 2)
                }
                anchor = spread.range.lowerBound
            }
        }
    }

    func testSeekRemainsPreciseWhenThereAreMoreGamesThanPixels() {
        var seek = FoldSeek(count: 120, position: 3)
        seek.move(x: -1, rise: 0, width: 94)
        XCTAssertEqual(seek.position, 0)
        seek.move(x: 47, rise: 0, width: 94)
        XCTAssertEqual(seek.position, 60)
        seek.move(x: 49, rise: 24, width: 94)
        XCTAssertTrue(seek.fine)
        XCTAssertEqual(seek.position, 60)
        seek.move(x: 57, rise: 28, width: 94)
        XCTAssertEqual(seek.position, 61)
        seek.move(x: 900, rise: 28, width: 94)
        XCTAssertEqual(seek.position, 119)
    }

    func testOneWheelTurnPerSwipeAndNoVerticalInterference() {
        var wheel = FoldWheel()
        func step(_ x: CGFloat, _ y: CGFloat, _ t: Double, _ began: Bool = false) -> Int? {
            wheel.step(deltaX: x, deltaY: y, timestamp: t, began: began, precise: true)
        }
        XCTAssertNil(step(-40, 42, 0))
        XCTAssertNil(step(-16, 1, 0.1))
        XCTAssertEqual(step(-20, 1, 0.2), 1)
        XCTAssertNil(step(-72, 0, 0.25))
        XCTAssertEqual(step(36, 0, 0.28, true), -1)
        XCTAssertEqual(step(36, 0, 0.8), -1)
    }

    func testFramedPortraitSmallIconAndHorizontalCrop() {
        let area = CGSize(width: 720, height: 640)
        let wide = CGSize(width: 1920, height: 1080)
        func layout(_ size: CGSize, _ x: Double = 0.5, contain: Bool = false) -> ArtworkPlacement {
            ArtworkPlacement(image: size, canvas: area, focus: x, contain: contain, bottomReserve: 0.43)
        }
        XCTAssertEqual(layout(wide, 0).frame.minX, 0)
        XCTAssertEqual(layout(wide, 1).frame.maxX, area.width, accuracy: 0.001)
        XCTAssertFalse(layout(wide).framed)
        XCTAssertTrue(layout(wide, contain: true).framed)
        let portrait = layout(CGSize(width: 600, height: 900))
        XCTAssertTrue(portrait.framed)
        XCTAssertLessThan(portrait.frame.maxY, area.height * 0.57)
        XCTAssertEqual(portrait.frame.midX, area.width / 2)
        XCTAssertEqual(layout(CGSize(width: 128, height: 128)).frame.width, 128)
    }

    @MainActor
    func testBrowseWithoutChangingSelectionThenChooseFromResults() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(paths: KartoPaths(root: root), repoRoot: root)
        try store.paths.ensureBaseDirectories()
        let urls = ["远航 [0100000000010000].nsp", "海港 [0100000000020000].nsp"].map { root.appendingPathComponent($0) }
        for url in urls { try Data("PFS0".utf8).write(to: url) }
        store.library.importDroppedURLs(urls)
        let first = try XCTUnwrap(store.library.entries.first)
        let last = try XCTUnwrap(store.library.entries.last)
        XCTAssertNotEqual(first.id, last.id)
        store.selectedGameID = first.id
        store.openLibrary()
        let cursor = LibraryCursor()
        cursor.cursorID = first.id
        cursor.move(in: store.library.entries, delta: 1)
        XCTAssertEqual(cursor.selected(in: store.library.entries)?.id, last.id)
        try store.library.toggleFavorite(titleID: last.id)
        store.library.filterGroup = .favorites
        store.library.searchQuery = last.title
        XCTAssertEqual(store.library.filteredEntries.map(\.id), [last.id])
        store.openHome()
        XCTAssertEqual(store.selectedGameID, first.id)
        XCTAssertEqual(store.library.filteredEntries.count, 2)
        store.openLibrary()
        store.chooseFromLibrary(last)
        XCTAssertEqual(store.activeScreen, .home)
        XCTAssertEqual(store.selectedGameID, last.id)
    }

    @MainActor
    func testDefensiveArtworkBoundsHighDPIAndMissingLocalFallback() throws {
        XCTAssertNil(KartoBrandAssets.foldArtwork(index: -1))
        XCTAssertNil(KartoBrandAssets.foldArtwork(index: 99))

        let emptyPlacement = ArtworkPlacement(
            image: .zero, canvas: CGSize(width: 800, height: 600), focus: 0.5, contain: false, bottomReserve: 0.43
        )
        XCTAssertEqual(emptyPlacement.frame, .zero)

        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 675,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        // Simulate 300-DPI banner metadata where NSImage.size is shrunk below 320pt.
        rep.size = NSSize(width: 288, height: 162)
        let highDPI = NSImage(size: rep.size)
        highDPI.addRepresentation(rep)
        XCTAssertEqual(highDPI.pixelDimensions, CGSize(width: 1200, height: 675))
        let plan = ArtworkPlacement(
            image: highDPI.pixelDimensions, canvas: CGSize(width: 720, height: 640),
            focus: 0.5, contain: false, bottomReserve: 0.43
        )
        XCTAssertFalse(plan.framed)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppStore(paths: KartoPaths(root: root), repoRoot: root)
        try store.paths.ensureBaseDirectories()
        let tid = "0100000000050000"
        let nsp = root.appendingPathComponent("Test [\(tid)].nsp")
        try Data("PFS0".utf8).write(to: nsp)
        store.library.importDroppedURLs([nsp])

        let cachedBanner = store.paths.coversDirectory.appendingPathComponent("\(tid)-banner.jpg")
        let cachedCover = store.paths.coversDirectory.appendingPathComponent("\(tid)-cover.jpg")
        try Data([1]).write(to: cachedBanner)
        try Data([2]).write(to: cachedCover)
        store.artworkStore.preloadCached(for: [tid])

        var edit = store.library.draft(for: try XCTUnwrap(store.library.entries.first))
        edit.coverData = Data([3])
        edit.prefersLocalCover = false
        var game = try XCTUnwrap(store.library.commit([edit]).first)
        XCTAssertEqual(store.artwork(for: game).bannerURL, cachedBanner)
        XCTAssertEqual(store.artwork(for: game).coverURL, cachedCover)

        edit = store.library.draft(for: game)
        edit.prefersLocalCover = true
        game = try XCTUnwrap(store.library.commit([edit]).first)
        let localFile = try XCTUnwrap(store.library.coverURL(for: game))
        try FileManager.default.removeItem(at: localFile)
        // Missing personal cover on disk must fall back to cached artwork instead of a dead URL.
        XCTAssertEqual(store.artwork(for: game).bannerURL, cachedBanner)
        XCTAssertEqual(store.artwork(for: game).coverURL, cachedCover)
    }
}
