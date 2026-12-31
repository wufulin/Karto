// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import Foundation
import os

/// User-selectable UI language persisted in `config/preferences.json` (`uiLanguage`).
///
/// Shares the exact serialized raw values (`"system"`, `"zh-Hans"`, `"en"`) with the
/// Windows `karto-core` Rust implementation and iOS shared shell.
public enum AppLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case system = "system"
    case zhHans = "zh-Hans"
    case en = "en"

    public var id: String { rawValue }

    /// Native display label shown in language pickers.
    public var menuTitle: String {
        switch self {
        case .system:
            return L("跟随系统", "Follow System")
        case .zhHans:
            return "简体中文"
        case .en:
            return "English"
        }
    }

    public static func parse(_ raw: String?) -> AppLanguage? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        let lower = trimmed.lowercased()
        switch lower {
        case "system", "auto":
            return .system
        case "zh", "zh-hans", "zh-cn", "zh_cn", "zh-hant", "zh-tw", "zh-hk":
            return .zhHans
        case "en", "en-us", "en_us", "en-gb", "en_gb":
            return .en
        default:
            if lower.hasPrefix("zh") { return .zhHans }
            if lower.hasPrefix("en") { return .en }
            return nil
        }
    }
}

/// Concrete resolved display language active at runtime.
public enum ResolvedLanguage: String, Codable, CaseIterable, Equatable, Sendable {
    case zhHans = "zh-Hans"
    case en = "en"

    public var isEnglish: Bool { self == .en }
    public var isChinese: Bool { self == .zhHans }

    public var locale: Locale {
        Locale(identifier: rawValue)
    }

    public var shortTag: String {
        switch self {
        case .zhHans: return "中文"
        case .en: return "EN"
        }
    }

    public var nativeName: String {
        switch self {
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

/// Thread-safe, zero-dependency bilingual localization runtime shared across
/// `KartoCore`, `KartoModel`, `KartoLauncher`, and `KartoApp`.
public enum KartoL10n {
    private struct State: Sendable {
        var preference: AppLanguage = .zhHans
        var resolved: ResolvedLanguage = .zhHans
    }

    private static let lock = OSAllocatedUnfairLock<State>(initialState: initialState())

    private static func initialState() -> State {
        if let envOverride = environmentOverride() {
            let resolved = resolve(envOverride, preferredLanguages: Locale.preferredLanguages)
            return State(preference: envOverride, resolved: resolved)
        }
        return State(preference: .zhHans, resolved: .zhHans)
    }

    public static func environmentOverride(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AppLanguage? {
        AppLanguage.parse(environment["KARTO_LANG"])
    }

    /// Resolves an `AppLanguage` preference against OS preferred languages.
    /// Chinese (`zh*`) maps to Simplified Chinese; all other languages default to English.
    public static func resolve(
        _ preference: AppLanguage,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> ResolvedLanguage {
        switch preference {
        case .zhHans:
            return .zhHans
        case .en:
            return .en
        case .system:
            guard let primary = preferredLanguages.first?.lowercased() else {
                return .en
            }
            return primary.hasPrefix("zh") ? .zhHans : .en
        }
    }

    public static var selectedPreference: AppLanguage {
        lock.withLock { $0.preference }
    }

    public static var current: ResolvedLanguage {
        lock.withLock { $0.resolved }
    }

    public static var isEnglish: Bool {
        current == .en
    }

    @discardableResult
    public static func setLanguage(
        _ preference: AppLanguage,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> ResolvedLanguage {
        let resolved = resolve(preference, preferredLanguages: preferredLanguages)
        lock.withLock { state in
            state.preference = preference
            state.resolved = resolved
        }
        return resolved
    }

    /// Runs `body` under a temporary language override and restores the previous state afterward.
    public static func withLanguage<T>(
        _ preference: AppLanguage,
        preferredLanguages: [String] = Locale.preferredLanguages,
        _ body: () throws -> T
    ) rethrows -> T {
        let previous = lock.withLock { $0 }
        _ = setLanguage(preference, preferredLanguages: preferredLanguages)
        defer {
            lock.withLock { $0 = previous }
        }
        return try body()
    }

    public static func text(
        _ zh: @autoclosure () -> String,
        en: @autoclosure () -> String
    ) -> String {
        isEnglish ? en() : zh()
    }
}

/// Concise bilingual string selector shared across all Karto Swift layers.
/// Evaluates only the active branch to avoid unnecessary interpolation work.
public func L(
    _ zh: @autoclosure () -> String,
    _ en: @autoclosure () -> String
) -> String {
    KartoL10n.isEnglish ? en() : zh()
}
