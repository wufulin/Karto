import { bi, getResolvedLanguage } from "./i18n.js";
import { IS_LIVE_TAURI } from "./bridge.js";
import { esc, formatBytes } from "./views.js";

function localized(copy) {
  return (copy[getResolvedLanguage()] || copy.en || copy["zh-Hans"] || []).map(esc).join("<br>");
}

function message(error) {
  if (error?.space) return bi(`还需释放 ${formatBytes(error.space)} 空间`, `Free another ${formatBytes(error.space)} to continue`);
  switch (error) {
    case "unsupported": return bi("请从官方发布页获取安装包", "Get the installer from Releases");
    case "network": return bi("无法连接，请检查网络后重试", "Check your connection and try again");
    case "busy": return bi("请等待当前任务完成后重试", "Try again when the current task finishes");
    case "state": return bi("请检查更新目录权限或恢复备份", "Check folder permissions or restore your backup");
    case "system": return bi("请核对系统版本、安装类型与发布者", "Check your OS version, installer and publisher");
    case "cancelled": return bi("已取消", "Cancelled");
    default: return bi("验证未通过，请重新检查更新", "Verification failed. Check again.");
  }
}

export function updateCard(view, pending, error, compact) {
  const { target, current, ready, autoCheck, notices = [] } = view;
  const action = (name, title, primary = false) =>
    `<button class="btn sm${primary ? " primary" : ""}" data-update="${name}">${title}</button>`;
  const headline = error ? message(error) : pending === "download" ? bi("正在下载并验证…", "Downloading and verifying…")
    : pending ? bi("正在检查…", "Checking…") : ready ? bi("下载已验签", "Download verified")
    : target ? bi("发现新版本", "Update available") : bi("暂无可用更新", "No update available");
  return `<div class="update-title"><span>Karto ${esc(current)} · ${bi("稳定版", "Stable")}</span>
    <button class="fold-icon-btn" data-update="later" aria-label="${bi("稍后", "Later")}">✕</button></div>
    <strong>${compact && notices.length ? localized(notices[0].text) : headline}</strong>
    ${compact ? action("details", bi("查看详情", "View details")) : `
    ${notices.map(n => `<div>${localized(n.text)}</div>`).join("")}
    ${target ? `<b>Karto ${esc(target.version)} · ${esc(target.kind.toUpperCase())} · ${formatBytes(target.size)}</b>
      <div class="modal-sub">${localized(target.notes)}</div>
      <div class="modal-sub">${ready
        ? bi("退出 Karto，再运行已选中的安装包。", "Quit Karto before running the selected installer.")
        : bi("清单已验签。下载后将再次核验文件。", "Manifest verified. The file will be verified after download.")}
        ${target.system === "unsigned" ? bi("此安装包没有 Windows 系统签名。", "No Windows system signature.")
          : ready ? bi("已验证 Windows 发布者。", "Windows publisher verified.") : ""}</div>` : ""}
    ${!pending ? action(autoCheck ? "disable" : "enable", autoCheck
      ? bi("✓ 每天自动检查", "✓ Check daily") : bi("开启每日检查", "Enable daily checks")) : ""}
    <div class="update-actions">
      ${IS_LIVE_TAURI ? action("official", bi("官方发布页", "Releases")) : ""}
      ${error?.space ? action("space", bi("释放空间", "Free space")) : ""}
      ${error === "state" ? action("folder", bi("查看目录", "Show folder")) : ""}
      ${pending ? action("cancel", bi("取消", "Cancel")) : target
        ? action("skip", bi("跳过此版本", "Skip version")) +
          action("download", ready ? bi("显示文件", "Show file") : bi("下载并验证", "Download & verify"), true)
        : error === "unsupported" ? "" : action("check", bi("重新检查", "Check again"), true)}
    </div>`}
  `;
}

export function setupUpdates() {
  const card = document.getElementById("update-card");
  card.hidden = true;
  const invoke = (action, id) => window.__TAURI__.core.invoke("desktop_update", { action, id });
  let view = { current: "", autoCheck: true }, pending, error, compact, started = false;
  const draw = () => {
    const html = updateCard(view, pending, error, compact);
    if (card.innerHTML !== html) {
      const selected = card.contains(document.activeElement) && document.activeElement.dataset.update;
      card.innerHTML = html;
      if (selected) card.querySelector(`[data-update="${CSS.escape(selected)}"]`)?.focus();
    }
  };
  async function handle(action) {
    if (["official", "space", "folder"].includes(action)) { await invoke(action); return; }
    if (action === "details") { compact = false; draw(); return; }
    if (action === "later" || action === "cancel") {
      if (pending && IS_LIVE_TAURI) await window.__TAURI__.core.invoke("cancel_update");
      if (action === "later") {
        card.hidden = true;
        if (IS_LIVE_TAURI && !pending && view.notices?.length) await invoke("dismiss");
      }
      return;
    }
    if (pending) { if (action === "check") { card.hidden = false; compact = false; draw(); } return; }
    started = true;
    pending = action;
    const changingPreference = action === "enable" || action === "disable";
    if (!changingPreference) error = null;
    compact = action === "auto";
    if (!compact) card.hidden = false;
    if (["check", "auto"].includes(action)) view = { current: view.current, autoCheck: view.autoCheck };
    draw();
    try {
      if (!IS_LIVE_TAURI) throw "unsupported";
      if (!view.current) view = await invoke("status");
      const next = await invoke(action, view.target?.id);
      if (changingPreference) view.autoCheck = next.autoCheck;
      else if (next) view = next;
      if (compact && next && (view.notices.length || view.target)) card.hidden = false;
      if (action === "skip") card.hidden = true;
    } catch (reason) {
      if (reason === "changed") { pending = null; return handle("check"); }
      error = reason;
      if (["invalid", "system", "state"].includes(reason)) view.target = null;
    } finally { if (pending === action) { pending = null; draw(); } }
  }
  card.addEventListener("click", ev => {
    const action = ev.target.closest("[data-update]")?.dataset.update;
    if (action) handle(action);
  });
  document.addEventListener("keydown", ev => {
    if (!card.hidden && ev.key === "Escape") { ev.stopImmediatePropagation(); handle("later"); }
    else if (card.contains(ev.target)) ev.stopImmediatePropagation();
  }, true);
  if (IS_LIVE_TAURI) setTimeout(() => { if (!started) handle("auto"); }, 4000);
  return { check: () => handle("check"), refresh: () => { if (!card.hidden) draw(); } };
}
