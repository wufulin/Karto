// Karto Windows 11 x64 Launcher Controller — state, IPC, keyboard/gamepad, drag-drop & preview bar.

import {
  IS_LIVE_TAURI,
  PREVIEW_ADB_PRESETS,
  availableEnginesForGame,
  cancelExportSession,
  createSaveSnapshot,
  exportSaveArchive,
  freeStorageParts,
  gameId,
  generateAndBackupKeystore,
  getAppSnapshot,
  importDroppedPaths,
  importKeystore,
  inspectGameSaves,
  inspectTurnipDriver,
  launchGameOnPhone,
  launchWindowsGame,
  listenBuildEvents,
  listenNativeDrop,
  matchGameArtwork,
  openPathPicker,
  openSaveDialog,
  openTurnipDriverPicker,
  previewSaveArchive,
  probeAdbDevices,
  probeHostAndToolchains,
  runtimeUpdate,
  pullPhoneSaves,
  pushSaveToPhone,
  recordExportCompletion,
  resolveLibraryArtwork,
  restoreSaveArchive,
  revealInExplorer,
  setAutomaticArtworkMatching,
  setGameFavorite,
  setPreviewPreset,
  setUiLanguage,
  startExportSession,
  surveyGameStorage,
} from "./bridge.js";
import {
  bi,
  gameDisplayTitle,
  getSystemLocale,
  getUiLanguage,
  initLanguage,
  setLocalLanguage,
} from "./i18n.js";
import {
  coverGradient,
  renderExportView,
  renderHomeView,
  renderLibraryOverview,
  renderModal,
  renderProgressView,
  renderTopBar,
} from "./views.js";

import { setupUpdates } from "./updates.js";

const updates = setupUpdates();
const state = {
  view: "home", // home | library | export | progress
  snapshot: null,
  adb: null,
  filter: "all",
  searchQuery: "",
  selectedTitleId: null,
  foldAnchor: 0,
  artworkById: {},
  refreshingArtworkId: null,
  autoMatchEpoch: 0,
  artworkEpochById: {},
  devicePopoverOpen: false,
  langPopoverOpen: false,
  moreMenuOpen: false,
  welcomeHovering: false,
  usbGuideExpanded: false,
  availableEngines: [],
  exportConfig: {
    windowsSelected: true,
    androidSelected: true,
    windowsEngine: null,
    androidExportOnly: false,
    externalRomfs: true,
    bundleTurnip: false,
    turnipDriver: null,
    turnipError: null,
    drawerOpen: false,
  },
  modal: null,
  session: null,
  previewEmpty: false,
  previewAdbKey: "ready",
  isFavorite(g) {
    return Boolean(g?.isFavorite);
  },
  get filteredGames() {
    const catalog = this.snapshot?.catalog || [];
    const q = this.searchQuery.trim().toLowerCase();
    return catalog.filter((g) => {
      if (this.filter === "favorites" && !this.isFavorite(g)) return false;
      if (this.filter === "win" && !(g.exportedPlatforms || []).includes("windowsX64")) return false;
      if (this.filter === "apk" && !(g.exportedPlatforms || []).includes("android")) return false;
      if (!q) return true;
      return (
        (g.title || "").toLowerCase().includes(q) ||
        (g.englishTitle || "").toLowerCase().includes(q) ||
        gameId(g).toLowerCase().includes(q)
      );
    });
  },
  get selectedGame() {
    const catalog = this.snapshot?.catalog || [];
    if (catalog.length === 0) return null;
    return catalog.find((g) => gameId(g) === this.selectedTitleId) || catalog[0];
  },
  get automaticArtworkMatching() {
    const pref = this.snapshot?.preferences?.automaticArtworkMatching;
    return pref === undefined || pref === null ? true : Boolean(pref);
  },
};

const elApp = document.getElementById("app");
const elTopbar = document.getElementById("topbar");
const elStage = document.getElementById("stage");
const elModal = document.getElementById("modal-root");
const elBackdrop = document.getElementById("backdrop");
const elScrim = document.getElementById("scrim");
const elPreviewBar = document.getElementById("preview-bar");
const elDropOverlay = document.getElementById("drop-overlay");
const elToast = document.getElementById("toast");

let toastTimer = null;
function showToast(msg) {
  elToast.textContent = msg;
  elToast.classList.remove("hidden");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => elToast.classList.add("hidden"), 3200);
}

function renderPreviewBar() {
  if (IS_LIVE_TAURI) {
    elPreviewBar.classList.add("hidden");
    document.body.classList.remove("has-preview-bar");
    return;
  }
  document.body.classList.add("has-preview-bar");
  elPreviewBar.classList.remove("hidden");
  elPreviewBar.innerHTML = `
    <span class="preview-tag">${bi("交互原型预览（离线示例数据）", "Interactive Preview (Offline Sample Data)")}</span>
    <span class="preview-group">
      <span>${bi("视图：", "View:")}</span>
      <button class="rv-btn ${!state.previewEmpty && state.view === "home" ? "on" : ""}" data-preview="home">Home</button>
      <button class="rv-btn ${state.previewEmpty ? "on" : ""}" data-preview="empty">${bi("空状态", "Empty")}</button>
      <button class="rv-btn ${state.view === "library" ? "on" : ""}" data-preview="library">${bi("游戏库", "Library")}</button>
      <button class="rv-btn ${state.view === "export" ? "on" : ""}" data-preview="export">${bi("出包页", "Export")}</button>
      <button class="rv-btn ${state.view === "progress" ? "on" : ""}" data-preview="progress">${bi("进度页", "Progress")}</button>
      <button class="rv-btn ${state.modal?.kind === "keystore" ? "on" : ""}" data-preview="keystore">${bi("D-004 密钥", "D-004 Key")}</button>
      <button class="rv-btn ${state.modal?.kind === "saves" ? "on" : ""}" data-preview="saves">${bi("存档中心", "Saves")}</button>
      <button class="rv-btn ${state.modal?.kind === "storage" ? "on" : ""}" data-preview="storage">${bi("释放空间", "Free Space")}</button>
    </span>
    <span class="preview-group">
      <span>ADB:</span>
      <select id="preview-adb-select">
        ${Object.keys(PREVIEW_ADB_PRESETS).map((k) => `<option value="${k}" ${state.previewAdbKey === k ? "selected" : ""}>${k}</option>`).join("")}
      </select>
    </span>
  `;
}

function render() {
  updates.refresh();
  renderPreviewBar();
  const immersive = state.view === "home";
  elApp.classList.toggle("is-immersive", immersive);

  const sel = state.selectedGame;
  if (!immersive && sel) {
    const art = state.artworkById[gameId(sel)];
    const artUrl = art?.bannerDataUrl || art?.coverDataUrl;
    if (artUrl) {
      const focusPct = Math.round((art.coverFocus ?? 0.5) * 100);
      elBackdrop.style.background = "#0b0d12";
      elBackdrop.style.backgroundImage = `url("${artUrl}")`;
      elBackdrop.style.backgroundSize = "cover";
      elBackdrop.style.backgroundPosition = `${focusPct}% center`;
    } else {
      elBackdrop.style.backgroundImage = "";
      elBackdrop.style.background = coverGradient(sel);
    }
    elBackdrop.classList.add("visible");
    elScrim.classList.add("visible");
  } else {
    elBackdrop.classList.remove("visible");
    elScrim.classList.remove("visible");
  }

  const activeEl = document.activeElement;
  const keepSearchFocus = activeEl && activeEl.id === "search-input";
  const caretPos = keepSearchFocus ? activeEl.selectionStart : null;

  elTopbar.innerHTML = renderTopBar(state);

  if (state.view === "home") {
    elStage.innerHTML = renderHomeView(state);
  } else if (state.view === "library") {
    elStage.innerHTML = renderLibraryOverview(state);
  } else if (state.view === "export") {
    elStage.innerHTML = renderExportView(state);
  } else if (state.view === "progress") {
    elStage.innerHTML = renderProgressView(state);
  }

  if (keepSearchFocus) {
    const input = document.getElementById("search-input");
    if (input) {
      input.focus();
      if (caretPos !== null) input.setSelectionRange(caretPos, caretPos);
    }
  }

  if (state.modal) {
    elModal.innerHTML = renderModal(state);
    elModal.classList.remove("hidden");
  } else {
    elModal.innerHTML = "";
    elModal.classList.add("hidden");
  }
}

async function loadLibraryArtwork(autoFetch = true) {
  try {
    state.artworkById = (await resolveLibraryArtwork()) || {};
  } catch {
    state.artworkById = {};
  }
  render();

  if (!autoFetch || !state.automaticArtworkMatching || !IS_LIVE_TAURI) return;
  const batchEpoch = ++state.autoMatchEpoch;
  const catalog = state.snapshot?.catalog || [];
  for (const entry of catalog) {
    if (batchEpoch !== state.autoMatchEpoch || !state.automaticArtworkMatching) break;
    const tid = gameId(entry);
    const cur = state.artworkById[tid];
    if (!cur || !cur.needsFetch || cur.selectionMode !== "auto") continue;
    const titleEpoch = (state.artworkEpochById[tid] || 0) + 1;
    state.artworkEpochById[tid] = titleEpoch;
    try {
      const updated = await matchGameArtwork(tid, false);
      if (
        updated
        && batchEpoch === state.autoMatchEpoch
        && state.artworkEpochById[tid] === titleEpoch
        && state.automaticArtworkMatching
      ) {
        state.artworkById[tid] = updated;
        render();
      }
    } catch {}
  }
}

async function hydrate() {
  if (!IS_LIVE_TAURI) {
    initLanguage(null, false);
  }
  state.snapshot = await getAppSnapshot();
  if (IS_LIVE_TAURI) {
    initLanguage(state.snapshot?.preferences?.uiLanguage || "system", true);
  }
  state.adb = await probeAdbDevices();
  if (!state.selectedTitleId && state.snapshot.catalog?.length) {
    state.selectedTitleId = gameId(state.snapshot.catalog[0]);
  }
  render();
  await loadLibraryArtwork(true);
}

async function switchLanguage(lang) {
  state.langPopoverOpen = false;
  const prevPref = getUiLanguage();
  setLocalLanguage(lang, !IS_LIVE_TAURI);
  try {
    state.snapshot = await setUiLanguage(lang, getSystemLocale(), true);
  } catch (err) {
    setLocalLanguage(prevPref, !IS_LIVE_TAURI);
    showToast(bi(`切换语言失败：${err?.message || err}`, `Failed to switch language: ${err?.message || err}`));
    render();
    return;
  }
  state.adb = await probeAdbDevices();
  state.artworkById = (await resolveLibraryArtwork()) || {};
  const game = state.selectedGame;
  if (game && state.view === "export") {
    state.availableEngines = await availableEnginesForGame(gameId(game), game.switchGeneration);
  }
  if (game && state.modal?.kind === "storage") {
    const prevSel = state.modal.selectedParts || new Set();
    const survey = await surveyGameStorage(game);
    state.modal = { kind: "storage", survey, selectedParts: prevSel };
  } else if (game && state.modal?.kind === "saves") {
    await openSaveCenterModal(false);
    return;
  } else if (game && state.modal?.kind === "preflight") {
    await openPreflight();
    return;
  }
  render();
}

async function openExportPage() {
  const game = state.selectedGame;
  if (!game) return;
  state.availableEngines = await availableEnginesForGame(gameId(game), game.switchGeneration);
  const readyWin = state.availableEngines.find(
    (e) => e.availability === "readyForW0W1" || e.availability === "readyForW2"
  );
  state.exportConfig = {
    windowsSelected: Boolean(readyWin),
    androidSelected: true,
    windowsEngine: game.windowsEngine || readyWin?.id || null,
    androidExportOnly: state.adb?.kind !== "ready" && state.adb?.kind !== "multipleDevices",
    externalRomfs: (game.totalSizeBytes || 0) >= 2 * 1024 ** 3,
    bundleTurnip: false,
    turnipDriver: null,
    turnipError: null,
    drawerOpen: false,
  };
  state.view = "export";
  state.devicePopoverOpen = false;
  state.langPopoverOpen = false;
  state.moreMenuOpen = false;
  render();
}

function selectAdjacentGame(delta) {
  const catalog = state.snapshot?.catalog || [];
  if (catalog.length < 2) return;
  const idx = Math.max(0, catalog.findIndex((g) => gameId(g) === gameId(state.selectedGame)));
  const next = (idx + delta + catalog.length) % catalog.length;
  state.selectedTitleId = gameId(catalog[next]);
  state.moreMenuOpen = false;
  render();
}

async function openPreflight() {
  const game = state.selectedGame;
  if (!game) return;
  const cfg = state.exportConfig;
  const report = await probeHostAndToolchains(cfg.windowsSelected, cfg.androidSelected, cfg.windowsEngine);
  const items = [...(report.components || [])];

  const needsKeys = Boolean(game.requiresProdKeys);
  if (game.switchGeneration === "switch2") {
    items.push({
      id: "keys",
      name: bi("游戏密钥（Switch 2）", "Game Keys (Switch 2)"),
      isReady: true,
      detail: bi("Switch 2 游戏免 prod.keys，直接通过", "Switch 2 titles do not require prod.keys"),
    });
  } else if (needsKeys) {
    const ok = Boolean(state.snapshot?.prodKeys?.isValid);
    items.push({
      id: "keys",
      name: bi("Switch 1 密钥 (prod.keys)", "Switch 1 Keys (prod.keys)"),
      isReady: ok,
      detail: ok ? state.snapshot.prodKeys.summary : bi("请先导入自有 Switch 的 prod.keys", "Import prod.keys dumped from your own Switch first"),
    });
  }

  if (cfg.androidSelected && !cfg.androidExportOnly) {
    const ok = state.adb?.kind === "ready" || state.adb?.kind === "multipleDevices";
    items.push({
      id: "adb-auth",
      name: bi("Android 设备连接与授权", "Android Device Connection & Authorization"),
      isReady: ok,
      detail: ok ? state.adb.message : bi("未检测到已授权设备（可切为「只导出文件」或连接手机）", "No authorized device found (switch to Export Files Only or connect your phone)"),
    });
  }

  state.modal = { kind: "preflight", items };
  render();
}

async function proceedAfterPreflight() {
  const cfg = state.exportConfig;
  const ksReady = Boolean(state.snapshot?.keystoreStatus?.canProceedWithAndroidExport);
  if (cfg.androidSelected && !ksReady) {
    state.modal = { kind: "keystore", importAck: false, backupDone: false, backupHint: "" };
    render();
    return;
  }
  state.modal = null;
  await launchExportSession();
}

function milestonesForPlatform(plat) {
  return plat === "windowsX64"
    ? [
        { kind: "checkProfileAndExtract", badge: "①", state: "running", detailKey: "preparing", detailText: "" },
        { kind: "rewriteOrLiftCode", badge: "②", state: "pending", detailKey: null, detailText: "" },
        { kind: "translateShaders", badge: "③", state: "pending", detailKey: null, detailText: "" },
        { kind: "linkAndPackage", badge: "④", state: "pending", detailKey: null, detailText: "" },
      ]
    : [
        { kind: "checkProfileAndExtract", badge: "①", state: "running", detailKey: "preparing", detailText: "" },
        { kind: "rewriteOrLiftCode", badge: "②", state: "pending", detailKey: null, detailText: "" },
        { kind: "translateShaders", badge: "③", state: "pending", detailKey: null, detailText: "" },
        { kind: "linkAndPackage", badge: "④", state: "pending", detailKey: null, detailText: "" },
        { kind: "installAndPushData", badge: "⑤", state: "pending", detailKey: null, detailText: "" },
      ];
}

function isExportRunning() {
  return Boolean(
    state.session
    && !state.session.finished
    && !state.session.failure
    && !state.session.cancelled
  );
}

function warnExportBusy() {
  showToast(bi("出包进行中，请先等待完成或取消当前任务", "An export is in progress — wait for it to finish or cancel it first"));
  if (state.view !== "progress") {
    state.view = "progress";
    render();
  }
}

let exportSessionSeq = 0;
let exportStarting = false;

function resolveSharedSourcePath(game) {
  const list = game?.sourcePaths || [];
  if (list.length === 0) return "";
  if (list.length === 1) return list[0];
  const dirs = list.map((p) => p.replace(/[\\/][^\\/]+$/, ""));
  const firstDir = dirs[0];
  if (firstDir && dirs.every((d) => d.toLowerCase() === firstDir.toLowerCase())) {
    return firstDir;
  }
  return list[0];
}

let elapsedTimer = null;
function stopElapsedTimer() {
  if (elapsedTimer) {
    clearInterval(elapsedTimer);
    elapsedTimer = null;
  }
}

async function launchExportSession() {
  if (isExportRunning() || exportStarting) {
    warnExportBusy();
    return;
  }
  const game = state.selectedGame;
  if (!game) return;
  const tid = gameId(game);
  const title = gameDisplayTitle(game);
  const cfg = state.exportConfig;
  const platforms = [];
  if (cfg.windowsSelected) platforms.push("windowsX64");
  if (cfg.androidSelected) platforms.push("android");
  if (platforms.length === 0) return;

  const statusByPlatform = {};
  for (const p of platforms) statusByPlatform[p] = "pending";
  statusByPlatform[platforms[0]] = "running";

  const sessionId = `exp-${++exportSessionSeq}-${Date.now()}`;
  const milestones = milestonesForPlatform(platforms[0]);
  const startedAt = Date.now();
  stopElapsedTimer();

  const nextSession = {
    sessionId,
    titleId: tid,
    game: { ...game },
    gameTitle: title,
    platforms,
    activePlatform: platforms[0],
    statusByPlatform,
    startedAt,
    elapsedSeconds: 0,
    isPreview: !IS_LIVE_TAURI,
    percent: IS_LIVE_TAURI ? 4 : 100,
    customSubline: "",
    milestones,
    logs: [],
    logsOpen: false,
    failure: null,
    cancelled: false,
    finished: !IS_LIVE_TAURI,
    outputs: {
      windowsX64: `exports\\windows\\${IS_LIVE_TAURI ? game.title : title}`,
      android: `exports\\android\\${tid}`,
    },
  };

  if (!IS_LIVE_TAURI) {
    for (const p of platforms) nextSession.statusByPlatform[p] = "done";
    for (const m of nextSession.milestones) {
      m.state = "done";
      m.detailKey = "sampleDone";
      m.detailText = "";
    }
    state.session = nextSession;
    state.view = "progress";
    render();
    return;
  }

  exportStarting = true;
  state.session = nextSession;
  state.view = "progress";
  elapsedTimer = setInterval(() => {
    if (!state.session || state.session.sessionId !== sessionId || !isExportRunning()) {
      stopElapsedTimer();
      return;
    }
    state.session.elapsedSeconds = Math.max(0, Math.floor((Date.now() - state.session.startedAt) / 1000));
    if (state.view === "progress") render();
  }, 1000);
  render();

  try {
    const blockedByMali = state.adb?.device?.gpuVendor === "mali" && !cfg.androidExportOnly;
    const turnipPath = !blockedByMali && cfg.bundleTurnip && cfg.turnipDriver ? cfg.turnipDriver.sourcePath : null;
    await startExportSession({
      titleId: tid,
      displayName: game.title,
      sourcePath: resolveSharedSourcePath(game),
      switchGeneration: game.switchGeneration,
      requiresProdKeys: Boolean(game.requiresProdKeys),
      platforms,
      windowsEngine: cfg.windowsEngine,
      androidExportOnly: cfg.androidExportOnly,
      androidExternalRomfs: cfg.externalRomfs,
      androidTurnipDriverPath: turnipPath,
      targetDeviceSerial: state.adb?.device?.serial || null,
      targetDeviceName: state.adb?.device?.displayName || null,
      exportRootDir: null,
      experimentalBuild: false,
    }, sessionId);
  } catch (err) {
    if (state.session?.sessionId === sessionId) {
      stopElapsedTimer();
      state.session.failure = {
        kind: "startFailed",
        headline: bi("无法启动出包任务", "Unable to start export job"),
        detail: String(err?.message || err),
        primaryActionTitle: bi("重试", "Retry"),
      };
      state.session.statusByPlatform[platforms[0]] = "failed";
      render();
    }
  } finally {
    exportStarting = false;
  }
}

async function openStorageModal() {
  const game = state.selectedGame;
  if (!game) return;
  const survey = await surveyGameStorage(game);
  state.modal = { kind: "storage", survey, selectedParts: new Set() };
  render();
}

async function openSaveCenterModal(preserveBanners = false) {
  const game = state.selectedGame;
  if (!game) return;
  const overview = await inspectGameSaves(gameId(game));
  const prev = preserveBanners && state.modal?.kind === "saves" ? state.modal : {};
  state.modal = {
    kind: "saves",
    overview,
    snapshots: overview.snapshots || [],
    pendingPreview: prev.pendingPreview || null,
    restoreTargetSlot: prev.restoreTargetSlot || "droidplayShared",
    bannerOk: prev.bannerOk || null,
    phoneHint: prev.phoneHint || null,
    bannerErr: prev.bannerErr || null,
  };
  render();
}

// Event delegation
document.addEventListener("click", async (ev) => {
  const previewBtn = ev.target.closest("[data-preview]");
  if (previewBtn) {
    const mode = previewBtn.dataset.preview;
    state.previewEmpty = mode === "empty";
    state.modal = null;
    state.devicePopoverOpen = false;
    state.langPopoverOpen = false;
    state.moreMenuOpen = false;
    if (mode === "home" || mode === "empty") state.view = "home";
    else if (mode === "library") state.view = "library";
    else if (mode === "export") await openExportPage();
    else if (mode === "progress") await launchExportSession();
    else if (mode === "keystore") state.modal = { kind: "keystore", importAck: false, backupDone: false };
    else if (mode === "saves") await openSaveCenterModal();
    else if (mode === "storage") await openStorageModal();
    render();
    return;
  }

  const target = ev.target.closest("[data-action]");
  if (!target) {
    if ((state.devicePopoverOpen || state.langPopoverOpen || state.moreMenuOpen) && !ev.target.closest(".pill-wrap")) {
      state.devicePopoverOpen = false;
      state.langPopoverOpen = false;
      state.moreMenuOpen = false;
      render();
    }
    return;
  }
  const action = target.dataset.action;

  const allowedDuringExport = new Set([
    "check-updates",
    "cancel-build",
    "toggle-logs",
    "copy-diag",
    "toggle-lang-popover",
    "set-language",
    "toggle-device-popover",
    "toggle-usb-guide",
    "refresh-adb",
    "reveal-path",
  ]);
  if ((isExportRunning() || exportStarting) && !allowedDuringExport.has(action)) {
    warnExportBusy();
    return;
  }

  try {
    switch (action) {
      case "runtime-open":
        state.modal = { kind: "runtime" };
        render();
        break;
      case "runtime-check":
      case "runtime-install":
      case "runtime-rollback": {
        if (state.modal?.pending) break;
        const id = state.modal?.offer?.id;
        const modal = { kind: "runtime", pending: true, message: bi("正在验证运行时…", "Verifying runtime…") };
        state.modal = modal;
        render();
        try {
          const offer = await runtimeUpdate(action.slice(8), id);
          if (!offer) {
            state.snapshot = await getAppSnapshot();
            showToast(state.snapshot.runtimeRebuild
              ? bi("重新出包可使用已切换的引擎", "Export again to use the selected engine")
              : bi("已切换运行时", "Runtime switched"));
          }
          if (state.modal === modal) state.modal = offer ? { kind: "runtime", offer } : null;
        } catch (err) {
          if (state.modal === modal) state.modal = { kind: "runtime", message: String(err?.message || err) };
        }
        render();
        break;
      }
      case "check-updates":
        state.langPopoverOpen = state.devicePopoverOpen = state.moreMenuOpen = false;
        render();
        updates.check();
        break;
      case "go-home":
        state.view = "home";
        state.modal = null;
        state.devicePopoverOpen = false;
        state.langPopoverOpen = false;
        state.moreMenuOpen = false;
        render();
        break;
      case "open-library":
        state.view = "library";
        state.previewEmpty = false;
        state.devicePopoverOpen = false;
        state.langPopoverOpen = false;
        state.moreMenuOpen = false;
        render();
        break;
      case "open-library-search":
        state.view = "library";
        state.previewEmpty = false;
        state.devicePopoverOpen = false;
        state.langPopoverOpen = false;
        state.moreMenuOpen = false;
        render();
        document.getElementById("search-input")?.focus();
        break;
      case "choose-from-library":
        state.selectedTitleId = target.dataset.tid;
        state.view = "home";
        state.moreMenuOpen = false;
        render();
        break;
      case "clear-search":
        state.searchQuery = "";
        render();
        document.getElementById("search-input")?.focus();
        break;
      case "reset-library-filters":
        state.searchQuery = "";
        state.filter = "all";
        render();
        break;
      case "set-filter":
        state.filter = target.dataset.filter;
        render();
        break;
      case "select-game":
        state.selectedTitleId = target.dataset.tid;
        state.moreMenuOpen = false;
        render();
        break;
      case "prev-game":
        selectAdjacentGame(-1);
        break;
      case "next-game":
        selectAdjacentGame(1);
        break;
      case "jump-pager": {
        const catalog = state.snapshot?.catalog || [];
        if (catalog.length < 2) break;
        const rect = target.getBoundingClientRect();
        const frac = Math.min(1, Math.max(0, (ev.clientX - rect.left) / Math.max(1, rect.width)));
        const idx = Math.min(catalog.length - 1, Math.round(frac * (catalog.length - 1)));
        state.selectedTitleId = gameId(catalog[idx]);
        state.moreMenuOpen = false;
        render();
        break;
      }
      case "toggle-more-menu":
        state.devicePopoverOpen = false;
        state.langPopoverOpen = false;
        state.moreMenuOpen = !state.moreMenuOpen;
        render();
        break;
      case "toggle-favorite": {
        const game = state.selectedGame;
        if (!game) break;
        const tid = gameId(game);
        const nextFav = !state.isFavorite(game);
        const updated = await setGameFavorite(tid, nextFav);
        if (Array.isArray(updated) && state.snapshot) {
          state.snapshot.catalog = updated;
        } else {
          game.isFavorite = nextFav;
        }
        render();
        break;
      }
      case "copy-title-id": {
        const tid = target.dataset.tid || (state.selectedGame ? gameId(state.selectedGame) : "");
        if (tid) {
          await navigator.clipboard?.writeText(tid).catch(() => {});
          showToast(bi(`已复制 TitleID：${tid}`, `Copied TitleID: ${tid}`));
        }
        state.moreMenuOpen = false;
        render();
        break;
      }
      case "play-on-phone": {
        const game = state.selectedGame;
        if (!game) break;
        const hasApk = (game.exportedPlatforms || []).includes("android");
        const serial = state.adb?.device?.serial;
        if (hasApk && serial && (state.adb?.kind === "ready" || state.adb?.kind === "multipleDevices")) {
          const ok = await launchGameOnPhone(gameId(game), serial);
          showToast(ok
            ? bi(`已在手机启动 ${gameDisplayTitle(game)}`, `Launched ${gameDisplayTitle(game)} on phone`)
            : bi("无法启动手机游戏，请检查锁屏状态", "Unable to launch game on phone; check if screen is unlocked"));
        } else {
          await openExportPage();
          state.exportConfig.windowsSelected = false;
          state.exportConfig.androidSelected = true;
          render();
        }
        break;
      }
      case "toggle-device-popover":
        state.langPopoverOpen = false;
        state.moreMenuOpen = false;
        state.devicePopoverOpen = !state.devicePopoverOpen;
        render();
        break;
      case "toggle-lang-popover":
        state.devicePopoverOpen = false;
        state.moreMenuOpen = false;
        state.langPopoverOpen = !state.langPopoverOpen;
        render();
        break;
      case "set-language":
        await switchLanguage(target.dataset.lang);
        break;
      case "toggle-usb-guide":
        state.usbGuideExpanded = !state.usbGuideExpanded;
        render();
        break;
      case "refresh-adb":
        state.adb = await probeAdbDevices();
        showToast(bi("已刷新 Android 设备状态", "Refreshed Android device status"));
        render();
        break;
      case "add-games":
      case "add-games-files": {
        const picked = await openPathPicker(action === "add-games");
        if (picked) {
          const list = Array.isArray(picked) ? picked : [picked];
          const res = await importDroppedPaths(list);
          state.snapshot.catalog = res.catalog;
          state.previewEmpty = false;
          showToast(bi(`已导入 ${res.importedCount} 款游戏`, `Imported ${res.importedCount} game(s)`));
          await loadLibraryArtwork(true);
        } else if (!IS_LIVE_TAURI) {
          state.previewEmpty = false;
          showToast(bi("原型模式已加载示例游戏库", "Sample library loaded in preview mode"));
          render();
        }
        break;
      }
      case "refresh-artwork": {
        const game = state.selectedGame;
        if (!game) break;
        const tid = gameId(game);
        const cur = state.artworkById[tid];
        if (cur && (cur.selectionMode === "pinnedOnline" || cur.selectionMode === "customLocal")) {
          showToast(bi("当前封面已由用户锁定，不会被自动刷新覆盖", "This cover is locked and will not be overwritten by auto-refresh"));
          break;
        }
        const epoch = (state.artworkEpochById[tid] || 0) + 1;
        state.artworkEpochById[tid] = epoch;
        state.refreshingArtworkId = tid;
        render();
        try {
          const updated = await matchGameArtwork(tid, true);
          if (state.artworkEpochById[tid] === epoch) {
            state.artworkById[tid] = updated;
            showToast(updated?.bannerDataUrl || updated?.coverDataUrl
              ? bi(`已更新封面（${updated.sourceLabel || "官方高清"}）`, `Cover updated (${updated.sourceLabel || "Official HD"})`)
              : bi("未获取到更优封面，已保留当前展示", "No better cover found; kept current artwork"));
          }
        } finally {
          if (state.refreshingArtworkId === tid) state.refreshingArtworkId = null;
          render();
        }
        break;
      }
      case "toggle-auto-artwork": {
        const next = !state.automaticArtworkMatching;
        const prefs = await setAutomaticArtworkMatching(next);
        if (!state.snapshot.preferences) state.snapshot.preferences = {};
        state.snapshot.preferences.automaticArtworkMatching = prefs?.automaticArtworkMatching ?? next;
        state.autoMatchEpoch++;
        showToast(next
          ? bi("已开启自动匹配高清封面", "Automatic HD cover matching enabled")
          : bi("已关闭自动匹配（保留现有缓存与已锁定封面）", "Automatic cover matching disabled (existing cache & locked covers preserved)"));
        render();
        if (next) {
          await loadLibraryArtwork(true);
        }
        break;
      }
      case "pick-prod-keys": {
        const picked = await openPathPicker(false);
        if (picked) {
          const list = Array.isArray(picked) ? picked : [picked];
          const res = await importDroppedPaths(list);
          if (res.prodKeysResult) state.snapshot.prodKeys = res.prodKeysResult;
          showToast(bi("prod.keys 已校验并安全保存", "prod.keys validated and saved securely"));
          render();
        } else if (!IS_LIVE_TAURI) {
          setPreviewPreset({ prodKeysValid: true });
          await hydrate();
          showToast(bi("示例模式：prod.keys 已就绪", "Preview: prod.keys ready"));
        }
        break;
      }
      case "open-export":
        await openExportPage();
        break;
      case "toggle-platform":
        if (target.dataset.platform === "windows") state.exportConfig.windowsSelected = !state.exportConfig.windowsSelected;
        if (target.dataset.platform === "android") state.exportConfig.androidSelected = !state.exportConfig.androidSelected;
        render();
        break;
      case "set-android-mode":
        state.exportConfig.androidExportOnly = target.dataset.mode === "export";
        render();
        break;
      case "toggle-drawer":
        state.exportConfig.drawerOpen = !state.exportConfig.drawerOpen;
        render();
        break;
      case "select-win-engine":
        state.exportConfig.windowsEngine = target.dataset.engine;
        render();
        break;
      case "toggle-romfs":
        state.exportConfig.externalRomfs = !state.exportConfig.externalRomfs;
        render();
        break;
      case "toggle-turnip": {
        const next = !state.exportConfig.bundleTurnip;
        state.exportConfig.bundleTurnip = next;
        if (next && !state.exportConfig.turnipDriver) {
          const picked = await openTurnipDriverPicker();
          if (picked) {
            try {
              const path = Array.isArray(picked) ? picked[0] : picked;
              state.exportConfig.turnipDriver = await inspectTurnipDriver(path);
              state.exportConfig.turnipError = null;
            } catch (err) {
              state.exportConfig.turnipError = String(err);
            }
          }
        }
        render();
        break;
      }
      case "pick-turnip-driver": {
        const picked = await openTurnipDriverPicker();
        if (picked) {
          try {
            const path = Array.isArray(picked) ? picked[0] : picked;
            state.exportConfig.turnipDriver = await inspectTurnipDriver(path);
            state.exportConfig.turnipError = null;
            state.exportConfig.bundleTurnip = true;
            showToast(bi("已验证并载入 Turnip 自定义驱动", "Validated and loaded custom Turnip driver"));
          } catch (err) {
            state.exportConfig.turnipError = String(err);
          }
          render();
        }
        break;
      }
      case "clear-turnip-driver":
        state.exportConfig.turnipDriver = null;
        state.exportConfig.turnipError = null;
        state.exportConfig.bundleTurnip = false;
        render();
        break;
      case "run-preflight":
        await openPreflight();
        break;
      case "confirm-preflight":
        await proceedAfterPreflight();
        break;
      case "close-modal":
        state.modal = null;
        render();
        break;
      case "gen-keystore": {
        const st = await generateAndBackupKeystore(target.dataset.dir, target.dataset.label);
        state.snapshot.keystoreStatus = st;
        state.modal.backupDone = st.canProceedWithAndroidExport;
        state.modal.backupHint = st.backupLocationHint;
        showToast(bi("专属签名密钥已生成并完成 SHA-256 备份核验", "Signing key generated and SHA-256 backup verified"));
        render();
        break;
      }
      case "toggle-import-ack":
        state.modal.importAck = !state.modal.importAck;
        render();
        break;
      case "import-keystore-btn": {
        const picked = await openPathPicker(false);
        const path = Array.isArray(picked) ? picked[0] : picked || "karto-user.p12";
        const st = await importKeystore(path, Boolean(state.modal.importAck));
        state.snapshot.keystoreStatus = st;
        state.modal.backupDone = st.canProceedWithAndroidExport;
        state.modal.backupHint = st.backupLocationHint;
        showToast(bi("签名密钥已导入并确认外部备份", "Signing key imported and backup confirmed"));
        render();
        break;
      }
      case "continue-after-keystore":
        state.modal = null;
        await launchExportSession();
        break;
      case "cancel-build":
        await cancelExportSession();
        stopElapsedTimer();
        if (state.session) {
          state.session.cancelled = true;
        }
        showToast(bi("已取消当前出包任务", "Export job cancelled"));
        state.view = "home";
        render();
        break;
      case "retry-build":
        await launchExportSession();
        break;
      case "toggle-logs":
        state.session.logsOpen = !state.session.logsOpen;
        render();
        break;
      case "copy-diag":
        await navigator.clipboard?.writeText((state.session?.logs || ["Karto diagnostic summary"]).join("\n")).catch(() => {});
        showToast(bi("已复制脱敏诊断摘要", "Copied sanitized diagnostic summary"));
        break;
      case "open-storage-current":
        state.devicePopoverOpen = false;
        state.langPopoverOpen = false;
        state.moreMenuOpen = false;
        await openStorageModal();
        break;
      case "toggle-storage-part": {
        const part = target.dataset.part;
        if (state.modal.selectedParts.has(part)) state.modal.selectedParts.delete(part);
        else state.modal.selectedParts.add(part);
        render();
        break;
      }
      case "execute-free-storage": {
        const ids = [...state.modal.selectedParts];
        await freeStorageParts(state.selectedGame, ids);
        showToast(bi("已安全释放空间（保留所有存档、密钥与已锁定封面）", "Space freed safely (saves, signing keys, and locked covers preserved)"));
        state.modal = null;
        if (ids.includes("coverCache")) {
          await loadLibraryArtwork(true);
        } else {
          render();
        }
        break;
      }
      case "open-save-center":
        state.devicePopoverOpen = false;
        state.langPopoverOpen = false;
        state.moreMenuOpen = false;
        await openSaveCenterModal();
        break;
      case "save-refresh":
        await openSaveCenterModal(false);
        showToast(bi("已刷新本地与手机存档状态", "Refreshed local and phone save status"));
        break;
      case "save-snapshot": {
        const game = state.selectedGame;
        const snap = await createSaveSnapshot(gameId(game), game.title, target.dataset.slot);
        state.modal.bannerOk = bi(`已创建本地快照：${snap.fileName}`, `Created local snapshot: ${snap.fileName}`);
        state.modal.bannerErr = null;
        await openSaveCenterModal(true);
        break;
      }
      case "save-export-slot": {
        const game = state.selectedGame;
        const tid = gameId(game);
        const slot = target.dataset.slot || "droidplayShared";
        const dest = await openSaveDialog(`${tid}-win-save.zip`);
        if (dest) {
          const n = await exportSaveArchive(tid, game.title, slot, dest);
          state.modal.bannerOk = bi(`已导出 ${n} 个存档文件至 ${dest}`, `Exported ${n} save file(s) to ${dest}`);
          state.modal.bannerErr = null;
          render();
        } else if (!IS_LIVE_TAURI) {
          state.modal.bannerOk = bi("示例模式：已导出跨端通用存档 .zip", "Preview: Exported portable save archive .zip");
          render();
        }
        break;
      }
      case "save-pick-import": {
        const game = state.selectedGame;
        const tid = gameId(game);
        const picked = await openPathPicker(false);
        const p = Array.isArray(picked) ? picked[0] : picked || (!IS_LIVE_TAURI ? `${tid}-mac-save.zip` : null);
        if (p) {
          state.modal.pendingPreview = await previewSaveArchive(p, tid);
          state.modal.bannerErr = null;
          render();
        }
        break;
      }
      case "save-preview-path": {
        const game = state.selectedGame;
        state.modal.pendingPreview = await previewSaveArchive(target.dataset.path, gameId(game));
        state.modal.bannerErr = null;
        render();
        break;
      }
      case "save-clear-preview":
        state.modal.pendingPreview = null;
        render();
        break;
      case "save-set-target":
        state.modal.restoreTargetSlot = target.dataset.slot;
        render();
        break;
      case "save-confirm-restore": {
        const game = state.selectedGame;
        const prev = state.modal.pendingPreview;
        if (!prev) break;
        const rep = await restoreSaveArchive(gameId(game), game.title, prev.archivePath, state.modal.restoreTargetSlot);
        state.modal.pendingPreview = null;
        state.modal.bannerOk = rep.message;
        state.modal.bannerErr = null;
        await openSaveCenterModal(true);
        break;
      }
      case "save-pull-phone": {
        const game = state.selectedGame;
        const tid = gameId(game);
        const serial = state.modal.overview?.phoneSerial;
        if (!serial) break;
        const rep = await pullPhoneSaves(tid, serial);
        state.modal.bannerOk = rep.message;
        state.modal.bannerErr = null;
        if (rep.latestArchivePath) {
          state.modal.pendingPreview = await previewSaveArchive(rep.latestArchivePath, tid);
        }
        await openSaveCenterModal(true);
        break;
      }
      case "save-push-phone": {
        const game = state.selectedGame;
        const serial = state.modal.overview?.phoneSerial;
        if (!serial) break;
        const rep = await pushSaveToPhone(gameId(game), game.title, serial, target.dataset.slot, null);
        state.modal.bannerOk = rep.message;
        state.modal.phoneHint = rep.phoneStepsHint;
        state.modal.bannerErr = null;
        await openSaveCenterModal(true);
        break;
      }
      case "save-push-archive": {
        const game = state.selectedGame;
        const serial = state.modal.overview?.phoneSerial;
        if (!serial) break;
        const rep = await pushSaveToPhone(gameId(game), game.title, serial, null, target.dataset.path);
        state.modal.bannerOk = rep.message;
        state.modal.phoneHint = rep.phoneStepsHint;
        state.modal.bannerErr = null;
        await openSaveCenterModal(true);
        break;
      }
      case "save-launch-phone": {
        const game = state.selectedGame;
        const serial = state.modal.overview?.phoneSerial;
        if (serial) {
          const ok = await launchGameOnPhone(gameId(game), serial);
          showToast(ok
            ? bi(`已在手机启动 ${gameDisplayTitle(game)}`, `Launched ${gameDisplayTitle(game)} on phone`)
            : bi("无法启动手机游戏，请检查锁屏状态", "Unable to launch game on phone; check if screen is unlocked"));
        }
        break;
      }
      case "launch-win": {
        const reqTid = target.dataset.tid;
        const targetGame = (reqTid && (state.snapshot?.catalog || []).find((g) => gameId(g) === reqTid))
          || state.selectedGame;
        if (targetGame?.windowsExePath) {
          await launchWindowsGame(targetGame.windowsExePath, gameId(targetGame));
          showToast(bi(`正在启动 ${gameDisplayTitle(targetGame)}`, `Launching ${gameDisplayTitle(targetGame)}`));
        } else {
          showToast(bi("尚未构建 Windows .exe，请先点击「出包…」", "Windows .exe not built yet; click Export… first"));
        }
        break;
      }
      case "reveal-path":
        if (target.dataset.path) await revealInExplorer(target.dataset.path);
        break;
    }
  } catch (err) {
    showToast(bi(`操作失败：${err?.message || err}`, `Action failed: ${err?.message || err}`));
  }
});

document.addEventListener("input", (ev) => {
  if (ev.target?.id === "search-input") {
    state.searchQuery = ev.target.value;
    render();
  }
});

document.addEventListener("change", async (ev) => {
  if (ev.target?.id === "preview-adb-select") {
    state.previewAdbKey = ev.target.value;
    setPreviewPreset({ adbPreset: state.previewAdbKey });
    state.adb = await probeAdbDevices();
    render();
  }
});

// Keyboard navigation (←/→ turn Fold pages, Ctrl+F Library Search, Enter primary action, Escape back)
document.addEventListener("keydown", (ev) => {
  if ((ev.ctrlKey || ev.metaKey) && ev.key.toLowerCase() === "f") {
    ev.preventDefault();
    if (isExportRunning() || exportStarting) {
      warnExportBusy();
      return;
    }
    state.view = "library";
    state.previewEmpty = false;
    state.moreMenuOpen = false;
    render();
    document.getElementById("search-input")?.focus();
    return;
  }
  if (ev.key === "Escape") {
    if (state.langPopoverOpen || state.devicePopoverOpen || state.moreMenuOpen) {
      state.langPopoverOpen = false;
      state.devicePopoverOpen = false;
      state.moreMenuOpen = false;
      render();
      return;
    }
    if (state.modal) { state.modal = null; render(); return; }
    if (!isExportRunning() && (state.view === "export" || state.view === "library")) { state.view = "home"; render(); return; }
  }
  if (isExportRunning() || exportStarting) return;
  if (document.activeElement?.tagName === "INPUT") return;
  if (state.view === "home" && !state.modal) {
    if (ev.key === "ArrowRight") {
      selectAdjacentGame(1);
    } else if (ev.key === "ArrowLeft") {
      selectAdjacentGame(-1);
    } else if (ev.key === "Enter") {
      const sel = state.selectedGame;
      if (sel?.windowsExePath) {
        launchWindowsGame(sel.windowsExePath, gameId(sel));
      } else if (sel) {
        openExportPage();
      }
    }
  }
});

// Horizontal swipe & trackpad wheel gesture on Fold Home
let dragStartX = null;
elStage.addEventListener("pointerdown", (ev) => {
  if (state.view !== "home" || state.modal || ev.target.closest("button, .more-popover, .fold-pager")) return;
  dragStartX = ev.clientX;
});
elStage.addEventListener("pointerup", (ev) => {
  if (dragStartX === null) return;
  const dx = ev.clientX - dragStartX;
  dragStartX = null;
  if (Math.abs(dx) > Math.max(60, elStage.clientWidth * 0.075)) {
    selectAdjacentGame(dx < 0 ? 1 : -1);
  }
});

let lastWheelAt = 0;
elStage.addEventListener("wheel", (ev) => {
  if (state.view !== "home" || state.modal) return;
  const primary = Math.abs(ev.deltaX) > Math.abs(ev.deltaY) ? ev.deltaX : ev.deltaY;
  if (Math.abs(primary) < 28) return;
  const now = performance.now();
  if (now - lastWheelAt < 340) return;
  lastWheelAt = now;
  selectAdjacentGame(primary > 0 ? 1 : -1);
}, { passive: true });

// Hover fan open animation on Welcome deck pickers
elStage.addEventListener("mouseover", (ev) => {
  if (ev.target.closest("[data-deck-hover]")) {
    const ws = elStage.querySelector(".welcome-stage");
    if (ws) ws.classList.add("deck-open");
  }
});
elStage.addEventListener("mouseout", (ev) => {
  if (ev.target.closest("[data-deck-hover]") && !ev.relatedTarget?.closest?.("[data-deck-hover]")) {
    const ws = elStage.querySelector(".welcome-stage");
    if (ws) ws.classList.remove("deck-open");
  }
});

// HTML5 Gamepad API polling (XInput / Xbox / DualSense / Switch Pro)
let lastPadAt = 0;
function pollGamepad() {
  const pads = navigator.getGamepads ? navigator.getGamepads() : [];
  const now = performance.now();
  if (now - lastPadAt > 200 && state.view === "home" && !state.modal) {
    for (const pad of pads) {
      if (!pad) continue;
      const left = pad.axes[0] < -0.55 || pad.buttons[14]?.pressed;
      const right = pad.axes[0] > 0.55 || pad.buttons[15]?.pressed;
      const confirm = pad.buttons[0]?.pressed;
      if (right) { selectAdjacentGame(1); lastPadAt = now; break; }
      if (left) { selectAdjacentGame(-1); lastPadAt = now; break; }
      if (confirm) { lastPadAt = now + 200; openExportPage(); break; }
    }
  }
  requestAnimationFrame(pollGamepad);
}

// Live Tauri build event stream & native OS drag-and-drop
listenBuildEvents(async (ev) => {
  const session = state.session;
  if (!session || !ev) return;
  if (ev.sessionId && ev.sessionId !== session.sessionId) return;
  if (ev.titleId && ev.titleId.toUpperCase() !== session.titleId.toUpperCase()) return;

  if (ev.event === "started") {
    session.activePlatform = ev.platform;
    session.statusByPlatform[ev.platform] = "running";
    session.milestones = milestonesForPlatform(ev.platform);
    if (ev.summary) session.customSubline = ev.summary;
  } else if (ev.event === "progress" && ev.update) {
    if (ev.update.milestone) {
      const idx = session.milestones.findIndex((m) => m.kind === ev.update.milestone);
      if (idx >= 0) {
        session.milestones.forEach((m, i) => {
          if (i < idx) {
            m.state = "done";
            m.detailKey = null;
          } else if (i === idx) {
            m.state = "running";
            m.detailKey = null;
            if (ev.update.detailText) m.detailText = ev.update.detailText;
          }
        });
      }
    }
    if (ev.update.displayLogLine) {
      session.logs.push(ev.update.displayLogLine);
      session.customSubline = ev.update.displayLogLine;
    }
    if (typeof ev.update.fraction === "number") {
      const donePlatforms = session.platforms.filter((p) => session.statusByPlatform[p] === "done").length;
      const share = 100 / Math.max(1, session.platforms.length);
      const overall = Math.round(donePlatforms * share + ev.update.fraction * share);
      session.percent = Math.max(session.percent, Math.min(99, overall));
    }
  } else if (ev.event === "completed") {
    session.statusByPlatform[ev.platform] = "done";
    session.outputs[ev.platform] = ev.outputDir;
    for (const m of session.milestones) {
      m.state = "done";
      m.detailKey = null;
    }
    const targetTid = ev.titleId || session.titleId;
    try {
      const updated = await recordExportCompletion(targetTid, ev.platform, ev.outputDir);
      if (updated && state.snapshot) state.snapshot.catalog = updated;
    } catch {}
    const allDone = session.platforms.every((p) => session.statusByPlatform[p] === "done");
    if (allDone) {
      stopElapsedTimer();
      session.finished = true;
      session.percent = 100;
    }
  } else if (ev.event === "failed") {
    stopElapsedTimer();
    session.statusByPlatform[ev.platform] = "failed";
    session.failure = ev.failure;
  } else if (ev.event === "cancelled") {
    stopElapsedTimer();
    session.cancelled = true;
  }
  render();
});

listenNativeDrop(async (paths) => {
  elDropOverlay.classList.add("hidden");
  if (isExportRunning() || exportStarting) {
    warnExportBusy();
    return;
  }
  try {
    const res = await importDroppedPaths(paths);
    state.snapshot.catalog = res.catalog;
    if (res.prodKeysResult) state.snapshot.prodKeys = res.prodKeysResult;
    showToast(bi(`已导入 ${res.importedCount} 款游戏`, `Imported ${res.importedCount} game(s)`));
    await loadLibraryArtwork(true);
  } catch (err) {
    showToast(bi(`导入失败：${err}`, `Import failed: ${err}`));
  }
});

window.addEventListener("dragover", (e) => { e.preventDefault(); elDropOverlay.classList.remove("hidden"); });
window.addEventListener("dragleave", (e) => { if (e.relatedTarget === null) elDropOverlay.classList.add("hidden"); });
window.addEventListener("drop", (e) => { e.preventDefault(); elDropOverlay.classList.add("hidden"); });

hydrate().then(() => requestAnimationFrame(pollGamepad));
