// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import AppKit
import KartoCore
import KartoModel
import SwiftUI

/// In-modal cover candidate picker opened from the editor's "选择其他封面" action.
/// Displays verified regional official covers and local game icons without exposing technical IDs,
/// updates only the uncommitted draft until Save, and lets the user restore automatic matching anytime.
struct CoverCandidatePickerView: View {
    @ObservedObject var controller: GameIntakeController
    let appStore: AppStore
    let row: GameIntakeRow
    @Environment(\.kartoLanguage) private var kartoLanguage

    var body: some View {
        let _ = kartoLanguage
        ZStack {
            Color.black.opacity(0.45)
                .contentShape(Rectangle())
                .onTapGesture { controller.closeCandidatePicker() }

            VStack(alignment: .leading, spacing: 14) {
                header
                content
                footer
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(width: 744, height: 516)
            .background {
                let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                shape.fill(LinearGradient(
                    colors: [
                        Color(red: 0.13, green: 0.19, blue: 0.25),
                        Color(red: 0.055, green: 0.095, blue: 0.148),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .overlay(shape.strokeBorder(.white.opacity(0.22)))
                .shadow(color: .black.opacity(0.5), radius: 32, y: 16)
            }
        }
        .buttonStyle(.plain)
    }

    private var header: some View {
        let heading = L("选择其他封面", "Choose Another Cover")
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(heading)
                    .font(.kartoDisplay(24, for: heading))
                    .foregroundStyle(KartoTheme.primary)
                Text(row.draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L("未命名", "Untitled") : row.draft.title)
                    .font(.manrope(13, .semibold))
                    .foregroundStyle(KartoTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            if controller.loadingCandidates {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text(L("正在获取各区官方封面…", "Fetching official regional covers…"))
                        .font(.manrope(12, .semibold))
                        .foregroundStyle(KartoTheme.textSecondary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(.white.opacity(0.08), in: Capsule())
            }

            Button(action: controller.closeCandidatePicker) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(L("关闭候选面板", "Close Cover Picker"))
        }
    }

    @ViewBuilder
    private var content: some View {
        if controller.candidates.isEmpty && controller.loadingCandidates {
            VStack(spacing: 12) {
                ProgressView()
                Text(L("正在查找该游戏的可用封面版本…", "Searching for available cover editions…"))
                    .font(.manrope(14, .semibold))
                    .foregroundStyle(KartoTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if controller.candidates.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(KartoTheme.textTertiary)
                Text(L("暂未获取到其他可用封面", "No Other Covers Found"))
                    .font(.manrope(16, .bold))
                    .foregroundStyle(KartoTheme.textPrimary)
                Text(L("当前可能处于离线状态，或商店暂未收录此游戏，你可以重试或从本地选择图片。", "You may be offline or this title is not listed in the store. Retry or choose a local image."))
                    .font(.manrope(13, .medium))
                    .foregroundStyle(KartoTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                HStack(spacing: 10) {
                    Button(L("重新查找", "Retry"), systemImage: "arrow.clockwise") {
                        controller.openCandidatePicker(appStore: appStore)
                    }
                    .buttonStyle(KartoSecondaryButtonStyle(size: .small))

                    Button(L("从本地选择", "Choose Local…"), systemImage: "photo") {
                        if let url = MacDesktopHelpers.pickGameCover() {
                            controller.replaceCover(from: url)
                        }
                    }
                    .buttonStyle(KartoPrimaryButtonStyle(size: .small))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12),
                        GridItem(.flexible(), spacing: 12),
                    ],
                    spacing: 12
                ) {
                    ForEach(controller.candidates) { candidate in
                        CandidateCard(
                            candidate: candidate,
                            titleID: row.id,
                            title: row.draft.title,
                            isSelected: isCandidateSelected(candidate)
                        ) {
                            controller.selectCandidate(candidate)
                        }
                    }
                }
                .padding(.vertical, 2)
                .padding(.horizontal, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text(L("点选版本即可预览，保存后永久锁定，不受自动刷新影响", "Pick any edition to preview; once saved it stays pinned and won't be overwritten"))
                .font(.manrope(12, .medium))
                .foregroundStyle(KartoTheme.textTertiary)
                .lineLimit(1)

            Spacer(minLength: 8)

            if row.draft.coverSelectionMode.isUserLocked {
                Button(L("恢复自动匹配", "Restore Auto-Match")) {
                    controller.restoreAutomaticCover(appStore: appStore)
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .small))
            }

            Button(L("返回", "Back"), action: controller.closeCandidatePicker)
                .buttonStyle(KartoSecondaryButtonStyle(size: .small))
        }
        .padding(.top, 10)
        .overlay(alignment: .top) { Divider() }
    }

    private func isCandidateSelected(_ candidate: ArtworkCandidate) -> Bool {
        if row.selectedCandidateID == candidate.id {
            return true
        }
        if row.draft.coverSelectionMode == .pinnedOnline,
           let pinned = row.draft.pinnedCoverSource,
           pinned.source == candidate.source && pinned.region == candidate.region && pinned.label == candidate.label {
            return true
        }
        return false
    }
}

private struct CandidateCard: View {
    let candidate: ArtworkCandidate
    let titleID: String
    let title: String
    let isSelected: Bool
    let choose: () -> Void
    @State private var hovered = false

    var body: some View {
        let preview = NSImage(data: candidate.imageData)
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 7) {
                let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                FoldArtwork(
                    titleID: titleID,
                    title: title,
                    image: preview,
                    focus: 0.5,
                    contain: false
                )
                .aspectRatio(1.68, contentMode: .fit)
                .clipShape(shape)
                .overlay(shape.strokeBorder(
                    isSelected ? KartoTheme.primary : .white.opacity(hovered ? 0.42 : 0.14),
                    lineWidth: isSelected ? 2.2 : 1
                ))
                .overlay(alignment: .topTrailing) {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(KartoTheme.primaryInk, KartoTheme.primary)
                            .padding(6)
                    }
                }

                HStack(spacing: 4) {
                    Text(candidate.label)
                        .font(.manrope(12.5, .bold))
                        .foregroundStyle(isSelected ? KartoTheme.primary : KartoTheme.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(candidate.subtitle)
                        .font(.manrope(11, .medium).monospacedDigit())
                        .foregroundStyle(KartoTheme.textTertiary)
                        .fixedSize()
                }
                .padding(.horizontal, 2)
            }
            .padding(7)
            .background {
                let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                cardShape.fill(isSelected ? KartoTheme.surfaceSelected.opacity(0.85) : .white.opacity(hovered ? 0.08 : 0.04))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}
