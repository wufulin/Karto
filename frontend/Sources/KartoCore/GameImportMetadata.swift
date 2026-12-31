// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Compression
import Foundation

/// Only reads local names, icons and public identifiers; container validation stays with the export engine.
public struct GameImportMetadata: Sendable {
    public private(set) var title: String?
    public private(set) var englishTitle: String?
    public private(set) var coverURL: URL?
    public private(set) var embeddedIcon: Data?

    public init(for group: GroupedGameInput, fileManager: FileManager = .default) {
        for item in group.items where item.role == .base || item.role == .seedOrContainer {
            switch item.kind {
            case .decryptedDumpFolder:
                let roots = [item.url, item.url.appendingPathComponent("base", isDirectory: true)]
                readFolderMetadata(in: roots, fileManager: fileManager)
            case .kartoBuildSeed:
                let roots = Self.seedExtractDirectories(in: item.url, fileManager: fileManager)
                readFolderMetadata(in: roots, fileManager: fileManager)
            case .switch2Nup, .switch1BaseOrPackage:
                if item.kind == .switch2Nup, let fields = Self.inspectNup(item.url, readMetadata: true) {
                    title = title ?? fields.title
                    englishTitle = englishTitle ?? fields.englishTitle
                    embeddedIcon = embeddedIcon ?? fields.icon
                }
                // The image decoder can still use the sidecar when an embedded icon is damaged.
                coverURL = coverURL ?? Self.image(in: item.url.deletingLastPathComponent(), stems: [
                    item.url.deletingPathExtension().lastPathComponent,
                    group.baseTitleID,
                    group.programID,
                    group.applicationID,
                    group.displayName,
                ])
            case .unknown: break
            }
            if coverURL != nil || embeddedIcon != nil { break }
        }
    }

    private mutating func readFolderMetadata(in roots: [URL], fileManager: FileManager) {
        for root in roots {
            if title == nil || englishTitle == nil,
               let nacpData = Self.readNacpPrefix(at: root.appendingPathComponent("control.nacp", isDirectory: false)) {
                title = title ?? Self.localizedTitle(nacpData)
                englishTitle = englishTitle ?? Self.englishTitle(nacpData)
            }
            coverURL = coverURL ?? Self.image(in: root, stems: [
                "icon_SimplifiedChinese", "icon_TraditionalChinese", "icon", "icon_AmericanEnglish", "cover", "banner",
            ])
        }
    }

    /// Resolves ordered extraction directories inside a Karto build seed:
    /// 1. `extract/<pkg_ver>` declared in `seed.json`
    /// 2. `extract/v*` directories sorted by numeric version descending
    /// 3. legacy root and `base/` fallback
    public static func seedExtractDirectories(in seedDir: URL, fileManager: FileManager = .default) -> [URL] {
        var dirs: [URL] = []
        var seen = Set<String>()
        func appendIfPresent(_ url: URL) {
            let std = url.standardizedFileURL
            if seen.insert(std.path).inserted, fileManager.fileExists(atPath: std.path) {
                dirs.append(std)
            }
        }

        let extractRoot = seedDir.appendingPathComponent("extract", isDirectory: true)
        if let manifestData = try? Data(contentsOf: seedDir.appendingPathComponent("seed.json", isDirectory: false)),
           let obj = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
           let pkgVer = obj["pkg_ver"] as? String, !pkgVer.isEmpty {
            appendIfPresent(extractRoot.appendingPathComponent(pkgVer, isDirectory: true))
        }

        if let children = try? fileManager.contentsOfDirectory(
            at: extractRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            let versionDirs = children.filter { url in
                (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                    && url.lastPathComponent.hasPrefix("v")
            }.sorted { lhs, rhs in
                let lNum = UInt64(lhs.lastPathComponent.dropFirst()) ?? 0
                let rNum = UInt64(rhs.lastPathComponent.dropFirst()) ?? 0
                if lNum != rNum { return lNum > rNum }
                return lhs.lastPathComponent > rhs.lastPathComponent
            }
            for dir in versionDirs {
                appendIfPresent(dir)
            }
        }

        appendIfPresent(seedDir)
        appendIfPresent(seedDir.appendingPathComponent("base", isDirectory: true))
        return dirs
    }

    private static func image(in directory: URL, stems: [String]) -> URL? {
        var seen = Set<String>()
        for stem in stems where !stem.contains("/") && !stem.isEmpty && seen.insert(stem).inserted {
            for ext in ["jpg", "jpeg", "png", "webp", "avif", "heic", "dat"] {
                let url = directory.appendingPathComponent(stem + "." + ext, isDirectory: false)
                if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                    return url
                }
            }
        }
        return nil
    }

    private static func readNacpPrefix(at url: URL) -> Data? {
        guard let control = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? control.close() }
        return try? control.read(upToCount: 0x4000)
    }

    // MARK: - NACP Parsing (Uncompressed 16-slot & New-SDK Raw-Deflate 32-slot)

    /// Expands the NACP title area. Newer Switch SDKs (e.g., Mario 1.2.1+) compress the 0x3000-byte title table
    /// as `[u16 compressedSize][raw deflate stream]` inflating to exactly 32 * 0x300 = 0x6000 bytes.
    public static func decodedNacpTitleArea(_ control: Data) -> Data {
        if control.count >= 4 {
            let compressedSize = Int(control.uint16(0))
            if compressedSize > 0, compressedSize <= 0x2FFE, 2 + compressedSize <= control.count {
                let payload = control.subdata(in: 2..<(2 + compressedSize))
                if let inflated = inflateRawDeflate(payload, expectedExactSize: 0x6000) {
                    return inflated
                }
            }
        }
        return control.prefix(0x3000)
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedExactSize: Int) -> Data? {
        // Bound output to expectedExactSize + 1 to reject decompression bombs and verify exact length.
        let capacity = expectedExactSize + 1
        var out = Data(count: capacity)
        let decodedCount: Int = compressed.withUnsafeBytes { srcRaw in
            guard let srcPtr = srcRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return out.withUnsafeMutableBytes { dstRaw in
                guard let dstPtr = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstPtr,
                    capacity,
                    srcPtr,
                    compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard decodedCount == expectedExactSize else { return nil }
        out.count = decodedCount
        return out
    }

    /// Reads localized title from NACP (prefers Simplified Chinese -> Traditional Chinese -> English -> others).
    public static func localizedTitle(_ control: Data) -> String? {
        let area = decodedNacpTitleArea(control)
        let slotCount = area.count / 0x300
        let preferred = [14, 13, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 15]
        let extra = slotCount > 16 ? Array(16..<slotCount) : []
        for slot in preferred + extra where slot < slotCount {
            if let name = readNacpSlotTitle(area, slot: slot) {
                return name
            }
        }
        return nil
    }

    /// Reads English title from NACP (American English -> British English).
    public static func englishTitle(_ control: Data) -> String? {
        let area = decodedNacpTitleArea(control)
        let slotCount = area.count / 0x300
        for slot in [0, 1] where slot < slotCount {
            if let name = readNacpSlotTitle(area, slot: slot) {
                return name
            }
        }
        return nil
    }

    private static func readNacpSlotTitle(_ area: Data, slot: Int) -> String? {
        let start = slot * 0x300
        guard start + 0x200 <= area.count else { return nil }
        let field = area[start..<(start + 0x200)].prefix { $0 != 0 }
        guard let name = String(data: field, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty,
              name.rangeOfCharacter(from: .controlCharacters) == nil else {
            return nil
        }
        return name
    }

    /// Reads `(ownerID: SaveDataOwnerId, aocBaseID: AddOnContentBaseId)` from NACP offset `0x3070`.
    public static func nacpIDs(_ control: Data) -> (ownerID: String?, aocBaseID: String?) {
        guard control.count >= 0x3080 else { return (nil, nil) }
        let aoc = control.titleID(0x3070)
        let owner = control.titleID(0x3078)
        return (owner, aoc)
    }

    // MARK: - Dump Folder Identity (`main.npdm` + `control.nacp`)

    static func dumpTitleID(_ url: URL) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let header = file.block(0, count: 0x78), header.starts(with: "META".utf8),
              header.uint32(0x74) >= 0x18,
              let access = file.block(UInt64(header.uint32(0x70)), count: 0x18),
              access.starts(with: "ACI0".utf8) else { return nil }
        return access.titleID(0x10)
    }

    /// Extracts full executable identity for a decrypted dump folder (`main.npdm` + optional `control.nacp`).
    /// Executable programs are never run through DLC subtraction (`- 0x1000`).
    static func dumpIdentity(folder: URL, npdmURL: URL) -> (
        applicationID: String,
        programID: String,
        artworkTitleID: String,
        programIndex: Int?
    )? {
        guard let pid = dumpTitleID(npdmURL),
              let pidVal = UInt64(pid, radix: 16) else {
            return nil
        }
        let low12 = Int(pidVal & 0xFFF)
        let maskedBase = String(format: "%016llX", pidVal & ~UInt64(0xFFF))

        let nacpRoots = [folder, folder.appendingPathComponent("base", isDirectory: true)]
        var ownerID: String?
        for root in nacpRoots {
            if let nacpData = readNacpPrefix(at: root.appendingPathComponent("control.nacp", isDirectory: false)) {
                ownerID = nacpIDs(nacpData).ownerID
                if ownerID != nil { break }
            }
        }
        let appID = ownerID ?? maskedBase
        let progIndex: Int? = (low12 > 0 && low12 != 0x800) ? low12 : nil
        return (
            applicationID: appID,
            programID: pid,
            artworkTitleID: pid,
            programIndex: progIndex
        )
    }

    // MARK: - NUP v1 Identity & Metadata (`pack_nup.py` multi-program & Switch 2 Edition aware)

    struct NupInspection {
        let applicationID: String
        let programID: String
        let artworkTitleID: String
        let programIndex: Int?
        var title: String?
        var englishTitle: String?
        var icon: Data?
    }

    static func nupTitleID(_ url: URL) -> String? {
        inspectNup(url, readMetadata: false)?.programID
    }

    static func inspectNup(_ url: URL, readMetadata: Bool) -> NupInspection? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let header = file.block(0, count: 128), header.starts(with: "NUP\u{1}".utf8) else { return nil }
        let count = header.uint32(72)
        let toc = header.uint64(8)
        guard (1...4096).contains(count), toc >= 128, toc <= UInt16.max,
              let table = file.block(toc, count: 48 + count * 64),
              table.starts(with: "TOC\u{1}".utf8), table.uint32(4) == count
        else { return nil }

        let minMetaOffset = toc + UInt64(table.count)
        let records = Array(stride(from: 48, to: table.count, by: 64))

        struct ParsedRecord {
            let offset: Int
            let kind: UInt8 // 0 = BASE, 1 = UPDATE, 2 = DLC
            let rawID: String?
            let programID: String?
            let programIndex: Int?
            let metaOffset: UInt64
            let metaSize: Int
        }

        let parsed: [ParsedRecord] = records.map { rec in
            let kind = table[rec + 24]
            let rawID = table.titleID(rec)
            var pid: String? = rawID
            var idx: Int?
            if let raw = rawID, let val = UInt64(raw, radix: 16), kind == 0 || kind == 1 {
                // Updates carry bit 0x800 (e.g. ...800 -> ...000, ...801 -> ...001); preserve program index in low 11 bits.
                let normalizedVal = (kind == 1 && (val & 0x800) != 0) ? (val & ~UInt64(0x800)) : val
                pid = String(format: "%016llX", normalizedVal)
                let low12 = Int(normalizedVal & 0xFFF)
                idx = low12
            }
            return ParsedRecord(
                offset: rec,
                kind: kind,
                rawID: rawID,
                programID: pid,
                programIndex: idx,
                metaOffset: table.uint64(rec + 32),
                metaSize: table.uint32(rec + 40)
            )
        }

        func readRecordMeta(_ rec: ParsedRecord) -> Data? {
            guard rec.metaSize > 0, rec.metaSize <= 12 * 1024 * 1024,
                  rec.metaOffset >= minMetaOffset, rec.metaOffset <= Int64.max else { return nil }
            return file.block(rec.metaOffset, count: rec.metaSize)
        }

        let programRecords = parsed.filter { ($0.kind == 0 || $0.kind == 1) && $0.programID != nil }
        let dummyBases = parsed.filter { $0.kind == 0 && $0.programID == nil }
        guard !programRecords.isEmpty else { return nil }

        // Group by programID and read optional NACP SaveDataOwnerId to match pack_nup.py:402-420.
        var byProgram: [String: [ParsedRecord]] = [:]
        for rec in programRecords {
            if let pid = rec.programID {
                byProgram[pid, default: []].append(rec)
            }
        }

        var metaCache: [Int: Data] = [:]
        func cachedMeta(_ rec: ParsedRecord) -> Data? {
            if let hit = metaCache[rec.offset] { return hit }
            guard let data = readRecordMeta(rec) else { return nil }
            metaCache[rec.offset] = data
            return data
        }

        var ownerByProgram: [String: String] = [:]
        for (pid, recs) in byProgram {
            var foundOwner: String?
            for rec in recs {
                if let m = cachedMeta(rec), let nacp = extractNacpFromNupTLV(m),
                   let owner = nacpIDs(nacp).ownerID {
                    foundOwner = owner
                    break
                }
            }
            if foundOwner == nil {
                for dummy in dummyBases {
                    if let m = cachedMeta(dummy), let nacp = extractNacpFromNupTLV(m),
                       let owner = nacpIDs(nacp).ownerID {
                        foundOwner = owner
                        break
                    }
                }
            }
            ownerByProgram[pid] = foundOwner ?? GameIdentity.maskLow12Bits(pid) ?? pid
        }

        let distinctPrograms = byProgram.keys.sorted { lhs, rhs in
            let lIdx = (UInt64(lhs, radix: 16) ?? 0) & 0xFFF
            let rIdx = (UInt64(rhs, radix: 16) ?? 0) & 0xFFF
            if lIdx != rIdx { return lIdx < rIdx }
            return lhs < rhs
        }

        // Same-family multi-program (e.g. 3D All-Stars: all (pid & ~0xFFF) == owner) picks lowest index (0);
        // Cross-generation Switch 2 Edition (0100...000 + 0400...001 sharing owner 0100...000) picks highest index (Switch 2).
        let isSameFamilyMultiProgram = distinctPrograms.count > 1 && distinctPrograms.allSatisfy { pid in
            GameIdentity.maskLow12Bits(pid) == ownerByProgram[pid]
        }
        let selectedProgramID = isSameFamilyMultiProgram
            ? distinctPrograms.first!
            : distinctPrograms.last!

        let selectedAppID = ownerByProgram[selectedProgramID] ?? GameIdentity.maskLow12Bits(selectedProgramID) ?? selectedProgramID
        let selectedLow12 = Int((UInt64(selectedProgramID, radix: 16) ?? 0) & 0xFFF)
        let selectedProgIndex: Int? = (selectedLow12 > 0) ? selectedLow12 : nil

        var result = NupInspection(
            applicationID: selectedAppID,
            programID: selectedProgramID,
            artworkTitleID: selectedProgramID,
            programIndex: selectedProgIndex,
            title: nil,
            englishTitle: nil,
            icon: nil
        )
        guard readMetadata else { return result }

        // Read metadata starting with selected program's records (update then base, or base then update), then sibling/dummy fallbacks.
        let selectedRecs = (byProgram[selectedProgramID] ?? []).sorted { $0.kind < $1.kind }
        let otherRecs = programRecords.filter { $0.programID != selectedProgramID } + dummyBases
        var preferredLocalizedIcon: Data?
        var fallbackIcon: Data?
        for rec in selectedRecs + otherRecs {
            guard let metadata = cachedMeta(rec) else { continue }
            parseNupMetadata(
                metadata,
                title: &result.title,
                englishTitle: &result.englishTitle,
                preferredLocalizedIcon: &preferredLocalizedIcon,
                fallbackIcon: &fallbackIcon
            )
            if result.title != nil && result.englishTitle != nil && preferredLocalizedIcon != nil {
                break
            }
        }
        result.icon = preferredLocalizedIcon ?? fallbackIcon
        return result
    }

    private static func extractNacpFromNupTLV(_ metadata: Data) -> Data? {
        var p = 0
        while p + 8 <= metadata.count {
            let type = metadata.uint16(p)
            let length = metadata.uint32(p + 4)
            p += 8
            guard length <= metadata.count - p else { break }
            let end = p + length
            if type == 2, length >= 0x3080 {
                return metadata.subdata(in: p..<min(end, p + 0x4000))
            }
            p = end
        }
        return nil
    }

    private static func parseNupMetadata(
        _ metadata: Data,
        title: inout String?,
        englishTitle: inout String?,
        preferredLocalizedIcon: inout Data?,
        fallbackIcon: inout Data?
    ) {
        var p = 0
        while p + 8 <= metadata.count {
            let type = metadata.uint16(p)
            let length = metadata.uint32(p + 4)
            p += 8
            guard length <= metadata.count - p else { break }
            let end = p + length
            switch type {
            case 2:
                let slice = metadata.subdata(in: p..<min(end, p + 0x4000))
                if title == nil { title = localizedTitle(slice) }
                if englishTitle == nil { englishTitle = self.englishTitle(slice) }
            case 3 where length > 0 && fallbackIcon == nil:
                fallbackIcon = metadata.subdata(in: p..<end)
            case 10 where length > 0:
                let parsed = localizedIcon(metadata.subdata(in: p..<end))
                if preferredLocalizedIcon == nil, let preferred = parsed.preferred {
                    preferredLocalizedIcon = preferred
                }
                if fallbackIcon == nil, let first = parsed.fallback {
                    fallbackIcon = first
                }
            default: break
            }
            p = end
        }
    }

    // TLV 0x000A stores repeated [u8 langLen][lang UTF-8][u32 imgLen][img bytes] entries.
    // Returns preferred Chinese/English icon separately from arbitrary fallback so zh-Hans beats default TLV 0x0003.
    private static func localizedIcon(_ payload: Data) -> (preferred: Data?, fallback: Data?) {
        var byLang: [String: Data] = [:]
        var firstNonEmpty: Data?
        var p = 0
        while p < payload.count {
            let tagLen = Int(payload[p])
            let tagStart = p + 1
            let sizeOffset = tagStart + tagLen
            guard sizeOffset + 4 <= payload.count else { break }
            let tag = String(data: payload[tagStart..<sizeOffset], encoding: .utf8)?.lowercased() ?? ""
            let n = payload.uint32(sizeOffset)
            let imgStart = sizeOffset + 4
            guard n <= payload.count - imgStart else { break }
            if n > 0 {
                let bytes = payload.subdata(in: imgStart..<(imgStart + n))
                if firstNonEmpty == nil { firstNonEmpty = bytes }
                if !tag.isEmpty && byLang[tag] == nil { byLang[tag] = bytes }
            }
            p = imgStart + n
        }
        for preferred in ["zh-hans", "zh-cn", "zh-hant", "zh-tw", "zh", "en-us", "en"] {
            if let exact = byLang[preferred] { return (exact, firstNonEmpty) }
            if let prefixMatch = byLang.first(where: { $0.key.hasPrefix(preferred + "-") })?.value {
                return (prefixMatch, firstNonEmpty)
            }
        }
        return (nil, firstNonEmpty)
    }
}

private extension FileHandle {
    func block(_ offset: UInt64, count: Int) -> Data? {
        do {
            try seek(toOffset: offset)
            guard let bytes = try read(upToCount: count), bytes.count == count else { return nil }
            return bytes
        } catch {
            return nil
        }
    }
}

private extension Data {
    func uint16(_ offset: Int) -> UInt16 {
        withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self)) }
    }

    func uint32(_ offset: Int) -> Int {
        withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
    }

    func uint64(_ offset: Int) -> UInt64 {
        withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
    }

    func titleID(_ offset: Int) -> String? {
        GameInputClassifier.extractTitleID(from: String(format: "%016llX", uint64(offset)))
    }
}
