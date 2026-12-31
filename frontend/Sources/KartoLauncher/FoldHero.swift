// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import KartoCore
import KartoModel
import SwiftUI

extension AppStore {
    func activate(_ game: GameCatalogEntry) {
        if game.hasMacBuild, let path = game.macAppPath {
            MacDesktopHelpers.launchMacApp(at: URL(fileURLWithPath: path))
            showToast(L("正在启动 \(game.title)（Mac）", "Launching \(game.title) (Mac)"))
        } else {
            openExport(for: game)
        }
    }

    func toggleStar(_ entry: GameCatalogEntry) {
        do {
            try library.toggleFavorite(titleID: entry.id)
        } catch {
            showToast(L("未能保存收藏，请检查磁盘空间与写入权限", "Could not save favorite; check disk space and permissions"))
        }
    }
}

struct FoldHero: View {
    let game: GameCatalogEntry
    let appStore: AppStore
    let controller: GameIntakeController
    @ObservedObject private var engine: EngineStatusStore
    @Environment(\.kartoLanguage) private var kartoLanguage

    init(game: GameCatalogEntry, appStore: AppStore, controller: GameIntakeController) {
        self.game = game
        self.appStore = appStore
        self.controller = controller
        engine = appStore.engineStatus
    }

    var body: some View {
        let _ = kartoLanguage
        let macBadge = game.macCompat
        let androidBadge = game.androidPlatformCompat
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Text(game.switchGeneration.displayLabel)
                Text("·")
                Text(game.displayVersion + " · " + game.contentSummary)
            }
            .lineLimit(1).minimumScaleFactor(0.86).font(.manrope(13, .semibold))
            .foregroundStyle(.white.opacity(0.84))
            HStack(spacing: 8) {
                CompatibilityBadgePill(badge: macBadge, prefix: "Mac", compact: true)
                CompatibilityBadgePill(badge: androidBadge, prefix: "Android", compact: true)
            }
            Text(game.title)
                .font(.kartoDisplay(game.title.count > 10 ? 48 : 67, for: game.title))
                .lineLimit(2).minimumScaleFactor(0.6).truncationMode(.tail)
                .foregroundStyle(.white)
                .help(game.title)
            if let english = game.englishTitle, english.localizedCaseInsensitiveCompare(game.title) != .orderedSame {
                Text(english).lineLimit(1).font(.manrope(15, .medium))
            }
            if macBadge.hasCompatibilityRisk {
                Label(
                    L("未收录专属 Profile，将以通用模式运行，可能存在兼容风险", "No dedicated profile — runs in Generic Mode with potential compatibility risks"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                    .lineLimit(2).foregroundStyle(KartoTheme.stateWarn).font(.manrope(12.5, .semibold))
                    .help(macBadge.detail)
            }
            if let warning = game.warnings.first {
                Label(warning.localizedMessage, systemImage: "exclamationmark.triangle.fill")
                    .lineLimit(2).foregroundStyle(.yellow).font(.manrope(13, .semibold))
                    .help(game.warnings.map(\.localizedMessage).joined(separator: "\n"))
            }
            if game.requiresProdKeys && !engine.hasProdKeys {
                Button {
                    if let url = MacDesktopHelpers.pickProdKeysFile() { appStore.handleDroppedURLs([url]) }
                } label: {
                    Label(L("出包前需导入 prod.keys ›", "Import prod.keys before exporting ›"), systemImage: "key.fill")
                        .font(.manrope(13, .semibold)).foregroundStyle(.yellow)
                }.buttonStyle(.plain)
            }
            actions.padding(.top, 9)
        }
        .shadow(color: .black.opacity(0.43), radius: 12, y: 2)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            let ready = game.hasMacBuild && game.macAppPath != nil
            Button { appStore.activate(game) } label: {
                Label(ready ? L("开始游戏", "Play") : L("出包…", "Export…"), systemImage: ready ? "play.fill" : "shippingbox")
                    .frame(minWidth: 102).padding(.horizontal, 20).frame(height: 50)
                    .foregroundStyle(KartoTheme.primaryInk).background(KartoTheme.primary, in: Capsule())
            }
            Button { openPhone() } label: {
                Label(L("在手机上玩", "Play on Phone"), systemImage: "iphone")
                    .padding(.horizontal, 20).frame(height: 50)
                    .background(.black.opacity(0.26), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.47)))
            }
            Button { appStore.toggleStar(game) } label: {
                Image(systemName: game.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(game.isFavorite ? Color.yellow : Color.white).foldControl(42, glass: false)
            }
            .help(game.isFavorite ? L("取消收藏", "Unfavorite") : L("收藏", "Favorite"))
            .accessibilityLabel(game.isFavorite ? L("取消收藏", "Unfavorite") : L("收藏", "Favorite"))
            Button { controller.presentEdit(game, appStore: appStore) } label: {
                Image(systemName: "pencil").foldControl(42, glass: false)
            }
            .help(L("编辑游戏", "Edit Game")).accessibilityLabel(L("编辑游戏", "Edit Game"))
            Menu {
                if ready { Button(L("出包…", "Export…")) { appStore.openExport(for: game) } }
                Button(L("存档中心", "Save Center")) { appStore.openSaveCenter(for: game) }
                Button(L("空间清理", "Free Space")) { appStore.openFreeSpace(for: game) }
                if let folder = game.sourceDirectory {
                    Button(L("显示源文件", "Show Source Files")) { MacDesktopHelpers.revealInFinder(folder) }
                }
                Divider()
                Text("TitleID  \(game.id)")
                if game.totalSizeBytes > 0 { Text(L("源文件  \(KartoFormat.bytes(game.totalSizeBytes))", "Source  \(KartoFormat.bytes(game.totalSizeBytes))")) }
                Text(L("已出包  ", "Exported  ") + (game.exportedPlatforms.isEmpty ? L("无", "None") : game.exportedPlatforms.map(\.displayName).joined(separator: " · ")))
                Button(L("复制 TitleID", "Copy TitleID")) { MacDesktopHelpers.copyToClipboard(game.id) }
            } label: {
                Image(systemName: "ellipsis").foldControl(38, glass: false)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help(L("更多操作与游戏信息", "More Actions & Info")).accessibilityLabel(L("更多操作与游戏信息", "More Actions & Info"))
        }
        .font(.manrope(15, .bold)).buttonStyle(.plain)
    }

    private func openPhone() {
        let devices = appStore.deviceStore
        if game.hasAndroidBuild && devices.state.isReady {
            Task {
                _ = await devices.launchGameOnPhone(titleID: game.id)
                if let message = devices.lastActionMessage { appStore.showToast(message) }
            }
        } else {
            appStore.openExport(for: game)
            let session = appStore.exportSession
            session.macSelected = false
            session.iosSelected = appStore.appleDeviceStore.activeDevice != nil && !devices.state.isReady
            session.androidSelected = !session.iosSelected
        }
    }
}
