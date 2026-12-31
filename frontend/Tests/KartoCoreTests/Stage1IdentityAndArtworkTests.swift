// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Compression
import CoreGraphics
import Foundation
import ImageIO
import KartoCore
import UniformTypeIdentifiers
import XCTest

private struct MockArtworkTransport: ArtworkTransport {
    let handler: @Sendable (URL) -> (data: Data, statusCode: Int, finalURL: URL)?

    func fetch(url: URL, userAgent: String?, timeout: TimeInterval) async -> (data: Data, statusCode: Int, finalURL: URL)? {
        handler(url)
    }
}

private struct MockPackageInspector: SwitchPackageInspecting {
    let result: PackageInspectionResult?

    func inspect(packageURLs: [URL]) async -> PackageInspectionResult? {
        result
    }
}

final class Stage1IdentityAndArtworkTests: XCTestCase {
    private func makeTempDir(_ prefix: String = "karto-stage1") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func makeJPEG(width: Int, height: Int, r: CGFloat = 0.2, g: CGFloat = 0.4, b: CGFloat = 0.8) throws -> Data {
        let ctx = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        ctx.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private func appendLE32(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private func appendLE64(_ value: UInt64, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private func makeNacp(
        zhTitle: String?,
        enTitle: String?,
        ownerID: UInt64 = 0,
        aocBaseID: UInt64 = 0,
        compressed: Bool = false
    ) throws -> Data {
        var titleArea = Data(count: compressed ? 0x6000 : 0x3000)
        if let enTitle {
            let bytes = Data(enTitle.utf8)
            titleArea.replaceSubrange(0..<bytes.count, with: bytes)
        }
        if let zhTitle {
            let bytes = Data(zhTitle.utf8)
            let start = 14 * 0x300
            titleArea.replaceSubrange(start..<(start + bytes.count), with: bytes)
        }

        var nacp = Data(count: 0x4000)
        if compressed {
            var encoded = Data(count: 0x3000)
            let compLen: Int = titleArea.withUnsafeBytes { srcRaw in
                let srcPtr = srcRaw.bindMemory(to: UInt8.self).baseAddress!
                return encoded.withUnsafeMutableBytes { dstRaw in
                    let dstPtr = dstRaw.bindMemory(to: UInt8.self).baseAddress!
                    return compression_encode_buffer(dstPtr, 0x2FFE, srcPtr, titleArea.count, nil, COMPRESSION_ZLIB)
                }
            }
            XCTAssertGreaterThan(compLen, 0)
            var lenLE = UInt16(compLen).littleEndian
            withUnsafeBytes(of: &lenLE) { nacp.replaceSubrange(0..<2, with: $0) }
            nacp.replaceSubrange(2..<(2 + compLen), with: encoded.prefix(compLen))
        } else {
            nacp.replaceSubrange(0..<0x3000, with: titleArea)
        }

        if aocBaseID != 0 {
            var aocLE = aocBaseID.littleEndian
            withUnsafeBytes(of: &aocLE) { nacp.replaceSubrange(0x3070..<0x3078, with: $0) }
        }
        if ownerID != 0 {
            var ownerLE = ownerID.littleEndian
            withUnsafeBytes(of: &ownerLE) { nacp.replaceSubrange(0x3078..<0x3080, with: $0) }
        }
        return nacp
    }

    private func makeNupTLV(_ type: UInt16, _ payload: Data) -> Data {
        var out = Data()
        var t = type.littleEndian
        withUnsafeBytes(of: &t) { out.append(contentsOf: $0) }
        out.append(contentsOf: [0, 0])
        appendLE32(UInt32(payload.count), to: &out)
        out.append(payload)
        return out
    }

    private func makeLiconEntry(_ lang: String, _ bytes: Data) -> Data {
        let langBytes = Data(lang.utf8)
        var out = Data([UInt8(langBytes.count)])
        out.append(langBytes)
        appendLE32(UInt32(bytes.count), to: &out)
        out.append(bytes)
        return out
    }

    private func makeNup(records: [(kind: UInt8, tid: UInt64, meta: Data)]) -> Data {
        let tocOffset = 128
        let tocSize = 48 + records.count * 64
        var bytes = Data(count: tocOffset + tocSize)
        bytes.replaceSubrange(0..<4, with: "NUP\u{1}".utf8)
        bytes[4] = 128
        bytes[8] = UInt8(tocOffset)
        bytes[72] = UInt8(records.count)
        bytes.replaceSubrange(tocOffset..<(tocOffset + 4), with: "TOC\u{1}".utf8)
        bytes[tocOffset + 4] = UInt8(records.count)
        for (i, rec) in records.enumerated() {
            let base = tocOffset + 48 + i * 64
            var tidData = Data()
            appendLE64(rec.tid, to: &tidData)
            bytes.replaceSubrange(base..<(base + 8), with: tidData)
            bytes[base + 24] = rec.kind
            if !rec.meta.isEmpty {
                var offData = Data()
                appendLE64(UInt64(bytes.count), to: &offData)
                bytes.replaceSubrange((base + 32)..<(base + 40), with: offData)
                var szData = Data()
                appendLE32(UInt32(rec.meta.count), to: &szData)
                bytes.replaceSubrange((base + 40)..<(base + 44), with: szData)
                bytes.append(rec.meta)
            }
        }
        return bytes
    }

    private func makeNpmd(programID: UInt64) -> Data {
        var npdm = Data(count: 0x98)
        npdm.replaceSubrange(0..<4, with: "META".utf8)
        npdm[0x70] = 0x80
        npdm[0x74] = 24
        npdm.replaceSubrange(0x80..<0x84, with: "ACI0".utf8)
        var le = programID.littleEndian
        withUnsafeBytes(of: &le) { npdm.replaceSubrange(0x90..<0x98, with: $0) }
        return npdm
    }

    // MARK: - 1. Switch 2 Edition & Multi-Program Identity (Never Misclassified as DLC)

    func testSwitch2EditionNupAndDumpAreNotMisclassifiedAsDLC() throws {
        let dir = try makeTempDir()
        // Super Mario Bros. Wonder Switch 2 Edition:
        // Switch 1 program 010015100B514000 + Switch 2 program 040015100B514001, shared SaveDataOwnerId 010015100B514000.
        let nacp = try makeNacp(
            zhTitle: "超级马力欧兄弟 惊奇",
            enTitle: "Super Mario Bros. Wonder",
            ownerID: 0x0100_1510_0B51_4000,
            compressed: true
        )
        let enIcon = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x10])
        let zhIcon = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x20])
        let licons = makeLiconEntry("en-US", enIcon) + makeLiconEntry("zh-Hans", zhIcon)
        let nupURL = dir.appendingPathComponent("Wonder.nup")
        let nupData = makeNup(records: [
            (kind: 0, tid: 0x0100_1510_0B51_4000, meta: makeNupTLV(2, nacp) + makeNupTLV(3, enIcon)),
            (kind: 0, tid: 0x0400_1510_0B51_4001, meta: makeNupTLV(2, nacp) + makeNupTLV(3, enIcon) + makeNupTLV(10, licons)),
        ])
        try nupData.write(to: nupURL)

        let groups = GameInputClassifier.groupDroppedURLs([nupURL])
        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.baseTitleID, "040015100B514001")
        XCTAssertEqual(group.applicationID, "010015100B514000")
        XCTAssertEqual(group.programID, "040015100B514001")
        XCTAssertEqual(group.programIndex, 1)
        XCTAssertEqual(group.generation, .switch2)
        XCTAssertEqual(group.identityConfidence, .verified)
        XCTAssertNotEqual(group.baseTitleID, "040015100B513000")
        XCTAssertEqual(
            group.identity.artworkLookupTitleIDs,
            ["040015100B514001", "040015100B514000", "010015100B514000"]
        )

        // Verify compressed NACP decoding AND zh-Hans TLV 0x000A beating default TLV 0x0003!
        let meta = GameImportMetadata(for: group)
        XCTAssertEqual(meta.title, "超级马力欧兄弟 惊奇")
        XCTAssertEqual(meta.englishTitle, "Super Mario Bros. Wonder")
        XCTAssertEqual(meta.embeddedIcon, zhIcon)

        // Verify decrypted dump folder with 040015100B514001 also avoids DLC -0x1000 bug.
        let dumpDir = dir.appendingPathComponent("WonderDump", isDirectory: true)
        try FileManager.default.createDirectory(at: dumpDir.appendingPathComponent("exefs"), withIntermediateDirectories: true)
        try makeNpmd(programID: 0x0400_1510_0B51_4001).write(to: dumpDir.appendingPathComponent("exefs/main.npdm"))
        try nacp.write(to: dumpDir.appendingPathComponent("control.nacp"))

        let dumpGroup = try XCTUnwrap(GameInputClassifier.groupDroppedURLs([dumpDir]).first)
        XCTAssertEqual(dumpGroup.baseTitleID, "040015100B514001")
        XCTAssertEqual(dumpGroup.applicationID, "010015100B514000")
        XCTAssertEqual(dumpGroup.programIndex, 1)
        XCTAssertEqual(dumpGroup.identityConfidence, .verified)
    }

    func testWrongFilenameIDTriggersConflictAndUsesEmbeddedIdentity() throws {
        let dir = try makeTempDir()
        // Filename claims wrong ID 0100999999999000, while embedded NUP holds 040000000000A000.
        let wrongNup = dir.appendingPathComponent("WrongTitle [0100999999999000].nup")
        try makeNup(records: [(kind: 0, tid: 0x0400_0000_0000_A000, meta: Data())]).write(to: wrongNup)

        let group = try XCTUnwrap(GameInputClassifier.groupDroppedURLs([wrongNup]).first)
        XCTAssertEqual(group.baseTitleID, "040000000000A000")
        XCTAssertEqual(group.identityConfidence, .conflicting)
        XCTAssertNotNil(group.identityConflictDetail)
        XCTAssertTrue(group.warnings.contains { $0.kind == .identityConflict })

        // Same check for decrypted dump folder with mismatched folder name ID.
        let wrongDump = dir.appendingPathComponent("WrongFolder [0100888888888000]", isDirectory: true)
        try FileManager.default.createDirectory(at: wrongDump.appendingPathComponent("exefs"), withIntermediateDirectories: true)
        try makeNpmd(programID: 0x0400_0000_0000_2000).write(to: wrongDump.appendingPathComponent("exefs/main.npdm"))

        let dumpGroup = try XCTUnwrap(GameInputClassifier.groupDroppedURLs([wrongDump]).first)
        XCTAssertEqual(dumpGroup.baseTitleID, "0400000000002000")
        XCTAssertEqual(dumpGroup.identityConfidence, .conflicting)
        XCTAssertTrue(dumpGroup.warnings.contains { $0.kind == .identityConflict })
    }

    // MARK: - 2. nx_extract --contents Parsing, Multi-Game Splitting, Filename-Free Packages & Export --title-id

    func testNxExtractContentsSplitsMultiGameCartridgeAndFlagsConflicts() throws {
        let dir = try makeTempDir()
        let cartURL = dir.appendingPathComponent("GalaxyCollection.xci")
        let wrongNspURL = dir.appendingPathComponent("WrongLabel [0100999999999000].nsp")
        try Data("PFS0".utf8).write(to: cartURL)
        try Data("PFS0".utf8).write(to: wrongNspURL)

        let sampleOutput = """
        package 0 GalaxyCollection.xci
        content Application 0100111111110000 0
        content Patch 0100111111110800 65536
        content Application 0100222222220000 0
        content AddOnContent 0100222222221001 0
        package 1 WrongLabel [0100999999999000].nsp
        content Application 0100f2c0115b6000 0
        """
        let inspection = NxExtractPackageInspector.parseOutput(
            sampleOutput,
            packageURLs: [cartURL, wrongNspURL],
            exitCode: 0
        )

        let groups = GameInputClassifier.groupDroppedURLs([cartURL, wrongNspURL], packageInspection: inspection)
        XCTAssertEqual(groups.count, 3)

        let g1 = try XCTUnwrap(groups.first { $0.baseTitleID == "0100111111110000" })
        XCTAssertTrue(g1.hasBase && g1.hasUpdate)
        XCTAssertEqual(g1.latestUpdateVersion, "v65536")
        XCTAssertEqual(g1.identityConfidence, .verified)
        XCTAssertEqual(g1.totalSizeBytes, 4) // deduplicated across base + patch from same .xci

        let g2 = try XCTUnwrap(groups.first { $0.baseTitleID == "0100222222220000" })
        XCTAssertTrue(g2.hasBase)
        XCTAssertEqual(g2.dlcCount, 1)
        XCTAssertEqual(g2.identityConfidence, .verified)

        let totk = try XCTUnwrap(groups.first { $0.baseTitleID == "0100F2C0115B6000" })
        XCTAssertEqual(totk.identityConfidence, .conflicting)
        XCTAssertTrue(totk.warnings.contains { $0.kind == .identityConflict })
    }

    func testExportPipelineRunnerPassesTitleIDAndProgramOnlyWhenSupported() throws {
        let dir = try makeTempDir()
        let paths = KartoPaths(root: dir.appendingPathComponent("data", isDirectory: true))
        let repoRoot = dir.appendingPathComponent("repo", isDirectory: true)
        let nupDir = dir.appendingPathComponent("nup_src", isDirectory: true)
        let dumpDir = dir.appendingPathComponent("dump_src", isDirectory: true)
        try FileManager.default.createDirectory(at: nupDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dumpDir.appendingPathComponent("exefs"), withIntermediateDirectories: true)
        try makeNpmd(programID: 0x0400_1510_0B51_4001).write(to: dumpDir.appendingPathComponent("exefs/main.npdm"))

        let runner = ExportPipelineRunner(paths: paths, repoRoot: repoRoot)
        let tc = ResolvedToolchainPaths(pythonPath: "/usr/bin/python3")

        // Multi-program NUP: passes both --title-id and --program 1 on Mac/iOS, and --title-id on Android.
        let nupReq = ExportBuildRequest(
            titleID: "040015100B514001",
            targetTitleID: "040015100B514001",
            programIndex: 1,
            displayName: "Mario Wonder",
            sourceDirectory: nupDir,
            switchGeneration: .switch2,
            requiresProdKeys: false,
            platforms: [.macOS, .android, .iOS],
            macEngine: .generic,
            androidExportOnly: true,
            androidExternalRomfs: false,
            targetDeviceSerial: nil,
            targetDeviceName: nil,
            exportRootDirectory: paths.exportsDirectory
        )
        let macCmd = try runner.commandForPlatform(.macOS, request: nupReq, toolchain: tc)
        XCTAssertTrue(macCmd.arguments.contains("--title-id"))
        XCTAssertTrue(macCmd.arguments.contains("040015100B514001"))
        XCTAssertTrue(macCmd.arguments.contains("--program"))
        XCTAssertTrue(macCmd.arguments.contains("1"))

        let androidCmd = try runner.commandForPlatform(.android, request: nupReq, toolchain: tc)
        XCTAssertTrue(androidCmd.arguments.contains("--title-id"))
        XCTAssertTrue(androidCmd.arguments.contains("040015100B514001"))

        // Decrypted dump folder: passes --title-id, MUST NOT pass --program (engine rejects --program on dump folders).
        let dumpReq = ExportBuildRequest(
            titleID: "040015100B514001",
            targetTitleID: "040015100B514001",
            programIndex: 1,
            displayName: "Mario Wonder Dump",
            sourceDirectory: dumpDir,
            switchGeneration: .switch2,
            requiresProdKeys: false,
            platforms: [.macOS],
            macEngine: .generic,
            androidExportOnly: true,
            androidExternalRomfs: false,
            targetDeviceSerial: nil,
            targetDeviceName: nil,
            exportRootDirectory: paths.exportsDirectory
        )
        let dumpMacCmd = try runner.commandForPlatform(.macOS, request: dumpReq, toolchain: tc)
        XCTAssertTrue(dumpMacCmd.arguments.contains("--title-id"))
        XCTAssertFalse(dumpMacCmd.arguments.contains("--program"))
    }

    // MARK: - 3. build-seeds Extract Path Fix

    func testBuildSeedReadsIconAndNacpFromExtractPkgVerDirectory() throws {
        let dir = try makeTempDir()
        let paths = KartoPaths(root: dir)
        let tid = "0100ABF008968000"
        let seedDir = try paths.buildSeedDirectory(for: tid)
        let verDir = seedDir.appendingPathComponent("extract/v458752", isDirectory: true)
        try FileManager.default.createDirectory(at: verDir, withIntermediateDirectories: true)
        try Data("""
        {"schema":1,"title_id":"\(tid)","pkg_ver":"v458752","app_name":"Pokemon Sword"}
        """.utf8).write(to: seedDir.appendingPathComponent("seed.json"))
        let iconURL = verDir.appendingPathComponent("icon.jpg")
        try makeJPEG(width: 256, height: 256).write(to: iconURL)
        try makeNacp(zhTitle: "宝可梦 剑", enTitle: "Pokémon Sword").write(to: verDir.appendingPathComponent("control.nacp"))

        let cache = ArtworkCache(paths: paths)
        XCTAssertEqual(cache.findSeedIcon(for: tid)?.standardizedFileURL, iconURL.standardizedFileURL)
        XCTAssertEqual(cache.cachedFiles(for: tid).coverURL?.standardizedFileURL, iconURL.standardizedFileURL)

        let group = try XCTUnwrap(GameInputClassifier.groupDroppedURLs([seedDir]).first)
        let meta = GameImportMetadata(for: group)
        XCTAssertEqual(meta.title, "宝可梦 剑")
        XCTAssertEqual(meta.coverURL?.standardizedFileURL, iconURL.standardizedFileURL)
    }

    // MARK: - 4. Anti-Misattribution Store Verification (HK/US/JP/GB + Reject KR Soft-404 & Related Games)

    func testVerifiedStoreParsingHandlesAllRegionsAndRejectsSoft404AndRelatedGames() throws {
        // 1. KR-like generic catalog redirect MUST be rejected even with HTTP 200 and sns.png
        let krGenericURL = URL(string: "https://www.nintendo.com/kr/games/switch2/")!
        let krHTML = """
        <title>Nintendo Switch 2 소프트웨어｜Nintendo</title>
        <meta property="og:image" content="https://www.nintendo.com/kr/games/switch2/sns.png" />
        """
        XCTAssertNil(ArtworkCache.extractVerifiedNintendoStoreBannerURL(from: krHTML, finalURL: krGenericURL, region: .hk))
        XCTAssertNil(ArtworkCache.extractVerifiedNintendoStoreBannerURL(from: krHTML, finalURL: krGenericURL, region: .us))
        XCTAssertTrue(ArtworkCache.isGenericPlaceholderImageURL(URL(string: "https://www.nintendo.com/kr/games/switch2/sns.png")!))

        // 2. HK verified product page
        let hkURL = URL(string: "https://ec.nintendo.com/HK/zh/titles/70010000096808")!
        let hkHTML = """
        <title>瑪利歐賽車 世界｜任天堂</title>
        <meta property="og:image" content="https://img-eshop.cdn.nintendo.net/i/701576595770f5bf0f2d56a335faa1d9545e499243cb96c4e4a127bb65b7bb9c.jpg"/>
        """
        let hkRes = try XCTUnwrap(ArtworkCache.extractVerifiedNintendoStoreBannerURL(from: hkHTML, finalURL: hkURL, region: .hk))
        XCTAssertEqual(hkRes.nsuID, "70010000096808")
        XCTAssertTrue(hkRes.url.absoluteString.contains("img-eshop.cdn.nintendo.net"))

        // 3. GB verified product page with leading newline inside og:image content (observed live!)
        let gbURL = URL(string: "https://www.nintendo.com/en-gb/Games/Nintendo-Switch-2-games/Mario-Kart-World-2790000.html?nsuid=70010000096802")!
        let gbHTML = """
        <title>Mario Kart World | Nintendo UK</title>
        <meta property="og:image" content="
        https://www.nintendo.com/eu/media/images/assets/nintendo_switch_2_games/mariokartworld/16x9_MarioKartWorld_image1280w.png">
        """
        let gbRes = try XCTUnwrap(ArtworkCache.extractVerifiedNintendoStoreBannerURL(from: gbHTML, finalURL: gbURL, region: .gb))
        XCTAssertEqual(gbRes.nsuID, "70010000096802")
        XCTAssertTrue(gbRes.url.absoluteString.hasSuffix("16x9_MarioKartWorld_image1280w.png"))
        XCTAssertTrue(ArtworkCache.isAllowedImageURL(URL(string: "https://fs-prod-cdn.nintendo-europe.com/media/banner.jpg")!))

        // 4. JP verified product page & mismatch rejection
        let jpURL = URL(string: "https://store-jp.nintendo.com/item/software/D70010000063713")!
        let jpGoodHTML = """
        <title>ゼルダの伝説 ティアーズ オブ ザ キングダム | Nintendo Store</title>
        <meta property="og:image" content="https://store-jp.nintendo.com/on/demandware.static/-/Sites-all-master-catalog/ja_JP/dw640238fc/products/D70010000063713/heroBanner/abc.jpg">
        """
        let jpRes = try XCTUnwrap(ArtworkCache.extractVerifiedNintendoStoreBannerURL(from: jpGoodHTML, finalURL: jpURL, region: .jp))
        XCTAssertEqual(jpRes.nsuID, "D70010000063713")

        let jpWrongProductHTML = """
        <title>ゼルダの伝説</title>
        <meta property="og:image" content="https://store-jp.nintendo.com/on/demandware.static/-/Sites-all-master-catalog/ja_JP/dw640238fc/products/D70010000099999/heroBanner/other.jpg">
        """
        XCTAssertNil(ArtworkCache.extractVerifiedNintendoStoreBannerURL(from: jpWrongProductHTML, finalURL: jpURL, region: .jp))

        // 5. US page containing a related game's assets.nintendo.com URL MUST NOT grab the related game!
        let usURL = URL(string: "https://www.nintendo.com/us/store/products/mario-kart-world-switch-2/")!
        let usHTML = """
        <title>Mario Kart World - Nintendo</title>
        <script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"product":{"nsuid":"70010000095431"}}}}</script>
        <img src="https://assets.nintendo.com/image/upload/c_fill,w_1200/store/software/switch2/70010000999999/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">
        <meta property="og:image" content="https://assets.nintendo.com/image/upload/c_fill,w_1200/store/software/switch2/70010000095431/0485f410193ca12f92a2f615ea608bb437540f321bd05e464593c33fefa09bf2">
        """
        let usRes = try XCTUnwrap(ArtworkCache.extractVerifiedNintendoStoreBannerURL(from: usHTML, finalURL: usURL, region: .us))
        XCTAssertEqual(usRes.nsuID, "70010000095431")
        XCTAssertTrue(usRes.url.absoluteString.contains("70010000095431"))
        XCTAssertFalse(usRes.url.absoluteString.contains("70010000999999"))

        // If US og:image mismatches __NEXT_DATA__ primary nsuid, reject!
        let usMismatchHTML = """
        <script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"product":{"nsuid":"70010000095431"}}}}</script>
        <meta property="og:image" content="https://assets.nintendo.com/image/upload/c_fill,w_1200/store/software/switch2/70010000999999/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa">
        """
        XCTAssertNil(ArtworkCache.extractVerifiedNintendoStoreBannerURL(from: usMismatchHTML, finalURL: usURL, region: .us))
    }

    func testBannerAspectGateAndMultiLookupIDFallback() async throws {
        let dir = try makeTempDir()
        let paths = KartoPaths(root: dir)
        let smallSquare = try makeJPEG(width: 256, height: 256)
        let wideBanner = try makeJPEG(width: 1280, height: 720)

        XCTAssertFalse(ArtworkCache.isValidBannerImageData(smallSquare))
        XCTAssertTrue(ArtworkCache.isValidBannerImageData(wideBanner))
        XCTAssertTrue(ArtworkCache.isValidSquareCoverImageData(smallSquare))
        XCTAssertFalse(ArtworkCache.isValidSquareCoverImageData(wideBanner))

        // Switch 2 Edition 040015100B514001 has no store page yet, falls back to 010015100B514000 HK page.
        let transport = MockArtworkTransport { url in
            if url.absoluteString == "https://ec.nintendo.com/apps/010015100B514000/HK" {
                let html = """
                <title>超級瑪利歐兄弟 驚奇</title>
                <meta property="og:image" content="https://img-eshop.cdn.nintendo.net/i/wonder_hk_16x9.jpg">
                """
                return (
                    Data(html.utf8),
                    200,
                    URL(string: "https://ec.nintendo.com/HK/zh/titles/70010000068683")!
                )
            }
            if url.absoluteString == "https://img-eshop.cdn.nintendo.net/i/wonder_hk_16x9.jpg" {
                return (wideBanner, 200, url)
            }
            if url.absoluteString == "https://api.nlib.cc/nx/010015100B514000/icon/512" {
                return (smallSquare, 200, url)
            }
            return nil
        }

        let cache = ArtworkCache(paths: paths, transport: transport)
        let files = await cache.fetchMissingArtwork(
            for: "040015100B514001",
            lookupTitleIDs: ["040015100B514001", "040015100B514000", "010015100B514000"]
        )
        XCTAssertEqual(files.bannerURL?.lastPathComponent, "040015100B514001-banner.jpg")
        XCTAssertEqual(files.coverURL?.lastPathComponent, "040015100B514001-cover.jpg")
    }
}
