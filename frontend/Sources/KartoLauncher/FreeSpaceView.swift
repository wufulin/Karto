// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Karto Contributors

import KartoCore
import KartoModel
import SwiftUI

/// Karto storage visualization & safe cleanup sheet (`P2.2`).
///
/// Reclaimable build artifacts, seeds, exports, and artwork caches can be selectively freed,
/// while save data, signing keys, and original game sources remain unconditionally locked
/// with no selection checkboxes.
public struct FreeSpaceView: View {
    public let initialGameID: String?
    public let startsInOverview: Bool
    @ObservedObject private var appStore: AppStore
    @ObservedObject private var storage: StorageStore
    @ObservedObject private var deviceStore: AndroidDeviceStore
    @State private var overviewMode: Bool
    @State private var confirmDeleteAlert = false

    public init(appStore: AppStore, gameID: String? = nil, startsInOverview: Bool = false) {
        self.appStore = appStore
        self.storage = appStore.storageStore
        self.deviceStore = appStore.deviceStore
        self.initialGameID = gameID
        self.startsInOverview = startsInOverview
        self._overviewMode = State(initialValue: startsInOverview || gameID == nil)
    }

    public var body: some View {
        VStack(spacing: 0) {
            sheetHeader
                .padding(.horizontal, 24)
                .padding(.vertical, 18)

            Divider().overlay(KartoTheme.border)

            if let freed = storage.lastFreedBytes {
                statusBanner(
                    icon: "checkmark.circle.fill",
                    text: L("已安全释放 \(KartoFormat.bytes(freed)) 磁盘空间，游戏存档与签名密钥完好未动", "Safely freed \(KartoFormat.bytes(freed)); saves and signing keys remain untouched"),
                    accent: KartoTheme.stateOk
                )
                .padding(.horizontal, 24)
                .padding(.top, 14)
            } else if let err = storage.lastError {
                statusBanner(
                    icon: "exclamationmark.triangle.fill",
                    text: err,
                    accent: KartoTheme.stateError
                )
                .padding(.horizontal, 24)
                .padding(.top, 14)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if overviewMode {
                        overviewContent
                    } else {
                        perGameContent
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            }

            Divider().overlay(KartoTheme.border)

            sheetFooter
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
        }
        .frame(minWidth: 660, idealWidth: 700, minHeight: 620, idealHeight: 680)
        .background(KartoTheme.surfaceModal)
        .foregroundStyle(KartoTheme.textPrimary)
        .preferredColorScheme(.dark)
        .onAppear {
            if overviewMode {
                if storage.overview == nil {
                    storage.loadOverview()
                }
            } else if let gid = initialGameID ?? storage.activeGameID ?? appStore.selectedGame?.titleID {
                if storage.gameSurvey?.titleID != gid {
                    storage.loadGameSurvey(for: gid)
                }
            } else {
                overviewMode = true
                if storage.overview == nil {
                    storage.loadOverview()
                }
            }
        }
        .alert(L("确认清理所选重建缓存与产物？", "Clean selected rebuildable caches and exports?"), isPresented: $confirmDeleteAlert) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("永久清理", "Delete Permanently"), role: .destructive) {
                _ = storage.freeSelectedParts(isExportBusy: appStore.exportSession.phase == .running)
            }
        } message: {
            Text(L(
                "将释放约 \(KartoFormat.bytes(storage.selectedTotalBytes))。所有游戏存档、签名密钥和原始游戏文件均已加锁，绝不会被删除。",
                "About \(KartoFormat.bytes(storage.selectedTotalBytes)) will be freed. All saves, signing keys, and original game files are locked and never deleted."
            ))
        }
    }

    // MARK: - Header & Mode Switcher

    private var sheetHeader: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(overviewMode ? L("存储空间总览", "Storage Overview") : L("清理游戏空间", "Free Game Space"))
                    .font(.manrope(19, .heavy))
                    .foregroundStyle(KartoTheme.textPrimary)
                Text(overviewMode
                     ? L("基于真实磁盘占用的空间分布，存档与密钥始终锁定保护", "Actual on-disk usage breakdown — saves and keys are always locked")
                     : (storage.gameSurvey?.gameTitle ?? L("选择可重建产物释放磁盘空间", "Select rebuildable items to reclaim disk space")))
                    .font(.manrope(12.5, .medium))
                    .foregroundStyle(KartoTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            HStack(spacing: 2) {
                modeTab(L("单款游戏", "This Game"), active: !overviewMode, disabled: activeGameCandidate == nil) {
                    if let gid = activeGameCandidate {
                        overviewMode = false
                        storage.loadGameSurvey(for: gid)
                    }
                }
                modeTab(L("全部总览", "All Storage"), active: overviewMode, disabled: false) {
                    overviewMode = true
                    storage.loadOverview()
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.06)))
        }
    }

    private var activeGameCandidate: String? {
        storage.activeGameID ?? initialGameID ?? appStore.selectedGame?.titleID
    }

    private func modeTab(_ title: String, active: Bool, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.manrope(12, .bold))
                .foregroundStyle(active ? KartoTheme.textPrimary : KartoTheme.textSecondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(active ? KartoTheme.surfaceSelected : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1.0)
    }

    private func statusBanner(icon: String, text: String, accent: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(accent)
            Text(text)
                .font(.manrope(12.5, .semibold))
                .foregroundStyle(KartoTheme.textPrimary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(accent.opacity(0.11)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(accent.opacity(0.35), lineWidth: 1))
    }

    // MARK: - Per-Game Cleanup View

    @ViewBuilder
    private var perGameContent: some View {
        if let survey = storage.gameSurvey {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("可清理重建项", "Reclaimable Items"))
                        .font(.manrope(13.5, .heavy))
                        .foregroundStyle(KartoTheme.textPrimary)
                    Text(L(
                        "共 \(KartoFormat.bytes(survey.totalDeletableBytes)) 可安全释放 · TitleID \(survey.titleID)",
                        "\(KartoFormat.bytes(survey.totalDeletableBytes)) safely reclaimable · TitleID \(survey.titleID)"
                    ))
                        .font(.manrope(12, .medium).monospacedDigit())
                        .foregroundStyle(KartoTheme.textTertiary)
                }

                Spacer()

                let nonEmptyIDs = Set(survey.deletableParts.filter { $0.bytes > 0 }.map(\.id))
                if !nonEmptyIDs.isEmpty {
                    let allSelected = nonEmptyIDs.isSubset(of: storage.selectedParts)
                    Button(allSelected ? L("取消全选", "Deselect All") : L("全选可清理项", "Select All")) {
                        storage.selectedParts = allSelected ? [] : nonEmptyIDs
                    }
                    .buttonStyle(KartoSecondaryButtonStyle(size: .small))
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(survey.deletableParts.enumerated()), id: \.element.id) { index, part in
                    deletableRow(part: part)
                    if index < survey.deletableParts.count - 1 {
                        Divider().overlay(KartoTheme.border)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(KartoTheme.surface))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(KartoTheme.border, lineWidth: 1))

            HStack(spacing: 6) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(KartoTheme.stateOk)
                Text(L("已加锁 · 受保护数据（绝不在此删除）", "Locked · Protected Data (Never Deleted)"))
                    .font(.manrope(13.5, .heavy))
                    .foregroundStyle(KartoTheme.textPrimary)
            }
            .padding(.top, 4)

            VStack(spacing: 0) {
                ForEach(Array(survey.protectedItems.enumerated()), id: \.element.id) { index, item in
                    protectedRow(item: item, titleID: survey.titleID)
                    if index < survey.protectedItems.count - 1 {
                        Divider().overlay(KartoTheme.border)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(KartoTheme.stateOk.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(KartoTheme.stateOk.opacity(0.24), lineWidth: 1))
        } else {
            VStack(spacing: 10) {
                Text(L("当前未选中游戏", "No Game Selected"))
                    .font(.manrope(14, .bold))
                    .foregroundStyle(KartoTheme.textSecondary)
                Button(L("查看全部存储总览", "View Storage Overview")) {
                    overviewMode = true
                    storage.loadOverview()
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .small))
            }
            .frame(maxWidth: .infinity, minHeight: 200)
        }
    }

    private func deletableRow(part: StorageDeletablePart) -> some View {
        let isSelected = storage.selectedParts.contains(part.id)
        let isEmpty = part.bytes == 0

        return Button {
            guard !isEmpty else { return }
            storage.toggleSelection(part.id)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(
                        isEmpty
                            ? KartoTheme.textTertiary.opacity(0.35)
                            : (isSelected ? KartoTheme.primary : KartoTheme.textTertiary)
                    )
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(part.title)
                        .font(.manrope(13, .bold))
                        .foregroundStyle(isEmpty ? KartoTheme.textTertiary : KartoTheme.textPrimary)
                    Text(part.rebuildNote)
                        .font(.manrope(11.5, .regular))
                        .foregroundStyle(KartoTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 12)

                Text(KartoFormat.bytes(part.bytes))
                    .font(.manrope(12.5, .bold).monospacedDigit())
                    .foregroundStyle(isEmpty ? KartoTheme.textTertiary : KartoTheme.textPrimary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(isSelected ? KartoTheme.surfaceSelected.opacity(0.6) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isEmpty)
    }

    /// Locked read-only row — intentionally renders a lock emblem and NO checkbox.
    private func protectedRow(item: StorageProtectedItem, titleID: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(KartoTheme.stateOk)
                .frame(width: 18)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.manrope(13, .bold))
                        .foregroundStyle(KartoTheme.textPrimary)
                    Text(L("已加锁 · 不可删除", "Locked"))
                        .font(.manrope(10.5, .heavy))
                        .foregroundStyle(KartoTheme.stateOk)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(KartoTheme.stateOk.opacity(0.14)))
                }
                Text(item.detail)
                    .font(.manrope(11.5, .regular))
                    .foregroundStyle(KartoTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if item.kind == .saves,
                   let game = appStore.library.entries.first(where: { $0.titleID == titleID }) {
                    Button(L("前往存档中心管理备份…", "Manage Backups in Save Center…")) {
                        appStore.closeFreeSpace()
                        appStore.openSaveCenter(for: game)
                    }
                    .buttonStyle(.plain)
                    .font(.manrope(11.5, .bold))
                    .foregroundStyle(KartoTheme.platformMac)
                    .padding(.top, 2)
                }
            }

            Spacer(minLength: 12)

            Text(KartoFormat.bytes(item.bytes))
                .font(.manrope(12.5, .bold).monospacedDigit())
                .foregroundStyle(KartoTheme.textSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    // MARK: - Global Storage Overview

    @ViewBuilder
    private var overviewContent: some View {
        if let report = storage.overview {
            macVolumeCard(report: report)

            if let phone = deviceStore.activeDevice {
                connectedPhoneSpaceCard(phone: phone)
            }

            Text(L("Karto 共享目录占用", "Shared Karto Directories"))
                .font(.manrope(13.5, .heavy))
                .foregroundStyle(KartoTheme.textPrimary)
                .padding(.top, 2)

            VStack(spacing: 0) {
                ForEach(Array(report.sharedParts.enumerated()), id: \.element.id) { idx, part in
                    HStack(spacing: 10) {
                        Image(systemName: part.isLocked ? "lock.fill" : "folder.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(part.isLocked ? KartoTheme.stateOk : KartoTheme.textTertiary)
                            .frame(width: 18)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 7) {
                                Text(part.title)
                                    .font(.manrope(12.5, .bold))
                                    .foregroundStyle(KartoTheme.textPrimary)
                                if part.isLocked {
                                    Text(L("已加锁", "Locked"))
                                        .font(.manrope(10, .heavy))
                                        .foregroundStyle(KartoTheme.stateOk)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(KartoTheme.stateOk.opacity(0.14)))
                                }
                            }
                            Text(part.detail)
                                .font(.manrope(11.5, .regular))
                                .foregroundStyle(KartoTheme.textSecondary)
                        }

                        Spacer()

                        Text(KartoFormat.bytes(part.bytes))
                            .font(.manrope(12.5, .bold).monospacedDigit())
                            .foregroundStyle(KartoTheme.textPrimary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if idx < report.sharedParts.count - 1 {
                        Divider().overlay(KartoTheme.border)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(KartoTheme.surface))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(KartoTheme.border, lineWidth: 1))

            if !report.gameRows.isEmpty {
                Text(L("按游戏统计（点击进入单款清理）", "Per-Game Usage"))
                    .font(.manrope(13.5, .heavy))
                    .foregroundStyle(KartoTheme.textPrimary)
                    .padding(.top, 2)

                VStack(spacing: 0) {
                    ForEach(Array(report.gameRows.enumerated()), id: \.element.id) { idx, row in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.gameTitle)
                                    .font(.manrope(13, .bold))
                                    .foregroundStyle(KartoTheme.textPrimary)
                                    .lineLimit(1)
                                HStack(spacing: 8) {
                                    miniMetric("Mac", row.macAppBytes, KartoTheme.platformMac)
                                    miniMetric("Android", row.androidExportBytes, KartoTheme.platformAndroid)
                                    miniMetric(L("缓存/种子", "Cache/Seeds"), row.cacheAndSeedBytes, KartoTheme.textSecondary)
                                    miniMetric(L("存档(锁)", "Saves (Locked)"), row.savesBytes, KartoTheme.stateOk)
                                }
                            }

                            Spacer(minLength: 8)

                            Text(KartoFormat.bytes(row.managedKartoBytes))
                                .font(.manrope(12.5, .bold).monospacedDigit())
                                .foregroundStyle(KartoTheme.textPrimary)

                            Button(L("清理…", "Clean…")) {
                                overviewMode = false
                                storage.loadGameSurvey(for: row.titleID)
                            }
                            .buttonStyle(KartoSecondaryButtonStyle(size: .small))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)

                        if idx < report.gameRows.count - 1 {
                            Divider().overlay(KartoTheme.border)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(KartoTheme.surface))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(KartoTheme.border, lineWidth: 1))
            }
        } else {
            ProgressView(L("正在统计真实磁盘占用…", "Measuring actual disk usage…"))
                .frame(maxWidth: .infinity, minHeight: 160)
        }
    }

    private func macVolumeCard(report: StorageOverviewReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Karto 本机托管总占用", "Total Karto Managed Storage"))
                        .font(.manrope(12, .semibold))
                        .foregroundStyle(KartoTheme.textTertiary)
                    Text(KartoFormat.bytes(report.kartoTotalBytes))
                        .font(.manrope(24, .heavy).monospacedDigit())
                        .foregroundStyle(KartoTheme.textPrimary)
                }

                Spacer()

                if let avail = report.volumeAvailableBytes {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(L("Mac 卷剩余空间", "Mac Free Space"))
                            .font(.manrope(12, .semibold))
                            .foregroundStyle(KartoTheme.textTertiary)
                        Text(KartoFormat.bytes(avail))
                            .font(.manrope(17, .heavy).monospacedDigit())
                            .foregroundStyle(KartoTheme.platformMac)
                    }
                }
            }

            if let avail = report.volumeAvailableBytes, let total = report.volumeTotalBytes, total > 0 {
                let usedFraction = min(max(Double(total - min(avail, total)) / Double(total), 0), 1)
                KartoProgressBar(value: usedFraction, height: 6)
            }

            HStack {
                Text(KartoFormat.abbreviatedPath(report.dataRootPath))
                    .font(.castMono(11.5, .regular))
                    .foregroundStyle(KartoTheme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button(L("在访达中打开", "Open in Finder")) {
                    MacDesktopHelpers.revealInFinder(URL(fileURLWithPath: report.dataRootPath))
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .small))
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(KartoTheme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(KartoTheme.border, lineWidth: 1))
    }

    private func connectedPhoneSpaceCard(phone: AndroidDeviceInfo) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "iphone.gen3")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(KartoTheme.platformAndroid)

            VStack(alignment: .leading, spacing: 2) {
                Text(L("已连接 Android 设备：\(phone.displayName)", "Connected Android: \(phone.displayName)"))
                    .font(.manrope(13, .bold))
                    .foregroundStyle(KartoTheme.textPrimary)
                Text("\(phone.soc) · Android \(phone.androidVersion) · \(phone.gpuModel)")
                    .font(.manrope(11.5, .regular))
                    .foregroundStyle(KartoTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(L("手机 /data 剩余 \(phone.freeSpaceText)", "Phone /data \(phone.freeSpaceText) free"))
                .font(.manrope(12.5, .heavy).monospacedDigit())
                .foregroundStyle(KartoTheme.platformAndroid)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(KartoTheme.platformAndroid.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(KartoTheme.platformAndroid.opacity(0.28), lineWidth: 1))
    }

    private func miniMetric(_ label: String, _ bytes: UInt64, _ color: Color) -> some View {
        Text("\(label) \(KartoFormat.bytes(bytes))")
            .font(.manrope(11, .semibold).monospacedDigit())
            .foregroundStyle(bytes > 0 ? color : KartoTheme.textTertiary)
    }

    // MARK: - Footer

    private var sheetFooter: some View {
        HStack(spacing: 12) {
            if !overviewMode {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(KartoTheme.stateOk)
                    Text(
                        storage.selectedParts.isEmpty
                            ? L("勾选上方可重建项即可释放空间；存档始终锁定", "Check rebuildable items above to free space; saves stay locked")
                            : L(
                                "已选 \(storage.selectedParts.count) 项，预计释放 \(KartoFormat.bytes(storage.selectedTotalBytes))",
                                "\(storage.selectedParts.count) selected · \(KartoFormat.bytes(storage.selectedTotalBytes)) to free"
                            )
                    )
                    .font(.manrope(12, .medium).monospacedDigit())
                    .foregroundStyle(KartoTheme.textSecondary)
                }

                Spacer()

                Button(L("关闭", "Close")) {
                    appStore.closeFreeSpace()
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .medium))

                Button(storage.isFreeing ? L("清理中…", "Cleaning…") : L("清理所选内容", "Clean Selected")) {
                    confirmDeleteAlert = true
                }
                .buttonStyle(KartoPrimaryButtonStyle(size: .medium))
                .disabled(storage.selectedParts.isEmpty || storage.isFreeing)
            } else {
                Text(L("仅统计真实磁盘占用，不编造估算值", "Measures actual disk usage only — no estimates"))
                    .font(.manrope(12, .medium))
                    .foregroundStyle(KartoTheme.textTertiary)
                Spacer()
                Button(L("刷新统计", "Refresh")) {
                    storage.loadOverview()
                }
                .buttonStyle(KartoSecondaryButtonStyle(size: .medium))
                Button(L("完成", "Done")) {
                    appStore.closeFreeSpace()
                }
                .buttonStyle(KartoPrimaryButtonStyle(size: .medium))
            }
        }
    }
}
