// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Foundation

/// How a game's displayed cover was chosen, separating automatic matching from explicit user locks.
public enum CoverSelectionMode: String, Codable, Equatable, Sendable {
    /// Automatically matched online artwork (with local extracted icon as instant non-locking fallback).
    case auto
    /// Explicitly pinned by the user from regional/online candidates; persisted to `personal-covers/`.
    case pinnedOnline
    /// Explicitly chosen by the user from local disk or locked game icon; persisted to `personal-covers/`.
    case customLocal

    public var isUserLocked: Bool {
        self == .pinnedOnline || self == .customLocal
    }
}

/// Descriptive provenance for a user-pinned cover (shown in the cover editor without leaking internals).
public struct PinnedCoverSource: Codable, Equatable, Sendable {
    public let source: ArtworkSourceKind
    public let region: ArtworkRegion?
    public let nsuID: String?
    public let label: String

    public init(
        source: ArtworkSourceKind,
        region: ArtworkRegion? = nil,
        nsuID: String? = nil,
        label: String
    ) {
        self.source = source
        self.region = region
        self.nsuID = nsuID
        self.label = label
    }

    public var localizedLabel: String {
        switch source {
        case .nintendoStore, .titleDB:
            if let region {
                return L("\(region.displayName)官方", "\(region.displayName) Official")
            }
            return L("官方高清", "Official HD")
        case .nlib:
            return L("高清备用封面", "HD Fallback Banner")
        case .embedded, .seed, .sidecar:
            return L("游戏自带图标", "Embedded Icon")
        case .fallbackCrop:
            return L("横图裁切", "Banner Crop")
        case .legacy:
            return label
        }
    }
}

public enum ArtworkSlotKind: String, Codable, Equatable, Sendable {
    case banner
    case cover
}

public enum ArtworkSourceKind: String, Codable, Equatable, Sendable {
    case nintendoStore
    case titleDB
    case nlib
    case embedded
    case seed
    case sidecar
    case fallbackCrop
    case legacy
}

/// Ordered quality tier used to decide whether cached artwork is steady-state or eligible for background upgrade.
public enum ArtworkQualityTier: String, Codable, Equatable, Comparable, Sendable {
    case legacyUnverified
    case fallbackCrop
    case embedded
    case nlib
    case verifiedOfficialHD

    private var rank: Int {
        switch self {
        case .legacyUnverified: return 1
        case .fallbackCrop: return 2
        case .embedded: return 3
        case .nlib: return 4
        case .verifiedOfficialHD: return 5
        }
    }

    public static func < (lhs: ArtworkQualityTier, rhs: ArtworkQualityTier) -> Bool {
        lhs.rank < rhs.rank
    }
}

public enum ArtworkFailureKind: String, Codable, Equatable, Sendable {
    case notFound
    case transientError
}

public struct ArtworkPixelSize: Codable, Equatable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    public var displayText: String {
        "\(width) × \(height)"
    }
}

/// Per-slot (`banner` or `cover`) metadata persisted inside `library/covers/<TID>-meta.json`.
public struct ArtworkSlotMetadata: Codable, Equatable, Sendable {
    public static let notFoundRetryInterval: TimeInterval = 7 * 24 * 3600
    public static let transientRetrySchedule: [TimeInterval] = [15 * 60, 30 * 60, 60 * 60]

    public var source: ArtworkSourceKind?
    public var region: ArtworkRegion?
    public var nsuID: String?
    public var pixelSize: ArtworkPixelSize?
    public var qualityTier: ArtworkQualityTier
    public var fetchedAt: Date?
    public var lastAttemptAt: Date?
    public var failureKind: ArtworkFailureKind?
    public var consecutiveFailures: Int
    public var nextRetryAt: Date?

    public init(
        source: ArtworkSourceKind? = nil,
        region: ArtworkRegion? = nil,
        nsuID: String? = nil,
        pixelSize: ArtworkPixelSize? = nil,
        qualityTier: ArtworkQualityTier = .legacyUnverified,
        fetchedAt: Date? = nil,
        lastAttemptAt: Date? = nil,
        failureKind: ArtworkFailureKind? = nil,
        consecutiveFailures: Int = 0,
        nextRetryAt: Date? = nil
    ) {
        self.source = source
        self.region = region
        self.nsuID = nsuID
        self.pixelSize = pixelSize
        self.qualityTier = qualityTier
        self.fetchedAt = fetchedAt
        self.lastAttemptAt = lastAttemptAt
        self.failureKind = failureKind
        self.consecutiveFailures = consecutiveFailures
        self.nextRetryAt = nextRetryAt
    }

    public func canRetry(at now: Date) -> Bool {
        guard let nextRetryAt else { return true }
        return now >= nextRetryAt
    }

    public static func backoffInterval(for kind: ArtworkFailureKind, consecutiveFailures: Int) -> TimeInterval {
        switch kind {
        case .notFound:
            return notFoundRetryInterval
        case .transientError:
            let index = min(max(consecutiveFailures - 1, 0), transientRetrySchedule.count - 1)
            return transientRetrySchedule[index]
        }
    }

    public var humanLabel: String? {
        switch source {
        case .nintendoStore, .titleDB:
            if let region { return L("\(region.displayName)官方", "\(region.displayName) Official") }
            return L("官方高清", "Official HD")
        case .nlib:
            return L("高清备用图", "HD Fallback")
        case .embedded, .seed, .sidecar:
            return L("游戏自带图标", "Embedded Icon")
        case .fallbackCrop:
            return L("横图裁切", "Banner Crop")
        case .legacy, nil:
            return nil
        }
    }
}

/// Sidecar cache metadata file stored at `library/covers/<TID>-meta.json` so it cleans up cleanly
/// alongside cached images while staying completely isolated from `library/personal-covers/`.
public struct GameArtworkMetadata: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var titleID: String
    public var banner: ArtworkSlotMetadata?
    public var cover: ArtworkSlotMetadata?

    public init(
        schemaVersion: Int = GameArtworkMetadata.currentSchemaVersion,
        titleID: String,
        banner: ArtworkSlotMetadata? = nil,
        cover: ArtworkSlotMetadata? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.titleID = titleID
        self.banner = banner
        self.cover = cover
    }
}

/// Selectable cover version displayed in the editor's "选择其他封面" candidate picker.
public struct ArtworkCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let subtitle: String
    public let source: ArtworkSourceKind
    public let region: ArtworkRegion?
    public let nsuID: String?
    public let slot: ArtworkSlotKind
    public let pixelSize: ArtworkPixelSize
    public let imageData: Data
    public let remoteURL: URL?

    public init(
        id: String,
        label: String,
        subtitle: String? = nil,
        source: ArtworkSourceKind,
        region: ArtworkRegion? = nil,
        nsuID: String? = nil,
        slot: ArtworkSlotKind,
        pixelSize: ArtworkPixelSize,
        imageData: Data,
        remoteURL: URL? = nil
    ) {
        self.id = id
        self.label = label
        self.subtitle = subtitle ?? pixelSize.displayText
        self.source = source
        self.region = region
        self.nsuID = nsuID
        self.slot = slot
        self.pixelSize = pixelSize
        self.imageData = imageData
        self.remoteURL = remoteURL
    }

    public var selectionMode: CoverSelectionMode {
        switch source {
        case .embedded, .seed, .sidecar:
            return .customLocal
        case .nintendoStore, .titleDB, .nlib, .fallbackCrop, .legacy:
            return .pinnedOnline
        }
    }

    public var pinnedSource: PinnedCoverSource {
        PinnedCoverSource(source: source, region: region, nsuID: nsuID, label: label)
    }
}

/// Staged in-memory artwork fetch result. Never mutates disk until explicitly committed by `ArtworkCache.commitArtworkFetch`.
public struct ArtworkFetchDraft: Equatable, Sendable {
    public let titleID: String
    public let bannerData: Data?
    public let coverData: Data?
    public let metadata: GameArtworkMetadata
    public let didFindBanner: Bool
    public let didFindCover: Bool
    public let failureReason: String?

    public init(
        titleID: String,
        bannerData: Data?,
        coverData: Data?,
        metadata: GameArtworkMetadata,
        didFindBanner: Bool,
        didFindCover: Bool,
        failureReason: String?
    ) {
        self.titleID = titleID
        self.bannerData = bannerData
        self.coverData = coverData
        self.metadata = metadata
        self.didFindBanner = didFindBanner
        self.didFindCover = didFindCover
        self.failureReason = failureReason
    }

    public var hasImageUpdate: Bool {
        bannerData != nil || coverData != nil
    }

    /// True only when at least one genuinely fetched online asset was produced (excludes offline banner crops).
    public var hasOnlineImageUpdate: Bool {
        didFindBanner || (didFindCover && metadata.cover?.source != .fallbackCrop)
    }
}

public extension ArtworkRegion {
    var displayName: String {
        switch self {
        case .hk: return L("港版", "HK")
        case .us: return L("美版", "US")
        case .jp: return L("日版", "JP")
        case .gb: return L("欧版", "EU")
        case .cn: return L("国行", "CN")
        }
    }

    /// Order shown in the manual candidate picker (Chinese/Japanese first, then Western editions).
    static let candidatePickerOrder: [ArtworkRegion] = [.hk, .jp, .us, .gb]
}

// MARK: - ArtworkCache Metadata Persistence & Embedded Fallback

public extension ArtworkCache {
    func metadataURL(for titleID: String) -> URL? {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return nil }
        return paths.coversDirectory.appendingPathComponent("\(tid)-meta.json", isDirectory: false)
    }

    func embeddedCoverURL(for titleID: String) -> URL? {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return nil }
        return paths.coversDirectory.appendingPathComponent("\(tid)-embedded.jpg", isDirectory: false)
    }

    func readMetadata(for titleID: String, fileManager: FileManager = .default) -> GameArtworkMetadata? {
        guard let url = metadataURL(for: titleID),
              fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(GameArtworkMetadata.self, from: data)
    }

    @discardableResult
    func writeMetadata(_ metadata: GameArtworkMetadata, fileManager: FileManager = .default) -> URL? {
        guard let url = metadataURL(for: metadata.titleID) else { return nil }
        do {
            try fileManager.createDirectory(at: paths.coversDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(metadata)
            try data.write(to: url, options: [.atomic])
            return url
        } catch {
            return nil
        }
    }

    /// Saves an automatically extracted local icon/sidecar into `library/covers/<TID>-embedded.jpg`
    /// so it serves as instant offline fallback without occupying `library/personal-covers/`.
    @discardableResult
    func saveEmbeddedArtwork(_ data: Data, for titleID: String, fileManager: FileManager = .default) -> URL? {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID),
              let normalized = Self.normalizedJPEGData(data),
              let dest = embeddedCoverURL(for: tid) else {
            return nil
        }
        do {
            try fileManager.createDirectory(at: paths.coversDirectory, withIntermediateDirectories: true)
            try normalized.write(to: dest, options: [.atomic])
            return dest
        } catch {
            return nil
        }
    }
}
