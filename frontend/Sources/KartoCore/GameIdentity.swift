// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Foundation

/// Switch hardware generation inferred from TitleID prefix or container format.
public enum SwitchGeneration: String, Codable, Equatable, Sendable {
    case switch1
    case switch2

    public var displayLabel: String {
        switch self {
        case .switch1: return "Switch 1"
        case .switch2: return "Switch 2"
        }
    }
}

/// Non-blocking import warnings displayed on game cards when a dropped set is incomplete or inconsistent.
public struct GameImportWarning: Codable, Equatable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Equatable, Hashable, Sendable {
        case updateOnlyWithoutBase
        case dlcOnlyWithoutBase
        case prodKeysTooOld
        case dlcMismatch
        case identityConflict
    }

    public var id: String { "\(kind.rawValue):\(message)" }
    public let kind: Kind
    public let message: String

    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }

    /// Dynamically localized warning message so previously imported games update cleanly
    /// when the user switches UI languages without re-importing.
    public var localizedMessage: String {
        let hasCJK = message.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        switch kind {
        case .updateOnlyWithoutBase:
            return L(
                "只检测到更新包，缺少游戏本体（请一并拖入本体文件）",
                "Update detected without base game (drop the base game file together)"
            )
        case .dlcOnlyWithoutBase:
            return L(
                "只检测到 DLC，缺少对应的游戏本体",
                "DLC detected without its matching base game"
            )
        case .dlcMismatch:
            return L(
                "检测到与当前游戏不匹配的 DLC",
                "DLC does not match this game"
            )
        case .prodKeysTooOld:
            if (KartoL10n.isEnglish && hasCJK)
                || (!KartoL10n.isEnglish && !hasCJK && message.hasPrefix("Your prod.keys is outdated")) {
                return L(
                    "当前 prod.keys 版本过旧，暂按文件名归组",
                    "Your prod.keys is outdated; grouped by filename for now"
                )
            }
            return message
        case .identityConflict:
            if (KartoL10n.isEnglish && hasCJK)
                || (!KartoL10n.isEnglish && !hasCJK && message.contains("conflicts with embedded")) {
                return L(
                    "检测到文件名与内置元数据 TitleID 冲突，已优先采用内置元数据",
                    "Filename TitleID conflicts with embedded metadata; using embedded metadata"
                )
            }
            return message
        }
    }
}

/// Input asset classification and TitleID grouping for Switch 1 & Switch 2 game sources.
public enum GameInputKind: String, Codable, Equatable, Sendable {
    case switch1BaseOrPackage    // .nsp, .nsz, .xci, .xcz
    case switch2Nup              // .nup (unencrypted, no prod.keys required)
    case decryptedDumpFolder     // extracted dump folder (no prod.keys required)
    case kartoBuildSeed         // Karto build-seeds/<TID>/ (no prod.keys required)
    case unknown

    public var requiresProdKeys: Bool {
        switch self {
        case .switch1BaseOrPackage:
            return true
        case .switch2Nup, .decryptedDumpFolder, .kartoBuildSeed, .unknown:
            return false
        }
    }
}

public enum GameContentRole: String, Codable, Equatable, Sendable {
    case base
    case update
    case dlc
    case seedOrContainer
}

public struct ClassifiedInput: Codable, Equatable, Identifiable, Sendable {
    public var id: String {
        if let titleID {
            return "\(url.standardizedFileURL.path)#\(role.rawValue):\(titleID)"
        }
        return url.standardizedFileURL.path
    }
    public let url: URL
    public let kind: GameInputKind
    public let role: GameContentRole
    public let titleID: String?
    public let baseTitleID: String?
    public let applicationID: String?
    public let programID: String?
    public let artworkTitleID: String?
    public let programIndex: Int?
    public let identityConfidence: GameIdentityConfidence
    public let identityConflictDetail: String?
    public let versionTag: String?
    public let fileSizeBytes: UInt64

    public init(
        url: URL,
        kind: GameInputKind,
        role: GameContentRole,
        titleID: String?,
        baseTitleID: String?,
        versionTag: String? = nil,
        fileSizeBytes: UInt64 = 0,
        applicationID: String? = nil,
        programID: String? = nil,
        artworkTitleID: String? = nil,
        programIndex: Int? = nil,
        identityConfidence: GameIdentityConfidence = .inferredFromFilename,
        identityConflictDetail: String? = nil
    ) {
        self.url = url.standardizedFileURL
        self.kind = kind
        self.role = role
        self.titleID = titleID
        self.baseTitleID = baseTitleID
        self.applicationID = applicationID ?? baseTitleID
        self.programID = programID ?? baseTitleID
        self.artworkTitleID = artworkTitleID ?? programID ?? baseTitleID
        self.programIndex = programIndex
        self.identityConfidence = identityConfidence
        self.identityConflictDetail = identityConflictDetail
        self.versionTag = versionTag
        self.fileSizeBytes = fileSizeBytes
    }

    public var isCompressedContainer: Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "nsz" || ext == "xcz"
    }
}

public struct GroupedGameInput: Codable, Equatable, Identifiable, Sendable {
    public var id: String { baseTitleID }
    public let baseTitleID: String
    public let applicationID: String
    public let programID: String
    public let artworkTitleID: String
    public let programIndex: Int?
    public let identityConfidence: GameIdentityConfidence
    public let identityConflictDetail: String?
    public let displayName: String
    public let items: [ClassifiedInput]
    public let warnings: [GameImportWarning]

    public var identity: GameIdentity {
        GameIdentity(
            applicationID: applicationID,
            programID: programID,
            artworkTitleID: artworkTitleID,
            programIndex: programIndex,
            confidence: identityConfidence,
            conflictDetail: identityConflictDetail
        )
    }

    public var generation: SwitchGeneration {
        if baseTitleID.hasPrefix("0400")
            || programID.hasPrefix("0400")
            || items.contains(where: { $0.kind == .switch2Nup }) {
            return .switch2
        }
        return .switch1
    }

    public var requiresProdKeys: Bool {
        if generation == .switch2 && !items.contains(where: { $0.kind == .switch1BaseOrPackage }) {
            return false
        }
        return items.contains { $0.kind.requiresProdKeys }
    }

    public var hasBase: Bool {
        items.contains { $0.role == .base || $0.role == .seedOrContainer }
    }

    public var hasUpdate: Bool {
        items.contains { $0.role == .update }
    }

    public var dlcCount: Int {
        items.filter { $0.role == .dlc }.count
    }

    public var totalSizeBytes: UInt64 {
        // Deduplicate file sizes when one merged package or multi-game cartridge contributes multiple content roles.
        var seen = Set<String>()
        return items.reduce(0) { acc, item in
            seen.insert(item.url.standardizedFileURL.path).inserted ? (acc &+ item.fileSizeBytes) : acc
        }
    }

    public var containsCompressedNSZOrXCZ: Bool {
        items.contains { $0.isCompressedContainer }
    }

    public var latestUpdateVersion: String? {
        items
            .filter { $0.role == .update }
            .compactMap(\.versionTag)
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .first
    }

    public var baseVersion: String? {
        items.first(where: { $0.role == .base || $0.role == .seedOrContainer })?.versionTag
    }

    public init(
        baseTitleID: String,
        displayName: String,
        items: [ClassifiedInput],
        warnings: [GameImportWarning] = [],
        applicationID: String? = nil,
        programID: String? = nil,
        artworkTitleID: String? = nil,
        programIndex: Int? = nil,
        identityConfidence: GameIdentityConfidence = .inferredFromFilename,
        identityConflictDetail: String? = nil
    ) {
        self.baseTitleID = baseTitleID
        self.applicationID = applicationID ?? baseTitleID
        let resolvedProgram = programID ?? baseTitleID
        self.programID = resolvedProgram
        self.artworkTitleID = artworkTitleID ?? resolvedProgram
        self.programIndex = programIndex
        self.identityConfidence = identityConfidence
        self.identityConflictDetail = identityConflictDetail
        self.displayName = displayName
        self.items = items
        self.warnings = warnings
    }
}

/// How a game's TitleID identity was established during import.
public enum GameIdentityConfidence: String, Codable, Equatable, Hashable, Sendable {
    /// Confirmed from trusted container metadata (NUP TOC/NACP, main.npdm, seed.json, or nx_extract --contents).
    case verified
    /// Inferred solely from file or parent directory naming conventions (e.g., encrypted Switch 1 package without prod.keys).
    case inferredFromFilename
    /// Filename contains a TitleID that disagrees with trusted embedded metadata; trusted metadata took precedence.
    case conflicting
}

/// Four-part identity separating ownership, executable program, artwork lookup, and verification confidence.
public struct GameIdentity: Codable, Equatable, Hashable, Sendable {
    /// Ownership key used to group base, update, and DLC assets (SaveDataOwnerId / CNMT Application ID / program & ~0xFFF).
    public let applicationID: String
    /// Actual executable program ID (e.g., `040015100B514001` for a Switch 2 Edition's Switch 2 program).
    public let programID: String
    /// Preferred TitleID used when querying artwork sources.
    public let artworkTitleID: String
    /// Non-nil when targeting a non-zero program index in a multi-program application or Switch 2 Edition.
    public let programIndex: Int?
    public let confidence: GameIdentityConfidence
    public let conflictDetail: String?

    public init(
        applicationID: String,
        programID: String? = nil,
        artworkTitleID: String? = nil,
        programIndex: Int? = nil,
        confidence: GameIdentityConfidence = .inferredFromFilename,
        conflictDetail: String? = nil
    ) {
        self.applicationID = applicationID
        let resolvedProgram = programID ?? applicationID
        self.programID = resolvedProgram
        self.artworkTitleID = artworkTitleID ?? resolvedProgram
        self.programIndex = programIndex
        self.confidence = confidence
        self.conflictDetail = conflictDetail
    }

    /// Ordered, deduplicated TitleID candidates to probe when fetching artwork.
    /// For a Switch 2 Edition (`programID = 0400...001`, `applicationID = 0100...000`),
    /// probes `0400...001` -> `0400...000` -> `0100...000`.
    public var artworkLookupTitleIDs: [String] {
        Self.artworkLookupCandidates(
            primary: artworkTitleID,
            programID: programID,
            applicationID: applicationID
        )
    }

    public static func artworkLookupCandidates(
        primary: String,
        programID: String?,
        applicationID: String?
    ) -> [String] {
        var raw: [String] = [primary]
        if let programID {
            raw.append(programID)
            if let masked = maskLow12Bits(programID), masked != programID {
                raw.append(masked)
            }
        }
        if let applicationID {
            raw.append(applicationID)
        }
        var seen = Set<String>()
        var result: [String] = []
        for candidate in raw {
            guard let normalized = try? BrandConfig.normalizeTitleID(candidate),
                  seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result
    }

    public static func maskLow12Bits(_ titleID: String) -> String? {
        guard let normalized = try? BrandConfig.normalizeTitleID(titleID),
              let value = UInt64(normalized, radix: 16) else {
            return nil
        }
        return String(format: "%016llX", value & ~UInt64(0xFFF))
    }
}

/// One content meta record reported by `nx_extract <prod.keys> --contents <package>...`.
public struct PackageContentMeta: Equatable, Hashable, Sendable {
    public enum ContentType: String, Equatable, Hashable, Sendable {
        case application = "Application"
        case patch = "Patch"
        case addOnContent = "AddOnContent"
        case other
    }

    public let type: ContentType
    public let titleID: String
    public let version: UInt32

    public init(type: ContentType, titleID: String, version: UInt32) {
        self.type = type
        self.titleID = titleID
        self.version = version
    }
}

/// Per-file outcome returned by `nx_extract --contents`.
public enum PackageInspectionEntry: Equatable, Sendable {
    case contents([PackageContentMeta])
    case unreadable(reason: String)
}

/// Batch output of inspecting Switch 1 encrypted packages with `nx_extract --contents`.
public struct PackageInspectionResult: Equatable, Sendable {
    public let entriesByPath: [String: PackageInspectionEntry]
    public let keysTooOldMessage: String?

    public init(entriesByPath: [String: PackageInspectionEntry] = [:], keysTooOldMessage: String? = nil) {
        self.entriesByPath = entriesByPath
        self.keysTooOldMessage = keysTooOldMessage
    }
}

public protocol SwitchPackageInspecting: Sendable {
    func inspect(packageURLs: [URL]) async -> PackageInspectionResult?
}

/// Reuses the pinned `karto-engine` `nx_extract --contents` binary to read real content metas
/// (Application / Patch / AddOnContent, true TitleIDs, versions, and multi-game cartridges)
/// without decrypting RomFS or ExeFS.
public struct NxExtractPackageInspector: SwitchPackageInspecting {
    public let paths: KartoPaths
    public let engineRoot: URL
    public let runner: any CommandRunning
    public let timeoutSeconds: TimeInterval

    public init(
        paths: KartoPaths,
        engineRoot: URL,
        runner: any CommandRunning = SystemCommandRunner(),
        timeoutSeconds: TimeInterval = 20
    ) {
        self.paths = paths
        self.engineRoot = engineRoot.standardizedFileURL
        self.runner = runner
        self.timeoutSeconds = timeoutSeconds
    }

    /// Locates the committed native `nx_extract` executable (or locally built fallback) inside `karto-engine`.
    public static func locateExecutable(engineRoot: URL, fileManager: FileManager = .default) -> URL? {
        let candidates = [
            engineRoot.appendingPathComponent("dm/tools/nx_extract_bin/nx_extract", isDirectory: false),
            engineRoot.appendingPathComponent("dm/tools/nx_extract/bin/Release/net10.0/nx_extract", isDirectory: false),
        ]
        return candidates.first { fileManager.isExecutableFile(atPath: $0.path) }
    }

    /// Checks whether a file has an NSP/NSZ (`PFS0` at 0x0) or XCI/XCZ (`HEAD` at 0x100) header.
    public static func hasPackageMagic(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 0x104), header.count >= 4 else { return false }
        if header.starts(with: "PFS0".utf8) { return true }
        if header.count >= 0x104, header[0x100..<0x104].elementsEqual("HEAD".utf8) { return true }
        return false
    }

    public func inspect(packageURLs: [URL]) async -> PackageInspectionResult? {
        let fm = FileManager.default
        guard !packageURLs.isEmpty,
              fm.fileExists(atPath: paths.prodKeysFile.path),
              let executable = Self.locateExecutable(engineRoot: engineRoot, fileManager: fm) else {
            return nil
        }

        let validURLs = packageURLs
            .map(\.standardizedFileURL)
            .filter { Self.hasPackageMagic(at: $0) }
        guard !validURLs.isEmpty else { return nil }

        let args = [paths.prodKeysFile.path, "--contents"] + validURLs.map(\.path)
        let res = await runner.run(
            executable: executable.path,
            arguments: args,
            workingDirectory: engineRoot,
            timeoutSeconds: timeoutSeconds
        )

        // Exit code 0 = all ok, 5 = some unreadable packages (still listed), 6 = keys too old.
        guard res.exitCode == 0 || res.exitCode == 5 || res.exitCode == 6 else {
            return nil
        }
        return Self.parseOutput(res.combinedOutput, packageURLs: validURLs, exitCode: res.exitCode)
    }

    /// Parses `nx_extract <prod.keys> --contents <pkg...>` output, mirroring `build_ipa_from_nsp.py:572-578`.
    public static func parseOutput(
        _ output: String,
        packageURLs: [URL],
        exitCode: Int32 = 0
    ) -> PackageInspectionResult {
        var entries: [String: PackageInspectionEntry] = [:]
        var keysTooOld: String?
        var currentPath: String?
        var currentMetas: [PackageContentMeta] = []

        func flushCurrent() {
            guard let path = currentPath else { return }
            if entries[path] == nil {
                entries[path] = .contents(currentMetas)
            }
            currentPath = nil
            currentMetas = []
        }

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.hasPrefix("[RED] ") {
                let message = String(line.dropFirst(6))
                if exitCode == 6
                    || message.localizedCaseInsensitiveContains("prod.keys has no ")
                    || message.localizedCaseInsensitiveContains("no title key for rights ID") {
                    keysTooOld = message
                }
                if let path = currentPath {
                    let reason = message.components(separatedBy: ": ").dropFirst().joined(separator: ": ")
                    entries[path] = .unreadable(reason: reason.isEmpty ? message : reason)
                }
                continue
            }

            if line.hasPrefix("package ") {
                flushCurrent()
                let rest = line.dropFirst("package ".count)
                if let space = rest.firstIndex(of: " "),
                   let index = Int(rest[..<space]),
                   packageURLs.indices.contains(index) {
                    currentPath = packageURLs[index].standardizedFileURL.path
                    currentMetas = []
                }
                continue
            }

            if currentPath != nil, line.hasPrefix("content ") {
                let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                if parts.count == 4,
                   let tid = try? BrandConfig.normalizeTitleID(String(parts[2])),
                   let ver = UInt32(parts[3]) {
                    let type = PackageContentMeta.ContentType(rawValue: String(parts[1])) ?? .other
                    currentMetas.append(PackageContentMeta(type: type, titleID: tid, version: ver))
                }
            }
        }
        flushCurrent()

        return PackageInspectionResult(entriesByPath: entries, keysTooOldMessage: keysTooOld)
    }
}
