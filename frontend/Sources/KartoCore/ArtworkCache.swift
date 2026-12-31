// Adapted in part from LNPANDY/NX2Apple `BannerCache.swift` and `NintendoStoreBanner.swift` (MIT License;
// see THIRD_PARTY_LICENSES.md and NOTICE), retargeted to Karto's isolated `library/covers/` cache.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Supported Nintendo eShop regions for verified automatic artwork lookup (ordered by preference).
/// KR is intentionally excluded from automatic lookup because Nintendo KR redirects Switch 1/2 IDs
/// to generic catalog pages (`.../kr/games/switch2/`) with HTTP 200 and a generic `sns.png` image.
public enum ArtworkRegion: String, CaseIterable, Codable, Equatable, Sendable {
    case hk = "HK"
    case us = "US"
    case jp = "JP"
    case gb = "GB"
    case cn = "CN"

    public static let defaultOrder: [ArtworkRegion] = [.hk, .us, .jp, .gb]
}

/// Verified Nintendo regional product page identity parsed after redirect.
public struct VerifiedStorePage: Equatable, Sendable {
    public let region: ArtworkRegion
    public let finalURL: URL
    public let nsuID: String?

    public init(region: ArtworkRegion, finalURL: URL, nsuID: String?) {
        self.region = region
        self.finalURL = finalURL
        self.nsuID = nsuID
    }
}

/// Local file URLs for a game's cached square cover art and 16:9 widescreen hero backdrop.
public struct GameArtworkFiles: Equatable, Sendable {
    public let coverURL: URL?
    public let bannerURL: URL?

    public init(coverURL: URL?, bannerURL: URL?) {
        self.coverURL = coverURL
        self.bannerURL = bannerURL
    }

    public var isComplete: Bool {
        coverURL != nil && bannerURL != nil
    }
}

public protocol ArtworkTransport: Sendable {
    func fetch(url: URL, userAgent: String?, timeout: TimeInterval) async -> (data: Data, statusCode: Int, finalURL: URL)?
}

public struct URLSessionArtworkTransport: ArtworkTransport {
    public init() {}

    public func fetch(url: URL, userAgent: String?, timeout: TimeInterval) async -> (data: Data, statusCode: Int, finalURL: URL)? {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        if let ua = userAgent {
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
        }
        req.setValue("zh-HK,zh-TW;q=0.9,zh-CN;q=0.8,en-US;q=0.7", forHTTPHeaderField: "Accept-Language")
        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { return nil }
            let finalURL = http.url ?? url
            return (data, http.statusCode, finalURL)
        } catch {
            return nil
        }
    }
}

/// Fetches, validates, normalizes, and caches both 1:1 square covers (`<TID>-cover.jpg`) and
/// 16:9 widescreen backdrops (`<TID>-banner.jpg`) into Karto's isolated `library/covers/` directory.
public struct ArtworkCache: Sendable {
    public static let browserUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private static let allowedImageHosts: Set<String> = [
        "api.nlib.cc",
        "assets.nintendo.com",
        "img-eshop.cdn.nintendo.net",
        "www.nintendo.com",
        "store.nintendo.com.hk",
        "store-jp.nintendo.com",
        "ec.nintendo.com",
        "fs-prod-cdn.nintendo-europe.com",
        "cdn01.nintendo-europe.com",
        "cdn02.nintendo-europe.com",
        "cdn03.nintendo-europe.com",
    ]

    private static let genericPlaceholderTokens: [String] = [
        "/sns.png",
        "/sns.jpg",
        "/sns.jpeg",
        "og-default",
        "og_default",
        "default-share",
        "default_share",
        "default_og",
        "nintendo-logo",
        "nintendo_logo",
        "site-logo",
        "site_logo",
        "brand-logo",
        "noimage",
        "no-image",
        "no_image",
        "placeholder",
        "/common/img/",
        "/shared/img/",
    ]

    private static let errorTitleMarkers: [String] = [
        "404",
        "page not found",
        "not found",
        "お探しのページは見つかりません",
        "ページが見つかりません",
        "找不到頁面",
        "找不到页面",
        "error | nintendo",
    ]

    public let paths: KartoPaths
    public let transport: any ArtworkTransport
    public let titleDB: TitleDBStore

    public init(
        paths: KartoPaths = .resolved(),
        transport: any ArtworkTransport = URLSessionArtworkTransport(),
        titleDB: TitleDBStore? = nil
    ) {
        self.paths = paths
        self.transport = transport
        self.titleDB = titleDB ?? TitleDBStore(
            paths: paths,
            transport: (transport is URLSessionArtworkTransport)
                ? URLSessionTitleDBTransport()
                : DisabledTitleDBTransport()
        )
    }

    /// Reads already-cached cover & banner paths from disk without network I/O.
    public func cachedFiles(
        for titleID: String,
        lookupTitleIDs: [String]? = nil,
        fileManager: FileManager = .default
    ) -> GameArtworkFiles {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else {
            return GameArtworkFiles(coverURL: nil, bannerURL: nil)
        }
        let lookup = normalizedLookupIDs(primary: tid, extra: lookupTitleIDs)
        let cover = findCachedFile(prefix: "\(tid)-cover", fileManager: fileManager)
            ?? lookup.lazy.compactMap { findSeedIcon(for: $0, fileManager: fileManager) }.first
            ?? findCachedFile(prefix: "\(tid)-embedded", fileManager: fileManager)
        let banner = findCachedFile(prefix: "\(tid)-banner", fileManager: fileManager)
        return GameArtworkFiles(coverURL: cover, bannerURL: banner)
    }

    /// Fetches missing or upgradeable widescreen banner and/or square cover for `titleID`, persisting normalized
    /// JPEGs and `<TID>-meta.json` atomically. Existing cached files are preserved untouched on failure.
    public func fetchMissingArtwork(
        for titleID: String,
        lookupTitleIDs: [String]? = nil,
        forceRefresh: Bool = false,
        timeout: TimeInterval = 10,
        now: Date = Date()
    ) async -> GameArtworkFiles {
        guard let draft = await prepareArtworkFetch(
            for: titleID,
            lookupTitleIDs: lookupTitleIDs,
            forceRefresh: forceRefresh,
            timeout: timeout,
            now: now
        ) else {
            return GameArtworkFiles(coverURL: nil, bannerURL: nil)
        }
        guard !Task.isCancelled else {
            return cachedFiles(for: titleID, lookupTitleIDs: lookupTitleIDs)
        }
        return commitArtworkFetch(draft, lookupTitleIDs: lookupTitleIDs).files
    }

    func normalizedLookupIDs(primary: String, extra: [String]?) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for raw in (extra ?? []) + [primary] {
            guard let norm = try? BrandConfig.normalizeTitleID(raw),
                  seen.insert(norm).inserted else { continue }
            result.append(norm)
        }
        return result.isEmpty ? [primary] : result
    }

    func findCachedFile(prefix: String, fileManager: FileManager) -> URL? {
        for ext in ["jpg", "png", "jpeg", "webp"] {
            let candidate = paths.coversDirectory.appendingPathComponent("\(prefix).\(ext)", isDirectory: false)
            if fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    /// Reads extracted official icon from `build-seeds/<TID>/extract/<pkg_ver>/` (falling back to descending
    /// `extract/v*/` and legacy root paths), preferring Chinese icons over English when present.
    public func findSeedIcon(for tid: String, fileManager: FileManager = .default) -> URL? {
        guard let seedDir = try? paths.buildSeedDirectory(for: tid),
              fileManager.fileExists(atPath: seedDir.path) else { return nil }
        let searchDirs = GameImportMetadata.seedExtractDirectories(in: seedDir, fileManager: fileManager)
        let iconNames = [
            "icon_SimplifiedChinese.dat",
            "icon_TraditionalChinese.dat",
            "icon.jpg",
            "icon.png",
            "icon_AmericanEnglish.dat",
        ]
        for dir in searchDirs {
            for name in iconNames {
                let candidate = dir.appendingPathComponent(name, isDirectory: false)
                if fileManager.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return nil
    }

    func saveNormalizedJPEG(_ data: Data, filename: String) -> URL? {
        guard let normalized = Self.normalizedJPEGData(data) else { return nil }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: paths.coversDirectory, withIntermediateDirectories: true)
            let dest = paths.coversDirectory.appendingPathComponent(filename, isDirectory: false)
            try normalized.write(to: dest, options: [.atomic])
            return dest
        } catch {
            return nil
        }
    }

    // MARK: - Anti-Misattribution Verification & Parsing

    public static func isAllowedImageURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return allowedImageHosts.contains(host)
            || host.hasSuffix(".nintendo.com")
            || host.hasSuffix(".nintendo.net")
            || host.hasSuffix(".nintendo-europe.com")
    }

    public static func isGenericPlaceholderImageURL(_ url: URL) -> Bool {
        let lower = url.absoluteString.lowercased()
        return genericPlaceholderTokens.contains { lower.contains($0) }
    }

    /// Rule 1 & 2: Verifies that a Nintendo store redirect landed on a real regional product page
    /// rather than a homepage, catalog listing (e.g., `/kr/games/switch2/`), search page, or soft-404.
    public static func verifyStoreProductPage(
        region: ArtworkRegion,
        finalURL: URL,
        html: String
    ) -> VerifiedStorePage? {
        guard finalURL.scheme?.lowercased() == "https",
              let host = finalURL.host?.lowercased() else {
            return nil
        }

        if let title = extractHTMLTitle(from: html)?.lowercased(),
           errorTitleMarkers.contains(where: { title.contains($0) }) {
            return nil
        }

        let path = finalURL.path
        switch region {
        case .hk:
            if host == "ec.nintendo.com",
               let nsuID = firstCapture(in: path, pattern: #"^/[Hh][Kk]/[A-Za-z_-]+/titles/([0-9]{14})/?$"#) {
                return VerifiedStorePage(region: .hk, finalURL: finalURL, nsuID: nsuID)
            }
            if host == "store.nintendo.com.hk",
               let nsuID = firstCapture(in: path, pattern: #"^/([0-9]{14})/?$"#) {
                return VerifiedStorePage(region: .hk, finalURL: finalURL, nsuID: nsuID)
            }
            return nil

        case .us:
            guard host == "www.nintendo.com" || host == "nintendo.com" else { return nil }
            guard firstCapture(in: path, pattern: #"^/us/store/products/([A-Za-z0-9][A-Za-z0-9_-]*)/?$"#) != nil else {
                return nil
            }
            let nsuID = extractUSNextDataPrimaryNsuID(from: html)
            return VerifiedStorePage(region: .us, finalURL: finalURL, nsuID: nsuID)

        case .jp:
            guard host == "store-jp.nintendo.com" else { return nil }
            guard let itemID = firstCapture(in: path, pattern: #"^/(?:item|list)/software/([A-Za-z0-9_]+)(?:\.html)?/?$"#) else {
                return nil
            }
            return VerifiedStorePage(region: .jp, finalURL: finalURL, nsuID: itemID)

        case .gb:
            guard host == "www.nintendo.com" || host == "nintendo.com" else { return nil }
            guard let pageID = firstCapture(in: path, pattern: #"^/en-gb/Games/[^/]+/.+-([0-9]+)\.html$"#) else {
                return nil
            }
            let queryNsuID = URLComponents(url: finalURL, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first(where: { $0.name.lowercased() == "nsuid" })?
                .value
            return VerifiedStorePage(region: .gb, finalURL: finalURL, nsuID: queryNsuID ?? pageID)

        case .cn:
            return nil
        }
    }

    /// Rule 2, 3 & 4: Extracts ONLY the primary product's own banner URL from a verified Nintendo store page,
    /// rejecting generic site logos and preventing related/recommended games' assets from being captured.
    public static func extractVerifiedNintendoStoreBannerURL(
        from html: String,
        finalURL: URL,
        region: ArtworkRegion
    ) -> (url: URL, nsuID: String?)? {
        guard let page = verifyStoreProductPage(region: region, finalURL: finalURL, html: html) else {
            return nil
        }

        let ogURL = extractOpenGraphImageURL(from: html)

        switch region {
        case .us:
            let nextData = extractUSNextDataPrimaryProduct(from: html)
            let primaryNsuID = nextData.nsuID ?? page.nsuID ?? ogURL.flatMap(extractAssetsNsuID(from:))

            // If __NEXT_DATA__ names a concrete primary nsuid, reject any og:image tied to a different product.
            if let expected = nextData.nsuID,
               let og = ogURL,
               let ogNsuID = extractAssetsNsuID(from: og),
               ogNsuID != expected {
                return nil
            }

            let candidates: [URL] = [
                nextData.imageURL,
                primaryNsuID.flatMap { extractScopedUnpaddedAssetsURL(from: html, nsuID: $0) },
                ogURL,
            ].compactMap { $0 }

            for candidate in candidates {
                guard isAllowedImageURL(candidate), !isGenericPlaceholderImageURL(candidate) else { continue }
                if let expected = nextData.nsuID,
                   let imgNsuID = extractAssetsNsuID(from: candidate),
                   imgNsuID != expected {
                    continue
                }
                return (candidate, primaryNsuID)
            }
            return nil

        case .jp:
            guard let og = ogURL, isAllowedImageURL(og), !isGenericPlaceholderImageURL(og) else { return nil }
            // Verify JP Demandware heroBanner product ID matches the redirected software item ID when present.
            if let expected = page.nsuID,
               let imgItemID = firstCapture(in: og.path, pattern: #"/products/([A-Za-z0-9_]+)/"#),
               imgItemID.caseInsensitiveCompare(expected) != .orderedSame {
                return nil
            }
            return (og, page.nsuID)

        case .hk, .gb:
            guard let og = ogURL, isAllowedImageURL(og), !isGenericPlaceholderImageURL(og) else { return nil }
            return (og, page.nsuID)

        case .cn:
            return nil
        }
    }

    /// Extracts primary `og:image` (upgrading padded `b_white`/`c_lpad` assets only within the same product `nsuid`).
    /// For live network fetches, prefer `extractVerifiedNintendoStoreBannerURL(from:finalURL:region:)`.
    public static func extractNintendoStoreBannerURL(from html: String) -> URL? {
        guard let og = extractOpenGraphImageURL(from: html),
              isAllowedImageURL(og),
              !isGenericPlaceholderImageURL(og) else {
            return nil
        }
        let raw = og.absoluteString
        if (raw.contains("b_white") || raw.contains("c_lpad")),
           let nsuID = extractAssetsNsuID(from: og),
           let unpadded = extractScopedUnpaddedAssetsURL(from: html, nsuID: nsuID) {
            return unpadded
        }
        return og
    }

    private static func extractOpenGraphImageURL(from html: String) -> URL? {
        // Matches `<meta ... property="og:image" ... content="\nhttps://...">` in any attribute order.
        let patterns = [
            #"<meta[^>]+property=["']og:image["'][^>]+content=["']\s*(https://[^"'\s]+)\s*["']"#,
            #"<meta[^>]+content=["']\s*(https://[^"'\s]+)\s*["'][^>]+property=["']og:image["']"#,
        ]
        for pattern in patterns {
            guard let raw = firstCapture(in: html, pattern: pattern, options: [.caseInsensitive]) else { continue }
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: cleaned) {
                return url
            }
        }
        return nil
    }

    private static func extractAssetsNsuID(from url: URL) -> String? {
        firstCapture(in: url.absoluteString, pattern: #"/store/software/switch2?/([0-9]{10,})/"#)
    }

    /// Searches ONLY for an unpadded rendition belonging to the exact verified `nsuID` (never unrelated products).
    private static func extractScopedUnpaddedAssetsURL(from html: String, nsuID: String) -> URL? {
        let escaped = NSRegularExpression.escapedPattern(for: nsuID)
        let pattern = #"https://assets\.nintendo\.com/image/upload/[^"'\s<>]*/store/software/switch2?/"# + escaped + #"/[0-9a-f]{32,}"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        for match in matches {
            let raw = ns.substring(with: match.range)
            if raw.contains("b_white") || raw.contains("c_lpad") { continue }
            if let url = URL(string: raw), isAllowedImageURL(url), !isGenericPlaceholderImageURL(url) {
                return url
            }
        }
        return nil
    }

    private static func extractUSNextDataPrimaryNsuID(from html: String) -> String? {
        extractUSNextDataPrimaryProduct(from: html).nsuID
    }

    private static func extractUSNextDataPrimaryProduct(from html: String) -> (nsuID: String?, imageURL: URL?) {
        guard let jsonText = firstCapture(
            in: html,
            pattern: #"<script[^>]+id=["']__NEXT_DATA__["'][^>]*>(.*?)</script>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ),
              let data = jsonText.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let props = root["props"] as? [String: Any],
              let pageProps = props["pageProps"] as? [String: Any] else {
            return (nil, nil)
        }

        let analytics = pageProps["analytics"] as? [String: Any]
        let product = (pageProps["product"] as? [String: Any])
            ?? (analytics?["product"] as? [String: Any])
        guard let product else { return (nil, nil) }

        let nsuID: String?
        if let str = product["nsuid"] as? String, !str.isEmpty {
            nsuID = str
        } else if let num = product["nsuid"] as? NSNumber {
            nsuID = num.stringValue
        } else {
            nsuID = nil
        }

        var imageURL: URL?
        for key in ["productImage", "heroImage", "boxart"] {
            if let raw = product[key] as? String {
                let candidate = raw.hasPrefix("https://")
                    ? URL(string: raw)
                    : URL(string: "https://assets.nintendo.com/image/upload/c_fill,w_1200/q_auto/f_auto/\(raw.trimmingCharacters(in: CharacterSet(charactersIn: "/")))")
                if let candidate, isAllowedImageURL(candidate), !isGenericPlaceholderImageURL(candidate) {
                    imageURL = candidate
                    break
                }
            }
        }
        return (nsuID, imageURL)
    }

    private static func extractHTMLTitle(from html: String) -> String? {
        firstCapture(in: html, pattern: #"<title[^>]*>(.*?)</title>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstCapture(
        in text: String,
        pattern: String,
        options: NSRegularExpression.Options = []
    ) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        let range = match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound
            ? match.range(at: 1)
            : match.range
        return ns.substring(with: range)
    }

    // MARK: - Image Validation & Processing

    public static func imagePixelSize(_ data: Data, maxBytes: Int = 16 * 1024 * 1024) -> (width: Int, height: Int)? {
        guard data.count >= 12, data.count <= maxBytes else { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil),
              cg.width > 0, cg.height > 0 else {
            return nil
        }
        return (cg.width, cg.height)
    }

    public static func isValidImageData(_ data: Data) -> Bool {
        imagePixelSize(data) != nil
    }

    /// Rule 4 pixel gate for 16:9 / widescreen hero banners (rejects square icons, tiny logos, and vertical strips).
    public static func isValidBannerImageData(_ data: Data) -> Bool {
        guard let size = imagePixelSize(data), size.width >= 640, size.height >= 240 else {
            return false
        }
        let ratio = Double(size.width) / Double(size.height)
        return ratio >= 1.35 && ratio <= 3.5
    }

    /// Rule 4 pixel gate for 1:1 square cover icons.
    public static func isValidSquareCoverImageData(_ data: Data) -> Bool {
        guard let size = imagePixelSize(data), size.width >= 128, size.height >= 128 else {
            return false
        }
        let ratio = Double(size.width) / Double(size.height)
        return ratio >= 0.75 && ratio <= 1.35
    }

    public static func normalizedJPEGData(_ data: Data, quality: CGFloat = 0.92) -> Data? {
        guard imagePixelSize(data) != nil else { return nil }
        let bytes = [UInt8](data.prefix(3))
        if bytes.count == 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
            return data
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest), out.length > 0 else { return nil }
        return out as Data
    }

    /// Synthesizes a clean 1:1 center-cropped cover JPEG from a 16:9 banner when no dedicated square icon exists (e.g. Switch 2).
    public static func centerSquareCropJPEG(from data: Data, targetSize: Int = 512) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let side = min(cg.width, cg.height)
        guard side >= 64 else { return nil }
        let rect = CGRect(x: (cg.width - side) / 2, y: (cg.height - side) / 2, width: side, height: side)
        guard let cropped = cg.cropping(to: rect) else { return nil }

        let outSide = min(side, targetSize)
        guard let ctx = CGContext(
            data: nil, width: outSide, height: outSide,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: outSide, height: outSide))
        guard let scaled = ctx.makeImage() else { return nil }

        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, scaled, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(dest), out.length > 0 else { return nil }
        return out as Data
    }
}
