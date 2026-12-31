// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Foundation

public enum GameInputClassifier {
    private static let switch1Extensions: Set<String> = ["nsp", "nsz", "xci", "xcz"]
    public static let externalRomfsThresholdBytes: UInt64 = 2 * 1024 * 1024 * 1024 // 2 GiB

    /// Derives the base application TitleID from a Switch 1 content TitleID (NSP/XCI):
    /// - Base app:  `...000` (low 12 bits == 0x000)
    /// - Update:    `...800` (low 12 bits == 0x800) -> clear low 12 bits
    /// - DLC/AOC:   `...001`..`...FFF` (other than 0x000/0x800) -> subtract 0x1000 and clear low 12 bits
    /// NOTE: Executable program IDs from NUP/dump `main.npdm` MUST use `deriveProgramIdentity(from:)` instead
    /// so multi-program IDs (e.g. Switch 2 Edition `040015100B514001`) are never misclassified as DLC.
    public static func deriveBaseTitleID(from titleID: String) -> (base: String, role: GameContentRole)? {
        guard let normalized = try? BrandConfig.normalizeTitleID(titleID),
              let value = UInt64(normalized, radix: 16) else {
            return nil
        }
        let low12 = value & 0xFFF
        if low12 == 0x000 {
            return (normalized, .base)
        }
        if low12 == 0x800 {
            let baseVal = value & ~UInt64(0xFFF)
            return (String(format: "%016llX", baseVal), .update)
        }
        let masked = value & ~UInt64(0xFFF)
        let baseVal = masked >= 0x1000 ? masked - 0x1000 : masked
        return (String(format: "%016llX", baseVal), .dlc)
    }

    /// Derives executable program identity from a program or update ID in a NUP or decrypted dump folder
    /// without ever applying DLC `- 0x1000` subtraction.
    public static func deriveProgramIdentity(from titleID: String) -> (
        applicationID: String,
        programID: String,
        programIndex: Int?,
        role: GameContentRole
    )? {
        guard let normalized = try? BrandConfig.normalizeTitleID(titleID),
              let value = UInt64(normalized, radix: 16) else {
            return nil
        }
        let low12 = value & 0xFFF
        if low12 == 0x000 {
            return (normalized, normalized, nil, .seedOrContainer)
        }
        if (low12 & 0x800) != 0 {
            let progVal = value & ~UInt64(0x800)
            let appVal = value & ~UInt64(0xFFF)
            let progIndex = Int(progVal & 0xFFF)
            return (
                String(format: "%016llX", appVal),
                String(format: "%016llX", progVal),
                progIndex > 0 ? progIndex : nil,
                .seedOrContainer
            )
        }
        // Multi-program / Switch 2 Edition program index (e.g. 040015100B514001 -> program index 1).
        let appVal = value & ~UInt64(0xFFF)
        return (
            String(format: "%016llX", appVal),
            normalized,
            Int(low12),
            .seedOrContainer
        )
    }

    /// Extracts the first 16-hex Switch TitleID (`0100...` or `0400...`) found in a filename or path.
    public static func extractTitleID(from name: String) -> String? {
        let chars = Array(name.unicodeScalars)
        guard chars.count >= 16 else { return nil }
        for i in 0...(chars.count - 16) {
            let slice = chars[i..<(i + 16)]
            guard slice.allSatisfy(isHex) else { continue }
            if i > 0, isHex(chars[i - 1]) { continue }
            if i + 16 < chars.count, isHex(chars[i + 16]) { continue }
            let candidate = String(String.UnicodeScalarView(slice)).uppercased()
            if candidate.hasPrefix("0100") || candidate.hasPrefix("0400") {
                return candidate
            }
        }
        return nil
    }

    /// Extracts a version tag such as `[v131072]` or `v1.2.1` from a filename if present.
    public static func extractVersionTag(from name: String) -> String? {
        let patterns = [
            #"(?i)\[(v\d+(?:\.\d+)*)\]"#,
            #"(?i)\b(v\d+\.\d+(?:\.\d+)*)\b"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
               match.numberOfRanges >= 2,
               let range = Range(match.range(at: 1), in: name) {
                return String(name[range])
            }
        }
        return nil
    }

    public static func classify(url: URL, fileManager: FileManager = .default) -> ClassifiedInput {
        let standardized = url.standardizedFileURL
        var isDir: ObjCBool = false
        let exists = fileManager.fileExists(atPath: standardized.path, isDirectory: &isDir)

        if exists && isDir.boolValue {
            let seedManifest = standardized.appendingPathComponent("seed.json", isDirectory: false)
            if fileManager.fileExists(atPath: seedManifest.path),
               let data = try? Data(contentsOf: seedManifest),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let tid = obj["title_id"] as? String,
               let normalized = try? BrandConfig.normalizeTitleID(tid) {
                let ver = (obj["display_version"] as? String) ?? (obj["app_version"] as? String)
                let derivedProg = deriveProgramIdentity(from: normalized)
                let appID = derivedProg?.applicationID ?? normalized
                let folderTID = extractTitleID(from: standardized.lastPathComponent)
                let (conf, conflict) = evaluateFilenameConflict(
                    filenameTID: folderTID,
                    verifiedIDs: [normalized, appID],
                    primaryDisplayID: normalized
                )
                return ClassifiedInput(
                    url: standardized,
                    kind: .kartoBuildSeed,
                    role: .seedOrContainer,
                    titleID: normalized,
                    baseTitleID: normalized,
                    versionTag: ver,
                    fileSizeBytes: directorySize(at: standardized, fileManager: fileManager),
                    applicationID: appID,
                    programID: normalized,
                    artworkTitleID: normalized,
                    programIndex: derivedProg?.programIndex,
                    identityConfidence: conf,
                    identityConflictDetail: conflict
                )
            }
            let exefsMain = standardized.appendingPathComponent("exefs/main.npdm", isDirectory: false)
            let baseExefs = standardized.appendingPathComponent("base/exefs/main.npdm", isDirectory: false)
            if fileManager.fileExists(atPath: exefsMain.path) || fileManager.fileExists(atPath: baseExefs.path) {
                let npdm = fileManager.fileExists(atPath: baseExefs.path) ? baseExefs : exefsMain
                let folderTID = extractTitleID(from: standardized.lastPathComponent)
                let ver = extractVersionTag(from: standardized.lastPathComponent)
                let size = directorySize(at: standardized, fileManager: fileManager)

                // Trusted embedded main.npdm (+ control.nacp) takes precedence over folder naming.
                if let embedded = GameImportMetadata.dumpIdentity(folder: standardized, npdmURL: npdm) {
                    let (conf, conflict) = evaluateFilenameConflict(
                        filenameTID: folderTID,
                        verifiedIDs: [embedded.programID, embedded.applicationID, GameIdentity.maskLow12Bits(embedded.programID)],
                        primaryDisplayID: embedded.programID
                    )
                    return ClassifiedInput(
                        url: standardized,
                        kind: .decryptedDumpFolder,
                        role: .seedOrContainer,
                        titleID: embedded.programID,
                        baseTitleID: embedded.programID,
                        versionTag: ver,
                        fileSizeBytes: size,
                        applicationID: embedded.applicationID,
                        programID: embedded.programID,
                        artworkTitleID: embedded.artworkTitleID,
                        programIndex: embedded.programIndex,
                        identityConfidence: conf,
                        identityConflictDetail: conflict
                    )
                }

                // Fallback to folder name only when main.npdm cannot be decoded (never apply DLC subtraction).
                let derived = folderTID.flatMap(deriveProgramIdentity(from:))
                let fallbackBase = derived?.programID ?? folderTID
                return ClassifiedInput(
                    url: standardized,
                    kind: .decryptedDumpFolder,
                    role: .seedOrContainer,
                    titleID: folderTID,
                    baseTitleID: fallbackBase,
                    versionTag: ver,
                    fileSizeBytes: size,
                    applicationID: derived?.applicationID ?? fallbackBase,
                    programID: derived?.programID ?? fallbackBase,
                    artworkTitleID: derived?.programID ?? fallbackBase,
                    programIndex: derived?.programIndex,
                    identityConfidence: .inferredFromFilename
                )
            }
            return ClassifiedInput(url: standardized, kind: .unknown, role: .base, titleID: nil, baseTitleID: nil)
        }

        let ext = standardized.pathExtension.lowercased()
        let filenameTID = extractTitleID(from: standardized.lastPathComponent)
        let parentTID = extractTitleID(from: standardized.deletingLastPathComponent().lastPathComponent)
        let inferredTID = filenameTID ?? parentTID
        let ver = extractVersionTag(from: standardized.lastPathComponent)
        let size = fileSize(at: standardized, fileManager: fileManager)

        if ext == "nup" {
            // Trusted embedded NUP TOC/NACP takes precedence over filename regex.
            if let nup = GameImportMetadata.inspectNup(standardized, readMetadata: false) {
                let (conf, conflict) = evaluateFilenameConflict(
                    filenameTID: filenameTID,
                    verifiedIDs: [nup.programID, nup.applicationID, GameIdentity.maskLow12Bits(nup.programID)],
                    primaryDisplayID: nup.programID
                )
                return ClassifiedInput(
                    url: standardized,
                    kind: .switch2Nup,
                    role: .seedOrContainer,
                    titleID: nup.programID,
                    baseTitleID: nup.programID,
                    versionTag: ver,
                    fileSizeBytes: size,
                    applicationID: nup.applicationID,
                    programID: nup.programID,
                    artworkTitleID: nup.artworkTitleID,
                    programIndex: nup.programIndex,
                    identityConfidence: conf,
                    identityConflictDetail: conflict
                )
            }

            // Filename fallback for stub/future NUP formats (never apply DLC subtraction).
            let derived = inferredTID.flatMap(deriveProgramIdentity(from:))
            let fallbackBase = derived?.programID ?? inferredTID
            return ClassifiedInput(
                url: standardized,
                kind: .switch2Nup,
                role: .seedOrContainer,
                titleID: inferredTID,
                baseTitleID: fallbackBase,
                versionTag: ver,
                fileSizeBytes: size,
                applicationID: derived?.applicationID ?? fallbackBase,
                programID: derived?.programID ?? fallbackBase,
                artworkTitleID: derived?.programID ?? fallbackBase,
                programIndex: derived?.programIndex,
                identityConfidence: .inferredFromFilename
            )
        }

        if switch1Extensions.contains(ext) {
            let derived = inferredTID.flatMap(deriveBaseTitleID(from:))
            let base = derived?.base ?? inferredTID
            return ClassifiedInput(
                url: standardized,
                kind: .switch1BaseOrPackage,
                role: derived?.role ?? .base,
                titleID: inferredTID,
                baseTitleID: base,
                versionTag: ver,
                fileSizeBytes: size,
                applicationID: base,
                programID: base,
                artworkTitleID: base,
                identityConfidence: .inferredFromFilename
            )
        }

        return ClassifiedInput(url: standardized, kind: .unknown, role: .base, titleID: inferredTID, baseTitleID: nil, fileSizeBytes: size)
    }

    /// Collects Switch 1 encrypted package URLs reachable from dropped paths (up to depth 3)
    /// so callers can run one batched `nx_extract --contents` pass before grouping.
    public static func collectSwitch1PackageURLs(
        _ urls: [URL],
        fileManager: FileManager = .default,
        skipEmptyPackages: Bool = false
    ) -> [URL] {
        var found: [URL] = []
        var visited = Set<String>()

        func walk(_ url: URL, depth: Int) {
            let std = url.standardizedFileURL
            guard !Task.isCancelled, visited.insert(std.path).inserted else { return }
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: std.path, isDirectory: &isDir), isDir.boolValue {
                let seedManifest = std.appendingPathComponent("seed.json", isDirectory: false)
                let exefsMain = std.appendingPathComponent("exefs/main.npdm", isDirectory: false)
                let baseExefs = std.appendingPathComponent("base/exefs/main.npdm", isDirectory: false)
                if fileManager.fileExists(atPath: seedManifest.path)
                    || fileManager.fileExists(atPath: exefsMain.path)
                    || fileManager.fileExists(atPath: baseExefs.path) {
                    return
                }
                guard depth < 3 else { return }
                if let children = try? fileManager.contentsOfDirectory(
                    at: std,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) {
                    for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                        if child.lastPathComponent.hasSuffix("_build") { continue }
                        walk(child, depth: depth + 1)
                    }
                }
            } else {
                let ext = std.pathExtension.lowercased()
                if switch1Extensions.contains(ext) {
                    if !skipEmptyPackages || fileSize(at: std, fileManager: fileManager) > 0 {
                        found.append(std)
                    }
                }
            }
        }

        for url in urls {
            walk(url, depth: 0)
        }
        return found
    }

    /// Recursively expands dropped folders (up to depth 3, unless they are seeds/dumps) and groups by game identity.
    /// When `packageInspection` from `nx_extract --contents` is supplied, Switch 1 packages use verified content metas
    /// (supporting filename-free packages, multi-game cartridges, merged NSPs, and filename conflict detection).
    public static func groupDroppedURLs(
        _ urls: [URL],
        packageInspection: PackageInspectionResult? = nil,
        fileManager: FileManager = .default,
        skipEmptyPackages: Bool = false
    ) -> [GroupedGameInput] {
        var classified: [ClassifiedInput] = []
        var visitedPaths = Set<String>()

        func collect(_ url: URL, depth: Int) {
            let std = url.standardizedFileURL
            guard !Task.isCancelled, visitedPaths.insert(std.path).inserted else { return }

            let item = classify(url: std, fileManager: fileManager)
            if item.kind == .kartoBuildSeed || item.kind == .decryptedDumpFolder {
                classified.append(item)
                return
            }
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: std.path, isDirectory: &isDir), isDir.boolValue {
                guard depth < 3 else { return }
                if let children = try? fileManager.contentsOfDirectory(
                    at: std,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                ) {
                    for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                        if child.lastPathComponent.hasSuffix("_build") { continue }
                        collect(child, depth: depth + 1)
                    }
                }
            } else if item.kind == .switch1BaseOrPackage {
                if skipEmptyPackages && item.fileSizeBytes == 0 { return }
                if let inspected = expandInspectedSwitch1Package(item, inspection: packageInspection) {
                    classified.append(contentsOf: inspected)
                } else {
                    classified.append(item)
                }
            } else if item.kind != .unknown && (!skipEmptyPackages || item.fileSizeBytes > 0) {
                classified.append(item)
            }
        }

        for url in urls {
            collect(url, depth: 0)
        }

        var buckets: [String: [ClassifiedInput]] = [:]
        for item in classified {
            guard let base = item.baseTitleID else { continue }
            buckets[base, default: []].append(item)
        }

        return buckets.keys.sorted().map { baseTID in
            let items = buckets[baseTID] ?? []
            let inferredName = inferDisplayName(for: baseTID, items: items)
            let primaryItem = items.first(where: { $0.role == .base || $0.role == .seedOrContainer }) ?? items.first
            let appID = primaryItem?.applicationID ?? baseTID
            let progID = primaryItem?.programID ?? baseTID
            let artID = primaryItem?.artworkTitleID ?? progID
            let progIdx = primaryItem?.programIndex

            let conflictDetails = items.compactMap(\.identityConflictDetail)
            let confidence: GameIdentityConfidence
            if !conflictDetails.isEmpty {
                confidence = .conflicting
            } else if items.contains(where: { $0.identityConfidence == .verified }) {
                confidence = .verified
            } else {
                confidence = .inferredFromFilename
            }

            var warnings: [GameImportWarning] = []
            if let conflict = conflictDetails.first {
                warnings.append(GameImportWarning(kind: .identityConflict, message: conflict))
            }
            if let keysMsg = packageInspection?.keysTooOldMessage,
               items.contains(where: { $0.kind == .switch1BaseOrPackage }) {
                warnings.append(GameImportWarning(
                    kind: .prodKeysTooOld,
                    message: L(
                        "当前 prod.keys 版本过旧，暂按文件名归组（\(keysMsg)）",
                        "Your prod.keys is outdated; grouped by filename for now (\(keysMsg))"
                    )
                ))
            }

            let hasBase = items.contains { $0.role == .base || $0.role == .seedOrContainer }
            let hasUpdate = items.contains { $0.role == .update }
            let hasDLC = items.contains { $0.role == .dlc }
            if !hasBase && hasUpdate {
                warnings.append(GameImportWarning(
                    kind: .updateOnlyWithoutBase,
                    message: L(
                        "只检测到更新包，缺少游戏本体（请一并拖入本体文件）",
                        "Update detected without base game (drop the base game file together)"
                    )
                ))
            } else if !hasBase && hasDLC {
                warnings.append(GameImportWarning(
                    kind: .dlcOnlyWithoutBase,
                    message: L("只检测到 DLC，缺少对应的游戏本体", "DLC detected without its matching base game")
                ))
            }
            return GroupedGameInput(
                baseTitleID: baseTID,
                displayName: inferredName,
                items: items,
                warnings: warnings,
                applicationID: appID,
                programID: progID,
                artworkTitleID: artID,
                programIndex: progIdx,
                identityConfidence: confidence,
                identityConflictDetail: conflictDetails.first
            )
        }
    }

    private static func expandInspectedSwitch1Package(
        _ item: ClassifiedInput,
        inspection: PackageInspectionResult?
    ) -> [ClassifiedInput]? {
        guard let entry = inspection?.entriesByPath[item.url.standardizedFileURL.path] else {
            return nil
        }
        guard case .contents(let metas) = entry else {
            return nil
        }
        let actionable = metas.filter { $0.type != .other }
        guard !actionable.isEmpty else { return nil }

        let filenameTID = extractTitleID(from: item.url.lastPathComponent)
        let allVerifiedIDs: [String?] = actionable.flatMap { meta -> [String?] in
            let base = baseTitleID(for: meta)
            return [meta.titleID, base]
        }

        return actionable.map { meta in
            let role: GameContentRole
            switch meta.type {
            case .application: role = .base
            case .patch: role = .update
            case .addOnContent: role = .dlc
            case .other: role = .base
            }
            let appID = baseTitleID(for: meta)
            let (conf, conflict) = evaluateFilenameConflict(
                filenameTID: filenameTID,
                verifiedIDs: allVerifiedIDs,
                primaryDisplayID: appID
            )
            return ClassifiedInput(
                url: item.url,
                kind: .switch1BaseOrPackage,
                role: role,
                titleID: meta.titleID,
                baseTitleID: appID,
                versionTag: "v\(meta.version)",
                fileSizeBytes: item.fileSizeBytes,
                applicationID: appID,
                programID: appID,
                artworkTitleID: appID,
                identityConfidence: conf,
                identityConflictDetail: conflict
            )
        }
    }

    private static func baseTitleID(for meta: PackageContentMeta) -> String {
        guard let val = UInt64(meta.titleID, radix: 16) else { return meta.titleID }
        switch meta.type {
        case .application:
            return meta.titleID
        case .patch:
            return String(format: "%016llX", val & ~UInt64(0xFFF))
        case .addOnContent:
            let masked = val & ~UInt64(0xFFF)
            let base = masked >= 0x1000 ? masked - 0x1000 : masked
            return String(format: "%016llX", base)
        case .other:
            return deriveBaseTitleID(from: meta.titleID)?.base ?? meta.titleID
        }
    }

    private static func evaluateFilenameConflict(
        filenameTID: String?,
        verifiedIDs: [String?],
        primaryDisplayID: String
    ) -> (GameIdentityConfidence, String?) {
        guard let filenameTID else {
            return (.verified, nil)
        }
        let allowed = Set(verifiedIDs.compactMap { $0?.uppercased() })
        let derivedFromFilename = deriveBaseTitleID(from: filenameTID)?.base.uppercased()
        let programBaseFromFilename = GameIdentity.maskLow12Bits(filenameTID)?.uppercased()
        if allowed.contains(filenameTID.uppercased())
            || (derivedFromFilename.map { allowed.contains($0) } ?? false)
            || (programBaseFromFilename.map { allowed.contains($0) } ?? false) {
            return (.verified, nil)
        }
        let msg = L(
            "文件名标注的 ID（\(filenameTID)）与文件内实际游戏（\(primaryDisplayID)）不一致，已按文件内信息识别",
            "Filename ID (\(filenameTID)) differs from embedded title (\(primaryDisplayID)); using embedded metadata"
        )
        return (.conflicting, msg)
    }

    /// Computes a common source folder to hand to droidplay-core scripts (which scan a directory).
    public static func resolvedSourceDirectory(from sourcePaths: [String], fileManager: FileManager = .default) -> URL? {
        guard !sourcePaths.isEmpty else { return nil }
        let urls = sourcePaths.map { URL(fileURLWithPath: $0).standardizedFileURL }
        if urls.count == 1 {
            var isDir: ObjCBool = false
            if fileManager.fileExists(atPath: urls[0].path, isDirectory: &isDir), isDir.boolValue {
                return urls[0]
            }
            return urls[0].deletingLastPathComponent()
        }
        let parents = urls.map { url -> [String] in
            var isDir: ObjCBool = false
            let dir = (fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue)
                ? url
                : url.deletingLastPathComponent()
            return dir.pathComponents
        }
        guard var common = parents.first else { return nil }
        for comps in parents.dropFirst() {
            var idx = 0
            while idx < common.count && idx < comps.count && common[idx] == comps[idx] {
                idx += 1
            }
            common = Array(common.prefix(idx))
        }
        guard !common.isEmpty else { return urls[0].deletingLastPathComponent() }
        return NSURL.fileURL(withPathComponents: common)
    }

    private static func inferDisplayName(for baseTitleID: String, items: [ClassifiedInput]) -> String {
        if let seed = items.first(where: { $0.kind == .kartoBuildSeed }),
           let data = try? Data(contentsOf: seed.url.appendingPathComponent("seed.json")),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let appName = obj["app_name"] as? String,
           !appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return appName
        }

        // Prefer base item name, then update/other items, then parent folder name.
        let ordered = items.sorted { lhs, rhs in
            let rank: (GameContentRole) -> Int = { role in
                switch role {
                case .base, .seedOrContainer: return 0
                case .update: return 1
                case .dlc: return 2
                }
            }
            return rank(lhs.role) < rank(rhs.role)
        }
        for item in ordered {
            let rawName = item.url.deletingPathExtension().lastPathComponent
            let cleaned = cleanGameName(rawName)
            if !cleaned.isEmpty {
                return cleaned
            }
        }
        if let parent = ordered.first?.url.deletingLastPathComponent().lastPathComponent {
            let cleanedParent = cleanGameName(parent)
            if !cleanedParent.isEmpty && cleanedParent.lowercased() != "downloads" {
                return cleanedParent
            }
        }
        return baseTitleID
    }

    /// Returns whether the dropped file(s) themselves carry a human-readable title (rather than being named
    /// solely by TitleID such as `[0100000000010000].nsp` or `0100000000010000.nsp`).
    public static func hasExplicitFileTitle(in group: GroupedGameInput) -> Bool {
        for item in group.items {
            if item.kind == .kartoBuildSeed,
               let data = try? Data(contentsOf: item.url.appendingPathComponent("seed.json")),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let appName = obj["app_name"] as? String,
               !appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
            let rawName = item.url.deletingPathExtension().lastPathComponent
            let cleaned = cleanGameName(rawName)
            if !cleaned.isEmpty
                && cleaned.caseInsensitiveCompare(group.baseTitleID) != .orderedSame
                && (item.titleID == nil || cleaned.caseInsensitiveCompare(item.titleID!) != .orderedSame) {
                return true
            }
        }
        return false
    }

    private static func cleanGameName(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: #"\[[^\]]*\]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\([^)]*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func fileSize(at url: URL, fileManager: FileManager) -> UInt64 {
        guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
              let num = attrs[.size] as? NSNumber else {
            return 0
        }
        return num.uint64Value
    }

    private static func directorySize(at url: URL, fileManager: FileManager) -> UInt64 {
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: UInt64 = 0
        for case let fileURL as URL in enumerator {
            if Task.isCancelled { break }
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let size = values.fileSize, size > 0 {
                total &+= UInt64(size)
            }
        }
        return total
    }

    private static func isHex(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x30...0x39, 0x41...0x46, 0x61...0x66:
            return true
        default:
            return false
        }
    }
}
