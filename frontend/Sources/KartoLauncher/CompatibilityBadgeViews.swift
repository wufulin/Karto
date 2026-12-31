// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import KartoCore
import SwiftUI

/// Per-platform compatibility badge pill strictly following `docs/08-karto-engine-spec.md` §5.
///
/// Distinguishes hardware-verified playability (`已实测可玩`) from unverified profile hits
/// (`Profile 已收录 · 本平台未验证` / `nxnative Profile`) and unmatched titles (`通用模式`).
struct CompatibilityBadgePill: View {
    let badge: PlatformCompatibilityBadge
    var prefix: String? = nil
    var compact: Bool = false
    @Environment(\.kartoLanguage) private var kartoLanguage

    private var iconName: String {
        switch badge.tier {
        case .verifiedPlayable: return "checkmark.seal.fill"
        case .nxnativeProfile: return "doc.text.fill"
        case .profileUnverified: return "tag.fill"
        case .genericMode: return "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch badge.tier {
        case .verifiedPlayable: return KartoTheme.stateOk
        case .nxnativeProfile: return KartoTheme.platformMac
        case .profileUnverified: return KartoTheme.textSecondary
        case .genericMode: return KartoTheme.stateWarn
        }
    }

    private var backgroundFill: Color {
        switch badge.tier {
        case .verifiedPlayable: return KartoTheme.stateOk.opacity(0.16)
        case .nxnativeProfile: return KartoTheme.platformMac.opacity(0.16)
        case .profileUnverified: return Color.white.opacity(0.08)
        case .genericMode: return KartoTheme.stateWarn.opacity(0.16)
        }
    }

    private var borderStroke: Color {
        switch badge.tier {
        case .verifiedPlayable: return KartoTheme.stateOk.opacity(0.40)
        case .nxnativeProfile: return KartoTheme.platformMac.opacity(0.38)
        case .profileUnverified: return Color.white.opacity(0.18)
        case .genericMode: return KartoTheme.stateWarn.opacity(0.42)
        }
    }

    private var text: String {
        if let prefix, !prefix.isEmpty {
            return L("\(prefix)：\(badge.label)", "\(prefix): \(badge.label)")
        }
        return badge.label
    }

    var body: some View {
        let _ = kartoLanguage
        HStack(spacing: compact ? 4 : 5) {
            Image(systemName: iconName)
                .font(.system(size: compact ? 9.5 : 10.5, weight: .bold))
            Text(text)
                .font(.manrope(compact ? 10.5 : 11.5, .bold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, compact ? 7 : 9)
        .padding(.vertical, compact ? 2.5 : 3.5)
        .background(Capsule().fill(backgroundFill))
        .overlay(Capsule().strokeBorder(borderStroke, lineWidth: 1))
        .help(tooltipText)
        .accessibilityLabel(text)
        .accessibilityHint(badge.detail)
    }

    private var tooltipText: String {
        var lines = [L("\(badge.platform.displayName)：\(badge.label)", "\(badge.platform.displayName): \(badge.label)"), badge.detail]
        if let report = badge.reportPath, !report.isEmpty {
            lines.append(L("留档报告：\(report)", "Report: \(report)"))
        }
        return lines.joined(separator: "\n")
    }
}

/// Warning banner displayed when a game does not match any profile in `design/profiles_index.json`.
struct GenericModeRiskBanner: View {
    let customMessage: String?
    @Environment(\.kartoLanguage) private var kartoLanguage

    init(message: String? = nil) {
        self.customMessage = message
    }

    private var resolvedMessage: String {
        customMessage ?? L(
            "未收录专属 Profile，将以「通用模式」尝试运行，可能存在渲染、内存或启动兼容风险。",
            "No dedicated profile indexed. Runs in Generic Mode with potential rendering, memory, or boot risks."
        )
    }

    var body: some View {
        let _ = kartoLanguage
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(KartoTheme.stateWarn)
            Text(resolvedMessage)
                .font(.manrope(12, .medium))
                .foregroundStyle(Color(red: 0.992, green: 0.902, blue: 0.541))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(KartoTheme.stateWarn.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(KartoTheme.stateWarn.opacity(0.28), lineWidth: 1)
        )
    }
}

/// Honest policy summary separating Profile inventory counts from per-platform verified counts.
struct CompatibilityPolicyFootnote: View {
    let catalog: CompatibilityCatalog
    @Environment(\.kartoLanguage) private var kartoLanguage

    init(catalog: CompatibilityCatalog = .shared) {
        self.catalog = catalog
    }

    var body: some View {
        let _ = kartoLanguage
        let s = catalog.summary
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(KartoTheme.textTertiary)
            Text(L(
                "已收录 \(s.totalProfiles) 份 Profile（Switch 1：\(s.switch1Profiles) · Switch 2：\(s.switch2Profiles)）；Profile 收录数不等于可玩数量，仅真机实测留档的平台标注「已实测可玩」。",
                "\(s.totalProfiles) profiles indexed (Switch 1: \(s.switch1Profiles) · Switch 2: \(s.switch2Profiles)). Profile count does not equal playable count — only hardware-verified platforms are marked Verified Playable."
            ))
            .font(.manrope(11.5, .regular))
            .foregroundStyle(KartoTheme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
