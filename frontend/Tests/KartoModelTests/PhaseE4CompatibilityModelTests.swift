// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Foundation
import KartoCore
import KartoModel
import XCTest

@MainActor
final class PhaseE4CompatibilityModelTests: XCTestCase {
    func testGameCatalogEntryResolvesFourPlatformBadgesFromProfilesIndex() {
        let ot2 = GameCatalogEntry(
            titleID: "0100A3501946E000",
            title: "歧路旅人 II",
            sourcePaths: ["/tmp/ot2.nsp"],
            requiresProdKeys: true,
            hasUpdate: false,
            dlcCount: 0
        )
        XCTAssertEqual(ot2.macCompat.tier, .verifiedPlayable)
        XCTAssertEqual(ot2.androidPlatformCompat.tier, .verifiedPlayable)
        XCTAssertEqual(ot2.iosCompat.tier, .verifiedPlayable)
        XCTAssertEqual(ot2.windowsCompat.tier, .profileUnverified)

        let xc2Sw2 = GameCatalogEntry(
            titleID: "0400E95004038001",
            title: "Xenoblade Chronicles 2 (Switch 2)",
            sourcePaths: ["/tmp/xc2.nup"],
            requiresProdKeys: false,
            hasUpdate: false,
            dlcCount: 0
        )
        XCTAssertEqual(xc2Sw2.macCompat.tier, .nxnativeProfile)
        XCTAssertEqual(xc2Sw2.macCompat.label, "nxnative Profile")
        XCTAssertEqual(xc2Sw2.androidPlatformCompat.tier, .profileUnverified)
        XCTAssertEqual(
            xc2Sw2.androidPlatformCompat.label,
            L("Profile 已收录 · 本平台未验证", "Profile Indexed · Unverified")
        )
        XCTAssertEqual(xc2Sw2.iosCompat.tier, .profileUnverified)
        XCTAssertEqual(xc2Sw2.windowsCompat.tier, .profileUnverified)

        let custom = GameCatalogEntry(
            titleID: "0100999988887000",
            title: "Unlisted Homebrew",
            sourcePaths: ["/tmp/custom.nsp"],
            requiresProdKeys: true,
            hasUpdate: false,
            dlcCount: 0
        )
        for platform in PlatformTarget.allCases {
            let badge = custom.compatibilityBadge(for: platform)
            XCTAssertEqual(badge.tier, .genericMode)
            XCTAssertEqual(badge.label, L("通用模式", "Generic Mode"))
            XCTAssertTrue(badge.hasCompatibilityRisk)
        }
    }

    func testLibraryRefreshReplacesStaleLegacyCompatBadge() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-e4-model-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = KartoPaths(root: root)
        try paths.ensureBaseDirectories()

        let legacyEntry = GameCatalogEntry(
            titleID: "0400C3F00006E000",
            title: "Mario Kart World",
            sourcePaths: ["/tmp/mkw.nup"],
            requiresProdKeys: false,
            hasUpdate: false,
            dlcCount: 0,
            androidCompat: AndroidCompatBadge(tier: .playable, label: "可玩")
        )
        let store = LibraryStore(paths: paths)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode([legacyEntry]).write(to: paths.catalogFile, options: [.atomic])

        store.load(engineRoot: nil)
        let loaded = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(loaded.androidCompat.tier, .profileUnverified)
        XCTAssertEqual(
            loaded.androidCompat.label,
            L("Profile 已收录 · 本平台未验证", "Profile Indexed · Unverified")
        )
    }
}
