// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import AppKit
import KartoCore
import KartoModel
import SwiftUI

struct GameIntakeWelcome: View {
    let controller: GameIntakeController
    let appStore: AppStore
    @Environment(\.kartoLanguage) private var kartoLanguage
    @State private var hovering = false

    var body: some View {
        let _ = kartoLanguage
        let titleText = L("添加第一款游戏", "Add Your First Game")
        GeometryReader { frame in
            let width = frame.size.width
            let card = min(width * 0.222, frame.size.height * 0.37)
            let titleSize = kartoLanguage.isEnglish ? min(width * 0.041, 50) : min(width * 0.057, 74)
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(titleText)
                        .font(.kartoDisplay(titleSize, for: titleText))
                        .foregroundStyle(KartoTheme.primary)
                        .lineLimit(1).minimumScaleFactor(0.68)
                    Text(L("将游戏文件或文件夹拖到这里", "Drop game files or folders here"))
                        .font(.manrope(20, .bold))
                        .padding(.top, 26)
                    Text(L("NSP  ·  XCI  ·  NUP  ·  NSZ  ·  XCZ  ·  已解包目录", "NSP  ·  XCI  ·  NUP  ·  NSZ  ·  XCZ  ·  Unpacked Folder"))
                        .font(.manrope(14, .semibold))
                        .foregroundStyle(KartoTheme.textSecondary)
                        .padding(.top, 10)
                    GamePickers(controller: controller, appStore: appStore)
                        .onHover { hovering = $0 }
                        .padding(.top, 44)
                    HStack(spacing: 20) {
                        MatchingSwitch(artwork: appStore.artworkStore)
                        Divider().frame(height: 16)
                        KeysButton(engine: appStore.engineStatus, appStore: appStore)
                    }
                    .padding(.top, 25)
                }
                .padding(.trailing, 18)
                .frame(width: width * 0.445, alignment: .leading)
                IntakeDeck(width: card, hovering: hovering)
                    .frame(width: width * 0.455)
            }
            .padding(.leading, width * 0.056)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background {
                ZStack {
                    Color(red: 0.035, green: 0.094, blue: 0.153)
                    if let harbor = KartoBrandAssets.foldArtwork(index: 2) {
                        Image(nsImage: harbor)
                            .resizable().scaledToFill()
                            .frame(width: width, height: frame.size.height)
                            .blur(radius: 10).opacity(0.68)
                    }
                    LinearGradient(
                        colors: [Color(red: 0.024, green: 0.07, blue: 0.122), .black.opacity(0.04)],
                        startPoint: .leading, endPoint: .trailing
                    )
                    LinearGradient(colors: [.clear, Color(red: 0.02, green: 0.064, blue: 0.11)],
                                   startPoint: .center, endPoint: .bottom)
                }
                .clipped()
            }
        }
    }
}

private struct KeysButton: View {
    @ObservedObject var engine: EngineStatusStore
    let appStore: AppStore
    @Environment(\.kartoLanguage) private var kartoLanguage

    var body: some View {
        let _ = kartoLanguage
        Button {
            if let url = MacDesktopHelpers.pickProdKeysFile() { appStore.handleDroppedURLs([url]) }
        } label: {
            Label(engine.hasProdKeys ? L("更换 prod.keys", "Replace prod.keys") : L("导入 prod.keys", "Import prod.keys"), systemImage: "key")
                .font(.manrope(13, .semibold))
                .foregroundStyle(KartoTheme.textSecondary)
        }
        .buttonStyle(.plain)
        .help(L("Switch 1 游戏可在出包前补导入，Switch 2 的 NUP 和已解包目录无需密钥", "Switch 1 games need prod.keys before export; Switch 2 .nup and unpacked dumps need no keys"))
    }
}

private struct MatchingSwitch: View {
    @ObservedObject var artwork: ArtworkStore
    @Environment(\.kartoLanguage) private var kartoLanguage

    var body: some View {
        let _ = kartoLanguage
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("自动匹配高清封面", "Auto-match HD Covers"), isOn: $artwork.automaticMatching)
                .toggleStyle(.switch).controlSize(.small).tint(.mint)
                .font(.manrope(14, .semibold))
                .fixedSize()
            if let message = artwork.preferenceError {
                Text(message).font(.manrope(12)).foregroundStyle(KartoTheme.stateWarn)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct IntakeDeck: View {
    let width: CGFloat
    var hovering: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let open = hovering && !reduceMotion
        ZStack {
            card(0).rotationEffect(.degrees(open ? -22 : -16)).offset(x: -width * (open ? 0.43 : 0.34))
            card(1).rotationEffect(.degrees(open ? 23 : 18)).offset(x: width * (open ? 0.43 : 0.34))
            card(2)
                .rotation3DEffect(.degrees(-9), axis: (x: 0, y: 1, z: 0))
                .rotationEffect(.degrees(3)).offset(y: -0.17 * width)
        }
        .frame(width: width * 2.05, height: width * 1.78)
        .animation(reduceMotion ? nil : .spring(duration: 0.46, bounce: 0.13), value: open)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    @ViewBuilder private func card(_ index: Int) -> some View {
        if let image = KartoBrandAssets.foldArtwork(index: index) {
            let shape = RoundedRectangle(cornerRadius: width * 0.085, style: .continuous)
            Image(nsImage: image)
                .resizable().interpolation(.high).scaledToFill()
                .frame(width: width, height: width * 1.36)
                .overlay(LinearGradient(colors: [.white.opacity(0.12), .clear, .black.opacity(0.17)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing))
                .clipShape(shape)
                .overlay(shape.strokeBorder(.white.opacity(0.4), lineWidth: 1))
                .shadow(color: .black.opacity(0.43), radius: width * 0.085, y: width * 0.06)
        }
    }
}

private struct GamePickers: View {
    let controller: GameIntakeController
    let appStore: AppStore
    @Environment(\.kartoLanguage) private var kartoLanguage

    var body: some View {
        let _ = kartoLanguage
        HStack(spacing: 16) {
            Button(L("选择游戏文件", "Choose Files"), systemImage: "plus") {
                controller.receive(MacDesktopHelpers.pickGameFilesOrFolders(.files), appStore: appStore)
            }
            .buttonStyle(IntakePill(primary: true))
            Button(L("选择文件夹", "Choose Folder"), systemImage: "folder") {
                controller.receive(MacDesktopHelpers.pickGameFilesOrFolders(.folders), appStore: appStore)
            }
            .buttonStyle(IntakePill())
        }
        .labelStyle(.titleAndIcon)
    }
}

struct IntakePill: ButtonStyle {
    var primary = false
    var destructive = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.manrope(16, .bold))
            .foregroundStyle(primary ? KartoTheme.primaryInk : KartoTheme.textPrimary)
            .padding(.horizontal, 26)
            .frame(minWidth: 126, minHeight: 51)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(.white.opacity(primary ? 0 : 0.55)))
            .opacity(!enabled ? 0.4 : (configuration.isPressed ? 0.78 : 1))
            .contentShape(Capsule())
    }

    private var fill: Color {
        if destructive { return Color(red: 1, green: 0.72, blue: 0.65) }
        return primary ? KartoTheme.primary : .white.opacity(0.04)
    }
}

struct GameIntakeOverlay: View {
    @ObservedObject var controller: GameIntakeController
    let appStore: AppStore
    @Environment(\.kartoLanguage) private var kartoLanguage
    @State private var hovering = false

    var body: some View {
        let _ = kartoLanguage
        ZStack {
            Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.46))
            VStack(alignment: .leading, spacing: 21) {
                header
                switch controller.page {
                case .closed: EmptyView()
                case .add: tray
                case .scanning:
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 42)
                case .editor:
                    GameIntakeEditor(controller: controller, appStore: appStore, artwork: appStore.artworkStore) {
                        controller.save(appStore: appStore)
                    }
                case .remove:
                    let title = controller.rows.indices.contains(controller.cursor)
                        ? controller.rows[controller.cursor].draft.title
                        : (controller.rows.first?.draft.title ?? "")
                    Text(L(
                        "将移除「\(title)」的游戏库条目和个人封面。原文件和游戏存档会保留。",
                        "Removes \"\(title)\" and its custom cover from your library. Original files and saves are kept."
                    ))
                        .font(.manrope(15, .medium)).foregroundStyle(KartoTheme.textSecondary)
                        .lineLimit(4)
                }
                if let message = controller.message {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(KartoTheme.stateWarn).font(.manrope(13, .semibold))
                        .lineLimit(3).help(message)
                }
                footer
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 27)
            .frame(width: width)
            .background {
                let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
                shape.fill(LinearGradient(colors: [Color(red: 0.12, green: 0.18, blue: 0.23),
                                                  Color(red: 0.046, green: 0.086, blue: 0.137)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(shape.strokeBorder(.white.opacity(0.22)))
                    .shadow(color: .black.opacity(0.42), radius: 36, y: 20)
            }

            if controller.showingCandidatePicker, let row = controller.currentRow {
                CoverCandidatePickerView(controller: controller, appStore: appStore, row: row)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isModal)
    }

    private var width: CGFloat {
        switch controller.page {
        case .editor: return controller.rows.count > 1 ? 914 : 822
        case .add: return 760
        default: return 458
        }
    }

    private var heading: String {
        switch controller.page {
        case .closed: return ""
        case .remove: return L("移出游戏库？", "Remove from Library?")
        case .scanning: return L("正在识别游戏", "Scanning Games")
        case .add: return L("添加游戏", "Add Games")
        case .editor:
            if controller.editing { return L("编辑游戏", "Edit Game") }
            return controller.rows.count > 1 ? L("批量添加", "Batch Import") : L("添加游戏", "Add Game")
        }
    }

    private var header: some View {
        HStack(spacing: 17) {
            Text(heading).font(.kartoDisplay(31, for: heading)).foregroundStyle(KartoTheme.primary)
            if controller.page == .editor && controller.rows.count > 1 {
                Text(L("\(controller.rows.count) 款", "\(controller.rows.count) games")).foregroundStyle(KartoTheme.textSecondary)
            }
            Spacer()
            Button(action: controller.cancel) {
                Image(systemName: "xmark").font(.system(size: 16, weight: .medium))
                    .frame(width: 34, height: 34).contentShape(Rectangle())
            }
            .accessibilityLabel(L("关闭", "Close"))
        }
    }

    private var tray: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return VStack(spacing: 0) {
            IntakeDeck(width: 79, hovering: hovering)
            Text(L("拖入游戏文件或文件夹", "Drop game files or folders")).font(.manrope(23, .bold)).padding(.top, 10)
            Text(L("支持 NSP、XCI、NUP、NSZ、XCZ 和已解包目录", "Supports NSP, XCI, NUP, NSZ, XCZ, and unpacked folders"))
                .font(.manrope(15, .medium)).foregroundStyle(KartoTheme.textSecondary)
                .padding(.top, 10)
            GamePickers(controller: controller, appStore: appStore).padding(.top, 21)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .background(shape.fill(.black.opacity(0.14)))
        .overlay(shape.strokeBorder(.white.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
        .onHover { hovering = $0 }
    }

    private var footer: some View {
        HStack(spacing: 20) {
            switch controller.page {
            case .add:
                MatchingSwitch(artwork: appStore.artworkStore)
            case .editor:
                if controller.editing {
                    Button(L("移出游戏库", "Remove from Library"), systemImage: "trash", action: controller.askToRemove)
                        .foregroundStyle(Color(red: 1, green: 0.72, blue: 0.65))
                        .disabled(controller.pickingCover)
                } else if controller.rows.count > 1 {
                    let all = controller.selected.count == controller.rows.count
                    Button(all ? L("取消全选", "Deselect All") : L("全选", "Select All")) {
                        for row in controller.rows { row.selected = !all }
                    }
                } else {
                    MatchingSwitch(artwork: appStore.artworkStore)
                }
            default: EmptyView()
            }
            Spacer()
            Button(L("取消", "Cancel"), action: controller.cancel).keyboardShortcut(.cancelAction)
                .foregroundStyle(KartoTheme.textSecondary)
            if controller.page == .editor {
                let count = controller.selected.count
                Button(controller.rows.count > 1 ? L("保存 \(count) 款", "Save \(count)") : L("保存", "Save")) {
                    controller.save(appStore: appStore)
                }
                .buttonStyle(IntakePill(primary: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!controller.canSave)
            } else if controller.page == .remove {
                Button(L("确认移出", "Remove")) { controller.remove(appStore: appStore) }
                    .buttonStyle(IntakePill(primary: true, destructive: true))
            }
        }
        .font(.manrope(15, .semibold))
        .padding(.top, controller.page == .editor ? 18 : 0)
        .overlay(alignment: .top) { if controller.page == .editor { Divider() } }
    }
}
