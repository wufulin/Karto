// Karto Phase W3 Cross-Platform Save Center Modal (Windows droidplay-x64 ↔ Mac / iOS / Android)
import { bi, gameDisplayTitle } from "./i18n.js";

export function renderSaveCenterModal(state, esc, formatBytes) {
  const game = state.selectedGame;
  const modal = state.modal || {};
  const ov = modal.overview;
  const preview = modal.pendingPreview;
  const snaps = ov?.snapshots || modal.snapshots || [];

  const dmSlot = ov?.droidplaySlot || { fileCount: 0, totalBytes: 0, accountDir: "", hasDeviceSave: false };
  const phoneConnected = Boolean(ov?.phoneConnected);
  const phoneExports = ov?.phoneExportedArchives || [];
  const phoneStaged = ov?.phoneStagedImports || [];

  return `
    <div class="modal-card wide" style="max-width:760px">
      <div style="display:flex;align-items:flex-start;justify-content:space-between;gap:12px">
        <div>
          <h3>${bi("跨端存档中心", "Cross-Platform Save Center")} · ${esc(gameDisplayTitle(game))}</h3>
          <p class="modal-sub" style="margin-top:4px">
            ${esc(ov?.interoperabilityNote || bi(
              "Windows droidplay-x64 与 Mac / iOS / Android 共用四端同源存档；单作特调引擎存档可通过通用 .zip 导入导出，覆盖前自动写入 pre-restore-*.zip 回滚备份。",
              "Windows droidplay-x64 shares unified saves with Mac, iOS, and Android; tuned engine saves can be imported/exported via standard .zip with automatic pre-restore-*.zip rollback backups.",
            ))}
          </p>
        </div>
        <button class="btn sm" data-action="save-refresh">${bi("↻ 刷新", "↻ Refresh")}</button>
      </div>

      ${modal.bannerOk ? `<div class="chip ok" style="align-self:flex-start;padding:6px 10px">✓ ${esc(modal.bannerOk)}</div>` : ""}
      ${modal.phoneHint ? `<div class="banner-warn">📱 ${esc(modal.phoneHint)}</div>` : ""}
      ${modal.bannerErr ? `<div class="banner-err">✕ ${esc(modal.bannerErr)}</div>` : ""}

      <div style="display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px">
        <div class="step-box" style="gap:6px">
          <div style="display:flex;justify-content:space-between;align-items:center;gap:6px">
            <h3 style="font-size:13px">🪟 droidplay-x64</h3>
            <span class="chip ${dmSlot.fileCount > 0 ? "ok" : ""}">${dmSlot.fileCount > 0 ? bi("四端同源", "Unified") : bi("暂无存档", "No Saves")}</span>
          </div>
          <div style="font-size:12px;color:var(--karto-color-text-secondary)">
            ${dmSlot.fileCount > 0
              ? bi(
                `<b>${dmSlot.fileCount}</b> 个文件 · <span class="mono">${formatBytes(dmSlot.totalBytes)}</span>${dmSlot.hasDeviceSave ? "（含设备存档）" : ""}`,
                `<b>${dmSlot.fileCount}</b> ${dmSlot.fileCount === 1 ? "file" : "files"} · <span class="mono">${formatBytes(dmSlot.totalBytes)}</span>${dmSlot.hasDeviceSave ? " (includes device save)" : ""}`,
              )
              : bi("DM_SAVE 目录为空（saves/&lt;TID&gt;/save/）", "DM_SAVE folder is empty (saves/&lt;TID&gt;/save/)")}
          </div>
          <div style="display:flex;gap:6px;flex-wrap:wrap;margin-top:auto">
            <button class="btn sm" data-action="save-export-slot" data-slot="droidplayShared" ${dmSlot.fileCount === 0 ? "disabled" : ""}>${bi("导出 .zip…", "Export .zip…")}</button>
            <button class="btn sm" data-action="save-snapshot" data-slot="droidplayShared" ${dmSlot.fileCount === 0 ? "disabled" : ""}>${bi("建快照", "Snapshot")}</button>
            ${dmSlot.accountDir ? `<button class="btn sm" data-action="reveal-path" data-path="${esc(dmSlot.accountDir)}">${bi("目录", "Folder")}</button>` : ""}
          </div>
        </div>

        <div class="step-box" style="gap:6px">
          <div style="display:flex;justify-content:space-between;align-items:center;gap:6px">
            <h3 style="font-size:13px">🤖 ${esc(ov?.phoneDeviceName || bi("Android 手机", "Android Phone"))}</h3>
            <span class="chip ${phoneConnected ? "ok" : ""}">${phoneConnected ? (ov?.phonePackageInstalled ? bi("已装独立包", "Installed") : bi("已连接", "Connected")) : bi("未连接", "Disconnected")}</span>
          </div>
          <div style="font-size:12px;color:var(--karto-color-text-secondary)">
            ${phoneConnected
              ? (phoneExports.length > 0
                ? bi(
                  `export/ 发现 <b>${phoneExports.length}</b> 份存档（最新 ${esc(phoneExports[0].fileName)}）`,
                  `Found <b>${phoneExports.length}</b> ${phoneExports.length === 1 ? "archive" : "archives"} in export/ (latest: ${esc(phoneExports[0].fileName)})`,
                )
                : bi("export/ 暂无导出存档（请在手机游戏 ≡ 导出）", "No archives in export/ yet (export via in-game ≡ menu on your phone)"))
              : bi("通过 USB 或无线调试连接手机即可双向互推", "Connect via USB or wireless debugging to sync saves both ways")}
          </div>
          ${phoneStaged.length > 0 ? `<div style="font-size:11px;color:var(--karto-color-state-ok)">${bi("待导入：", "Staged for import: ")}${esc(phoneStaged.join(", "))}</div>` : ""}
          <div style="display:flex;gap:6px;flex-wrap:wrap;margin-top:auto">
            <button class="btn sm" data-action="save-pull-phone" ${!phoneConnected || phoneExports.length === 0 ? "disabled" : ""}>${bi("拉取并预览", "Pull & Preview")}</button>
            ${ov?.phonePackageInstalled ? `<button class="btn sm" data-action="save-launch-phone">${bi("在手机打开", "Open on Phone")}</button>` : ""}
          </div>
        </div>
      </div>

      <div class="section-label" style="margin-top:4px">${bi("跨端互推与导入", "Cross-Platform Transfer & Import")}</div>
      <div style="display:flex;gap:8px;flex-wrap:wrap">
        <button class="btn sm primary" data-action="save-push-phone" data-slot="droidplayShared" ${!phoneConnected || dmSlot.fileCount === 0 ? "disabled" : ""}>${bi("🪟 droidplay → 推到手机 (SHA-256)", "🪟 droidplay → Push to Phone (SHA-256)")}</button>
        <button class="btn sm" data-action="save-pick-import">${bi("📂 导入外部 .zip（Mac / iOS / Android / 特调）…", "📂 Import External .zip (Mac / iOS / Android / Tuned)…")}</button>
      </div>

      ${preview ? `
        <div class="step-box" style="border-color:rgba(96,165,250,0.45);background:rgba(96,165,250,0.08)">
          <div style="display:flex;justify-content:space-between;align-items:center">
            <div style="font-weight:800;font-size:13.5px">📦 ${bi("待恢复存档预览：", "Save Restore Preview: ")}${esc(preview.fileName)}</div>
            <button class="btn sm" data-action="save-clear-preview">${bi("取消预览", "Cancel Preview")}</button>
          </div>
          <div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;font-size:12px;color:var(--karto-color-text-secondary)">
            <span>${bi(`<b>${preview.saveFileCount}</b> 个文件（解压 ${formatBytes(preview.uncompressedBytes)}）`, `<b>${preview.saveFileCount}</b> file(s) (${formatBytes(preview.uncompressedBytes)} uncompressed)`)}</span>
            <span class="chip">${esc(preview.detectedLayout || bi("标准格式", "Standard Format"))}</span>
            ${preview.detectedTitleId
              ? `<span class="chip ${preview.titleIdMatchesTarget ? "ok" : "warn"}">${preview.titleIdMatchesTarget ? bi(`TitleID 匹配 ${esc(preview.detectedTitleId)}`, `TitleID matches ${esc(preview.detectedTitleId)}`) : bi(`注意：包内为 ${esc(preview.detectedTitleId)}`, `Warning: archive is for ${esc(preview.detectedTitleId)}`)}</span>`
              : ""}
          </div>
          <div class="mono" style="font-size:11px;color:var(--karto-color-text-tertiary);background:rgba(0,0,0,0.28);padding:8px 10px;border-radius:8px;max-height:92px;overflow:auto">
            ${(preview.sampleEntries || []).slice(0, 8).map((e) => `• ${esc(e)}`).join("<br>")}
          </div>
          <div style="display:flex;align-items:center;justify-content:space-between;gap:10px;flex-wrap:wrap">
            <span style="font-size:12px;color:var(--karto-color-text-secondary)">${bi("恢复目标：droidplay-x64（四端同源 DM_SAVE）", "Restore target: droidplay-x64 (Unified DM_SAVE)")}</span>
            <button class="btn sm primary" data-action="save-confirm-restore">${bi("确认覆盖并恢复（自动写 pre-restore 备份）", "Overwrite & Restore (auto pre-restore backup)")}</button>
          </div>
        </div>
      ` : ""}

      <div class="section-label">${bi(`历史快照（${snaps.length} · 空间清理永久加锁保护）`, `Snapshots (${snaps.length} · Locked from Free Space)`)}</div>
      <div style="display:flex;flex-direction:column;gap:7px;max-height:190px;overflow:auto">
        ${snaps.length === 0
          ? `<div class="space-row"><span style="color:var(--karto-color-text-secondary)">${bi("暂无备份快照。每次从手机拉取、跨引擎迁移或恢复前自动备份的 .zip 都会保留在此。", "No backup snapshots yet. Archives pulled from your phone or backed up before restore appear here.")}</span></div>`
          : snaps.map((sn) => `
            <div class="space-row">
              <span class="chip ${sn.origin === "preRestore" ? "warn" : sn.origin === "phone" ? "ok" : "win"}">${originLabel(sn.origin)}</span>
              <div style="flex:1;min-width:0">
                <div class="mono" style="font-size:12px;font-weight:700;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(sn.fileName)}</div>
              </div>
              <b class="mono" style="font-size:11.5px">${formatBytes(sn.sizeBytes)}</b>
              <button class="btn sm" data-action="save-preview-path" data-path="${esc(sn.filePath)}">${bi("预览恢复", "Preview")}</button>
              ${phoneConnected ? `<button class="btn sm" data-action="save-push-archive" data-path="${esc(sn.filePath)}">${bi("推到手机", "Push")}</button>` : ""}
              <button class="btn sm" data-action="reveal-path" data-path="${esc(sn.filePath)}">${bi("定位", "Reveal")}</button>
            </div>
          `).join("")}
      </div>

      <div class="modal-footer">
        <span style="font-size:11.5px;color:var(--karto-color-text-tertiary);margin-right:auto">${bi("🔒 存档与快照在「释放空间」中永久加锁不可删除；卸载手机 APK 前请先在游戏暂停菜单导出存档", "🔒 Saves and snapshots are permanently locked from Free Space; export saves from the pause menu before uninstalling on Android.")}</span>
        <button class="btn md primary" data-action="close-modal">${bi("完成", "Done")}</button>
      </div>
    </div>
  `;
}

function originLabel(origin) {
  switch (origin) {
    case "preRestore": return bi("恢复前备份", "Pre-Restore");
    case "phone": return bi("手机导出", "Phone Export");
    case "mac": return bi("Mac 导出", "Mac Export");
    case "migration": return bi("引擎迁移", "Migration");
    case "windows": return "Windows";
    default: return bi("手动快照", "Manual");
  }
}
