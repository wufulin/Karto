import KartoCore
import KartoModel
import SwiftUI
import UniformTypeIdentifiers

/// Top-level Karto MVP Launcher view wiring Home, Export Page, Mandatory Signing Key Modal,
/// Progress Session, Shared ADB Device status, drag-and-drop, and keyboard/gamepad navigation.
public struct KartoRootView: View {
    @ObservedObject private var appStore: AppStore
    @ObservedObject private var library: LibraryStore
    @ObservedObject private var engineStatus: EngineStatusStore
    @ObservedObject private var deviceStore: AndroidDeviceStore
    @ObservedObject private var exportSession: ExportSessionStore
    @StateObject private var padNav = PadNavigationController()
    @State private var isDropTargeted = false
    @StateObject private var navigation = LibraryCursor()
    @StateObject private var intake = GameIntakeController()
    @ObservedObject private var artwork: ArtworkStore
    @State private var fullscreen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var homeFocused: Bool

    public init(store: AppStore) {
        self.appStore = store
        self.artwork = store.artworkStore
        self.library = store.library
        self.engineStatus = store.engineStatus
        self.deviceStore = store.deviceStore
        self.exportSession = store.exportSession
    }

    public var body: some View {
        GeometryReader { proxy in
            let radius = fullscreen ? 0 : KartoTheme.Radii.window
            scene(radius: radius)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .background(KartoTheme.canvas)
        }
        .ignoresSafeArea()
    }

    private var browsing: Bool { appStore.activeScreen == .home || appStore.activeScreen == .library }
    private var canImport: Bool {
        browsing && intake.canReceive && !exportSession.showSigningKeyModal
    }

    private func scene(radius: CGFloat) -> some View {
        ZStack {
            ZStack(alignment: .top) {
                if appStore.activeScreen != .home {
                    let game = browsing ? appStore.selectedGame : exportSession.activeGame ?? appStore.selectedGame
                    HomeBackdropView(titleID: game?.id, artworkStore: artwork, frosted: true,
                                     preferredURL: game.flatMap { appStore.artwork(for: $0).foldURL })
                }

                activeScreenView
                    .padding(.top, appStore.activeScreen == .home ? 0 : KartoTheme.Metrics.topBarHeight)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                    .disabled(intake.isPresented)
                    .accessibilityHidden(intake.isPresented)

                FoldTopBar(appStore: appStore, controller: intake) { isFull in
                    if fullscreen != isFull { fullscreen = isFull }
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: appStore.activeScreen)
            if intake.isPresented {
                GameIntakeOverlay(controller: intake, appStore: appStore)
                    .transition(.opacity)
                    .zIndex(40)
            }
            if exportSession.showSigningKeyModal {
                SigningKeyModalView(session: exportSession, engineStatus: engineStatus)
                    .transition(.opacity)
                    .zIndex(50)
            }

            if let toast = appStore.toastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.manrope(12.5, .bold))
                        .foregroundStyle(KartoTheme.primaryInk)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(KartoTheme.primary.opacity(0.96)))
                        .shadow(color: .black.opacity(0.5), radius: 16, y: 6)
                        .padding(.bottom, 84)
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .zIndex(60)
            }

            if isDropTargeted && canImport {
                let dropInset: CGFloat = 10
                let dropRadius = max(0, radius - dropInset)
                RoundedRectangle(cornerRadius: dropRadius, style: .continuous)
                    .strokeBorder(KartoTheme.primary, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                    .background(
                        RoundedRectangle(cornerRadius: dropRadius, style: .continuous)
                            .fill(KartoTheme.canvas.opacity(0.55))
                    )
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.system(size: 32, weight: .bold))
                                .foregroundStyle(KartoTheme.primary)
                            Text(L("松开以添加游戏或导入 prod.keys", "Drop to add games or import prod.keys"))
                                .font(.manrope(16, .heavy))
                                .foregroundStyle(KartoTheme.textPrimary)
                        }
                    }
                    .padding(dropInset)
                    .zIndex(70)
            }
        }
        .foregroundStyle(KartoTheme.textPrimary)
        .preferredColorScheme(.dark)
        .environment(\.kartoLanguage, appStore.resolvedLanguage)
        .environment(\.locale, appStore.resolvedLanguage.locale)
        .onChange(of: artwork.automaticMatching) { _, enabled in
            if enabled {
                artwork.ensureArtwork(requests: appStore.autoMatchableArtworkRequests)
                artwork.ensureTitleDBSynced()
            }
        }
        .onChange(of: artwork.preferenceError, initial: true) { _, message in
            if let message { appStore.showToast(message) }
        }
        .onChange(of: intake.isPresented) { _, up in
            if !up { homeFocused = appStore.activeScreen == .home }
        }
        .onChange(of: appStore.saveCenterSheetGameID) { _, id in
            if id == nil && !intake.isPresented { homeFocused = appStore.activeScreen == .home }
        }
        .onChange(of: appStore.freeSpaceSheetGameID) { _, id in
            if id == nil && !intake.isPresented { homeFocused = appStore.activeScreen == .home }
        }
        .onChange(of: deviceStore.showUsbGuideSheet) { _, up in
            if !up && !intake.isPresented { homeFocused = appStore.activeScreen == .home }
        }
        .onAppear {
            artwork.onCacheInvalidated = { urls in
                if let urls {
                    KartoArtworkImageCache.invalidate(urls: urls)
                } else {
                    KartoArtworkImageCache.invalidateAll()
                }
            }
            appStore.bootstrap()
            if let error = library.lastError { appStore.showToast(error) }
            padNav.start { action in
                handleNavAction(action)
            }
        }
        .onDisappear {
            padNav.stop()
            deviceStore.stopPolling()
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard canImport else { return false }
            MacDesktopHelpers.extractDroppedFileURLs(from: providers) { urls in
                guard canImport else { return }
                let keys = urls.filter { $0.lastPathComponent.lowercased() == "prod.keys" }
                if !keys.isEmpty { appStore.handleDroppedURLs(keys) }
                intake.receive(urls.filter { !keys.contains($0) }, appStore: appStore)
            }
            return true
        }
        .sheet(isPresented: $deviceStore.showUsbGuideSheet) {
            UsbDebuggingGuideSheet(
                onDismiss: { deviceStore.showUsbGuideSheet = false },
                onEnterWireless: { deviceStore.enterWirelessPairing() }
            )
            .environment(\.kartoLanguage, appStore.resolvedLanguage)
            .environment(\.locale, appStore.resolvedLanguage.locale)
        }
        .sheet(isPresented: Binding(
            get: { appStore.saveCenterSheetGameID != nil },
            set: { if !$0 { appStore.closeSaveCenter() } }
        )) {
            if let gid = appStore.saveCenterSheetGameID,
               let game = library.entries.first(where: { $0.titleID == gid }) {
                SaveCenterView(game: game, appStore: appStore)
                    .environment(\.kartoLanguage, appStore.resolvedLanguage)
                    .environment(\.locale, appStore.resolvedLanguage.locale)
            }
        }
        .sheet(isPresented: Binding(
            get: { appStore.freeSpaceSheetGameID != nil },
            set: { if !$0 { appStore.closeFreeSpace() } }
        )) {
            FreeSpaceView(
                appStore: appStore,
                gameID: appStore.freeSpaceSheetGameID == "__overview__" ? nil : appStore.freeSpaceSheetGameID,
                startsInOverview: appStore.freeSpaceStartsInOverview
            )
            .environment(\.kartoLanguage, appStore.resolvedLanguage)
            .environment(\.locale, appStore.resolvedLanguage.locale)
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "ofkOFK")) { key in
            guard key.modifiers.contains(.command), browsing, !intake.isPresented else { return .ignored }
            if key.characters.lowercased() == "o" { intake.presentAdd() }
            else { appStore.openLibrary() }
            return .handled
        }
        .onKeyPress(.escape) {
            if intake.isPresented {
                intake.cancel()
                return .handled
            }
            if appStore.activeScreen == .library {
                appStore.openHome()
                return .handled
            }
            if exportSession.showSigningKeyModal {
                exportSession.closeSigningKeyModal()
                return .handled
            }
            if exportSession.showPreflight {
                exportSession.dismissPreflight()
                return .handled
            }
            if appStore.activeScreen == .export {
                appStore.openHome()
                return .handled
            }
            return .ignored
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.19), value: intake.isPresented)
        .animation(.easeOut(duration: 0.18), value: exportSession.showSigningKeyModal)
        .animation(.easeOut(duration: 0.18), value: appStore.toastMessage)
    }

    @ViewBuilder
    private var activeScreenView: some View {
        switch appStore.activeScreen {
        case .home:
            FoldHome(appStore: appStore, controller: intake)
                .focusable().focusEffectDisabled().focused($homeFocused)
                .onAppear { homeFocused = true }
                .onKeyPress { key in homeKey(key) }
        case .library:
            FoldLibraryView(appStore: appStore, controller: intake, navigation: navigation)
        case .export:
            if let game = exportSession.activeGame ?? appStore.selectedGame {
                ExportView(game: game, appStore: appStore)
            } else {
                FoldHome(appStore: appStore, controller: intake)
            }
        case .session:
            ExportSessionView(appStore: appStore)
        }
    }

    private func homeKey(_ key: KeyPress) -> KeyPress.Result {
        guard !intake.isPresented, !key.modifiers.contains(.command), !key.modifiers.contains(.option) else { return .ignored }
        switch key.key {
        case .space, "/": appStore.openLibrary()
        case .leftArrow: appStore.selectAdjacentGame(delta: -1)
        case .rightArrow: appStore.selectAdjacentGame(delta: 1)
        case .home: appStore.selectedGameID = library.entries.first?.id
        case .end: appStore.selectedGameID = library.entries.last?.id
        case .pageUp: appStore.selectAdjacentGame(delta: -10)
        case .pageDown: appStore.selectAdjacentGame(delta: 10)
        case .return:
            if let game = appStore.selectedGame { appStore.activate(game) } else { intake.presentAdd() }
        default: return .ignored
        }
        return .handled
    }

    private func handleNavAction(_ action: PadNavigationController.Action) {
        if appStore.saveCenterSheetGameID != nil || appStore.freeSpaceSheetGameID != nil || deviceStore.showUsbGuideSheet {
            return
        }
        if intake.isPresented {
            if action == .back { intake.cancel() }
            return
        }
        switch action {
        case .left, .right:
            let delta = action == .left ? -1 : 1
            if appStore.activeScreen == .home { appStore.selectAdjacentGame(delta: delta) }
            if appStore.activeScreen == .library { navigation.move(in: library.filteredEntries, delta: delta) }
        case .confirm:
            if appStore.activeScreen == .home, let game = appStore.selectedGame {
                appStore.activate(game)
            } else if appStore.activeScreen == .library, let game = navigation.selected(in: library.filteredEntries) {
                appStore.chooseFromLibrary(game)
            }
        case .back:
            if exportSession.showSigningKeyModal {
                exportSession.closeSigningKeyModal()
            } else if appStore.activeScreen == .export || appStore.activeScreen == .library {
                appStore.openHome()
            }
        }
    }
}
