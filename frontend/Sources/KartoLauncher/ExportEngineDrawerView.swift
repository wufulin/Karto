import KartoCore
import KartoModel
import SwiftUI

/// Collapsible "引擎与高级调优" drawer on the Export Page (`docs/02-ui-ux-design-spec.md` §4.2, `P1.3`).
public struct ExportEngineDrawerView: View {
    public let game: GameCatalogEntry
    @ObservedObject private var session: ExportSessionStore
    @ObservedObject private var deviceStore: AndroidDeviceStore
    @ObservedObject private var library: LibraryStore
    @ObservedObject private var artworkStore: ArtworkStore
    @Environment(\.kartoLanguage) private var kartoLanguage

    public init(
        game: GameCatalogEntry,
        session: ExportSessionStore,
        deviceStore: AndroidDeviceStore,
        library: LibraryStore,
        artworkStore: ArtworkStore
    ) {
        self.game = game
        self.session = session
        self.deviceStore = deviceStore
        self.library = library
        self.artworkStore = artworkStore
    }

    private var liveGame: GameCatalogEntry {
        library.entries.first(where: { $0.titleID == game.titleID }) ?? game
    }

    public var body: some View {
        let _ = kartoLanguage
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
                    Text(L("引擎与高级调优", "Engine & Advanced Tuning"))
                        .font(.manrope(13.5, .heavy))
                        .foregroundStyle(KartoTheme.textPrimary)
                    Spacer()
                    Text(L("当前：\(session.drawerSummary(for: liveGame))", "Current: \(session.drawerSummary(for: liveGame))"))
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
                Text(L("请先在上方勾选至少一个目标平台", "Select at least one target platform above"))
                    .font(.manrope(12.5, .medium))
                    .foregroundStyle(KartoTheme.textTertiary)
            } else {
                Text(L("引擎（按平台分别显示）", "Engines (Per Platform)"))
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
                            label: L("通用引擎（karto-engine）", "Universal Engine (karto-engine)"),
                            saveTag: L("存档互通", "Shared Saves"),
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
                            label: L("通用引擎（Metal 4 · Route C 共享壳）", "Universal Engine (Metal 4 · Shared Shell)"),
                            saveTag: L("DMMSLTR1 尾部", "DMMSLTR1 Trailer"),
                            sharesSave: true,
                            recommended: false
                        ) {}
                    }
                }

                if showSaveWarn {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(KartoTheme.stateWarn)
                        Text(L(
                            "当前所选 Mac 引擎（\(selectedMac.shortName)）使用独立存档结构，无法与 Android 版直接互通存档",
                            "The selected Mac engine (\(selectedMac.shortName)) uses isolated saves and cannot directly share saves with Android"
                        ))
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
                    Text(L("Android 选项", "Android Options"))
                        .font(.manrope(11.5, .heavy))
                        .foregroundStyle(KartoTheme.textTertiary)
                        .padding(.top, 4)

                    turnipOptionRow
                    externalRomfsOptionRow
                }

                Divider()
                    .overlay(KartoTheme.border)
                    .padding(.vertical, 2)

                appIconOptionSection

                Divider()
                    .overlay(KartoTheme.border)
                    .padding(.top, 4)

                compatibilityDetailsSection
            }
        }
    }

    private var appIconOptionSection: some View {
        let currentGame = liveGame
        let customIconURL = library.customAppIconURL(for: currentGame)
        let fallbackSquareURL = artworkStore.artwork(for: currentGame.titleID).coverURL
        let previewURL = customIconURL ?? fallbackSquareURL

        return VStack(alignment: .leading, spacing: 8) {
            Text(L("应用图标（独立于游戏库封面）", "App Icon (Independent of Library Cover)"))
                .font(.manrope(11.5, .heavy))
                .foregroundStyle(KartoTheme.textTertiary)

            HStack(alignment: .center, spacing: 12) {
                GameCoverArtView(
                    titleID: currentGame.titleID,
                    coverURL: previewURL,
                    bannerURL: nil,
                    cornerRadius: 10
                )
                .frame(width: 44, height: 44)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(customIconURL != nil ? KartoTheme.stateOk.opacity(0.6) : Color.white.opacity(0.14), lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(customIconURL != nil ? L("已指定自定义应用图标", "Custom app icon set") : L("默认：优先使用游戏原生图标", "Default: use game's native icon"))
                            .font(.manrope(12.5, .bold))
                            .foregroundStyle(customIconURL != nil ? KartoTheme.stateOk : KartoTheme.textPrimary)
                        if customIconURL != nil {
                            Text(L("独立生效", "Custom"))
                                .font(.manrope(10, .bold))
                                .foregroundStyle(KartoTheme.stateOk)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(KartoTheme.stateOk.opacity(0.14)))
                        }
                    }

                    Text(L(
                        "Mac 独立 App 与 iOS 共享壳内列表生效；iOS 桌面图标保持 Karto 品牌图标；Android 默认使用游戏原生图标",
                        "Applies to Mac .app and iOS Shared Shell library; iOS Home Screen keeps Karto's icon; Android uses the native game icon"
                    ))
                        .font(.manrope(11.5, .regular))
                        .foregroundStyle(KartoTheme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    Button(customIconURL == nil ? L("指定图标…", "Choose Icon…") : L("更换图标…", "Change Icon…")) {
                        if let picked = MacDesktopHelpers.pickAppIcon(),
                           let data = try? Data(contentsOf: picked) {
                            let oldURL = library.customAppIconURL(for: currentGame)
                            _ = session.setCustomAppIcon(for: currentGame.titleID, imageData: data)
                            if let oldURL { KartoArtworkImageCache.invalidate(url: oldURL) }
                            if let newURL = library.customAppIconURL(for: currentGame) {
                                KartoArtworkImageCache.invalidate(url: newURL)
                            }
                        }
                    }
                    .buttonStyle(KartoSecondaryButtonStyle(size: .small))

                    if let oldURL = customIconURL {
                        Button(L("恢复默认", "Reset")) {
                            session.clearCustomAppIcon(for: currentGame.titleID)
                            KartoArtworkImageCache.invalidate(url: oldURL)
                        }
                        .buttonStyle(KartoSecondaryButtonStyle(size: .small))
                    }
                }
            }
        }
    }

    private var compatibilityDetailsSection: some View {
        let targets = session.selectedPlatforms
        return VStack(alignment: .leading, spacing: 7) {
            Text(L("平台兼容性说明（profiles_index.json）", "Platform Compatibility (profiles_index.json)"))
                .font(.manrope(11.5, .heavy))
                .foregroundStyle(KartoTheme.textTertiary)

            ForEach(targets) { target in
                let badge = game.compatibilityBadge(for: target)
                HStack(alignment: .top, spacing: 10) {
                    Text(target.displayName)
                        .font(.manrope(12, .heavy))
                        .foregroundStyle(KartoTheme.accent(for: target))
                        .frame(width: 84, alignment: .leading)
                        .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 3) {
                        CompatibilityBadgePill(badge: badge, compact: true)
                        Text(badge.detail)
                            .font(.manrope(11.5, .regular))
                            .foregroundStyle(KartoTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            CompatibilityPolicyFootnote()
                .padding(.top, 2)
        }
    }

    private var turnipOptionRow: some View {
        let device = deviceStore.activeDevice
        let blockedByMali = session.isTurnipBlockedByTargetDevice
        let note: String
        if blockedByMali, let dev = device {
            let gpuName = dev.gpuModel.isEmpty ? dev.gpuVendor.displayName : dev.gpuModel
            note = L(
                "当前设备是 \(gpuName)，不适用（切换为「只导出文件」可为骁龙设备打包）",
                "Not applicable on \(gpuName) (switch to Export Files Only to package for Snapdragon)"
            )
        } else if let dev = device, dev.gpuVendor.supportsTurnip {
            note = L("当前设备为 \(dev.gpuModel) · 仅 Adreno 生效", "Connected device: \(dev.gpuModel) · Adreno only")
        } else {
            note = L("仅骁龙 Adreno 生效（Mali 设备启动时自动回退系统驱动）", "Snapdragon Adreno only (Mali falls back to system driver automatically)")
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
                    Text(L("随包附带 Turnip 驱动", "Bundle Turnip Driver"))
                        .font(.manrope(13, .medium))
                }
                .toggleStyle(.checkbox)
                .disabled(blockedByMali)
                .foregroundStyle(blockedByMali ? KartoTheme.textTertiary : KartoTheme.textPrimary)

                Text(L("待 Adreno 真机补测", "Pending Adreno Test"))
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
                        Text(session.androidTurnipDriver == nil ? L("导入驱动包 (.adpkg.zip / .so)…", "Import Driver (.adpkg.zip / .so)…") : L("更换驱动包…", "Change Driver…"))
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
                            Text(L("移除", "Remove"))
                                .font(.manrope(11.5, .medium))
                                .foregroundStyle(KartoTheme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    } else if session.androidTurnipError == nil {
                        Text(L("尚未选择驱动文件（未选时保持系统 Vulkan 驱动）", "No driver selected (uses system Vulkan driver)"))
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
                Text(L("大游戏数据外置（.romfs 放在 APK 旁边）", "Externalize Large Game Data (.romfs beside APK)"))
                    .font(.manrope(13, .medium))
            }
            .toggleStyle(.checkbox)
            .disabled(forced)
            .foregroundStyle(forced ? KartoTheme.textTertiary : KartoTheme.textPrimary)

            Text(forced ? L("本作超过 2 GB，已自动启用", "Auto-enabled for games over 2 GB") : L("超过 2 GB 时自动启用", "Auto-enabled above 2 GB"))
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
                    Text(L("推荐", "Recommended"))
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

/// Simple wrapping layout so engine radio chips never clip or overlap vertically across widths.
struct FlowWrapHStack: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                maxRowWidth = max(maxRowWidth, x - spacing)
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        if x > 0 {
            maxRowWidth = max(maxRowWidth, x - spacing)
        }
        let finalWidth = maxWidth.isFinite ? maxWidth : maxRowWidth
        return CGSize(width: finalWidth, height: y + rowHeight)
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
