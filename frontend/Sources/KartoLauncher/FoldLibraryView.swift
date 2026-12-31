// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import KartoCore
import KartoModel
import SwiftUI

/// Full-window overview. Browsing and filtering never commit a different game until selection.
struct FoldLibraryView: View {
    @ObservedObject private var library: LibraryStore
    @ObservedObject private var artwork: ArtworkStore
    @ObservedObject private var appStore: AppStore
    @ObservedObject var controller: GameIntakeController
    @Environment(\.kartoLanguage) private var kartoLanguage
    @FocusState private var searchFocused: Bool
    @FocusState private var gridFocused: Bool
    @ObservedObject var navigation: LibraryCursor

    init(appStore: AppStore, controller: GameIntakeController, navigation: LibraryCursor) {
        self.navigation = navigation
        self.appStore = appStore
        library = appStore.library
        artwork = appStore.artworkStore
        self.controller = controller
    }

    var body: some View {
        let _ = kartoLanguage
        let results = library.filteredEntries
        let heading = L("我的游戏", "My Games")
        GeometryReader { geo in
            let margin = min(84, geo.size.width * 0.042)
            let columns = max(3, Int((geo.size.width - 2 * margin + 20) / 211))
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 16) {
                    Text(heading).font(.kartoDisplay(36, for: heading))
                    Text(results.count == library.entries.count
                         ? L("\(results.count) 款", "\(results.count) games")
                         : L("\(results.count) / \(library.entries.count) 款", "\(results.count) / \(library.entries.count)"))
                        .font(.manrope(14, .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.62))
                    Spacer()
                    searchField
                    Button { appStore.openHome() } label: {
                        Label(L("回到折境", "Back to Home"), systemImage: "rectangle.split.3x1")
                            .font(.manrope(14, .semibold)).frame(height: 38).padding(.horizontal, 16)
                            .background(.white.opacity(0.09), in: Capsule())
                    }
                    .buttonStyle(.plain).help(L("回到折境  Esc", "Back to Home  Esc"))
                }
                filters
                if results.isEmpty {
                    noMatches
                } else {
                    gallery(results, columns: columns)
                }
            }
            .padding(.horizontal, margin)
            .padding(.top, 18)
            .padding(.bottom, 20)
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { key in
                if searchFocused && key.key != .downArrow { return .ignored }
                let delta = key.key == .upArrow ? -columns : key.key == .downArrow ? columns
                    : key.key == .leftArrow ? -1 : 1
                navigation.move(in: results, delta: searchFocused ? 0 : delta)
                gridFocused = true
                return .handled
            }
            .onKeyPress(.return) {
                guard !searchFocused, let entry = navigation.selected(in: results) else { return .ignored }
                appStore.chooseFromLibrary(entry)
                return .handled
            }
        }
        .background(LinearGradient(colors: [Color(red: 0.025, green: 0.08, blue: 0.14).opacity(0.52),
                                             KartoTheme.canvas.opacity(0.9)],
                                   startPoint: .top, endPoint: .bottom))
        .focusable().focusEffectDisabled().focused($gridFocused)
        .onAppear {
            navigation.cursorID = appStore.selectedGame?.id
            navigation.keyboardSelection = false
            searchFocused = true
        }
        .onChange(of: library.searchQuery) { _, _ in resetCursor() }
        .onChange(of: library.filterGroup) { _, _ in resetCursor() }
        .onChange(of: controller.isPresented) { _, up in
            if !up { gridFocused = true }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
            TextField(L("搜索名称、拼音或 TitleID", "Search title, Pinyin, or TitleID"), text: $library.searchQuery)
                .textFieldStyle(.plain).focused($searchFocused)
                .onSubmit {
                    if let game = navigation.selected(in: library.filteredEntries) { appStore.chooseFromLibrary(game) }
                }
            if !library.searchQuery.isEmpty {
                Button { library.searchQuery = ""; searchFocused = true } label: {
                    Image(systemName: "xmark.circle.fill")
                }.buttonStyle(.plain).accessibilityLabel(L("清空搜索", "Clear Search"))
            }
        }
        .font(.manrope(14, .medium))
        .padding(.horizontal, 15).frame(width: 275, height: 39)
        .background(.black.opacity(0.25), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(searchFocused ? 0.48 : 0.16)))
    }

    private var filters: some View {
        HStack(spacing: 29) {
            ForEach(LibraryFilterGroup.allCases) { group in
                let active = library.filterGroup == group
                Button { library.filterGroup = group } label: {
                    Text(group.title)
                    .font(.manrope(14, .bold))
                    .padding(.bottom, 13)
                    .foregroundStyle(active ? KartoTheme.primary : .white.opacity(0.6))
                    .overlay(alignment: .bottom) {
                        if active { Capsule().fill(KartoTheme.primary).frame(height: 2) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            Spacer()
        }
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }
    }

    private func gallery(_ games: [GameCatalogEntry], columns: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: columns), spacing: 23) {
                    ForEach(games) { game in
                        LibraryTile(game: game, url: appStore.artwork(for: game).foldURL,
                                    artworkRevision: artwork.revision(for: game.id),
                                    current: game.id == appStore.selectedGameID,
                                    focused: navigation.keyboardSelection && game.id == navigation.cursorID) {
                            appStore.chooseFromLibrary(game)
                        }
                        .contextMenu {
                            Button(L("编辑游戏…", "Edit Game…")) { controller.presentEdit(game, appStore: appStore) }
                            Button(game.isFavorite ? L("取消收藏", "Unfavorite") : L("收藏", "Favorite")) { appStore.toggleStar(game) }
                            Button(L("存档中心", "Save Center")) { appStore.openSaveCenter(for: game) }
                        }
                        .id(game.id)
                    }
                }
                .padding(5)
            }
            .scrollIndicators(.automatic)
            .onChange(of: navigation.cursorID, initial: true) { _, newID in
                if let newID { proxy.scrollTo(newID) }
            }
        }
    }

    private func resetCursor() {
        navigation.keyboardSelection = false
        navigation.cursorID = library.filteredEntries.first?.id
    }

    private var noMatches: some View {
        VStack(spacing: 16) {
            Image(systemName: library.entries.isEmpty ? "square.stack.3d.up" : "magnifyingglass")
                .font(.system(size: 32, weight: .light))
            Text(library.entries.isEmpty ? L("还没有添加游戏", "No Games Added Yet") : L("没有匹配的游戏", "No Matching Games"))
                .font(.manrope(20, .bold))
            if library.entries.isEmpty {
                Button(L("添加游戏", "Add Games")) { controller.presentAdd() }.buttonStyle(KartoPrimaryButtonStyle())
            } else {
                Button(L("查看全部游戏", "Show All Games")) {
                    library.searchQuery = ""
                    library.filterGroup = .all
                }.buttonStyle(KartoSecondaryButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor
final class LibraryCursor: ObservableObject {
    @Published var cursorID: String?
    @Published var keyboardSelection = false

    func selected(in results: [GameCatalogEntry]) -> GameCatalogEntry? {
        results.first { $0.id == cursorID } ?? results.first
    }

    func move(in results: [GameCatalogEntry], delta: Int) {
        guard !results.isEmpty else { return }
        let start = results.firstIndex { $0.id == cursorID } ?? 0
        cursorID = results[min(results.count - 1, max(0, start + delta))].id
        keyboardSelection = true
    }
}

private struct LibraryTile: View {
    let game: GameCatalogEntry
    let url: URL?
    let artworkRevision: UInt64
    let current: Bool
    let focused: Bool
    let choose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 11) {
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                FoldArtwork(titleID: game.id, title: game.title, url: url,
                            focus: game.coverFocus, contain: game.coverContain)
                    .id("\(url?.path ?? "none")|\(artworkRevision)")
                    .aspectRatio(1.52, contentMode: .fit)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(.white.opacity(0.13)))
                    .overlay(alignment: .topLeading) {
                        if current {
                            Text(L("当前", "Current")).font(.manrope(11, .bold)).foregroundStyle(KartoTheme.primaryInk)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(KartoTheme.primary, in: Capsule()).padding(9)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if game.isFavorite {
                            Image(systemName: "star.fill").font(.system(size: 13))
                                .foregroundStyle(.yellow).padding(7)
                                .background(.black.opacity(0.6), in: Circle()).padding(8)
                        }
                    }
                    .overlay(shape.inset(by: -3).strokeBorder(
                        focused ? KartoTheme.platformMac : current ? KartoTheme.primary : .white.opacity(hovered ? 0.54 : 0),
                        lineWidth: 2))
                Text(game.title).font(.manrope(14, .bold)).lineLimit(1)
                    .foregroundStyle(current || hovered ? KartoTheme.primary : .white.opacity(0.82))
                    .padding(.horizontal, 2)
                CompatibilityBadgePill(badge: game.macCompat, compact: true)
                    .padding(.horizontal, 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current ? .isSelected : [])
        .help(L(
            "\(game.title)\nMac：\(game.macCompat.label)\nAndroid：\(game.androidPlatformCompat.label)",
            "\(game.title)\nMac: \(game.macCompat.label)\nAndroid: \(game.androidPlatformCompat.label)"
        ))
        .offset(y: hovered && !reduceMotion ? -3 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
        .onHover { hovered = $0 }
    }
}
