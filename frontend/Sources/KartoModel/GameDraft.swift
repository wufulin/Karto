// SPDX-License-Identifier: MIT
import Foundation
import KartoCore

/// Uncommitted user choices. The launcher validates and re-encodes image suggestions before setting coverData.
public struct GameDraft: Identifiable, Sendable {
    public let id: String
    public let sourcePaths: [String]
    public let isExisting: Bool
    public let hasStoredCover: Bool
    public let coverURL: URL?
    public let applicationID: String
    public let programID: String
    public let artworkTitleID: String
    public let programIndex: Int?
    public let identityConfidence: GameIdentityConfidence
    public let identityConflictDetail: String?
    public let requiresProdKeys: Bool
    public var englishTitle: String?
    /// Optional official localized title from the local TitleDB reverse index (offered as a 1-click suggestion).
    public var suggestedOfficialTitle: String?
    public var embeddedIcon: Data?
    /// Normalized JPEG automatically extracted from `.nup` / dump / sidecar. Stored in `library/covers/<TID>-embedded.jpg`
    /// rather than `library/personal-covers/`, so it never masquerades as a user-locked cover.
    public var extractedFallbackCoverData: Data?
    public var title: String
    /// Normalized JPEG explicitly chosen by the user (`pinnedOnline` or `customLocal`), persisted to `personal-covers/`.
    public var coverData: Data?
    public var coverSelectionMode: CoverSelectionMode
    public var pinnedCoverSource: PinnedCoverSource?
    public var clearPersonalCover: Bool = false
    /// Staged in-memory result from clicking "重新匹配" in the editor; only written to disk when saved.
    public var stagedRematch: ArtworkFetchDraft?
    public var coverFocus: Double
    public var coverContain: Bool
    public var prefersLocalCover: Bool

    let group: GroupedGameInput?

    public var artworkLookupTitleIDs: [String] {
        GameIdentity.artworkLookupCandidates(
            primary: artworkTitleID,
            programID: programID,
            applicationID: applicationID
        )
    }

    init(entry: GameCatalogEntry, storedCover: URL?, titleDBLookup: TitleDBLookupResult? = nil) {
        id = entry.titleID
        title = entry.title
        englishTitle = entry.englishTitle ?? titleDBLookup?.englishTitle
        suggestedOfficialTitle = titleDBLookup?.chineseTitle ?? titleDBLookup?.preferredTitle
        sourcePaths = entry.sourcePaths
        isExisting = true
        hasStoredCover = storedCover != nil
        coverURL = storedCover
        applicationID = entry.effectiveApplicationID
        programID = entry.effectiveProgramID
        artworkTitleID = entry.effectiveArtworkTitleID
        programIndex = entry.programIndex
        identityConfidence = entry.identityConfidence ?? .inferredFromFilename
        identityConflictDetail = entry.warnings.first(where: { $0.kind == .identityConflict })?.localizedMessage
        requiresProdKeys = entry.requiresProdKeys
        let mode = entry.effectiveCoverSelectionMode
        coverSelectionMode = mode
        pinnedCoverSource = entry.pinnedCoverSource
        coverFocus = entry.coverFocus
        coverContain = entry.coverContain
        prefersLocalCover = mode.isUserLocked
        group = nil
    }

    init(
        group: GroupedGameInput,
        existing: GameCatalogEntry?,
        storedCover: URL?,
        suggestions: GameImportMetadata? = nil,
        titleDBLookup: TitleDBLookupResult? = nil
    ) {
        id = existing?.titleID ?? group.baseTitleID
        if let existing {
            title = existing.title
        } else if let metaTitle = suggestions?.title, !metaTitle.isEmpty {
            title = metaTitle
        } else if (!GameInputClassifier.hasExplicitFileTitle(in: group)
                   || group.displayName.caseInsensitiveCompare(group.baseTitleID) == .orderedSame),
                  let official = titleDBLookup?.preferredTitle, !official.isEmpty {
            title = official
        } else {
            title = group.displayName
        }
        englishTitle = existing?.englishTitle ?? suggestions?.englishTitle ?? titleDBLookup?.englishTitle
        suggestedOfficialTitle = titleDBLookup?.chineseTitle ?? titleDBLookup?.preferredTitle
        var seenPaths = Set<String>()
        sourcePaths = group.items.map(\.url.path).filter { seenPaths.insert($0).inserted }
        isExisting = existing != nil
        hasStoredCover = storedCover != nil
        coverURL = storedCover ?? suggestions?.coverURL
        applicationID = existing?.applicationID ?? group.applicationID
        programID = existing?.programID ?? group.programID
        artworkTitleID = existing?.artworkTitleID ?? group.artworkTitleID
        programIndex = existing?.programIndex ?? group.programIndex
        identityConfidence = group.identityConfidence
        identityConflictDetail = group.identityConflictDetail
        requiresProdKeys = group.requiresProdKeys
        embeddedIcon = storedCover == nil ? suggestions?.embeddedIcon : nil
        let mode = existing?.effectiveCoverSelectionMode ?? .auto
        coverSelectionMode = mode
        pinnedCoverSource = existing?.pinnedCoverSource
        coverFocus = existing?.coverFocus ?? 0.5
        coverContain = existing?.coverContain ?? false
        prefersLocalCover = mode.isUserLocked
        self.group = group
    }

    func applying(to existing: GameCatalogEntry?, engineRoot: URL?) throws -> GameCatalogEntry {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LibraryEditError.emptyTitle }
        guard isExisting == (existing != nil) else { throw LibraryEditError.changed }
        var entry: GameCatalogEntry
        if let existing {
            entry = existing
            if let group { entry.merge(group) }
        } else if let group {
            entry = GameCatalogEntry(
                titleID: id,
                title: name,
                englishTitle: englishTitle,
                switchGeneration: group.generation,
                baseVersion: group.baseVersion,
                updateVersion: group.latestUpdateVersion,
                sourcePaths: sourcePaths.sorted(),
                requiresProdKeys: group.requiresProdKeys,
                hasBase: group.hasBase,
                hasUpdate: group.hasUpdate,
                dlcCount: group.dlcCount,
                totalSizeBytes: group.totalSizeBytes,
                containsCompressedContainer: group.containsCompressedNSZOrXCZ,
                warnings: group.warnings,
                applicationID: applicationID,
                programID: programID,
                artworkTitleID: artworkTitleID,
                programIndex: programIndex,
                identityConfidence: identityConfidence
            )
        } else {
            throw LibraryEditError.changed
        }
        if group != nil {
            entry.androidCompat = EngineCatalog.androidCompatStatus(for: id, engineRoot: engineRoot)
        }
        entry.title = name
        if let englishTitle, !englishTitle.isEmpty, entry.englishTitle == nil {
            entry.englishTitle = englishTitle
        }
        entry.coverFocus = coverFocus
        entry.coverContain = coverContain
        if clearPersonalCover {
            entry.coverID = nil
            entry.coverSelectionMode = .auto
            entry.pinnedCoverSource = nil
            entry.prefersLocalCover = false
        } else {
            let resolvedMode: CoverSelectionMode
            if coverSelectionMode == .auto && prefersLocalCover && (coverData != nil || entry.coverID != nil) {
                resolvedMode = .customLocal
            } else {
                resolvedMode = coverSelectionMode
            }
            entry.coverSelectionMode = resolvedMode
            entry.prefersLocalCover = resolvedMode.isUserLocked || prefersLocalCover
            entry.pinnedCoverSource = resolvedMode.isUserLocked ? pinnedCoverSource : nil
        }
        return entry
    }
}

enum LibraryEditError: LocalizedError {
    case noGames, emptyTitle, changed, unreadable, invalidAppIcon

    var errorDescription: String? {
        switch self {
        case .noGames:
            return L(
                "未识别到游戏。请检查文件格式，或在游戏文件名或所在文件夹名中保留 16 位 TitleID。",
                "No games recognized. Check the file format or include the 16-digit TitleID in the filename or folder name."
            )
        case .emptyTitle:
            return L("请填写游戏名称。", "Please enter a game title.")
        case .changed:
            return L("游戏库已发生变化，请重新打开这款游戏。", "The library has changed; please reopen this game.")
        case .unreadable:
            return L("无法读取原有游戏库。请检查 catalog.json 和读取权限后重新打开 Karto。", "Unable to read catalog.json. Check the file and folder permissions, then reopen Karto.")
        case .invalidAppIcon:
            return L("无法读取这张应用图标，请选择有效的 PNG 或 JPEG 图片。", "Could not read this app icon. Choose a valid PNG or JPEG image.")
        }
    }
}

private extension GameCatalogEntry {
    mutating func merge(_ group: GroupedGameInput) {
        let previous = Set(sourcePaths)
        var seenExtra = Set<String>()
        let extra = group.items.filter { !previous.contains($0.url.path) }
        sourcePaths = previous.union(extra.map(\.url.path)).sorted()
        hasBase = hasBase || group.hasBase
        hasUpdate = hasUpdate || group.hasUpdate
        dlcCount += extra.filter { $0.role == .dlc }.count
        totalSizeBytes += extra.reduce(0) { acc, item in
            seenExtra.insert(item.url.path).inserted ? (acc + item.fileSizeBytes) : acc
        }
        containsCompressedContainer = containsCompressedContainer || group.containsCompressedNSZOrXCZ
        requiresProdKeys = requiresProdKeys && group.requiresProdKeys
        if applicationID == nil { applicationID = group.applicationID }
        if programID == nil { programID = group.programID }
        if artworkTitleID == nil { artworkTitleID = group.artworkTitleID }
        if programIndex == nil { programIndex = group.programIndex }
        if identityConfidence == nil || group.identityConfidence == .verified {
            identityConfidence = group.identityConfidence
        }
        if let newer = group.latestUpdateVersion,
           newer.compare(updateVersion ?? "", options: .numeric) == .orderedDescending {
            updateVersion = newer
        }
        if baseVersion == nil { baseVersion = group.baseVersion }
        var nextWarnings = warnings
        for w in group.warnings where !nextWarnings.contains(w) {
            nextWarnings.append(w)
        }
        if hasBase {
            nextWarnings.removeAll { $0.kind == .updateOnlyWithoutBase || $0.kind == .dlcOnlyWithoutBase }
        }
        warnings = nextWarnings
    }
}
