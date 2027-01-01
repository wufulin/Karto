import KartoCore
import Combine
import Foundation

public enum LibraryFilterGroup: String, CaseIterable, Identifiable, Sendable {
    case all
    case favorites
    case macPlayable
    case androidBuilt

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return L("全部", "All")
        case .favorites: return L("收藏", "Favorites")
        case .macPlayable: return L("Mac 可玩", "Playable on Mac")
        case .androidBuilt: return L("已出 Android 包", "Android Built")
        }
    }
}

public struct DropImportOutcome: Equatable, Sendable {
    public let importedGames: [GroupedGameInput]
    public let importedProdKeysURL: URL?
    public let warnings: [String]

    public init(importedGames: [GroupedGameInput], importedProdKeysURL: URL? = nil, warnings: [String] = []) {
        self.importedGames = importedGames
        self.importedProdKeysURL = importedProdKeysURL
        self.warnings = warnings
    }
}

public struct GameCatalogEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String { titleID }
    public let titleID: String
    public var title: String
    public var englishTitle: String?
    public var switchGeneration: SwitchGeneration
    public var baseVersion: String?
    public var updateVersion: String?
    public var sourcePaths: [String]
    public var requiresProdKeys: Bool
    public var hasBase: Bool
    public var hasUpdate: Bool
    public var dlcCount: Int
    public var totalSizeBytes: UInt64
    public var containsCompressedContainer: Bool
    public var warnings: [GameImportWarning]
    public var exportedPlatforms: [PlatformTarget]
    public var macAppPath: String?
    public var windowsExePath: String?
    public var windowsEngine: String?
    public var androidApkPath: String?
    public var androidRomfsPath: String?
    public var iosFrameworkPath: String?
    public var androidCompat: AndroidCompatBadge
    public var addedAt: Date
    public var isFavorite = false
    public var coverID: UUID?
    public var coverFocus: Double = 0.5
    public var coverContain = false
    public var prefersLocalCover = false
    public var coverSelectionMode: CoverSelectionMode?
    public var pinnedCoverSource: PinnedCoverSource?
    /// Independent exported application icon (1:1 square), stored in `library/personal-app-icons/`
    /// and strictly decoupled from the 16:9 game library cover (`coverID`).
    public var appIconID: UUID?
    public var applicationID: String?
    public var programID: String?
    public var artworkTitleID: String?
    public var programIndex: Int?
    public var identityConfidence: GameIdentityConfidence?

    public init(
        titleID: String,
        title: String,
        englishTitle: String? = nil,
        switchGeneration: SwitchGeneration? = nil,
        baseVersion: String? = nil,
        updateVersion: String? = nil,
        sourcePaths: [String],
        requiresProdKeys: Bool,
        hasBase: Bool = true,
        hasUpdate: Bool,
        dlcCount: Int,
        totalSizeBytes: UInt64 = 0,
        containsCompressedContainer: Bool = false,
        warnings: [GameImportWarning] = [],
        exportedPlatforms: [PlatformTarget] = [],
        macAppPath: String? = nil,
        androidApkPath: String? = nil,
        androidRomfsPath: String? = nil,
        iosFrameworkPath: String? = nil,
        androidCompat: AndroidCompatBadge = .unverified,
        addedAt: Date = Date(),
        applicationID: String? = nil,
        programID: String? = nil,
        artworkTitleID: String? = nil,
        programIndex: Int? = nil,
        identityConfidence: GameIdentityConfidence? = nil
    ) {
        self.titleID = titleID
        self.title = title
        self.englishTitle = englishTitle
        self.switchGeneration = switchGeneration ?? (titleID.hasPrefix("0400") ? .switch2 : .switch1)
        self.baseVersion = baseVersion
        self.updateVersion = updateVersion
        self.sourcePaths = sourcePaths
        self.requiresProdKeys = requiresProdKeys
        self.hasBase = hasBase
        self.hasUpdate = hasUpdate
        self.dlcCount = dlcCount
        self.totalSizeBytes = totalSizeBytes
        self.containsCompressedContainer = containsCompressedContainer
        self.warnings = warnings
        self.exportedPlatforms = exportedPlatforms
        self.macAppPath = macAppPath
        self.androidApkPath = androidApkPath
        self.androidRomfsPath = androidRomfsPath
        self.iosFrameworkPath = iosFrameworkPath
        self.androidCompat = androidCompat
        self.addedAt = addedAt
        self.applicationID = applicationID
        self.programID = programID
        self.artworkTitleID = artworkTitleID
        self.programIndex = programIndex
        self.identityConfidence = identityConfidence
    }

    public var effectiveApplicationID: String { applicationID ?? titleID }
    public var effectiveProgramID: String { programID ?? titleID }
    public var effectiveArtworkTitleID: String { artworkTitleID ?? effectiveProgramID }

    /// Backward-compatible selection mode: pre-Stage-2 entries with `prefersLocalCover == true && coverID != nil`
    /// migrate to `.customLocal`; entries whose `coverID` came from automatic local extraction remain `.auto`.
    public var effectiveCoverSelectionMode: CoverSelectionMode {
        if let mode = coverSelectionMode {
            return mode
        }
        if prefersLocalCover && coverID != nil {
            return .customLocal
        }
        return .auto
    }

    /// Ordered deduplicated TitleID candidates used when querying artwork sources.
    public var artworkLookupTitleIDs: [String] {
        GameIdentity.artworkLookupCandidates(
            primary: effectiveArtworkTitleID,
            programID: effectiveProgramID,
            applicationID: effectiveApplicationID
        )
    }

    /// TitleID passed as `--title-id` to engine packers (`build_ipa_from_nsp.py` / `build_android_from_nsp.py`).
    public var exportTargetTitleID: String {
        if switchGeneration == .switch1 && effectiveApplicationID != effectiveProgramID {
            return effectiveApplicationID
        }
        return effectiveProgramID
    }

    public var hasMacBuild: Bool {
        exportedPlatforms.contains(.macOS)
    }

    public var hasAndroidBuild: Bool {
        exportedPlatforms.contains(.android)
    }

    public var hasIOSBuild: Bool {
        exportedPlatforms.contains(.iOS)
    }

    /// Per-platform compatibility badge resolved strictly from `design/profiles_index.json`.
    public func compatibilityBadge(
        for platform: PlatformTarget,
        catalog: CompatibilityCatalog = .shared
    ) -> PlatformCompatibilityBadge {
        catalog.badge(for: titleID, platform: platform)
    }

    public var macCompat: PlatformCompatibilityBadge {
        compatibilityBadge(for: .macOS)
    }

    public var androidPlatformCompat: PlatformCompatibilityBadge {
        compatibilityBadge(for: .android)
    }

    public var iosCompat: PlatformCompatibilityBadge {
        compatibilityBadge(for: .iOS)
    }

    public var windowsCompat: PlatformCompatibilityBadge {
        compatibilityBadge(for: .windowsX64)
    }

    public var isLargeGameOver2GiB: Bool {
        totalSizeBytes >= GameInputClassifier.externalRomfsThresholdBytes
    }

    public var displayVersion: String {
        updateVersion ?? baseVersion ?? "v0"
    }

    public var contentSummary: String {
        var parts: [String] = []
        if hasBase { parts.append(L("本体", "Base")) }
        if hasUpdate { parts.append(L("更新", "Update")) }
        if dlcCount > 0 { parts.append(L("\(dlcCount) 项 DLC", "\(dlcCount) DLC")) }
        return parts.isEmpty ? L("已导入", "Imported") : parts.joined(separator: " + ")
    }

    public var sourceDirectory: URL? {
        GameInputClassifier.resolvedSourceDirectory(from: sourcePaths)
    }

    // Backward-compatible decoder for P0 catalog.json entries
    enum CodingKeys: String, CodingKey {
        case titleID, title, englishTitle, switchGeneration, baseVersion, updateVersion
        case isFavorite, coverID, coverFocus, coverContain, prefersLocalCover, coverSelectionMode, pinnedCoverSource, appIconID
        case applicationID, programID, artworkTitleID, programIndex, identityConfidence
        case sourcePaths, requiresProdKeys, hasBase, hasUpdate, dlcCount
        case totalSizeBytes, containsCompressedContainer, warnings
        case exportedPlatforms, macAppPath, windowsExePath, windowsEngine, androidApkPath, androidRomfsPath, iosFrameworkPath, androidCompat, addedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let tid = try c.decode(String.self, forKey: .titleID)
        titleID = tid
        title = try c.decode(String.self, forKey: .title)
        englishTitle = try c.decodeIfPresent(String.self, forKey: .englishTitle)
        switchGeneration = try c.decodeIfPresent(SwitchGeneration.self, forKey: .switchGeneration)
            ?? (tid.hasPrefix("0400") ? .switch2 : .switch1)
        baseVersion = try c.decodeIfPresent(String.self, forKey: .baseVersion)
        updateVersion = try c.decodeIfPresent(String.self, forKey: .updateVersion)
        sourcePaths = try c.decode([String].self, forKey: .sourcePaths)
        requiresProdKeys = try c.decode(Bool.self, forKey: .requiresProdKeys)
        hasBase = try c.decodeIfPresent(Bool.self, forKey: .hasBase) ?? true
        hasUpdate = try c.decode(Bool.self, forKey: .hasUpdate)
        dlcCount = try c.decode(Int.self, forKey: .dlcCount)
        totalSizeBytes = try c.decodeIfPresent(UInt64.self, forKey: .totalSizeBytes) ?? 0
        containsCompressedContainer = try c.decodeIfPresent(Bool.self, forKey: .containsCompressedContainer) ?? false
        warnings = try c.decodeIfPresent([GameImportWarning].self, forKey: .warnings) ?? []
        exportedPlatforms = try c.decodeIfPresent([PlatformTarget].self, forKey: .exportedPlatforms) ?? []
        macAppPath = try c.decodeIfPresent(String.self, forKey: .macAppPath)
        windowsExePath = try c.decodeIfPresent(String.self, forKey: .windowsExePath)
        windowsEngine = try c.decodeIfPresent(String.self, forKey: .windowsEngine)
        androidApkPath = try c.decodeIfPresent(String.self, forKey: .androidApkPath)
        androidRomfsPath = try c.decodeIfPresent(String.self, forKey: .androidRomfsPath)
        iosFrameworkPath = try c.decodeIfPresent(String.self, forKey: .iosFrameworkPath)
        androidCompat = try c.decodeIfPresent(AndroidCompatBadge.self, forKey: .androidCompat) ?? .unverified
        addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        coverID = try c.decodeIfPresent(UUID.self, forKey: .coverID)
        coverFocus = min(1, max(0, try c.decodeIfPresent(Double.self, forKey: .coverFocus) ?? 0.5))
        coverContain = try c.decodeIfPresent(Bool.self, forKey: .coverContain) ?? false
        prefersLocalCover = try c.decodeIfPresent(Bool.self, forKey: .prefersLocalCover) ?? false
        coverSelectionMode = try c.decodeIfPresent(CoverSelectionMode.self, forKey: .coverSelectionMode)
        pinnedCoverSource = try c.decodeIfPresent(PinnedCoverSource.self, forKey: .pinnedCoverSource)
        appIconID = try c.decodeIfPresent(UUID.self, forKey: .appIconID)
        applicationID = try c.decodeIfPresent(String.self, forKey: .applicationID)
        programID = try c.decodeIfPresent(String.self, forKey: .programID)
        artworkTitleID = try c.decodeIfPresent(String.self, forKey: .artworkTitleID)
        programIndex = try c.decodeIfPresent(Int.self, forKey: .programIndex)
        identityConfidence = try c.decodeIfPresent(GameIdentityConfidence.self, forKey: .identityConfidence)
    }
}

/// Manages Karto's persistent game library (`library/catalog.json`), TitleID grouping,
/// full-pinyin search, and built-artifact discovery.
@MainActor
public final class LibraryStore: ObservableObject {
    @Published public private(set) var entries: [GameCatalogEntry] = []
    @Published public var searchQuery: String = ""
    @Published public var filterGroup: LibraryFilterGroup = .all
    @Published public private(set) var lastError: String?

    public let paths: KartoPaths
    private let fileManager: FileManager
    private var catalogUnreadable = false

    public init(paths: KartoPaths, fileManager: FileManager = .default) {
        self.paths = paths
        self.fileManager = fileManager
    }

    public func count(for group: LibraryFilterGroup) -> Int {
        switch group {
        case .all: return entries.count
        case .favorites: return entries.filter(\.isFavorite).count
        case .macPlayable: return entries.filter(\.hasMacBuild).count
        case .androidBuilt: return entries.filter(\.hasAndroidBuild).count
        }
    }

    public var filteredEntries: [GameCatalogEntry] {
        entries.filter { entry in
            switch filterGroup {
            case .all: break
            case .favorites:
                if !entry.isFavorite { return false }
            case .macPlayable:
                if !entry.hasMacBuild { return false }
            case .androidBuilt:
                if !entry.hasAndroidBuild { return false }
            }
            return PinyinSearch.matches(
                query: searchQuery,
                title: entry.title,
                englishTitle: entry.englishTitle,
                titleID: entry.titleID
            )
        }
    }

    public func load(engineRoot: URL? = nil) {
        guard fileManager.fileExists(atPath: paths.catalogFile.path) else {
            entries = []
            catalogUnreadable = false
            lastError = nil
            return
        }
        do {
            let data = try Data(contentsOf: paths.catalogFile)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let saved = try decoder.decode([GameCatalogEntry].self, from: data)
            guard Set(saved.map(\.id)).count == saved.count else { throw LibraryEditError.unreadable }
            entries = saved
            catalogUnreadable = false
            lastError = nil
            refreshCompatibilityAndArtifacts(engineRoot: engineRoot)
        } catch {
            catalogUnreadable = true
            lastError = L("无法读取游戏库索引：\(error.localizedDescription)", "Could not read library catalog: \(error.localizedDescription)")
        }
    }

    public func save() throws {
        try writeCatalog(entries)
    }

    private func writeCatalog(_ candidate: [GameCatalogEntry]) throws {
        guard !catalogUnreadable else { throw LibraryEditError.unreadable }
        try fileManager.createDirectory(at: paths.libraryDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(candidate).write(to: paths.catalogFile, options: [.atomic])
    }

    private var personalCovers: URL {
        paths.libraryDirectory.appendingPathComponent("personal-covers", isDirectory: true)
    }

    private var personalAppIcons: URL {
        paths.libraryDirectory.appendingPathComponent("personal-app-icons", isDirectory: true)
    }

    private func coverFile(_ id: UUID) -> URL {
        personalCovers.appendingPathComponent(id.uuidString + ".jpg", isDirectory: false)
    }

    private func appIconFile(_ id: UUID) -> URL {
        personalAppIcons.appendingPathComponent(id.uuidString + ".jpg", isDirectory: false)
    }

    public func coverURL(for entry: GameCatalogEntry) -> URL? {
        guard let id = entry.coverID else { return nil }
        let file = coverFile(id)
        return fileManager.fileExists(atPath: file.path) ? file : nil
    }

    /// Returns the user's explicit custom exported application icon (`library/personal-app-icons/<UUID>.jpg`),
    /// independent of the game's library cover (`coverURL`).
    public func customAppIconURL(for entry: GameCatalogEntry) -> URL? {
        guard let id = entry.appIconID else { return nil }
        let file = appIconFile(id)
        return fileManager.fileExists(atPath: file.path) ? file : nil
    }

    /// Persists an explicit custom exported application icon for `titleID` (normalized square JPEG)
    /// without altering the game's library cover or `coverSelectionMode`.
    @discardableResult
    public func setCustomAppIcon(for titleID: String, imageData: Data) throws -> URL {
        guard let index = entries.firstIndex(where: { $0.id == titleID }) else { throw LibraryEditError.changed }
        guard let normalized = ArtworkCache.normalizedJPEGData(imageData) else {
            throw LibraryEditError.invalidAppIcon
        }
        try fileManager.createDirectory(at: personalAppIcons, withIntermediateDirectories: true)
        let id = UUID()
        let dest = appIconFile(id)
        try normalized.write(to: dest, options: [.atomic])
        var candidate = entries
        candidate[index].appIconID = id
        do {
            try replaceEntries(candidate)
            return dest
        } catch {
            try? fileManager.removeItem(at: dest)
            throw error
        }
    }

    /// Clears the explicit custom application icon so exports fall back to the game's native icon.
    public func clearCustomAppIcon(for titleID: String) throws {
        guard let index = entries.firstIndex(where: { $0.id == titleID }) else { throw LibraryEditError.changed }
        var candidate = entries
        candidate[index].appIconID = nil
        try replaceEntries(candidate)
    }

    public func draft(for entry: GameCatalogEntry, titleDB: TitleDBStore? = nil) -> GameDraft {
        let store = titleDB ?? TitleDBStore(paths: paths, transport: DisabledTitleDBTransport())
        let lookup = store.lookup(
            titleIDs: entry.artworkLookupTitleIDs,
            preferSwitch2: entry.switchGeneration == .switch2
        )
        return GameDraft(entry: entry, storedCover: coverURL(for: entry), titleDBLookup: lookup)
    }

    /// Folder walks, optional `nx_extract --contents` inspection, and metadata reads must not block typing or cancelling.
    private nonisolated static func scan(
        _ urls: [URL],
        inspector: (any SwitchPackageInspecting)?
    ) async throws -> [(GroupedGameInput, GameImportMetadata)] {
        var inspection: PackageInspectionResult?
        if let inspector {
            let sw1URLs = GameInputClassifier.collectSwitch1PackageURLs(urls, skipEmptyPackages: true)
            try Task.checkCancellation()
            if !sw1URLs.isEmpty {
                inspection = await inspector.inspect(packageURLs: sw1URLs)
            }
        }
        try Task.checkCancellation()
        let groups = GameInputClassifier.groupDroppedURLs(
            urls,
            packageInspection: inspection,
            skipEmptyPackages: true
        )
        try Task.checkCancellation()
        guard !groups.isEmpty else { throw LibraryEditError.noGames }
        return try groups.map { group in
            try Task.checkCancellation()
            return (group, GameImportMetadata(for: group))
        }
    }

    /// No files are written until the user confirms. An empty result means all sources are already indexed.
    public func prepareImport(
        _ urls: [URL],
        engineRoot: URL? = nil,
        inspector: (any SwitchPackageInspecting)? = nil,
        titleDB: TitleDBStore? = nil
    ) async throws -> [GameDraft] {
        guard !catalogUnreadable else { throw LibraryEditError.unreadable }
        let effectiveInspector: (any SwitchPackageInspecting)? = inspector
            ?? engineRoot.map { NxExtractPackageInspector(paths: paths, engineRoot: $0) }
        let results = try await Self.scan(urls, inspector: effectiveInspector)
        try Task.checkCancellation()
        let catalog = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        let lookupStore = titleDB ?? TitleDBStore(paths: paths, transport: DisabledTitleDBTransport())
        return results.compactMap { group, metadata in
            let existing = catalog[group.baseTitleID]
            if let existing, Set(existing.sourcePaths).isSuperset(of: group.items.map(\.url.path)) {
                return nil
            }
            let lookupIDs = existing?.artworkLookupTitleIDs ?? group.identity.artworkLookupTitleIDs
            let preferSw2 = (existing?.switchGeneration ?? group.generation) == .switch2
            let titleDBHit = lookupStore.lookup(titleIDs: lookupIDs, preferSwitch2: preferSw2)
            return GameDraft(
                group: group,
                existing: existing,
                storedCover: existing.flatMap(coverURL(for:)),
                suggestions: metadata,
                titleDBLookup: titleDBHit
            )
        }
    }

    /// Quietly enriches missing `englishTitle` (for pinyin/English search) and raw TitleID-only placeholder
    /// titles from already-synced local TitleDB reverse indices without ever overwriting user-edited names.
    @discardableResult
    public func enrichMetadataFromTitleDB(_ titleDB: TitleDBStore) -> Int {
        guard !catalogUnreadable, !entries.isEmpty else { return 0 }
        var updatedCount = 0
        var candidate = entries
        for idx in candidate.indices {
            let entry = candidate[idx]
            guard let hit = titleDB.lookup(
                titleIDs: entry.artworkLookupTitleIDs,
                preferSwitch2: entry.switchGeneration == .switch2
            ) else { continue }
            var changed = false
            if (entry.englishTitle?.isEmpty ?? true), let en = hit.englishTitle, !en.isEmpty {
                candidate[idx].englishTitle = en
                changed = true
            }
            if entry.title.caseInsensitiveCompare(entry.titleID) == .orderedSame,
               let preferred = hit.preferredTitle, !preferred.isEmpty {
                candidate[idx].title = preferred
                changed = true
            }
            if changed { updatedCount += 1 }
        }
        guard updatedCount > 0 else { return 0 }
        do {
            try writeCatalog(candidate)
            entries = candidate
            return updatedCount
        } catch {
            return 0
        }
    }

    /// Publish the new index only after all images have unique, immutable files on disk.
    /// Removal of obsolete files is deliberately deferred until the index replacement succeeds.
    @discardableResult
    public func commit(_ drafts: [GameDraft], engineRoot: URL? = nil) throws -> [GameCatalogEntry] {
        guard !drafts.isEmpty else { return [] }
        guard Set(drafts.map(\.id)).count == drafts.count else { throw LibraryEditError.changed }
        var candidate = entries
        let indices = Dictionary(uniqueKeysWithValues: entries.indices.map { (entries[$0].id, $0) })
        var saved: [GameCatalogEntry] = []
        var staged: [URL] = []
        var embeddedToPersist: [(titleID: String, data: Data)] = []
        do {
            for draft in drafts {
                let index = indices[draft.id]
                var entry = try draft.applying(to: index.map { entries[$0] }, engineRoot: engineRoot)
                if !draft.clearPersonalCover, let data = draft.coverData {
                    if staged.isEmpty {
                        try fileManager.createDirectory(at: personalCovers, withIntermediateDirectories: true)
                    }
                    let id = UUID()
                    let file = coverFile(id)
                    try data.write(to: file, options: [.atomic])
                    staged.append(file)
                    entry.coverID = id
                }
                if let embedded = draft.extractedFallbackCoverData {
                    embeddedToPersist.append((titleID: entry.titleID, data: embedded))
                }
                if let index {
                    candidate[index] = entry
                } else {
                    candidate.append(entry)
                }
                saved.append(entry)
            }
            try replaceEntries(candidate)
        } catch {
            for file in staged { try? fileManager.removeItem(at: file) }
            throw error
        }
        if !embeddedToPersist.isEmpty {
            let artworkCache = ArtworkCache(paths: paths)
            for item in embeddedToPersist {
                artworkCache.saveEmbeddedArtwork(item.data, for: item.titleID, fileManager: fileManager)
            }
        }
        return saved
    }

    private func replaceEntries(_ candidate: [GameCatalogEntry]) throws {
        try writeCatalog(candidate)
        let obsoleteCovers = Set(entries.compactMap(\.coverID)).subtracting(candidate.compactMap(\.coverID))
        let obsoleteAppIcons = Set(entries.compactMap(\.appIconID)).subtracting(candidate.compactMap(\.appIconID))
        entries = candidate
        lastError = nil
        for id in obsoleteCovers {
            do { try fileManager.removeItem(at: coverFile(id)) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { continue }
            catch { lastError = L("游戏库已保存，但旧封面清理失败：\(error.localizedDescription)", "Library saved, but old cover cleanup failed: \(error.localizedDescription)") }
        }
        for id in obsoleteAppIcons {
            do { try fileManager.removeItem(at: appIconFile(id)) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { continue }
            catch { lastError = L("游戏库已保存，但旧应用图标清理失败：\(error.localizedDescription)", "Library saved, but old app icon cleanup failed: \(error.localizedDescription)") }
        }
    }

    public func toggleFavorite(titleID: String) throws {
        guard let index = entries.firstIndex(where: { $0.id == titleID }) else { throw LibraryEditError.changed }
        var candidate = entries
        candidate[index].isFavorite.toggle()
        try replaceEntries(candidate)
    }

    public func removeGame(titleID: String) throws {
        try replaceEntries(entries.filter { $0.id != titleID })
    }

    @discardableResult
    public func importDroppedURLs(_ urls: [URL], engineRoot: URL? = nil) -> [GroupedGameInput] {
        let gameURLs = urls.filter { $0.lastPathComponent.lowercased() != "prod.keys" }
        let groups = GameInputClassifier.groupDroppedURLs(gameURLs, fileManager: fileManager)
        let drafts = groups.map { group in
            let existing = entries.first { $0.id == group.baseTitleID }
            return GameDraft(group: group, existing: existing, storedCover: existing.flatMap(coverURL(for:)))
        }
        do {
            try commit(drafts, engineRoot: engineRoot)
            return groups
        } catch {
            lastError = L("保存游戏库失败：\(error.localizedDescription)", "Failed to save library: \(error.localizedDescription)")
            return []
        }
    }

    public func recordExportedArtifacts(titleID: String, artifacts: ExportPlatformArtifacts) {
        guard let idx = entries.firstIndex(where: { $0.titleID == titleID }) else { return }
        if !entries[idx].exportedPlatforms.contains(artifacts.platform) {
            entries[idx].exportedPlatforms.append(artifacts.platform)
        }
        switch artifacts.platform {
        case .macOS:
            if let url = artifacts.macAppURL {
                entries[idx].macAppPath = url.path
            }
        case .android:
            if let apk = artifacts.androidAPKURL {
                entries[idx].androidApkPath = apk.path
            }
            if let romfs = artifacts.androidRomfsURL {
                entries[idx].androidRomfsPath = romfs.path
            }
        case .iOS:
            if let fw = artifacts.iosFrameworkURL {
                entries[idx].iosFrameworkPath = fw.path
            }
        case .windowsX64:
            break
        }
        try? save()
    }

    /// A catalog change must not rescan or forget artifacts on disconnected volumes.
    func refreshRuntimeCompatibility() {
        entries = entries.map { entry in
            var refreshed = entry
            refreshed.androidCompat = AndroidCompatBadge(from: entry.androidPlatformCompat)
            return refreshed
        }
    }

    public func refreshCompatibilityAndArtifacts(engineRoot: URL?) {
        var changed = false
        for idx in entries.indices {
            let tid = entries[idx].titleID
            let compat = EngineCatalog.androidCompatStatus(for: tid, engineRoot: engineRoot)
            if entries[idx].androidCompat != compat {
                entries[idx].androidCompat = compat
                changed = true
            }
            if let macPath = entries[idx].macAppPath, !fileManager.fileExists(atPath: macPath) {
                entries[idx].macAppPath = nil
                entries[idx].exportedPlatforms.removeAll { $0 == .macOS }
                changed = true
            }
            if let androidDir = try? paths.androidExportDirectory(for: tid),
               let contents = try? fileManager.contentsOfDirectory(at: androidDir, includingPropertiesForKeys: nil),
               let apk = contents.first(where: { $0.pathExtension.lowercased() == "apk" }) {
                let romfsPath = contents.first(where: { $0.pathExtension.lowercased() == "romfs" })?.path
                if entries[idx].androidApkPath != apk.path
                    || entries[idx].androidRomfsPath != romfsPath
                    || !entries[idx].exportedPlatforms.contains(.android) {
                    entries[idx].androidApkPath = apk.path
                    entries[idx].androidRomfsPath = romfsPath
                    if !entries[idx].exportedPlatforms.contains(.android) {
                        entries[idx].exportedPlatforms.append(.android)
                    }
                    changed = true
                }
            } else if entries[idx].androidApkPath != nil || entries[idx].exportedPlatforms.contains(.android) {
                entries[idx].androidApkPath = nil
                entries[idx].androidRomfsPath = nil
                entries[idx].exportedPlatforms.removeAll { $0 == .android }
                changed = true
            }
            let iosFw = paths.iosShellFrameworksDirectory
                .appendingPathComponent("DmGame\(tid).framework", isDirectory: true)
            if fileManager.fileExists(atPath: iosFw.appendingPathComponent("game.manifest.json").path) {
                if entries[idx].iosFrameworkPath != iosFw.path || !entries[idx].exportedPlatforms.contains(.iOS) {
                    entries[idx].iosFrameworkPath = iosFw.path
                    if !entries[idx].exportedPlatforms.contains(.iOS) {
                        entries[idx].exportedPlatforms.append(.iOS)
                    }
                    changed = true
                }
            } else if entries[idx].iosFrameworkPath != nil || entries[idx].exportedPlatforms.contains(.iOS) {
                entries[idx].iosFrameworkPath = nil
                entries[idx].exportedPlatforms.removeAll { $0 == .iOS }
                changed = true
            }
        }
        if changed {
            try? save()
        }
    }

    public func remove(titleID: String) {
        do { try removeGame(titleID: titleID) }
        catch { lastError = L("移出游戏失败：\(error.localizedDescription)", "Failed to remove game: \(error.localizedDescription)") }
    }
}
