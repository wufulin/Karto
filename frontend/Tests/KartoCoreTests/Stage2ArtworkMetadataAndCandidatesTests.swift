// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import CoreGraphics
import Foundation
import ImageIO
import KartoCore
import UniformTypeIdentifiers
import XCTest

final class Stage2ArtworkMetadataAndCandidatesTests: XCTestCase {
    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func makeSolidJPEG(width: Int, height: Int, r: UInt8, g: UInt8, b: UInt8) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: bytes.count, by: 4) {
            bytes[i] = r
            bytes[i + 1] = g
            bytes[i + 2] = b
            bytes[i + 3] = 255
        }
        let ctx = try XCTUnwrap(CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let img = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private actor ScriptedTransport: ArtworkTransport {
        typealias Handler = @Sendable (URL) -> (data: Data, statusCode: Int, finalURL: URL)?
        private var handler: Handler
        private(set) var requestedURLs: [URL] = []

        init(handler: @escaping Handler) {
            self.handler = handler
        }

        func setHandler(_ next: @escaping Handler) {
            handler = next
        }

        func clearRequests() {
            requestedURLs.removeAll()
        }

        func fetch(
            url: URL,
            userAgent: String?,
            timeout: TimeInterval
        ) async -> (data: Data, statusCode: Int, finalURL: URL)? {
            requestedURLs.append(url)
            return handler(url)
        }
    }

    func testQualityTierUpgradesLegacyCacheAndPreservesOriginalOnTransientFailure() async throws {
        let root = try makeTempDir("karto-stage2-upgrade")
        let paths = KartoPaths(root: root)
        try paths.ensureBaseDirectories()

        let tid = "0100F2C0115B6000"
        let legacyBannerBytes = try makeSolidJPEG(width: 800, height: 450, r: 20, g: 40, b: 180)
        let legacyCoverBytes = try makeSolidJPEG(width: 256, height: 256, r: 180, g: 30, b: 30)
        let hkBannerBytes = try makeSolidJPEG(width: 1280, height: 720, r: 20, g: 190, b: 80)
        let nlibIconBytes = try makeSolidJPEG(width: 512, height: 512, r: 220, g: 180, b: 20)

        let bannerFile = paths.coversDirectory.appendingPathComponent("\(tid)-banner.jpg")
        let coverFile = paths.coversDirectory.appendingPathComponent("\(tid)-cover.jpg")
        try legacyBannerBytes.write(to: bannerFile)
        try legacyCoverBytes.write(to: coverFile)

        let transport = ScriptedTransport { _ in nil } // Simulate offline / timeout
        let cache = ArtworkCache(paths: paths, transport: transport)
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)

        // Legacy files without <TID>-meta.json must NOT be treated as complete steady-state.
        XCTAssertTrue(cache.needsBackgroundFetch(for: tid, now: t0))

        // Attempt 1 fails transiently -> original bytes untouched, 15-minute backoff recorded.
        _ = await cache.fetchMissingArtwork(for: tid, now: t0)
        XCTAssertEqual(try Data(contentsOf: bannerFile), legacyBannerBytes)
        XCTAssertEqual(try Data(contentsOf: coverFile), legacyCoverBytes)

        let metaAfterFail = try XCTUnwrap(cache.readMetadata(for: tid))
        XCTAssertEqual(metaAfterFail.banner?.qualityTier, .legacyUnverified)
        XCTAssertEqual(metaAfterFail.banner?.failureKind, .transientError)
        XCTAssertEqual(metaAfterFail.banner?.consecutiveFailures, 1)
        XCTAssertEqual(metaAfterFail.banner?.nextRetryAt, t0.addingTimeInterval(15 * 60))

        // Inside 15-minute backoff window -> skip background fetch.
        XCTAssertFalse(cache.needsBackgroundFetch(for: tid, now: t0.addingTimeInterval(10 * 60)))
        // After 15 minutes -> eligible again.
        let t1 = t0.addingTimeInterval(16 * 60)
        XCTAssertTrue(cache.needsBackgroundFetch(for: tid, now: t1))

        // Network recovers: HK verified store + nlib 512 square icon succeed.
        await transport.setHandler { url in
            if url.absoluteString == "https://ec.nintendo.com/apps/\(tid)/HK" {
                let html = #"<meta property="og:image" content="https://img-eshop.cdn.nintendo.net/i/hk-totk.jpg">"#
                return (Data(html.utf8), 200, URL(string: "https://ec.nintendo.com/HK/zh/titles/70010000063714")!)
            }
            if url.absoluteString == "https://img-eshop.cdn.nintendo.net/i/hk-totk.jpg" {
                return (hkBannerBytes, 200, url)
            }
            if url.absoluteString == "https://api.nlib.cc/nx/\(tid)/icon/512" {
                return (nlibIconBytes, 200, url)
            }
            return (Data(), 404, url)
        }

        _ = await cache.fetchMissingArtwork(for: tid, now: t1)
        XCTAssertEqual(try Data(contentsOf: bannerFile), hkBannerBytes)
        XCTAssertEqual(try Data(contentsOf: coverFile), nlibIconBytes)

        let upgradedMeta = try XCTUnwrap(cache.readMetadata(for: tid))
        XCTAssertEqual(upgradedMeta.banner?.qualityTier, .verifiedOfficialHD)
        XCTAssertEqual(upgradedMeta.banner?.source, .nintendoStore)
        XCTAssertEqual(upgradedMeta.banner?.region, .hk)
        XCTAssertEqual(upgradedMeta.banner?.nsuID, "70010000063714")
        XCTAssertEqual(upgradedMeta.banner?.pixelSize, ArtworkPixelSize(width: 1280, height: 720))
        XCTAssertNil(upgradedMeta.banner?.failureKind)
        XCTAssertNil(upgradedMeta.banner?.nextRetryAt)
        XCTAssertEqual(upgradedMeta.cover?.qualityTier, .nlib)

        // Now steady-state complete: no further background fetches needed.
        XCTAssertFalse(cache.needsBackgroundFetch(for: tid, now: t1.addingTimeInterval(3600)))

        // Forced refresh during a store hiccup must NEVER downgrade verifiedOfficialHD to nlib.
        let nlibBannerBytes = try makeSolidJPEG(width: 1280, height: 720, r: 90, g: 90, b: 90)
        await transport.setHandler { url in
            if url.absoluteString == "https://api.nlib.cc/nx/\(tid)/banner/1080p" {
                return (nlibBannerBytes, 200, url)
            }
            return nil
        }
        let forced = await cache.prepareArtworkFetch(for: tid, forceRefresh: true, now: t1.addingTimeInterval(7200))
        XCTAssertNil(forced?.bannerData, "Forced refresh hiccup must not downgrade verifiedOfficialHD to nlib")
        XCTAssertNotNil(forced?.failureReason)
        XCTAssertEqual(try Data(contentsOf: bannerFile), hkBannerBytes)
    }

    func testDifferentiatedBackoffNotFoundVsExponentialTransientAndForceRefresh() async throws {
        let root = try makeTempDir("karto-stage2-backoff")
        let paths = KartoPaths(root: root)
        try paths.ensureBaseDirectories()

        let tidNotFound = "0100000000010000"
        let tidTransient = "0100000000020000"
        let t0 = Date(timeIntervalSince1970: 1_760_100_000)

        let notFoundTransport = ScriptedTransport { url in (Data(), 404, url) }
        let notFoundCache = ArtworkCache(paths: paths, transport: notFoundTransport)
        _ = await notFoundCache.fetchMissingArtwork(for: tidNotFound, now: t0)

        let nfMeta = try XCTUnwrap(notFoundCache.readMetadata(for: tidNotFound))
        XCTAssertEqual(nfMeta.banner?.failureKind, .notFound)
        XCTAssertEqual(nfMeta.banner?.nextRetryAt, t0.addingTimeInterval(7 * 24 * 3600))
        XCTAssertFalse(notFoundCache.needsBackgroundFetch(for: tidNotFound, now: t0.addingTimeInterval(6 * 24 * 3600)))
        XCTAssertTrue(notFoundCache.needsBackgroundFetch(for: tidNotFound, now: t0.addingTimeInterval(7 * 24 * 3600 + 1)))

        // Force refresh ignores active 7-day backoff immediately.
        await notFoundTransport.clearRequests()
        _ = await notFoundCache.prepareArtworkFetch(for: tidNotFound, forceRefresh: true, now: t0.addingTimeInterval(60))
        let forcedReqs = await notFoundTransport.requestedURLs
        XCTAssertFalse(forcedReqs.isEmpty)

        // Transient failure escalates: 15m -> 30m -> 60m -> 60m.
        let transientTransport = ScriptedTransport { url in (Data(), 503, url) }
        let transientCache = ArtworkCache(paths: paths, transport: transientTransport)

        _ = await transientCache.fetchMissingArtwork(for: tidTransient, now: t0)
        let m1 = try XCTUnwrap(transientCache.readMetadata(for: tidTransient))
        XCTAssertEqual(m1.banner?.failureKind, .transientError)
        XCTAssertEqual(m1.banner?.consecutiveFailures, 1)
        XCTAssertEqual(m1.banner?.nextRetryAt, t0.addingTimeInterval(15 * 60))

        let t2 = t0.addingTimeInterval(16 * 60)
        _ = await transientCache.fetchMissingArtwork(for: tidTransient, now: t2)
        let m2 = try XCTUnwrap(transientCache.readMetadata(for: tidTransient))
        XCTAssertEqual(m2.banner?.consecutiveFailures, 2)
        XCTAssertEqual(m2.banner?.nextRetryAt, t2.addingTimeInterval(30 * 60))

        let t3 = t2.addingTimeInterval(31 * 60)
        _ = await transientCache.fetchMissingArtwork(for: tidTransient, now: t3)
        let m3 = try XCTUnwrap(transientCache.readMetadata(for: tidTransient))
        XCTAssertEqual(m3.banner?.consecutiveFailures, 3)
        XCTAssertEqual(m3.banner?.nextRetryAt, t3.addingTimeInterval(60 * 60))
    }

    func testFetchCandidatesCollectsLocalAndVerifiedRegionalVersionsAndRejectsSoft404() async throws {
        let root = try makeTempDir("karto-stage2-candidates")
        let paths = KartoPaths(root: root)
        try paths.ensureBaseDirectories()

        let tid = "0100F2C0115B6000"
        let embeddedIcon = try makeSolidJPEG(width: 256, height: 256, r: 240, g: 220, b: 80)
        let hkImg = try makeSolidJPEG(width: 1280, height: 720, r: 210, g: 50, b: 50)
        let jpImg = try makeSolidJPEG(width: 1280, height: 720, r: 50, g: 180, b: 70)
        let usImg = try makeSolidJPEG(width: 1280, height: 720, r: 50, g: 100, b: 220)

        let transport = ScriptedTransport { url in
            switch url.absoluteString {
            case "https://ec.nintendo.com/apps/\(tid)/HK":
                let html = #"<meta property="og:image" content="https://img-eshop.cdn.nintendo.net/i/hk.jpg">"#
                return (Data(html.utf8), 200, URL(string: "https://ec.nintendo.com/HK/zh/titles/70010000063714")!)
            case "https://img-eshop.cdn.nintendo.net/i/hk.jpg":
                return (hkImg, 200, url)
            case "https://ec.nintendo.com/apps/\(tid)/JP":
                let html = #"<meta property="og:image" content="https://store-jp.nintendo.com/dw/image/v2/products/70010000063713/hero.jpg">"#
                return (Data(html.utf8), 200, URL(string: "https://store-jp.nintendo.com/item/software/D70010000063713")!)
            case "https://store-jp.nintendo.com/dw/image/v2/products/70010000063713/hero.jpg":
                // Wait: JP item ID mismatch would reject, so let's test matching item ID:
                return (jpImg, 200, url)
            case "https://ec.nintendo.com/apps/\(tid)/US":
                let html = #"""
                <script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"product":{"nsuid":"70010000063714","productImage":"ncom/software/switch/70010000063714/ushero"}}}}</script>
                """#
                return (Data(html.utf8), 200, URL(string: "https://www.nintendo.com/us/store/products/totk-switch/")!)
            case "https://assets.nintendo.com/image/upload/c_fill,w_1200/q_auto/f_auto/ncom/software/switch/70010000063714/ushero":
                return (usImg, 200, url)
            case "https://ec.nintendo.com/apps/\(tid)/GB":
                // Soft-404 redirect to generic catalog page with sns.png -> MUST be rejected!
                let html = #"<meta property="og:image" content="https://www.nintendo.com/common/img/sns.png">"#
                return (Data(html.utf8), 200, URL(string: "https://www.nintendo.com/en-gb/Games/")!)
            default:
                return (Data(), 404, url)
            }
        }

        // Wait: in JP above, URL had D70010000063713 vs /products/70010000063713/ which would mismatch itemID!
        // Update JP URL to match exact D70010000063713 itemID.
        await transport.setHandler { url in
            switch url.absoluteString {
            case "https://ec.nintendo.com/apps/\(tid)/HK":
                let html = #"<meta property="og:image" content="https://img-eshop.cdn.nintendo.net/i/hk.jpg">"#
                return (Data(html.utf8), 200, URL(string: "https://ec.nintendo.com/HK/zh/titles/70010000063714")!)
            case "https://img-eshop.cdn.nintendo.net/i/hk.jpg":
                return (hkImg, 200, url)
            case "https://ec.nintendo.com/apps/\(tid)/JP":
                let html = #"<meta property="og:image" content="https://store-jp.nintendo.com/dw/image/v2/products/D70010000063713/hero.jpg">"#
                return (Data(html.utf8), 200, URL(string: "https://store-jp.nintendo.com/item/software/D70010000063713")!)
            case "https://store-jp.nintendo.com/dw/image/v2/products/D70010000063713/hero.jpg":
                return (jpImg, 200, url)
            case "https://ec.nintendo.com/apps/\(tid)/US":
                let html = #"""
                <script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"product":{"nsuid":"70010000063714","productImage":"ncom/software/switch/70010000063714/ushero"}}}}</script>
                """#
                return (Data(html.utf8), 200, URL(string: "https://www.nintendo.com/us/store/products/totk-switch/")!)
            case "https://assets.nintendo.com/image/upload/c_fill,w_1200/q_auto/f_auto/ncom/software/switch/70010000063714/ushero":
                return (usImg, 200, url)
            case "https://ec.nintendo.com/apps/\(tid)/GB":
                let html = #"<meta property="og:image" content="https://www.nintendo.com/common/img/sns.png">"#
                return (Data(html.utf8), 200, URL(string: "https://www.nintendo.com/en-gb/Games/")!)
            default:
                return (Data(), 404, url)
            }
        }

        let cache = ArtworkCache(paths: paths, transport: transport)
        let candidates = await cache.fetchCandidates(for: tid, embeddedFallbackData: embeddedIcon)

        XCTAssertEqual(
            candidates.map(\.label),
            [
                L("港版官方", "HK Official"),
                L("日版官方", "JP Official"),
                L("美版官方", "US Official"),
                L("游戏自带图标", "Embedded Icon"),
            ]
        )
        XCTAssertEqual(candidates[0].selectionMode, .pinnedOnline)
        XCTAssertEqual(candidates[0].region, .hk)
        XCTAssertEqual(candidates[1].selectionMode, .pinnedOnline)
        XCTAssertEqual(candidates[1].region, .jp)
        XCTAssertEqual(candidates[1].pixelSize, ArtworkPixelSize(width: 1280, height: 720))
        XCTAssertEqual(candidates[2].region, .us)
        XCTAssertEqual(candidates[3].selectionMode, .customLocal)
    }
}
