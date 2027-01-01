// Pure HTML view renderers for Karto Windows 11 x64 Launcher (tokens.css + design spec §4).
import { gameId } from "./bridge.js";
import { renderFoldArtwork, renderFoldHomeView, renderFoldTopBar, renderLibraryView } from "./fold_views.js";
import { bi, gameDisplayTitle, getResolvedLanguage, getUiLanguage } from "./i18n.js";
import { renderSaveCenterModal } from "./save_center_view.js";

export function esc(str) {
  return String(str ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

export function formatBytes(bytes) {
  const n = Number(bytes || 0);
  if (n >= 1024 ** 3) return `${(n / 1024 ** 3).toFixed(2)} GB`;
  if (n >= 1024 ** 2) return `${(n / 1024 ** 2).toFixed(1)} MB`;
  if (n >= 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${n} B`;
}

function normalizeCompatBadge(badge) {
  if (!badge || !badge.tier) {
    return {
      tier: "generic_mode",
      label: bi("通用模式", "Generic Mode"),
      detail: bi(
        "未收录专属 Profile，将以通用模式运行，可能存在渲染、内存或启动兼容风险。",
        "No dedicated profile indexed; will run in Generic Mode with potential rendering, memory, or boot compatibility risks.",
      ),
      inProfileIndex: false,
      hasCompatibilityRisk: true,
    };
  }
  return badge;
}

function compatChipClass(badge) {
  const tier = normalizeCompatBadge(badge).tier;
  if (tier === "verified_playable" || tier === "verifiedOnDevice") return "ok";
  if (tier === "nxnative_profile") return "mac";
  if (tier === "generic_mode") return "warn";
  return "muted";
}

function compatChipPrefixIcon(badge) {
  const tier = normalizeCompatBadge(badge).tier;
  if (tier === "verified_playable" || tier === "verifiedOnDevice") return "✓ ";
  if (tier === "generic_mode") return "⚠ ";
  return "";
}

function renderCompatChip(badge, prefix = "") {
  const b = normalizeCompatBadge(badge);
  const cls = compatChipClass(b);
  const icon = compatChipPrefixIcon(b);
  const tipParts = [b.detail || ""];
  if (b.reportPath) tipParts.push(bi(`留档报告：${b.reportPath}`, `Report: ${b.reportPath}`));
  const tip = tipParts.filter(Boolean).join(" | ");
  const sep = bi("：", ": ");
  const text = prefix ? `${prefix}${sep}${icon}${b.label}` : `${icon}${b.label}`;
  return `<span class="chip ${cls}" title="${esc(tip)}">${esc(text)}</span>`;
}

function isGenericCompatGame(game) {
  if (!game) return false;
  if (game.inProfileIndex === false) return true;
  return normalizeCompatBadge(game.windowsCompat).tier === "generic_mode";
}

export function coverGradient(game) {
  if (game.accent) return game.accent;
  const hash = [...(gameId(game) || "KARTO")].reduce((a, c) => (a * 31 + c.charCodeAt(0)) & 0xffffff, 7);
  const h1 = hash % 360;
  const h2 = (h1 + 42) % 360;
  return `linear-gradient(135deg, hsl(${h1} 45% 22%) 0%, hsl(${h2} 38% 12%) 100%)`;
}

export function renderTopBar(state) {
  return renderFoldTopBar(state, esc, renderDevicePopover, renderLanguagePopover);
}

function renderLanguagePopover() {
  const pref = getUiLanguage();
  const resolved = getResolvedLanguage();
  const sysTag = bi("中文", "EN");
  const options = [
    { id: "system", label: bi("跟随系统", "Follow System"), meta: sysTag },
    { id: "zh-Hans", label: "简体中文", meta: "" },
    { id: "en", label: "English", meta: "" },
  ];
  return `
    <div class="popover lang-popover" role="menu" aria-label="${esc(bi("界面语言", "Language"))}">
      <h4>${bi("界面语言", "Language")}</h4>
      <div style="display:flex;flex-direction:column;gap:4px">
        ${options.map((opt) => {
          const active = pref === opt.id;
          return `
            <button class="menu-item-btn ${active ? "active" : ""}" role="menuitemradio" aria-checked="${active ? "true" : "false"}" data-action="set-language" data-lang="${opt.id}">
              <span>${esc(opt.label)}${opt.meta ? ` <span class="menu-item-meta">(${opt.meta})</span>` : ""}</span>
              <span>${active ? "✓" : ""}</span>
            </button>
          `;
        }).join("")}
      </div>
    </div>
  `;
}

function renderDevicePopover(state) {
  const adb = state.adb || { kind: "noDevice", message: bi("用数据线连接手机，或使用无线调试", "Connect your phone via USB or use Wireless Debugging") };
  const guides = state.snapshot?.usbGuides || [];
  const isReady = adb.kind === "ready" || adb.kind === "multipleDevices";
  return `
    <div class="popover">
      <h4>${bi("Android 设备状态", "Android Device Status")} <span>adb</span></h4>
      <div class="popover-msg">
        <span class="dot ${isReady ? "ok" : "warn"}" style="margin-top:6px"></span>
        <span>${esc(adb.message)}</span>
      </div>
      ${state.usbGuideExpanded ? `
        <div style="margin-top:10px;display:flex;flex-direction:column;gap:8px">
          ${guides.map((g) => `
            <div style="padding:8px 10px;border-radius:10px;background:rgba(255,255,255,0.04)">
              <div style="font-weight:800;margin-bottom:4px">${esc(g.brand)}</div>
              <ol style="padding-left:16px;color:var(--karto-color-text-secondary);line-height:1.5">
                ${g.steps.map((s) => `<li>${esc(s)}</li>`).join("")}
              </ol>
            </div>
          `).join("")}
        </div>
      ` : ""}
      <div class="popover-actions">
        <button class="btn sm" data-action="toggle-usb-guide">${state.usbGuideExpanded ? bi("收起调试指引", "Hide USB Guide") : bi("如何开启 USB 调试", "USB Debugging Guide")}</button>
        <div style="display:flex;gap:6px">
          ${isReady && state.selectedGame ? `<button class="btn sm" data-action="open-save-center">${bi("存档中心", "Save Center")}</button>` : ""}
          <button class="btn sm" data-action="refresh-adb">${bi("刷新设备", "Refresh")}</button>
        </div>
      </div>
    </div>
  `;
}

export function renderHomeView(state) {
  return renderFoldHomeView(state, {
    esc,
    formatBytes,
    renderCompatChip,
    isGenericCompatGame,
    engineShortLabel,
  });
}

export function renderLibraryOverview(state) {
  return renderLibraryView(state, { esc, renderCompatChip });
}

export function renderExportView(state) {
  const game = state.selectedGame;
  if (!game) return renderHomeView(state);
  const tid = gameId(game);
  const art = state.artworkById?.[tid];
  const miniArtUrl = art?.coverDataUrl || art?.bannerDataUrl;
  const cfg = state.exportConfig;
  const engines = state.availableEngines || [];
  const isReadyEngine = (e) => e.availability === "readyForW0W1" || e.availability === "readyForW2";
  const selectedWinEngine = engines.find((e) => e.id === cfg.windowsEngine) || engines.find(isReadyEngine);
  const isSwitch2WithoutEngine = game.switchGeneration === "switch2" && !engines.some(isReadyEngine);
  const adb = state.adb || { kind: "noDevice", message: bi("用数据线连接手机，或使用无线调试", "Connect your phone via USB or use Wireless Debugging") };
  const isMali = adb.device?.gpuVendor === "mali";
  const blockedByMali = isMali && !cfg.androidExportOnly;
  const hasTurnipFile = !blockedByMali && cfg.bundleTurnip && Boolean(cfg.turnipDriver);
  const isLarge = (game.totalSizeBytes || 0) >= 2 * 1024 ** 3;
  const selectedCount = (cfg.windowsSelected ? 1 : 0) + (cfg.androidSelected ? 1 : 0);
  const showCrossArchSaveWarn = cfg.windowsSelected
    && selectedWinEngine
    && !selectedWinEngine.sharesSaveWithAndroid
    && (cfg.androidSelected || (game.exportedPlatforms || []).includes("android"));

  return `
    <div class="page-scroll">
      <div class="page-header">
        <div class="mini-cover">
          ${renderFoldArtwork(game, art, { compact: true }, esc)}
        </div>
        <div style="flex:1;min-width:0">
          <h2>${esc(gameDisplayTitle(game))}</h2>
          <div class="sub">
            <span class="mono">${esc(tid)}</span> ·
            ${game.switchGeneration === "switch2" ? bi("Switch 2（免密钥）", "Switch 2 (Key-Free)") : "Switch 1"} ·
            ${game.hasBase ? bi("本体", "Base") : bi("缺本体", "Missing Base")}${game.hasUpdate ? bi(" + 更新", " + Update") : ""}${game.dlcCount > 0 ? ` + ${game.dlcCount} DLC` : ""}
          </div>
        </div>
        <button class="btn sm" data-action="go-home">${bi("回到折境", "Back to Home")}</button>
      </div>

      <div class="section-label">${bi("出包到哪些平台（四端定位与兼容状态透明呈现）", "Target Platforms (Per-Platform Compatibility Status)")}</div>
      <div class="platform-grid">
        <button class="pcard win ${cfg.windowsSelected ? "selected" : ""}" data-action="toggle-platform" data-platform="windows" ${isSwitch2WithoutEngine ? "disabled" : ""}>
          <div class="pcard-top">
            <span>🪟 ${bi("这台 Windows 11 x64", "Windows 11 x64")}</span>
            <span class="pcard-check">${cfg.windowsSelected ? "✓" : ""}</span>
          </div>
          <div class="pcard-sub">${esc(selectedWinEngine?.shortName || "karto-engine x64") + bi(" · 原生 .exe (Vulkan 1.3)", " · Native .exe (Vulkan 1.3)")}</div>
          <div class="pcard-compat">${renderCompatChip(game.windowsCompat)}</div>
        </button>

        <button class="pcard android ${cfg.androidSelected ? "selected" : ""}" data-action="toggle-platform" data-platform="android">
          <div class="pcard-top">
            <span>🤖 ${bi("Android 独立 APK", "Android APK")}</span>
            <span class="pcard-check">${cfg.androidSelected ? "✓" : ""}</span>
          </div>
          <div class="pcard-sub">${bi("免 JDK mkapk/apksign · 无需 Mac · adb 安装", "JDK-free mkapk/apksign · No Mac · adb install")}</div>
          <div class="pcard-compat">${renderCompatChip(game.androidCompat)}</div>
        </button>

        <button class="pcard" disabled>
          <div class="pcard-top"><span>💻 macOS</span><span class="chip">${bi("Mac 启动器", "Mac App")}</span></div>
          <div class="pcard-sub">${bi("由 macOS 版 Karto 启动器提供（Apple Silicon Metal）", "Built with Karto for macOS (Apple Silicon Metal)")}</div>
          <div class="pcard-compat">${renderCompatChip(game.macCompat)}</div>
        </button>

        <button class="pcard" disabled>
          <div class="pcard-top"><span>📱 iPhone / iPad</span><span class="chip">${bi("共享壳", "Shell")}</span></div>
          <div class="pcard-sub">${bi("由 macOS 版启动器提供（需 iOS 26+）", "Built with Karto for macOS (requires iOS 26+)")}</div>
          <div class="pcard-compat">${renderCompatChip(game.iosCompat)}</div>
        </button>
      </div>

      ${isGenericCompatGame(game) ? `
        <div class="banner-warn" style="margin-top:10px">
          ⚠ ${bi("未收录专属 Profile，将以「通用模式」尝试运行，可能存在渲染、内存或启动兼容风险。", "No dedicated profile indexed. Will attempt Generic Mode with potential rendering, memory, or boot compatibility risks.")}
        </div>
      ` : ""}

      ${cfg.androidSelected ? `
        <div class="device-strip">
          <span style="font-weight:800">🤖 ${bi("Android 目标：", "Android Target:")}</span>
          <span class="dot ${adb.kind === "ready" ? "ok" : "warn"}"></span>
          <span style="flex:1;min-width:220px;font-size:12.5px;color:var(--karto-color-text-secondary)">${esc(adb.message)}</span>
          <div class="seg">
            <button class="${!cfg.androidExportOnly ? "active" : ""}" data-action="set-android-mode" data-mode="install">${bi("安装到手机", "Install to Phone")}</button>
            <button class="${cfg.androidExportOnly ? "active" : ""}" data-action="set-android-mode" data-mode="export">${bi("只导出文件", "Export Files Only")}</button>
          </div>
        </div>
      ` : ""}

      <div class="drawer">
        <button class="drawer-toggle" data-action="toggle-drawer">
          <span style="font-weight:800">${cfg.drawerOpen ? "▾" : "▸"} ${bi("引擎与高级调优", "Engine & Advanced Options")}</span>
          <span style="font-size:12px;color:var(--karto-color-text-secondary)">
            ${bi("当前：", "Active: ")}${cfg.windowsSelected ? `Windows ${esc(selectedWinEngine?.shortName || bi("未选", "None"))}` : bi("未选 Windows", "Windows Off")}${cfg.androidSelected ? bi(` · Android 通用引擎（karto-engine 免 JDK${hasTurnipFile ? " + Turnip" : ""}）`, ` · Android Generic (karto-engine JDK-free${hasTurnipFile ? " + Turnip" : ""})`) : ""}
          </span>
        </button>
        ${cfg.drawerOpen ? `
          <div class="drawer-body">
            ${cfg.windowsSelected ? `
              <div>
                <div class="section-label" style="margin-top:10px">${bi("Windows 11 x64 引擎（仅限 MIT / Apache-2.0 / 0BSD）", "Windows 11 x64 Engines (MIT / Apache-2.0 / 0BSD only)")}</div>
                ${engines.map((eng) => {
                  const disabled = !isReadyEngine(eng);
                  const checked = cfg.windowsEngine === eng.id;
                  return `
                    <div class="engine-opt ${checked ? "selected" : ""} ${disabled ? "disabled" : ""}" data-action="${disabled ? "" : "select-win-engine"}" data-engine="${esc(eng.id)}">
                      <input type="radio" name="win-eng" ${checked ? "checked" : ""} ${disabled ? "disabled" : ""} style="margin-top:3px">
                      <div style="flex:1;min-width:0">
                        <div style="display:flex;align-items:center;gap:7px;flex-wrap:wrap;font-weight:800">
                          <span>${esc(eng.displayName)}</span>
                          <span class="chip">${esc(eng.spdxLicense)}</span>
                          <span class="chip ${eng.sharesSaveWithAndroid ? "ok" : "warn"}">${esc(eng.saveBadge)}</span>
                        </div>
                        <div style="font-size:11.5px;color:var(--karto-color-text-secondary);margin-top:4px;line-height:1.45">
                          ${bi("输入：", "Inputs: ")}${esc(eng.acceptedInputs)} · ${esc(eng.notes)}
                        </div>
                      </div>
                    </div>
                  `;
                }).join("")}
              </div>
            ` : ""}

            ${showCrossArchSaveWarn ? `
              <div class="banner-warn">
                ⚠ ${bi(
                  `跨引擎存档提示：${esc(selectedWinEngine.shortName)} 与 Android（karto-engine / dm/host）使用独立存档目录；可在「存档中心」一键双向转换并自动写入回滚备份。`,
                  `Cross-Engine Save Note: ${esc(selectedWinEngine.shortName)} and Android (karto-engine / dm/host) use separate save folders. Use Save Center for two-way conversion with automatic rollback backups.`,
                )}
              </div>
            ` : ""}

            ${cfg.androidSelected ? `
              <div style="display:flex;flex-direction:column;gap:8px;padding-top:6px;border-top:1px solid var(--karto-color-border)">
                <div class="section-label">${bi("Android 选项（karto-engine · 免 JDK mkapk）", "Android Options (karto-engine · JDK-Free mkapk)")}</div>
                <div style="display:flex;flex-direction:column;gap:6px">
                  <label style="display:flex;align-items:center;gap:8px;flex-wrap:wrap;font-size:12.5px;color:${blockedByMali ? "var(--karto-color-text-tertiary)" : "var(--karto-color-text-primary)"}">
                    <input type="checkbox" ${blockedByMali ? "disabled" : ""} ${!blockedByMali && cfg.bundleTurnip ? "checked" : ""} data-action="toggle-turnip">
                    <span>${bi("随包附带 Turnip 驱动", "Bundle Custom Turnip Driver")}</span>
                    <span class="chip warn">${bi("待 Adreno 真机补测", "Pending Adreno Verification")}</span>
                    <span style="font-size:11.5px;color:var(--karto-color-text-tertiary)">${blockedByMali
                      ? bi("当前设备为 Mali GPU，不适用（切换为「只导出文件」可为骁龙设备打包）", "Connected device has a Mali GPU (switch to Export Files Only to bundle for Snapdragon devices)")
                      : bi("仅骁龙 Adreno 生效（Mali 设备启动时自动回退系统驱动）", "Snapdragon Adreno only (Mali devices automatically fall back to system driver)")}</span>
                  </label>
                  ${!blockedByMali && (cfg.bundleTurnip || cfg.turnipDriver || cfg.turnipError) ? `
                    <div style="display:flex;align-items:center;gap:8px;flex-wrap:wrap;padding-left:22px">
                      <button class="btn sm" type="button" data-action="pick-turnip-driver">${cfg.turnipDriver ? bi("更换驱动包…", "Change Driver…") : bi("导入驱动包 (.adpkg.zip / .so)…", "Import Driver (.adpkg.zip / .so)…")}</button>
                      ${cfg.turnipDriver ? `
                        <span class="chip ok">${esc(cfg.turnipDriver.summaryText)}</span>
                        <button class="btn sm" type="button" data-action="clear-turnip-driver">${bi("移除", "Remove")}</button>
                      ` : (!cfg.turnipError ? `<span style="font-size:11.5px;color:var(--karto-color-text-tertiary)">${bi("尚未选择驱动文件（未选时保持系统 Vulkan 驱动）", "No driver selected (uses system Vulkan driver when omitted)")}</span>` : "")}
                    </div>
                    ${cfg.turnipError ? `<div style="padding-left:22px;font-size:11.5px;color:var(--karto-color-state-error, #ff6b6b)">${esc(cfg.turnipError)}</div>` : ""}
                  ` : ""}
                </div>
                <label style="display:flex;align-items:center;gap:8px;font-size:12.5px">
                  <input type="checkbox" ${cfg.externalRomfs ? "checked" : ""} data-action="toggle-romfs">
                  <span>${bi("大游戏数据外置（.romfs 放在 APK 旁边）", "Externalize Large Game Data (.romfs beside APK)")}</span>
                  <span style="font-size:11.5px;color:var(--karto-color-text-tertiary)">${isLarge ? bi("本作超过 2 GiB，已自动启用", "Auto-enabled for titles over 2 GiB") : bi("小于 2 GiB 可直接内嵌 APK", "Titles under 2 GiB can be embedded inside the APK")}</span>
                </label>
              </div>
            ` : ""}

            <div class="compat-drawer-block">
              <div class="section-label">${bi("平台兼容性说明（profiles_index.json）", "Platform Compatibility Notes (profiles_index.json)")}</div>
              ${cfg.windowsSelected ? `
                <div class="compat-drawer-row">
                  <span style="font-weight:800;min-width:96px;color:var(--karto-color-platform-windows)">Windows 11</span>
                  <div>
                    ${renderCompatChip(game.windowsCompat)}
                    <div class="compat-drawer-detail">${esc(normalizeCompatBadge(game.windowsCompat).detail)}</div>
                  </div>
                </div>
              ` : ""}
              ${cfg.androidSelected ? `
                <div class="compat-drawer-row">
                  <span style="font-weight:800;min-width:96px;color:var(--karto-color-platform-android)">Android</span>
                  <div>
                    ${renderCompatChip(game.androidCompat)}
                    <div class="compat-drawer-detail">${esc(normalizeCompatBadge(game.androidCompat).detail)}</div>
                  </div>
                </div>
              ` : ""}
              <div class="compat-policy-note">
                ${bi(
                  `已收录 ${esc(state.snapshot?.compatibilitySummary?.totalProfiles ?? 550)} 份 Profile（Switch 1：${esc(state.snapshot?.compatibilitySummary?.switch1Profiles ?? 511)} · Switch 2：${esc(state.snapshot?.compatibilitySummary?.switch2Profiles ?? 39)}）；Profile 收录数不等于可玩数量，仅真机实测留档的平台标注「已实测可玩」。`,
                  `Indexed ${esc(state.snapshot?.compatibilitySummary?.totalProfiles ?? 550)} profiles (Switch 1: ${esc(state.snapshot?.compatibilitySummary?.switch1Profiles ?? 511)} · Switch 2: ${esc(state.snapshot?.compatibilitySummary?.switch2Profiles ?? 39)}). Profile count does not equal playable count; only platforms with archived hardware tests show Verified Playable.`,
                )}
              </div>
            </div>
          </div>
        ` : ""}
      </div>
    </div>

    <div class="footer-bar">
      <div style="font-size:12px;color:var(--karto-color-text-secondary)">
        ${bi("导出目录：", "Export Folder: ")}<span class="mono">${esc(state.snapshot?.exportsRoot || "%LOCALAPPDATA%\\Karto\\exports")}</span>
      </div>
      <div style="display:flex;gap:10px">
        <button class="btn md" data-action="go-home">${bi("取消", "Cancel")}</button>
        <button class="btn md primary" data-action="run-preflight" ${selectedCount === 0 ? "disabled" : ""}>${bi(`开始出包 · ${selectedCount} 个平台`, `Start Export · ${selectedCount} Platform${selectedCount === 1 ? "" : "s"}`)}</button>
      </div>
    </div>
  `;
}

function milestoneTitle(platform, kind) {
  if (platform === "windowsX64") {
    switch (kind) {
      case "checkProfileAndExtract":
        return bi("检查游戏文件与引擎环境", "Inspect game files & engine environment");
      case "rewriteOrLiftCode":
        return bi("提升 ARM64 代码并重编译（Cranelift / AOT）", "Lift & recompile ARM64 code (JIT / AOT)");
      case "translateShaders":
        return bi("准备 Vulkan 着色器与管线缓存", "Prepare Vulkan shaders & pipeline cache");
      case "linkAndPackage":
        return bi("链接并封装 Windows .exe", "Link & package Windows .exe");
      default:
        return bi("执行构建步骤", "Running build step");
    }
  }
  switch (kind) {
    case "checkProfileAndExtract":
      return bi("检查 Profile 与解包", "Check profile & extract game files");
    case "rewriteOrLiftCode":
      return bi("改写游戏代码", "Rewrite game binaries");
    case "translateShaders":
      return bi("翻译着色器", "Translate shaders");
    case "linkAndPackage":
      return bi("链接与封装签名包（免 JDK mkapk）", "Link & sign standalone APK (JDK-free mkapk)");
    case "installAndPushData":
      return bi("安装与推送数据（ColorOS 确认 / 同哈希跳过）", "Install & push data (skip unchanged files)");
    default:
      return bi("执行封装步骤", "Running packaging step");
  }
}

function formatSessionElapsed(s) {
  if (s.isPreview) return bi("示例预览（无实测耗时）", "Preview mode (no live timing)");
  const secs = Math.max(0, Math.floor(s.elapsedSeconds ?? 0));
  return secs < 60
    ? bi(`已用 ${secs}s`, `Elapsed ${secs}s`)
    : bi(`已用 ${Math.floor(secs / 60)}m ${secs % 60}s`, `Elapsed ${Math.floor(secs / 60)}m ${secs % 60}s`);
}

function formatSessionHeadline(s, title) {
  if (s.finished) {
    return bi(`${title} 全部平台出包完成`, `${title} export completed for all platforms`);
  }
  if (s.cancelled) {
    return bi(`已取消 ${title} 出包任务`, `Cancelled export for ${title}`);
  }
  return s.activePlatform === "windowsX64"
    ? bi(`正在构建 ${title}（Windows 11 x64）`, `Building ${title} (Windows 11 x64)`)
    : bi(`正在封装 ${title}（Android 独立 APK）`, `Packaging ${title} (Android Standalone APK)`);
}

function formatSessionSubline(s) {
  if (s.customSubline) return s.customSubline;
  if (s.isPreview) {
    return bi("交互原型演示状态：真实编译请在 RTX 4060 Windows 11 机器执行", "Interactive preview state: real builds run on a Windows 11 x64 machine");
  }
  return bi("正在调用本地引擎子进程…", "Launching local engine build worker…");
}

function formatMilestoneDetail(m) {
  if (m.detailText) return m.detailText;
  if (m.detailKey === "preparing") return bi("准备中…", "Preparing…");
  if (m.detailKey === "sampleDone") return bi("示例完成态", "Sample complete");
  if (m.state === "done") return bi("已完成", "Done");
  if (m.state === "failed") return bi("失败", "Failed");
  if (m.state === "running") return bi("进行中…", "Running…");
  return bi("等待", "Pending");
}

export function renderProgressView(state) {
  const s = state.session;
  if (!s) return renderHomeView(state);
  const catalogGame = (state.snapshot?.catalog || []).find((g) => gameId(g) === s.titleId);
  const game = catalogGame || s.game || state.selectedGame;
  if (!game) return renderHomeView(state);
  const title = gameDisplayTitle(game) || s.gameTitle || s.titleId;
  const elapsedText = formatSessionElapsed(s);
  const headline = formatSessionHeadline(s, title);
  const subline = formatSessionSubline(s);
  const failHeadline = s.failure
    ? (s.failure.kind === "startFailed" ? bi("无法启动出包任务", "Unable to start export job") : s.failure.headline)
    : "";
  const failAction = s.failure
    ? (s.failure.kind === "startFailed" ? bi("重试", "Retry") : (s.failure.primaryActionTitle || bi("重试", "Retry")))
    : "";
  const winOutPath = s.isPreview
    ? `exports\\windows\\${title}`
    : (s.outputs.windowsX64 || `exports\\windows\\${title}`);

  return `
    <div class="page-scroll">
      <div class="queue-strip">
        ${s.platforms.map((p) => `
          <div class="queue-pill ${s.activePlatform === p ? "active" : ""}">
            <span class="dot ${s.statusByPlatform[p] === "done" ? "ok" : s.statusByPlatform[p] === "failed" ? "err" : s.activePlatform === p ? "warn" : ""}"></span>
            <span>${p === "windowsX64" ? "🪟 Windows 11 x64" : bi("🤖 Android 独立 APK", "🤖 Android Standalone APK")} · ${statusLabel(s.statusByPlatform[p])}</span>
          </div>
        `).join("")}
      </div>

      <div class="progress-hero">
        <div>
          <div class="progress-big">${Math.round(s.percent)}%</div>
          <div style="font-size:12px;color:var(--karto-color-text-secondary)">${esc(elapsedText)}</div>
        </div>
        <div>
          <div style="font-weight:800;font-size:15px">${esc(headline)}</div>
          <div style="font-size:12px;color:var(--karto-color-text-secondary);margin-top:4px">${esc(subline)}</div>
          <div class="bar-track"><div class="bar-fill" style="width:${Math.min(100, Math.max(0, s.percent))}%"></div></div>
        </div>
      </div>

      ${s.failure ? `
        <div class="banner-err">
          <div style="font-weight:800;font-size:14px;margin-bottom:4px">✕ ${esc(failHeadline)}</div>
          <div style="margin-bottom:10px">${esc(s.failure.detail)}</div>
          <div style="display:flex;gap:8px">
            <button class="btn sm primary" data-action="retry-build">${esc(failAction)}</button>
            <button class="btn sm" data-action="copy-diag">${bi("复制脱敏诊断摘要", "Copy Diagnostic Summary")}</button>
          </div>
        </div>
      ` : ""}

      <div class="milestone-list">
        ${s.milestones.map((m) => `
          <div class="milestone ${m.state}">
            <div style="display:flex;align-items:center;gap:10px">
              <span class="chip ${m.state === "done" ? "ok" : m.state === "failed" ? "err" : m.state === "running" ? "win" : ""}">${esc(m.badge)}</span>
              <span style="font-weight:700">${esc(milestoneTitle(s.activePlatform, m.kind))}</span>
            </div>
            <span style="font-size:12px;color:var(--karto-color-text-secondary)">${esc(formatMilestoneDetail(m))}</span>
          </div>
        `).join("")}
      </div>

      ${s.finished ? `
        <div class="done-grid">
          ${s.platforms.includes("windowsX64") ? `
            <div class="done-card">
              <div style="font-weight:800;font-size:15px">✓ ${bi("Windows 11 x64 原生程序已就绪", "Windows 11 x64 Native App Ready")}</div>
              <div class="mono" style="font-size:11.5px;color:var(--karto-color-text-secondary)">${esc(winOutPath)}</div>
              <div style="display:flex;gap:8px">
                <button class="btn sm primary" data-action="launch-win" data-tid="${esc(s.titleId)}">${bi("▶ 开始游戏", "▶ Play")}</button>
                <button class="btn sm" data-action="reveal-path" data-path="${esc(winOutPath)}">${bi("在资源管理器中显示", "Show in Explorer")}</button>
              </div>
              <div class="compliance-note">${bi("产物包含自有游戏内容，仅限自用，请勿分发或分享。", "Exports contain your own game content. For personal use only — do not distribute or share.")}</div>
            </div>
          ` : ""}
          ${s.platforms.includes("android") ? `
            <div class="done-card">
              <div style="font-weight:800;font-size:15px">✓ ${bi("Android 独立 APK 已封装（免 JDK）", "Android Standalone APK Ready (JDK-Free)")}</div>
              <div class="mono" style="font-size:11.5px;color:var(--karto-color-text-secondary)">${esc(s.outputs.android || "exports\\android")}</div>
              <div style="display:flex;gap:8px;flex-wrap:wrap">
                <button class="btn sm primary" data-action="open-save-center">${bi("管理跨端存档", "Manage Saves")}</button>
                <button class="btn sm" data-action="reveal-path" data-path="${esc(s.outputs.android || "")}">${bi("在资源管理器中显示", "Show in Explorer")}</button>
              </div>
              <div class="compliance-note">${bi("首次在手机启动会编译着色器，请耐心等待。卸载游戏会删除存档（请在游戏暂停菜单 ≡ 导出备份）· 产物仅限自用，请勿分享。", "First launch on your phone compiles shaders — please wait. Uninstalling deletes saves (export a backup via in-game ≡ menu). For personal use only — do not share.")}</div>
            </div>
          ` : ""}
        </div>
      ` : ""}

      <div>
        <div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:8px">
          <button class="btn sm" data-action="toggle-logs">${s.logsOpen ? bi("收起日志", "Hide Logs") : bi("展开日志", "Show Logs")} (${s.logs.length})</button>
          <button class="btn sm" data-action="copy-diag">${bi("复制脱敏诊断摘要", "Copy Diagnostic Summary")}</button>
        </div>
        ${s.logsOpen ? `<pre class="log-box mono">${esc(s.logs.join("\n") || bi("尚无输出日志", "No log output yet"))}</pre>` : ""}
      </div>
    </div>

    <div class="footer-bar">
      <div style="font-size:12px;color:var(--karto-color-text-secondary)">${bi("数据隔离目录：", "Isolated Data Dir: ")}<span class="mono">${esc(state.snapshot?.dataRoot || "")}</span></div>
      <div style="display:flex;gap:10px">
        ${s.finished || s.failure || s.cancelled
          ? `<button class="btn md primary" data-action="go-home">${bi("完成并返回 Home", "Done · Back to Home")}</button>`
          : `<button class="btn md danger" data-action="cancel-build">${bi("取消出包", "Cancel Export")}</button>`
        }
      </div>
    </div>
  `;
}

export function renderModal(state) {
  const modal = state.modal;
  if (!modal) return "";

  if (modal.kind === "runtime") {
    const offer = modal.offer;
    return `
      <div class="modal-card">
        <h3>${bi("Karto 运行时", "Karto runtime")}</h3>
        <p class="modal-sub" style="overflow-wrap:anywhere">${bi("当前", "Current")} · ${esc(state.snapshot?.engineSync?.summary || bi("尚未安装", "Not installed"))}</p>
        ${offer ? `<p>${bi("将启用运行时", "Activate runtime")} ${esc(offer.runtimeVersion)} · ${bi("目录", "Catalog")} ${esc(offer.catalogVersion)}</p>
          <p class="modal-sub" style="overflow-wrap:anywhere">${bi("引擎", "Engine")} · ${esc(offer.engineId)}</p>` : ""}
        ${modal.message ? `<p role="status">${esc(modal.message)}</p>` : ""}
        <div class="modal-footer">
          <button class="btn md" data-action="close-modal">${bi("关闭", "Close")}</button>
          ${!modal.pending && state.snapshot?.runtimeRollback ? `<button class="btn md" data-action="runtime-rollback">${bi("回退", "Roll back")}</button>` : ""}
          ${modal.pending ? "" : offer
            ? `<button class="btn md primary" data-action="runtime-install">${bi("下载并启用", "Download and activate")}</button>`
            : `<button class="btn md primary" data-action="runtime-check">${bi("检查运行时", "Check runtime")}</button>`}
        </div>
      </div>`;
  }

  if (modal.kind === "preflight") {
    const items = modal.items || [];
    const allOk = items.every((i) => i.isReady);
    return `
      <div class="modal-card wide">
        <h3>${bi("出包前环境预检", "Pre-Export Environment Check")}</h3>
        <p class="modal-sub">${bi("只在物理上做不下去时才停下。所有检查均来自本机实时探测。", "Only stops when a required dependency is missing. All checks run live on this machine.")}</p>
        <div style="display:flex;flex-direction:column;gap:8px">
          ${items.map((it) => `
            <div class="preflight-row">
              <div style="min-width:0">
                <div style="font-weight:800;font-size:13px">${it.isReady ? "✓" : "✕"} ${esc(it.name)}</div>
                <div style="font-size:12px;color:var(--karto-color-text-secondary);margin-top:2px">${esc(it.detail)}</div>
              </div>
              <span class="chip ${it.isReady ? "ok" : "err"}">${it.isReady ? bi("通过", "Ready") : bi("需处理", "Action Needed")}</span>
            </div>
          `).join("")}
        </div>
        <div class="modal-footer">
          <button class="btn md" data-action="close-modal">${bi("返回修改", "Back")}</button>
          ${items.some(i => i.id === "runtime") ? `<button class="btn md" data-action="runtime-check">${bi("下载或修复", "Download or repair")}</button>` : ""}
          <button class="btn md primary" data-action="confirm-preflight" ${allOk ? "" : "disabled"}>${bi("继续出包", "Continue Export")}</button>
        </div>
      </div>
    `;
  }

  if (modal.kind === "keystore") {
    const backups = state.snapshot?.suggestedBackups || [];
    const done = Boolean(modal.backupDone);
    return `
      <div class="modal-card">
        <h3>${bi("为你的 Android 游戏准备专属签名", "Prepare Your Android Signing Key")}</h3>
        <p class="modal-sub">${bi(
          "之后每次更新游戏都靠同一个签名覆盖安装。丢失后只能卸载重装，<b>卸载会删除游戏存档</b>。首次出 Android 包前必须完成生成或导入并确认备份（决策 D-004）。",
          "Future game updates require the same signing key to install in place. Losing it forces an uninstall, <b>which deletes your game saves</b>. Before your first Android export, generate or import a key and confirm its backup (D-004).",
        )}</p>
        <div class="step-box">
          <h3>${bi("方式一：生成新的 karto-user.p12 并写入备份", "Option 1: Generate New karto-user.p12 & Back Up")}</h3>
          <p>${bi("默认使用 OpenSSL 免 JDK 生成标准 RSA-2048 PKCS#12 密钥，并与 macOS 端格式完全兼容。", "Uses OpenSSL (no JDK needed) to create a standard RSA-2048 PKCS#12 key fully compatible with Karto for macOS.")}</p>
          <div style="display:flex;gap:8px;flex-wrap:wrap">
            ${backups.map(([label, dir]) => `
              <button class="btn sm primary" data-action="gen-keystore" data-dir="${esc(dir)}" data-label="${esc(label)}">${bi(`生成并备份到 ${esc(label)}`, `Generate & Back Up to ${esc(label)}`)}</button>
            `).join("")}
          </div>
        </div>
        <div class="step-box">
          <h3>${bi("方式二：我已有密钥（可复用 Mac 端 karto-user.p12）", "Option 2: Import Existing Key (e.g. from Mac)")}</h3>
          <label style="display:flex;align-items:center;gap:8px;font-size:12.5px">
            <input type="checkbox" ${modal.importAck ? "checked" : ""} data-action="toggle-import-ack">
            <span>${bi("我确认该密钥在安全位置留有备份", "I confirm I have a safe backup of this signing key")}</span>
          </label>
          <div>
            <button class="btn sm" data-action="import-keystore-btn" ${modal.importAck ? "" : "disabled"}>${bi("选择 .p12 / .jks 文件导入…", "Choose .p12 / .jks File…")}</button>
          </div>
        </div>
        ${done ? `<div class="chip ok" style="align-self:flex-start">✓ ${bi("签名密钥备份已校验：", "Backup verified: ")}${esc(modal.backupHint || "")}</div>` : ""}
        <div class="modal-footer">
          <button class="btn md" data-action="close-modal">${bi("取消", "Cancel")}</button>
          <button class="btn md primary" data-action="continue-after-keystore" ${done ? "" : "disabled"}>${bi("继续出包", "Continue Export")}</button>
        </div>
      </div>
    `;
  }

  if (modal.kind === "storage") {
    const survey = modal.survey;
    const selected = modal.selectedParts || new Set();
    const totalSelBytes = (survey.deletableParts || [])
      .filter((p) => selected.has(p.id))
      .reduce((acc, p) => acc + p.bytes, 0);
    const title = gameDisplayTitle(state.selectedGame) || survey.gameTitle;
    return `
      <div class="modal-card wide">
        <h3>${bi("释放空间", "Free Space")} · ${esc(title)}</h3>
        <p class="modal-sub">${bi("仅清理可重建的编译缓存与导出副本；游戏存档、密钥与外部源文件已由编译期 + 运行期双锁保护。", "Only removes rebuildable build caches and export copies. Game saves, signing keys, and original source files are protected by compile-time and runtime locks.")}</p>
        <div class="section-label">${bi("可安全清理项", "Safe to Remove")}</div>
        <div style="display:flex;flex-direction:column;gap:8px">
          ${(survey.deletableParts || []).length === 0
            ? `<div class="space-row"><span style="color:var(--karto-color-text-secondary)">${bi("当前没有可清理的缓存或导出副本", "No removable caches or export copies found")}</span></div>`
            : survey.deletableParts.map((p) => `
              <label class="space-row" style="cursor:pointer">
                <input type="checkbox" ${selected.has(p.id) ? "checked" : ""} data-action="toggle-storage-part" data-part="${esc(p.id)}">
                <div style="flex:1;min-width:0">
                  <div style="font-weight:800;font-size:13px">${esc(p.title)}</div>
                  <div style="font-size:11.5px;color:var(--karto-color-text-secondary);margin-top:2px">${esc(p.rebuildNote)}</div>
                </div>
                <b class="mono">${formatBytes(p.bytes)}</b>
              </label>
            `).join("")}
        </div>
        <div class="section-label" style="margin-top:4px">${bi("永久锁定项（不可勾选、不可删除）", "Permanently Protected (Cannot Be Deleted)")}</div>
        <div style="display:flex;flex-direction:column;gap:8px">
          ${(survey.protectedItems || []).map((item) => `
            <div class="space-row locked">
              <span class="lock-badge" aria-label="${esc(bi("已锁定", "Locked"))}">🔒</span>
              <div style="flex:1;min-width:0">
                <div style="font-weight:800;font-size:13px">${esc(item.title)}</div>
                <div style="font-size:11.5px;color:var(--karto-color-text-secondary);margin-top:2px">${esc(item.detail)}</div>
              </div>
              <b class="mono">${formatBytes(item.bytes)}</b>
            </div>
          `).join("")}
        </div>
        <div class="modal-footer">
          <button class="btn md" data-action="close-modal">${bi("关闭", "Close")}</button>
          <button class="btn md danger" data-action="execute-free-storage" ${selected.size === 0 ? "disabled" : ""}>${bi(`清理所选项（释放 ${formatBytes(totalSelBytes)}）`, `Remove Selected (Free ${formatBytes(totalSelBytes)})`)}</button>
        </div>
      </div>
    `;
  }

  if (modal.kind === "saves") {
    return renderSaveCenterModal(state, esc, formatBytes);
  }

  return "";
}

function engineShortLabel(id) {
  switch (id) {
    case "totkPcRecomp": return bi("TotK Recomp 特调", "TotK Recomp Tuned");
    case "mkwRecomp": return bi("MKW Recomp 特调", "MKW Recomp Tuned");
    case "droidplayX64": return bi("droidplay x64 · 同源", "droidplay x64 · Unified");
    default: return bi("暂仅支持 Android", "Android Only");
  }
}

function statusLabel(st) {
  switch (st) {
    case "running": return bi("进行中", "Running");
    case "done": return bi("已完成", "Done");
    case "failed": return bi("失败", "Failed");
    default: return bi("等待中", "Pending");
  }
}
