// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import KartoCore
import KartoModel
import SwiftUI

/// Multi-platform live build progress, failure recovery, completion delivery,
/// and sanitized diagnostic log screen (`docs/02-ui-ux-design-spec.md` §4.5 & `Phase I1`).
public struct ExportSessionView: View {
    @ObservedObject private var appStore: AppStore
    @ObservedObject private var session: ExportSessionStore
    @ObservedObject private var artworkStore: ArtworkStore

    public init(appStore: AppStore) {
        self.appStore = appStore
        self.session = appStore.exportSession
        self.artworkStore = appStore.artworkStore
    }

    public var body: some View {
        let game = session.activeGame ?? appStore.selectedGame

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let game {
                    sessionHeader(game: game)
                }

                if !session.platformQueue.isEmpty {
                    platformQueueStrip
                }

                overallProgressBanner

                if case .failed(let info) = session.phase, let game {
                    failureRecoveryCard(info: info, game: game)
                }

                if let game {
                    VStack(spacing: 14) {
                        ForEach(session.platformQueue) { platform in
                            SessionPlatformCardView(
                                platform: platform,
                                game: game,
                                appStore: appStore
                            )
                        }
                    }
                }

                diagnosticLogSection
            }
            .padding(.horizontal, KartoTheme.Spacing.page)
            .padding(.top, 20)
            .padding(.bottom, 34)
        }
    }

    // MARK: - Header

    private func sessionHeader(game: GameCatalogEntry) -> some View {
        let art = appStore.artwork(for: game)
        return HStack(spacing: 14) {
            GameCoverArtView(
                titleID: game.titleID,
                coverURL: art.coverURL,
                bannerURL: art.bannerURL,
                cornerRadius: 12
            )
            .frame(width: 52, height: 52)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(game.title)
                        .font(.manrope(21, .heavy))
                        .foregroundStyle(KartoTheme.textPrimary)
                        .lineLimit(1)
                    phaseStatusBadge
                }

                Text("\(game.titleID) · \(session.platformQueue.map(\.displayName).joined(separator: " + "))")
                    .font(.castMono(12, .medium))
                    .foregroundStyle(KartoTheme.textTertiary)
            }

            Spacer(minLength: 12)

            if session.phase == .running {
                Button(L("取消出包", "Cancel Export")) {
                    session.cancelSession()
                    appStore.openHome()
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .medium))
            } else {
                HStack(spacing: 8) {
                    Button(L("返回出包设置", "Back to Export")) {
                        appStore.openExport(for: game)
                    }
                    .buttonStyle(KartoSecondaryButtonStyle(size: .medium))

                    Button(L("返回游戏库", "Back to Library")) {
                        appStore.openHome()
                    }
                    .buttonStyle(KartoPrimaryButtonStyle(size: .medium))
                }
            }
        }
    }

    private var phaseStatusBadge: some View {
        let label: String
        let color: Color
        switch session.phase {
        case .idle:
            label = L("准备就绪", "Ready")
            color = KartoTheme.textTertiary
        case .running:
            label = L("正在出包", "Exporting")
            color = KartoTheme.platformMac
        case .completed:
            label = L("全部完成", "Completed")
            color = KartoTheme.stateOk
        case .failed:
            label = L("需要处理", "Action Needed")
            color = KartoTheme.stateError
        }

        return HStack(spacing: 5) {
            StatusDotView(color: color, size: 6)
            Text(label)
                .font(.manrope(11.5, .heavy))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3.5)
        .background(Capsule().fill(color.opacity(0.14)))
    }

    // MARK: - Platform Queue Strip

    private var platformQueueStrip: some View {
        HStack(spacing: 8) {
            ForEach(Array(session.platformQueue.enumerated()), id: \.element.id) { idx, platform in
                if idx > 0 {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(KartoTheme.textTertiary)
                }
                queuePill(for: platform)
            }
            Spacer()
        }
    }

    private func queuePill(for platform: PlatformTarget) -> some View {
        let done = session.artifactsByPlatform[platform] != nil
        let isActive = session.phase == .running && session.currentPlatform == platform
        let isFailed: Bool = {
            if case .failed(let info) = session.phase { return info.platform == platform }
            return false
        }()

        let accent = KartoTheme.accent(for: platform)
        let statusText: String
        let dotColor: Color
        if done {
            statusText = L("已完成", "Done")
            dotColor = KartoTheme.stateOk
        } else if isFailed {
            statusText = L("出错", "Failed")
            dotColor = KartoTheme.stateError
        } else if isActive {
            statusText = L("进行中", "Running")
            dotColor = accent
        } else if platform == .android && session.reusedSeedForAndroid {
            statusText = L("等待（将复用解包结果）", "Waiting (will reuse seed)")
            dotColor = KartoTheme.textTertiary
        } else {
            statusText = L("等待中", "Waiting")
            dotColor = KartoTheme.textTertiary
        }

        return HStack(spacing: 7) {
            if done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(KartoTheme.stateOk)
            } else {
                StatusDotView(color: dotColor, size: 7)
            }
            Text("\(platform.displayName) · \(statusText)")
                .font(.manrope(12, isActive ? .heavy : .semibold))
                .foregroundStyle(isActive || done ? KartoTheme.textPrimary : KartoTheme.textSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule().fill(isActive ? accent.opacity(0.14) : KartoTheme.surface)
        )
        .overlay(
            Capsule().stroke(isActive ? accent.opacity(0.45) : KartoTheme.border, lineWidth: 1)
        )
    }

    // MARK: - Overall Progress Card

    private var overallProgressBanner: some View {
        let fraction = session.overallProgressFraction
        let pct = Int((fraction * 100).rounded())
        let isFailed: Bool = {
            if case .failed = session.phase { return true }
            return false
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(pct)%")
                    .font(.manrope(CGFloat(DesignTokens.Typography.progressBig), .heavy).monospacedDigit())
                    .foregroundStyle(isFailed ? KartoTheme.stateError : KartoTheme.textPrimary)

                Spacer()

                HStack(spacing: 22) {
                    metricItem(label: L("已用时间", "Elapsed"), value: session.formattedElapsed)
                    metricItem(label: L("预计剩余", "ETA"), value: session.formattedETA)
                    if session.transferSpeedMiBPerSec != nil {
                        metricItem(label: L("推送速率", "Transfer"), value: session.formattedTransferSpeed, highlight: KartoTheme.platformAndroid)
                    }
                }
            }

            KartoProgressBar(
                value: session.phase == .running && fraction < 0.03 ? nil : fraction,
                height: 8,
                isFailed: isFailed
            )
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous).fill(KartoTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous).stroke(KartoTheme.border, lineWidth: 1))
    }

    private func metricItem(label: String, value: String, highlight: Color? = nil) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(label)
                .font(.manrope(11, .semibold))
                .foregroundStyle(KartoTheme.textTertiary)
            Text(value)
                .font(.manrope(15, .heavy).monospacedDigit())
                .foregroundStyle(highlight ?? KartoTheme.textPrimary)
        }
    }

    // MARK: - Failure Recovery Card

    private func failureRecoveryCard(info: ExportFailureInfo, game: GameCatalogEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.octagon.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(KartoTheme.stateError)

                Text("\(info.platform.displayName) · \(info.milestone.badgeNumber) \(info.milestone.title(for: info.platform))")
                    .font(.manrope(12, .heavy))
                    .foregroundStyle(KartoTheme.stateError)

                Spacer()
            }

            Text(info.headline)
                .font(.manrope(16, .heavy))
                .foregroundStyle(KartoTheme.textPrimary)

            Text(info.detail)
                .font(.manrope(13, .medium))
                .foregroundStyle(KartoTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button(info.kind.primaryActionTitle) {
                    if info.kind == .buildOrLinkFailed {
                        let suggested = "karto-\(game.titleID.lowercased())-diagnostic.txt"
                        if MacDesktopHelpers.saveDiagnosticReport(
                            contents: session.sanitizedDiagnosticSummary(),
                            suggestedFilename: suggested
                        ) != nil {
                            appStore.showToast(L("已保存完整脱敏诊断报告", "Saved sanitized diagnostic report"))
                        }
                    } else {
                        session.retryFromFailure()
                    }
                }
                .buttonStyle(KartoPrimaryButtonStyle(size: .medium))

                if info.kind.showsSecondaryRetry {
                    Button(L("重新构建", "Rebuild")) {
                        session.beginSession(for: game, experimentalBuild: false, installOnlyRetry: false)
                    }
                    .buttonStyle(KartoSecondaryButtonStyle(size: .medium))
                }

                Button(L("复制诊断摘要", "Copy Diagnostics")) {
                    MacDesktopHelpers.copyToClipboard(session.sanitizedDiagnosticSummary())
                    appStore.showToast(L("已复制脱敏诊断摘要（已移除用户名、序列号与密钥）", "Copied sanitized diagnostics (paths, serials, and keys redacted)"))
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .medium))
            }
            .padding(.top, 2)
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous).fill(KartoTheme.stateError.opacity(0.09)))
        .overlay(RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous).stroke(KartoTheme.stateError.opacity(0.42), lineWidth: 1))
    }

    // MARK: - Collapsible Diagnostic Log Section

    private var diagnosticLogSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        session.logExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(KartoTheme.textTertiary)
                            .rotationEffect(.degrees(session.logExpanded ? 90 : 0))
                        Text(session.logExpanded ? L("收起构建日志", "Hide Build Log") : L("展开构建日志", "Show Build Log"))
                            .font(.manrope(13, .heavy))
                            .foregroundStyle(KartoTheme.textPrimary)
                        Text(L("\(session.logs.count) 行", "\(session.logs.count) lines"))
                            .font(.manrope(11.5, .semibold).monospacedDigit())
                            .foregroundStyle(KartoTheme.textTertiary)
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                Button(L("复制诊断摘要", "Copy Diagnostics")) {
                    MacDesktopHelpers.copyToClipboard(session.sanitizedDiagnosticSummary())
                    appStore.showToast(L("已复制脱敏诊断摘要", "Copied sanitized diagnostics"))
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .small))

                Button(L("保存完整报告", "Save Full Report")) {
                    let tid = (session.activeGame?.titleID ?? "session").lowercased()
                    if MacDesktopHelpers.saveDiagnosticReport(
                        contents: session.sanitizedDiagnosticSummary(),
                        suggestedFilename: "karto-\(tid)-report.txt"
                    ) != nil {
                        appStore.showToast(L("已保存脱敏诊断报告", "Saved sanitized diagnostic report"))
                    }
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .small))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if session.logExpanded {
                Divider().overlay(KartoTheme.border)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(session.logs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.castMono(11.5, .regular))
                                .foregroundStyle(KartoTheme.textSecondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(14)
                }
                .frame(maxHeight: 220)
                .background(Color.black.opacity(0.28))
            }
        }
        .background(RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous).fill(KartoTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous).stroke(KartoTheme.border, lineWidth: 1))
    }
}
