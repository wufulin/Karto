// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import KartoCore
import KartoModel
import SwiftUI

/// Standalone home surface for clients embedding KartoLauncher without its window chrome.
public struct HomeView: View {
    private let appStore: AppStore
    @StateObject private var intake = GameIntakeController()

    public init(appStore: AppStore) {
        self.appStore = appStore
    }

    public var body: some View {
        FoldHome(appStore: appStore, controller: intake)
            .disabled(intake.isPresented)
            .overlay {
                if intake.isPresented { GameIntakeOverlay(controller: intake, appStore: appStore) }
            }
    }
}

/// Only instantiate the expanded page and its three nearest spines.
struct FoldHome: View {
    @ObservedObject private var appStore: AppStore
    @ObservedObject private var library: LibraryStore
    @ObservedObject private var artwork: ArtworkStore
    @ObservedObject private var controller: GameIntakeController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var anchor = 0
    @GestureState private var drag: CGFloat = 0

    init(appStore: AppStore, controller: GameIntakeController) {
        self.appStore = appStore
        library = appStore.library
        artwork = appStore.artworkStore
        self.controller = controller
    }

    var body: some View {
        if let selected = appStore.selectedGame {
            let games = library.entries
            let index = games.firstIndex(where: { $0.id == selected.id }) ?? 0
            let spread = FoldSpread(count: games.count, selected: index, anchor: anchor)
            GeometryReader { proxy in
                let size = proxy.size
                let next = min(max(0, index + (drag < 0 ? 1 : -1)), games.count - 1)
                let destination = FoldSpread(count: games.count, selected: next, anchor: spread.range.lowerBound)
                let progress = reduceMotion || !spread.range.contains(next) ? 0 : min(abs(drag) / (size.width * 0.28), 1)
                ZStack(alignment: .bottomLeading) {
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(games[spread.range].enumerated()), id: \.element.id) { offset, game in
                            let i = spread.range.lowerBound + offset
                            page(game, at: i, size: size, spread: spread, destination: destination, progress: progress)
                        }
                    }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .gesture(turn(size, spread: spread, games: games))
                    .background {
                        if games.count > 1 && !controller.isPresented {
                            FoldScrollInput { delta in appStore.selectAdjacentGame(delta: delta) }
                        }
                    }
                    .overlay(alignment: .top) {
                        LinearGradient(colors: [.black.opacity(0.59), .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: max(115, size.height * 0.23))
                            .allowsHitTesting(false)
                    }

                    FoldHero(game: selected, appStore: appStore, controller: controller)
                        .frame(width: (spread.expandedWidth - 0.095) * size.width, alignment: .leading)
                        .padding(.bottom, games.count > 1 ? max(108, size.height * 0.172) : size.height * 0.105)
                        .offset(x: (spread.boundary(index) + 0.045) * size.width)
                        .opacity(1 - progress)
                        .id(selected.id)
                        .transition(.opacity)

                    if games.count > 1 {
                        FoldPager(games: games, index: index) { appStore.selectedGameID = games[$0].id }
                            .padding(.leading, size.width * 0.045)
                            .padding(.bottom, size.height * 0.048)
                    }
                }
                .clipped()
                .animation(reduceMotion ? nil : .smooth(duration: 0.46), value: selected.id)
                .onChange(of: spread.range.lowerBound, initial: true) { _, first in anchor = first }
            }
            .onAppear {
                if artwork.onCacheInvalidated == nil {
                    artwork.onCacheInvalidated = { urls in
                        if let urls {
                            KartoArtworkImageCache.invalidate(urls: urls)
                        } else {
                            KartoArtworkImageCache.invalidateAll()
                        }
                    }
                }
            }
        } else {
            GameIntakeWelcome(controller: controller, appStore: appStore)
        }
    }

    private func turn(_ size: CGSize, spread: FoldSpread, games: [GameCatalogEntry]) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($drag) { event, value, _ in value = event.translation.width }
            .onEnded { event in
                guard size.width > 0, size.height > 0 else { return }
                let dx = event.translation.width
                let start = event.startLocation
                let fraction = start.x / size.width - (1 - 2 * start.y / size.height) * FoldSpread.bevel
                let touched = spread.slot(at: fraction)
                let target: Int
                if abs(dx) > size.width * 0.075 {
                    target = spread.selected + (dx < 0 ? 1 : -1)
                } else if abs(dx) < 8 && abs(event.translation.height) < 8 {
                    target = touched
                } else { return }
                if games.indices.contains(target) { appStore.selectedGameID = games[target].id }
            }
    }

    private func page(_ game: GameCatalogEntry, at i: Int, size: CGSize, spread: FoldSpread,
                      destination: FoldSpread, progress: CGFloat) -> some View {
        func boundary(_ n: Int) -> CGFloat {
            let x = spread.boundary(n)
            return size.width * (x + progress * (destination.boundary(n) - x))
        }
        let first = i == spread.range.lowerBound
        let last = i == spread.range.upperBound - 1
        let inset = FoldSpread.bevel * size.width
        let left = boundary(i) - (first ? 0 : inset)
        let right = boundary(i + 1) + (last ? 0 : inset)
        let width = right - left + 0.6
        let selected = i == spread.selected
        let weight = (selected ? 1 - progress : 0) + (i == destination.selected ? progress : 0)
        let cut = FoldCut(inset: inset, first: first, last: last)
        let url = appStore.artwork(for: game).foldURL
        let artKey = "\(url?.path ?? "none")|\(artwork.revision(for: game.id))"
        return Color.clear
            .frame(width: width, height: size.height)
            .background {
                FoldArtwork(titleID: game.id, title: game.title, url: url, focus: game.coverFocus,
                            contain: game.coverContain, bottomReserve: 0.43)
                    .frame(width: (spread.expandedWidth + (first ? 0 : FoldSpread.bevel) + (last ? 0 : FoldSpread.bevel)) * size.width,
                           height: size.height)
                    .scaleEffect(1.06 - 0.06 * weight)
                    .id(artKey)
                    .transition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.28), value: artKey)
            }
            .overlay {
                Color.black.opacity(0.2 * (1 - weight))
            }
            .overlay {
                LinearGradient(stops: [
                    .init(color: .clear, location: 0.32), .init(color: .black.opacity(0.23), location: 0.5),
                    .init(color: .black.opacity(0.74), location: 0.79), .init(color: .black.opacity(0.89), location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .overlay {
                if !selected {
                    spine(game, ordinal: i + 1, size: size)
                        .opacity(1 - weight)
                        .offset(x: (first ? -inset / 2 : last ? inset / 2 : 0) - size.width * 0.015, y: size.height * 0.17)
                }
            }
            .compositingGroup()
            .clipShape(cut)
        .overlay {
            if !first {
                Path { path in
                    path.move(to: CGPoint(x: 2 * inset, y: 0))
                    path.addLine(to: CGPoint(x: 0, y: size.height))
                }.stroke(LinearGradient(colors: [.white.opacity(0.1), .white.opacity(0.65), .white.opacity(0.08)],
                                        startPoint: .top, endPoint: .bottom), lineWidth: 0.9)
            }
        }
        .offset(x: left)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(game.title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { appStore.selectedGameID = game.id }
    }

    private func spine(_ game: GameCatalogEntry, ordinal: Int, size: CGSize) -> some View {
        let hasCJK = game.title.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3040...0x30FF).contains($0.value) }
        return VStack(spacing: 11) {
            Text(String(format: "%02d", ordinal)).font(.manrope(13, .bold).monospacedDigit()).tracking(1)
            Rectangle().fill(.white.opacity(0.6)).frame(width: 17, height: 1)
            if hasCJK {
                let length = min(8, max(4, Int(size.height / 100)))
                let label = game.title.filter { !$0.isWhitespace }
                let caption = label.count > length ? String(label.prefix(length - 1)) + "…" : label
                Text(caption.map(String.init).joined(separator: "\n"))
                    .font(.custom("Songti SC", size: min(20, size.height * 0.026)).weight(.bold))
                    .multilineTextAlignment(.center).lineSpacing(3)
            } else {
                let caption = game.title.count > 22 ? String(game.title.prefix(21)) + "…" : game.title
                Text(caption)
                    .font(.manrope(min(15, size.height * 0.02), .bold))
                    .lineLimit(1)
                    .fixedSize()
                    .rotationEffect(.degrees(-90))
                    .frame(width: 24, height: min(190, size.height * 0.28))
            }
        }
        .fixedSize()
        .shadow(color: .black.opacity(0.85), radius: 4, y: 1)
    }
}

private struct FoldPager: View {
    let games: [GameCatalogEntry]
    let index: Int
    let select: (Int) -> Void
    @Environment(\.kartoLanguage) private var kartoLanguage
    @State private var seek: FoldSeek?
    @GestureState private var dragging = false
    @State private var cancelled = false
    private let length: CGFloat = 94

    var body: some View {
        let _ = kartoLanguage
        let current = seek?.position ?? index
        HStack(spacing: 15) {
            arrow("chevron.left", L("上一款", "Previous"), by: -1)
            HStack(spacing: 10) {
                Text(String(format: "%02d", current + 1)).frame(minWidth: 28)
                Capsule().fill(.white.opacity(0.24))
                    .overlay(alignment: .leading) {
                        Capsule().fill(KartoTheme.primary)
                            .frame(width: 5 + (length - 5) * CGFloat(current) / CGFloat(max(1, games.count - 1)))
                    }
                    .frame(width: length, height: 4).frame(height: 36)
                    .contentShape(Rectangle())
                    .gesture(slide)
                    .onChange(of: dragging) { _, active in
                        if !active { seek = nil; cancelled = false }
                    }
                    .onExitCommand {
                        if dragging { seek = nil; cancelled = true }
                    }
                Text(String(format: "%02d", games.count)).foregroundStyle(.white.opacity(0.74))
            }
            .font(.manrope(14, .bold).monospacedDigit())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("切换游戏", "Switch Game"))
            .accessibilityValue(L("第 \(current + 1) 款，共 \(games.count) 款", "Game \(current + 1) of \(games.count)"))
            .accessibilityAdjustableAction { direction in
                select(min(games.count - 1, max(0, index + (direction == .increment ? 1 : -1))))
            }
            arrow("chevron.right", L("下一款", "Next"), by: 1)
            if let seek, games.indices.contains(seek.position) {
                Text((seek.fine ? L("微调 · ", "Fine · ") : "") + games[seek.position].title)
                    .font(.manrope(13, .semibold)).lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(.black.opacity(0.5), in: Capsule())
            }
        }
    }

    private var slide: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { event in
                guard !cancelled else { return }
                var next = seek ?? FoldSeek(count: games.count, position: index)
                next.move(x: event.location.x, rise: -event.translation.height, width: length)
                seek = next
            }
            .onEnded { _ in
                if let seek, !cancelled, games.indices.contains(seek.position) { select(seek.position) }
                seek = nil
            }
    }

    private func arrow(_ icon: String, _ text: String, by delta: Int) -> some View {
        Button { select((index + delta + games.count) % games.count) } label: {
            Image(systemName: icon).foldControl(40)
        }.buttonStyle(.plain).help(text).accessibilityLabel(text)
    }
}
