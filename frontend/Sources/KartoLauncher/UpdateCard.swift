import AppKit
import KartoCore
import KartoModel
import SwiftUI

public struct UpdateCard: View {
    @ObservedObject private var updates: UpdateStore
    @ObservedObject private var export: ExportSessionStore
    public init(updates: UpdateStore, export: ExportSessionStore) {
        self.updates = updates
        self.export = export
    }

    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file).locale(KartoL10n.current.locale))
    }

    private func copy(_ localized: UpdateCopy) -> String {
        (localized[KartoL10n.current.rawValue] ?? localized["en"] ?? localized["zh-Hans"] ?? []).joined(separator: "\n")
    }

    private var headline: String {
        if updates.compact, let notice = updates.offer?.notices.first { return copy(notice.text) }
        if let installation = updates.installation {
            switch installation {
            case .checking: return L("正在复核安装目标…", "Rechecking the update…")
            case .downloading(let bytes):
                let count = Self.bytes(Int64(bytes))
                return L("正在获取安装包，已收到 \(count)", "Downloading installer · \(count) received")
            case .extracting: return L("正在验签并解包…", "Verifying and extracting…")
            case .confirm: return L("保存状态并重启以完成安装？", "Save and restart to install?")
            case .quitBlocked: return L("已交给安装器。请关闭对话框后重试退出。", "Installation started. Close dialogs and retry quitting.")
            case .restarting: return L("正在重启 Karto…", "Restarting Karto…")
            case .cancelling: return L("正在取消安装，请稍候…", "Cancelling installation…")
            case .cancelled: return L("已取消安装，可稍后重试", "Installation cancelled. Try again later.")
            case .blocked: return L("请完成编辑并关闭对话框后重试", "Finish editing and close dialogs, then retry.")
            case .failed(.system): return L("请手动安装到可写的「应用程序」目录", "Install manually in a writable Applications folder.")
            case .failed(.busy): return L("请等出包或其他更新结束后重试", "Wait for the export or update to finish.")
            case .failed(.network): return L("无法复核频道，请联网后重试", "Reconnect to verify the update channel.")
            case .failed: return L("无法安全安装，请重新验证或手动修复", "Installation stopped. Verify again or repair manually.")
            case .unresolved: return L("上次安装尚未确认，请稍后复查或手动修复", "Installation unconfirmed. Check again or repair manually.")
            case .installed: return L("更新已安装，启动自检通过", "Update installed. Startup check passed.")
            case .repaired: return L("已确认手动修复版本", "Manual repair verified.")
            }
        }
        switch updates.phase {
        case .checking: return L("正在检查更新…", "Checking for updates…")
        case .downloading: return L("正在下载并验证…", "Downloading and verifying…")
        case .ready: return L("已验签并通过公证检查", "Signature and notarization verified")
        case .available: return L("发现新版本", "Update available")
        case .idle: return L("暂无可用更新", "No update available")
        case .failed(let reason):
            switch reason {
            case .unsupported: return L("请从官方发布页获取安装包", "Get the installer from Releases")
            case .network: return L("无法连接，请检查网络后重试", "Check your connection and try again")
            case .busy: return L("请等待当前任务完成后重试", "Try again when the current task finishes")
            case .state: return L("请检查更新目录的权限或恢复备份", "Check folder permissions or restore your backup")
            case .system: return L("系统版本或发布者验证未通过", "Check the OS version and publisher")
            case .space(let bytes):
                let gap = Self.bytes(bytes)
                return L("还需释放 \(gap) 空间", "Free another \(gap) to continue")
            default: return L("验证未通过，请重新检查更新", "Verification failed. Check again.")
            }
        }
    }

    public var body: some View {
        if updates.visible {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "arrow.down.circle").foregroundStyle(KartoTheme.primary)
                    Text("Karto \(updates.client.version)  ·  \(L("稳定版", "Stable"))")
                        .foregroundStyle(KartoTheme.textSecondary)
                    Spacer()
                    if ![.quitBlocked, .cancelling, .restarting].contains(updates.installation) {
                        Button { updates.dismiss() } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain)
                            .accessibilityLabel(updates.installation?.active == true ? L("取消安装", "Cancel install") : L("稍后", "Later"))
                            .keyboardShortcut(.cancelAction)
                    }
                }
                Text(verbatim: headline).font(.headline).lineLimit(3)
                if let status = updates.installation, status.active || status == .unresolved {
                    installActions(status)
                } else if updates.compact {
                    Button(L("查看详情", "View details")) { updates.compact = false }
                } else {
                    details
                }
            }
            .foregroundStyle(KartoTheme.textPrimary)
            .padding(20).frame(width: 390, alignment: .leading)
            .background(KartoTheme.surfacePopover, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(KartoTheme.border))
            .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
            .padding(24).padding(.top, 42)
        }
    }

    @ViewBuilder private func installActions(_ status: InstallPresentation) -> some View {
        if let target = updates.offer?.target {
            Text("Karto \(target.version) · DMG · \(Self.bytes(Int64(target.size)))")
        }
        if status == .unresolved {
            HStack {
                Button(L("查看详情", "Details")) { NSWorkspace.shared.open(updates.client.directory) }
                Button(L("重试", "Retry")) { updates.installer?.retryRecovery() }
                Link(L("手动修复", "Repair manually"), destination: URL(string: "https://github.com/wufulin/Karto/releases")!)
            }
        } else if status == .quitBlocked {
            Button(L("重试退出", "Retry quit")) { updates.installer?.confirmRestart() }
        } else {
            if status != .confirm { ProgressView().progressViewStyle(.linear) }
            HStack {
                if status != .restarting && status != .cancelling {
                    Button(L("取消安装", "Cancel install")) { updates.installer?.cancel() }
                }
                Spacer()
                if status == .confirm {
                    Button(L("安装并重启", "Install and restart")) { updates.installer?.confirmRestart() }
                        .buttonStyle(KartoPrimaryButtonStyle(size: .small))
                }
            }
        }
    }

    private func notes(_ offer: UpdateOffer) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(offer.notices, id: \.id) { Text(verbatim: copy($0.text)) }
            if let target = offer.target { Text(verbatim: copy(target.notes)) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var details: some View {
        let target = updates.offer?.target
        let busy = updates.phase == .checking || updates.phase == .downloading
        if busy { ProgressView().progressViewStyle(.linear) }
        if let target {
            Text("Karto \(target.version)  ·  DMG  ·  \(Self.bytes(Int64(target.size)))")
                .font(.subheadline.bold())
        }
        if let offer = updates.offer, target != nil || !offer.notices.isEmpty {
            ViewThatFits(in: .vertical) {
                notes(offer).fixedSize(horizontal: false, vertical: true)
                ScrollView { notes(offer) }
            }.frame(maxHeight: 135, alignment: .top).fixedSize(horizontal: false, vertical: true)
            if updates.canInstall {
                Text(L("原地更新将再次下载并验签。也可显示已验证的 DMG 手动安装。",
                       "In-place update downloads and verifies again. Or show the verified DMG to install manually."))
                    .foregroundStyle(KartoTheme.textSecondary).fixedSize(horizontal: false, vertical: true)
            } else if target != nil {
                Text(updates.phase == .ready
                     ? L("退出 Karto，打开 DMG，将 Karto 拖入「应用程序」。", "Quit Karto, open the DMG and drag Karto to Applications.")
                     : L("清单已验签。下载后将验证文件、发布者与公证状态。", "Manifest verified. The file, publisher and notarization will be checked after download."))
                    .foregroundStyle(KartoTheme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        if updates.canInstall {
            Button(export.phase == .running ? L("出包完成后可安装", "Install when export finishes")
                   : L("准备原地更新", "Prepare in-place update")) { updates.install() }
                .disabled(export.phase == .running)
        }
        if case .failed(.space) = updates.phase {
            Button(L("释放空间", "Free space")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!) }
        }
        if updates.phase == .failed(.state) {
            Button(L("查看更新目录", "Show update folder")) { NSWorkspace.shared.open(updates.client.directory) }
        }
        Toggle(L("每天自动检查", "Check daily"), isOn: Binding(
            get: { updates.automatic },
            set: { updates.setAutomatic($0) }
        ))
        .toggleStyle(.switch).controlSize(.small)
        HStack {
            Link(L("官方发布页", "Releases"), destination: URL(string: "https://github.com/wufulin/Karto/releases")!)
            Spacer()
            if busy {
                Button(L("取消", "Cancel")) { updates.cancel() }
            } else if target != nil {
                Button(L("跳过此版本", "Skip version")) { updates.dismiss(skip: true) }
                    .buttonStyle(KartoSecondaryButtonStyle(size: .small))
                Button(updates.phase == .ready ? L("显示文件", "Show file") : L("下载并验证", "Download & verify")) {
                    let prepare = updates.phase != .ready && target.map { updates.installer?.supports($0) == true } == true
                    updates.download { path in
                        if prepare { return true }
                        guard export.phase != .running else { return false }
                        NSWorkspace.shared.activateFileViewerSelecting([path])
                        return true
                    }
                }.buttonStyle(KartoPrimaryButtonStyle(size: .small))
            } else if updates.phase != .failed(.unsupported) {
                Button(L("重新检查", "Check again")) { updates.check() }
            }
        }
    }
}
