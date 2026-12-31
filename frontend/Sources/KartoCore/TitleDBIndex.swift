// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Foundation

/// Supported `blawar/titledb` (MIT) regional JSON files fetched on demand into Karto's local cache.
/// Empirically verified against live GitHub data:
/// - `TW.zh.json` and `HK.en.json` return HTTP 404 and are omitted.
/// - `CN.zh.json` (~82 KB gz), `HK.zh.json` (~17.8 MB gz), `US.en.json` (~27.6 MB gz), and `JP.ja.json`
///   provide 1920x1080 banners, 1024x1024 square icons (100% Nintendo CDN), and Chinese/English titles.
public enum TitleDBRegion: String, CaseIterable, Codable, Hashable, Sendable {
    case cn = "CN.zh"
    case hk = "HK.zh"
    case us = "US.en"
    case jp = "JP.ja"

    /// Sync smallest & highest-value Chinese/English databases first for fast initial utility.
    public static let defaultSyncOrder: [TitleDBRegion] = [.cn, .hk, .us, .jp]
    /// Artwork lookup priority when Nintendo direct store page lookup misses.
    public static let artworkPreferenceOrder: [TitleDBRegion] = [.hk, .cn, .us, .jp]
    /// Official display title priority (Simplified/Traditional Chinese first, then English/Japanese).
    public static let titlePreferenceOrder: [TitleDBRegion] = [.cn, .hk, .us, .jp]

    public var remoteFilename: String { "\(rawValue).json" }

    public var remoteURL: URL {
        URL(string: "https://raw.githubusercontent.com/blawar/titledb/master/\(remoteFilename)")!
    }

    public var artworkRegion: ArtworkRegion {
        switch self {
        case .cn: return .cn
        case .hk: return .hk
        case .us: return .us
        case .jp: return .jp
        }
    }

    public var isChineseRegion: Bool {
        self == .cn || self == .hk
    }

    public var displayName: String {
        artworkRegion.displayName
    }
}

/// Optional Nintendo Switch 2 Edition product variant stored alongside a shared `0100*` TitleID.
public struct TitleDBVariant: Codable, Equatable, Sendable {
    public let nsuID: String
    public let name: String
    public let bannerURL: String?
    public let iconURL: String?
    public let releaseDate: Int?

    public init(
        nsuID: String,
        name: String,
        bannerURL: String?,
        iconURL: String?,
        releaseDate: Int?
    ) {
        self.nsuID = nsuID
        self.name = name
        self.bannerURL = bannerURL
        self.iconURL = iconURL
        self.releaseDate = releaseDate
    }
}

/// Compact reverse-indexed per-TitleID record stored in `library/titledb/<region>-index.json`.
/// Strips multi-kilobyte descriptions/screenshots (~12x smaller than raw TitleDB JSON).
public struct TitleDBRecord: Codable, Equatable, Sendable {
    public let nsuID: String
    public let name: String
    public let bannerURL: String?
    public let iconURL: String?
    public let isDemo: Bool
    public let releaseDate: Int?
    public let switch2Variant: TitleDBVariant?

    public init(
        nsuID: String,
        name: String,
        bannerURL: String?,
        iconURL: String?,
        isDemo: Bool = false,
        releaseDate: Int? = nil,
        switch2Variant: TitleDBVariant? = nil
    ) {
        self.nsuID = nsuID
        self.name = name
        self.bannerURL = bannerURL
        self.iconURL = iconURL
        self.isDemo = isDemo
        self.releaseDate = releaseDate
        self.switch2Variant = switch2Variant
    }

    /// Resolves either the Switch 2 Edition variant (when requested & present) or the canonical base record.
    public func resolved(preferSwitch2: Bool) -> (nsuID: String, name: String, bannerURL: URL?, iconURL: URL?) {
        if preferSwitch2, let sw2 = switch2Variant {
            return (
                nsuID: sw2.nsuID,
                name: sw2.name,
                bannerURL: sw2.bannerURL.flatMap(URL.init(string:)) ?? bannerURL.flatMap(URL.init(string:)),
                iconURL: sw2.iconURL.flatMap(URL.init(string:)) ?? iconURL.flatMap(URL.init(string:))
            )
        }
        return (
            nsuID: nsuID,
            name: name,
            bannerURL: bannerURL.flatMap(URL.init(string:)),
            iconURL: iconURL.flatMap(URL.init(string:))
        )
    }
}

public struct TitleDBRegionSyncState: Codable, Equatable, Sendable {
    public static let freshTTL: TimeInterval = 7 * 24 * 3600

    public var etag: String?
    public var lastUpdatedAt: Date?
    public var lastAttemptAt: Date?
    public var recordCount: Int
    public var failureKind: ArtworkFailureKind?
    public var consecutiveFailures: Int
    public var nextRetryAt: Date?

    public init(
        etag: String? = nil,
        lastUpdatedAt: Date? = nil,
        lastAttemptAt: Date? = nil,
        recordCount: Int = 0,
        failureKind: ArtworkFailureKind? = nil,
        consecutiveFailures: Int = 0,
        nextRetryAt: Date? = nil
    ) {
        self.etag = etag
        self.lastUpdatedAt = lastUpdatedAt
        self.lastAttemptAt = lastAttemptAt
        self.recordCount = recordCount
        self.failureKind = failureKind
        self.consecutiveFailures = consecutiveFailures
        self.nextRetryAt = nextRetryAt
    }

    public func needsSync(at now: Date) -> Bool {
        guard let nextRetryAt else { return true }
        return now >= nextRetryAt
    }
}

public struct TitleDBManifest: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var regions: [String: TitleDBRegionSyncState]

    public init(
        schemaVersion: Int = TitleDBManifest.currentSchemaVersion,
        regions: [String: TitleDBRegionSyncState] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.regions = regions
    }
}

public struct TitleDBRegionalHit: Equatable, Sendable {
    public let region: TitleDBRegion
    public let titleID: String
    public let nsuID: String
    public let name: String
    public let bannerURL: URL?
    public let iconURL: URL?

    public init(
        region: TitleDBRegion,
        titleID: String,
        nsuID: String,
        name: String,
        bannerURL: URL?,
        iconURL: URL?
    ) {
        self.region = region
        self.titleID = titleID
        self.nsuID = nsuID
        self.name = name
        self.bannerURL = bannerURL
        self.iconURL = iconURL
    }
}

/// Aggregated O(1) lookup across all synced local TitleDB regional reverse indices.
public struct TitleDBLookupResult: Equatable, Sendable {
    public let matchedTitleID: String
    public let chineseTitle: String?
    public let englishTitle: String?
    public let preferredTitle: String?
    public let hits: [TitleDBRegionalHit]

    public init(
        matchedTitleID: String,
        chineseTitle: String?,
        englishTitle: String?,
        preferredTitle: String?,
        hits: [TitleDBRegionalHit]
    ) {
        self.matchedTitleID = matchedTitleID
        self.chineseTitle = chineseTitle
        self.englishTitle = englishTitle
        self.preferredTitle = preferredTitle
        self.hits = hits
    }
}

public struct TitleDBFetchResponse: Sendable {
    public let statusCode: Int
    public let data: Data?
    public let etag: String?

    public init(statusCode: Int, data: Data?, etag: String?) {
        self.statusCode = statusCode
        self.data = data
        self.etag = etag
    }
}

public protocol TitleDBTransport: Sendable {
    func fetch(url: URL, etag: String?, timeout: TimeInterval) async -> TitleDBFetchResponse?
}

public struct URLSessionTitleDBTransport: TitleDBTransport {
    public init() {}

    public func fetch(url: URL, etag: String?, timeout: TimeInterval) async -> TitleDBFetchResponse? {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.setValue("Karto/1.0", forHTTPHeaderField: "User-Agent")
        req.setValue("gzip, deflate", forHTTPHeaderField: "Accept-Encoding")
        if let etag, !etag.isEmpty {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { return nil }
            let respETag = http.value(forHTTPHeaderField: "ETag")
            if http.statusCode == 304 {
                return TitleDBFetchResponse(statusCode: 304, data: nil, etag: respETag ?? etag)
            }
            return TitleDBFetchResponse(statusCode: http.statusCode, data: data, etag: respETag)
        } catch {
            return nil
        }
    }
}

/// Offline no-op transport used when unit tests supply a mock `ArtworkTransport` without a TitleDB double.
public struct DisabledTitleDBTransport: TitleDBTransport {
    public init() {}
    public func fetch(url: URL, etag: String?, timeout: TimeInterval) async -> TitleDBFetchResponse? { nil }
}

// MARK: - Raw TitleDB Parsing & Deterministic Multi-NSUID Disambiguation

public enum TitleDBIndex {
    private struct RawEntry: Decodable {
        let id: String?
        let name: String?
        let bannerUrl: String?
        let iconUrl: String?
        let isDemo: Bool?
        let releaseDate: Int?
    }

    private struct Candidate {
        let nsuID: String
        let name: String
        let bannerURL: String?
        let iconURL: String?
        let isDemo: Bool
        let releaseDate: Int?
        let isSwitch2Edition: Bool
        let isBundleOrMembership: Bool
    }

    private static let switch2EditionMarkers: [String] = [
        "switch 2 edition",
        "switch™ 2 edition",
        "switch2 edition",
        "nintendo switch 2 エディション",
        "switch 2 版",
    ]

    private static let bundleMarkers: [String] = [
        " + ",
        "＋",
        "membership",
        "switch online",
        "bundle",
        "セット",
        "同梱",
        "无限版",
        "expansion pass",
        "コース追加パス",
        "エキスパンション",
        "deluxe pack",
        "season pass",
        "パッケージ版",
    ]

    /// Normalizes TitleDB titles for clean display & search (strips `™`/`®` and full-width spaces).
    public static func cleanTitle(_ raw: String) -> String {
        let stripped = raw
            .replacingOccurrences(of: "™", with: "")
            .replacingOccurrences(of: "®", with: "")
            .replacingOccurrences(of: "\u{3000}", with: " ")
        let components = stripped.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return components.joined(separator: " ")
    }

    /// Parses raw `blawar/titledb` `<REGION>.<lang>.json` (keyed by `nsuId`) into a compact
    /// `titleID -> TitleDBRecord` reverse index with deterministic one-TitleID-to-many-NSUID disambiguation.
    public static func buildReverseIndex(
        from rawData: Data,
        region: TitleDBRegion
    ) throws -> [String: TitleDBRecord] {
        let rawMap = try JSONDecoder().decode([String: RawEntry].self, from: rawData)
        var grouped: [String: [Candidate]] = [:]
        grouped.reserveCapacity(rawMap.count)

        for (nsuKey, entry) in rawMap {
            guard let rawID = entry.id,
                  let tid = try? BrandConfig.normalizeTitleID(rawID) else {
                continue
            }
            let cleanedName = entry.name.map(cleanTitle) ?? ""
            guard !cleanedName.isEmpty else { continue }

            let validBanner = validatedImageURLString(entry.bannerUrl)
            let validIcon = validatedImageURLString(entry.iconUrl)
            let lowerName = cleanedName.lowercased()
            let isSw2 = switch2EditionMarkers.contains { lowerName.contains($0) }
            let isBundle = bundleMarkers.contains { lowerName.contains($0) }

            let candidate = Candidate(
                nsuID: nsuKey,
                name: cleanedName,
                bannerURL: validBanner,
                iconURL: validIcon,
                isDemo: entry.isDemo ?? false,
                releaseDate: entry.releaseDate,
                isSwitch2Edition: isSw2,
                isBundleOrMembership: isBundle
            )
            grouped[tid, default: []].append(candidate)
        }

        var index: [String: TitleDBRecord] = [:]
        index.reserveCapacity(grouped.count)
        for (tid, candidates) in grouped {
            guard let primary = selectPrimaryCandidate(from: candidates) else { continue }
            let sw2Variant = selectSwitch2Variant(from: candidates, excludingNSUID: primary.nsuID)
            index[tid] = TitleDBRecord(
                nsuID: primary.nsuID,
                name: primary.name,
                bannerURL: primary.bannerURL,
                iconURL: primary.iconURL,
                isDemo: primary.isDemo,
                releaseDate: primary.releaseDate,
                switch2Variant: sw2Variant
            )
        }
        return index
    }

    private static func validatedImageURLString(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let url = URL(string: raw),
              ArtworkCache.isAllowedImageURL(url),
              !ArtworkCache.isGenericPlaceholderImageURL(url) else {
            return nil
        }
        return url.absoluteString
    }

    /// 5-rule deterministic disambiguation verified against real TitleDB collisions (BOTW, Splatoon 2, MK8D, Just Dance).
    private static func selectPrimaryCandidate(from candidates: [Candidate]) -> Candidate? {
        candidates.min { lhs, rhs in
            // 1. Non-demo beats demo.
            if lhs.isDemo != rhs.isDemo { return !lhs.isDemo }
            // 2. Canonical base game beats Switch 2 Edition overlay when sharing an `0100*` TitleID.
            if lhs.isSwitch2Edition != rhs.isSwitch2Edition { return !lhs.isSwitch2Edition }
            // 3. Standalone base game beats bundle / NSO membership / DLC set.
            if lhs.isBundleOrMembership != rhs.isBundleOrMembership { return !lhs.isBundleOrMembership }
            // 4. Asset completeness: banner+icon > banner only > icon only > none.
            let lAssets = (lhs.bannerURL != nil ? 2 : 0) + (lhs.iconURL != nil ? 1 : 0)
            let rAssets = (rhs.bannerURL != nil ? 2 : 0) + (rhs.iconURL != nil ? 1 : 0)
            if lAssets != rAssets { return lAssets > rAssets }
            // 5. Concrete earliest releaseDate, then shortest base title, then lowest nsuId.
            switch (lhs.releaseDate, rhs.releaseDate) {
            case let (ld?, rd?) where ld != rd:
                return ld < rd
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            default:
                break
            }
            if lhs.name.count != rhs.name.count { return lhs.name.count < rhs.name.count }
            return lhs.nsuID < rhs.nsuID
        }
    }

    private static func selectSwitch2Variant(
        from candidates: [Candidate],
        excludingNSUID: String
    ) -> TitleDBVariant? {
        let sw2List = candidates.filter { $0.isSwitch2Edition && !$0.isDemo && $0.nsuID != excludingNSUID }
        guard let best = sw2List.min(by: { lhs, rhs in
            if lhs.isBundleOrMembership != rhs.isBundleOrMembership { return !lhs.isBundleOrMembership }
            let lAssets = (lhs.bannerURL != nil ? 2 : 0) + (lhs.iconURL != nil ? 1 : 0)
            let rAssets = (rhs.bannerURL != nil ? 2 : 0) + (rhs.iconURL != nil ? 1 : 0)
            if lAssets != rAssets { return lAssets > rAssets }
            if lhs.name.count != rhs.name.count { return lhs.name.count < rhs.name.count }
            return lhs.nsuID < rhs.nsuID
        }) else {
            return nil
        }
        return TitleDBVariant(
            nsuID: best.nsuID,
            name: best.name,
            bannerURL: best.bannerURL,
            iconURL: best.iconURL,
            releaseDate: best.releaseDate
        )
    }
}

// MARK: - Thread-Safe Compact Reverse-Index Store & Incremental ETag Sync

/// Manages on-disk compacted reverse indices in `library/titledb/` with lazy O(1) in-memory lookup
/// and non-blocking incremental ETag (`If-None-Match` / `304`) background synchronization.
public final class TitleDBStore: @unchecked Sendable {
    public let paths: KartoPaths
    public let transport: any TitleDBTransport

    private let lock = NSLock()
    private var loadedByRegion: [TitleDBRegion: (mtime: Date, records: [String: TitleDBRecord])] = [:]

    public init(
        paths: KartoPaths = .resolved(),
        transport: any TitleDBTransport = URLSessionTitleDBTransport()
    ) {
        self.paths = paths
        self.transport = transport
    }

    public func indexFileURL(for region: TitleDBRegion) -> URL {
        paths.titleDBDirectory.appendingPathComponent("\(region.rawValue)-index.json", isDirectory: false)
    }

    public var manifestURL: URL {
        paths.titleDBDirectory.appendingPathComponent("manifest.json", isDirectory: false)
    }

    public func readManifest(fileManager: FileManager = .default) -> TitleDBManifest {
        guard fileManager.fileExists(atPath: manifestURL.path),
              let data = try? Data(contentsOf: manifestURL) else {
            return TitleDBManifest()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(TitleDBManifest.self, from: data)) ?? TitleDBManifest()
    }

    private func writeManifest(_ manifest: TitleDBManifest, fileManager: FileManager = .default) {
        do {
            try fileManager.createDirectory(at: paths.titleDBDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(manifest)
            try data.write(to: manifestURL, options: [.atomic])
        } catch {
            // Non-fatal: cache manifest persistence failure must never disrupt user flows.
        }
    }

    /// O(1) local lookup across all currently synced regional reverse indices (zero network I/O).
    public func lookup(
        titleIDs: [String],
        preferSwitch2: Bool = false
    ) -> TitleDBLookupResult? {
        let normalized = titleIDs.compactMap { try? BrandConfig.normalizeTitleID($0) }
        guard !normalized.isEmpty else { return nil }

        var hits: [TitleDBRegionalHit] = []
        var firstMatchedTID: String?

        for region in TitleDBRegion.titlePreferenceOrder {
            guard let map = records(for: region) else { continue }
            for tid in normalized {
                guard let record = map[tid] else { continue }
                let resolved = record.resolved(preferSwitch2: preferSwitch2)
                if firstMatchedTID == nil { firstMatchedTID = tid }
                hits.append(TitleDBRegionalHit(
                    region: region,
                    titleID: tid,
                    nsuID: resolved.nsuID,
                    name: resolved.name,
                    bannerURL: resolved.bannerURL,
                    iconURL: resolved.iconURL
                ))
                break
            }
        }

        guard let matchedTID = firstMatchedTID, !hits.isEmpty else { return nil }

        let chineseTitle = hits.first(where: { $0.region == .cn })?.name
            ?? hits.first(where: { $0.region == .hk })?.name
        let englishTitle = hits.first(where: { $0.region == .us })?.name
        let preferredTitle = chineseTitle ?? englishTitle ?? hits.first?.name

        return TitleDBLookupResult(
            matchedTitleID: matchedTID,
            chineseTitle: chineseTitle,
            englishTitle: englishTitle,
            preferredTitle: preferredTitle,
            hits: hits
        )
    }

    /// Returns whether any requested region is due for initial download or ETag refresh at `now`.
    public func needsSync(
        regions: [TitleDBRegion] = TitleDBRegion.defaultSyncOrder,
        now: Date = Date()
    ) -> Bool {
        let manifest = readManifest()
        let fm = FileManager.default
        return regions.contains { region in
            let fileMissing = !fm.fileExists(atPath: indexFileURL(for: region).path)
            let state = manifest.regions[region.rawValue]
            if fileMissing {
                return state?.needsSync(at: now) ?? true
            }
            return state?.needsSync(at: now) ?? true
        }
    }

    /// Synchronizes one region incrementally using `If-None-Match` (ETag).
    /// Preserves any existing compact index untouched if the download fails, times out, or returns invalid JSON.
    /// Returns `true` if the local compact index was created or updated with new data.
    @discardableResult
    public func syncRegion(
        _ region: TitleDBRegion,
        force: Bool = false,
        timeout: TimeInterval = 75,
        now: Date = Date()
    ) async -> Bool {
        let fm = FileManager.default
        var manifest = readManifest(fileManager: fm)
        var state = manifest.regions[region.rawValue] ?? TitleDBRegionSyncState()
        let indexExists = fm.fileExists(atPath: indexFileURL(for: region).path)

        if !force && indexExists && !state.needsSync(at: now) {
            return false
        }
        if !force && !indexExists && !state.needsSync(at: now) {
            return false
        }

        let sendETag = indexExists ? state.etag : nil
        guard let response = await transport.fetch(url: region.remoteURL, etag: sendETag, timeout: timeout) else {
            recordFailure(for: region, state: &state, manifest: &manifest, kind: .transientError, now: now)
            return false
        }

        guard !Task.isCancelled else { return false }

        if response.statusCode == 304 && indexExists {
            state.etag = response.etag ?? state.etag
            state.lastUpdatedAt = now
            state.lastAttemptAt = now
            state.failureKind = nil
            state.consecutiveFailures = 0
            state.nextRetryAt = now.addingTimeInterval(TitleDBRegionSyncState.freshTTL)
            manifest.regions[region.rawValue] = state
            writeManifest(manifest, fileManager: fm)
            return false
        }

        guard response.statusCode == 200,
              let rawData = response.data,
              !rawData.isEmpty else {
            let kind: ArtworkFailureKind = (response.statusCode == 404 || response.statusCode == 410)
                ? .notFound
                : .transientError
            recordFailure(for: region, state: &state, manifest: &manifest, kind: kind, now: now)
            return false
        }

        do {
            let compacted = try TitleDBIndex.buildReverseIndex(from: rawData, region: region)
            guard !compacted.isEmpty else {
                recordFailure(for: region, state: &state, manifest: &manifest, kind: .transientError, now: now)
                return false
            }
            guard !Task.isCancelled else { return false }

            try fm.createDirectory(at: paths.titleDBDirectory, withIntermediateDirectories: true)
            let dest = indexFileURL(for: region)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let compactData = try encoder.encode(compacted)
            try compactData.write(to: dest, options: [.atomic])

            let mtime = (try? dest.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? now
            lock.withLock {
                loadedByRegion[region] = (mtime: mtime, records: compacted)
            }

            state.etag = response.etag
            state.lastUpdatedAt = now
            state.lastAttemptAt = now
            state.recordCount = compacted.count
            state.failureKind = nil
            state.consecutiveFailures = 0
            state.nextRetryAt = now.addingTimeInterval(TitleDBRegionSyncState.freshTTL)
            manifest.regions[region.rawValue] = state
            writeManifest(manifest, fileManager: fm)
            return true
        } catch {
            recordFailure(for: region, state: &state, manifest: &manifest, kind: .transientError, now: now)
            return false
        }
    }

    /// Synchronizes all requested regions sequentially (smallest first) and returns regions updated with new data.
    @discardableResult
    public func syncAllIfNeeded(
        regions: [TitleDBRegion] = TitleDBRegion.defaultSyncOrder,
        force: Bool = false,
        timeout: TimeInterval = 75,
        now: Date = Date()
    ) async -> [TitleDBRegion] {
        var updated: [TitleDBRegion] = []
        for region in regions {
            guard !Task.isCancelled else { break }
            if await syncRegion(region, force: force, timeout: timeout, now: now) {
                updated.append(region)
            }
        }
        return updated
    }

    private func recordFailure(
        for region: TitleDBRegion,
        state: inout TitleDBRegionSyncState,
        manifest: inout TitleDBManifest,
        kind: ArtworkFailureKind,
        now: Date
    ) {
        let failures = kind == .transientError ? (state.consecutiveFailures + 1) : 0
        let backoff = ArtworkSlotMetadata.backoffInterval(for: kind, consecutiveFailures: failures)
        state.lastAttemptAt = now
        state.failureKind = kind
        state.consecutiveFailures = failures
        state.nextRetryAt = now.addingTimeInterval(backoff)
        manifest.regions[region.rawValue] = state
        writeManifest(manifest)
    }

    private func records(for region: TitleDBRegion) -> [String: TitleDBRecord]? {
        let url = indexFileURL(for: region)
        guard FileManager.default.fileExists(atPath: url.path) else {
            _ = lock.withLock { loadedByRegion.removeValue(forKey: region) }
            return nil
        }
        let diskMtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if let cached = lock.withLock({ loadedByRegion[region] }), cached.mtime == diskMtime {
            return cached.records
        }
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: TitleDBRecord].self, from: data) else {
            return nil
        }
        lock.withLock {
            loadedByRegion[region] = (mtime: diskMtime, records: decoded)
        }
        return decoded
    }
}
