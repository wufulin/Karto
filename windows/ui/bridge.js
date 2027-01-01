// Dual-mode bridge: uses live Tauri 2 IPC (karto-core) inside the desktop shell,
// and falls back to offline interactive preview mode when opened directly in a browser.

import { bi, getSystemLocale, getUiLanguage, setLocalLanguage } from "./i18n.js";

const hasTauri = typeof window !== "undefined" && Boolean(window.__TAURI__?.core?.invoke);
const urlParams = typeof window !== "undefined" ? new URLSearchParams(window.location.search) : new URLSearchParams();
const forcePreview = urlParams.get("demo") === "1" || urlParams.get("preview") === "1";

export const IS_LIVE_TAURI = hasTauri && !forcePreview;

export function gameId(g) {
  return g?.titleID || g?.titleId || "";
}

async function tauriInvoke(cmd, args = {}) {
  return window.__TAURI__.core.invoke(cmd, args);
}

function previewCompat(tier, zhDetail, enDetail, extra = {}) {
  const labelMap = {
    verified_playable: bi("已实测可玩", "Verified Playable"),
    nxnative_profile: bi("nxnative Profile", "nxnative Profile"),
    profile_unverified: bi("Profile 已收录 · 本平台未验证", "Profile Indexed · Unverified"),
    generic_mode: bi("通用模式", "Generic Mode"),
  };
  return {
    tier,
    label: labelMap[tier] || bi("通用模式", "Generic Mode"),
    detail: bi(zhDetail, enDetail),
    inProfileIndex: tier !== "generic_mode",
    hasCompatibilityRisk: tier === "generic_mode",
    ...extra,
  };
}

// Offline prototype sample library (clearly marked as preview fixtures; never mixes with live data)
function buildPreviewCatalog() {
  return [
    {
      titleID: "0100F2C0115B6000",
      title: "塞尔达传说：王国之泪",
      englishTitle: "The Legend of Zelda: Tears of the Kingdom",
      switchGeneration: "switch1",
      baseVersion: "v1.0.0",
      updateVersion: "v1.2.1",
      sourcePaths: ["D:\\SwitchDumps\\TotK\\base.nsp", "D:\\SwitchDumps\\TotK\\upd_121.nsp"],
      requiresProdKeys: true,
      hasBase: true,
      hasUpdate: true,
      dlcCount: 0,
      totalSizeBytes: 17_600_000_000,
      containsCompressedContainer: false,
      warnings: [],
      exportedPlatforms: ["windowsX64", "android"],
      windowsExePath: "C:\\Users\\Demo\\AppData\\Local\\Karto\\exports\\windows\\TotK\\totk.exe",
      windowsEngine: "totkPcRecomp",
      androidApkPath: "C:\\Users\\Demo\\AppData\\Local\\Karto\\exports\\android\\0100F2C0115B6000\\TotK.apk",
      androidRomfsPath: "C:\\Users\\Demo\\AppData\\Local\\Karto\\exports\\android\\0100F2C0115B6000\\TotK.romfs",
      inProfileIndex: true,
      macCompat: previewCompat(
        "nxnative_profile",
        "已收录 Switch 1 nxnative / karto-engine Profile，本机尚未实测留档。",
        "Switch 1 nxnative / karto-engine profile indexed; no macOS device verification report yet.",
      ),
      androidCompat: previewCompat(
        "profile_unverified",
        "已收录 Switch 1 Profile，但 Android 尚无实机验证留档；Profile 收录数不等于可玩数量。",
        "Switch 1 profile indexed, but no Android device verification report yet; profile count does not equal playable count.",
      ),
      windowsCompat: previewCompat(
        "profile_unverified",
        "已收录 Switch 1 Profile，但 Windows 11 x64 尚无实机验证留档；Profile 收录数不等于可玩数量。",
        "Switch 1 profile indexed, but no Windows 11 x64 device verification report yet; profile count does not equal playable count.",
      ),
      iosCompat: previewCompat(
        "profile_unverified",
        "已收录 Switch 1 Profile，但 iOS 尚无实机验证留档；Profile 收录数不等于可玩数量。",
        "Switch 1 profile indexed, but no iOS device verification report yet; profile count does not equal playable count.",
      ),
      coverFocus: 0.5,
      coverContain: false,
      coverSelectionMode: "auto",
      accent: "linear-gradient(135deg, #1b4332 0%, #0d1f2d 55%, #2b3a4a 100%)",
    },
    {
      titleID: "0100A3501946E000",
      title: "歧路旅人 II",
      englishTitle: "OCTOPATH TRAVELER II",
      switchGeneration: "switch1",
      baseVersion: "v1.0.0",
      updateVersion: "v1.1.1",
      sourcePaths: ["D:\\SwitchDumps\\OT2\\exefs_dump"],
      requiresProdKeys: false,
      hasBase: true,
      hasUpdate: true,
      dlcCount: 0,
      totalSizeBytes: 6_300_000_000,
      containsCompressedContainer: false,
      warnings: [],
      exportedPlatforms: ["android"],
      windowsExePath: null,
      windowsEngine: "droidplayX64",
      androidApkPath: "C:\\Users\\Demo\\AppData\\Local\\Karto\\exports\\android\\0100A3501946E000\\OT2.apk",
      androidRomfsPath: "C:\\Users\\Demo\\AppData\\Local\\Karto\\exports\\android\\0100A3501946E000\\OT2.romfs",
      inProfileIndex: true,
      macCompat: previewCompat(
        "verified_playable",
        "Apple Silicon Mac · GE0a + GE0b 实测锁 60 fps",
        "Apple Silicon Mac · verified locked 60 fps (GE0a + GE0b)",
        { device: "Apple Silicon Mac", reportPath: "docs/reviews/phase-e0b-nxnative-merge-report.md" },
      ),
      androidCompat: previewCompat(
        "verified_playable",
        "OPPO Find X10 (Mali) · GE0a + GE0b 实测 ~59.7 fps",
        "OPPO Find X10 (Mali) · verified ~59.7 fps (GE0a + GE0b)",
        { device: "OPPO Find X10 (Mali)", reportPath: "docs/reviews/phase-e0b-nxnative-merge-report.md" },
      ),
      windowsCompat: previewCompat(
        "profile_unverified",
        "已收录 Switch 1 Profile，但 Windows 11 x64 尚无实机验证留档；Profile 收录数不等于可玩数量。",
        "Switch 1 profile indexed, but no Windows 11 x64 device verification report yet; profile count does not equal playable count.",
      ),
      iosCompat: previewCompat(
        "verified_playable",
        "iPhone 15 · Phase I 共享壳实测留档",
        "iPhone 15 · verified via Phase I shared shell",
        { device: "iPhone 15", reportPath: "docs/reviews/phase-i-ios-shell-report.md" },
      ),
      coverFocus: 0.5,
      coverContain: false,
      isFavorite: true,
      coverSelectionMode: "pinnedOnline",
      pinnedCoverSource: { source: "nintendoStore", region: "JP", nsuID: "70010000058042", label: bi("日版官方", "JP Official") },
      accent: "linear-gradient(135deg, #3c2a1e 0%, #16202e 58%, #473222 100%)",
    },
    {
      titleID: "0400C3F00006E000",
      title: "马力欧卡丁车：世界",
      englishTitle: "Mario Kart World",
      switchGeneration: "switch2",
      baseVersion: "v1.8.0",
      updateVersion: null,
      sourcePaths: ["D:\\Switch2Dumps\\MKW_180.nup"],
      requiresProdKeys: false,
      hasBase: true,
      hasUpdate: false,
      dlcCount: 0,
      totalSizeBytes: 23_500_000_000,
      containsCompressedContainer: false,
      warnings: [],
      exportedPlatforms: [],
      windowsExePath: null,
      windowsEngine: "mkwRecomp",
      androidApkPath: null,
      androidRomfsPath: null,
      inProfileIndex: true,
      macCompat: previewCompat(
        "nxnative_profile",
        "已收录 Switch 2 nxnative / karto-engine Profile，本机尚未实测留档。",
        "Switch 2 nxnative / karto-engine profile indexed; no macOS device verification report yet.",
      ),
      androidCompat: previewCompat(
        "profile_unverified",
        "已收录 Switch 2 Profile，但 Android 尚无实机验证留档；Profile 收录数不等于可玩数量。",
        "Switch 2 profile indexed, but no Android device verification report yet; profile count does not equal playable count.",
      ),
      windowsCompat: previewCompat(
        "profile_unverified",
        "已收录 Switch 2 Profile，但 Windows 11 x64 尚无实机验证留档；Profile 收录数不等于可玩数量。",
        "Switch 2 profile indexed, but no Windows 11 x64 device verification report yet; profile count does not equal playable count.",
      ),
      iosCompat: previewCompat(
        "profile_unverified",
        "已收录 Switch 2 Profile，但 iOS 尚无实机验证留档；Profile 收录数不等于可玩数量。",
        "Switch 2 profile indexed, but no iOS device verification report yet; profile count does not equal playable count.",
      ),
      coverFocus: 0.5,
      coverContain: false,
      coverSelectionMode: "auto",
      accent: "linear-gradient(135deg, #6b1d2f 0%, #1b2a4a 55%, #12344d 100%)",
    },
    {
      titleID: "0100ABF008968000",
      title: "宝可梦 剑",
      englishTitle: "Pokemon Sword",
      switchGeneration: "switch1",
      baseVersion: "v1.0.0",
      updateVersion: "v1.3.2",
      sourcePaths: ["D:\\SwitchDumps\\Sword\\base.xci"],
      requiresProdKeys: true,
      hasBase: true,
      hasUpdate: true,
      dlcCount: 2,
      totalSizeBytes: 13_400_000_000,
      containsCompressedContainer: false,
      warnings: [],
      exportedPlatforms: ["android"],
      windowsExePath: null,
      windowsEngine: "droidplayX64",
      androidApkPath: "C:\\Users\\Demo\\AppData\\Local\\Karto\\exports\\android\\0100ABF008968000\\Sword.apk",
      androidRomfsPath: "C:\\Users\\Demo\\AppData\\Local\\Karto\\exports\\android\\0100ABF008968000\\Sword.romfs",
      inProfileIndex: true,
      macCompat: previewCompat(
        "verified_playable",
        "Apple Silicon Mac · 跨端 DM_SAVE 实测通过",
        "Apple Silicon Mac · verified cross-platform DM_SAVE",
        { device: "Apple Silicon Mac", reportPath: "docs/reviews/phase-w3-save-migration-report.md" },
      ),
      androidCompat: previewCompat(
        "verified_playable",
        "OPPO Find X10 (Mali) · GE0a + GE0b 实测 v1.3.2 + 2 DLC",
        "OPPO Find X10 (Mali) · verified v1.3.2 + 2 DLC (GE0a + GE0b)",
        { device: "OPPO Find X10 (Mali)", reportPath: "docs/reviews/phase-e0b-nxnative-merge-report.md" },
      ),
      windowsCompat: previewCompat(
        "verified_playable",
        "Windows 11 x64 RTX 4060 · v0.5.0 droidplay-x64 1080p 锁 30 fps",
        "Windows 11 x64 RTX 4060 · verified 1080p locked 30 fps on droidplay-x64",
        { device: "Windows 11 x64 RTX 4060", reportPath: "docs/reviews/phase-w2-droidplay-x64-report.md" },
      ),
      iosCompat: previewCompat(
        "profile_unverified",
        "已收录 Switch 1 Profile，但 iOS 尚无实机验证留档；Profile 收录数不等于可玩数量。",
        "Switch 1 profile indexed, but no iOS device verification report yet; profile count does not equal playable count.",
      ),
      coverFocus: 0.5,
      coverContain: false,
      coverSelectionMode: "auto",
      accent: "linear-gradient(135deg, #17375e 0%, #261b47 60%, #102a43 100%)",
    },
  ];
}

function buildPreviewEngines() {
  return {
    totkPcRecomp: {
      id: "totkPcRecomp",
      displayName: bi("TotK Recomp 单作特调（王国之泪）", "TotK Recomp Tuned (Tears of the Kingdom)"),
      shortName: bi("TotK 特调", "TotK Tuned"),
      repositorySlug: "valentderah/totk-pc-recomp",
      spdxLicense: "MIT",
      isTuned: true,
      availability: "readyForW0W1",
      acceptedInputs: bi(
        "本体 + 1.1.0 / 1.2.1 / 1.4.3 更新（NSP/XCI/NSZ/XCZ）+ prod.keys",
        "Base + 1.1.0 / 1.2.1 / 1.4.3 update (NSP/XCI/NSZ/XCZ) + prod.keys",
      ),
      saveBadge: bi("独立存档 · 存档中心支持双向迁移", "Separate Saves · Two-Way Migration in Save Center"),
      sharesSaveWithAndroid: false,
      peakDiskGib: 36,
      notes: bi(
        "支持 60–144 fps、超宽屏、HDR 与按需下载 DLSS/FSR 4（NSP 峰值约 36 GiB，NSZ 实测峰值约 49.5 GiB）",
        "Supports 60–144 fps, ultrawide, HDR, and on-demand DLSS/FSR 4 (~36 GiB peak for NSP, ~49.5 GiB peak for NSZ)",
      ),
    },
    mkwRecomp: {
      id: "mkwRecomp",
      displayName: bi("MKW Recomp 单作特调（马力欧卡丁车：世界）", "MKW Recomp Tuned (Mario Kart World)"),
      shortName: bi("MKW 特调", "MKW Tuned"),
      repositorySlug: "adriadam10/mkw-recomp",
      spdxLicense: "MIT",
      isTuned: true,
      availability: "readyForW0W1",
      acceptedInputs: bi(
        "Switch 2 1.0.0 / 1.8.0 / 1.9.0 已解密目录、.nup 或 .nx（免密钥）",
        "Switch 2 1.0.0 / 1.8.0 / 1.9.0 decrypted folder, .nup, or .nx (key-free)",
      ),
      saveBadge: bi("独立存档 · 存档中心支持双向迁移", "Separate Saves · Two-Way Migration in Save Center"),
      sharesSaveWithAndroid: false,
      peakDiskGib: 30,
      notes: bi(
        "首次构建按 NVIDIA 许可在用户机下载 nvdisasm/ptxas（约 126 MB）",
        "First build downloads nvdisasm/ptxas (~126 MB) locally under NVIDIA's license",
      ),
    },
    droidplayX64: {
      id: "droidplayX64",
      displayName: bi("karto-engine x64 宿主（dynarmic JIT · 四端同源）", "karto-engine x64 Host (dynarmic JIT · Unified)"),
      shortName: bi("karto-engine x64（四端同源）", "karto-engine x64 (Unified)"),
      repositorySlug: "wufulin/karto-engine",
      spdxLicense: "MIT + 0BSD",
      isTuned: false,
      availability: "readyForW2",
      acceptedInputs: bi(
        "NSP / XCI / NSZ / XCZ / .nup 或共享 build-seeds（支持本体 + 更新 + DLC）",
        "NSP / XCI / NSZ / XCZ / .nup or shared build-seeds (base + update + DLC)",
      ),
      saveBadge: bi("四端同源 · 与 Mac / iOS / Android 存档互通", "Unified · Shared Saves with Mac / iOS / Android"),
      sharesSaveWithAndroid: true,
      peakDiskGib: 16,
      notes: bi(
        "复用 dm/host HLE、内置游戏 Profile、Vulkan 渲染、WASAPI 音频与 XInput 手柄；DM_SAVE 四端互通",
        "Reuses dm/host HLE, built-in game profiles, Vulkan rendering, WASAPI audio, and XInput controllers; DM_SAVE shared across all 4 platforms",
      ),
    },
  };
}

export const PREVIEW_ADB_PRESETS = {
  ready: true,
  noAdb: true,
  noDevice: true,
  unauthorized: true,
  offline: true,
  wirelessPairing: true,
};

function getPreviewAdbPreset(key) {
  const presets = {
    ready: {
      kind: "ready",
      pillText: bi("Find X10 · 已连接", "Find X10 · Connected"),
      message: bi(
        "OPPO Find X10 · MT6993 · Android 17 · 剩余 152.4 GB · GPU Mali-G1-Ultra MC12",
        "OPPO Find X10 · MT6993 · Android 17 · 152.4 GB free · GPU Mali-G1-Ultra MC12",
      ),
      device: {
        serial: "FINDX10-DEMO",
        displayName: "OPPO Find X10",
        shortName: "Find X10",
        soc: "MT6993",
        androidVersion: "17",
        gpuModel: "Mali-G1-Ultra MC12",
        gpuVendor: "mali",
        supportsTurnip: false,
        freeDataBytes: 163_638_255_616,
        inlineSummary: bi(
          "OPPO Find X10 · MT6993 · Android 17 · 剩余 152.4 GB · GPU Mali-G1-Ultra MC12",
          "OPPO Find X10 · MT6993 · Android 17 · 152.4 GB free · GPU Mali-G1-Ultra MC12",
        ),
      },
    },
    noAdb: {
      kind: "noAdb",
      pillText: bi("需要连接工具", "Needs adb"),
      message: bi("需要安装 Android 连接工具（adb）", "Install Android Platform Tools (adb)"),
    },
    noDevice: {
      kind: "noDevice",
      pillText: bi("没有设备", "No Device"),
      message: bi("用数据线连接手机，或使用无线调试", "Connect your phone via USB or use Wireless Debugging"),
    },
    unauthorized: {
      kind: "unauthorized",
      serial: "USB-1",
      pillText: bi("等待授权", "Awaiting Auth"),
      message: bi("请在手机上点「允许 USB 调试」", "Tap \"Allow USB debugging\" on your phone"),
    },
    offline: {
      kind: "offline",
      serial: "USB-1",
      pillText: bi("连接不稳定", "Unstable"),
      message: bi("连接不稳定，请重新插拔", "Unstable connection — please replug the cable"),
    },
    wirelessPairing: {
      kind: "wirelessPairing",
      pillText: bi("无线调试", "Wireless Debug"),
      message: bi("输入手机无线调试的六位配对码与 IP:端口", "Enter the 6-digit pairing code and IP:port from Wireless Debugging"),
    },
  };
  return presets[key] || presets.ready;
}

let previewState = {
  keystoreConfirmed: false,
  prodKeysValid: true,
  adbPreset: "ready",
  automaticArtworkMatching: true,
  favoritesById: {},
  clearedArtworkIds: new Set(),
  refetchedArtworkIds: new Set(),
};

function previewArtStyle(tid) {
  const styles = {
    "0100F2C0115B6000": {
      assetUrl: "./assets/sky-kingdom.webp",
      sourceLabel: bi("港版官方", "HK Official"),
    },
    "0100A3501946E000": {
      assetUrl: "./assets/lantern-harbor.webp",
      sourceLabel: bi("日版官方", "JP Official"),
    },
    "0400C3F00006E000": {
      assetUrl: "./assets/coastal-drift.webp",
      sourceLabel: bi("美版官方", "US Official"),
    },
    "0100ABF008968000": {
      assetUrl: "./assets/sky-kingdom.webp",
      sourceLabel: bi("港版官方", "HK Official"),
    },
  };
  return styles[tid];
}

function buildPreviewResolvedArtwork(entry) {
  const tid = gameId(entry);
  const mode = entry.coverSelectionMode || "auto";
  const isLocked = mode === "pinnedOnline" || mode === "customLocal";
  const style = previewArtStyle(tid);
  // Leave Pokemon Sword uncached on initial load to showcase the geometric monogram fallback
  const hasCached = Boolean(style)
    && (isLocked || (!previewState.clearedArtworkIds.has(tid) && (tid !== "0100ABF008968000" || previewState.refetchedArtworkIds.has(tid))));

  const artUrl = hasCached ? style.assetUrl : null;

  return {
    titleID: tid,
    selectionMode: mode,
    pinnedLabel: entry.pinnedCoverSource?.label || null,
    sourceLabel: hasCached ? (entry.pinnedCoverSource?.label || style.sourceLabel) : null,
    bannerPath: hasCached ? `library\\covers\\${tid}-banner.webp` : null,
    coverPath: hasCached ? `library\\covers\\${tid}-cover.webp` : null,
    bannerDataUrl: artUrl,
    coverDataUrl: artUrl,
    coverFocus: entry.coverFocus ?? 0.5,
    coverContain: Boolean(entry.coverContain),
    needsFetch: !isLocked && !hasCached,
  };
}

export function setPreviewPreset(patch) {
  previewState = { ...previewState, ...patch };
}

export async function setUiLanguage(language, systemLocale = getSystemLocale(), persist = true) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("set_ui_language", { language, systemLocale, persist });
  }
  setLocalLanguage(language, Boolean(persist));
  return getAppSnapshot();
}

export async function setGameFavorite(titleId, isFavorite) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("set_game_favorite", { titleId, isFavorite: Boolean(isFavorite) });
  }
  previewState.favoritesById[titleId] = Boolean(isFavorite);
  return buildPreviewCatalog().map((g) => {
    const tid = gameId(g);
    return tid in previewState.favoritesById ? { ...g, isFavorite: previewState.favoritesById[tid] } : g;
  });
}

export async function resolveLibraryArtwork() {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("resolve_library_artwork");
  }
  const map = {};
  for (const entry of buildPreviewCatalog()) {
    const resolved = buildPreviewResolvedArtwork(entry);
    map[resolved.titleID] = resolved;
  }
  return map;
}

export async function matchGameArtwork(titleId, forceRefresh = false) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("match_game_artwork", { titleId, forceRefresh });
  }
  const entry = buildPreviewCatalog().find((g) => gameId(g) === titleId);
  if (!entry) throw new Error(bi(`未找到游戏 ${titleId}`, `Game ${titleId} not found`));
  const mode = entry.coverSelectionMode || "auto";
  if ((mode === "pinnedOnline" || mode === "customLocal") && !forceRefresh) {
    return buildPreviewResolvedArtwork(entry);
  }
  if (forceRefresh || previewState.automaticArtworkMatching) {
    previewState.clearedArtworkIds.delete(titleId);
    previewState.refetchedArtworkIds.add(titleId);
  }
  return buildPreviewResolvedArtwork(entry);
}

export async function setAutomaticArtworkMatching(enabled) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("set_automatic_artwork_matching", { enabled });
  }
  previewState.automaticArtworkMatching = Boolean(enabled);
  return { automaticArtworkMatching: previewState.automaticArtworkMatching, uiLanguage: getUiLanguage() };
}

export async function getAppSnapshot() {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("get_app_snapshot", { systemLocale: getSystemLocale() });
  }
  const catalog = buildPreviewCatalog().map((g) => {
    const tid = gameId(g);
    return tid in previewState.favoritesById ? { ...g, isFavorite: previewState.favoritesById[tid] } : g;
  });
  return {
    brand: {
      appName: "Karto",
      reverseDomain: "app.karto",
      windowsLauncherAppId: "app.karto.win",
      androidGamePackagePrefix: "app.karto.game.t",
      keystoreFilename: "karto-user.p12",
    },
    dataRoot: "C:\\Users\\Demo\\AppData\\Local\\Karto",
    exportsRoot: "C:\\Users\\Demo\\AppData\\Local\\Karto\\exports",
    repoRoot: "D:\\Code\\Karto",
    host: {
      os: "windows",
      arch: "x86_64",
      isWindowsOnArm: false,
      isSupportedWindowsX64: true,
      message: bi(
        "Windows 11 x64（示例：NVIDIA GeForce RTX 4060 Laptop GPU · Vulkan 1.3）",
        "Windows 11 x64 (Sample: NVIDIA GeForce RTX 4060 Laptop GPU · Vulkan 1.3)",
      ),
    },
    preferences: {
      automaticArtworkMatching: previewState.automaticArtworkMatching,
      uiLanguage: getUiLanguage(),
    },
    keystoreStatus: {
      keystoreExists: previewState.keystoreConfirmed,
      fingerprintSha256: previewState.keystoreConfirmed ? "1aa1373ab9bdfeac90814c51" : null,
      backupConfirmedAt: previewState.keystoreConfirmed ? "2026-12-07T08:30:00Z" : null,
      backupLocationHint: previewState.keystoreConfirmed ? "OneDrive\\Karto-KeyBackup" : null,
      canProceedWithAndroidExport: previewState.keystoreConfirmed,
    },
    prodKeysExists: previewState.prodKeysValid,
    prodKeys: previewState.prodKeysValid
      ? {
          isValid: true,
          keyCount: 184,
          highestMasterKeyRevision: 18,
          summary: bi("已校验（示例 184 项 · master_key_12）", "Verified (sample 184 keys · master_key_12)"),
        }
      : null,
    engineSync: {
      kind: "upToDate",
      pin: "c3396c3a2edb",
      key: "f309e1e4d0d6",
      patchCount: 2,
      summary: bi("引擎已同步（c3396c3a2edb + 2 个补丁）", "Engine synced (c3396c3a2edb + 2 patches)"),
    },
    compatibilitySummary: {
      engineCommit: "c3396c3a2edba1b6f897005c645371fb80761b72",
      policy: bi(
        "Profile 收录数不等于可玩数量；仅具备真实设备留档报告的作品在该平台标记为已实测可玩。",
        "Profile count does not equal playable count; only titles with archived hardware verification reports are marked Verified Playable on that platform.",
      ),
      totalProfiles: 550,
      switch1Profiles: 511,
      switch2Profiles: 39,
      verifiedCounts: { mac: 2, android: 2, windows: 1, ios: 1 },
    },
    catalog,
    usbGuides: [
      {
        brand: bi("OPPO / 一加（ColorOS · 优先）", "OPPO / OnePlus (ColorOS · Priority)"),
        steps: [
          bi(
            "打开「设置 → 关于本机 → 版本信息」，连点 7 次「版本号」开启开发者模式",
            "Open Settings → About Device → Version, tap Build Number 7 times to enable Developer Mode",
          ),
          bi(
            "进入「开发者选项」，开启「USB 调试」与「禁止权限监控」",
            "Open Developer Options and enable USB Debugging & Disable Permission Monitoring",
          ),
          bi(
            "用数据线连接 Windows 电脑并允许 USB 调试；装包时在手机确认 ColorOS 安装页",
            "Connect to Windows via USB and allow debugging; confirm the ColorOS install prompt on your phone",
          ),
        ],
      },
      {
        brand: bi("无线调试（Android 11+ 免驱动）", "Wireless Debugging (Android 11+ Driver-Free)"),
        steps: [
          bi("手机与电脑连同一 Wi-Fi", "Connect phone and PC to the same Wi-Fi network"),
          bi("开启「无线调试」→「使用配对码配对设备」", "Enable Wireless Debugging → Pair device with pairing code"),
          bi("在顶栏浮层填入 6 位配对码与 IP:端口", "Enter the 6-digit pairing code and IP:port in the top bar popover"),
        ],
      },
    ],
    suggestedBackups: [
      [bi("OneDrive 云盘", "OneDrive"), "C:\\Users\\Demo\\OneDrive\\Karto-KeyBackup"],
      [bi("文稿目录 (Documents)", "Documents"), "C:\\Users\\Demo\\Documents\\Karto-KeyBackup"],
    ],
  };
}

export async function probeAdbDevices() {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("probe_adb_devices");
  }
  return getPreviewAdbPreset(previewState.adbPreset);
}

export async function runtimeUpdate(action, id = null) {
  if (!IS_LIVE_TAURI) throw new Error(bi("预览模式无法切换运行时", "Runtime changes require the installed app"));
  return tauriInvoke("runtime_update", { action, id });
}

export async function probeHostAndToolchains(forWindows, forAndroid, windowsEngine) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("probe_host_and_toolchains", { forWindows, forAndroid, windowsEngine });
  }
  const components = [];
  if (forWindows) {
    components.push(
      {
        id: "host-arch",
        name: bi("宿主架构（仅 Windows 11 x64）", "Host Architecture (Windows 11 x64 Only)"),
        isReady: true,
        detail: bi("Windows 11 x64（示例）", "Windows 11 x64 (Sample)"),
      },
      {
        id: "vulkan",
        name: bi("Vulkan 1.3 显卡驱动", "Vulkan 1.3 GPU Driver"),
        isReady: true,
        detail: bi("NVIDIA GeForce RTX 4060 Laptop GPU · Vulkan 1.3（示例）", "NVIDIA GeForce RTX 4060 Laptop GPU · Vulkan 1.3 (Sample)"),
      },
    );
    if (windowsEngine === "droidplayX64" || !windowsEngine) {
      components.push({
        id: "llvm-mingw",
        name: "llvm-mingw + dynarmic (0BSD)",
        isReady: true,
        detail: bi("四端同源 x64 宿主工具链已就绪", "Unified x64 host toolchain ready"),
      });
    }
  }
  if (forAndroid) {
    components.push(
      {
        id: "dex",
        name: bi("免 JDK 精简打包（DEX 模板 + mkapk）", "JDK-Free Packaging (DEX Template + mkapk)"),
        isReady: true,
        detail: bi("预编译 DEX 模板已就绪（无需 JDK 与 build-tools）", "Prebuilt DEX template ready (no JDK or build-tools required)"),
      },
      {
        id: "dotnet",
        name: "Python 3.12+ / .NET SDK 10 / NDK / OpenSSL",
        isReady: true,
        detail: bi("Android 构建组件已就绪", "Android build components ready"),
      },
    );
  }
  return { allReady: true, components, readySummary: bi("构建组件已全部就绪", "All build components are ready") };
}

export async function availableEnginesForGame(titleId, generation) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("available_engines_for_game", { titleId, generation });
  }
  const engines = buildPreviewEngines();
  const list = [];
  if (titleId === "0100F2C0115B6000") list.push(engines.totkPcRecomp);
  if (titleId === "0400C3F00006E000") list.push(engines.mkwRecomp);
  list.push(engines.droidplayX64);
  return list;
}

export async function compatibilityForGame(titleId) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("compatibility_for_game", { titleId });
  }
  const found = buildPreviewCatalog().find((g) => gameId(g) === titleId);
  if (found) {
    return {
      titleId,
      inProfileIndex: Boolean(found.inProfileIndex),
      mac: found.macCompat,
      android: found.androidCompat,
      windows: found.windowsCompat,
      ios: found.iosCompat,
    };
  }
  const generic = (platform) => ({
    platform,
    tier: "generic_mode",
    label: bi("通用模式", "Generic Mode"),
    detail: bi(
      "未收录专属 Profile，将以通用模式运行，可能存在渲染、内存或启动兼容风险。",
      "No dedicated profile indexed; will run in Generic Mode with potential rendering, memory, or boot compatibility risks.",
    ),
    inProfileIndex: false,
    hasCompatibilityRisk: true,
    isVerifiedPlayable: false,
  });
  return {
    titleId,
    inProfileIndex: false,
    mac: generic("macOS"),
    android: generic("android"),
    windows: generic("windowsX64"),
    ios: generic("iOS"),
  };
}

export async function importDroppedPaths(paths) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("import_dropped_paths", { paths });
  }
  return { catalog: buildPreviewCatalog(), importedCount: paths.length, prodKeysResult: null };
}

export async function generateAndBackupKeystore(backupDir, locationLabel) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("generate_and_backup_keystore", { backupDir, locationLabel });
  }
  previewState.keystoreConfirmed = true;
  return {
    keystoreExists: true,
    fingerprintSha256: "1aa1373ab9bdfeac90814c51",
    backupConfirmedAt: new Date().toISOString(),
    backupLocationHint: locationLabel || backupDir,
    canProceedWithAndroidExport: true,
  };
}

export async function importKeystore(sourceFile, acknowledgedBackup) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("import_keystore", { sourceFile, acknowledgedBackup });
  }
  if (!acknowledgedBackup) {
    throw new Error(bi("请先勾选确认你已在安全位置保留了该密钥的备份", "Please check the box confirming you have a safe backup of this key"));
  }
  previewState.keystoreConfirmed = true;
  return {
    keystoreExists: true,
    fingerprintSha256: "1aa1373ab9bdfeac90814c51",
    backupConfirmedAt: new Date().toISOString(),
    backupLocationHint: bi(`已导入：${sourceFile}`, `Imported: ${sourceFile}`),
    canProceedWithAndroidExport: true,
  };
}

export async function startExportSession(request, sessionId = null) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("start_export_session", { request, sessionId });
  }
  return request.platforms.map((p) => ({
    platform: p,
    summary: p === "windowsX64"
      ? bi("示例：Windows x64 重编译计划", "Sample: Windows x64 build plan")
      : bi("示例：Android 免 JDK APK 打包计划", "Sample: Android JDK-free APK build plan"),
    outputDir: p === "windowsX64" ? "exports\\windows\\Game" : `exports\\android\\${request.titleId}`,
  }));
}

export async function cancelExportSession() {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("cancel_export_session");
  }
  return true;
}

export async function surveyGameStorage(game) {
  const tid = gameId(game);
  if (IS_LIVE_TAURI) {
    return tauriInvoke("survey_game_storage", {
      titleId: tid,
      gameTitle: game.title,
      windowsExportPath: game.windowsExePath || null,
      sourcePaths: game.sourcePaths || [],
    });
  }
  const deletableParts = [
    {
      id: "buildWork",
      title: bi("构建中间产物与编译缓存", "Build Intermediates & Compile Cache"),
      rebuildNote: bi("下次出包时自动重新编译，不影响已生成的程序与存档", "Rebuilt automatically on next export; existing apps and saves stay intact"),
      bytes: 1_840_000_000,
    },
    {
      id: "buildSeed",
      title: bi("共享解包种子 (build-seeds)", "Shared Extraction Seed (build-seeds)"),
      rebuildNote: bi("若仍保留原始游戏文件，下次出包会重新解包", "Re-extracted on next export if your original game files remain on disk"),
      bytes: 4_200_000_000,
    },
    {
      id: "androidExport",
      title: bi("Android 导出文件 (APK / .romfs)", "Android Exports (APK / .romfs)"),
      rebuildNote: bi("删除电脑上的导出副本，不影响手机上已安装的游戏与存档", "Removes PC export copies only; installed phone apps and saves are untouched"),
      bytes: 5_900_000_000,
    },
  ];
  if (!previewState.clearedArtworkIds.has(tid)) {
    deletableParts.push({
      id: "coverCache",
      title: bi("封面与背景图缓存", "Cover & Backdrop Cache"),
      rebuildNote: bi(
        "下次打开启动器时将自动重新拉取封面与背景图，不影响你手动指定或锁定的封面与图标",
        "Covers and backdrops will be fetched again on next launch; pinned or custom artwork is preserved",
      ),
      bytes: 1_240_000,
    });
  }
  return {
    titleId: tid,
    gameTitle: game.title,
    deletableParts,
    protectedItems: [
      {
        kind: "saves",
        title: bi("游戏存档与备份快照（始终保留）", "Game Saves & Backups (Always Protected)"),
        detail: bi("清理空间绝不会触碰 Windows / Android 存档与回滚快照", "Free Space never touches Windows / Android saves or rollback snapshots."),
        bytes: 24_500_000,
        isLocked: true,
      },
      {
        kind: "sources",
        title: bi("外部原始游戏文件（不在清理范围内）", "External Original Game Files (Read-Only)"),
        detail: bi("位于 Karto 外部的原始 NSP / XCI / 解密目录始终保持只读", "Original NSP / XCI / decrypted folders outside Karto always remain untouched."),
        bytes: game.totalSizeBytes || 0,
        isLocked: true,
      },
    ],
    totalDeletableBytes: deletableParts.reduce((a, p) => a + p.bytes, 0),
  };
}

export async function freeStorageParts(game, partIds) {
  const tid = gameId(game);
  if (IS_LIVE_TAURI) {
    return tauriInvoke("free_storage_parts", {
      titleId: tid,
      gameTitle: game.title,
      windowsExportPath: game.windowsExePath || null,
      sourcePaths: game.sourcePaths || [],
      partIds,
    });
  }
  if (partIds.includes("coverCache")) {
    previewState.clearedArtworkIds.add(tid);
    previewState.refetchedArtworkIds.delete(tid);
  }
  return { titleId: tid, freedBytes: 1_840_000_000 * partIds.length, removedParts: partIds };
}

export async function inspectGameSaves(titleId) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("inspect_game_saves", { titleId });
  }
  const adb = getPreviewAdbPreset(previewState.adbPreset);
  const connected = adb.kind === "ready";
  return {
    titleId,
    droidplaySlot: {
      slot: "droidplayShared",
      accountDir: `C:\\Users\\Demo\\AppData\\Local\\Karto\\saves\\${titleId}\\save`,
      deviceDir: `C:\\Users\\Demo\\AppData\\Local\\Karto\\saves\\${titleId}\\save_device`,
      fileCount: 2,
      totalBytes: 1_572_864,
      hasDeviceSave: false,
      sampleFiles: ["main", "backup"],
    },
    phoneConnected: connected,
    phoneDeviceName: connected ? adb.device.displayName : null,
    phoneSerial: connected ? adb.device.serial : null,
    phonePackageName: `app.karto.game.t${titleId.toLowerCase()}`,
    phonePackageInstalled: connected,
    phoneExportedArchives: connected
      ? [{ fileName: `${titleId}-20261208.zip`, remotePath: `/sdcard/Android/media/pkg/export/${titleId}-20261208.zip`, sizeBytes: 420_000 }]
      : [],
    phoneStagedImports: [],
    snapshots: await listSaveSnapshots(titleId),
    interoperabilityNote: bi(
      `Windows droidplay-x64 与 Mac / iOS / Android 共用 saves/${titleId}/save/（四端同源）；单作特调引擎存档可通过通用 .zip 在本中心导入导出。`,
      `Windows droidplay-x64 shares saves/${titleId}/save/ across Mac, iOS, and Android; tuned engine saves can be imported or exported via standard .zip here.`,
    ),
  };
}

export async function listSaveSnapshots(titleId) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("list_save_snapshots", { titleId });
  }
  return [
    { filePath: `saves\\${titleId}\\phone-backups\\${titleId}-20261207.zip`, fileName: `${titleId}-20261207.zip`, origin: "phone", sizeBytes: 420_000 },
    { filePath: `saves\\${titleId}\\win-snapshots\\pre-restore-${titleId}-20261206.zip`, fileName: `pre-restore-${titleId}-20261206.zip`, origin: "preRestore", sizeBytes: 410_000 },
  ];
}

export async function createSaveSnapshot(titleId, gameTitle, slot) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("create_save_snapshot", { titleId, gameTitle, slot });
  }
  return { filePath: `saves\\${titleId}\\win-snapshots\\win-${slot}-${titleId}.zip`, fileName: `win-${slot}-${titleId}.zip`, origin: "windows", sizeBytes: 420_000 };
}

export async function exportSaveArchive(titleId, gameTitle, slot, destPath) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("export_save_archive", { titleId, gameTitle, slot, destPath });
  }
  return 2;
}

export async function previewSaveArchive(archivePath, titleId) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("preview_save_archive", { archivePath, titleId });
  }
  return {
    archivePath,
    fileName: archivePath.split(/[\\/]/).pop() || "save.zip",
    archiveBytes: 420_000,
    detectedTitleId: titleId,
    titleIdMatchesTarget: true,
    detectedLayout: bi("Karto / Android / Mac 标准存档包", "Karto / Android / Mac Standard Save Archive"),
    saveFileCount: 2,
    uncompressedBytes: 1_572_864,
    hasDeviceSave: false,
    sampleEntries: [`saves/${titleId}/main`, `saves/${titleId}/backup`],
  };
}

export async function restoreSaveArchive(titleId, gameTitle, archivePath, targetSlot) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("restore_save_archive", { titleId, gameTitle, archivePath, targetSlot });
  }
  return {
    targetSlot,
    restoredFileCount: 2,
    preRestoreBackupPath: `pre-restore-${titleId}.zip`,
    destinationDir: "saves",
    message: bi("示例模式：已恢复 2 个存档文件（含 pre-restore 备份）", "Preview: Restored 2 save files (with pre-restore backup)"),
  };
}

export async function pullPhoneSaves(titleId, serial) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("pull_phone_saves", { titleId, serial });
  }
  return {
    pulledFiles: [`saves\\${titleId}\\phone-backups\\${titleId}-20261208.zip`],
    latestArchivePath: `saves\\${titleId}\\phone-backups\\${titleId}-20261208.zip`,
    destinationDir: "phone-backups",
    message: bi("示例模式：已拉取手机最新导出存档", "Preview: Pulled latest exported save from phone"),
  };
}

export async function pushSaveToPhone(titleId, gameTitle, serial, slot = null, archivePath = null) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("push_save_to_phone", { titleId, gameTitle, serial, slot, archivePath });
  }
  return {
    localArchivePath: archivePath || "win.zip",
    remotePath: "/sdcard/Android/media/pkg/import/karto-import.zip",
    sizeBytes: 420_000,
    sha256Hex: "a".repeat(64),
    message: bi("示例模式：已校验推送存档至手机", "Preview: Verified and pushed save archive to phone"),
    phoneStepsHint: bi("请在手机游戏内点「≡ → Export or import the save… → Import」", "In the game on your phone, tap \"≡ → Export or import the save… → Import\""),
  };
}

export async function launchGameOnPhone(titleId, serial) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("launch_game_on_phone", { titleId, serial });
  }
  return true;
}

export async function openSaveDialog(defaultPath) {
  if (IS_LIVE_TAURI && window.__TAURI__?.dialog?.save) {
    return window.__TAURI__.dialog.save({ defaultPath, filters: [{ name: "Karto Save ZIP", extensions: ["zip"] }] });
  }
  return null;
}

export async function launchWindowsGame(exePath, titleId) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("launch_windows_game", { exePath, titleId });
  }
  return null;
}

export async function revealInExplorer(path) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("reveal_in_explorer", { path });
  }
  return null;
}

export async function recordExportCompletion(titleId, platform, outputDir) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("record_export_completion", { titleId, platform, outputDir });
  }
  return null;
}

export async function openPathPicker(directory = false) {
  if (IS_LIVE_TAURI && window.__TAURI__?.dialog?.open) {
    return window.__TAURI__.dialog.open({ multiple: !directory, directory });
  }
  return null;
}

export async function openTurnipDriverPicker() {
  if (IS_LIVE_TAURI && window.__TAURI__?.dialog?.open) {
    return window.__TAURI__.dialog.open({
      multiple: false,
      directory: false,
      filters: [{ name: "Turnip Vulkan Driver (.adpkg.zip / .zip / .so)", extensions: ["zip", "so"] }],
    });
  }
  return "D:\\Drivers\\turnip-v25.1.0-r2.adpkg.zip";
}

export async function inspectTurnipDriver(path) {
  if (IS_LIVE_TAURI) {
    return tauriInvoke("inspect_turnip_driver", { path });
  }
  const fileName = String(path).split(/[\\/]/).pop() || "turnip.adpkg.zip";
  return {
    sourcePath: path,
    libraryName: "libvulkan_freedreno.so",
    displayName: "Mesa Turnip",
    driverVersion: "25.1.0-R2",
    vendor: "Mesa",
    minApi: 30,
    byteCount: 6_501_171,
    summaryText: bi(
      `Mesa Turnip · 25.1.0-R2 · libvulkan_freedreno.so · 6.2 MB（示例：${fileName}）`,
      `Mesa Turnip · 25.1.0-R2 · libvulkan_freedreno.so · 6.2 MB (Sample: ${fileName})`,
    ),
  };
}

export function listenBuildEvents(handler) {
  if (IS_LIVE_TAURI && window.__TAURI__?.event?.listen) {
    window.__TAURI__.event.listen("karto://build-event", (ev) => handler(ev.payload));
  }
}

export function listenNativeDrop(handler) {
  if (IS_LIVE_TAURI && window.__TAURI__?.webview?.getCurrentWebview) {
    window.__TAURI__.webview.getCurrentWebview().onDragDropEvent((ev) => {
      if (ev.payload?.type === "drop" && Array.isArray(ev.payload.paths)) {
        handler(ev.payload.paths);
      }
    });
  }
}
