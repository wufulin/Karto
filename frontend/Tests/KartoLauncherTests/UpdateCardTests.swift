import AppKit
@testable import KartoCore
@testable import KartoLauncher
import KartoModel
import SwiftUI
import XCTest

private struct CardSource: UpdateSource {
    let releases: [String: String]
    let feed: Data
    func get(_ url: String, limit: Int) async throws -> Data {
        if url == StableUpdate.feed { return feed }
        return Data(try XCTUnwrap(releases[url]).utf8)
    }
    func systemCheck(_ file: URL) async throws {}
}

final class UpdateCardTests: XCTestCase {
    @MainActor
    func testCardStatesWithoutOpeningWindows() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        KartoL10n.withLanguage(.en) { XCTAssertTrue(UpdateCard.bytes(31).contains("bytes")) }
        KartoL10n.withLanguage(.zhHans) { XCTAssertTrue(UpdateCard.bytes(31).contains("字节")) }
        let paths = KartoPaths(root: dir)
        let app = AppStore(paths: paths)
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../tools/tests/update-v1.json").standardizedFileURL
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        let feed = try XCTUnwrap(data["feed"] as? [String: Any])
        let source = CardSource(releases: try XCTUnwrap(data["releases"] as? [String: String]),
                                feed: try JSONSerialization.data(withJSONObject: XCTUnwrap(feed["renew"])))
        let client = StableUpdate(directory: dir, version: "0.9.0", build: 10000,
                                  keys: try XCTUnwrap(data["keys"] as? UpdateKeys), source: source)
        let updates = UpdateStore(client: client)
        XCTAssertTrue(updates.automatic)
        updates.setAutomatic(false)
        XCTAssertFalse(updates.automatic)
        XCTAssertFalse(UpdateStore(client: client).automatic)
        updates.setAutomatic(true)
        XCTAssertTrue(UpdateStore(client: client).automatic)
        updates.check()
        updates.dismiss()
        XCTAssertFalse(updates.visible)
        updates.check()
        for _ in 0..<500 where updates.phase == .checking { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(updates.phase, .available)
        XCTAssertEqual(updates.offer?.target?.version, "1.0.0")
        func capture(_ label: String) throws {
            guard let out = ProcessInfo.processInfo.environment["KARTO_OFFSCREEN_UPDATES"] else { return }
            for (lang, width, height) in [(AppLanguage.zhHans, 980, 640), (.en, 1200, 750)] {
                try KartoL10n.withLanguage(lang) {
                    let view = KartoTheme.canvas.frame(width: CGFloat(width), height: CGFloat(height))
                        .overlay(alignment: .topTrailing) {
                            UpdateCard(updates: updates, export: app.exportSession)
                        }.environment(\.colorScheme, .dark)
                    let host = NSHostingView(rootView: view)
                    host.frame = NSRect(x: 0, y: 0, width: width, height: height)
                    host.layoutSubtreeIfNeeded()
                    let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: image)
                    let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
                    try png.write(to: URL(fileURLWithPath: out).appendingPathComponent("mac-\(label)-\(width).png"))
                }
            }
        }
        try capture("offer")
        updates.download { _ in true }
        updates.download { _ in XCTFail("Duplicate handoff"); return false }
        for _ in 0..<500 where updates.phase == .downloading { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(updates.phase, .ready)
        try capture("ready")
        updates.showInstall(.confirm)
        try capture("restart")
        updates.showInstall(.unresolved)
        try capture("recovery")
        updates.showInstall(.blocked)
        try capture("blocked")
        updates.dismiss(skip: true)
        XCTAssertEqual(try client.preferences().skippedVersion, "1.0.0")
        XCTAssertEqual(try client.preferences().seenNoticeIDs, ["nmacos-arm64"])
    }
}
