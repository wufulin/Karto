// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import AppKit
import SwiftUI

/// Treat one trackpad swipe as one turn. Ignore momentum and leave vertical scrolling to the library.
struct FoldWheel {
    private var distance: CGFloat = 0
    private var turned = false
    private var lastEvent: TimeInterval = -.infinity

    mutating func step(deltaX: CGFloat, deltaY: CGFloat, timestamp: TimeInterval,
                       began: Bool, precise: Bool) -> Int? {
        if began || timestamp - lastEvent > 0.28 {
            distance = 0
            turned = false
        }
        lastEvent = timestamp
        guard !turned, abs(deltaX) > abs(deltaY) else { return nil }
        distance += deltaX
        guard abs(distance) >= (precise ? 34 : 1) else { return nil }
        turned = true
        return distance < 0 ? 1 : -1
    }
}

struct FoldScrollInput: NSViewRepresentable {
    let select: (Int) -> Void

    final class Probe: NSView {
        var select: ((Int) -> Void)?
        private var wheel = FoldWheel()
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      window.attachedSheet == nil, event.momentumPhase.isEmpty,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)),
                      !event.modifierFlags.contains(.command) else { return event }
                if let step = self.wheel.step(deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
                                              timestamp: event.timestamp, began: event.phase.contains(.began),
                                              precise: event.hasPreciseScrollingDeltas) {
                    self.select?(step)
                    return nil
                }
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.select = select }
    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.stop() }
}
