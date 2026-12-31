// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import AppKit
import KartoCore
import KartoModel
import SwiftUI

struct GameIntakeEditor: View {
    @ObservedObject var controller: GameIntakeController
    let appStore: AppStore
    @ObservedObject var artwork: ArtworkStore
    let save: () -> Void

    init(
        controller: GameIntakeController,
        appStore: AppStore,
        artwork: ArtworkStore? = nil,
        save: @escaping () -> Void
    ) {
        self.controller = controller
        self.appStore = appStore
        self.artwork = artwork ?? appStore.artworkStore
        self.save = save
    }

    var body: some View {
        HStack(alignment: .top, spacing: 23) {
            if controller.rows.count > 1 {
                queue
                Divider()
            }
            if controller.rows.indices.contains(controller.cursor) {
                let row = controller.rows[controller.cursor]
                DraftFields(
                    row: row,
                    appStore: appStore,
                    artwork: artwork,
                    controller: controller,
                    width: controller.rows.count > 1 ? 248 : 318,
                    save: save
                )
                .id("\(row.id)|\(artwork.revision(for: row.id))")
            }
        }
        .frame(height: editorHeight)
        .onChange(of: artwork.automaticMatching) { _, enabled in
            if enabled {
                let autoRequests = controller.rows
                    .filter { $0.draft.coverSelectionMode == .auto }
                    .map { ($0.id, $0.draft.artworkLookupTitleIDs) }
                if !autoRequests.isEmpty {
                    artwork.ensureArtwork(requests: autoRequests)
                }
            }
        }
    }

    private var editorHeight: CGFloat {
        let hasConflict = controller.rows.contains { $0.draft.identityConflictDetail != nil }
        let hasFeedback = controller.rows.contains { $0.rematchFeedback != nil }
        let hasTitleSuggestion = controller.rows.contains { row in
            guard let official = row.draft.suggestedOfficialTitle, !official.isEmpty else { return false }
            return official.caseInsensitiveCompare(row.draft.title.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame
        }
        var height: CGFloat = 304
        if hasConflict { height += 30 }
        else if hasFeedback { height += 18 }
        if hasTitleSuggestion { height += 24 }
        return min(height, 356)
    }

    private var queue: some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(Array(controller.rows.enumerated()), id: \.element.id) { offset, row in
                    DraftTile(row: row, artwork: artwork, active: controller.cursor == offset) {
                        controller.cursor = offset
                    }
                }
            }
            .padding(.trailing, 5)
        }
        .frame(width: 194)
    }
}

private extension GameIntakeRow {
    /// Prefer a game's own artwork over a cached thumbnail when no banner is available.
    func matchedImage(_ artwork: ArtworkStore) -> NSImage? {
        let _ = artwork.revision(for: id)
        let files = artwork.artwork(for: id)
        return KartoArtworkImageCache.image(at: files.bannerURL ?? (localImage == nil ? files.coverURL : nil))
    }

    var displayTitle: String {
        draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L("未命名", "Untitled") : draft.title
    }
}

private struct DraftTile: View {
    @Bindable var row: GameIntakeRow
    @ObservedObject var artwork: ArtworkStore
    let active: Bool
    let inspect: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Toggle(L("添加 \(row.displayTitle)", "Include \(row.displayTitle)"), isOn: $row.selected)
                .labelsHidden().toggleStyle(.checkbox).tint(.mint)
            Button(action: inspect) {
                HStack(spacing: 10) {
                    FoldArtwork(
                        titleID: row.id, title: row.displayTitle, image: row.image(matched: row.matchedImage(artwork)),
                        focus: row.draft.coverFocus, contain: row.draft.coverContain
                    )
                    .frame(width: 41, height: 41)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Text(row.displayTitle)
                        .font(.manrope(14, .semibold)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .opacity(row.selected ? 1 : 0.55)
                .contentShape(Rectangle())
            }
            .help(row.displayTitle)
        }
        .padding(7)
        .background {
            if active {
                let shape = RoundedRectangle(cornerRadius: 10)
                shape.fill(KartoTheme.surfaceSelected).overlay(shape.strokeBorder(.white.opacity(0.18)))
            }
        }
    }
}

private struct DraftFields: View {
    @Bindable var row: GameIntakeRow
    let appStore: AppStore
    @ObservedObject var artwork: ArtworkStore
    @ObservedObject var controller: GameIntakeController
    let width: CGFloat
    let save: () -> Void

    var body: some View {
        let matched = row.matchedImage(artwork)
        let image = row.image(matched: matched)
        let previewSize = CGSize(width: width, height: 228)
        let isWideImage = image.map { CoverFramingMetrics.isWideAdjustable(image: $0.pixelDimensions) } ?? false
        let canPanPreview = image.map {
            CoverFramingMetrics.canPanHorizontally(
                image: $0.pixelDimensions,
                canvas: previewSize,
                contain: row.draft.coverContain
            )
        } ?? false
        HStack(alignment: .top, spacing: 26) {
            VStack(spacing: 12) {
                CoverFramingPreview(
                    titleID: row.id,
                    title: row.displayTitle,
                    image: image,
                    focus: $row.draft.coverFocus,
                    contain: row.draft.coverContain,
                    size: previewSize,
                    canPan: canPanPreview
                )
                Button(controller.pickingCover ? L("正在读取…", "Loading…") : L("从本地选择", "Choose Local…"), systemImage: "photo", action: pickCover)
                    .buttonStyle(KartoSecondaryButtonStyle(size: .small))
            }
            .disabled(controller.pickingCover)

            VStack(alignment: .leading, spacing: 10) {
                Text(L("游戏名称", "Game Title")).font(.manrope(15, .bold))
                TextField(L("输入游戏名称", "Enter game title"), text: $row.draft.title)
                    .font(.manrope(18, .bold))
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 15)
                    .frame(height: 46)
                    .background {
                        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                        shape.fill(.black.opacity(0.34))
                            .overlay(shape.strokeBorder(.white.opacity(0.22)))
                    }
                    .onSubmit(save)
                if let official = adoptableOfficialTitle {
                    Button {
                        row.draft.title = official
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.mint)
                            Text(L("采用官方名称：\(official)", "Use official title: \(official)"))
                                .font(.manrope(12, .semibold))
                                .foregroundStyle(KartoTheme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white.opacity(0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(.white.opacity(0.14), lineWidth: 1))
                    }
                    .help(L("点击采用官方中文/本地化名称「\(official)」", "Apply official localized title \"\(official)\""))
                }
                source
                if let conflict = row.draft.identityConflictDetail {
                    Label(
                        L("文件名与文件内游戏不一致，已按文件内实际游戏识别", "Filename differs from embedded title; using embedded game metadata"),
                        systemImage: "exclamationmark.triangle.fill"
                    )
                        .font(.manrope(12.5, .semibold))
                        .foregroundStyle(KartoTheme.stateWarn)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(conflict)
                }

                coverHeaderAndStatus(matched: matched)
                    .padding(.top, row.draft.identityConflictDetail == nil ? 8 : 3)

                coverActionsRow

                if let feedback = row.rematchFeedback {
                    Label(
                        feedback,
                        systemImage: row.rematchFeedbackIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill"
                    )
                    .font(.manrope(12, .semibold))
                    .foregroundStyle(row.rematchFeedbackIsError ? KartoTheme.stateWarn : .mint)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(feedback)
                }

                if isWideImage {
                    framingModeRow(canPan: canPanPreview)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
        }
    }

    @ViewBuilder private var source: some View {
        let paths = row.draft.sourcePaths
        if let path = paths.first {
            HStack(spacing: 7) {
                Image(systemName: "doc")
                Text(URL(fileURLWithPath: path).lastPathComponent)
                    .lineLimit(1).truncationMode(.middle)
                if paths.count > 1 { Text(L("等 \(paths.count) 项", "+ \(paths.count - 1) more")).fixedSize() }
                if row.draft.isExisting && !controller.editing {
                    Text(L("合并到已有游戏", "Merge into existing")).fixedSize().foregroundStyle(.mint)
                } else if row.draft.identityConfidence == .inferredFromFilename && !controller.editing && row.draft.requiresProdKeys {
                    Text(L("按文件名识别", "From Filename"))
                        .font(.manrope(11.5, .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.08), in: Capsule())
                        .fixedSize()
                        .help(L("导入 prod.keys 后可在入库时校验游戏包内真实信息", "Import prod.keys to verify embedded package metadata on import"))
                }
            }
            .font(.manrope(13, .medium))
            .foregroundStyle(KartoTheme.textSecondary)
            .help(paths.joined(separator: "\n"))
        }
    }

    private func coverHeaderAndStatus(matched: NSImage?) -> some View {
        let status = coverStatusInfo(matched: matched)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(L("游戏封面", "Game Cover")).font(.manrope(15, .bold))
                Spacer(minLength: 4)
                if row.draft.coverSelectionMode.isUserLocked {
                    Button(L("恢复自动", "Auto")) {
                        controller.restoreAutomaticCover(appStore: appStore)
                    }
                    .font(.manrope(12.5, .semibold))
                    .foregroundStyle(KartoTheme.textSecondary)
                    .underline()
                    .help(L("取消当前封面锁定，恢复自动匹配高清封面", "Unlock cover and restore automatic HD artwork matching"))
                }
            }
            HStack(spacing: 7) {
                Image(systemName: status.icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(status.accent)
                Text(status.text)
                    .font(.manrope(13, .semibold))
                    .foregroundStyle(KartoTheme.textSecondary)
                    .lineLimit(1)
                if row.isRematching || (row.draft.coverSelectionMode == .auto && matched == nil && artwork.isMatching(row.id)) {
                    ProgressView().controlSize(.mini)
                }
            }
            .frame(height: 20)
        }
    }

    private var coverActionsRow: some View {
        HStack(spacing: 9) {
            Button {
                controller.rematchCurrentCover(appStore: appStore)
            } label: {
                Label(row.isRematching ? L("匹配中…", "Matching…") : L("重新匹配", "Re-match"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(KartoSecondaryButtonStyle(size: .small))
            .disabled(controller.pickingCover || row.isRematching)
            .help(L("忽略退避立即重新拉取该游戏的高清封面", "Fetch official HD cover immediately"))

            Button {
                controller.openCandidatePicker(appStore: appStore)
            } label: {
                Label(L("选择其他封面", "Other Covers…"), systemImage: "square.grid.2x2")
            }
            .buttonStyle(KartoSecondaryButtonStyle(size: .small))
            .disabled(controller.pickingCover)
            .help(L("查看港版、日版、美版、欧版或游戏自带图标等可用封面", "Browse HK, JP, US, EU official editions or embedded game icons"))
        }
    }

    private func coverStatusInfo(matched: NSImage?) -> (text: String, icon: String, accent: Color) {
        switch row.draft.coverSelectionMode {
        case .pinnedOnline:
            let label = row.draft.pinnedCoverSource?.localizedLabel ?? L("在线版本", "Online Edition")
            return (L("已锁定 · \(label)", "Pinned · \(label)"), "lock.fill", KartoTheme.primary)
        case .customLocal:
            let label = row.draft.pinnedCoverSource?.localizedLabel ?? L("本地图片", "Local Image")
            return (L("已锁定 · \(label)", "Pinned · \(label)"), "lock.fill", KartoTheme.primary)
        case .auto:
            if row.stagedRematchImage != nil {
                let label = row.draft.stagedRematch?.metadata.banner?.humanLabel
                    ?? row.draft.stagedRematch?.metadata.cover?.humanLabel
                return (label.map { L("自动匹配 · \($0)", "Auto · \($0)") } ?? L("自动匹配 · 高清封面", "Auto · HD Cover"), "checkmark.circle.fill", .mint)
            }
            if matched != nil {
                let files = artwork.artwork(for: row.id)
                if files.bannerURL == nil,
                   let coverName = files.coverURL?.lastPathComponent,
                   coverName.hasSuffix("-embedded.jpg") {
                    return (L("游戏自带图标（自动模式）", "Embedded Icon (Auto)"), "checkmark.circle.fill", .mint)
                }
                let meta = artwork.metadata(for: row.id)
                let label = meta?.banner?.humanLabel ?? meta?.cover?.humanLabel
                return (label.map { L("自动匹配 · \($0)", "Auto · \($0)") } ?? L("自动匹配 · 高清封面", "Auto · HD Cover"), "checkmark.circle.fill", .mint)
            }
            if row.isRematching || artwork.isMatching(row.id) {
                return (L("正在匹配高清封面…", "Matching HD cover…"), "sparkles", .mint)
            }
            if row.localImage != nil {
                return (L("游戏自带图标（自动模式）", "Embedded Icon (Auto)"), "checkmark.circle.fill", .mint)
            }
            return (L("自动字版", "Generated Monogram"), "sparkles", KartoTheme.textTertiary)
        }
    }

    private func framingModeRow(canPan: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                framingModeSegment(L("铺满画面", "Fill"), active: !row.draft.coverContain) {
                    row.draft.coverContain = false
                }
                framingModeSegment(L("显示全图", "Fit"), active: row.draft.coverContain) {
                    row.draft.coverContain = true
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.black.opacity(0.28)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 1))

            if !row.draft.coverContain && !CoverFramingMetrics.isCentered(row.draft.coverFocus) {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        row.draft.coverFocus = 0.5
                    }
                } label: {
                    Label(L("恢复居中", "Center"), systemImage: "arrow.counterclockwise")
                        .font(.manrope(12, .semibold))
                        .foregroundStyle(KartoTheme.primary)
                        .lineLimit(1)
                        .fixedSize()
                }
                .help(L("将封面取景恢复到正中（也可直接双击左侧预览图）", "Reset cover framing to center (or double-click the preview)"))
            } else if !row.draft.coverContain && canPan {
                Text(L("拖动左图可微调", "Drag preview to frame"))
                    .font(.manrope(12, .medium))
                    .foregroundStyle(KartoTheme.textTertiary)
                    .lineLimit(1)
            } else if row.draft.coverContain {
                Text(L("完整显示，不裁切", "Full artwork, no crop"))
                    .font(.manrope(12, .medium))
                    .foregroundStyle(KartoTheme.textTertiary)
                    .lineLimit(1)
            }
        }
        .frame(height: 28)
    }

    private func framingModeSegment(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.manrope(12, active ? .bold : .semibold))
                .foregroundStyle(active ? KartoTheme.primary : KartoTheme.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(active ? KartoTheme.surfaceSelected : .clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(active ? .white.opacity(0.18) : .clear, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var adoptableOfficialTitle: String? {
        guard let official = row.draft.suggestedOfficialTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !official.isEmpty else { return nil }
        let current = row.draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return official.caseInsensitiveCompare(current) == .orderedSame ? nil : official
    }

    private func pickCover() {
        if let url = MacDesktopHelpers.pickGameCover() {
            controller.replaceCover(from: url)
        }
    }
}

private struct CoverFramingPreview: View {
    let titleID: String
    let title: String
    let image: NSImage?
    @Binding var focus: Double
    let contain: Bool
    let size: CGSize
    let canPan: Bool

    @State private var dragStartFocus: Double?
    @State private var hovering = false

    private var isDragging: Bool { dragStartFocus != nil }
    private var isCentered: Bool { CoverFramingMetrics.isCentered(focus) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        ZStack(alignment: .bottom) {
            FoldArtwork(titleID: titleID, title: title, image: image, focus: focus, contain: contain)
                .frame(width: size.width, height: size.height)

            if canPan {
                if isDragging {
                    draggingIndicator
                        .padding(.bottom, 10)
                        .transition(.opacity)
                } else {
                    hintPill
                        .padding(.bottom, 10)
                        .transition(.opacity)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                isDragging
                    ? KartoTheme.primary.opacity(0.75)
                    : (canPan && hovering ? .white.opacity(0.34) : .white.opacity(0.15)),
                lineWidth: isDragging ? 1.5 : 1
            )
        )
        .overlay {
            if canPan {
                CoverPanCursorOverlay(mode: isDragging ? .closedHand : .openHand)
            }
        }
        .contentShape(shape)
        .onHover { hovering = $0 }
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    guard canPan, let dims = image?.pixelDimensions else { return }
                    let start = dragStartFocus ?? focus
                    if dragStartFocus == nil { dragStartFocus = start }
                    focus = CoverFramingMetrics.adjustedFocus(
                        startingAt: start,
                        dragTranslationX: value.translation.width,
                        image: dims,
                        canvas: size
                    )
                }
                .onEnded { _ in
                    dragStartFocus = nil
                }
        )
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                guard canPan else { return }
                withAnimation(.easeOut(duration: 0.16)) {
                    focus = 0.5
                }
            }
        )
        .onChange(of: canPan) { _, enabled in
            if !enabled { dragStartFocus = nil }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(canPan ? L("封面取景预览", "Cover Framing Preview") : L("封面预览", "Cover Preview"))
        .accessibilityValue(canPan ? CoverFramingMetrics.positionLabel(for: focus) : (contain ? L("显示全图", "Fit") : L("自适应", "Auto")))
        .accessibilityHint(canPan ? L("左右拖动调整取景位置，双击恢复居中", "Drag left or right to frame; double-click to center") : "")
        .accessibilityAdjustableAction { direction in
            guard canPan else { return }
            switch direction {
            case .increment: focus = min(1, focus + 0.1)
            case .decrement: focus = max(0, focus - 0.1)
            @unknown default: break
            }
        }
    }

    private var hintPill: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.left.and.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(hovering ? KartoTheme.primary : .white.opacity(0.85))
            Text((hovering || !isCentered) ? L("拖动调取景 · 双击居中", "Drag to frame · Double-click to center") : L("左右拖动调取景", "Drag to frame"))
                .font(.manrope(11, .semibold))
                .foregroundStyle(.white.opacity(hovering ? 0.96 : 0.86))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4.5)
        .background(Capsule().fill(.black.opacity(hovering ? 0.72 : 0.54)))
        .overlay(Capsule().strokeBorder(.white.opacity(hovering ? 0.28 : 0.16), lineWidth: 1))
        .allowsHitTesting(false)
    }

    private var draggingIndicator: some View {
        let trackWidth: CGFloat = 84
        let thumbWidth: CGFloat = 24
        let thumbOffset = (trackWidth - thumbWidth) * CGFloat(focus)
        return HStack(spacing: 8) {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.22))
                    .frame(width: trackWidth, height: 4)
                Circle()
                    .fill(.white.opacity(0.65))
                    .frame(width: 4, height: 4)
                    .offset(x: (trackWidth - 4) / 2)
                Capsule()
                    .fill(isCentered ? KartoTheme.primary : .white)
                    .frame(width: thumbWidth, height: 5)
                    .offset(x: thumbOffset)
            }
            Text(CoverFramingMetrics.positionLabel(for: focus))
                .font(.manrope(11, .bold))
                .foregroundStyle(isCentered ? KartoTheme.primary : .white)
                .fixedSize()
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(Capsule().fill(.black.opacity(0.76)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 1))
        .allowsHitTesting(false)
    }
}

private struct CoverPanCursorOverlay: NSViewRepresentable {
    enum Mode: Equatable {
        case openHand
        case closedHand

        var cursor: NSCursor {
            switch self {
            case .openHand: return .openHand
            case .closedHand: return .closedHand
            }
        }
    }

    let mode: Mode

    final class CursorView: NSView {
        var mode: Mode = .openHand

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func resetCursorRects() {
            super.resetCursorRects()
            addCursorRect(bounds, cursor: mode.cursor)
        }
    }

    func makeNSView(context: Context) -> CursorView {
        let view = CursorView()
        view.mode = mode
        return view
    }

    func updateNSView(_ nsView: CursorView, context: Context) {
        guard nsView.mode != mode else { return }
        nsView.mode = mode
        DispatchQueue.main.async {
            nsView.window?.invalidateCursorRects(for: nsView)
        }
    }
}
