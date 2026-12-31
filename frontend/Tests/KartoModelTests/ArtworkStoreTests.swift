import CoreGraphics
import Foundation
import ImageIO
import KartoCore
import KartoModel
import XCTest

/// A suspended response lets the test change the preference while real requests would still be open.
private actor ArtworkProbe: ArtworkTransport {
    private(set) var requests: [URL] = []
    private(set) var highWaterMark = 0
    private var held: [CheckedContinuation<Void, Never>] = []
    private var paused: Bool
    private var active = 0

    init(paused: Bool = false) {
        self.paused = paused
    }

    func fetch(
        url: URL, userAgent: String?, timeout: TimeInterval
    ) async -> (data: Data, statusCode: Int, finalURL: URL)? {
        requests.append(url)
        active += 1
        highWaterMark = max(highWaterMark, active)
        if paused { await withCheckedContinuation { held.append($0) } }
        active -= 1
        return nil
    }

    func release() {
        paused = false
        held.forEach { $0.resume() }
        held.removeAll()
    }
}

@MainActor
final class ArtworkStoreTests: XCTestCase {
    private let paths = KartoPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    private let titleID = "0100A3501946E000"

    func testPreferenceSurvivesRelaunchAndDoesNotReplaceNewerSettings() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let probe = ArtworkProbe()
        let manager = KeystoreManager(paths: paths)
        try manager.savePreferences(KartoPreferences(keystoreBackupLocation: "backup"))
        let store = ArtworkStore(paths: paths, transport: probe)
        XCTAssertTrue(store.automaticMatching)

        var settings = manager.loadPreferences()
        settings.customExportDirectory = paths.exportsDirectory.path
        try manager.savePreferences(settings)
        store.automaticMatching = false
        XCTAssertNil(store.preferenceError)
        let current = manager.loadPreferences()
        XCTAssertEqual(current.keystoreBackupLocation, "backup")
        XCTAssertEqual(current.customExportDirectory, paths.exportsDirectory.path)

        try FileManager.default.createDirectory(at: paths.coversDirectory, withIntermediateDirectories: true)
        let cached = paths.coversDirectory.appendingPathComponent("\(titleID)-cover.jpg")
        try Data([1]).write(to: cached)
        let reopened = ArtworkStore(paths: paths, transport: probe)
        XCTAssertFalse(reopened.automaticMatching)
        reopened.ensureArtwork(for: [titleID])
        await reopened.waitForAllFetches()
        XCTAssertEqual(reopened.artwork(for: titleID).coverURL, cached)
        let offlineRequests = await probe.requests
        XCTAssertTrue(offlineRequests.isEmpty)

        reopened.automaticMatching = true
        reopened.ensureArtwork(for: [titleID])
        await reopened.waitForAllFetches()
        let firstRequest = await probe.requests.first
        XCTAssertEqual(firstRequest?.absoluteString, "https://ec.nintendo.com/apps/\(titleID)/HK")
        XCTAssertTrue(ArtworkStore(paths: paths, transport: probe).automaticMatching)
    }

    func testUnreadableSettingsAreNotReplacedAndSuspendAutomaticRequests() throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.configDirectory, withIntermediateDirectories: true)
        let broken = Data("{".utf8)
        try broken.write(to: paths.preferencesFile)
        let store = ArtworkStore(paths: paths, transport: ArtworkProbe())
        XCTAssertFalse(store.automaticMatching)
        store.automaticMatching = true
        XCTAssertNotNil(store.preferenceError)
        XCTAssertEqual(try Data(contentsOf: paths.preferencesFile), broken)
    }

    func testHundredTitlesAreBoundedDeduplicatedAndDrained() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let probe = ArtworkProbe(paused: true)
        let store = ArtworkStore(paths: paths, transport: probe)
        let titles = (0..<120).map { String(format: "0100%09X000", $0) }
        store.ensureArtwork(for: titles)
        store.ensureArtwork(for: titles.map { $0.lowercased() } + ["invalid"])
        await waitForFirstDownloads(probe)
        XCTAssertTrue(store.isMatching(titles[0]))
        XCTAssertTrue(store.isMatching(titles[119]))
        await probe.release()
        await store.waitForAllFetches()
        XCTAssertFalse(store.isMatching(titles[119]))
        let peak = await probe.highWaterMark
        let banners = await probe.requests.filter { $0.lastPathComponent == "HK" }
        XCTAssertEqual(peak, 3)
        XCTAssertEqual(banners.count, titles.count)
        XCTAssertEqual(Set(banners.map { $0.pathComponents[2] }), Set(titles))
    }

    func testTurningOffStopsQueuedTitlesAndFallbacksForActiveTitles() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let probe = ArtworkProbe(paused: true)
        let store = ArtworkStore(paths: paths, transport: probe)
        store.ensureArtwork(for: (0..<9).map { String(format: "0100%09X000", $0) })
        await waitForFirstDownloads(probe)
        store.automaticMatching = false
        await probe.release()
        await store.waitForAllFetches()
        let requests = await probe.requests
        XCTAssertEqual(requests.count, 3)
        XCTAssertTrue(requests.allSatisfy { $0.lastPathComponent == "HK" })
    }

    func testSlowOlderRequestCannotOverwriteNewerRefreshOnDiskOrMemory() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }

        func makeSolidJPEG(r: UInt8, g: UInt8, b: UInt8) throws -> Data {
            let width = 1280, height = 720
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
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, img, nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            return out as Data
        }

        let oldImg = try makeSolidJPEG(r: 220, g: 30, b: 30)
        let newImg = try makeSolidJPEG(r: 30, g: 200, b: 60)

        actor RaceTransport: ArtworkTransport {
            let tid: String
            let oldImg: Data
            let newImg: Data
            private var hkCallCount = 0
            private var heldOld: CheckedContinuation<Void, Never>?
            private var oldEntered = false

            init(tid: String, oldImg: Data, newImg: Data) {
                self.tid = tid
                self.oldImg = oldImg
                self.newImg = newImg
            }

            func waitUntilOldPaused() async {
                while !oldEntered {
                    try? await Task.sleep(for: .milliseconds(5))
                }
            }

            func releaseOld() {
                heldOld?.resume()
                heldOld = nil
            }

            func fetch(
                url: URL, userAgent: String?, timeout: TimeInterval
            ) async -> (data: Data, statusCode: Int, finalURL: URL)? {
                if url.absoluteString == "https://ec.nintendo.com/apps/\(tid)/HK" {
                    hkCallCount += 1
                    let call = hkCallCount
                    if call == 1 {
                        oldEntered = true
                        await withCheckedContinuation { heldOld = $0 }
                        let html = #"<meta property="og:image" content="https://img-eshop.cdn.nintendo.net/i/old.jpg">"#
                        return (Data(html.utf8), 200, URL(string: "https://ec.nintendo.com/HK/zh/titles/70010000000001")!)
                    } else {
                        let html = #"<meta property="og:image" content="https://img-eshop.cdn.nintendo.net/i/new.jpg">"#
                        return (Data(html.utf8), 200, URL(string: "https://ec.nintendo.com/HK/zh/titles/70010000000002")!)
                    }
                }
                if url.absoluteString == "https://img-eshop.cdn.nintendo.net/i/old.jpg" {
                    return (oldImg, 200, url)
                }
                if url.absoluteString == "https://img-eshop.cdn.nintendo.net/i/new.jpg" {
                    return (newImg, 200, url)
                }
                return (Data(), 404, url)
            }
        }

        let transport = RaceTransport(tid: titleID, oldImg: oldImg, newImg: newImg)
        let store = ArtworkStore(paths: paths, transport: transport)
        var invalidatedURLs: [URL] = []
        store.onCacheInvalidated = { urls in
            if let urls { invalidatedURLs.append(contentsOf: urls) }
        }

        // Launch slow background fetch (epoch 1) and wait until it is suspended mid-flight.
        store.ensureArtwork(for: [titleID])
        await transport.waitUntilOldPaused()

        // Launch fast manual refresh (epoch 2) and let it commit NEW_IMG first.
        _ = await store.refreshArtwork(for: titleID)
        let bannerURL = try XCTUnwrap(store.artwork(for: titleID).bannerURL)
        XCTAssertEqual(try Data(contentsOf: bannerURL), newImg)
        XCTAssertEqual(store.metadata(for: titleID)?.banner?.nsuID, "70010000000002")
        XCTAssertGreaterThanOrEqual(store.revision(for: titleID), 1)
        XCTAssertTrue(invalidatedURLs.contains(bannerURL))

        // Now release slow epoch-1 request; it MUST be dropped and never overwrite disk or metadata.
        await transport.releaseOld()
        await store.waitForAllFetches()
        XCTAssertEqual(try Data(contentsOf: bannerURL), newImg)
        XCTAssertEqual(store.metadata(for: titleID)?.banner?.nsuID, "70010000000002")
    }

    func testClearingCoverCachePreservesPinnedOnlineAndAutoRefetchesAutoGames() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }

        func makeBanner(r: UInt8) throws -> Data {
            var bytes = [UInt8](repeating: 0, count: 1280 * 720 * 4)
            for i in stride(from: 0, to: bytes.count, by: 4) {
                bytes[i] = r; bytes[i + 1] = 120; bytes[i + 2] = 180; bytes[i + 3] = 255
            }
            let ctx = try XCTUnwrap(CGContext(
                data: &bytes, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 1280 * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            let img = try XCTUnwrap(ctx.makeImage())
            let out = NSMutableData()
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, img, nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            return out as Data
        }

        let pinnedTID = "0100111111110000"
        let autoTID = "0100222222220000"
        let jpBytes = try makeBanner(r: 220)
        let autoBytes = try makeBanner(r: 40)

        actor SimpleTransport: ArtworkTransport {
            let autoTID: String
            let autoBytes: Data
            private(set) var urls: [URL] = []

            init(autoTID: String, autoBytes: Data) {
                self.autoTID = autoTID
                self.autoBytes = autoBytes
            }

            func fetch(url: URL, userAgent: String?, timeout: TimeInterval) async -> (data: Data, statusCode: Int, finalURL: URL)? {
                urls.append(url)
                if url.absoluteString == "https://ec.nintendo.com/apps/\(autoTID)/HK" {
                    let html = #"<meta property="og:image" content="https://img-eshop.cdn.nintendo.net/i/auto.jpg">"#
                    return (Data(html.utf8), 200, URL(string: "https://ec.nintendo.com/HK/zh/titles/70010000009999")!)
                }
                if url.absoluteString == "https://img-eshop.cdn.nintendo.net/i/auto.jpg" {
                    return (autoBytes, 200, url)
                }
                return (Data(), 404, url)
            }
        }

        let transport = SimpleTransport(autoTID: autoTID, autoBytes: autoBytes)
        let appStore = AppStore(paths: paths, repoRoot: paths.root, artworkTransport: transport)
        try paths.ensureBaseDirectories()

        let drops = paths.root.appendingPathComponent("drops", isDirectory: true)
        try FileManager.default.createDirectory(at: drops, withIntermediateDirectories: true)
        let pinnedNSP = drops.appendingPathComponent("Pinned [\(pinnedTID)].nsp")
        let autoNSP = drops.appendingPathComponent("Auto [\(autoTID)].nsp")
        try Data("PFS0".utf8).write(to: pinnedNSP)
        try Data("PFS0".utf8).write(to: autoNSP)

        var drafts = try await appStore.library.prepareImport([pinnedNSP, autoNSP])
        guard let pIdx = drafts.firstIndex(where: { $0.id == pinnedTID }) else {
            XCTFail("Expected pinned game draft"); return
        }
        drafts[pIdx].coverData = jpBytes
        drafts[pIdx].coverSelectionMode = .pinnedOnline
        drafts[pIdx].pinnedCoverSource = PinnedCoverSource(source: .nintendoStore, region: .jp, nsuID: "D700", label: "日版官方")
        drafts[pIdx].prefersLocalCover = true
        _ = try appStore.library.commit(drafts)

        // Seed cached files in library/covers for both games
        let pinnedCacheFile = paths.coversDirectory.appendingPathComponent("\(pinnedTID)-banner.jpg")
        let autoCacheFile = paths.coversDirectory.appendingPathComponent("\(autoTID)-banner.jpg")
        try autoBytes.write(to: pinnedCacheFile)
        try autoBytes.write(to: autoCacheFile)

        // Bootstrap: ONLY auto game should be queued; pinned game must not trigger automatic network matching.
        appStore.bootstrap(startDevicePolling: false, fetchArtwork: true)
        await appStore.artworkStore.waitForAllFetches()
        let reqsAfterBoot = await transport.urls
        XCTAssertFalse(reqsAfterBoot.contains { $0.absoluteString.contains(pinnedTID) })

        // Clean coverCache for pinned game -> personal-covers JP image MUST remain completely intact!
        let pinnedEntry = try XCTUnwrap(appStore.library.entries.first { $0.titleID == pinnedTID })
        let personalURL = try XCTUnwrap(appStore.library.coverURL(for: pinnedEntry))
        appStore.storageStore.loadGameSurvey(for: pinnedTID)
        appStore.storageStore.toggleSelection(.coverCache)
        _ = appStore.storageStore.freeSelectedParts(isExportBusy: false)
        await appStore.artworkStore.waitForAllFetches()
        XCTAssertFalse(FileManager.default.fileExists(atPath: pinnedCacheFile.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: personalURL.path))
        XCTAssertEqual(try Data(contentsOf: personalURL), jpBytes)

        // Clean coverCache for auto game -> cache clears, revision bumps, and auto-matching re-fetches!
        let revBefore = appStore.artworkStore.revision(for: autoTID)
        appStore.storageStore.loadGameSurvey(for: autoTID)
        appStore.storageStore.toggleSelection(.coverCache)
        _ = appStore.storageStore.freeSelectedParts(isExportBusy: false)
        await appStore.artworkStore.waitForAllFetches()
        XCTAssertGreaterThan(appStore.artworkStore.revision(for: autoTID), revBefore)
        XCTAssertTrue(FileManager.default.fileExists(atPath: autoCacheFile.path))
    }

    func testTitleDBBackgroundSyncRespectsSwitchEnrichesTitlesAndFillsMissingAutoCovers() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try paths.ensureBaseDirectories()

        func makeBanner(r: UInt8) throws -> Data {
            var bytes = [UInt8](repeating: 0, count: 1280 * 720 * 4)
            for i in stride(from: 0, to: bytes.count, by: 4) {
                bytes[i] = r; bytes[i + 1] = 90; bytes[i + 2] = 170; bytes[i + 3] = 255
            }
            let ctx = try XCTUnwrap(CGContext(
                data: &bytes, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 1280 * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            let img = try XCTUnwrap(ctx.makeImage())
            let out = NSMutableData()
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, img, nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            return out as Data
        }

        let rawIDTID = "0100000000010000"
        let customNamedTID = "0100F2C0115B6000"
        let bannerBytes = try makeBanner(r: 210)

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
          },
          "70010000063714": {
            "id": "0100F2C0115B6000",
            "name": "The Legend of Zelda™: Tears of the Kingdom",
            "bannerUrl": "https://img-eshop.cdn.nintendo.net/i/totk-us.jpg"
          }
        }
        """#

        actor MockTDBTransport: TitleDBTransport {
            let rawCN: String
            let rawUS: String
            private(set) var count = 0
            init(rawCN: String, rawUS: String) { self.rawCN = rawCN; self.rawUS = rawUS }
            func fetch(url: URL, etag: String?, timeout: TimeInterval) async -> TitleDBFetchResponse? {
                count += 1
                if url.lastPathComponent == "CN.zh.json" {
                    return TitleDBFetchResponse(statusCode: 200, data: Data(rawCN.utf8), etag: "cn1")
                }
                if url.lastPathComponent == "US.en.json" {
                    return TitleDBFetchResponse(statusCode: 200, data: Data(rawUS.utf8), etag: "us1")
                }
                return TitleDBFetchResponse(statusCode: 404, data: nil, etag: nil)
            }
        }

        actor MockArtTransport: ArtworkTransport {
            let bannerBytes: Data
            init(bannerBytes: Data) { self.bannerBytes = bannerBytes }
            func fetch(url: URL, userAgent: String?, timeout: TimeInterval) async -> (data: Data, statusCode: Int, finalURL: URL)? {
                if url.host == "img-eshop.cdn.nintendo.net" {
                    return (bannerBytes, 200, url)
                }
                return (Data(), 404, url)
            }
        }

        let tdbTransport = MockTDBTransport(rawCN: rawCN, rawUS: rawUS)
        let artTransport = MockArtTransport(bannerBytes: bannerBytes)
        let appStore = AppStore(
            paths: paths,
            repoRoot: paths.root,
            artworkTransport: artTransport,
            titleDBTransport: tdbTransport
        )

        // Seed two games: one with raw TitleID-only filename (`0100000000010000.nsp`), one with custom user title.
        let drops = paths.root.appendingPathComponent("drops", isDirectory: true)
        try FileManager.default.createDirectory(at: drops, withIntermediateDirectories: true)
        let rawPkg = drops.appendingPathComponent("\(rawIDTID).nsp")
        let customPkg = drops.appendingPathComponent("我的自定义王国 [\(customNamedTID)].nsp")
        try Data("PFS0".utf8).write(to: rawPkg)
        try Data("PFS0".utf8).write(to: customPkg)
        let drafts = try await appStore.library.prepareImport([rawPkg, customPkg])
        _ = try appStore.library.commit(drafts)

        // 1. With automaticMatching == false -> ZERO TitleDB requests!
        appStore.artworkStore.automaticMatching = false
        appStore.artworkStore.ensureTitleDBSynced()
        await appStore.artworkStore.waitForTitleDBSync()
        let offCount = await tdbTransport.count
        XCTAssertEqual(offCount, 0)

        // 2. Turn on automaticMatching & bootstrap -> syncs TitleDB, enriches raw TitleID + englishTitle,
        //    preserves user-edited title, and fetches verified HD banners!
        appStore.artworkStore.automaticMatching = true
        appStore.bootstrap(startDevicePolling: false, fetchArtwork: true)
        await appStore.artworkStore.waitForTitleDBSync()
        // Wait for triggered refresh tasks after TitleDB sync
        try? await Task.sleep(for: .milliseconds(120))
        await appStore.artworkStore.waitForAllFetches()

        let enrichedRaw = try XCTUnwrap(appStore.library.entries.first { $0.titleID == rawIDTID })
        XCTAssertEqual(enrichedRaw.title, "超级马力欧 奥德赛")
        XCTAssertEqual(enrichedRaw.englishTitle, "Super Mario Odyssey")

        let enrichedCustom = try XCTUnwrap(appStore.library.entries.first { $0.titleID == customNamedTID })
        XCTAssertEqual(enrichedCustom.title, "我的自定义王国", "Must never overwrite user-named game titles")
        XCTAssertEqual(enrichedCustom.englishTitle, "The Legend of Zelda: Tears of the Kingdom")

        // Verify English & pinyin search now find both games in LibraryStore!
        appStore.library.searchQuery = "Tears"
        XCTAssertEqual(appStore.library.filteredEntries.map(\.titleID), [customNamedTID])
        appStore.library.searchQuery = "aodesai"
        XCTAssertEqual(appStore.library.filteredEntries.map(\.titleID), [rawIDTID])

        // Verify missing banner was automatically filled from TitleDB!
        XCTAssertNotNil(appStore.artworkStore.artwork(for: rawIDTID).bannerURL)
        XCTAssertEqual(appStore.artworkStore.metadata(for: rawIDTID)?.banner?.source, .titleDB)
    }

    private func waitForFirstDownloads(_ probe: ArtworkProbe) async {
        let cutoff = ContinuousClock.now + .seconds(3)
        while await probe.requests.count < 3, ContinuousClock.now < cutoff {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}
