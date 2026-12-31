import Foundation
import KartoCore
import XCTest

final class BilingualLocalizationTests: XCTestCase {
    private func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
        }
    }

    func testLanguageResolutionAndEnvOverride() {
        XCTAssertEqual(KartoL10n.resolve(.zhHans, preferredLanguages: ["en-US"]), .zhHans)
        XCTAssertEqual(KartoL10n.resolve(.en, preferredLanguages: ["zh-Hans-CN"]), .en)
        XCTAssertEqual(KartoL10n.resolve(.system, preferredLanguages: ["zh-Hans-CN"]), .zhHans)
        XCTAssertEqual(KartoL10n.resolve(.system, preferredLanguages: ["zh-Hant-TW"]), .zhHans)
        XCTAssertEqual(KartoL10n.resolve(.system, preferredLanguages: ["en-US"]), .en)
        XCTAssertEqual(KartoL10n.resolve(.system, preferredLanguages: ["ja-JP"]), .en)

        XCTAssertEqual(KartoL10n.environmentOverride(environment: ["KARTO_LANG": "en"]), .en)
        XCTAssertEqual(KartoL10n.environmentOverride(environment: ["KARTO_LANG": "zh-Hans"]), .zhHans)
        XCTAssertEqual(KartoL10n.environmentOverride(environment: ["KARTO_LANG": "zh"]), .zhHans)
        XCTAssertEqual(KartoL10n.environmentOverride(environment: ["KARTO_LANG": "system"]), .system)
        XCTAssertNil(KartoL10n.environmentOverride(environment: [:]))
    }

    func testPreferencesUiLanguageRoundTripsWithWindowsSchema() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("karto-prefs-lang-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let paths = KartoPaths(root: tmp)
        try paths.ensureBaseDirectories()
        let km = KeystoreManager(paths: paths)

        var prefs = km.loadPreferences()
        XCTAssertNil(prefs.uiLanguage)

        prefs.uiLanguage = .en
        try km.savePreferences(prefs)

        let raw = try String(contentsOf: paths.preferencesFile, encoding: .utf8)
        XCTAssertTrue(raw.contains("\"uiLanguage\""))
        XCTAssertTrue(raw.contains("\"en\""))

        let reloaded = km.loadPreferences()
        XCTAssertEqual(reloaded.uiLanguage, .en)

        // Verify decoding "zh-Hans" and "system"
        let zhJSON = #"{"uiLanguage":"zh-Hans"}"#.data(using: .utf8)!
        XCTAssertEqual(try JSONDecoder().decode(KartoPreferences.self, from: zhJSON).uiLanguage, .zhHans)
        let sysJSON = #"{"uiLanguage":"system"}"#.data(using: .utf8)!
        XCTAssertEqual(try JSONDecoder().decode(KartoPreferences.self, from: sysJSON).uiLanguage, .system)
    }

    func testCoreModelsEmitPureEnglishInEnglishModeAndChineseInChineseMode() {
        let pinned = PinnedCoverSource(source: .nintendoStore, region: .jp, nsuID: "70010000058042", label: "日版官方")

        KartoL10n.withLanguage(.en) {
            XCTAssertTrue(KartoL10n.isEnglish)

            // Compatibility catalog badges
            let macBadge = CompatibilityCatalog.shared.badge(for: "0100A3501946E000", platform: .macOS)
            let winBadge = CompatibilityCatalog.shared.badge(for: "0100A3501946E000", platform: .windowsX64)
            XCTAssertEqual(macBadge.label, "Verified Playable")
            XCTAssertFalse(containsCJK(macBadge.label))
            XCTAssertFalse(containsCJK(macBadge.detail))
            XCTAssertEqual(winBadge.label, "Profile Indexed · Unverified")
            XCTAssertFalse(containsCJK(winBadge.detail))

            let generic = CompatibilityCatalog.shared.badge(for: "0100DEADBEEF0000", platform: .macOS)
            XCTAssertEqual(generic.label, "Generic Mode")
            XCTAssertFalse(containsCJK(generic.detail))

            // Platforms, milestones, storage parts, USB guides, pinned cover labels
            for p in PlatformTarget.allCases {
                XCTAssertFalse(containsCJK(p.displayName), "Platform \(p) leaked CJK: \(p.displayName)")
            }
            for m in ExportMilestoneKind.allCases {
                XCTAssertFalse(containsCJK(m.title), "Milestone \(m) leaked CJK: \(m.title)")
            }
            for guide in AdbClient.usbDebuggingGuides {
                XCTAssertFalse(containsCJK(guide.brand), "USB guide brand leaked CJK: \(guide.brand)")
                for step in guide.steps {
                    XCTAssertFalse(containsCJK(step), "USB guide step leaked CJK: \(step)")
                }
            }
            for part in StorageDeletablePartID.allCases {
                XCTAssertFalse(containsCJK(part.title), "Storage part leaked CJK: \(part.title)")
                XCTAssertFalse(containsCJK(part.rebuildNote), "Storage note leaked CJK: \(part.rebuildNote)")
            }
            XCTAssertEqual(pinned.localizedLabel, "JP Official")
            XCTAssertFalse(containsCJK(pinned.localizedLabel))

            let failure = BuildLogParser.classifyFailure(
                logs: ["INSTALL_FAILED_UPDATE_INCOMPATIBLE"],
                platform: .android,
                lastMilestone: .installAndPushData
            )
            XCTAssertFalse(containsCJK(failure.headline), "Failure headline leaked CJK: \(failure.headline)")
            XCTAssertFalse(containsCJK(failure.detail), "Failure detail leaked CJK: \(failure.detail)")
        }

        // Switch back to Simplified Chinese
        KartoL10n.withLanguage(.zhHans) {
            XCTAssertEqual(CompatibilityCatalog.shared.badge(for: "0100A3501946E000", platform: .macOS).label, "已实测可玩")
            XCTAssertEqual(CompatibilityCatalog.shared.badge(for: "0100DEADBEEF0000", platform: .macOS).label, "通用模式")
            XCTAssertEqual(pinned.localizedLabel, "日版官方")
        }
    }

    func testImportWarningsRelocalizeDynamicallyAcrossLanguageSwitches() {
        let zhUpdate = GameImportWarning(
            kind: .updateOnlyWithoutBase,
            message: "只检测到更新包，缺少游戏本体（请一并拖入本体文件）"
        )
        let zhDlc = GameImportWarning(
            kind: .dlcOnlyWithoutBase,
            message: "只检测到 DLC，缺少对应的游戏本体"
        )
        let zhConflict = GameImportWarning(
            kind: .identityConflict,
            message: "文件名包含 0100AAA，但内置元数据为 0100BBB"
        )

        KartoL10n.withLanguage(.en) {
            XCTAssertFalse(containsCJK(zhUpdate.localizedMessage))
            XCTAssertTrue(zhUpdate.localizedMessage.contains("Update detected without base game"))
            XCTAssertFalse(containsCJK(zhDlc.localizedMessage))
            XCTAssertFalse(containsCJK(zhConflict.localizedMessage))
        }

        let enUpdate = GameImportWarning(
            kind: .updateOnlyWithoutBase,
            message: "Update detected without base game (drop the base game file together)"
        )
        KartoL10n.withLanguage(.zhHans) {
            XCTAssertTrue(enUpdate.localizedMessage.contains("只检测到更新包"))
        }
    }

    func testNoUnlocalizedCJKLiteralsInSwiftClientSources() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let roots = [
            repoRoot.appendingPathComponent("frontend/Sources", isDirectory: true),
            repoRoot.appendingPathComponent("ios-shell/App", isDirectory: true),
        ]
        let excludedFiles: Set<String> = [
            "ArtworkCache.swift",
            "PinyinSearch.swift",
            "TitleDBIndex.swift",
            "BuildLogParser.swift",
        ]
        let allowedLineMarkers = [
            "L(",
            "SL(",
            "简体中文",
            "日本語",
            "return \"中\"",
            "\"中文\"",
        ]

        var leaks: [String] = []
        for root in roots {
            let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            for case let url as URL in enumerator where url.pathExtension == "swift" {
                if excludedFiles.contains(url.lastPathComponent) { continue }
                let text = try String(contentsOf: url, encoding: .utf8)
                let lines = text.components(separatedBy: .newlines)
                for (index, line) in lines.enumerated() {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") { continue }
                    let codeOnly = line.components(separatedBy: "//").first ?? line
                    if !containsCJK(codeOnly) { continue }
                    if allowedLineMarkers.contains(where: { codeOnly.contains($0) }) { continue }
                    let start = max(0, index - 5)
                    let end = min(lines.count - 1, index + 2)
                    let context = lines[start...end].joined(separator: "\n")
                    if context.contains("L(") || context.contains("SL(") { continue }
                    leaks.append("\(url.lastPathComponent):\(index + 1): \(trimmed)")
                }
            }
        }
        XCTAssertTrue(leaks.isEmpty, "Found bare unlocalized CJK literals in Swift sources:\n\(leaks.joined(separator: "\n"))")
    }
}
