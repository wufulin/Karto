// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import KartoCore
import KartoModel
import SwiftUI

public struct TopBarView: View {
    private let appStore: AppStore
    public let transparentChrome: Bool
    @StateObject private var intake = GameIntakeController()

    public init(appStore: AppStore, transparentChrome: Bool = false) {
        self.appStore = appStore
        self.transparentChrome = transparentChrome
    }

    public var body: some View {
        FoldTopBar(appStore: appStore, controller: intake)
            .background(transparentChrome ? Color.clear : KartoTheme.canvas.opacity(0.55))
            .sheet(isPresented: Binding(get: { intake.isPresented }, set: { if !$0 { intake.cancel() } })) {
                GameIntakeOverlay(controller: intake, appStore: appStore)
                    .frame(width: 940, height: 570)
            }
    }
}

struct FoldTopBar: View {
    @ObservedObject var appStore: AppStore
    @ObservedObject var controller: GameIntakeController
    @ObservedObject private var library: LibraryStore
    @ObservedObject private var deviceStore: AndroidDeviceStore
    @ObservedObject private var apple: AppleDeviceStore
    @ObservedObject private var session: ExportSessionStore
    private let onFullscreenChange: (@MainActor (Bool) -> Void)?

    init(
        appStore: AppStore,
        controller: GameIntakeController,
        onFullscreenChange: (@MainActor (Bool) -> Void)? = nil
    ) {
        self.appStore = appStore
        self.controller = controller
        self.onFullscreenChange = onFullscreenChange
        library = appStore.library
        deviceStore = appStore.deviceStore
        apple = appStore.appleDeviceStore
        session = appStore.exportSession
    }

    private var active: Bool { appStore.activeScreen == .library }
    private var browsing: Bool { active || appStore.activeScreen == .home }
    private var busy: Bool { controller.isPresented || session.showSigningKeyModal || session.showPreflight }

    var body: some View {
        Color.clear.frame(height: KartoTheme.Metrics.topBarHeight)
            .background(
                UnifiedTitlebarChrome(
                    leading: leadingControls,
                    trailing: trailingControls,
                    onFullscreenChange: onFullscreenChange
                )
            )
    }

    var leadingControls: some View {
        HStack(spacing: 16) {
            Button { appStore.openHome() } label: {
                HStack(spacing: 8) {
                    if let logo = KartoBrandAssets.topBarLogoImage {
                        Image(nsImage: logo).resizable().interpolation(.high).frame(width: 30, height: 30)
                    }
                    Text(BrandConfig.appName)
                        .font(.manrope(21, .heavy))
                        .tracking(-0.5)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }.help(L("回到折境", "Back to Home"))
            if browsing {
                Capsule().fill(.white.opacity(0.32)).frame(width: 1, height: 20)
                LibraryTabButton(active: active, count: library.entries.count) {
                    if active { appStore.openHome() } else { appStore.openLibrary() }
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .disabled(busy)
        .opacity(controller.isPresented ? 0.35 : 1)
    }

    var trailingControls: some View {
        HStack(spacing: 10) {
            if browsing {
                if !active && !library.entries.isEmpty {
                    Button { appStore.openLibrary() } label: {
                        Image(systemName: "magnifyingglass").foldControl(34, glass: false)
                    }.help(L("搜索游戏  ⌘ F", "Search Games  ⌘F")).accessibilityLabel(L("搜索游戏", "Search Games"))
                }
                Button { controller.presentAdd() } label: {
                    Image(systemName: "plus").foldControl(34)
                }.help(L("添加游戏  ⌘ O", "Add Games  ⌘O")).accessibilityLabel(L("添加游戏", "Add Games"))
            }
            TopBarDevicePillView(
                deviceStore: deviceStore,
                appleDeviceStore: apple,
                activeTitleID: appStore.selectedGame?.titleID,
                onInstallAdb: {
                    Task {
                        appStore.showToast(L("正在从 Google 官方源安装 Android 连接工具（adb）…", "Installing Android connection tool (adb) from Google…"))
                        let res = await appStore.engineStatus.repairToolchain(.installAndroidComponents)
                        await deviceStore.refresh()
                        let detail = res.stderr.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
                        appStore.showToast(res.succeeded
                            ? L("Android 连接工具已就绪", "Android connection tool (adb) ready")
                            : (detail.isEmpty
                                ? L("Android 连接工具安装未完成，请检查网络后重试", "Android tool installation incomplete; check your network and retry")
                                : L("安装未完成：\(detail)", "Installation incomplete: \(detail)")))
                    }
                },
                onOpenSaveCenter: { appStore.openSaveCenter() },
                onToast: { appStore.showToast($0) }
            )
            if browsing {
                Button { appStore.openFreeSpace(overview: true) } label: {
                    Image(systemName: "internaldrive").foldControl(34, glass: false)
                }.accessibilityLabel(L("存储空间总览", "Storage Overview")).help(L("存储空间总览", "Storage Overview"))
            }
            Menu {
                ForEach(AppLanguage.allCases) { option in
                    Button {
                        appStore.setLanguage(option)
                    } label: {
                        let label = languageMenuItemLabel(option)
                        if appStore.uiLanguage == option {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
            } label: {
                Image(systemName: "globe").foldControl(34, glass: false)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L("切换语言", "Language"))
            .help(L("语言：\(appStore.resolvedLanguage.nativeName)", "Language: \(appStore.resolvedLanguage.nativeName)"))
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .disabled(busy).opacity(controller.isPresented ? 0.35 : 1)
    }

    private func languageMenuItemLabel(_ option: AppLanguage) -> String {
        switch option {
        case .system:
            let sys = KartoL10n.resolve(.system).nativeName
            return L("跟随系统（\(sys)）", "Follow System (\(sys))")
        case .zhHans:
            return "简体中文"
        case .en:
            return "English"
        }
    }
}

private struct LibraryTabButton: View {
    let active: Bool
    let count: Int
    let action: () -> Void
    @Environment(\.kartoLanguage) private var kartoLanguage
    @State private var hovering = false

    var body: some View {
        let _ = kartoLanguage
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "square.grid.2x2").font(.system(size: 14, weight: .medium))
                Text(L("游戏库", "Library"))
                    .font(.manrope(14, .bold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if !active && count > 0 {
                    Text("\(count)")
                        .font(.manrope(13, .bold).monospacedDigit())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .opacity(0.76)
                }
            }
            .foregroundStyle(active ? KartoTheme.primaryInk : Color.white.opacity(hovering ? 1 : 0.87))
            .padding(.horizontal, 14).frame(height: 34)
            .background(active ? KartoTheme.primary : .white.opacity(hovering ? 0.14 : 0), in: Capsule())
            .contentShape(Capsule())
        }
        .onHover { hovering = $0 }
        .help(active ? L("回到折境", "Back to Home") : L("打开游戏库", "Open Library"))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
