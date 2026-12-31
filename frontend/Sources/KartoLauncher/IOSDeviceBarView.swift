import KartoCore
import KartoModel
import SwiftUI

/// Export Page iOS target device & Apple Development signing team bar (`Phase I1`).
public struct ExportIOSDeviceBarView: View {
    @ObservedObject private var appleStore: AppleDeviceStore
    @Binding private var exportOnly: Bool
    private let onRefresh: () -> Void
    @Environment(\.kartoLanguage) private var kartoLanguage

    public init(
        appleStore: AppleDeviceStore,
        exportOnly: Binding<Bool>,
        onRefresh: @escaping () -> Void
    ) {
        self.appleStore = appleStore
        self._exportOnly = exportOnly
        self.onRefresh = onRefresh
    }

    public var body: some View {
        let _ = kartoLanguage
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(L("iOS 共享壳安装到", "iOS Shell Target"))
                    .font(.manrope(13, .heavy))
                    .foregroundStyle(KartoTheme.platformIOS)

                if exportOnly {
                    HStack(spacing: 8) {
                        StatusDotView(color: KartoTheme.textTertiary)
                        Text(L("只导出游戏框架与着色器镜像，稍后再签名安装", "Export game framework and shader image only; sign and install later"))
                            .font(.manrope(13, .medium))
                            .foregroundStyle(KartoTheme.textSecondary)
                    }
                    Spacer(minLength: 8)
                } else {
                    deviceStatusSummary
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 2) {
                    segmentButton(L("安装到 iPhone/iPad", "Install to Device"), active: !exportOnly) { exportOnly = false }
                    segmentButton(L("只导出框架", "Export Framework"), active: exportOnly) { exportOnly = true }
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.06)))
            }

            if !exportOnly {
                HStack(spacing: 12) {
                    Text(L("签名团队", "Signing Team"))
                        .font(.manrope(12, .bold))
                        .foregroundStyle(KartoTheme.textTertiary)

                    if appleStore.signingTeams.isEmpty {
                        StatusDotView(color: KartoTheme.stateWarn)
                        Text(L("未检测到 Apple Development 证书（请在 Xcode → Settings → Accounts 登录 Apple ID）", "No Apple Development certificate found (sign in via Xcode → Settings → Accounts)"))
                            .font(.manrope(12, .medium))
                            .foregroundStyle(KartoTheme.textSecondary)
                            .lineLimit(1)
                    } else {
                        Picker(L("签名团队", "Signing Team"), selection: Binding(
                            get: { appleStore.activeSigningTeam?.id ?? "" },
                            set: { appleStore.selectedTeamID = $0 }
                        )) {
                            ForEach(appleStore.signingTeams) { team in
                                Text("\(team.displayName) (\(team.id)) · \(team.badgeLabel)")
                                    .tag(team.id)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: 380, alignment: .leading)
                    }

                    Spacer(minLength: 8)

                    if let dev = appleStore.activeDevice, dev.usesBCToASTCTranscode {
                        Text(L("A16 及更早 GPU · 自动启用 BC→ASTC 4×4 GPU 转码", "A16 or earlier GPU · Auto BC→ASTC 4×4 transcode"))
                            .font(.manrope(11.5, .semibold))
                            .foregroundStyle(KartoTheme.platformIOS)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(KartoTheme.platformIOS.opacity(0.14)))
                    }

                    Button(appleStore.isRefreshing ? L("刷新中…", "Refreshing…") : L("刷新设备", "Refresh")) {
                        onRefresh()
                    }
                    .buttonStyle(KartoSecondaryButtonStyle(size: .small))
                    .disabled(appleStore.isRefreshing)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(KartoTheme.platformIOS.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(KartoTheme.platformIOS.opacity(0.28), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var deviceStatusSummary: some View {
        switch appleStore.state {
        case .ready(let list):
            if list.count == 1, let dev = list.first {
                HStack(spacing: 8) {
                    StatusDotView(color: KartoTheme.stateOk)
                    Text("\(dev.displayName) · iOS \(dev.osVersion) · \(dev.transport.badgeLabel)\(dev.transport == .wifi ? L("（建议插 USB 线加速大镜像传输）", " (USB recommended for large files)") : "")")
                        .font(.manrope(12.5, .medium))
                        .foregroundStyle(KartoTheme.textPrimary)
                        .lineLimit(1)
                }
            } else {
                HStack(spacing: 8) {
                    StatusDotView(color: KartoTheme.stateOk)
                    Picker(L("iOS 设备", "iOS Device"), selection: Binding(
                        get: { appleStore.activeDevice?.id ?? "" },
                        set: { appleStore.selectedDeviceID = $0 }
                    )) {
                        ForEach(list) { dev in
                            Text("\(dev.displayName) · iOS \(dev.osVersion) · \(dev.transport.badgeLabel)")
                                .tag(dev.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
            }
        case .needsPairing, .needsDeveloperMode, .osTooOld, .noXcode:
            HStack(spacing: 8) {
                StatusDotView(color: KartoTheme.stateWarn)
                Text(appleStore.state.message)
                    .font(.manrope(12.5, .medium))
                    .foregroundStyle(KartoTheme.textPrimary)
                    .lineLimit(2)
            }
        case .noDevice:
            HStack(spacing: 8) {
                StatusDotView(color: KartoTheme.textTertiary)
                Text(appleStore.state.message)
                    .font(.manrope(12.5, .medium))
                    .foregroundStyle(KartoTheme.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    private func segmentButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.manrope(12, .bold))
                .foregroundStyle(active ? Color.white : KartoTheme.textSecondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(active ? KartoTheme.surfaceSelected : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }
}

/// iOS device section rendered inside the top-bar device popover alongside Android ADB status.
public struct IOSDevicePopoverSectionView: View {
    @ObservedObject private var appleStore: AppleDeviceStore
    private let activeTitleID: String?
    private let onToast: (String) -> Void
    @Environment(\.kartoLanguage) private var kartoLanguage

    public init(
        appleStore: AppleDeviceStore,
        activeTitleID: String?,
        onToast: @escaping (String) -> Void
    ) {
        self.appleStore = appleStore
        self.activeTitleID = activeTitleID
        self.onToast = onToast
    }

    public var body: some View {
        let _ = kartoLanguage
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("iPhone / iPad")
                    .font(.manrope(13.5, .heavy))
                    .foregroundStyle(KartoTheme.platformIOS)
                Spacer()
                Text(statusBadge)
                    .font(.manrope(12, .semibold))
                    .foregroundStyle(KartoTheme.textTertiary)
            }

            HStack(spacing: 8) {
                StatusDotView(color: dotColor)
                Text(appleStore.state.message)
                    .font(.manrope(12.5, .medium))
                    .foregroundStyle(KartoTheme.textPrimary)
                    .lineLimit(2)

                if appleStore.activeDevice != nil {
                    Spacer(minLength: 8)
                    Button(L("打开 Karto", "Open Karto")) {
                        Task {
                            let res = await appleStore.launchShellOnActiveDevice(autoPlayTitleID: nil)
                            onToast(res.succeeded
                                ? L("已在 iOS 设备上启动 Karto", "Launched Karto on iOS device")
                                : L("启动失败：请先安装 Karto 并解锁设备", "Launch failed: install Karto and unlock your device first"))
                        }
                    }
                    .buttonStyle(KartoSecondaryButtonStyle(size: .small))
                    .fixedSize()
                }
            }
        }
    }

    private var statusBadge: String {
        switch appleStore.state {
        case .ready(let devices):
            return devices.count > 1 ? L("已连接 \(devices.count) 台", "\(devices.count) Connected") : L("已连接", "Connected")
        case .needsPairing: return L("待信任", "Trust Needed")
        case .needsDeveloperMode: return L("待开启开发者模式", "Dev Mode Off")
        case .osTooOld: return L("系统版本过低", "OS Too Old")
        case .noXcode: return L("未就绪", "Not Ready")
        case .noDevice: return L("未连接", "Not Connected")
        }
    }

    private var dotColor: Color {
        switch appleStore.state {
        case .ready: return KartoTheme.stateOk
        case .needsPairing, .needsDeveloperMode, .osTooOld, .noXcode: return KartoTheme.stateWarn
        case .noDevice: return KartoTheme.textTertiary
        }
    }
}
