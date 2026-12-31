// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import AppKit
import SwiftUI

/// Host both control groups in the interactive titlebar, leaving the center free to drag.
/// AppKit retains its own traffic lights, resizing, fullscreen behavior and window shadow.
public struct UnifiedTitlebarChrome<Trailing: View>: NSViewRepresentable {
    private let leading: AnyView?
    private let trailing: Trailing
    private let trailingWidth: Binding<CGFloat>?
    private let onFullscreenChange: (@MainActor (Bool) -> Void)?

    public init(trailingWidth: Binding<CGFloat>, @ViewBuilder trailing: () -> Trailing) {
        self.trailingWidth = trailingWidth
        self.trailing = trailing()
        leading = nil
        onFullscreenChange = nil
    }

    init(
        leading: some View,
        trailing: Trailing,
        onFullscreenChange: (@MainActor (Bool) -> Void)? = nil
    ) {
        self.leading = AnyView(leading)
        self.trailing = trailing
        trailingWidth = nil
        self.onFullscreenChange = onFullscreenChange
    }

    @MainActor
    public final class Coordinator: NSObject, NSToolbarDelegate {
        private let left = NSTitlebarAccessoryViewController()
        private let right = NSTitlebarAccessoryViewController()
        private weak var attachedWindow: NSWindow?
        private var onFullscreenChange: (@MainActor (Bool) -> Void)?
        private var pendingTrailingWidth: Binding<CGFloat>?
        private var layoutSyncScheduled = false

        public override init() {
            super.init()
            left.layoutAttribute = .left
            right.layoutAttribute = .right
        }

        func attach(to window: NSWindow) {
            guard attachedWindow !== window else { return }
            detach()
            attachedWindow = window
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.isOpaque = true
            window.backgroundColor = Self.windowCanvasColor
            window.hasShadow = true
            if window.toolbar == nil {
                let toolbar = NSToolbar(identifier: "app.karto.unifiedTitlebar")
                toolbar.delegate = self
                toolbar.displayMode = .iconOnly
                toolbar.allowsUserCustomization = false
                toolbar.showsBaselineSeparator = false
                window.toolbar = toolbar
            }
            window.toolbarStyle = .unified
            window.titlebarSeparatorStyle = .none
            if left.isViewLoaded { window.addTitlebarAccessoryViewController(left) }
            window.addTitlebarAccessoryViewController(right)
            window.invalidateShadow()

            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(handleWillEnterFullScreen),
                               name: NSWindow.willEnterFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(handleDidEnterFullScreen),
                               name: NSWindow.didEnterFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(handleDidExitFullScreen),
                               name: NSWindow.didExitFullScreenNotification, object: window)
            center.addObserver(self, selector: #selector(handleDidResize),
                               name: NSWindow.didResizeNotification, object: window)
            onFullscreenChange?(window.styleMask.contains(.fullScreen))
        }

        func detach() {
            NotificationCenter.default.removeObserver(self)
            layoutSyncScheduled = false
            pendingTrailingWidth = nil
            guard let window = attachedWindow else { return }
            for (i, item) in window.titlebarAccessoryViewControllers.enumerated().reversed()
                where item === left || item === right {
                window.removeTitlebarAccessoryViewController(at: i)
            }
            attachedWindow = nil
        }

        @objc private func handleWillEnterFullScreen() {
            onFullscreenChange?(true)
        }

        @objc private func handleDidEnterFullScreen() {
            onFullscreenChange?(true)
        }

        @objc private func handleDidExitFullScreen() {
            onFullscreenChange?(false)
            attachedWindow?.invalidateShadow()
        }

        @objc private func handleDidResize() {
            guard let window = attachedWindow, !window.styleMask.contains(.fullScreen) else { return }
            window.invalidateShadow()
        }

        func update(_ chrome: UnifiedTitlebarChrome) {
            onFullscreenChange = chrome.onFullscreenChange
            pendingTrailingWidth = chrome.trailingWidth
            var needsDeferredSync = false
            if let leading = chrome.leading {
                if mount(leading.padding(.leading, 12), in: left) { needsDeferredSync = true }
            }
            if mount(chrome.trailing.padding(.trailing, 20), in: right) { needsDeferredSync = true }
            if needsDeferredSync {
                scheduleAccessorySizeSync()
            } else if let width = chrome.trailingWidth {
                let measured = right.view.frame.width
                if abs(width.wrappedValue - measured) > 1 {
                    Task { @MainActor in width.wrappedValue = measured }
                }
            }
        }

        private static var windowCanvasColor: NSColor {
            NSColor(srgbRed: 0.043, green: 0.051, blue: 0.071, alpha: 1.0)
        }

        /// Returns `true` when an already-mounted hosting view was updated and should sync its frame
        /// asynchronously outside SwiftUI's `updateNSView` AttributeGraph transaction.
        private func mount<Content: View>(_ content: Content, in controller: NSTitlebarAccessoryViewController) -> Bool {
            let body = AnyView(
                content
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(height: KartoTheme.Metrics.topBarHeight)
                    .preferredColorScheme(.dark)
            )
            if let existing = controller.viewIfLoaded as? NSHostingView<AnyView> {
                existing.rootView = body
                return true
            }
            let hosting = NSHostingView(rootView: body)
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            controller.view = hosting
            let initial = CGSize(width: ceil(hosting.fittingSize.width), height: KartoTheme.Metrics.topBarHeight)
            hosting.setFrameSize(initial)
            return false
        }

        private func scheduleAccessorySizeSync() {
            guard !layoutSyncScheduled else { return }
            layoutSyncScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.layoutSyncScheduled = false
                self.syncAccessoryFrame(for: self.left)
                self.syncAccessoryFrame(for: self.right)
                if let width = self.pendingTrailingWidth {
                    let measured = self.right.view.frame.width
                    if abs(width.wrappedValue - measured) > 1 {
                        width.wrappedValue = measured
                    }
                }
            }
        }

        private func syncAccessoryFrame(for controller: NSTitlebarAccessoryViewController) {
            guard let hosting = controller.viewIfLoaded as? NSHostingView<AnyView> else { return }
            hosting.invalidateIntrinsicContentSize()
            let target = CGSize(width: ceil(hosting.fittingSize.width), height: KartoTheme.Metrics.topBarHeight)
            if abs(hosting.frame.width - target.width) > 0.5 || abs(hosting.frame.height - target.height) > 0.5 {
                hosting.setFrameSize(target)
            }
        }

        public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [] }
        public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [] }
    }

    public final class WindowProbeView: NSView {
        var onWindowAttach: ((NSWindow) -> Void)?
        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { onWindowAttach?(window) }
        }
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> WindowProbeView {
        let probe = WindowProbeView()
        let coordinator = context.coordinator
        coordinator.update(self)
        probe.onWindowAttach = { [weak probe] window in
            Task { @MainActor in
                guard probe?.window === window else { return }
                coordinator.attach(to: window)
            }
        }
        return probe
    }

    public func updateNSView(_ view: WindowProbeView, context: Context) {
        context.coordinator.update(self)
        if let window = view.window {
            let coordinator = context.coordinator
            Task { @MainActor in
                guard view.window === window else { return }
                coordinator.attach(to: window)
            }
        }
    }

    public static func dismantleNSView(_ view: WindowProbeView, coordinator: Coordinator) {
        coordinator.detach()
    }
}
