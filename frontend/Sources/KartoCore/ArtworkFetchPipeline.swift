// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Foundation

// MARK: - ArtworkCache Quality-Tiered Fetch, Backoff & Candidate Discovery

public extension ArtworkCache {
    /// Returns whether `titleID` needs a background network fetch or quality upgrade at `now`.
    /// Legacy unverified caches, fallback crops, and expired backoff slots return `true`;
    /// verified official HD banners with satisfied covers (or active backoff windows) return `false`.
    func needsBackgroundFetch(
        for titleID: String,
        lookupTitleIDs: [String]? = nil,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) -> Bool {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return false }
        let lookup = normalizedLookupIDs(primary: tid, extra: lookupTitleIDs)
        let meta = readMetadata(for: tid, fileManager: fileManager)
        let existingBanner = findCachedFile(prefix: "\(tid)-banner", fileManager: fileManager)
        let existingCover = findCachedFile(prefix: "\(tid)-cover", fileManager: fileManager)
        let seedIcon = lookup.lazy.compactMap { findSeedIcon(for: $0, fileManager: fileManager) }.first
        let embeddedIcon = findCachedFile(prefix: "\(tid)-embedded", fileManager: fileManager)

        return shouldFetchBannerSlot(existingBanner: existingBanner, meta: meta?.banner, forceRefresh: false, now: now)
            || shouldFetchCoverSlot(
                existingCover: existingCover,
                hasLocalIcon: seedIcon != nil || embeddedIcon != nil,
                meta: meta?.cover,
                forceRefresh: false,
                now: now
            )
    }

    /// Performs network matching into an in-memory `ArtworkFetchDraft` WITHOUT modifying on-disk cache files.
    /// Callers check epoch/cancel state and then invoke `commitArtworkFetch(_:)` to persist atomically.
    func prepareArtworkFetch(
        for titleID: String,
        lookupTitleIDs: [String]? = nil,
        forceRefresh: Bool = false,
        timeout: TimeInterval = 10,
        now: Date = Date()
    ) async -> ArtworkFetchDraft? {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return nil }
        let lookup = normalizedLookupIDs(primary: tid, extra: lookupTitleIDs)
        let fm = FileManager.default

        let existingBanner = findCachedFile(prefix: "\(tid)-banner", fileManager: fm)
        let existingCover = findCachedFile(prefix: "\(tid)-cover", fileManager: fm)
        let seedIcon = lookup.lazy.compactMap { findSeedIcon(for: $0, fileManager: fm) }.first
        let embeddedIcon = findCachedFile(prefix: "\(tid)-embedded", fileManager: fm)
        let existingMeta = readMetadata(for: tid, fileManager: fm)

        let fetchBanner = shouldFetchBannerSlot(
            existingBanner: existingBanner,
            meta: existingMeta?.banner,
            forceRefresh: forceRefresh,
            now: now
        )
        let fetchCover = shouldFetchCoverSlot(
            existingCover: existingCover,
            hasLocalIcon: seedIcon != nil || embeddedIcon != nil,
            meta: existingMeta?.cover,
            forceRefresh: forceRefresh,
            now: now
        )

        var nextBannerData: Data?
        var nextBannerMeta = existingMeta?.banner
        var didFindBanner = false
        var bannerFailureReason: String?

        if fetchBanner {
            let outcome = await fetchBannerOutcome(
                for: lookup,
                existingBannerURL: existingBanner,
                existingSlot: existingMeta?.banner,
                forceRefresh: forceRefresh,
                timeout: timeout,
                now: now
            )
            nextBannerData = outcome.data
            nextBannerMeta = outcome.meta
            didFindBanner = outcome.data != nil
            bannerFailureReason = outcome.failureReason
        }

        var nextCoverData: Data?
        var nextCoverMeta = existingMeta?.cover
        var didFindCover = false

        let bannerJustUpgraded = nextBannerData != nil
        let existingCoverIsCrop = existingMeta?.cover?.qualityTier == .fallbackCrop
        if fetchCover || (bannerJustUpgraded && (existingCover == nil || existingCoverIsCrop)) {
            let outcome = await fetchCoverOutcome(
                for: lookup,
                existingCoverURL: existingCover,
                hasLocalIcon: seedIcon != nil || embeddedIcon != nil,
                freshBannerData: nextBannerData,
                existingBannerURL: existingBanner,
                existingSlot: existingMeta?.cover,
                forceRefresh: forceRefresh,
                timeout: timeout,
                now: now
            )
            nextCoverData = outcome.data
            nextCoverMeta = outcome.meta
            didFindCover = outcome.data != nil
        }

        let updatedMeta = GameArtworkMetadata(
            titleID: tid,
            banner: nextBannerMeta,
            cover: nextCoverMeta
        )

        let didFindOnline = didFindBanner || (didFindCover && nextCoverMeta?.source != .fallbackCrop)
        let failureReason: String?
        if didFindOnline {
            failureReason = nil
        } else {
            failureReason = bannerFailureReason
        }

        return ArtworkFetchDraft(
            titleID: tid,
            bannerData: nextBannerData,
            coverData: nextCoverData,
            metadata: updatedMeta,
            didFindBanner: didFindBanner,
            didFindCover: didFindCover,
            failureReason: failureReason
        )
    }

    /// Atomically commits a staged `ArtworkFetchDraft` to `library/covers/` and returns updated file URLs
    /// alongside the exact list of written image URLs for memory-cache invalidation.
    @discardableResult
    func commitArtworkFetch(
        _ draft: ArtworkFetchDraft,
        lookupTitleIDs: [String]? = nil,
        fileManager: FileManager = .default
    ) -> (files: GameArtworkFiles, writtenURLs: [URL]) {
        var written: [URL] = []
        if let bannerData = draft.bannerData,
           let saved = saveNormalizedJPEG(bannerData, filename: "\(draft.titleID)-banner.jpg") {
            written.append(saved)
        }
        if let coverData = draft.coverData,
           let saved = saveNormalizedJPEG(coverData, filename: "\(draft.titleID)-cover.jpg") {
            written.append(saved)
        }
        writeMetadata(draft.metadata, fileManager: fileManager)
        let files = cachedFiles(for: draft.titleID, lookupTitleIDs: lookupTitleIDs, fileManager: fileManager)
        return (files, written)
    }

    /// Collects selectable cover candidates across local embedded/seed artwork, verified Nintendo regional stores
    /// (`HK`, `JP`, `US`, `GB`), and `api.nlib.cc` fallback. Every online candidate passes anti-misattribution checks.
    func fetchCandidates(
        for titleID: String,
        lookupTitleIDs: [String]? = nil,
        embeddedFallbackData: Data? = nil,
        timeout: TimeInterval = 10
    ) async -> [ArtworkCandidate] {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return [] }
        let lookup = normalizedLookupIDs(primary: tid, extra: lookupTitleIDs)
        var candidates: [ArtworkCandidate] = []
        let fm = FileManager.default

        // 1. Verified regional Nintendo stores fetched concurrently across HK / JP / US / GB (16:9 hero art first).
        let regionalResults = await withTaskGroup(of: (Int, ArtworkCandidate?).self) { group in
            for (order, region) in ArtworkRegion.candidatePickerOrder.enumerated() {
                group.addTask {
                    guard !Task.isCancelled else { return (order, nil) }
                    let candidate = await self.fetchRegionalBannerCandidate(
                        region: region,
                        lookupTitleIDs: lookup,
                        timeout: timeout
                    )
                    return (order, candidate)
                }
            }
            var collected: [(Int, ArtworkCandidate)] = []
            for await (order, item) in group {
                if let item { collected.append((order, item)) }
            }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }
        candidates.append(contentsOf: regionalResults)

        guard !Task.isCancelled else { return candidates }

        // 1b. Supplement missing regions (and CN edition) from local TitleDB reverse index (zero extra store HTML scrapes).
        let preferSwitch2 = lookup.contains { $0.hasPrefix("0400") }
        let titleDBLookup = titleDB.lookup(titleIDs: lookup, preferSwitch2: preferSwitch2)
        if let titleDBLookup {
            let coveredRegions = Set(candidates.compactMap(\.region))
            var seenPayloads = Set(candidates.map(\.imageData))
            let missingHits = titleDBLookup.hits
                .filter { !coveredRegions.contains($0.region.artworkRegion) }
                .sorted { lhs, rhs in
                    let order: [TitleDBRegion] = [.hk, .jp, .us, .cn]
                    return (order.firstIndex(of: lhs.region) ?? 99) < (order.firstIndex(of: rhs.region) ?? 99)
                }
            for hit in missingHits {
                guard !Task.isCancelled, let url = hit.bannerURL else { continue }
                guard let imgRes = await transport.fetch(url: url, userAgent: Self.browserUserAgent, timeout: timeout),
                      imgRes.statusCode == 200,
                      Self.isValidBannerImageData(imgRes.data),
                      let norm = Self.normalizedJPEGData(imgRes.data),
                      !seenPayloads.contains(norm),
                      let size = Self.imagePixelSize(norm) else {
                    continue
                }
                seenPayloads.insert(norm)
                candidates.append(ArtworkCandidate(
                    id: "titleDB-\(hit.region.rawValue)-\(hit.titleID)",
                    label: L("\(hit.region.displayName)官方", "\(hit.region.displayName) Official"),
                    source: .titleDB,
                    region: hit.region.artworkRegion,
                    nsuID: hit.nsuID,
                    slot: .banner,
                    pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                    imageData: norm,
                    remoteURL: url
                ))
            }
        }

        // 2. Fallback mirror banner (only when distinct from already-found regional banners).
        var existingPayloads = Set(candidates.map(\.imageData))
        let nlibBanner = await fetchNlibBannerWithStatus(for: lookup, timeout: timeout)
        if let raw = nlibBanner.data,
           let norm = Self.normalizedJPEGData(raw),
           !existingPayloads.contains(norm),
           let size = Self.imagePixelSize(norm) {
            existingPayloads.insert(norm)
            candidates.append(ArtworkCandidate(
                id: "nlib-banner-\(tid)",
                label: L("高清备用封面", "HD Fallback Banner"),
                source: .nlib,
                region: nil,
                nsuID: nil,
                slot: .banner,
                pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                imageData: norm,
                remoteURL: nlibBanner.url
            ))
        }

        // 3. Local game icon (embedded draft data, cached embedded file, or build-seed icon), else TitleDB / nlib square icon.
        let localData: (Data, ArtworkSourceKind)? = {
            if let data = embeddedFallbackData, let norm = Self.normalizedJPEGData(data) {
                return (norm, .embedded)
            }
            if let embURL = findCachedFile(prefix: "\(tid)-embedded", fileManager: fm),
               let raw = try? Data(contentsOf: embURL),
               let norm = Self.normalizedJPEGData(raw) {
                return (norm, .embedded)
            }
            if let seedURL = lookup.lazy.compactMap({ findSeedIcon(for: $0, fileManager: fm) }).first,
               let raw = try? Data(contentsOf: seedURL),
               let norm = Self.normalizedJPEGData(raw) {
                return (norm, .seed)
            }
            return nil
        }()

        if let (data, source) = localData, let size = Self.imagePixelSize(data) {
            let isBanner = Double(size.width) >= Double(size.height) * 1.35
            candidates.append(ArtworkCandidate(
                id: "local-\(source.rawValue)-\(tid)",
                label: isBanner ? L("本地自带封面", "Bundled Banner") : L("游戏自带图标", "Embedded Icon"),
                source: source,
                region: nil,
                nsuID: nil,
                slot: isBanner ? .banner : .cover,
                pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                imageData: data,
                remoteURL: nil
            ))
        } else {
            var addedSquareIcon = false
            if let titleDBLookup {
                for region in TitleDBRegion.artworkPreferenceOrder {
                    guard !Task.isCancelled,
                          let hit = titleDBLookup.hits.first(where: { $0.region == region }),
                          let iconURL = hit.iconURL,
                          let imgRes = await transport.fetch(url: iconURL, userAgent: Self.browserUserAgent, timeout: timeout),
                          imgRes.statusCode == 200,
                          Self.isValidSquareCoverImageData(imgRes.data),
                          let norm = Self.normalizedJPEGData(imgRes.data),
                          !existingPayloads.contains(norm),
                          let size = Self.imagePixelSize(norm) else {
                        continue
                    }
                    candidates.append(ArtworkCandidate(
                        id: "titleDB-icon-\(hit.region.rawValue)-\(hit.titleID)",
                        label: L("官方方形图标", "Official Square Icon"),
                        source: .titleDB,
                        region: hit.region.artworkRegion,
                        nsuID: hit.nsuID,
                        slot: .cover,
                        pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                        imageData: norm,
                        remoteURL: iconURL
                    ))
                    addedSquareIcon = true
                    break
                }
            }
            if !addedSquareIcon {
                let nlibIcon = await fetchNlibSquareIconWithStatus(for: lookup, timeout: timeout)
                if let raw = nlibIcon.data,
                   let norm = Self.normalizedJPEGData(raw),
                   !existingPayloads.contains(norm),
                   let size = Self.imagePixelSize(norm) {
                    candidates.append(ArtworkCandidate(
                        id: "nlib-icon-\(tid)",
                        label: L("官方方形图标", "Official Square Icon"),
                        source: .nlib,
                        region: nil,
                        nsuID: nil,
                        slot: .cover,
                        pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                        imageData: norm,
                        remoteURL: nlibIcon.url
                    ))
                }
            }
        }

        return candidates
    }

    // MARK: - Internal Slot Policy & Outcomes

    private func shouldFetchBannerSlot(
        existingBanner: URL?,
        meta: ArtworkSlotMetadata?,
        forceRefresh: Bool,
        now: Date
    ) -> Bool {
        if forceRefresh { return true }
        if existingBanner == nil {
            return meta?.canRetry(at: now) ?? true
        }
        guard let meta else {
            // Existing legacy banner without metadata is eligible for one-time verification/upgrade.
            return true
        }
        if meta.qualityTier >= .verifiedOfficialHD {
            return false
        }
        return meta.canRetry(at: now)
    }

    private func shouldFetchCoverSlot(
        existingCover: URL?,
        hasLocalIcon: Bool,
        meta: ArtworkSlotMetadata?,
        forceRefresh: Bool,
        now: Date
    ) -> Bool {
        if forceRefresh { return !hasLocalIcon }
        if existingCover == nil {
            if hasLocalIcon { return false }
            return meta?.canRetry(at: now) ?? true
        }
        guard let meta else {
            return !hasLocalIcon
        }
        if meta.qualityTier >= .nlib {
            return false
        }
        return meta.canRetry(at: now)
    }

    private func fetchRegionalBannerCandidate(
        region: ArtworkRegion,
        lookupTitleIDs: [String],
        timeout: TimeInterval
    ) async -> ArtworkCandidate? {
        for tid in lookupTitleIDs {
            guard !Task.isCancelled else { return nil }
            guard let storeURL = URL(string: "https://ec.nintendo.com/apps/\(tid)/\(region.rawValue)"),
                  let pageRes = await transport.fetch(url: storeURL, userAgent: Self.browserUserAgent, timeout: timeout),
                  pageRes.statusCode == 200,
                  let html = String(data: pageRes.data, encoding: .utf8),
                  let extracted = Self.extractVerifiedNintendoStoreBannerURL(
                      from: html,
                      finalURL: pageRes.finalURL,
                      region: region
                  ),
                  !Task.isCancelled,
                  let imgRes = await transport.fetch(url: extracted.url, userAgent: Self.browserUserAgent, timeout: timeout),
                  imgRes.statusCode == 200,
                  Self.isValidBannerImageData(imgRes.data),
                  let normalized = Self.normalizedJPEGData(imgRes.data),
                  let size = Self.imagePixelSize(normalized) else {
                continue
            }
            return ArtworkCandidate(
                id: "nintendoStore-\(region.rawValue)-\(tid)",
                label: L("\(region.displayName)官方", "\(region.displayName) Official"),
                source: .nintendoStore,
                region: region,
                nsuID: extracted.nsuID,
                slot: .banner,
                pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                imageData: normalized,
                remoteURL: extracted.url
            )
        }
        return nil
    }

    private func fetchBannerOutcome(
        for lookupTitleIDs: [String],
        existingBannerURL: URL?,
        existingSlot: ArtworkSlotMetadata?,
        forceRefresh: Bool,
        timeout: TimeInterval,
        now: Date
    ) async -> (data: Data?, meta: ArtworkSlotMetadata, failureReason: String?) {
        var sawTransientError = false

        // 1. Verified Nintendo regional stores (HK -> US -> JP -> GB)
        for tid in lookupTitleIDs {
            for region in ArtworkRegion.defaultOrder {
                guard !Task.isCancelled else {
                    return (nil, existingSlot ?? ArtworkSlotMetadata(qualityTier: .legacyUnverified), nil)
                }
                guard let storeURL = URL(string: "https://ec.nintendo.com/apps/\(tid)/\(region.rawValue)") else { continue }
                guard let pageRes = await transport.fetch(url: storeURL, userAgent: Self.browserUserAgent, timeout: timeout) else {
                    sawTransientError = true
                    continue
                }
                if pageRes.statusCode == 429 || pageRes.statusCode >= 500 {
                    sawTransientError = true
                    continue
                }
                guard pageRes.statusCode == 200,
                      let html = String(data: pageRes.data, encoding: .utf8),
                      let extracted = Self.extractVerifiedNintendoStoreBannerURL(
                          from: html,
                          finalURL: pageRes.finalURL,
                          region: region
                      ) else {
                    continue
                }
                guard !Task.isCancelled else {
                    return (nil, existingSlot ?? ArtworkSlotMetadata(qualityTier: .legacyUnverified), nil)
                }
                guard let imgRes = await transport.fetch(url: extracted.url, userAgent: Self.browserUserAgent, timeout: timeout) else {
                    sawTransientError = true
                    continue
                }
                if imgRes.statusCode == 429 || imgRes.statusCode >= 500 {
                    sawTransientError = true
                    continue
                }
                guard imgRes.statusCode == 200,
                      Self.isValidBannerImageData(imgRes.data),
                      let normalized = Self.normalizedJPEGData(imgRes.data),
                      let size = Self.imagePixelSize(normalized) else {
                    continue
                }
                let meta = ArtworkSlotMetadata(
                    source: .nintendoStore,
                    region: region,
                    nsuID: extracted.nsuID,
                    pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                    qualityTier: .verifiedOfficialHD,
                    fetchedAt: now,
                    lastAttemptAt: now,
                    failureKind: nil,
                    consecutiveFailures: 0,
                    nextRetryAt: nil
                )
                return (normalized, meta, nil)
            }
        }

        // 1b. Structured TitleDB reverse index (O(1) local lookup -> verified Nintendo CDN 1920x1080 bannerUrl).
        let preferSwitch2 = lookupTitleIDs.contains { $0.hasPrefix("0400") }
        if let titleDBHit = titleDB.lookup(titleIDs: lookupTitleIDs, preferSwitch2: preferSwitch2) {
            for region in TitleDBRegion.artworkPreferenceOrder {
                guard !Task.isCancelled else {
                    return (nil, existingSlot ?? ArtworkSlotMetadata(qualityTier: .legacyUnverified), nil)
                }
                guard let hit = titleDBHit.hits.first(where: { $0.region == region }),
                      let url = hit.bannerURL else {
                    continue
                }
                guard let imgRes = await transport.fetch(url: url, userAgent: Self.browserUserAgent, timeout: timeout) else {
                    sawTransientError = true
                    continue
                }
                if imgRes.statusCode == 429 || imgRes.statusCode >= 500 {
                    sawTransientError = true
                    continue
                }
                guard imgRes.statusCode == 200,
                      Self.isValidBannerImageData(imgRes.data),
                      let normalized = Self.normalizedJPEGData(imgRes.data),
                      let size = Self.imagePixelSize(normalized) else {
                    continue
                }
                let meta = ArtworkSlotMetadata(
                    source: .titleDB,
                    region: hit.region.artworkRegion,
                    nsuID: hit.nsuID,
                    pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                    qualityTier: .verifiedOfficialHD,
                    fetchedAt: now,
                    lastAttemptAt: now,
                    failureKind: nil,
                    consecutiveFailures: 0,
                    nextRetryAt: nil
                )
                return (normalized, meta, nil)
            }
        }

        // 2. Fallback to api.nlib.cc 1080p -> 720p when regional stores did not produce an official HD banner.
        // Never downgrade an already-verified official HD banner to nlib during a forced refresh hiccup.
        let currentTier = existingSlot?.qualityTier ?? .legacyUnverified
        let allowNlibReplacement = existingBannerURL == nil || currentTier < .nlib || (forceRefresh && currentTier <= .nlib)
        if allowNlibReplacement {
            let nlib = await fetchNlibBannerWithStatus(for: lookupTitleIDs, timeout: timeout)
            if nlib.sawTransientError { sawTransientError = true }
            if let raw = nlib.data,
               let normalized = Self.normalizedJPEGData(raw),
               let size = Self.imagePixelSize(normalized) {
                let failureKind: ArtworkFailureKind = sawTransientError ? .transientError : .notFound
                let failures = sawTransientError ? ((existingSlot?.consecutiveFailures ?? 0) + 1) : 0
                let backoff = ArtworkSlotMetadata.backoffInterval(for: failureKind, consecutiveFailures: failures)
                let meta = ArtworkSlotMetadata(
                    source: .nlib,
                    region: nil,
                    nsuID: nil,
                    pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                    qualityTier: .nlib,
                    fetchedAt: now,
                    lastAttemptAt: now,
                    failureKind: failureKind,
                    consecutiveFailures: failures,
                    nextRetryAt: now.addingTimeInterval(backoff)
                )
                return (normalized, meta, nil)
            }
        }

        // 3. No upgrade found: preserve existing file untouched and record differentiated backoff.
        let failureKind: ArtworkFailureKind = sawTransientError ? .transientError : .notFound
        let failures = sawTransientError ? ((existingSlot?.consecutiveFailures ?? 0) + 1) : 0
        let backoff = ArtworkSlotMetadata.backoffInterval(for: failureKind, consecutiveFailures: failures)
        var preserved = existingSlot ?? ArtworkSlotMetadata(
            source: existingBannerURL != nil ? .legacy : nil,
            qualityTier: .legacyUnverified
        )
        preserved.lastAttemptAt = now
        preserved.failureKind = failureKind
        preserved.consecutiveFailures = failures
        preserved.nextRetryAt = now.addingTimeInterval(backoff)
        let reason = sawTransientError
            ? L("网络连接超时或商店暂时不可用，已保留原有封面。", "Store connection timed out or unavailable. Kept your existing cover.")
            : L("暂未在商店找到新的官方高清封面，已保留原有封面。", "No newer official HD cover found in the store. Kept your existing cover.")
        return (nil, preserved, reason)
    }

    private func fetchCoverOutcome(
        for lookupTitleIDs: [String],
        existingCoverURL: URL?,
        hasLocalIcon: Bool,
        freshBannerData: Data?,
        existingBannerURL: URL?,
        existingSlot: ArtworkSlotMetadata?,
        forceRefresh: Bool,
        timeout: TimeInterval,
        now: Date
    ) async -> (data: Data?, meta: ArtworkSlotMetadata) {
        if hasLocalIcon && existingCoverURL == nil {
            let meta = ArtworkSlotMetadata(
                source: .embedded,
                qualityTier: .embedded,
                fetchedAt: now,
                lastAttemptAt: now,
                failureKind: nil,
                consecutiveFailures: 0,
                nextRetryAt: nil
            )
            return (nil, meta)
        }

        // 1. Structured TitleDB reverse index (1024x1024 official Nintendo CDN square icon).
        var sawTransient = false
        let preferSwitch2 = lookupTitleIDs.contains { $0.hasPrefix("0400") }
        if let titleDBHit = titleDB.lookup(titleIDs: lookupTitleIDs, preferSwitch2: preferSwitch2) {
            for region in TitleDBRegion.artworkPreferenceOrder {
                guard !Task.isCancelled else { break }
                guard let hit = titleDBHit.hits.first(where: { $0.region == region }),
                      let iconURL = hit.iconURL else {
                    continue
                }
                guard let imgRes = await transport.fetch(url: iconURL, userAgent: Self.browserUserAgent, timeout: timeout) else {
                    sawTransient = true
                    continue
                }
                if imgRes.statusCode == 429 || imgRes.statusCode >= 500 {
                    sawTransient = true
                    continue
                }
                if imgRes.statusCode == 200,
                   Self.isValidSquareCoverImageData(imgRes.data),
                   let normalized = Self.normalizedJPEGData(imgRes.data),
                   let size = Self.imagePixelSize(normalized) {
                    let meta = ArtworkSlotMetadata(
                        source: .titleDB,
                        region: hit.region.artworkRegion,
                        nsuID: hit.nsuID,
                        pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                        qualityTier: .verifiedOfficialHD,
                        fetchedAt: now,
                        lastAttemptAt: now,
                        failureKind: nil,
                        consecutiveFailures: 0,
                        nextRetryAt: nil
                    )
                    return (normalized, meta)
                }
            }
        }

        // 2. Fallback to api.nlib.cc square icon (512 -> 256).
        let nlib = await fetchNlibSquareIconWithStatus(for: lookupTitleIDs, timeout: timeout)
        if let raw = nlib.data,
           let normalized = Self.normalizedJPEGData(raw),
           let size = Self.imagePixelSize(normalized) {
            let meta = ArtworkSlotMetadata(
                source: .nlib,
                region: nil,
                nsuID: nil,
                pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                qualityTier: .nlib,
                fetchedAt: now,
                lastAttemptAt: now,
                failureKind: nil,
                consecutiveFailures: 0,
                nextRetryAt: nil
            )
            return (normalized, meta)
        }

        let failureKind: ArtworkFailureKind = (sawTransient || nlib.sawTransientError) ? .transientError : .notFound
        let failures = nlib.sawTransientError ? ((existingSlot?.consecutiveFailures ?? 0) + 1) : 0
        let backoff = ArtworkSlotMetadata.backoffInterval(for: failureKind, consecutiveFailures: failures)

        // Fall back to center-cropping the banner when no genuine 1:1 icon exists (or banner just upgraded a crop).
        // Never downgrade a dedicated 1:1 nlib icon to a banner crop on refresh failure.
        let currentCoverTier = existingSlot?.qualityTier ?? .legacyUnverified
        let canSynthesizeCrop = !hasLocalIcon && (
            existingCoverURL == nil
                || existingSlot?.qualityTier == .fallbackCrop
                || (forceRefresh && freshBannerData != nil && currentCoverTier <= .fallbackCrop)
        )
        if canSynthesizeCrop,
           let bannerBytes = freshBannerData ?? existingBannerURL.flatMap({ try? Data(contentsOf: $0) }),
           let cropped = Self.centerSquareCropJPEG(from: bannerBytes),
           let size = Self.imagePixelSize(cropped) {
            let meta = ArtworkSlotMetadata(
                source: .fallbackCrop,
                region: nil,
                nsuID: nil,
                pixelSize: ArtworkPixelSize(width: size.width, height: size.height),
                qualityTier: .fallbackCrop,
                fetchedAt: now,
                lastAttemptAt: now,
                failureKind: failureKind,
                consecutiveFailures: failures,
                nextRetryAt: now.addingTimeInterval(backoff)
            )
            return (cropped, meta)
        }

        var preserved = existingSlot ?? ArtworkSlotMetadata(
            source: existingCoverURL != nil ? .legacy : nil,
            qualityTier: .legacyUnverified
        )
        preserved.lastAttemptAt = now
        preserved.failureKind = failureKind
        preserved.consecutiveFailures = failures
        preserved.nextRetryAt = now.addingTimeInterval(backoff)
        return (nil, preserved)
    }

    private func fetchNlibBannerWithStatus(
        for lookupTitleIDs: [String],
        timeout: TimeInterval
    ) async -> (data: Data?, url: URL?, sawTransientError: Bool) {
        var sawTransient = false
        for tid in lookupTitleIDs {
            let candidates = [
                "https://api.nlib.cc/nx/\(tid)/banner/1080p",
                "https://api.nlib.cc/nx/\(tid)/banner/720p",
            ]
            for raw in candidates {
                guard !Task.isCancelled else { return (nil, nil, sawTransient) }
                guard let url = URL(string: raw) else { continue }
                guard let res = await transport.fetch(url: url, userAgent: nil, timeout: timeout) else {
                    sawTransient = true
                    continue
                }
                if res.statusCode == 429 || res.statusCode >= 500 {
                    sawTransient = true
                    continue
                }
                if res.statusCode == 200, Self.isValidBannerImageData(res.data) {
                    return (res.data, url, sawTransient)
                }
            }
        }
        return (nil, nil, sawTransient)
    }

    private func fetchNlibSquareIconWithStatus(
        for lookupTitleIDs: [String],
        timeout: TimeInterval
    ) async -> (data: Data?, url: URL?, sawTransientError: Bool) {
        var sawTransient = false
        for tid in lookupTitleIDs {
            let candidates = [
                "https://api.nlib.cc/nx/\(tid)/icon/512",
                "https://api.nlib.cc/nx/\(tid)/icon/256",
                "https://api.nlib.cc/nx/\(tid)/icon",
            ]
            for raw in candidates {
                guard !Task.isCancelled else { return (nil, nil, sawTransient) }
                guard let url = URL(string: raw) else { continue }
                guard let res = await transport.fetch(url: url, userAgent: nil, timeout: timeout) else {
                    sawTransient = true
                    continue
                }
                if res.statusCode == 429 || res.statusCode >= 500 {
                    sawTransient = true
                    continue
                }
                if res.statusCode == 200, Self.isValidSquareCoverImageData(res.data) {
                    return (res.data, url, sawTransient)
                }
            }
        }
        return (nil, nil, sawTransient)
    }
}
