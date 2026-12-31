// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import AppKit
import Combine
import ImageIO
import KartoCore
import KartoModel
import Observation
import UniformTypeIdentifiers

/// A review session owns the edited values until the user explicitly saves.
@MainActor @Observable
final class GameIntakeRow: Identifiable {
    let id: String
    var draft: GameDraft
    var selected = true
    private(set) var replacement: NSImage?
    private(set) var extractedFallbackImage: NSImage?
    private(set) var stagedRematchImage: NSImage?
    var selectedCandidateID: String?
    var isRematching = false
    var rematchFeedback: String?
    var rematchFeedbackIsError = false
    fileprivate var rematchGeneration: UInt64 = 0

    init(_ draft: GameDraft) {
        self.draft = draft
        id = draft.id
        replacement = draft.coverData.flatMap { NSImage(data: $0) }
        extractedFallbackImage = draft.extractedFallbackCoverData.flatMap { NSImage(data: $0) }
        if let staged = draft.stagedRematch, let data = staged.bannerData ?? staged.coverData {
            stagedRematchImage = NSImage(data: data)
        }
    }

    var localImage: NSImage? {
        if draft.coverSelectionMode.isUserLocked {
            return replacement ?? (draft.hasStoredCover && !draft.clearPersonalCover
                ? KartoArtworkImageCache.image(at: draft.coverURL)
                : nil)
        }
        return extractedFallbackImage
            ?? (draft.hasStoredCover && !draft.clearPersonalCover
                ? KartoArtworkImageCache.image(at: draft.coverURL)
                : nil)
    }

    func image(matched: NSImage?) -> NSImage? {
        if draft.coverSelectionMode.isUserLocked {
            return localImage ?? matched
        }
        return stagedRematchImage ?? matched ?? localImage
    }

    func replaceCover(with jpeg: Data, image: NSImage) {
        rematchGeneration &+= 1
        draft.coverData = jpeg
        draft.coverSelectionMode = .customLocal
        draft.pinnedCoverSource = nil
        draft.clearPersonalCover = false
        draft.prefersLocalCover = true
        draft.stagedRematch = nil
        replacement = image
        stagedRematchImage = nil
        selectedCandidateID = nil
        rematchFeedback = nil
        rematchFeedbackIsError = false
        draft.coverFocus = 0.5
        draft.coverContain = false
    }

    func selectCandidate(_ candidate: ArtworkCandidate, image: NSImage) {
        rematchGeneration &+= 1
        draft.coverData = candidate.imageData
        draft.coverSelectionMode = candidate.selectionMode
        draft.pinnedCoverSource = candidate.pinnedSource
        draft.clearPersonalCover = false
        draft.prefersLocalCover = true
        draft.stagedRematch = nil
        replacement = image
        stagedRematchImage = nil
        selectedCandidateID = candidate.id
        rematchFeedback = nil
        rematchFeedbackIsError = false
        draft.coverFocus = 0.5
        draft.coverContain = false
    }

    func restoreAutomaticMatching() {
        rematchGeneration &+= 1
        draft.coverSelectionMode = .auto
        draft.coverData = nil
        draft.pinnedCoverSource = nil
        draft.clearPersonalCover = draft.hasStoredCover
        draft.prefersLocalCover = false
        replacement = nil
        selectedCandidateID = nil
        rematchFeedback = nil
        rematchFeedbackIsError = false
        draft.coverFocus = 0.5
        draft.coverContain = false
    }

    func applyRematchPreview(_ result: ArtworkFetchDraft, image: NSImage) {
        draft.stagedRematch = result
        stagedRematchImage = image
        draft.coverSelectionMode = .auto
        draft.coverData = nil
        draft.pinnedCoverSource = nil
        draft.clearPersonalCover = draft.hasStoredCover
        draft.prefersLocalCover = false
        replacement = nil
        selectedCandidateID = nil
        draft.coverFocus = 0.5
        draft.coverContain = false
        let regionLabel = result.metadata.banner?.humanLabel ?? result.metadata.cover?.humanLabel
        rematchFeedback = regionLabel.map {
            L("已匹配\($0)封面，保存后生效", "Matched \($0) cover — save to apply")
        } ?? L("已匹配高清封面，保存后生效", "Matched HD cover — save to apply")
        rematchFeedbackIsError = false
    }

    func chooseLocal(_ local: Bool) {
        if local {
            draft.coverSelectionMode = .customLocal
            draft.prefersLocalCover = true
            draft.clearPersonalCover = false
        } else {
            restoreAutomaticMatching()
            return
        }
        draft.coverFocus = 0.5
        draft.coverContain = false
    }
}

@MainActor
final class GameIntakeController: ObservableObject {
    enum Page { case closed, add, scanning, editor, remove }

    @Published private(set) var page = Page.closed
    @Published private(set) var rows: [GameIntakeRow] = []
    @Published var cursor = 0
    @Published private(set) var message: String?
    @Published private(set) var pickingCover = false
    @Published private(set) var showingCandidatePicker = false
    @Published private(set) var candidatePickerRowID: String?
    @Published private(set) var candidates: [ArtworkCandidate] = []
    @Published private(set) var loadingCandidates = false
    private(set) var editing = false
    private(set) var operation: Task<Void, Never>?
    private(set) var rematchOperation: Task<Void, Never>?
    private(set) var candidateOperation: Task<Void, Never>?

    var isPresented: Bool { page != .closed }
    var canReceive: Bool { page == .closed || page == .add }
    var selected: [GameIntakeRow] { rows.filter(\.selected) }
    var currentRow: GameIntakeRow? { rows.indices.contains(cursor) ? rows[cursor] : nil }
    var canSave: Bool {
        page == .editor && !pickingCover && !showingCandidatePicker && !selected.isEmpty
            && selected.allSatisfy { !$0.draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func presentAdd() {
        guard canReceive else { return }
        message = nil
        page = .add
    }

    func receive(_ urls: [URL], appStore: AppStore) {
        guard canReceive, !urls.isEmpty else { return }
        let engineRoot = appStore.engineStatus.engineDirectory
        let titleDB = appStore.artworkStore.titleDB
        prepare(appStore: appStore) {
            try await appStore.library.prepareImport(urls, engineRoot: engineRoot, titleDB: titleDB)
        }
    }

    func presentEdit(_ entry: GameCatalogEntry, appStore: AppStore) {
        guard !isPresented else { return }
        editing = true
        let titleDB = appStore.artworkStore.titleDB
        prepare(appStore: appStore) { [appStore.library.draft(for: entry, titleDB: titleDB)] }
    }

    private func prepare(appStore: AppStore, drafts: @escaping @MainActor () async throws -> [GameDraft]) {
        message = nil
        page = .scanning
        operation = Task {
            do {
                let candidates = try await drafts()
                try Task.checkCancellation()
                guard !candidates.isEmpty else {
                    cancel()
                    appStore.showToast(L("游戏已在库中，点铅笔可以编辑名称和封面", "Already in your library — click the pencil icon to edit title and cover"))
                    return
                }
                var prepared: [GameIntakeRow] = []
                for var draft in candidates {
                    if !draft.hasStoredCover {
                        // Automatically extracted `.nup` / dump / sidecar imagery stays in fallback storage
                        // and NEVER occupies `personal-covers/` or locks `coverSelectionMode`.
                        draft.extractedFallbackCoverData = await IntakeImage.jpeg(
                            embedded: draft.embeddedIcon,
                            url: draft.coverURL
                        )
                        draft.embeddedIcon = nil
                        try Task.checkCancellation()
                    }
                    prepared.append(GameIntakeRow(draft))
                }
                rows = prepared
                page = .editor
                let allRequests = prepared.map { ($0.id, $0.draft.artworkLookupTitleIDs) }
                appStore.artworkStore.preloadCached(requests: allRequests)
                let autoRequests = prepared
                    .filter { $0.draft.coverSelectionMode == .auto }
                    .map { ($0.id, $0.draft.artworkLookupTitleIDs) }
                if !autoRequests.isEmpty {
                    appStore.artworkStore.ensureArtwork(requests: autoRequests)
                }
            } catch {
                guard !Task.isCancelled else { return }
                page = .add
                message = error.localizedDescription
            }
        }
    }

    func replaceCover(from url: URL) {
        guard page == .editor, !pickingCover, rows.indices.contains(cursor) else { return }
        let row = rows[cursor]
        rematchOperation?.cancel()
        row.isRematching = false
        closeCandidatePicker()
        message = nil
        pickingCover = true
        operation = Task {
            let jpeg = await IntakeImage.jpeg(embedded: nil, url: url)
            guard !Task.isCancelled else { return }
            pickingCover = false
            guard let jpeg, let image = NSImage(data: jpeg) else {
                message = L("无法读取这张图片，请换一张 16 MB 以内的封面。", "Could not read this image. Choose a cover image under 16 MB.")
                return
            }
            row.replaceCover(with: jpeg, image: image)
        }
    }

    /// Manually re-matches online artwork into the current draft without mutating disk cache until Save.
    func rematchCurrentCover(appStore: AppStore) {
        guard page == .editor, !pickingCover, let row = currentRow else { return }
        rematchOperation?.cancel()
        row.rematchGeneration &+= 1
        let expectedGen = row.rematchGeneration
        row.isRematching = true
        row.rematchFeedback = nil
        row.rematchFeedbackIsError = false
        message = nil

        let lookupIDs = row.draft.artworkLookupTitleIDs
        rematchOperation = Task {
            defer {
                if row.rematchGeneration == expectedGen {
                    row.isRematching = false
                }
            }
            let fetched = await appStore.artworkStore.fetchRematchPreview(
                for: row.id,
                lookupTitleIDs: lookupIDs
            )
            guard !Task.isCancelled, page == .editor, row.rematchGeneration == expectedGen else { return }
            let hasExistingBanner = appStore.artworkStore.artwork(for: row.id).bannerURL != nil
            let usableData: Data? = {
                guard let fetched, fetched.hasOnlineImageUpdate else { return nil }
                if let banner = fetched.bannerData { return banner }
                if !hasExistingBanner,
                   fetched.metadata.cover?.source != .fallbackCrop,
                   let cover = fetched.coverData {
                    return cover
                }
                return nil
            }()
            if let fetched,
               let previewData = usableData,
               let previewImage = NSImage(data: previewData) {
                row.applyRematchPreview(fetched, image: previewImage)
            } else {
                row.rematchFeedback = fetched?.failureReason ?? L("暂未匹配到新的高清封面，已保留原有封面。", "No newer HD cover matched; kept existing cover.")
                row.rematchFeedbackIsError = true
            }
        }
    }

    /// Opens the in-modal candidate cover picker and fetches verified regional/local versions on demand.
    func openCandidatePicker(appStore: AppStore) {
        guard page == .editor, !pickingCover, let row = currentRow else { return }
        candidateOperation?.cancel()
        showingCandidatePicker = true
        candidatePickerRowID = row.id
        candidates = instantLocalCandidates(for: row, artworkStore: appStore.artworkStore)
        loadingCandidates = true
        message = nil

        let rowID = row.id
        let lookupIDs = row.draft.artworkLookupTitleIDs
        let embeddedData = row.draft.extractedFallbackCoverData
        candidateOperation = Task {
            let fetched = await appStore.artworkStore.fetchCandidates(
                for: rowID,
                lookupTitleIDs: lookupIDs,
                embeddedFallbackData: embeddedData
            )
            guard !Task.isCancelled, showingCandidatePicker, candidatePickerRowID == rowID else { return }
            candidates = fetched
            loadingCandidates = false
        }
    }

    func selectCandidate(_ candidate: ArtworkCandidate) {
        guard page == .editor, let row = currentRow,
              let image = NSImage(data: candidate.imageData) else { return }
        rematchOperation?.cancel()
        row.isRematching = false
        row.selectCandidate(candidate, image: image)
        closeCandidatePicker()
    }

    func restoreAutomaticCover(appStore: AppStore) {
        guard page == .editor, let row = currentRow else { return }
        rematchOperation?.cancel()
        row.isRematching = false
        row.restoreAutomaticMatching()
        closeCandidatePicker()
        appStore.artworkStore.preloadCached(requests: [(row.id, row.draft.artworkLookupTitleIDs)])
        if appStore.artworkStore.automaticMatching {
            appStore.artworkStore.ensureArtwork(requests: [(row.id, row.draft.artworkLookupTitleIDs)])
        }
    }

    func closeCandidatePicker() {
        candidateOperation?.cancel()
        candidateOperation = nil
        showingCandidatePicker = false
        candidatePickerRowID = nil
        loadingCandidates = false
    }

    func save(appStore: AppStore) {
        guard canSave else { return }
        let selectedRows = selected
        let drafts = selectedRows.map(\.draft)
        do {
            let saved = try appStore.library.commit(drafts, engineRoot: appStore.engineStatus.engineDirectory)
            var autoRefetchRequests: [(titleID: String, lookupTitleIDs: [String])] = []
            for row in selectedRows {
                if let staged = row.draft.stagedRematch, row.draft.coverSelectionMode == .auto {
                    appStore.artworkStore.commitRefreshPreview(
                        staged,
                        lookupTitleIDs: row.draft.artworkLookupTitleIDs
                    )
                } else {
                    appStore.artworkStore.reloadCached(
                        for: row.id,
                        lookupTitleIDs: row.draft.artworkLookupTitleIDs
                    )
                    if row.draft.coverSelectionMode == .auto {
                        autoRefetchRequests.append((row.id, row.draft.artworkLookupTitleIDs))
                    }
                }
            }
            if !autoRefetchRequests.isEmpty && appStore.artworkStore.automaticMatching {
                appStore.artworkStore.ensureArtwork(requests: autoRefetchRequests)
            }
            appStore.library.searchQuery = ""
            appStore.library.filterGroup = .all
            appStore.selectedGameID = saved.first?.id
            let summary = editing
                ? L("修改已保存", "Changes saved")
                : L("已保存 \(saved.count) 款游戏", saved.count == 1 ? "Saved 1 game" : "Saved \(saved.count) games")
            close()
            appStore.openHome()
            appStore.showToast(summary)
        } catch {
            message = error.localizedDescription
        }
    }

    func askToRemove() {
        guard page == .editor, editing, !pickingCover, rows.indices.contains(cursor) else { return }
        closeCandidatePicker()
        message = nil
        page = .remove
    }

    func remove(appStore: AppStore) {
        guard page == .remove, rows.indices.contains(cursor) else { return }
        let library = appStore.library
        let id = rows[cursor].id
        let index = library.entries.firstIndex { $0.id == id } ?? 0
        do {
            try library.removeGame(titleID: id)
            library.searchQuery = ""
            library.filterGroup = .all
            appStore.selectedGameID = library.entries.dropFirst(index).first?.id ?? library.entries.last?.id
            close()
            appStore.showToast(L("已移出游戏库，原文件和存档已保留", "Removed from library — source files and saves were kept"))
        } catch {
            message = error.localizedDescription
        }
    }

    func cancel() {
        if showingCandidatePicker {
            closeCandidatePicker()
        } else if page == .remove {
            page = .editor
            message = nil
        } else {
            close()
        }
    }

    private func close() {
        operation?.cancel()
        operation = nil
        rematchOperation?.cancel()
        rematchOperation = nil
        candidateOperation?.cancel()
        candidateOperation = nil
        page = .closed
        rows = []
        cursor = 0
        message = nil
        pickingCover = false
        showingCandidatePicker = false
        candidatePickerRowID = nil
        candidates = []
        loadingCandidates = false
        editing = false
    }

    private func instantLocalCandidates(
        for row: GameIntakeRow,
        artworkStore: ArtworkStore
    ) -> [ArtworkCandidate] {
        let raw: (Data, ArtworkSourceKind)? = {
            if let data = row.draft.extractedFallbackCoverData {
                return (data, .embedded)
            }
            if let embURL = artworkStore.cache.embeddedCoverURL(for: row.id),
               let data = try? Data(contentsOf: embURL) {
                return (data, .embedded)
            }
            if let seedURL = row.draft.artworkLookupTitleIDs.lazy.compactMap({
                artworkStore.cache.findSeedIcon(for: $0)
            }).first,
               let data = try? Data(contentsOf: seedURL) {
                return (data, .seed)
            }
            return nil
        }()
        guard let (data, source) = raw,
              let norm = ArtworkCache.normalizedJPEGData(data),
              let size = ArtworkCache.imagePixelSize(norm) else {
            return []
        }
        let isBanner = Double(size.width) >= Double(size.height) * 1.35
        return [
            ArtworkCandidate(
                id: "local-\(source.rawValue)-\(row.id)",
                label: isBanner ? L("本地自带封面", "Bundled Banner") : L("游戏自带图标", "Embedded Icon"),
                source: source,
                region: nil,
                nsuID: nil,
                slot: isBanner ? .banner : .cover,
                pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                imageData: norm,
                remoteURL: nil
            ),
        ]
    }
}

/// Downsample outside the main actor, apply EXIF orientation and store only the decoded artwork.
private enum IntakeImage {
    static func jpeg(embedded: Data?, url: URL?) async -> Data? {
        if let embedded, let image = normalized(embedded) { return image }
        guard let url, url.isFileURL,
              let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              info.isRegularFile == true, let size = info.fileSize, size <= 16 * 1024 * 1024,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return normalized(data)
    }

    private static func normalized(_ data: Data) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2560,
        ]
        let result = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return result as Data
    }
}
