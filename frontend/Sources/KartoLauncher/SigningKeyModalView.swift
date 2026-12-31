import KartoCore
import KartoModel
import SwiftUI

/// Mandatory first-time Android signing key generation/import & backup modal (`docs/02-ui-ux-design-spec.md` §4.3, D-004, `P1.5`).
/// Keeps 560pt width and single-row footer without wrapping on initial state.
public struct SigningKeyModalView: View {
    @ObservedObject private var session: ExportSessionStore
    @ObservedObject private var engineStatus: EngineStatusStore
    @Environment(\.kartoLanguage) private var kartoLanguage

    public init(session: ExportSessionStore, engineStatus: EngineStatusStore) {
        self.session = session
        self.engineStatus = engineStatus
    }

    public var body: some View {
        let _ = kartoLanguage
        ZStack {
            Color(red: 0.02, green: 0.024, blue: 0.035).opacity(0.68)
                .ignoresSafeArea()
                .onTapGesture {
                    if !session.signingModalBusy {
                        session.closeSigningKeyModal()
                    }
                }

            VStack(alignment: .leading, spacing: 0) {
                Text(L("为你的 Android 游戏准备专属签名", "Set Up Your Android Signing Key"))
                    .font(.manrope(CGFloat(DesignTokens.Typography.modalTitle), .heavy))
                    .foregroundStyle(KartoTheme.textPrimary)
                    .padding(.bottom, 10)

                (
                    Text(L(
                        "之后每次更新游戏都靠同一个签名覆盖安装。丢失后只能卸载重装，",
                        "Future updates must be signed with the same key to install over existing apps. Losing it requires uninstalling first, and "
                    ))
                        .foregroundStyle(KartoTheme.textSecondary)
                    + Text(L("卸载会删除游戏存档", "uninstalling deletes game saves."))
                        .fontWeight(.bold)
                        .foregroundStyle(Color(red: 0.996, green: 0.792, blue: 0.792))
                )
                .font(.manrope(13.5, .regular))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)

                stepContent

                if let error = session.signingModalError {
                    Text(error)
                        .font(.manrope(12.5, .semibold))
                        .foregroundStyle(KartoTheme.stateError)
                        .padding(.top, 10)
                        .fixedSize(horizontal: false, vertical: true)
                }

                footerRow
                    .padding(.top, 22)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 26)
            .frame(width: KartoTheme.Metrics.modalWidth)
            .background(RoundedRectangle(cornerRadius: KartoTheme.Radii.modal, style: .continuous).fill(KartoTheme.surfaceModal))
            .overlay(RoundedRectangle(cornerRadius: KartoTheme.Radii.modal, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.72), radius: 40, y: 18)
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        switch session.signingModalStep {
        case .choose:
            EmptyView()

        case .generateBackup:
            let suggestions = KeystoreManager.suggestedBackupLocations()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ForEach(suggestions) { loc in
                        let selected = session.selectedBackupLocationLabel == loc.label
                        backupChoiceButton(title: loc.label, selected: selected) {
                            if loc.requiresPickerApproval {
                                if let dir = MacDesktopHelpers.pickDirectory(
                                    title: L("授权备份到\(loc.label)", "Authorize Backup to \(loc.label)"),
                                    message: L(
                                        "macOS 需要你在访达弹窗中确认授权后，Karto 才能将 \(BrandConfig.keystoreFilename) 写入\(loc.label)",
                                        "macOS requires folder approval in Finder before Karto can write \(BrandConfig.keystoreFilename) to \(loc.label)"
                                    ),
                                    initialDirectory: loc.url.deletingLastPathComponent()
                                ) {
                                    let target = dir.appendingPathComponent("Karto-Keystore-Backup", isDirectory: true)
                                    Task {
                                        await session.generateAndBackupKeystore(to: target, label: loc.label)
                                    }
                                }
                            } else {
                                Task {
                                    await session.generateAndBackupKeystore(to: loc.url, label: loc.label)
                                }
                            }
                        }
                    }

                    let customSelected = session.selectedBackupLocationLabel != nil
                        && !suggestions.contains(where: { $0.label == session.selectedBackupLocationLabel })
                    backupChoiceButton(title: L("选择其他目录…", "Other Folder…"), selected: customSelected) {
                        if let dir = MacDesktopHelpers.pickDirectory(
                            title: L("选择签名密钥备份目录", "Choose Signing Key Backup Folder"),
                            message: L("Karto 将把 \(BrandConfig.keystoreFilename) 备份到你选择的目录中", "Karto will save a backup copy of \(BrandConfig.keystoreFilename) in this folder")
                        ) {
                            Task {
                                await session.generateAndBackupKeystore(to: dir, label: dir.lastPathComponent)
                            }
                        }
                    }
                }
                .padding(.top, 14)

                if session.signingModalBusy {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("正在生成 \(BrandConfig.keystoreFilename) 并校验备份副本…", "Generating \(BrandConfig.keystoreFilename) and verifying backup copy…"))
                            .font(.manrope(12.5, .medium))
                            .foregroundStyle(KartoTheme.textSecondary)
                    }
                } else if let label = session.selectedBackupLocationLabel,
                          engineStatus.keystoreStatus.canProceedWithAndroidExport {
                    Text(L("✓ 已生成 \(BrandConfig.keystoreFilename)，并写入备份副本到「\(label)」", "✓ Generated \(BrandConfig.keystoreFilename) and backed up to \"\(label)\""))
                        .font(.manrope(12.5, .semibold))
                        .foregroundStyle(KartoTheme.stateOk)
                }
            }

        case .importExisting:
            VStack(alignment: .leading, spacing: 12) {
                backupChoiceButton(
                    title: session.selectedImportKeyURL.map { L("已选择：\($0.lastPathComponent)", "Selected: \($0.lastPathComponent)") } ?? L("点击选择已有的 .p12 / .jks 密钥文件…", "Choose an existing .p12 / .jks key file…"),
                    selected: session.selectedImportKeyURL != nil
                ) {
                    if let url = MacDesktopHelpers.pickKeystoreFile() {
                        session.selectedImportKeyURL = url
                        session.signingModalError = nil
                    }
                }
                .padding(.top, 14)

                if session.selectedImportKeyURL != nil {
                    Toggle(isOn: $session.importBackupAcknowledged) {
                        Text(L("我确认该密钥在安全位置留有备份", "I confirm I have a backup copy of this key in a safe place"))
                            .font(.manrope(13, .medium))
                            .foregroundStyle(KartoTheme.textPrimary)
                    }
                    .toggleStyle(.checkbox)
                }
            }
        }
    }

    @ViewBuilder
    private var footerRow: some View {
        switch session.signingModalStep {
        case .choose:
            HStack(spacing: 10) {
                Button(L("生成并备份到…", "Generate & Back Up…")) {
                    session.signingModalStep = .generateBackup
                    session.signingModalError = nil
                }
                .buttonStyle(KartoPrimaryButtonStyle(size: .medium))

                Button(L("我已有密钥，导入…", "Import Existing Key…")) {
                    session.signingModalStep = .importExisting
                    session.signingModalError = nil
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .medium))

                Spacer(minLength: 8)

                Button(L("取消", "Cancel")) {
                    session.closeSigningKeyModal()
                }
                .buttonStyle(.plain)
                .font(.manrope(12.5, .bold))
                .foregroundStyle(KartoTheme.platformMac)
            }

        case .generateBackup:
            let canContinue = engineStatus.keystoreStatus.canProceedWithAndroidExport
                && session.selectedBackupLocationLabel != nil
                && !session.signingModalBusy
            HStack(spacing: 10) {
                Button(L("继续出包", "Continue Export")) {
                    session.completeSigningGateAndStartBuild()
                }
                .buttonStyle(KartoPrimaryButtonStyle(size: .medium))
                .disabled(!canContinue)

                Button(L("上一步", "Back")) {
                    session.signingModalStep = .choose
                    session.signingModalError = nil
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .medium))
                .disabled(session.signingModalBusy)

                Spacer(minLength: 8)

                if !canContinue && !session.signingModalBusy {
                    Text(L("先选择备份位置", "Pick a backup folder"))
                        .font(.manrope(12, .medium))
                        .foregroundStyle(KartoTheme.textTertiary)
                        .lineLimit(1)
                }

                Button(L("取消", "Cancel")) {
                    session.closeSigningKeyModal()
                }
                .buttonStyle(.plain)
                .font(.manrope(12.5, .bold))
                .foregroundStyle(KartoTheme.platformMac)
                .disabled(session.signingModalBusy)
            }

        case .importExisting:
            let canContinue = session.selectedImportKeyURL != nil && session.importBackupAcknowledged
            HStack(spacing: 10) {
                Button(L("继续出包", "Continue Export")) {
                    session.confirmImportKeystoreAndContinue()
                }
                .buttonStyle(KartoPrimaryButtonStyle(size: .medium))
                .disabled(!canContinue)

                Button(L("上一步", "Back")) {
                    session.signingModalStep = .choose
                    session.signingModalError = nil
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .medium))

                Spacer(minLength: 8)

                if !canContinue {
                    Text(L("选好文件并确认备份", "Select key & confirm backup"))
                        .font(.manrope(12, .medium))
                        .foregroundStyle(KartoTheme.textTertiary)
                        .lineLimit(1)
                }

                Button(L("取消", "Cancel")) {
                    session.closeSigningKeyModal()
                }
                .buttonStyle(.plain)
                .font(.manrope(12.5, .bold))
                .foregroundStyle(KartoTheme.platformMac)
            }
        }
    }

    private func backupChoiceButton(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Circle()
                    .strokeBorder(selected ? KartoTheme.primary : Color.white.opacity(0.4), lineWidth: selected ? 4 : 1.5)
                    .frame(width: 12, height: 12)
                Text(title)
                    .font(.manrope(12.5, .semibold))
                    .foregroundStyle(KartoTheme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(selected ? KartoTheme.surfaceSelected : Color.white.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(selected ? KartoTheme.focusBorder : KartoTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(session.signingModalBusy)
    }
}
