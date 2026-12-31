// Offline bilingual localization helper for Karto Windows 11 x64 Launcher UI.
// Shared preference values with macOS & Rust karto-core: "system" | "zh-Hans" | "en".

const STORAGE_KEY = "karto.uiLanguage";
const VALID_PREFS = new Set(["system", "zh-Hans", "en"]);

let currentPref = "system";
let currentResolved = "zh-Hans";

function readQueryLang() {
  if (typeof window === "undefined") return null;
  const raw = new URLSearchParams(window.location.search).get("lang");
  if (!raw) return null;
  const lower = raw.trim().toLowerCase();
  if (lower === "en" || lower.startsWith("en-") || lower.startsWith("en_")) return "en";
  if (lower === "zh" || lower === "zh-hans" || lower.startsWith("zh-") || lower.startsWith("zh_")) return "zh-Hans";
  if (lower === "system" || lower === "auto") return "system";
  return null;
}

export function getSystemLocale() {
  if (typeof navigator !== "undefined") {
    if (Array.isArray(navigator.languages) && navigator.languages.length > 0) {
      return navigator.languages[0];
    }
    if (navigator.language) return navigator.language;
  }
  return "zh-CN";
}

export function normalizeUiLanguage(raw) {
  if (!raw) return "system";
  const s = String(raw).trim();
  if (VALID_PREFS.has(s)) return s;
  const lower = s.toLowerCase();
  if (lower === "en" || lower.startsWith("en-") || lower.startsWith("en_")) return "en";
  if (lower === "zh" || lower === "zh-hans" || lower.startsWith("zh-") || lower.startsWith("zh_")) return "zh-Hans";
  return "system";
}

export function resolveUiLanguage(pref, systemLocale = getSystemLocale()) {
  const norm = normalizeUiLanguage(pref);
  if (norm === "zh-Hans") return "zh-Hans";
  if (norm === "en") return "en";
  const loc = String(systemLocale || "").trim().toLowerCase();
  return loc.startsWith("zh") ? "zh-Hans" : "en";
}

export function getUiLanguage() {
  return currentPref;
}

export function getResolvedLanguage() {
  return currentResolved;
}

export function isEnglish() {
  return currentResolved === "en";
}

export function bi(zh, en) {
  return currentResolved === "en" ? en : zh;
}

export function gameDisplayTitle(game) {
  if (!game) return "";
  if (currentResolved === "en" && game.englishTitle && String(game.englishTitle).trim()) {
    return game.englishTitle;
  }
  return game.title || game.englishTitle || "";
}

const CJK_CHAR_RE = /[\u4e00-\u9fff]/;

export function localizedWarningMessage(warning) {
  if (!warning) return "";
  switch (warning.kind) {
    case "updateOnlyWithoutBase":
      return bi(
        "只检测到更新包，缺少游戏本体（请一并拖入本体文件）",
        "Update detected without base game (drop the base game file together)",
      );
    case "dlcOnlyWithoutBase":
      return bi(
        "只检测到 DLC，缺少对应的游戏本体",
        "DLC detected without its matching base game",
      );
    case "dlcMismatch":
      return bi(
        "检测到与当前游戏不匹配的 DLC",
        "DLC does not match this game",
      );
    case "prodKeysTooOld":
      if (currentResolved === "en" && CJK_CHAR_RE.test(String(warning.message || ""))) {
        return "Your prod.keys is outdated; grouped by filename for now";
      }
      return warning.message || bi("当前 prod.keys 版本过旧，暂按文件名归组", "Your prod.keys is outdated; grouped by filename for now");
    case "identityConflict":
      if (currentResolved === "en" && CJK_CHAR_RE.test(String(warning.message || ""))) {
        return "Filename TitleID conflicts with embedded metadata; using embedded metadata";
      }
      return warning.message || bi("检测到文件名与内置元数据 TitleID 冲突，已优先采用内置元数据", "Filename TitleID conflicts with embedded metadata; using embedded metadata");
    default:
      return warning.message || "";
  }
}

export function applyDocumentLanguage() {
  if (typeof document === "undefined") return;
  document.documentElement.lang = currentResolved === "en" ? "en" : "zh-CN";
  document.title = "Karto — Windows 11 x64";
  const previewBar = document.getElementById("preview-bar");
  if (previewBar) {
    previewBar.setAttribute("aria-label", bi("交互原型审阅条", "Interactive prototype preview bar"));
  }
  const dropTitle = document.querySelector("#drop-overlay .drop-title");
  if (dropTitle) {
    dropTitle.textContent = bi(
      "松开以导入游戏文件或 prod.keys",
      "Drop to import game files or prod.keys",
    );
  }
  const dropSub = document.querySelector("#drop-overlay .drop-sub");
  if (dropSub) {
    dropSub.textContent = bi(
      "支持 Switch 1（NSP / XCI / NSZ / XCZ / 解密目录）与 Switch 2（.nup / .nx / 导出目录，免密钥）",
      "Supports Switch 1 (NSP / XCI / NSZ / XCZ / decrypted folder) and Switch 2 (.nup / .nx / dump folder, key-free)",
    );
  }
}

export function initLanguage(savedPref, isLiveTauri = false) {
  const queryLang = readQueryLang();
  let stored = null;
  if (!isLiveTauri && typeof window !== "undefined") {
    try {
      stored = window.localStorage?.getItem(STORAGE_KEY) || null;
    } catch {}
  }
  currentPref = normalizeUiLanguage(queryLang || savedPref || stored || "system");
  currentResolved = resolveUiLanguage(currentPref, getSystemLocale());
  applyDocumentLanguage();
  return currentPref;
}

export function setLocalLanguage(pref, persistLocalStorage = false) {
  currentPref = normalizeUiLanguage(pref);
  currentResolved = resolveUiLanguage(currentPref, getSystemLocale());
  if (persistLocalStorage && typeof window !== "undefined") {
    try {
      window.localStorage?.setItem(STORAGE_KEY, currentPref);
    } catch {}
  }
  applyDocumentLanguage();
  return currentResolved;
}
