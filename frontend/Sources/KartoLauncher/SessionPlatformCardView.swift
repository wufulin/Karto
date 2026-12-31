// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import KartoCore
import KartoModel
import SwiftUI

/// Per-platform milestone checklist and completion delivery card rendered inside `ExportSessionView`.
/// Supports Mac (①–④), Android (①–⑤ with ColorOS phone-confirmation hint), and iOS 26+ Shared Shell (①–⑤).
/// Intentionally exposes zero APK / EXE / IPA share or distribution entry points.
public struct SessionPlatformCardView: View {
    public let platform: PlatformTarget
    public let game: GameCatalogEntry
    @ObservedObject private var appStore: AppStore
    @ObservedObject private var session: ExportSessionStore

    public init(platform: PlatformTarget, game: GameCatalogEntry, appStore: AppStore) {
        self.platform = platform
        self.game = game
        self.appStore = appStore
        self.session = appStore.exportSession
    }

    public var body: some View {
        let accent = KartoTheme.accent(for: platform)
        let artifacts = session.artifactsByPlatform[platform]

        VStack(alignment: .leading, spacing: 14) {
            cardHeader(accent: accent, completed: artifacts != nil)

            if let artifacts {
                deliveryContent(artifacts: artifacts)
            } else {
                milestonesChecklist
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous).fill(KartoTheme.surface))
        .overlay(
            RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous)
                .stroke(artifacts != nil ? accent.opacity(0.42) : KartoTheme.border, lineWidth: 1)
        )
    }

    // MARK: - Card Header

    private func cardHeader(accent: Color, completed: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: platformSymbol)
                .font(.system(size: 14.5, weight: .bold))
                .foregroundStyle(accent)

            Text(platformTitle)
                .font(.manrope(15, .heavy))
                .foregroundStyle(KartoTheme.textPrimary)

            Spacer()

            if completed {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                    Text(L("已交付", "Delivered"))
                        .font(.manrope(11.5, .heavy))
                }
                .foregroundStyle(KartoTheme.stateOk)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(KartoTheme.stateOk.opacity(0.14)))
            } else if session.currentPlatform == platform && session.phase == .running {
                Text(L("执行中", "Running"))
                    .font(.manrope(11.5, .heavy))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(accent.opacity(0.14)))
            }
        }
    }

    private var platformSymbol: String {
        switch platform {
        case .macOS: return "laptopcomputer"
        case .android: return "iphone.gen3"
        case .iOS: return "ipad.and.iphone"
        case .windowsX64: return "desktopcomputer"
        }
    }

    private var platformTitle: String {
        switch platform {
        case .macOS: return L("这台 Mac · 原生 .app", "This Mac · Native .app")
        case .android: return L("Android · 独立 APK", "Android · Standalone APK")
        case .iOS: return L("iPhone / iPad · Karto 共享壳", "iPhone / iPad · Karto Shared Shell")
        case .windowsX64: return "Windows 11 x64"
        }
    }

    // MARK: - Live Milestones Checklist

    private var milestonesChecklist: some View {
        let list = ExportMilestoneKind.milestones(for: platform)
        let states = session.milestoneStates[platform] ?? [:]

        return VStack(alignment: .leading, spacing: 9) {
            ForEach(list) { ms in
                let state = states[ms] ?? .pending
                milestoneRow(ms: ms, state: state)

                if platform == .android,
                   ms == .installAndPushData,
                   !session.androidExportOnly,
                   case .running = state {
                    HStack(spacing: 8) {
                        Image(systemName: "iphone.radiowaves.left.and.right")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(KartoTheme.stateWarn)
                        Text(L(
                            "请在手机上确认安装（ColorOS 可能要求输入账号密码）；大游戏相同哈希 .romfs 将自动跳过重复推送",
                            "Confirm installation on your phone (ColorOS may ask for your password); matching .romfs hashes skip re-transfer automatically"
                        ))
                            .font(.manrope(12, .semibold))
                            .foregroundStyle(KartoTheme.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(KartoTheme.stateWarn.opacity(0.10)))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(KartoTheme.stateWarn.opacity(0.32), lineWidth: 1))
                }
            }
        }
    }

    private func milestoneRow(ms: ExportMilestoneKind, state: MilestoneRunState) -> some View {
        HStack(spacing: 10) {
            Group {
                switch state {
                case .pending:
                    StatusDotView(color: KartoTheme.textTertiary.opacity(0.6), size: 6)
                case .running:
                    ProgressView().controlSize(.mini)
                case .completed:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(KartoTheme.stateOk)
                case .failed:
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(KartoTheme.stateError)
                }
            }
            .frame(width: 18)

            Text("\(ms.badgeNumber) \(ms.title(for: platform))")
                .font(.manrope(13, state.isRunning ? .heavy : .semibold))
                .foregroundStyle(state.isPending ? KartoTheme.textTertiary : KartoTheme.textPrimary)

            Spacer(minLength: 10)

            switch state {
            case .pending:
                Text(L("等待", "Waiting"))
                    .font(.manrope(11.5, .regular))
                    .foregroundStyle(KartoTheme.textTertiary)
            case .running(let detail, let frac):
                HStack(spacing: 6) {
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.manrope(12, .semibold).monospacedDigit())
                            .foregroundStyle(KartoTheme.accent(for: platform))
                    } else if let frac {
                        Text("\(Int((min(max(frac, 0), 1) * 100).rounded()))%")
                            .font(.manrope(12, .bold).monospacedDigit())
                            .foregroundStyle(KartoTheme.accent(for: platform))
                    } else {
                        Text(L("进行中…", "Running…"))
                            .font(.manrope(12, .medium))
                            .foregroundStyle(KartoTheme.textSecondary)
                    }
                }
            case .completed(let detail):
                Text(detail ?? L("完成", "Done"))
                    .font(.manrope(12, .semibold))
                    .foregroundStyle(KartoTheme.stateOk)
            case .failed(let reason):
                Text(reason)
                    .font(.manrope(12, .bold))
                    .foregroundStyle(KartoTheme.stateError)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Completed Platform Delivery Cards

    @ViewBuilder
    private func deliveryContent(artifacts: ExportPlatformArtifacts) -> some View {
        switch platform {
        case .macOS:
            macDeliveryCard(artifacts: artifacts)
        case .android:
            androidDeliveryCard(artifacts: artifacts)
        case .iOS:
            iosDeliveryCard(artifacts: artifacts)
        case .windowsX64:
            EmptyView()
        }
    }

    private func macDeliveryCard(artifacts: ExportPlatformArtifacts) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let appURL = artifacts.macAppURL {
                Text(KartoFormat.abbreviatedPath(appURL.path))
                    .font(.castMono(12, .regular))
                    .foregroundStyle(KartoTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 10) {
                    Button {
                        MacDesktopHelpers.launchMacApp(at: appURL)
                        appStore.showToast(L("正在启动 \(game.title)（Mac）", "Launching \(game.title) (Mac)"))
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text(L("开始游戏", "Play"))
                        }
                    }
                    .buttonStyle(KartoPrimaryButtonStyle(size: .medium))

                    Button(L("在访达中显示", "Show in Finder")) {
                        MacDesktopHelpers.revealInFinder(appURL)
                    }
                    .buttonStyle(KartoSecondaryButtonStyle(size: .medium))
                }
            }

            personalUseNotice(L("产物包含游戏内容，仅限自用，请勿分享", "Output contains game content — personal use only, do not share"))
        }
    }

    private func androidDeliveryCard(artifacts: ExportPlatformArtifacts) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let deviceName = artifacts.installedDeviceName {
                HStack(spacing: 7) {
                    StatusDotView(color: KartoTheme.stateOk)
                    Text(L("已安装到 \(deviceName)", "Installed on \(deviceName)"))
                        .font(.manrope(13.5, .heavy))
                        .foregroundStyle(KartoTheme.textPrimary)
                }

                if let pkg = artifacts.androidPackageID {
                    Text(pkg)
                        .font(.castMono(11.5, .regular))
                        .foregroundStyle(KartoTheme.textTertiary)
                }

                HStack(spacing: 10) {
                    Button {
                        Task {
                            _ = await appStore.deviceStore.launchGameOnPhone(titleID: game.titleID)
                            if let msg = appStore.deviceStore.lastActionMessage {
                                appStore.showToast(msg)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text(L("在手机上打开", "Open on Phone"))
                        }
                    }
                    .buttonStyle(KartoPrimaryButtonStyle(size: .medium))

                    Button(L("备份存档 / 存档中心", "Back Up Saves / Save Center")) {
                        appStore.openSaveCenter(for: game)
                    }
                    .buttonStyle(KartoSecondaryButtonStyle(size: .medium))

                    if let apk = artifacts.androidAPKURL {
                        Button(L("在访达中显示", "Show in Finder")) {
                            MacDesktopHelpers.revealInFinder(apk)
                        }
                        .buttonStyle(KartoSecondaryButtonStyle(size: .medium))
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    if let apk = artifacts.androidAPKURL {
                        Text("APK: \(apk.lastPathComponent)")
                            .font(.castMono(12, .semibold))
                            .foregroundStyle(KartoTheme.textPrimary)
                    }
                    if let romfs = artifacts.androidRomfsURL {
                        Text(L("数据包：\(romfs.lastPathComponent)", "Data: \(romfs.lastPathComponent)"))
                            .font(.castMono(12, .regular))
                            .foregroundStyle(KartoTheme.textSecondary)
                    }
                }

                HStack(spacing: 10) {
                    if let targetURL = artifacts.androidAPKURL ?? artifacts.androidRomfsURL {
                        Button(L("在访达中显示", "Show in Finder")) {
                            MacDesktopHelpers.revealInFinder(targetURL)
                        }
                        .buttonStyle(KartoPrimaryButtonStyle(size: .medium))
                    }

                    Button(L("连接手机后安装", "Connect Phone to Install")) {
                        session.androidExportOnly = false
                        session.beginSession(for: game, experimentalBuild: false, installOnlyRetry: true)
                    }
                    .buttonStyle(KartoSecondaryButtonStyle(size: .medium))
                }
            }

            HStack(spacing: 7) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(KartoTheme.platformAndroid)
                Text(L("第一次在手机上打开会编译着色器，需要等待一会儿", "First launch on your phone compiles shaders and may take a moment"))
                    .font(.manrope(12, .medium))
                    .foregroundStyle(KartoTheme.textSecondary)
            }

            personalUseNotice(L(
                "卸载游戏会删除存档（可在游戏暂停菜单 ≡ 导出存档）· 产物包含游戏内容，仅限自用，请勿分享",
                "Uninstalling deletes saves (export via in-game ≡ menu) · Contains game content — personal use only, do not share"
            ))
        }
    }

    private func iosDeliveryCard(artifacts: ExportPlatformArtifacts) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let deviceName = artifacts.installedDeviceName {
                HStack(spacing: 7) {
                    StatusDotView(color: KartoTheme.stateOk)
                    Text(L("已安装到 \(deviceName)", "Installed on \(deviceName)"))
                        .font(.manrope(13.5, .heavy))
                        .foregroundStyle(KartoTheme.textPrimary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                if let fw = artifacts.iosFrameworkURL {
                    Text(L("游戏框架：\(fw.lastPathComponent)", "Framework: \(fw.lastPathComponent)"))
                        .font(.castMono(12, .semibold))
                        .foregroundStyle(KartoTheme.textPrimary)
                }
                if let img = artifacts.iosRomfsImageURL {
                    Text(L("数据镜像：\(img.lastPathComponent)", "Image: \(img.lastPathComponent)"))
                        .font(.castMono(12, .regular))
                        .foregroundStyle(KartoTheme.textSecondary)
                }
                if let bundle = artifacts.iosShellBundleID {
                    Text(L("共享壳标识：\(bundle)", "Shell ID: \(bundle)"))
                        .font(.castMono(11.5, .regular))
                        .foregroundStyle(KartoTheme.textTertiary)
                }
            }

            HStack(spacing: 10) {
                if artifacts.installedDeviceName != nil {
                    Button {
                        Task {
                            let res = await appStore.appleDeviceStore.launchShellOnActiveDevice(autoPlayTitleID: game.titleID)
                            appStore.showToast(res.succeeded
                                ? L("已在 iOS 设备上启动 Karto 共享壳", "Launched Karto Shared Shell on iOS device")
                                : L("无法自动启动，请在设备主屏幕点击 Karto 打开", "Could not auto-launch; tap Karto on your iOS Home Screen"))
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text(L("在 iOS 设备上打开", "Open on iOS Device"))
                        }
                    }
                    .buttonStyle(KartoPrimaryButtonStyle(size: .medium))
                }

                if let revealTarget = artifacts.iosFrameworkURL ?? artifacts.iosRomfsImageURL ?? artifacts.iosShellAppURL {
                    Button(L("在访达中显示", "Show in Finder")) {
                        MacDesktopHelpers.revealInFinder(revealTarget)
                    }
                    .buttonStyle(KartoSecondaryButtonStyle(size: .medium))
                }
            }

            personalUseNotice(L(
                "产物包含游戏内容，仅限自用，请勿分发签名包或游戏镜像",
                "Output contains game content — personal use only, never distribute signed packages or game images"
            ))
        }
    }

    private func personalUseNotice(_ text: String) -> some View {
        Text(text)
            .font(.manrope(11.5, .medium))
            .foregroundStyle(KartoTheme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private extension MilestoneRunState {
    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    var isPending: Bool {
        if case .pending = self { return true }
        return false
    }
}
