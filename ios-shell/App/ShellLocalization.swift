// Bilingual localization (Simplified Chinese / English) for Karto iOS 26+ Shared Shell.
import Foundation
import SwiftUI

enum ShellLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case zhHans = "zh-Hans"
    case en = "en"

    var id: String { rawValue }
}

enum ShellResolvedLanguage: String, Equatable {
    case zhHans = "zh-Hans"
    case en = "en"

    var locale: Locale {
        Locale(identifier: rawValue)
    }

    var shortCode: String {
        switch self {
        case .zhHans: return "中"
        case .en: return "EN"
        }
    }
}

@MainActor
final class ShellL10nStore: ObservableObject {
    static let shared = ShellL10nStore()
    static let defaultsKey = "karto.shell.uiLanguage"

    @Published private(set) var preference: ShellLanguage
    @Published private(set) var resolved: ShellResolvedLanguage

    init(defaults: UserDefaults = .standard) {
        let raw = defaults.string(forKey: Self.defaultsKey)
        let pref = raw.flatMap(ShellLanguage.init(rawValue:)) ?? .system
        self.preference = pref
        self.resolved = Self.resolve(pref)
    }

    func setLanguage(_ next: ShellLanguage, defaults: UserDefaults = .standard) {
        preference = next
        resolved = Self.resolve(next)
        defaults.set(next.rawValue, forKey: Self.defaultsKey)
    }

    static func resolve(
        _ pref: ShellLanguage,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> ShellResolvedLanguage {
        switch pref {
        case .zhHans: return .zhHans
        case .en: return .en
        case .system:
            let first = (preferredLanguages.first ?? "").lowercased()
            return first.hasPrefix("zh") ? .zhHans : .en
        }
    }
}

@MainActor
func SL(_ zh: String, _ en: String) -> String {
    ShellL10nStore.shared.resolved == .en ? en : zh
}
