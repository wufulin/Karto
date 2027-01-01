// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Foundation

/// Four-tier per-platform compatibility taxonomy defined in `docs/08-karto-engine-spec.md` §5.
///
/// Profile presence NEVER equals playable status: only platforms with an archived real-hardware
/// verification report in `design/verified_games.json` receive `.verifiedPlayable`.
public enum CompatibilityTier: String, Codable, CaseIterable, Equatable, Sendable {
    case verifiedPlayable = "verified_playable"
    case profileUnverified = "profile_unverified"
    case nxnativeProfile = "nxnative_profile"
    case genericMode = "generic_mode"

    public var defaultLabel: String {
        switch self {
        case .verifiedPlayable: return L("已实测可玩", "Verified Playable")
        case .profileUnverified: return L("Profile 已收录 · 本平台未验证", "Profile Indexed · Unverified")
        case .nxnativeProfile: return "nxnative Profile"
        case .genericMode: return L("通用模式", "Generic Mode")
        }
    }

    public var hasCompatibilityRisk: Bool {
        self == .genericMode
    }

    public var isVerifiedPlayable: Bool {
        self == .verifiedPlayable
    }
}

/// Resolved compatibility badge for one game on one specific target platform.
public struct PlatformCompatibilityBadge: Codable, Equatable, Sendable {
    public let platform: PlatformTarget
    public let tier: CompatibilityTier
    private let storedLabel: String
    private let storedDetail: String
    public let device: String?
    public let reportPath: String?
    public let inProfileIndex: Bool
    private let consoleLabel: String?
    private let verifiedNote: String?

    public var label: String {
        tier.defaultLabel
    }

    public var detail: String {
        if let consoleLabel {
            return CompatibilityCatalog.localizedDetail(
                tier: tier,
                platform: platform,
                consoleLabel: consoleLabel,
                device: device,
                note: verifiedNote
            )
        }
        if !inProfileIndex && tier == .genericMode {
            return CompatibilityCatalog.localizedDetail(
                tier: .genericMode,
                platform: platform,
                consoleLabel: "Switch 1",
                device: nil,
                note: nil
            )
        }
        return storedDetail
    }

    public var hasCompatibilityRisk: Bool { tier.hasCompatibilityRisk }
    public var isVerifiedPlayable: Bool { tier.isVerifiedPlayable }

    enum CodingKeys: String, CodingKey {
        case platform
        case tier
        case storedLabel = "label"
        case storedDetail = "detail"
        case device
        case reportPath
        case inProfileIndex
        case consoleLabel
        case verifiedNote
    }

    public init(
        platform: PlatformTarget,
        tier: CompatibilityTier,
        label: String,
        detail: String,
        device: String? = nil,
        reportPath: String? = nil,
        inProfileIndex: Bool,
        consoleLabel: String? = nil,
        verifiedNote: String? = nil
    ) {
        self.platform = platform
        self.tier = tier
        self.storedLabel = label
        self.storedDetail = detail
        self.device = device
        self.reportPath = reportPath
        self.inProfileIndex = inProfileIndex
        self.consoleLabel = consoleLabel
        self.verifiedNote = verifiedNote
    }
}

/// Profile-level metadata from `design/profiles_index.json` (never promoted to playable count).
public struct GameCompatibilityProfile: Equatable, Sendable {
    public let titleID: String
    public let name: String
    public let console: String
    public let hasPatchesPy: Bool
    public let multiProgram: Bool
    public let fpsTarget: Int
    public let fpsMax: Int
    public let inProfileIndex: Bool
    private let platformBadges: [PlatformTarget: PlatformCompatibilityBadge]

    public init(
        titleID: String,
        name: String,
        console: String,
        hasPatchesPy: Bool,
        multiProgram: Bool,
        fpsTarget: Int,
        fpsMax: Int,
        inProfileIndex: Bool,
        platformBadges: [PlatformTarget: PlatformCompatibilityBadge]
    ) {
        self.titleID = titleID
        self.name = name
        self.console = console
        self.hasPatchesPy = hasPatchesPy
        self.multiProgram = multiProgram
        self.fpsTarget = fpsTarget
        self.fpsMax = fpsMax
        self.inProfileIndex = inProfileIndex
        self.platformBadges = platformBadges
    }

    public func badge(for platform: PlatformTarget) -> PlatformCompatibilityBadge {
        if let existing = platformBadges[platform] {
            return existing
        }
        return CompatibilityCatalog.genericBadge(for: platform)
    }

    public var allPlatformBadges: [PlatformCompatibilityBadge] {
        PlatformTarget.allCases.map { badge(for: $0) }
    }
}

/// Aggregate catalog statistics separating profile inventory from real-hardware verified counts.
public struct CompatibilityCatalogSummary: Codable, Equatable, Sendable {
    public let engineCommit: String
    public let policy: String
    public let totalProfiles: Int
    public let switch1Profiles: Int
    public let switch2Profiles: Int
    public let verifiedCounts: [String: Int]

    public init(
        engineCommit: String,
        policy: String,
        totalProfiles: Int,
        switch1Profiles: Int,
        switch2Profiles: Int,
        verifiedCounts: [String: Int]
    ) {
        self.engineCommit = engineCommit
        self.policy = policy
        self.totalProfiles = totalProfiles
        self.switch1Profiles = switch1Profiles
        self.switch2Profiles = switch2Profiles
        self.verifiedCounts = verifiedCounts
    }

    public func verifiedCount(for platform: PlatformTarget) -> Int {
        verifiedCounts[CompatibilityCatalog.platformKey(for: platform)] ?? 0
    }
}

/// Offline per-platform compatibility catalog backed by `design/profiles_index.json`.
public final class CompatibilityCatalog: Sendable {
    private static let bundled = loadBundled()
    private static let lock = NSLock()
    private nonisolated(unsafe) static var installed: CompatibilityCatalog?
    public static var shared: CompatibilityCatalog { lock.withLock { installed ?? bundled } }

    public static func select(_ catalog: CompatibilityCatalog?) {
        lock.withLock { installed = catalog }
    }

    public let summary: CompatibilityCatalogSummary
    public let labels: [String: String]
    private let profilesByID: [String: GameCompatibilityProfile]

    public init(
        summary: CompatibilityCatalogSummary,
        labels: [String: String],
        profilesByID: [String: GameCompatibilityProfile]
    ) {
        self.summary = summary
        self.labels = labels
        self.profilesByID = profilesByID
    }

    public static func platformKey(for platform: PlatformTarget) -> String {
        switch platform {
        case .macOS: return "mac"
        case .android: return "android"
        case .windowsX64: return "windows"
        case .iOS: return "ios"
        }
    }

    public static func localizedDetail(
        tier: CompatibilityTier,
        platform: PlatformTarget,
        consoleLabel: String,
        device: String?,
        note: String?
    ) -> String {
        switch tier {
        case .verifiedPlayable:
            let parts = [device, note].compactMap { s -> String? in
                guard let s, !s.isEmpty else { return nil }
                return s
            }
            return parts.isEmpty
                ? L(
                    "已在 \(platform.displayName) 真机实测可玩（详见留档报告）",
                    "Verified playable on real \(platform.displayName) hardware (see archived report)."
                )
                : parts.joined(separator: " · ")
        case .nxnativeProfile:
            return L(
                "已收录 \(consoleLabel) nxnative / karto-engine Profile，本机尚未实测留档。",
                "\(consoleLabel) nxnative / karto-engine profile is indexed; not yet hardware-verified on this platform."
            )
        case .profileUnverified:
            return L(
                "已收录 \(consoleLabel) Profile，但 \(platform.displayName) 尚无实机验证留档；Profile 收录数不等于可玩数量。",
                "\(consoleLabel) profile is indexed, but not yet verified on \(platform.displayName) hardware. Profile count does not equal playable count."
            )
        case .genericMode:
            return L(
                "未收录专属 Profile，将以通用模式在 \(platform.displayName) 运行，可能存在渲染、内存或启动兼容风险。",
                "No dedicated profile indexed. Runs on \(platform.displayName) in Generic Mode with potential rendering, memory, or boot risks."
            )
        }
    }

    public static func genericBadge(for platform: PlatformTarget) -> PlatformCompatibilityBadge {
        PlatformCompatibilityBadge(
            platform: platform,
            tier: .genericMode,
            label: CompatibilityTier.genericMode.defaultLabel,
            detail: localizedDetail(tier: .genericMode, platform: platform, consoleLabel: "Switch 1", device: nil, note: nil),
            device: nil,
            reportPath: nil,
            inProfileIndex: false
        )
    }

    private final class BundleToken {}
    public static let resourceBundleName = "Karto_KartoCore.bundle"

    /// Resolves `Karto_KartoCore.bundle` safely across relocatable macOS `.app` bundles
    /// (`Contents/Resources/`), `swift run`, and `swift test` without triggering SwiftPM's
    /// hardcoded build-path `fatalError`.
    public static func resolveResourceBundle() -> Bundle {
        var candidates: [URL] = []
        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL)
        }
        candidates.append(Bundle.main.bundleURL)
        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(execDir)
        }
        let classBundle = Bundle(for: BundleToken.self)
        if let classResURL = classBundle.resourceURL {
            candidates.append(classResURL)
        }
        candidates.append(classBundle.bundleURL)
        candidates.append(classBundle.bundleURL.deletingLastPathComponent())

        for root in candidates {
            let candidate = root.appendingPathComponent(resourceBundleName, isDirectory: true)
            if let loaded = Bundle(url: candidate) {
                return loaded
            }
        }
        return Bundle.module
    }

    /// Loads the bundled `profiles_index.json` resource from `KartoCore`'s SwiftPM bundle.
    public static func loadBundled() -> CompatibilityCatalog {
        let bundle = resolveResourceBundle()
        if let url = bundle.url(forResource: "profiles_index", withExtension: "json"),
           let loaded = try? load(from: url) {
            return loaded
        }
        return CompatibilityCatalog(
            summary: CompatibilityCatalogSummary(
                engineCommit: "unknown",
                policy: L(
                    "Profile 收录数不等于可玩数量；仅具备真实设备留档报告的作品在该平台标记为已实测可玩。",
                    "Profile count does not equal playable count; only hardware-verified titles with archived reports are labeled Verified Playable."
                ),
                totalProfiles: 0,
                switch1Profiles: 0,
                switch2Profiles: 0,
                verifiedCounts: ["mac": 0, "android": 0, "windows": 0, "ios": 0]
            ),
            labels: [:],
            profilesByID: [:]
        )
    }

    public static func load(from url: URL) throws -> CompatibilityCatalog {
        let data = try Data(contentsOf: url)
        return try decode(from: data)
    }

    public static func decode(from data: Data) throws -> CompatibilityCatalog {
        let raw = try JSONDecoder().decode(RawProfilesIndex.self, from: data)
        var built: [String: GameCompatibilityProfile] = [:]
        built.reserveCapacity(raw.profiles.count)

        for (rawID, item) in raw.profiles {
            let tid = (try? BrandConfig.normalizeTitleID(rawID)) ?? rawID.uppercased()
            let consoleLabel = item.console == "switch2" ? "Switch 2" : "Switch 1"
            var badges: [PlatformTarget: PlatformCompatibilityBadge] = [:]
            for plat in PlatformTarget.allCases {
                let key = platformKey(for: plat)
                if let entry = item.platforms[key],
                   let tier = CompatibilityTier(rawValue: entry.tier) {
                    let label = entry.label.isEmpty ? tier.defaultLabel : entry.label
                    let detail = localizedDetail(
                        tier: tier,
                        platform: plat,
                        consoleLabel: consoleLabel,
                        device: entry.device,
                        note: entry.note
                    )
                    badges[plat] = PlatformCompatibilityBadge(
                        platform: plat,
                        tier: tier,
                        label: label,
                        detail: detail,
                        device: entry.device,
                        reportPath: entry.report,
                        inProfileIndex: true,
                        consoleLabel: consoleLabel,
                        verifiedNote: entry.note
                    )
                } else {
                    badges[plat] = genericBadge(for: plat)
                }
            }

            built[tid] = GameCompatibilityProfile(
                titleID: tid,
                name: item.name,
                console: item.console,
                hasPatchesPy: item.hasPatchesPy,
                multiProgram: item.multiProgram,
                fpsTarget: item.fpsTarget,
                fpsMax: item.fpsMax,
                inProfileIndex: true,
                platformBadges: badges
            )
        }

        let summary = CompatibilityCatalogSummary(
            engineCommit: raw.engineCommit,
            policy: raw.policy,
            totalProfiles: raw.summary.totalProfiles,
            switch1Profiles: raw.summary.switch1Profiles,
            switch2Profiles: raw.summary.switch2Profiles,
            verifiedCounts: raw.summary.verifiedCounts
        )
        return CompatibilityCatalog(summary: summary, labels: raw.labels, profilesByID: built)
    }

    public func profile(for titleID: String) -> GameCompatibilityProfile? {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return nil }
        return profilesByID[tid]
    }

    public func containsProfile(for titleID: String) -> Bool {
        profile(for: titleID) != nil
    }

    public func badge(for titleID: String, platform: PlatformTarget) -> PlatformCompatibilityBadge {
        if let profile = profile(for: titleID) {
            return profile.badge(for: platform)
        }
        return Self.genericBadge(for: platform)
    }

    public func allBadges(for titleID: String) -> [PlatformCompatibilityBadge] {
        PlatformTarget.allCases.map { badge(for: titleID, platform: $0) }
    }
}

// MARK: - Raw JSON Schema (`design/profiles_index.json`)

private struct RawProfilesIndex: Decodable {
    let schema: Int
    let engineCommit: String
    let policy: String
    let labels: [String: String]
    let summary: RawSummary
    let profiles: [String: RawProfile]
}

private struct RawSummary: Decodable {
    let totalProfiles: Int
    let switch1Profiles: Int
    let switch2Profiles: Int
    let verifiedCounts: [String: Int]
}

private struct RawProfile: Decodable {
    let titleId: String
    let name: String
    let console: String
    let hasPatchesPy: Bool
    let multiProgram: Bool
    let fpsTarget: Int
    let fpsMax: Int
    let platforms: [String: RawPlatformEntry]
}

private struct RawPlatformEntry: Decodable {
    let tier: String
    let label: String
    let device: String?
    let report: String?
    let note: String?
}
