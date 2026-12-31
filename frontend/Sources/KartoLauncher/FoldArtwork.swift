// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import AppKit
import KartoCore
import KartoModel
import SwiftUI

extension AppStore {
    /// Respects explicit user locks (`pinnedOnline` / `customLocal`) unconditionally while letting
    /// `.auto` entries prefer freshly matched online banners with local fallback.
    func artwork(for game: GameCatalogEntry) -> GameArtworkFiles {
        let cached = artworkStore.artwork(for: game.titleID)
        let personal = library.coverURL(for: game)
        switch game.effectiveCoverSelectionMode {
        case .pinnedOnline, .customLocal:
            if let personal {
                return GameArtworkFiles(coverURL: personal, bannerURL: personal)
            }
            return cached
        case .auto:
            return GameArtworkFiles(
                coverURL: cached.coverURL ?? personal,
                bannerURL: cached.bannerURL ?? personal
            )
        }
    }
}

extension NSImage {
    /// Actual pixel dimensions, immune to high-DPI metadata shrinking `NSImage.size`.
    var pixelDimensions: CGSize {
        if let rep = representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return size
    }
}

extension GameArtworkFiles {
    var foldURL: URL? { bannerURL ?? coverURL }
}

struct CoverFramingMetrics {
    static func isWideAdjustable(image: CGSize) -> Bool {
        image.width > 0 && image.height > 0 && max(image.width, image.height) > 320 && image.width >= image.height * 1.4
    }

    static func horizontalOverflow(image: CGSize, canvas: CGSize) -> CGFloat {
        guard image.width > 0, image.height > 0, canvas.width > 0, canvas.height > 0 else { return 0 }
        let scale = max(canvas.width / image.width, canvas.height / image.height)
        return max(0, image.width * scale - canvas.width)
    }

    static func canPanHorizontally(image: CGSize, canvas: CGSize, contain: Bool) -> Bool {
        !contain && isWideAdjustable(image: image) && horizontalOverflow(image: image, canvas: canvas) > 2
    }

    /// Maps a direct horizontal drag on the preview artwork into `coverFocus` (`0...1`) with 1:1 tracking.
    /// Dragging the image rightward shifts `frame.minX` toward `0` (decreasing `focus`); dragging leftward increases `focus`.
    static func adjustedFocus(
        startingAt startFocus: Double,
        dragTranslationX dx: CGFloat,
        image: CGSize,
        canvas: CGSize,
        snapThreshold: Double = 0.025
    ) -> Double {
        let span = max(horizontalOverflow(image: image, canvas: canvas), 24)
        let raw = min(1, max(0, startFocus - Double(dx) / Double(span)))
        if snapThreshold > 0, abs(raw - 0.5) <= snapThreshold {
            return 0.5
        }
        return raw
    }

    static func isCentered(_ focus: Double, tolerance: Double = 0.015) -> Bool {
        abs(focus - 0.5) <= tolerance
    }

    static func positionLabel(for focus: Double) -> String {
        if isCentered(focus) { return L("已居中", "Centered") }
        return focus < 0.5 ? L("偏左", "Left") : L("偏右", "Right")
    }
}

struct ArtworkPlacement: Equatable {
    let frame: CGRect
    let framed: Bool

    init(image: CGSize, canvas: CGSize, focus: Double, contain: Bool, bottomReserve: CGFloat) {
        guard image.width > 0, image.height > 0, canvas.width > 0, canvas.height > 0 else {
            framed = false
            frame = .zero
            return
        }
        let small = max(image.width, image.height) <= 320
        framed = contain || small || image.width < image.height * 1.4
        if framed {
            let available = CGSize(width: canvas.width * 0.88, height: canvas.height * (1 - bottomReserve))
            let fit = min(available.width / image.width, available.height * 0.82 / image.height)
            let scale = small ? min(fit, 1) : fit
            let w = image.width * scale
            let h = image.height * scale
            frame = CGRect(x: (canvas.width - w) / 2, y: (available.height - h) / 2, width: w, height: h)
        } else {
            let scale = max(canvas.width / image.width, canvas.height / image.height)
            let w = image.width * scale
            let h = image.height * scale
            frame = CGRect(x: (canvas.width - w) * focus, y: (canvas.height - h) / 2, width: w, height: h)
        }
    }
}

/// Shared by the edit preview, the shelf and the expanding page. Only widescreen images crop.
struct FoldArtwork: View {
    private let titleID: String
    private let title: String
    private let image: NSImage?
    private let focus: Double
    private let contain: Bool
    var bottomReserve: CGFloat = 0

    init(titleID: String, title: String, url: URL?, focus: Double, contain: Bool, bottomReserve: CGFloat = 0) {
        self.init(titleID: titleID, title: title, image: KartoArtworkImageCache.image(at: url),
                  focus: focus, contain: contain)
        self.bottomReserve = bottomReserve
    }

    init(titleID: String, title: String, image: NSImage?, focus: Double, contain: Bool) {
        self.titleID = titleID
        self.title = title
        self.image = image
        self.focus = focus
        self.contain = contain
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            if let image {
                let plan = ArtworkPlacement(image: image.pixelDimensions, canvas: size, focus: focus,
                                            contain: contain, bottomReserve: bottomReserve)
                let photo = Image(nsImage: image).resizable().interpolation(.high)
                ZStack(alignment: .topLeading) {
                    if plan.framed {
                        photo.scaledToFill().frame(width: size.width, height: size.height)
                            .clipped().blur(radius: min(size.width * 0.075, 36), opaque: true)
                            .overlay(.black.opacity(0.46))
                    }
                    photo.frame(width: plan.frame.width, height: plan.frame.height)
                        .clipShape(RoundedRectangle(cornerRadius: plan.framed ? min(18, size.height * 0.048) : 0))
                        .shadow(color: .black.opacity(plan.framed ? 0.38 : 0), radius: 16, y: 6)
                        .offset(x: plan.frame.minX, y: plan.frame.minY)
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .clipped()
            } else {
                monogram(size)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func monogram(_ size: CGSize) -> some View {
        let palette = KartoCoverPalette.forTitleID(titleID)
        let height = size.height * (1 - bottomReserve)
        let side = min(size.width * 0.68, height * 0.7)
        let glyph = title == titleID ? String(titleID.dropFirst(9).prefix(2)) : String(title.prefix(1))
        return LinearGradient(colors: [palette.leadingColor, palette.trailingColor],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(alignment: .top) {
                ZStack {
                    Canvas { context, canvas in
                        let rect = CGRect(origin: .zero, size: canvas)
                        context.translateBy(x: rect.midX, y: rect.midY)
                        for _ in 0..<16 {
                            let oval = CGRect(x: -side * 0.38, y: -side / 2, width: side * 0.76, height: side)
                            context.stroke(Path(ellipseIn: oval), with: .color(.white.opacity(0.42)), lineWidth: 0.7)
                            context.rotate(by: .degrees(11.25))
                        }
                    }
                    Text(glyph).font(.custom("Songti SC", size: max(1, side * 0.43)).weight(.bold))
                        .foregroundStyle(KartoTheme.primary)
                }
                .frame(width: size.width, height: height)
            }
    }
}
