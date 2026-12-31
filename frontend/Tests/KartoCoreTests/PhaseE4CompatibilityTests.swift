// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Foundation
import KartoCore
import XCTest

final class PhaseE4CompatibilityTests: XCTestCase {
    private func repoRootURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    func testBundledProfilesIndexLoadsAndMatchesCanonicalDesignFile() throws {
        let canonical = repoRootURL().appendingPathComponent("design/profiles_index.json")
        let canonicalData = try Data(contentsOf: canonical)
        let fromDisk = try CompatibilityCatalog.decode(from: canonicalData)
        let bundled = CompatibilityCatalog.shared

        XCTAssertEqual(bundled.summary, fromDisk.summary)
        XCTAssertEqual(bundled.summary.totalProfiles, 820)
        XCTAssertEqual(bundled.summary.switch2Profiles, 94)
        XCTAssertEqual(
            bundled.summary.switch1Profiles + bundled.summary.switch2Profiles,
            bundled.summary.totalProfiles
        )
        // Profile count must NEVER equal verified playable count.
        for platform in PlatformTarget.allCases {
            XCTAssertLessThan(
                bundled.summary.verifiedCount(for: platform),
                bundled.summary.totalProfiles
            )
        }
    }

    func testVerifiedPlayableIsStrictlyPerPlatform() throws {
        let catalog = CompatibilityCatalog.shared

        // OCTOPATH TRAVELER II: verified on Mac / Android / iOS, NOT verified on Windows.
        let ot2Mac = catalog.badge(for: "0100A3501946E000", platform: .macOS)
        let ot2Android = catalog.badge(for: "0100A3501946E000", platform: .android)
        let ot2IOS = catalog.badge(for: "0100A3501946E000", platform: .iOS)
        let ot2Win = catalog.badge(for: "0100A3501946E000", platform: .windowsX64)

        XCTAssertEqual(ot2Mac.tier, .verifiedPlayable)
        XCTAssertEqual(ot2Mac.label, L("已实测可玩", "Verified Playable"))
        XCTAssertEqual(ot2Android.tier, .verifiedPlayable)
        XCTAssertEqual(ot2Android.label, L("已实测可玩", "Verified Playable"))
        XCTAssertEqual(ot2IOS.tier, .verifiedPlayable)
        XCTAssertEqual(ot2IOS.label, L("已实测可玩", "Verified Playable"))
        XCTAssertEqual(ot2Win.tier, .profileUnverified)
        XCTAssertEqual(ot2Win.label, L("Profile 已收录 · 本平台未验证", "Profile Indexed · Unverified"))
        XCTAssertNotNil(ot2Android.reportPath)

        // Pokémon Sword: verified on Mac / Android / Windows, NOT verified on iOS.
        let swMac = catalog.badge(for: "0100ABF008968000", platform: .macOS)
        let swAndroid = catalog.badge(for: "0100ABF008968000", platform: .android)
        let swWin = catalog.badge(for: "0100ABF008968000", platform: .windowsX64)
        let swIOS = catalog.badge(for: "0100ABF008968000", platform: .iOS)

        XCTAssertEqual(swMac.tier, .verifiedPlayable)
        XCTAssertEqual(swAndroid.tier, .verifiedPlayable)
        XCTAssertEqual(swWin.tier, .verifiedPlayable)
        XCTAssertEqual(swIOS.tier, .profileUnverified)
        XCTAssertEqual(swIOS.label, L("Profile 已收录 · 本平台未验证", "Profile Indexed · Unverified"))
    }

    func testSwitch2ProfilesNeverClaimVerifiedPlayable() {
        let catalog = CompatibilityCatalog.shared
        let switch2Samples = [
            "0400E95004038001", // Xenoblade Chronicles 2 (Switch 2)
            "0400C3F00006E000", // Mario Kart World
            "0400486024DEC000", // Ocarina of Time (Switch 2)
            "0400FF500E34A001", // Xenoblade Chronicles X (Switch 2)
        ]

        for tid in switch2Samples {
            XCTAssertTrue(catalog.containsProfile(for: tid), "Expected Switch 2 profile \(tid)")
            let mac = catalog.badge(for: tid, platform: .macOS)
            XCTAssertEqual(mac.tier, .nxnativeProfile)
            XCTAssertEqual(mac.label, "nxnative Profile")
            XCTAssertFalse(mac.isVerifiedPlayable)

            for other in [PlatformTarget.android, .windowsX64, .iOS] {
                let badge = catalog.badge(for: tid, platform: other)
                XCTAssertEqual(badge.tier, .profileUnverified)
                XCTAssertEqual(badge.label, L("Profile 已收录 · 本平台未验证", "Profile Indexed · Unverified"))
                XCTAssertFalse(badge.isVerifiedPlayable)
            }
        }
    }

    func testUnlistedTitleResolvesToGenericModeWithCompatibilityRisk() {
        let catalog = CompatibilityCatalog.shared
        let unknownTID = "0100DEADBEEF0000"
        XCTAssertFalse(catalog.containsProfile(for: unknownTID))

        for platform in PlatformTarget.allCases {
            let badge = catalog.badge(for: unknownTID, platform: platform)
            XCTAssertEqual(badge.tier, .genericMode)
            XCTAssertEqual(badge.label, L("通用模式", "Generic Mode"))
            XCTAssertTrue(badge.hasCompatibilityRisk)
            XCTAssertFalse(badge.inProfileIndex)
        }

        // EngineCatalog.androidCompatStatus delegates strictly to CompatibilityCatalog (never README scraping).
        let legacyCompat = EngineCatalog.androidCompatStatus(for: unknownTID, engineRoot: nil)
        XCTAssertEqual(legacyCompat.tier, .genericMode)
        XCTAssertEqual(legacyCompat.label, L("通用模式", "Generic Mode"))
    }

    func testVerifiedGamesParityWithProfilesIndex() throws {
        let verifiedURL = repoRootURL().appendingPathComponent("design/verified_games.json")
        let data = try Data(contentsOf: verifiedURL)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let plats = try XCTUnwrap(raw["platforms"] as? [String: [String: Any]])
        let catalog = CompatibilityCatalog.shared

        let map: [(String, PlatformTarget)] = [
            ("mac", .macOS),
            ("android", .android),
            ("windows", .windowsX64),
            ("ios", .iOS),
        ]
        for (key, target) in map {
            let expectedIDs = Set(plats[key]?.keys.map { $0.uppercased() } ?? [])
            XCTAssertEqual(catalog.summary.verifiedCount(for: target), expectedIDs.count)
            for tid in expectedIDs {
                let badge = catalog.badge(for: tid, platform: target)
                XCTAssertEqual(badge.tier, .verifiedPlayable)
                XCTAssertEqual(badge.label, L("已实测可玩", "Verified Playable"))
            }
        }
    }
}
