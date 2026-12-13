import KartoCore
import KartoModel
import SwiftUI

/// Collapsible "引擎与高级调优" drawer on the Export Page (`docs/02-ui-ux-design-spec.md` §4.2, `P1.3`).
public struct ExportEngineDrawerView: View {
    public let game: GameCatalogEntry
    @ObservedObject private var session: ExportSessionStore
    @ObservedObject private var deviceStore: AndroidDeviceStore

    public init(game: GameCatalogEntry, session: ExportSessionStore, deviceStore: AndroidDeviceStore) {
        self.game = game
        self.session = session
        self.deviceStore = deviceStore
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    session.drawerExpanded.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(KartoTheme.textTertiary)
                        .rotationEffect(.degrees(session.drawerExpanded ? 90 : 0))
                    Text("引擎与高级调优")
                        .font(.manrope(13.5, .heavy))
                        .foregroundStyle(KartoTheme.textPrimary)
                    Spacer()
                    Text("当前：\(session.drawerSummary(for: game))")
                        .font(.manrope(12.5, .semibold))
                        .foregroundStyle(KartoTheme.textSecondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if session.drawerExpanded {
                Divider().overlay(KartoTheme.border)
                drawerBody
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            }
        }
        .background(RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous).fill(KartoTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: KartoTheme.Radii.card, style: .continuous).stroke(KartoTheme.border, lineWidth: 1))
    }

    private var drawerBody: some View {
        let selectedMac = session.effectiveMacEngine(for: game)
        let defaultMac = EngineCatalog.defaultMacEngine(
            for: game.titleID,
            macSelected: session.macSelected,
            androidSelected: session.androidSelected
        )
        let macOptions = EngineCatalog.availableMacEngines(for: game.titleID)
        let showSaveWarn = EngineCatalog.shouldShowSaveIncompatibilityWarning(
            macEngine: selectedMac,
            titleID: game.titleID,
            macSelected: session.macSelected,
            androidSelected: session.androidSelected,
            gameHasAndroidBuild: game.hasAndroidBuild
        )

        return VStack(alignment: .leading, spacing: 10) {
            if session.selectedPlatforms.isEmpty {
                Text("请先在上方勾选至少一个目标平台")
                    .font(.manrope(12.5, .medium))
                    .foregroundStyle(KartoTheme.textTertiary)
            } else {
                Text("引擎（按平台分别显示）")
                    .font(.manrope(11.5, .heavy))
                    .foregroundStyle(KartoTheme.textTertiary)

                if session.macSelected {
                    HStack(alignment: .top, spacing: 10) {
                        Text("Mac")
                            .font(.manrope(13, .heavy))
                            .foregroundStyle(KartoTheme.platformMac)
                            .frame(width: 68, alignment: .leading)
                            .padding(.top, 6)

                        FlowWrapHStack(spacing: 8) {
                            ForEach(macOptions) { option in
                                let shares = EngineCatalog.sharesSaveWithAndroid(macEngine: option, titleID: game.titleID)
                                engineRadioButton(
                                    selected: selectedMac == option,
                                    label: option.detailedLabel(for: game.titleID),
                                    saveTag: option.saveBadgeText(for: game.titleID),
                                    sharesSave: shares,
                                    recommended: option == defaultMac && macOptions.count > 2
                                ) {
                                    session.macEngineOverride = option
                                }
                            }
                        }
                    }
                }

                if session.androidSelected {
                    HStack(alignment: .center, spacing: 10) {
                        Text("Android")
                            .font(.manrope(13, .heavy))
                            .foregroundStyle(KartoTheme.platformAndroid)
                            .frame(width: 68, alignment: .leading)

                        engineRadioButton(
                            selected: true,
                            label: "通用引擎（karto-engine）",
                            saveTag: "存档互通",
                            sharesSave: true,
                            recommended: false
                        ) {}
                    }
                }

                if session.iosSelected {
                    HStack(alignment: .center, spacing: 10) {
                        Text("iOS")
                            .font(.manrope(13, .heavy))
                            .foregroundStyle(KartoTheme.platformIOS)
                            .frame(width: 68, alignment: .leading)

                        engineRadioButton(
                            selected: true,
                            label: "通用引擎（Metal 4 · Route C 共享壳）",
                            saveTag: "DMMSLTR1 尾部",
                            sharesSave: true,
                            recommended: false
                        ) {}
                    }
                }

                if showSaveWarn {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(KartoTheme.stateWarn)
                        Text("当前所选 Mac 引擎（\(selectedMac.shortName)）使用独立存档结构，无法与 Android 版直接互通存档")
                            .font(.manrope(12.5, .medium))
                            .foregroundStyle(Color(red: 0.992, green: 0.902, blue: 0.541))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(KartoTheme.stateWarn.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(KartoTheme.stateWarn.opacity(0.28), lineWidth: 1))
                }

                if session.androidSelected {
                    Text("Android 选项")
                        .font(.manrope(11.5, .heavy))
                        .foregroundStyle(KartoTheme.textTertiary)
                        .padding(.top, 4)

                    turnipOptionRow
                    externalRomfsOptionRow
                }
            }
        }
    }

    private var turnipOptionRow: some View {
        let device = deviceStore.activeDevice
        let blockedByMali = session.isTurnipBlockedByTargetDevice
        let note: String
        if blockedByMali, let dev = device {
            let gpuName = dev.gpuModel.isEmpty ? dev.gpuVendor.displayName : dev.gpuModel
            note = "当前设备是 \(gpuName)，不适用（切换为「只导出文件」可为骁龙设备打包）"
        } else if let dev = device, dev.gpuVendor.supportsTurnip {
            note = "当前设备为 \(dev.gpuModel) · 仅 Adreno 生效"
        } else {
            note = "仅骁龙 Adreno 生效（Mali 设备启动时自动回退系统驱动）"
        }

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Toggle(isOn: Binding(
                    get: { !blockedByMali && session.androidBundleTurnip },
                    set: { enabled in
                        guard !blockedByMali else { return }
                        session.androidBundleTurnip = enabled
                        if enabled, session.androidTurnipDriver == nil,
                           let picked = MacDesktopHelpers.pickTurnipDriverFile() {
                            _ = session.selectTurnipDriver(at: picked)
                        }
                    }
                )) {
                    Text("随包附带 Turnip 驱动")
                        .font(.manrope(13, .medium))
                }
                .toggleStyle(.checkbox)
                .disabled(blockedByMali)
                .foregroundStyle(blockedByMali ? KartoTheme.textTertiary : KartoTheme.textPrimary)

                Text("待 Adreno 真机补测")
                    .font(.manrope(10.5, .bold))
                    .foregroundStyle(Color(red: 0.992, green: 0.902, blue: 0.541))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(KartoTheme.stateWarn.opacity(0.14)))

                Text(note)
                    .font(.manrope(12, .regular))
                    .foregroundStyle(KartoTheme.textTertiary)
                    .lineLimit(1)
            }

            if !blockedByMali && (session.androidBundleTurnip || session.androidTurnipDriver != nil || session.androidTurnipError != nil) {
                HStack(spacing: 8) {
                    Button {
                        if let picked = MacDesktopHelpers.pickTurnipDriverFile() {
                            _ = session.selectTurnipDriver(at: picked)
                        }
                    } label: {
                        Text(session.androidTurnipDriver == nil ? "导入驱动包 (.adpkg.zip / .so)…" : "更换驱动包…")
                            .font(.manrope(12, .semibold))
                            .foregroundStyle(KartoTheme.textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.06)))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(KartoTheme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    if let info = session.androidTurnipDriver {
                        Text(info.summaryText)
                            .font(.manrope(12, .medium))
                            .foregroundStyle(KartoTheme.stateOk)
                            .lineLimit(1)

                        Button {
                            session.clearTurnipDriver()
                        } label: {
                            Text("移除")
                                .font(.manrope(11.5, .medium))
                                .foregroundStyle(KartoTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    } else if session.androidTurnipError == nil {
                        Text("尚未选择驱动文件（未选时保持系统 Vulkan 驱动）")
                            .font(.manrope(12, .regular))
                            .foregroundStyle(KartoTheme.textTertiary)
                    }
                }
                .padding(.leading, 22)

                if let err = session.androidTurnipError {
                    Text(err)
                        .font(.manrope(12, .medium))
                        .foregroundStyle(KartoTheme.stateError)
                        .padding(.leading, 22)
                }
            }
        }
    }

    private var externalRomfsOptionRow: some View {
        let forced = game.isLargeGameOver2GiB
        return HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { forced ? true : session.androidForceExternalRomfs },
                set: { if !forced { session.androidForceExternalRomfs = $0 } }
            )) {
                Text("大游戏数据外置（.romfs 放在 APK 旁边）")
                    .font(.manrope(13, .medium))
            }
            .toggleStyle(.checkbox)
            .disabled(forced)
            .foregroundStyle(forced ? KartoTheme.textTertiary : KartoTheme.textPrimary)

            Text(forced ? "本作超过 2 GB，已自动启用" : "超过 2 GB 时自动启用")
                .font(.manrope(12, .regular))
                .foregroundStyle(KartoTheme.textTertiary)
        }
    }

    private func engineRadioButton(
        selected: Bool,
        label: String,
        saveTag: String,
        sharesSave: Bool,
        recommended: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Circle()
                    .strokeBorder(selected ? KartoTheme.primary : Color.white.opacity(0.4), lineWidth: selected ? 4 : 1.5)
                    .frame(width: 13, height: 13)
                Text(label)
                    .font(.manrope(12.5, .semibold))
                    .foregroundStyle(KartoTheme.textPrimary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Text(saveTag)
                    .font(.manrope(10.5, .bold))
                    .foregroundStyle(sharesSave ? Color(red: 0.749, green: 0.890, blue: 0.992) : Color(red: 0.992, green: 0.902, blue: 0.541))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(sharesSave ? KartoTheme.platformMac.opacity(0.14) : KartoTheme.stateWarn.opacity(0.14)))
                if recommended {
                    Text("推荐")
                        .font(.manrope(10.5, .bold))
                        .foregroundStyle(KartoTheme.stateOk)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(KartoTheme.stateOk.opacity(0.14)))
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(selected ? KartoTheme.surfaceSelected : Color.white.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(selected ? KartoTheme.focusBorder : KartoTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// Simple wrapping layout so engine radio chips never clip horizontally.
private struct FlowWrapHStack: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxWidth, x), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
