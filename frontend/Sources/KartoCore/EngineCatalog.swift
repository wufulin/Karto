import Foundation

/// Mac-side engine choices exposed in the Export Page engine drawer (`docs/02-ui-ux-design-spec.md` §4.2).
public enum MacEngineOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case generic         // karto-engine (nxnative / droidplay-core lineage) universal engine
    case macNativeGames  // MacNativeGames (12 titles: 5 unified shared-save, 7 per-game standalone)
    case kidWithSword    // Kid with Sword (OoT Switch 2: 0400486024DEC000)
    case noLagKart       // No Lag Kart (Mario Kart World Switch 2: 0400C3F00006E000)
    case nxkit           // nxkit (independent save structure)

    public var id: String { rawValue }

    public var isTuned: Bool {
        switch self {
        case .macNativeGames, .kidWithSword, .noLagKart:
            return true
        case .generic, .nxkit:
            return false
        }
    }

    public var shortName: String {
        switch self {
        case .generic: return L("通用引擎", "Universal Engine")
        case .macNativeGames: return L("MacNativeGames 特调", "MacNativeGames Tuned")
        case .kidWithSword: return L("Kid with Sword 特调", "Kid with Sword Tuned")
        case .noLagKart: return L("No Lag Kart 特调", "No Lag Kart Tuned")
        case .nxkit: return L("nxkit 引擎", "nxkit Engine")
        }
    }

    public func detailedLabel(for titleID: String) -> String {
        let tid = (try? BrandConfig.normalizeTitleID(titleID)) ?? titleID.uppercased()
        switch self {
        case .generic:
            return L("通用引擎", "Universal Engine")
        case .macNativeGames:
            if EngineCatalog.macNativeGamesUnifiedTitleIDs.contains(tid) {
                return L("MacNativeGames 特调 · 统一构建", "MacNativeGames Tuned · Unified Build")
            }
            return L("MacNativeGames 独立移植 · 仅 Mac", "MacNativeGames Standalone Port · Mac Only")
        case .kidWithSword:
            return L("Kid with Sword 特调", "Kid with Sword Tuned")
        case .noLagKart:
            return L("No Lag Kart 特调 · 仅 Mac", "No Lag Kart Tuned · Mac Only")
        case .nxkit:
            return L("nxkit 引擎 · 仅 Mac", "nxkit Engine · Mac Only")
        }
    }

    public func saveBadgeText(for titleID: String) -> String {
        if EngineCatalog.sharesSaveWithAndroid(macEngine: self, titleID: titleID) {
            if self == .macNativeGames {
                return L("统一构建 · 存档互通", "Unified Build · Shared Saves")
            }
            return L("存档互通", "Shared Saves")
        }
        return L("独立存档 · 不互通", "Isolated Saves · Not Shared")
    }

    public var repositorySlug: String? {
        switch self {
        case .generic: return "wufulin/karto-engine"
        case .macNativeGames: return "ly05010419/MacNativeGames"
        case .kidWithSword: return "cheemu21/kid-with-sword-remake"
        case .noLagKart: return "kingbumi31/no-lag-kart"
        case .nxkit: return nil
        }
    }
}

/// Android compatibility status persisted in `catalog.json` (backed by `CompatibilityCatalog`).
public struct AndroidCompatBadge: Codable, Equatable, Sendable {
    public enum Tier: String, Codable, Equatable, Sendable {
        case verifiedOnDevice
        case profileUnverified
        case genericMode
        // Legacy v0.5 cached values retained for backward-compatible catalog.json decoding.
        case playable
        case inGame
        case unverified

        public init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            if let direct = Tier(rawValue: raw) {
                self = direct
                return
            }
            // Accept snake_case compatibility tiers serialized by Windows Rust karto-core (Phase E4).
            switch raw {
            case "verified_playable": self = .verifiedOnDevice
            case "profile_unverified", "nxnative_profile": self = .profileUnverified
            case "generic_mode": self = .genericMode
            default: self = .genericMode
            }
        }
    }

    public let tier: Tier
    private let storedLabel: String
    private let storedDetail: String?

    public var label: String {
        switch tier {
        case .verifiedOnDevice, .playable:
            return CompatibilityTier.verifiedPlayable.defaultLabel
        case .profileUnverified, .inGame:
            return CompatibilityTier.profileUnverified.defaultLabel
        case .genericMode, .unverified:
            return CompatibilityTier.genericMode.defaultLabel
        }
    }

    public var detail: String? {
        if let storedDetail, !storedDetail.isEmpty {
            if KartoL10n.isEnglish && Self.containsLegacyChinese(storedDetail) {
                switch tier {
                case .verifiedOnDevice, .playable:
                    return CompatibilityCatalog.localizedDetail(
                        tier: .verifiedPlayable, platform: .android, consoleLabel: "Switch 1", device: nil, note: nil
                    )
                case .profileUnverified, .inGame:
                    return CompatibilityCatalog.localizedDetail(
                        tier: .profileUnverified, platform: .android, consoleLabel: "Switch 1", device: nil, note: nil
                    )
                case .genericMode, .unverified:
                    return CompatibilityCatalog.genericBadge(for: .android).detail
                }
            }
            return storedDetail
        }
        return nil
    }

    private static func containsLegacyChinese(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    enum CodingKeys: String, CodingKey {
        case tier
        case storedLabel = "label"
        case storedDetail = "detail"
    }

    public init(tier: Tier, label: String, detail: String? = nil) {
        self.tier = tier
        self.storedLabel = label
        self.storedDetail = detail
    }

    public init(from badge: PlatformCompatibilityBadge) {
        let mapped: Tier
        switch badge.tier {
        case .verifiedPlayable: mapped = .verifiedOnDevice
        case .profileUnverified, .nxnativeProfile: mapped = .profileUnverified
        case .genericMode: mapped = .genericMode
        }
        self.tier = mapped
        self.storedLabel = badge.label
        self.storedDetail = badge.detail
    }

    public static var unverified: AndroidCompatBadge {
        AndroidCompatBadge(
            tier: .genericMode,
            label: CompatibilityTier.genericMode.defaultLabel,
            detail: CompatibilityCatalog.genericBadge(for: .android).detail
        )
    }
}

/// Accurate tuned-engine allowlists & save interoperability rules mirrored from NX2Apple
/// (`EngineUpstream.swift`, `MacNativeGamesBuilder.swift`, `MngSharedSave.swift`).
public enum EngineCatalog {
    public static let ootSwitch2TitleID = "0400486024DEC000"
    public static let mkwSwitch2TitleID = "0400C3F00006E000"

    /// 5 MacNativeGames unified-builder titles that share external `DM_SAVE` with `dm/host` (MNG #2375).
    public static let macNativeGamesUnifiedTitleIDs: Set<String> = [
        "0100F2C0115B6000", // The Legend of Zelda: Tears of the Kingdom
        "01007EF00011E000", // The Legend of Zelda: Breath of the Wild
        "0400486024DEC000", // The Legend of Zelda: Ocarina of Time (Switch 2)
        "040074A01BF12000", // Donkey Kong Bananza (Switch 2)
        "0400A3A01EE4C000", // Pokémon Pokopia (Switch 2)
    ]

    /// 7 MacNativeGames standalone per-game ports with independent save layout (do NOT share `DM_SAVE`).
    public static let macNativeGamesStandaloneTitleIDs: Set<String> = [
        "010093801237C000", // Metroid Dread
        "01002DA013484000", // The Legend of Zelda: Skyward Sword HD
        "010048900CF64000", // WORLDEND SYNDROME
        "0100FE701475A000", // Teenage Mutant Ninja Turtles: Shredder's Revenge
        "01006F8002326000", // Animal Crossing: New Horizons
        "01008CF01BAAC000", // The Legend of Zelda: Echoes of Wisdom
        "0100000000010000", // Super Mario Odyssey
    ]

    public static let macNativeGamesAllTitleIDs: Set<String> =
        macNativeGamesUnifiedTitleIDs.union(macNativeGamesStandaloneTitleIDs)

    /// Returns tuned engines allowed for `titleID` (empty for titles without specialized engines).
    public static func tunedEngines(for titleID: String) -> [MacEngineOption] {
        guard let tid = try? BrandConfig.normalizeTitleID(titleID) else { return [] }
        var out: [MacEngineOption] = []
        if tid == ootSwitch2TitleID {
            out.append(.kidWithSword)
        }
        if tid == mkwSwitch2TitleID {
            out.append(.noLagKart)
        }
        if macNativeGamesAllTitleIDs.contains(tid) {
            out.append(.macNativeGames)
        }
        return out
    }

    /// Returns the preferred tuned engine for Mac-only builds, if one exists.
    public static func recommendedTunedEngine(for titleID: String) -> MacEngineOption? {
        tunedEngines(for: titleID).first
    }

    /// Returns all Mac engine choices to display in the Export Page drawer for `titleID`.
    public static func availableMacEngines(for titleID: String) -> [MacEngineOption] {
        var options: [MacEngineOption] = [.generic]
        options.append(contentsOf: tunedEngines(for: titleID))
        options.append(.nxkit)
        return options
    }

    /// Per `docs/02-ui-ux-design-spec.md` §4.2:
    /// - Multi-platform selection ALWAYS defaults to `.generic` for consistent behavior and shared saves.
    /// - Mac-only selection defaults to the matching tuned engine when available.
    public static func defaultMacEngine(
        for titleID: String,
        macSelected: Bool,
        androidSelected: Bool
    ) -> MacEngineOption {
        if macSelected && !androidSelected, let tuned = recommendedTunedEngine(for: titleID) {
            return tuned
        }
        return .generic
    }

    /// Strict save-interoperability classification with Android's `droidplay-core` (`dm/host`).
    public static func sharesSaveWithAndroid(macEngine: MacEngineOption, titleID: String) -> Bool {
        let tid = (try? BrandConfig.normalizeTitleID(titleID)) ?? titleID.uppercased()
        switch macEngine {
        case .generic, .kidWithSword, .noLagKart:
            return true
        case .macNativeGames:
            return macNativeGamesUnifiedTitleIDs.contains(tid)
        case .nxkit:
            return false
        }
    }

    /// Only show the cross-platform save incompatibility warning when the chosen Mac engine does NOT
    /// share saves with `dm/host` AND (Android is selected OR the game already has an Android build).
    public static func shouldShowSaveIncompatibilityWarning(
        macEngine: MacEngineOption,
        titleID: String,
        macSelected: Bool,
        androidSelected: Bool,
        gameHasAndroidBuild: Bool
    ) -> Bool {
        guard macSelected else { return false }
        guard !sharesSaveWithAndroid(macEngine: macEngine, titleID: titleID) else { return false }
        return androidSelected || gameHasAndroidBuild
    }

    /// Resolves per-platform compatibility strictly from `design/profiles_index.json`
    /// (`docs/08-karto-engine-spec.md` §5). Never treats profile presence as verified playable.
    public static func compatibilityBadge(
        for titleID: String,
        platform: PlatformTarget,
        catalog: CompatibilityCatalog = .shared
    ) -> PlatformCompatibilityBadge {
        catalog.badge(for: titleID, platform: platform)
    }

    /// Resolves Android compatibility badge from `CompatibilityCatalog` (`profiles_index.json`).
    public static func androidCompatStatus(for titleID: String, engineRoot: URL?) -> AndroidCompatBadge {
        _ = engineRoot
        return AndroidCompatBadge(from: CompatibilityCatalog.shared.badge(for: titleID, platform: .android))
    }
}
