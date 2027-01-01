// Fold-Page Home, Welcome (GameIntakeWelcome), Independent Library Overview, and Minimal TopBar
// Mirrors macOS KartoLauncher's beveled Fold-Page aesthetic with 100% offline SVG/CSS rendering.

import { gameId } from "./bridge.js";
import { bi, gameDisplayTitle, getResolvedLanguage, getUiLanguage, isEnglish, localizedWarningMessage } from "./i18n.js";

export const FOLD_SPINE = 0.1235;
export const FOLD_BEVEL = 0.048;

const CJK_RE = /[\u4e00-\u9fff\u3040-\u30ff]/;

export function hasCjk(text) {
  return CJK_RE.test(String(text || ""));
}

export function computeFoldSpread(count, selected, anchor) {
  const shown = Math.min(count, 4);
  const first = Math.max(0, selected - shown + 1, Math.min(anchor, selected, count - shown));
  const end = first + shown;
  const expandedWidth = 1 - (shown - 1) * FOLD_SPINE;
  function boundary(index) {
    if (index <= first) return 0;
    if (index >= end) return 1;
    return (index - first) * FOLD_SPINE + (index > selected ? expandedWidth - FOLD_SPINE : 0);
  }
  function slotAt(fraction) {
    for (let i = first; i < end; i++) {
      if (fraction < boundary(i + 1)) return i;
    }
    return end - 1;
  }
  return { selected, first, end, shown, expandedWidth, boundary, slotAt };
}

function monogramPalette(tid) {
  const palettes = [
    ["#18182e", "#0c0e18"],
    ["#232116", "#101016"],
    ["#132629", "#0a1219"],
    ["#2c1921", "#120d15"],
    ["#142438", "#0b111c"],
    ["#192b1e", "#0b1310"],
  ];
  const hash = [...(tid || "KARTO")].reduce((a, c) => (a * 31 + c.charCodeAt(0)) & 0xffffff, 7);
  return palettes[hash % palettes.length];
}

function renderMonogramRoseSvg(sidePx) {
  let ellipses = "";
  for (let i = 0; i < 16; i++) {
    const deg = (i * 11.25).toFixed(2);
    ellipses += `<ellipse cx="100" cy="100" rx="38" ry="50" fill="none" stroke="rgba(255,255,255,0.42)" stroke-width="0.7" transform="rotate(${deg} 100 100)"/>`;
  }
  return `<svg class="fold-monogram-rose" viewBox="0 0 200 200" style="width:${sidePx};height:${sidePx}">${ellipses}</svg>`;
}

export function renderFoldArtwork(game, art, opts = {}, esc) {
  const tid = gameId(game);
  const title = gameDisplayTitle(game);
  const url = art?.bannerDataUrl || art?.coverDataUrl;
  if (url) {
    const focusPct = Math.round((art?.coverFocus ?? 0.5) * 100);
    return `<img class="fold-art-img" src="${url}" alt="" style="object-position:${focusPct}% center">`;
  }
  const [c1, c2] = monogramPalette(tid);
  const bottomReserve = opts.bottomReserve ?? 0;
  const glyph = title === tid ? tid.slice(9, 11) : Array.from(title.trim())[0] || "K";
  const topHeightPct = Math.round((1 - bottomReserve) * 100);
  const roseSize = opts.compact ? "64%" : "min(44vh, 310px)";
  const glyphSize = opts.compact ? "clamp(26px, 3vw, 40px)" : "clamp(58px, 11vh, 116px)";
  return `
    <div class="fold-monogram" style="background:linear-gradient(135deg, ${c1} 0%, ${c2} 100%)">
      <div class="fold-monogram-center" style="height:${topHeightPct}%">
        ${renderMonogramRoseSvg(roseSize)}
        <span class="fold-monogram-glyph serif-cjk" style="font-size:${glyphSize}">${esc(glyph)}</span>
      </div>
    </div>
  `;
}

// Crisp inline SVG icons (zero external URLs, 100% offline)
const SVG = {
  grid: `<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6"><rect x="2" y="2" width="4.8" height="4.8" rx="1.2"/><rect x="9.2" y="2" width="4.8" height="4.8" rx="1.2"/><rect x="2" y="9.2" width="4.8" height="4.8" rx="1.2"/><rect x="9.2" y="9.2" width="4.8" height="4.8" rx="1.2"/></svg>`,
  search: `<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.7"><circle cx="7.2" cy="7.2" r="4.6"/><path d="M10.8 10.8L14 14" stroke-linecap="round"/></svg>`,
  plus: `<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round"><path d="M8 3.2v9.6M3.2 8h9.6"/></svg>`,
  phone: `<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5"><rect x="4" y="1.8" width="8" height="12.4" rx="2"/><circle cx="8" cy="11.8" r="0.6" fill="currentColor"/></svg>`,
  drive: `<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5"><rect x="2" y="4.5" width="12" height="7" rx="2"/><path d="M2.5 8.8h11"/><circle cx="11.5" cy="10.2" r="0.6" fill="currentColor"/></svg>`,
  globe: `<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.45"><circle cx="8" cy="8" r="6"/><ellipse cx="8" cy="8" rx="2.7" ry="6"/><path d="M2.3 6h11.4M2.3 10h11.4"/></svg>`,
  play: `<svg width="14" height="14" viewBox="0 0 16 16" fill="currentColor"><path d="M4.2 2.8L13 8l-8.8 5.2V2.8z"/></svg>`,
  box: `<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"><path d="M8 1.8L13.5 4.8v6.4L8 14.2l-5.5-3V4.8L8 1.8z"/><path d="M2.5 4.8L8 7.8l5.5-3M8 7.8v6.4"/></svg>`,
  star: `<svg width="16" height="16" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.55" stroke-linejoin="round"><path d="M8 2.2l1.8 3.6 4 .6-2.9 2.8.7 4L8 11.3l-3.6 1.9.7-4-2.9-2.8 4-.6L8 2.2z"/></svg>`,
  starFill: `<svg width="16" height="16" viewBox="0 0 16 16" fill="currentColor"><path d="M8 1.8l1.95 3.9 4.3.63-3.12 3.04.74 4.28L8 11.63l-3.87 2.02.74-4.28L1.75 6.33l4.3-.63L8 1.8z"/></svg>`,
  refresh: `<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><path d="M13 8a5 5 0 1 1-1.4-3.45"/><path d="M13 2.5v2.7h-2.7"/></svg>`,
  lock: `<svg width="14" height="14" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6"><rect x="3.5" y="7" width="9" height="6.8" rx="1.8"/><path d="M5.5 7V5.2a2.5 2.5 0 0 1 5 0V7"/></svg>`,
  ellipsis: `<svg width="16" height="16" viewBox="0 0 16 16" fill="currentColor"><circle cx="3.5" cy="8" r="1.25"/><circle cx="8" cy="8" r="1.25"/><circle cx="12.5" cy="8" r="1.25"/></svg>`,
  chevL: `<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M10 3.5L5.5 8 10 12.5"/></svg>`,
  chevR: `<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M6 3.5L10.5 8 6 12.5"/></svg>`,
  folder: `<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.55" stroke-linejoin="round"><path d="M2 4.2A1.4 1.4 0 0 1 3.4 2.8h3l1.3 1.5h4.9A1.4 1.4 0 0 1 14 5.7v6.1a1.4 1.4 0 0 1-1.4 1.4H3.4A1.4 1.4 0 0 1 2 11.8V4.2z"/></svg>`,
  key: `<svg width="13" height="13" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"><circle cx="5.2" cy="8" r="2.8"/><path d="M8 8h6M12 8v2.2M14 8v1.5"/></svg>`,
  foldIcon: `<svg width="15" height="15" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5"><rect x="2" y="2.5" width="12" height="11" rx="2"/><path d="M6 2.5v11M10 2.5v11"/></svg>`,
};

export function renderFoldTopBar(state, esc, renderDevicePopover, renderLanguagePopover) {
  const host = state.snapshot?.host;
  const catalog = state.snapshot?.catalog || [];
  const hasGames = catalog.length > 0 && !state.previewEmpty;
  const isLibrary = state.view === "library";
  const browsing = state.view === "home" || isLibrary;
  const adb = state.adb || { kind: "noDevice", pillText: bi("没有设备", "No Device"), message: "" };
  const dotCls = adb.kind === "ready" || adb.kind === "multipleDevices"
    ? "ok"
    : adb.kind === "unauthorized" || adb.kind === "wirelessPairing"
      ? "warn"
      : adb.kind === "offline" || adb.kind === "noAdb"
        ? "err"
        : "";
  const showHostWarn = host && !host.isSupportedWindowsX64;
  const hostWarnLabel = host?.isWindowsOnArm
    ? bi("不支持 WoA (D-008)", "Unsupported WoA (D-008)")
    : bi(`预览 · ${host?.os || "host"}/${host?.arch || ""}`, `Preview · ${host?.os || "host"}/${host?.arch || ""}`);
  const langLabel = bi("简体中文", "English");

  return `
    <button class="brand-btn" data-action="go-home" title="${esc(bi("回到折境", "Back to Home"))}">
      <img class="brand-logo" src="./assets/KartoLogo.png" alt="Karto">
      <span class="brand-name">Karto</span>
      ${showHostWarn ? `<span class="host-tag">${esc(hostWarnLabel)}</span>` : ""}
    </button>
    ${browsing ? `
      <span class="topbar-divider"></span>
      <button class="lib-tab-btn ${isLibrary ? "active" : ""}" data-action="${isLibrary ? "go-home" : "open-library"}" title="${esc(isLibrary ? bi("回到折境", "Back to Home") : bi("打开游戏库", "Open Library"))}">
        ${SVG.grid}
        <span>${bi("游戏库", "Library")}</span>
        ${!isLibrary && hasGames ? `<span class="lib-tab-count">${catalog.length}</span>` : ""}
      </button>
    ` : ""}
    <div class="spacer"></div>
    <div class="topbar-trailing">
      ${state.snapshot?.runtimeEnabled ? `<button class="btn sm" data-action="runtime-open">${bi("运行时", "Runtime")}</button>` : ""}
      <button class="fold-icon-btn" data-action="check-updates" title="${esc(bi("检查更新…", "Check for Updates…"))}" aria-label="${esc(bi("检查更新", "Check for Updates"))}">
        ${SVG.refresh}
      </button>
      ${browsing && !isLibrary && hasGames ? `
        <button class="fold-icon-btn" data-action="open-library-search" title="${esc(bi("搜索游戏  Ctrl+F", "Search Games  Ctrl+F"))}" aria-label="${esc(bi("搜索游戏", "Search Games"))}">
          ${SVG.search}
        </button>
      ` : ""}
      ${browsing ? `
        <button class="fold-icon-btn glass" data-action="add-games" title="${esc(bi("添加游戏  Ctrl+O", "Add Games  Ctrl+O"))}" aria-label="${esc(bi("添加游戏", "Add Games"))}">
          ${SVG.plus}
        </button>
      ` : ""}
      <div class="pill-wrap">
        <button class="device-pill" data-action="toggle-device-popover">
          ${SVG.phone}
          <span class="dot ${dotCls}"></span>
          <span>${esc(adb.pillText || bi("没有设备", "No Device"))}</span>
        </button>
        ${state.devicePopoverOpen ? renderDevicePopover(state) : ""}
      </div>
      ${browsing ? `
        <button class="fold-icon-btn" data-action="open-storage-current" ${hasGames ? "" : "disabled"} title="${esc(bi("存储空间与清理", "Free Space"))}" aria-label="${esc(bi("释放空间", "Free Space"))}">
          ${SVG.drive}
        </button>
      ` : ""}
      <div class="pill-wrap">
        <button class="fold-icon-btn" data-action="toggle-lang-popover" title="${esc(bi(`语言：${langLabel}`, `Language: ${langLabel}`))}" aria-label="${esc(bi("切换界面语言", "Switch Language"))}">
          ${SVG.globe}
        </button>
        ${state.langPopoverOpen ? renderLanguagePopover() : ""}
      </div>
    </div>
  `;
}

export function renderWelcomeView(state, esc) {
  const keysOk = Boolean(state.snapshot?.prodKeys?.isValid);
  const autoArt = state.automaticArtworkMatching;
  const titleText = bi("添加第一款游戏", "Add Your First Game");

  return `
    <div class="welcome-stage ${state.welcomeHovering ? "deck-open" : ""}">
      <img class="welcome-bg-img" src="./assets/lantern-harbor.webp" alt="">
      <div class="welcome-bg-scrim"></div>
      <div class="welcome-left">
        <h1 class="welcome-title ${isEnglish() ? "" : "is-zh serif-cjk"}">${esc(titleText)}</h1>
        <p class="welcome-sub">${bi("将游戏文件或文件夹拖到这里", "Drop game files or folders here")}</p>
        <p class="welcome-formats">${bi("NSP  ·  XCI  ·  NUP  ·  NSZ  ·  XCZ  ·  已解包目录", "NSP  ·  XCI  ·  NUP  ·  NSZ  ·  XCZ  ·  Unpacked Folder")}</p>
        <div class="welcome-pickers" data-deck-hover="1">
          <button class="fold-cta-primary" data-action="add-games-files">
            ${SVG.plus}
            <span>${bi("选择游戏文件", "Choose Files")}</span>
          </button>
          <button class="fold-cta-glass" data-action="add-games">
            ${SVG.folder}
            <span>${bi("选择文件夹", "Choose Folder")}</span>
          </button>
        </div>
        <div class="welcome-utils">
          <button class="welcome-switch-btn" data-action="toggle-auto-artwork" role="switch" aria-checked="${autoArt ? "true" : "false"}">
            <span>${bi("自动匹配高清封面", "Auto-match HD Covers")}</span>
            <span class="switch-track ${autoArt ? "on" : ""}"><span class="switch-thumb"></span></span>
          </button>
          <span class="welcome-util-div"></span>
          <button class="welcome-keys-btn ${keysOk ? "ok" : ""}" data-action="pick-prod-keys" title="${esc(bi("Switch 1 游戏需 prod.keys；Switch 2 的 NUP 与已解包目录免密钥", "Switch 1 games need prod.keys; Switch 2 .nup and unpacked folders need no keys"))}">
            ${SVG.key}
            <span>${keysOk ? bi("更换 prod.keys", "Replace prod.keys") : bi("导入 prod.keys", "Import prod.keys")}</span>
          </button>
        </div>
      </div>
      <div class="welcome-deck-col" aria-hidden="true">
        <div class="intake-deck">
          <div class="deck-card c0"><img src="./assets/sky-kingdom.webp" alt=""></div>
          <div class="deck-card c1"><img src="./assets/coastal-drift.webp" alt=""></div>
          <div class="deck-card c2"><img src="./assets/lantern-harbor.webp" alt=""></div>
        </div>
      </div>
    </div>
  `;
}

export function renderFoldHomeView(state, deps) {
  const { esc, formatBytes, renderCompatChip, isGenericCompatGame, engineShortLabel } = deps;
  const catalog = state.snapshot?.catalog || [];
  if (catalog.length === 0 || state.previewEmpty) {
    return renderWelcomeView(state, esc);
  }

  const sel = state.selectedGame || catalog[0];
  const selTid = gameId(sel);
  const index = Math.max(0, catalog.findIndex((g) => gameId(g) === selTid));
  const spread = computeFoldSpread(catalog.length, index, state.foldAnchor || 0);
  state.foldAnchor = spread.first;

  let pagesHtml = "";
  for (let i = spread.first; i < spread.end; i++) {
    const g = catalog[i];
    const tid = gameId(g);
    const first = i === spread.first;
    const last = i === spread.end - 1;
    const isSel = i === index;
    const leftFrac = spread.boundary(i) - (first ? 0 : FOLD_BEVEL);
    const rightFrac = spread.boundary(i + 1) + (last ? 0 : FOLD_BEVEL);
    const widthFrac = rightFrac - leftFrac + 0.001;
    const bevelPct = Math.min(100, ((2 * FOLD_BEVEL) / widthFrac) * 100);
    const p1 = first ? "0% 0%" : `${bevelPct.toFixed(3)}% 0%`;
    const p3 = last ? "100% 100%" : `${(100 - bevelPct).toFixed(3)}% 100%`;
    const clip = `polygon(${p1}, 100% 0%, ${p3}, 0% 100%)`;
    const art = state.artworkById?.[tid];

    const spineHtml = !isSel ? renderFoldSpine(g, i + 1, first, last, esc) : "";
    const seamHtml = !first
      ? `<svg class="fold-seam-svg" viewBox="0 0 100 100" preserveAspectRatio="none" style="width:${bevelPct.toFixed(3)}%">
           <defs>
             <linearGradient id="seam-${i}" x1="0" y1="0" x2="0" y2="1">
               <stop offset="0%" stop-color="rgba(255,255,255,0.1)"/>
               <stop offset="50%" stop-color="rgba(255,255,255,0.62)"/>
               <stop offset="100%" stop-color="rgba(255,255,255,0.08)"/>
             </linearGradient>
           </defs>
           <line x1="100" y1="0" x2="0" y2="100" stroke="url(#seam-${i})" stroke-width="1.2" vector-effect="non-scaling-stroke"/>
         </svg>`
      : "";

    pagesHtml += `
      <div class="fold-page ${isSel ? "is-selected" : ""}"
           data-action="${isSel ? "" : "select-game"}"
           data-tid="${esc(tid)}"
           data-slot-index="${i}"
           style="left:${(leftFrac * 100).toFixed(3)}%;width:${(widthFrac * 100).toFixed(3)}%;clip-path:${clip}">
        <div class="fold-art-layer">
          ${renderFoldArtwork(g, art, { bottomReserve: 0.43 }, esc)}
        </div>
        <div class="fold-page-dim"></div>
        <div class="fold-page-scrim"></div>
        ${spineHtml}
        ${seamHtml}
      </div>
    `;
  }

  const selArt = state.artworkById?.[selTid] || null;
  const selLocked = selArt?.selectionMode === "pinnedOnline" || selArt?.selectionMode === "customLocal";
  const isRefreshingArt = state.refreshingArtworkId === selTid;
  const hasWin = (sel.exportedPlatforms || []).includes("windowsX64");
  const hasApk = (sel.exportedPlatforms || []).includes("android");
  const isFav = state.isFavorite(sel);
  const needsKeys = Boolean(sel.requiresProdKeys) && !state.snapshot?.prodKeys?.isValid;
  const titleText = gameDisplayTitle(sel);
  const showSecondaryEn = !isEnglish() && sel.englishTitle && sel.englishTitle.toLowerCase() !== titleText.toLowerCase();
  const heroLeftPct = (spread.boundary(index) + 0.045) * 100;
  const heroWidthPct = (spread.expandedWidth - 0.095) * 100;
  const heroBottom = catalog.length > 1 ? "max(106px, 16.5%)" : "10.5%";

  const pagerPct = catalog.length > 1 ? (index / (catalog.length - 1)) * 100 : 100;
  const ordStr = (n) => String(n).padStart(2, "0");

  return `
    <div class="fold-stage" id="fold-stage">
      ${pagesHtml}
      <div class="fold-top-scrim"></div>

      <div class="fold-hero" style="left:${heroLeftPct.toFixed(2)}%;width:${heroWidthPct.toFixed(2)}%;bottom:${heroBottom}">
        <div class="fold-hero-meta">
          <span>${sel.switchGeneration === "switch2" ? bi("Switch 2 · 免密钥", "Switch 2 · Key-Free") : "Switch 1"}</span>
          <span>·</span>
          <span>${esc(sel.updateVersion || sel.baseVersion || "v0")}</span>
          <span>·</span>
          <span>${sel.hasBase ? bi("本体", "Base") : bi("缺本体", "Missing Base")}${sel.hasUpdate ? bi(" + 更新", " + Update") : ""}${sel.dlcCount > 0 ? ` + ${sel.dlcCount} DLC` : ""}</span>
        </div>

        <div class="fold-hero-badges">
          ${renderCompatChip(sel.windowsCompat, "Windows")}
          ${renderCompatChip(sel.androidCompat, "Android")}
        </div>

        <h1 class="fold-hero-title ${titleText.length > 14 ? "is-long" : ""} ${hasCjk(titleText) ? "serif-cjk" : ""}" title="${esc(titleText)}">${esc(titleText)}</h1>
        ${showSecondaryEn ? `<div class="fold-hero-sub">${esc(sel.englishTitle)}</div>` : ""}

        ${isGenericCompatGame(sel) ? `
          <div class="fold-hero-warn">⚠ ${bi("未收录专属 Profile，将以通用模式运行，可能存在兼容风险", "No dedicated profile — runs in Generic Mode with potential compatibility risks")}</div>
        ` : ""}
        ${(sel.warnings || []).slice(0, 1).map((w) => `<div class="fold-hero-warn">⚠ ${esc(localizedWarningMessage(w))}</div>`).join("")}
        ${needsKeys ? `
          <button class="fold-hero-warn clickable" data-action="pick-prod-keys">
            ${SVG.key}
            <span>${bi("出包前需导入 prod.keys ›", "Import prod.keys before exporting ›")}</span>
          </button>
        ` : ""}

        <div class="fold-hero-actions">
          ${hasWin
            ? `<button class="fold-cta-primary" data-action="launch-win">${SVG.play}<span>${bi("开始游戏", "Play")}</span></button>`
            : `<button class="fold-cta-primary" data-action="open-export">${SVG.box}<span>${bi("出包…", "Export…")}</span></button>`
          }
          <button class="fold-cta-glass" data-action="play-on-phone">
            ${SVG.phone}
            <span>${bi("在手机上玩", "Play on Phone")}</span>
          </button>
          <button class="fold-icon-btn lg ${isFav ? "starred" : ""}" data-action="toggle-favorite" title="${esc(isFav ? bi("取消收藏", "Unfavorite") : bi("收藏", "Favorite"))}" aria-label="${esc(isFav ? bi("取消收藏", "Unfavorite") : bi("收藏", "Favorite"))}">
            ${isFav ? SVG.starFill : SVG.star}
          </button>
          <button class="fold-icon-btn lg" data-action="refresh-artwork" ${isRefreshingArt ? "disabled" : ""} title="${esc(selLocked ? bi("封面已锁定", "Cover Locked") : bi("刷新封面", "Refresh Cover"))}" aria-label="${esc(bi("刷新封面", "Refresh Cover"))}">
            ${selLocked ? SVG.lock : SVG.refresh}
          </button>
          <div class="pill-wrap">
            <button class="fold-icon-btn lg" data-action="toggle-more-menu" title="${esc(bi("更多操作与游戏信息", "More Actions & Info"))}" aria-label="${esc(bi("更多操作与游戏信息", "More Actions & Info"))}">
              ${SVG.ellipsis}
            </button>
            ${state.moreMenuOpen ? renderMorePopover(state, sel, selArt, hasWin, hasApk, esc, formatBytes, engineShortLabel) : ""}
          </div>
        </div>
      </div>

      ${catalog.length > 1 ? `
        <div class="fold-pager" aria-label="${esc(bi("切换游戏", "Switch Game"))}">
          <button class="fold-icon-btn pager" data-action="prev-game" title="${esc(bi("上一款", "Previous"))}" aria-label="${esc(bi("上一款", "Previous"))}">${SVG.chevL}</button>
          <div class="fold-pager-track-wrap">
            <span>${ordStr(index + 1)}</span>
            <div class="fold-pager-rail" id="fold-pager-rail" data-action="jump-pager" data-count="${catalog.length}">
              <div class="fold-pager-rail-bg">
                <div class="fold-pager-rail-fill" style="width:${Math.max(8, pagerPct).toFixed(1)}%"></div>
              </div>
            </div>
            <span class="fold-pager-total">${ordStr(catalog.length)}</span>
          </div>
          <button class="fold-icon-btn pager" data-action="next-game" title="${esc(bi("下一款", "Next"))}" aria-label="${esc(bi("下一款", "Next"))}">${SVG.chevR}</button>
        </div>
      ` : ""}
    </div>
  `;
}

function renderFoldSpine(game, ordinal, first, last, esc) {
  const title = gameDisplayTitle(game);
  const cjk = hasCjk(title);
  const ord = String(ordinal).padStart(2, "0");
  // Subtle optical centering compensation matching macOS bevel offset
  const offsetX = first ? "-18px" : last ? "14px" : "-6px";
  let captionHtml = "";
  if (cjk) {
    const clean = title.replace(/\s+/g, "");
    const chars = Array.from(clean);
    const short = chars.length > 7 ? `${chars.slice(0, 6).join("")}…` : clean;
    captionHtml = `<div class="fold-spine-cjk serif-cjk">${esc(Array.from(short).join("\n"))}</div>`;
  } else {
    const short = title.length > 22 ? `${title.slice(0, 21)}…` : title;
    captionHtml = `<div class="fold-spine-latin-wrap"><span class="fold-spine-latin">${esc(short)}</span></div>`;
  }
  return `
    <div class="fold-spine" style="transform:translateX(${offsetX})">
      <div class="fold-spine-ord">${ord}</div>
      <div class="fold-spine-rule"></div>
      ${captionHtml}
    </div>
  `;
}

function renderMorePopover(state, game, art, hasWin, hasApk, esc, formatBytes, engineShortLabel) {
  const tid = gameId(game);
  const exportedText = hasWin && hasApk ? "Windows · Android" : hasWin ? "Windows .exe" : hasApk ? "Android APK" : bi("无", "None");
  const autoArt = state.automaticArtworkMatching;
  const firstSrc = (game.sourcePaths || [])[0] || "";
  return `
    <div class="more-popover" role="menu">
      ${hasWin ? `<button class="menu-item-btn" data-action="open-export"><span>${bi("出包…", "Export…")}</span></button>` : ""}
      <button class="menu-item-btn" data-action="open-save-center"><span>${bi("存档中心", "Save Center")}</span></button>
      <button class="menu-item-btn" data-action="open-storage-current"><span>${bi("释放空间", "Free Space")}</span></button>
      ${firstSrc ? `<button class="menu-item-btn" data-action="reveal-path" data-path="${esc(firstSrc)}"><span>${bi("显示源文件", "Show Source Files")}</span></button>` : ""}
      <button class="menu-item-btn" data-action="toggle-auto-artwork">
        <span>${bi("自动匹配高清封面", "Auto-Match HD Covers")}</span>
        <span class="menu-item-meta">${autoArt ? bi("已开启", "On") : bi("已关闭", "Off")}</span>
      </button>
      <div class="more-divider"></div>
      <div class="more-info-row"><span>TitleID</span><b class="mono">${esc(tid)}</b></div>
      <div class="more-info-row"><span>${bi("推荐引擎", "Engine")}</span><b>${esc(engineShortLabel(game.windowsEngine))}</b></div>
      ${game.totalSizeBytes ? `<div class="more-info-row"><span>${bi("源文件", "Source")}</span><b>${formatBytes(game.totalSizeBytes)}</b></div>` : ""}
      <div class="more-info-row"><span>${bi("已出包", "Exported")}</span><b>${esc(exportedText)}</b></div>
      ${art?.sourceLabel ? `<div class="more-info-row"><span>${bi("封面来源", "Artwork")}</span><b>${esc(art.sourceLabel)}</b></div>` : ""}
      <button class="menu-item-btn" data-action="copy-title-id" data-tid="${esc(tid)}"><span>${bi("复制 TitleID", "Copy TitleID")}</span></button>
    </div>
  `;
}

export function renderLibraryView(state, deps) {
  const { esc, renderCompatChip } = deps;
  const catalog = state.snapshot?.catalog || [];
  const results = state.filteredGames;
  const selTid = state.selectedGame ? gameId(state.selectedGame) : null;
  const heading = bi("我的游戏", "My Games");
  const countText = results.length === catalog.length
    ? bi(`${results.length} 款`, `${results.length} ${results.length === 1 ? "game" : "games"}`)
    : bi(`${results.length} / ${catalog.length} 款`, `${results.length} / ${catalog.length}`);

  const filters = [
    { id: "all", label: bi("全部", "All") },
    { id: "favorites", label: bi("收藏", "Favorites") },
    { id: "win", label: bi("Windows 可玩", "Playable on Windows") },
    { id: "apk", label: bi("已出 Android 包", "Android Built") },
  ];

  return `
    <div class="library-stage">
      <div class="library-header">
        <h1 class="library-heading ${isEnglish() ? "" : "serif-cjk"}">${esc(heading)}</h1>
        <span class="library-count">${esc(countText)}</span>
        <div class="spacer"></div>
        <div class="library-search">
          ${SVG.search}
          <input id="search-input" type="search" placeholder="${esc(bi("搜索名称或 TitleID", "Search title or TitleID"))}" value="${esc(state.searchQuery)}" />
          ${state.searchQuery ? `<button class="library-search-clear" data-action="clear-search" aria-label="${esc(bi("清空搜索", "Clear Search"))}">×</button>` : ""}
        </div>
        <button class="back-home-btn" data-action="go-home" title="${esc(bi("回到折境  Esc", "Back to Home  Esc"))}">
          ${SVG.foldIcon}
          <span>${bi("回到折境", "Back to Home")}</span>
        </button>
      </div>

      <div class="library-filters" role="tablist">
        ${filters.map((f) => `
          <button class="filter-tab ${state.filter === f.id ? "active" : ""}" role="tab" aria-selected="${state.filter === f.id ? "true" : "false"}" data-action="set-filter" data-filter="${f.id}">
            ${esc(f.label)}
          </button>
        `).join("")}
      </div>

      ${results.length === 0 ? `
        <div class="library-empty-state">
          <div style="font-size:18px;font-weight:700;color:var(--karto-color-text-primary)">
            ${catalog.length === 0 ? bi("还没有添加游戏", "No Games Added Yet") : bi("没有匹配的游戏", "No Matching Games")}
          </div>
          ${catalog.length === 0
            ? `<button class="btn primary" data-action="add-games">${bi("添加游戏", "Add Games")}</button>`
            : `<button class="btn" data-action="reset-library-filters">${bi("查看全部游戏", "Show All Games")}</button>`
          }
        </div>
      ` : `
        <div class="library-grid" role="listbox" aria-label="${esc(bi("游戏库", "Game Library"))}">
          ${results.map((g) => {
            const tid = gameId(g);
            const isCur = tid === selTid;
            const isFav = state.isFavorite(g);
            const art = state.artworkById?.[tid];
            return `
              <button class="lib-card ${isCur ? "is-current" : ""}" data-action="choose-from-library" data-tid="${esc(tid)}">
                <div class="lib-card-art">
                  ${renderFoldArtwork(g, art, { compact: true }, esc)}
                  ${isCur ? `<span class="lib-card-current-pill">${bi("当前", "Current")}</span>` : ""}
                  ${isFav ? `<span class="lib-card-star" aria-label="${esc(bi("已收藏", "Favorite"))}">★</span>` : ""}
                </div>
                <div class="lib-card-title">${esc(gameDisplayTitle(g))}</div>
                <div style="padding:0 2px">${renderCompatChip(g.windowsCompat)}</div>
              </button>
            `;
          }).join("")}
        </div>
      `}
    </div>
  `;
}
