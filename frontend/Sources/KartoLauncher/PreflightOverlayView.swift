import KartoCore
import KartoModel
import SwiftUI

/// Floating inline preflight overlay shown when clicking "开始出包" (`docs/02-ui-ux-design-spec.md` §4.2).
public struct PreflightOverlayView: View {
    @ObservedObject private var appStore: AppStore
    @ObservedObject private var session: ExportSessionStore

    public init(appStore: AppStore, session: ExportSessionStore) {
        self.appStore = appStore
        self.session = session
    }

    public var body: some View {
        let failedItem = session.preflightItems.first { item in
            if case .failed = item.status { return true }
            return false
        }

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if session.preflightPassed {
                    Text(L("预检通过", "Preflight Passed"))
                        .foregroundStyle(KartoTheme.stateOk)
                } else if session.isFixingPreflight {
                    Text(L("正在自动修复组件", "Repairing Components"))
                        .foregroundStyle(KartoTheme.textPrimary)
                } else if failedItem != nil {
                    Text(L("预检发现 1 个问题", "1 Issue Found"))
                        .foregroundStyle(KartoTheme.stateError)
                } else {
                    Text(L("正在预检", "Checking Requirements"))
                        .foregroundStyle(KartoTheme.textPrimary)
                }
                Spacer()
                if !session.preflightBusy {
                    Button {
                        session.dismissPreflight()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(KartoTheme.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.manrope(13, .heavy))

            ForEach(session.preflightItems) { item in
                preflightRow(item)
            }

            if let failedItem, case .failed(let message, let action, let allowExportOnly) = failedItem.status {
                VStack(alignment: .leading, spacing: 10) {
                    Text(message)
                        .font(.manrope(13, .bold))
                        .foregroundStyle(session.isFixingPreflight ? KartoTheme.textPrimary : Color(red: 0.996, green: 0.792, blue: 0.792))
                        .fixedSize(horizontal: false, vertical: true)

                    if session.isFixingPreflight {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text(fixingProgressDescription(for: session.activePreflightFixKind))
                                .font(.manrope(12, .medium))
                                .foregroundStyle(KartoTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    FlowWrapHStack(spacing: 8) {
                        Button {
                            handleFix(action)
                        } label: {
                            Text(session.isFixingPreflight ? L("处理中…", "Working…") : action.buttonTitle)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .buttonStyle(KartoPrimaryButtonStyle(size: .small))
                        .disabled(session.isFixingPreflight)

                        if allowExportOnly {
                            Button {
                                session.switchToExportOnlyAndRecheck()
                            } label: {
                                Text(L("改为只导出文件", "Export Files Only"))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .buttonStyle(KartoSecondaryButtonStyle(size: .small))
                            .disabled(session.isFixingPreflight)
                        }

                        Button {
                            session.dismissPreflight()
                        } label: {
                            Text(L("稍后再说", "Not Now"))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .buttonStyle(KartoSecondaryButtonStyle(size: .small))
                        .disabled(session.isFixingPreflight)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(session.isFixingPreflight ? Color.white.opacity(0.05) : KartoTheme.stateError.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(session.isFixingPreflight ? Color.white.opacity(0.20) : KartoTheme.stateError.opacity(0.38), lineWidth: 1)
                )
                .padding(.top, 4)
            }
        }
        .padding(16)
        .frame(width: KartoTheme.Metrics.preflightOverlayWidth)
        .background(RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous).fill(KartoTheme.surfacePopover))
        .overlay(RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.6), radius: 28, y: 12)
    }

    private func preflightRow(_ item: PreflightCheckItem) -> some View {
        let isRepairingRow: Bool
        if case .failed = item.status, session.isFixingPreflight {
            isRepairingRow = true
        } else {
            isRepairingRow = false
        }

        return HStack(spacing: 10) {
            Group {
                if isRepairingRow {
                    ProgressView().controlSize(.mini)
                } else {
                    switch item.status {
                    case .pending:
                        StatusDotView(color: KartoTheme.textTertiary, size: 6)
                    case .checking:
                        ProgressView().controlSize(.mini)
                    case .passed:
                        Text("✓").font(.manrope(13, .heavy)).foregroundStyle(KartoTheme.stateOk)
                    case .failed:
                        Text("✕").font(.manrope(13, .heavy)).foregroundStyle(KartoTheme.stateError)
                    }
                }
            }
            .frame(width: 16)

            Text(item.label)
                .font(.manrope(13, .medium))
                .foregroundStyle(KartoTheme.textPrimary)

            Spacer()

            if isRepairingRow {
                Text(L("修复中", "Repairing"))
                    .font(.manrope(12, .semibold))
                    .foregroundStyle(KartoTheme.textSecondary)
            } else {
                switch item.status {
                case .pending:
                    EmptyView()
                case .checking:
                    Text(L("检查中", "Checking"))
                        .font(.manrope(12, .regular))
                        .foregroundStyle(KartoTheme.textTertiary)
                case .passed(let detail):
                    Text(detail)
                        .font(.manrope(12, .medium))
                        .foregroundStyle(KartoTheme.textSecondary)
                        .lineLimit(1)
                case .failed:
                    Text(L("未通过", "Failed"))
                        .font(.manrope(12, .bold))
                        .foregroundStyle(KartoTheme.stateError)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func handleFix(_ action: PreflightFixAction) {
        switch action {
        case .repairToolchain(let fix, _):
            Task { await session.repairPreflightToolchain(fix) }
        case .openUsbGuide:
            appStore.deviceStore.showUsbGuideSheet = true
        case .openIOSDeveloperModeGuide:
            appStore.showToast(L(
                "请在 iPhone/iPad 打开：设置 → 隐私与安全性 → 开发者模式，重启后再试",
                "On iPhone/iPad, open Settings → Privacy & Security → Developer Mode, restart, and retry"
            ))
        case .retryCheck:
            if let game = session.activeGame {
                session.startPreflight(for: game)
            }
        case .importProdKeys:
            if let url = MacDesktopHelpers.pickProdKeysFile() {
                do {
                    let res = try appStore.engineStatus.importProdKeys(from: url)
                    appStore.showToast(L("已导入并校验 prod.keys：\(res.summary)", "Imported & verified prod.keys: \(res.summary)"))
                    if let game = session.activeGame {
                        session.startPreflight(for: game)
                    }
                } catch {
                    appStore.showToast(error.localizedDescription)
                }
            }
        case .switchToExportOnly:
            session.switchToExportOnlyAndRecheck()
        }
    }

    private func fixingProgressDescription(for fix: ToolchainFixKind?) -> String {
        switch fix {
        case .setupPythonVenv:
            return L("正在准备独立 Python 3.13 并安装隔离依赖…", "Preparing standalone Python 3.13 and isolated packages…")
        case .installDotnet10:
            return L("正在从微软官方下载并校验 .NET SDK 10…", "Downloading and verifying .NET SDK 10 from Microsoft…")
        case .installJdk21:
            return L("正在从微软官方下载并校验 OpenJDK 21…", "Downloading and verifying OpenJDK 21 from Microsoft…")
        case .installAndroidComponents:
            return L("正在下载 Google 官方 Android 命令行工具与 NDK / adb…", "Downloading Google Android command-line tools, NDK, and adb…")
        case .installZstd, .installGlslang:
            return L("正在下载并验证构建工具…", "Downloading and verifying build tools…")
        case .installXcodegen:
            return L("正在下载 XcodeGen 官方发行包…", "Downloading official XcodeGen release…")
        case .downloadMetalToolchain:
            return L("正在通过 Xcode 下载 Apple Metal 工具链组件…", "Downloading Apple Metal Toolchain via Xcode…")
        case .syncEngine:
            return L("正在同步 karto-engine 引擎…", "Syncing karto-engine…")
        case .installXcodeApp, .installXcodeCLI:
            return L("正在打开 App Store…", "Opening the App Store…")
        case .openXcodeFirstLaunch:
            return L("正在打开 Xcode…", "Opening Xcode…")
        case nil:
            return L("正在自动修复组件，请稍候…", "Repairing components, please wait…")
        }
    }
}
