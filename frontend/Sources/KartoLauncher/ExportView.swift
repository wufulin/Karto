// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import KartoCore
import KartoModel
import SwiftUI

/// Four-platform Export configuration page (`docs/02-ui-ux-design-spec.md` §4.2 & `Phase I1`).
///
/// Presents selectable macOS / Android / iOS 26+ Shared Shell targets alongside the
/// Windows 11 x64 companion card, contextual device bars, collapsible engine drawer,
/// and inline preflight overlay.
public struct ExportView: View {
    public let game: GameCatalogEntry
    @ObservedObject private var appStore: AppStore
    @ObservedObject private var session: ExportSessionStore
    @ObservedObject private var deviceStore: AndroidDeviceStore
    @ObservedObject private var appleDeviceStore: AppleDeviceStore
    @ObservedObject private var engineStatus: EngineStatusStore
    @ObservedObject private var artworkStore: ArtworkStore

    public init(game: GameCatalogEntry, appStore: AppStore) {
        self.game = game
        self.appStore = appStore
        self.session = appStore.exportSession
        self.deviceStore = appStore.deviceStore
        self.appleDeviceStore = appStore.appleDeviceStore
        self.engineStatus = appStore.engineStatus
        self.artworkStore = appStore.artworkStore
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        gameSummaryHeader
                        platformCardsSection

                        if session.androidSelected {
                            ExportDeviceBarView(
                                deviceStore: deviceStore,
                                exportOnly: $session.androidExportOnly,
                                onInstallAdb: { installAdbTools() }
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        if session.iosSelected {
                            ExportIOSDeviceBarView(
                                appleStore: appleDeviceStore,
                                exportOnly: $session.iosExportOnly,
                                onRefresh: {
                                    Task { await appleDeviceStore.refresh() }
                                }
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        ExportEngineDrawerView(
                            game: game,
                            session: session,
                            deviceStore: deviceStore,
                            library: appStore.library,
                            artworkStore: artworkStore
                        )
                    }
                    .padding(.horizontal, KartoTheme.Spacing.page)
                    .padding(.top, 20)
                    .padding(.bottom, 28)
                }

                Divider().overlay(KartoTheme.border)

                exportActionFooter
                    .padding(.horizontal, KartoTheme.Spacing.page)
                    .padding(.vertical, 14)
                    .background(KartoTheme.canvas.opacity(0.76))
            }
            .disabled(session.preflightBusy)

            if session.showPreflight {
                PreflightOverlayView(appStore: appStore, session: session)
                    .padding(.trailing, KartoTheme.Spacing.page)
                    .padding(.bottom, 76)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .zIndex(20)
            }
        }
        .animation(.easeOut(duration: 0.18), value: session.androidSelected)
        .animation(.easeOut(duration: 0.18), value: session.iosSelected)
        .animation(.easeOut(duration: 0.18), value: session.showPreflight)
    }

    // MARK: - Game Header

    private var gameSummaryHeader: some View {
        let art = appStore.artwork(for: game)
        return HStack(spacing: 16) {
            GameCoverArtView(
                titleID: game.titleID,
                coverURL: art.coverURL,
                bannerURL: art.bannerURL,
                cornerRadius: 14
            )
            .frame(width: 60, height: 60)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(game.title)
                        .font(.manrope(CGFloat(DesignTokens.Typography.sectionTitle), .heavy))
                        .foregroundStyle(KartoTheme.textPrimary)
                        .lineLimit(1)

                    Text(game.titleID)
                        .font(.castMono(12, .semibold))
                        .foregroundStyle(KartoTheme.textTertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.06)))
                }

                HStack(spacing: 8) {
                    Text(game.switchGeneration.displayLabel)
                        .font(.manrope(11.5, .bold))
                        .foregroundStyle(game.switchGeneration == .switch2 ? KartoTheme.badgeSwitch2 : KartoTheme.textSecondary)
                    Text("·")
                        .foregroundStyle(KartoTheme.textTertiary)
                    Text("\(game.displayVersion) · \(game.contentSummary)")
                        .font(.manrope(12.5, .medium))
                        .foregroundStyle(KartoTheme.textSecondary)
                    if game.totalSizeBytes > 0 {
                        Text("·")
                            .foregroundStyle(KartoTheme.textTertiary)
                        Text(KartoFormat.bytes(game.totalSizeBytes))
                            .font(.manrope(12.5, .semibold).monospacedDigit())
                            .foregroundStyle(KartoTheme.textSecondary)
                    }
                }
            }

            Spacer(minLength: 12)

            Button {
                session.showPreflight = false
                appStore.openHome()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .bold))
                    Text(L("返回游戏库", "Back to Library"))
                }
            }
            .buttonStyle(KartoSecondaryButtonStyle(size: .small))
        }
    }

    // MARK: - Four-Platform Selection Grid

    private var platformCardsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("出包到哪些平台", "Target Platforms"))
                    .font(.manrope(14, .heavy))
                    .foregroundStyle(KartoTheme.textPrimary)
                Spacer()
                if session.macSelected && session.androidSelected {
                    Text(L("将先构建 Mac，Android 自动复用解包种子", "Builds Mac first; Android reuses the extracted seed automatically"))
                        .font(.manrope(12, .medium))
                        .foregroundStyle(KartoTheme.textTertiary)
                }
            }

            HStack(spacing: 12) {
                platformCard(
                    target: .macOS,
                    icon: "laptopcomputer",
                    title: L("这台 Mac", "This Mac"),
                    subtitle: L("Apple Silicon 原生 .app · Metal", "Native Apple Silicon .app · Metal"),
                    tag: game.hasMacBuild ? L("已出包", "Exported") : nil,
                    selected: session.macSelected,
                    enabled: true
                )

                platformCard(
                    target: .android,
                    icon: "iphone.gen3",
                    title: L("Android 独立 APK", "Android Standalone APK"),
                    subtitle: L("Vulkan · 免 JDK 打包 · adb 安装", "Vulkan · JDK-free · adb install"),
                    tag: androidTag,
                    selected: session.androidSelected,
                    enabled: true
                )

                platformCard(
                    target: .iOS,
                    icon: "ipad.and.iphone",
                    title: "iPhone / iPad",
                    subtitle: L("iOS 26+ 共享壳 · Metal 4", "iOS 26+ Shared Shell · Metal 4"),
                    tag: iosTag,
                    selected: session.iosSelected,
                    enabled: true
                )

                platformCard(
                    target: .windowsX64,
                    icon: "desktopcomputer",
                    title: "Windows 11 x64",
                    subtitle: L("Windows 版启动器提供", "Provided by Windows launcher"),
                    tag: L("Windows 端", "Windows App"),
                    selected: false,
                    enabled: false
                )
            }

            if !game.macCompat.inProfileIndex {
                GenericModeRiskBanner()
            }
        }
    }

    private var androidTag: String? {
        if !engineStatus.keystoreStatus.canProceedWithAndroidExport {
            return L("首次需备份签名", "Key Backup Required")
        }
        return game.hasAndroidBuild ? L("已出包", "Exported") : nil
    }

    private var iosTag: String? {
        let count = appleDeviceStore.shellState.games.count
        if count > 0 {
            return L("壳内 \(count) 款", "\(count) in Shell")
        }
        return game.hasIOSBuild ? L("已入壳", "In Shell") : "iOS 26+"
    }

    private func platformCard(
        target: PlatformTarget,
        icon: String,
        title: String,
        subtitle: String,
        tag: String?,
        selected: Bool,
        enabled: Bool
    ) -> some View {
        let accent = KartoTheme.accent(for: target)
        let shape = RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous)

        return Button {
            guard enabled else { return }
            session.togglePlatform(target)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(enabled ? accent : KartoTheme.textTertiary)

                    Spacer()

                    if enabled {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(selected ? accent : KartoTheme.textTertiary)
                    } else {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(KartoTheme.textTertiary)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.manrope(14, .heavy))
                        .foregroundStyle(enabled ? KartoTheme.textPrimary : KartoTheme.textSecondary)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.manrope(11.5, .medium))
                        .foregroundStyle(enabled ? KartoTheme.textSecondary : KartoTheme.textSecondary.opacity(0.8))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                VStack(alignment: .leading, spacing: 5) {
                    CompatibilityBadgePill(badge: game.compatibilityBadge(for: target), compact: true)

                    if let tag {
                        Text(tag)
                            .font(.manrope(10.5, .bold))
                            .foregroundStyle(enabled ? accent : KartoTheme.textSecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule().fill(enabled ? accent.opacity(0.14) : Color.white.opacity(0.07))
                            )
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
            .background(
                shape.fill(selected ? accent.opacity(0.10) : KartoTheme.surface)
            )
            .overlay(
                shape.stroke(selected ? accent.opacity(0.55) : KartoTheme.border, lineWidth: selected ? 1.5 : 1)
            )
            .opacity(enabled ? 1.0 : 0.68)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - Sticky Action Footer

    private var exportActionFooter: some View {
        let count = session.selectedPlatforms.count

        return HStack(spacing: 12) {
            HStack(spacing: 8) {
                Text(L("导出目录", "Export Folder"))
                    .font(.manrope(12, .semibold))
                    .foregroundStyle(KartoTheme.textTertiary)
                Text(KartoFormat.abbreviatedPath(engineStatus.exportRootDirectory.path))
                    .font(.castMono(12, .medium))
                    .foregroundStyle(KartoTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button(L("更改", "Change")) {
                    if let dir = MacDesktopHelpers.pickDirectory(
                        title: L("选择 Karto 导出目录", "Choose Karto Export Folder"),
                        message: L("生成的 Mac .app、Android APK 及相关文件将存放在此目录", "Generated Mac .app, Android APK, and companion files will be saved here"),
                        initialDirectory: engineStatus.exportRootDirectory
                    ) {
                        engineStatus.setExportRootDirectory(dir)
                    }
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .small))
            }

            Spacer(minLength: 12)

            Button(L("取消", "Cancel")) {
                session.showPreflight = false
                appStore.openHome()
            }
            .buttonStyle(KartoSecondaryButtonStyle(size: .medium))

            Button(count > 0
                   ? L("开始出包 · \(count) 个平台", count == 1 ? "Start Export · 1 Platform" : "Start Export · \(count) Platforms")
                   : L("请先选择平台", "Select a Platform")) {
                session.startPreflight(for: game)
            }
            .buttonStyle(KartoPrimaryButtonStyle(size: .medium))
            .disabled(count == 0 || session.preflightRunning)
        }
    }

    private func installAdbTools() {
        Task {
            appStore.showToast(L("正在从 Google 官方源安装 Android 连接工具（adb）…", "Installing Android connection tool (adb) from Google…"))
            let res = await engineStatus.repairToolchain(.installAndroidComponents)
            await deviceStore.refresh()
            let detail = res.stderr.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            appStore.showToast(res.succeeded
                ? L("Android 连接工具已就绪", "Android connection tool (adb) ready")
                : (detail.isEmpty
                    ? L("Android 连接工具安装未完成，请检查网络后重试", "Android tool installation incomplete; check your network and retry")
                    : L("安装未完成：\(detail)", "Installation incomplete: \(detail)")))
        }
    }
}
