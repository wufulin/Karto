// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import SwiftUI

/// Fractional coordinates keep the fold seams aligned while the window is resized.
struct FoldSpread {
    static let spine: CGFloat = 0.1235
    static let bevel: CGFloat = 0.048
    let selected: Int
    let range: Range<Int>
    let expandedWidth: CGFloat

    init(count: Int, selected: Int, anchor: Int) {
        let shown = min(count, 4)
        let first = max(0, selected - shown + 1, min(anchor, selected, count - shown))
        self.selected = selected
        self.range = first..<(first + shown)
        self.expandedWidth = 1 - CGFloat(shown - 1) * Self.spine
    }

    func boundary(_ index: Int) -> CGFloat {
        if index <= range.lowerBound { return 0 }
        if index >= range.upperBound { return 1 }
        return CGFloat(index - range.lowerBound) * Self.spine + (index > selected ? expandedWidth - Self.spine : 0)
    }

    func slot(at fraction: CGFloat) -> Int {
        range.first { fraction < boundary($0 + 1) } ?? (range.upperBound - 1)
    }
}

/// Keep the indicator continuous even when there are more games than points in the rail.
struct FoldSeek {
    let count: Int
    var position: Int
    private var pivot: (x: CGFloat, index: Int)?

    init(count: Int, position: Int) {
        self.count = count
        self.position = position
    }

    var fine: Bool { pivot != nil }

    mutating func move(x: CGFloat, rise: CGFloat, width: CGFloat) {
        if rise >= 24 && pivot == nil { pivot = (x, position) }
        let next: Int
        if let pivot {
            next = pivot.index + Int(((x - pivot.x) / 8).rounded())
        } else {
            next = Int((x / width * CGFloat(count)).rounded(.down))
        }
        position = min(count - 1, max(0, next))
    }
}

struct FoldCut: Shape {
    let inset: CGFloat
    let first: Bool
    let last: Bool
    func path(in rect: CGRect) -> Path {
        let bevel = min(rect.width, 2 * inset)
        var path = Path()
        path.move(to: CGPoint(x: first ? 0 : bevel, y: 0))
        path.addLine(to: CGPoint(x: rect.maxX, y: 0))
        path.addLine(to: CGPoint(x: last ? rect.maxX : rect.maxX - bevel, y: rect.maxY))
        path.addLine(to: CGPoint(x: 0, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

extension View {
    func foldControl(_ size: CGFloat = 38, glass: Bool = true) -> some View {
        self.font(.system(size: size * 0.405, weight: .medium))
            .frame(width: size, height: size)
            .background(Circle().fill(glass ? Color.black.opacity(0.32) : .clear))
            .overlay(Circle().strokeBorder(.white.opacity(glass ? 0.34 : 0)))
            .contentShape(Circle())
    }
}
