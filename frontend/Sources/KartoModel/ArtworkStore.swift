import KartoCore
import Combine
import Foundation

/// Coordinates cached artwork, quality-tiered background upgrades, per-title request epochs,
/// on-demand candidate discovery, and memory-cache invalidation signaling.
@MainActor
public final class ArtworkStore: ObservableObject {
    @Published public private(set) var filesByTitleID: [String: GameArtworkFiles] = [:]
    @Published public private(set) var metadataByTitleID: [String: GameArtworkMetadata] = [:]
    @Published public private(set) var revision: UInt64 = 0
    @Published public private(set) var revisionByTitleID: [String: UInt64] = [:]
    @Published public private(set) var preferenceError: String?
    @Published private var matchingIDs: Set<String> = []
    @Published public var automaticMatching: Bool {
        didSet {
            guard automaticMatching != oldValue else { return }
            if !automaticMatching {
                let activeIDs = Set(pending).union(fetchTasks.keys)
                for tid in activeIDs {
                    _ = nextEpoch(for: tid)
                }
                pending.removeAll()
                matchingIDs.removeAll()
                for task in fetchTasks.values { task.cancel() }
                titleDBSyncTask?.cancel()
                titleDBSyncTask = nil
            }
            savePreference()
        }
    }

    public let cache: ArtworkCache
    public var titleDB: TitleDBStore { cache.titleDB }
    /// Invoked whenever cached image files on disk are replaced or removed so UI caches evict stale bitmaps.
    public var onCacheInvalidated: (([URL]?) -> Void)?
    /// Invoked on `@MainActor` when one or more TitleDB regional reverse indices finish syncing.
    public var onTitleDBSynced: (([TitleDBRegion]) -> Void)?

    private let preferences: KeystoreManager
    private let clock: @Sendable () -> Date
    private var pending: [String] = []
    private var lookupIDsByTitleID: [String: [String]] = [:]
    private var fetchTasks: [String: Task<Void, Never>] = [:]
    private var manualTasks: [String: Task<ArtworkFetchDraft?, Never>] = [:]
    private var titleDBSyncTask: Task<Void, Never>?
    private var epochs: [String: UInt64] = [:]
    private static let maxDownloads = 3

    public init(
        paths: KartoPaths = .resolved(),
        transport: any ArtworkTransport = URLSessionArtworkTransport(),
        titleDBTransport: (any TitleDBTransport)? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let effectiveTitleDBTransport: any TitleDBTransport = titleDBTransport ?? (
            (transport is URLSessionArtworkTransport)
                ? URLSessionTitleDBTransport()
                : DisabledTitleDBTransport()
        )
        let titleDBStore = TitleDBStore(paths: paths, transport: effectiveTitleDBTransport)
        self.cache = ArtworkCache(paths: paths, transport: transport, titleDB: titleDBStore)
        self.preferences = KeystoreManager(paths: paths)
        self.clock = now
        do {
            self.automaticMatching = try preferences.readPreferences().automaticArtworkMatching ?? true
        } catch {
            self.automaticMatching = false
            self.preferenceError = L("无法读取配置，已暂停自动匹配封面。", "Could not read preferences; paused automatic cover matching.")
        }
    }

    private func savePreference() {
        do {
            // Reload at the point of change, so a recent export or signing preference is preserved.
            var current = try preferences.readPreferences()
            current.automaticArtworkMatching = automaticMatching
            try preferences.savePreferences(current)
            preferenceError = nil
        } catch {
            preferenceError = L(
                "无法保存封面匹配设置，本次更改仅在退出前生效。请检查配置文件和目录权限。",
                "Could not save cover matching preference; change applies until quit. Check config file permissions."
            )
        }
    }

    private func nextEpoch(for tid: String) -> UInt64 {
        let next = (epochs[tid] ?? 0) &+ 1
        epochs[tid] = next
        return next
    }

    private func bumpRevision(for tid: String?, invalidatedURLs: [URL]?) {
        revision &+= 1
        if let tid {
            revisionByTitleID[tid] = (revisionByTitleID[tid] ?? 0) &+ 1
        }
        onCacheInvalidated?(invalidatedURLs)
    }

    public func revision(for titleID: String) -> UInt64 {
        let key = (try? BrandConfig.normalizeTitleID(titleID)) ?? titleID.uppercased()
        return revisionByTitleID[key] ?? 0
    }

    public func isMatching(_ titleID: String) -> Bool {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return false }
        return matchingIDs.contains(tid)
    }

    public func artwork(for titleID: String) -> GameArtworkFiles {
        let key = (try? BrandConfig.normalizeTitleID(titleID)) ?? titleID.uppercased()
        return filesByTitleID[key] ?? GameArtworkFiles(coverURL: nil, bannerURL: nil)
    }

    public func metadata(for titleID: String) -> GameArtworkMetadata? {
        let key = (try? BrandConfig.normalizeTitleID(titleID)) ?? titleID.uppercased()
        return metadataByTitleID[key]
    }

    public func preloadCached(for titleIDs: [String]) {
        preloadCached(requests: titleIDs.map { ($0, [$0]) })
    }

    public func preloadCached(requests: [(titleID: String, lookupTitleIDs: [String])]) {
        var files = filesByTitleID
        var metas = metadataByTitleID
        for req in requests {
            guard let tid = try? BrandConfig.normalizeTitleID(req.titleID) else { continue }
            let lookup = req.lookupTitleIDs.compactMap { try? BrandConfig.normalizeTitleID($0) }
            if !lookup.isEmpty {
                lookupIDsByTitleID[tid] = lookup
            }
            let cached = cache.cachedFiles(for: tid, lookupTitleIDs: lookupIDsByTitleID[tid])
            files[tid] = cached.coverURL != nil || cached.bannerURL != nil ? cached : nil
            metas[tid] = cache.readMetadata(for: tid)
        }
        if files != filesByTitleID { filesByTitleID = files }
        if metas != metadataByTitleID { metadataByTitleID = metas }
    }

    public func reloadCached(
        for titleID: String,
        lookupTitleIDs: [String]? = nil,
        invalidatedURLs: [URL]? = nil
    ) {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return }
        preloadCached(requests: [(tid, lookupTitleIDs ?? lookupIDsByTitleID[tid] ?? [tid])])
        bumpRevision(for: tid, invalidatedURLs: invalidatedURLs)
    }

    public func ensureArtwork(for titleIDs: [String]) {
        ensureArtwork(requests: titleIDs.map { ($0, [$0]) })
    }

    public func ensureArtwork(requests: [(titleID: String, lookupTitleIDs: [String])]) {
        preloadCached(requests: requests)
        guard automaticMatching else { return }

        let now = clock()
        var seen: Set<String> = []
        let requested = requests.compactMap { try? BrandConfig.normalizeTitleID($0.titleID) }
        pending = (requested + pending).filter { tid in
            guard seen.insert(tid).inserted else { return false }
            let active = fetchTasks[tid] != nil && fetchTasks[tid]?.isCancelled == false
            guard !active else { return false }
            return cache.needsBackgroundFetch(
                for: tid,
                lookupTitleIDs: lookupIDsByTitleID[tid],
                now: now
            )
        }
        let next = Set(pending).union(fetchTasks.compactMap { $0.value.isCancelled ? nil : $0.key })
        if matchingIDs != next { matchingIDs = next }
        startDownloads()
    }

    /// Forces an immediate network refresh for `titleID` (ignoring backoff windows) and commits to disk
    /// with epoch protection so slower older requests can never overwrite newer results.
    @discardableResult
    public func refreshArtwork(
        for titleID: String,
        lookupTitleIDs: [String]? = nil
    ) async -> ArtworkFetchDraft? {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return nil }
        if let lookup = lookupTitleIDs?.compactMap({ try? BrandConfig.normalizeTitleID($0) }), !lookup.isEmpty {
            lookupIDsByTitleID[tid] = lookup
        }
        let lookup = lookupIDsByTitleID[tid]

        pending.removeAll { $0 == tid }
        fetchTasks[tid]?.cancel()
        manualTasks[tid]?.cancel()
        let token = nextEpoch(for: tid)
        matchingIDs.insert(tid)

        let task = Task<ArtworkFetchDraft?, Never> { [weak self, cache, clock] in
            let draft = await cache.prepareArtworkFetch(
                for: tid,
                lookupTitleIDs: lookup,
                forceRefresh: true,
                now: clock()
            )
            guard let self else { return nil }
            guard !Task.isCancelled, self.epochs[tid] == token else {
                return nil
            }
            if let draft {
                let committed = cache.commitArtworkFetch(draft, lookupTitleIDs: lookup)
                self.metadataByTitleID[tid] = draft.metadata
                if committed.files.coverURL != nil || committed.files.bannerURL != nil {
                    self.filesByTitleID[tid] = committed.files
                }
                if !committed.writtenURLs.isEmpty {
                    self.bumpRevision(for: tid, invalidatedURLs: committed.writtenURLs)
                }
            }
            self.matchingIDs.remove(tid)
            return draft
        }
        manualTasks[tid] = task
        let result = await task.value
        if epochs[tid] == token {
            manualTasks.removeValue(forKey: tid)
            matchingIDs.remove(tid)
        }
        return result
    }

    /// Non-destructive forced rematch used inside the cover editor: fetches into memory without mutating
    /// disk cache until the user explicitly confirms Save (Cancel leaves disk untouched).
    public func fetchRematchPreview(
        for titleID: String,
        lookupTitleIDs: [String]? = nil
    ) async -> ArtworkFetchDraft? {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return nil }
        let lookup = lookupTitleIDs?.compactMap { try? BrandConfig.normalizeTitleID($0) }
            ?? lookupIDsByTitleID[tid]
        return await cache.prepareArtworkFetch(
            for: tid,
            lookupTitleIDs: lookup,
            forceRefresh: true,
            now: clock()
        )
    }

    /// Atomically commits a staged editor rematch draft, advancing the per-title epoch so in-flight
    /// background tasks cannot overwrite it and immediately invalidating UI image caches.
    public func commitRefreshPreview(
        _ draft: ArtworkFetchDraft,
        lookupTitleIDs: [String]? = nil
    ) {
        let tid = draft.titleID
        if let lookup = lookupTitleIDs?.compactMap({ try? BrandConfig.normalizeTitleID($0) }), !lookup.isEmpty {
            lookupIDsByTitleID[tid] = lookup
        }
        let lookup = lookupIDsByTitleID[tid]
        pending.removeAll { $0 == tid }
        fetchTasks[tid]?.cancel()
        manualTasks[tid]?.cancel()
        _ = nextEpoch(for: tid)
        matchingIDs.remove(tid)

        let committed = cache.commitArtworkFetch(draft, lookupTitleIDs: lookup)
        metadataByTitleID[tid] = draft.metadata
        if committed.files.coverURL != nil || committed.files.bannerURL != nil {
            filesByTitleID[tid] = committed.files
        }
        bumpRevision(for: tid, invalidatedURLs: committed.writtenURLs)
    }

    /// Fetches selectable cover candidates on demand for the editor's "选择其他封面" picker.
    public func fetchCandidates(
        for titleID: String,
        lookupTitleIDs: [String]? = nil,
        embeddedFallbackData: Data? = nil
    ) async -> [ArtworkCandidate] {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return [] }
        let lookup = lookupTitleIDs?.compactMap { try? BrandConfig.normalizeTitleID($0) }
            ?? lookupIDsByTitleID[tid]
        return await cache.fetchCandidates(
            for: tid,
            lookupTitleIDs: lookup,
            embeddedFallbackData: embeddedFallbackData
        )
    }

    /// Synchronizes in-memory state and UI caches immediately after `StorageManager` deletes cached files.
    public func handleDiskCacheCleared(
        for titleID: String,
        removedURLs: [URL],
        lookupTitleIDs: [String]? = nil,
        shouldAutoRefetch: Bool
    ) {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return }
        if let lookup = lookupTitleIDs?.compactMap({ try? BrandConfig.normalizeTitleID($0) }), !lookup.isEmpty {
            lookupIDsByTitleID[tid] = lookup
        }
        pending.removeAll { $0 == tid }
        fetchTasks[tid]?.cancel()
        manualTasks[tid]?.cancel()
        _ = nextEpoch(for: tid)
        matchingIDs.remove(tid)

        let reloaded = cache.cachedFiles(for: tid, lookupTitleIDs: lookupIDsByTitleID[tid])
        filesByTitleID[tid] = (reloaded.coverURL != nil || reloaded.bannerURL != nil) ? reloaded : nil
        metadataByTitleID[tid] = cache.readMetadata(for: tid)
        bumpRevision(for: tid, invalidatedURLs: removedURLs.isEmpty ? nil : removedURLs)

        if shouldAutoRefetch && automaticMatching {
            ensureArtwork(requests: [(tid, lookupIDsByTitleID[tid] ?? [tid])])
        }
    }

    private func startDownloads() {
        // Keep cancelling tasks in their slots until they have finished, even across rapid toggles.
        while automaticMatching, fetchTasks.count < Self.maxDownloads,
              let next = pending.firstIndex(where: { fetchTasks[$0] == nil }) {
            let tid = pending.remove(at: next)
            let lookupIDs = lookupIDsByTitleID[tid]
            let token = nextEpoch(for: tid)
            let now = clock()
            fetchTasks[tid] = Task { [weak self, cache] in
                let draft = await cache.prepareArtworkFetch(
                    for: tid,
                    lookupTitleIDs: lookupIDs,
                    forceRefresh: false,
                    now: now
                )
                guard let self else { return }
                self.fetchTasks.removeValue(forKey: tid)
                if !Task.isCancelled && self.epochs[tid] == token {
                    if let draft {
                        let committed = cache.commitArtworkFetch(draft, lookupTitleIDs: lookupIDs)
                        self.metadataByTitleID[tid] = draft.metadata
                        if committed.files.coverURL != nil || committed.files.bannerURL != nil {
                            self.filesByTitleID[tid] = committed.files
                        }
                        if !committed.writtenURLs.isEmpty {
                            self.bumpRevision(for: tid, invalidatedURLs: committed.writtenURLs)
                        }
                    }
                    self.matchingIDs.remove(tid)
                }
                self.startDownloads()
            }
        }
    }

    /// Starts non-blocking background synchronization of local TitleDB regional reverse indices
    /// when `automaticMatching` is enabled. Never runs when automatic matching is disabled.
    public func ensureTitleDBSynced(regions: [TitleDBRegion] = TitleDBRegion.defaultSyncOrder) {
        guard automaticMatching, titleDBSyncTask == nil else { return }
        let now = clock()
        guard titleDB.needsSync(regions: regions, now: now) else { return }
        let store = titleDB
        titleDBSyncTask = Task { [weak self] in
            let updated = await store.syncAllIfNeeded(regions: regions, now: now)
            guard let self else { return }
            self.titleDBSyncTask = nil
            guard !Task.isCancelled, self.automaticMatching, !updated.isEmpty else { return }
            self.onTitleDBSynced?(updated)
        }
    }

    /// Awaits any active background TitleDB synchronization task (used by tests).
    public func waitForTitleDBSync() async {
        if let task = titleDBSyncTask {
            await task.value
        }
    }

    /// Includes queued titles that start after a preceding download finishes.
    public func waitForAllFetches() async {
        while true {
            if let task = fetchTasks.values.first {
                await task.value
            } else if let task = manualTasks.values.first {
                _ = await task.value
            } else {
                break
            }
        }
    }
}
