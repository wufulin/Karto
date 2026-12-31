// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import CoreGraphics
import Foundation
import ImageIO
import KartoCore
import UniformTypeIdentifiers
import XCTest

final class Stage3TitleDBTests: XCTestCase {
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
            bytes[i] = r; bytes[i + 1] = g; bytes[i + 2] = b; bytes[i + 3] = 255
        }
        let ctx = try XCTUnwrap(CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let img = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    private actor ScriptedTitleDBTransport: TitleDBTransport {
        typealias Handler = @Sendable (URL, String?) -> TitleDBFetchResponse?
        private var handler: Handler
        private(set) var requests: [(url: URL, etag: String?)] = []

        init(handler: @escaping Handler) { self.handler = handler }
        func setHandler(_ next: @escaping Handler) { handler = next }
        func clearRequests() { requests.removeAll() }

        func fetch(url: URL, etag: String?, timeout: TimeInterval) async -> TitleDBFetchResponse? {
            requests.append((url, etag))
            return handler(url, etag)
        }
    }

    private actor ScriptedArtworkTransport: ArtworkTransport {
        typealias Handler = @Sendable (URL) -> (data: Data, statusCode: Int, finalURL: URL)?
        private let handler: Handler
        init(handler: @escaping Handler) { self.handler = handler }
        func fetch(url: URL, userAgent: String?, timeout: TimeInterval) async -> (data: Data, statusCode: Int, finalURL: URL)? {
            handler(url)
        }
    }

    func testReverseIndexDisambiguatesRealMultiNSUIDCollisionsAndPreservesSwitch2Variant() throws {
        // Real collision structures measured from blawar/titledb US.en.json, JP.ja.json, CN.zh.json.
        let rawUS = #"""
        {
          "70010000096817": {
            "id": "01007EF00011E000",
            "name": "The Legend of Zelda™: Breath of the Wild – Nintendo Switch™ 2 Edition",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/botw-sw2-banner.jpg",
            "iconUrl": "https://img-eshop.cdn.nintendo.net/i/botw-sw2-icon.jpg",
            "isDemo": false,
            "releaseDate": 20250605
          },
          "70010000000025": {
            "id": "01007EF00011E000",
            "name": "The Legend of Zelda™: Breath of the Wild",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/botw-sw1-banner.jpg",
            "iconUrl": "https://img-eshop.cdn.nintendo.net/i/botw-sw1-icon.jpg",
            "isDemo": false,
            "releaseDate": 20170303
          },
          "70010000047360": {
            "id": "01007EF00011E000",
            "name": "The Legend of Zelda™: Breath of the Wild + Expansion Pass Bundle",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/botw-bundle.jpg",
            "iconUrl": "https://img-eshop.cdn.nintendo.net/i/botw-bundle-icon.jpg",
            "isDemo": false,
            "releaseDate": null
          },
          "70010000019385": {
            "id": "01003BC0000A0000",
            "name": "Splatoon™ 2 + Nintendo Switch Online Individual Membership (12 Months)",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/splat2-nso.jpg",
            "iconUrl": "https://img-eshop.cdn.nintendo.net/i/splat2-nso-icon.jpg",
            "isDemo": false,
            "releaseDate": 20190319
          },
          "70010000000529": {
            "id": "01003BC0000A0000",
            "name": "Splatoon™ 2",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/splat2-base.jpg",
            "iconUrl": "https://img-eshop.cdn.nintendo.net/i/splat2-base-icon.jpg",
            "isDemo": false,
            "releaseDate": 20170721
          },
          "70010000099999": {
            "id": "01003BC0000A0000",
            "name": "Splatoon 2 Demo",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/splat2-demo.jpg",
            "isDemo": true,
            "releaseDate": 20170701
          },
          "70010000088888": {
            "id": "0100000000010000",
            "name": "Super Mario\u3000Odyssey®",
            "bannerUrl": "https://evil.example.com/spoof.jpg",
            "iconUrl": "https://img-eshop.cdn.nintendo.net/i/odyssey-icon.jpg",
            "isDemo": false,
            "releaseDate": 20171027
          }
        }
        """#

        let index = try TitleDBIndex.buildReverseIndex(from: Data(rawUS.utf8), region: .us)
        XCTAssertEqual(index.count, 3)

        // BOTW: Switch 1 resolves canonical base; Switch 2 resolves Switch 2 Edition variant!
        let botw = try XCTUnwrap(index["01007EF00011E000"])
        XCTAssertEqual(botw.nsuID, "70010000000025")
        XCTAssertEqual(botw.name, "The Legend of Zelda: Breath of the Wild")
        XCTAssertEqual(botw.resolved(preferSwitch2: false).bannerURL?.absoluteString, "https://img-eshop.cdn.nintendo.net/i/botw-sw1-banner.jpg")
        XCTAssertEqual(botw.resolved(preferSwitch2: true).nsuID, "70010000096817")
        XCTAssertEqual(botw.resolved(preferSwitch2: true).bannerURL?.absoluteString, "https://img-eshop.cdn.nintendo.net/i/botw-sw2-banner.jpg")

        // Splatoon 2: rejects both Demo and NSO 12-Month bundle!
        let splat = try XCTUnwrap(index["01003BC0000A0000"])
        XCTAssertEqual(splat.nsuID, "70010000000529")
        XCTAssertEqual(splat.name, "Splatoon 2")

        // Odyssey: strips ® and full-width space, rejects disallowed third-party banner host!
        let odyssey = try XCTUnwrap(index["0100000000010000"])
        XCTAssertEqual(odyssey.name, "Super Mario Odyssey")
        XCTAssertNil(odyssey.bannerURL, "Non-Nintendo CDN URLs must be stripped during TitleDB indexing")
        XCTAssertEqual(odyssey.iconURL, "https://img-eshop.cdn.nintendo.net/i/odyssey-icon.jpg")
    }

    func testIncrementalETagSync304AndCorruptFailurePreserveExistingCompactIndex() async throws {
        let root = try makeTempDir("karto-stage3-etag")
        let paths = KartoPaths(root: root)
        try paths.ensureBaseDirectories()

        let rawCN = #"""
        {
          "70010000027771": {
            "id": "01009DE010F48000",
            "name": "舞力全开",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/jd-cn.jpg",
            "iconUrl": "https://img-eshop.cdn.nintendo.net/i/jd-cn-icon.jpg",
            "isDemo": false,
            "releaseDate": 20201224
          },
          "70010000037407": {
            "id": "01009DE010F48000",
            "name": "舞力全开 无限版",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/jd-cn-ul.jpg",
            "isDemo": false,
            "releaseDate": 20201224
          }
        }
        """#

        let t0 = Date(timeIntervalSince1970: 1_760_500_000)
        let transport = ScriptedTitleDBTransport { _, _ in
            TitleDBFetchResponse(statusCode: 200, data: Data(rawCN.utf8), etag: "W/\"cn-v1\"")
        }
        let store = TitleDBStore(paths: paths, transport: transport)

        // 1. Initial sync writes compacted reverse index & manifest with 7-day TTL.
        let didSync = await store.syncRegion(.cn, now: t0)
        XCTAssertTrue(didSync)
        let hit = try XCTUnwrap(store.lookup(titleIDs: ["01009DE010F48000"]))
        XCTAssertEqual(hit.chineseTitle, "舞力全开")
        XCTAssertEqual(hit.hits.first?.nsuID, "70010000027771")

        // 2. Inside 7-day TTL -> skipped with 0 network calls.
        await transport.clearRequests()
        XCTAssertFalse(store.needsSync(regions: [.cn], now: t0.addingTimeInterval(3 * 24 * 3600)))
        let skipped = await store.syncRegion(.cn, now: t0.addingTimeInterval(3 * 24 * 3600))
        XCTAssertFalse(skipped)
        let midReqs = await transport.requests
        XCTAssertTrue(midReqs.isEmpty)

        // 3. After 7 days -> sends If-None-Match ETag; 304 Not Modified preserves index & extends TTL.
        let t7 = t0.addingTimeInterval(7 * 24 * 3600 + 60)
        await transport.setHandler { _, etag in
            XCTAssertEqual(etag, "W/\"cn-v1\"")
            return TitleDBFetchResponse(statusCode: 304, data: nil, etag: "W/\"cn-v1\"")
        }
        let changed304 = await store.syncRegion(.cn, now: t7)
        XCTAssertFalse(changed304)
        XCTAssertEqual(store.lookup(titleIDs: ["01009DE010F48000"])?.chineseTitle, "舞力全开")
        XCTAssertFalse(store.needsSync(regions: [.cn], now: t7.addingTimeInterval(3600)))

        // 4. Corrupt payload / server error later MUST keep existing compact index completely intact!
        let t14 = t7.addingTimeInterval(7 * 24 * 3600 + 60)
        await transport.setHandler { _, _ in
            TitleDBFetchResponse(statusCode: 200, data: Data("{truncated".utf8), etag: "W/\"broken\"")
        }
        let failedUpdate = await store.syncRegion(.cn, now: t14)
        XCTAssertFalse(failedUpdate)
        XCTAssertEqual(store.lookup(titleIDs: ["01009DE010F48000"])?.chineseTitle, "舞力全开")
        let manifest = store.readManifest()
        XCTAssertEqual(manifest.regions[TitleDBRegion.cn.rawValue]?.failureKind, .transientError)
        XCTAssertEqual(manifest.regions[TitleDBRegion.cn.rawValue]?.nextRetryAt, t14.addingTimeInterval(15 * 60))
    }

    func testArtworkCacheFallsBackToTitleDBForBanner1024IconAndCandidates() async throws {
        let root = try makeTempDir("karto-stage3-artwork")
        let paths = KartoPaths(root: root)
        try paths.ensureBaseDirectories()

        let tid = "0100000000010000"
        let hkBanner = try makeSolidJPEG(width: 1920, height: 1080, r: 220, g: 45, b: 45)
        let cnBanner = try makeSolidJPEG(width: 1920, height: 1080, r: 220, g: 165, b: 40)
        let hkIcon = try makeSolidJPEG(width: 1024, height: 1024, r: 40, g: 160, b: 220)

        let rawHK = #"""
        {
          "70010000001129": {
            "id": "0100000000010000",
            "name": "超級瑪利歐 奧德賽",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/odyssey-hk-banner.jpg",
            "iconUrl": "https://img-eshop.cdn.nintendo.net/i/odyssey-hk-icon.jpg"
          }
        }
        """#
        let rawCN = #"""
        {
          "70010000020001": {
            "id": "0100000000010000",
            "name": "超级马力欧 奥德赛",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/odyssey-cn-banner.jpg"
          }
        }
        """#

        let tdbTransport = ScriptedTitleDBTransport { url, _ in
            if url.lastPathComponent == "HK.zh.json" {
                return TitleDBFetchResponse(statusCode: 200, data: Data(rawHK.utf8), etag: "hk1")
            }
            if url.lastPathComponent == "CN.zh.json" {
                return TitleDBFetchResponse(statusCode: 200, data: Data(rawCN.utf8), etag: "cn1")
            }
            return TitleDBFetchResponse(statusCode: 404, data: nil, etag: nil)
        }
        let titleDB = TitleDBStore(paths: paths, transport: tdbTransport)
        _ = await titleDB.syncAllIfNeeded(regions: [.cn, .hk])

        // Direct eShop pages return 404; only Nintendo CDN URLs from TitleDB succeed.
        let artTransport = ScriptedArtworkTransport { url in
            switch url.absoluteString {
            case "https://img-eshop.cdn.nintendo.net/i/odyssey-hk-banner.jpg":
                return (hkBanner, 200, url)
            case "https://img-eshop.cdn.nintendo.net/i/odyssey-cn-banner.jpg":
                return (cnBanner, 200, url)
            case "https://img-eshop.cdn.nintendo.net/i/odyssey-hk-icon.jpg":
                return (hkIcon, 200, url)
            default:
                return (Data(), 404, url)
            }
        }

        let cache = ArtworkCache(paths: paths, transport: artTransport, titleDB: titleDB)
        let files = await cache.fetchMissingArtwork(for: tid)
        XCTAssertNotNil(files.bannerURL)
        XCTAssertNotNil(files.coverURL)

        let meta = try XCTUnwrap(cache.readMetadata(for: tid))
        XCTAssertEqual(meta.banner?.source, .titleDB)
        XCTAssertEqual(meta.banner?.region, .hk)
        XCTAssertEqual(meta.banner?.qualityTier, .verifiedOfficialHD)
        XCTAssertEqual(meta.banner?.pixelSize, ArtworkPixelSize(width: 1920, height: 1080))
        XCTAssertEqual(meta.banner?.humanLabel, L("港版官方", "HK Official"))
        XCTAssertEqual(meta.cover?.source, .titleDB)
        XCTAssertEqual(meta.cover?.qualityTier, .verifiedOfficialHD)
        XCTAssertEqual(meta.cover?.pixelSize, ArtworkPixelSize(width: 1024, height: 1024))

        // Candidates picker surfaces both HK and CN banners + 1024x1024 official square icon!
        let candidates = await cache.fetchCandidates(for: tid)
        XCTAssertEqual(
            candidates.map(\.label),
            [
                L("港版官方", "HK Official"),
                L("国行官方", "CN Official"),
                L("官方方形图标", "Official Square Icon"),
            ]
        )
        XCTAssertEqual(candidates[1].region, .cn)
        XCTAssertEqual(candidates[2].pixelSize, ArtworkPixelSize(width: 1024, height: 1024))
    }
}
