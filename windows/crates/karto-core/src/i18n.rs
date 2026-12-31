//! Thread-safe bilingual (Simplified Chinese / English) runtime shared across `karto-core`
//! and `windows/src-tauri`.
//!
//! Uses the exact same serialized preference values (`"system"`, `"zh-Hans"`, `"en"`) as macOS
//! `KartoCore/KartoLocalization.swift` so `config/preferences.json` stays cross-platform compatible.

use serde::{Deserialize, Deserializer, Serialize};
use std::sync::atomic::{AtomicU8, Ordering};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Serialize)]
pub enum UiLanguage {
    #[default]
    #[serde(rename = "system")]
    System,
    #[serde(rename = "zh-Hans")]
    ZhHans,
    #[serde(rename = "en")]
    En,
}

impl<'de> Deserialize<'de> for UiLanguage {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: Deserializer<'de>,
    {
        let raw = String::deserialize(deserializer)?;
        UiLanguage::parse(&raw).ok_or_else(|| {
            serde::de::Error::custom(format!("unsupported uiLanguage value: {raw}"))
        })
    }
}

impl UiLanguage {
    pub fn parse(raw: &str) -> Option<Self> {
        let lower = raw.trim().to_ascii_lowercase();
        if lower.is_empty() {
            return None;
        }
        match lower.as_str() {
            "system" | "auto" => Some(Self::System),
            "zh" | "zh-hans" | "zh-cn" | "zh_cn" | "zh-hant" | "zh-tw" | "zh-hk" => {
                Some(Self::ZhHans)
            }
            "en" | "en-us" | "en_us" | "en-gb" | "en_gb" => Some(Self::En),
            _ if lower.starts_with("zh") => Some(Self::ZhHans),
            _ if lower.starts_with("en") => Some(Self::En),
            _ => None,
        }
    }
}

pub fn env_override() -> Option<UiLanguage> {
    std::env::var("KARTO_LANG")
        .ok()
        .and_then(|v| UiLanguage::parse(&v))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum ResolvedLanguage {
    #[serde(rename = "zh-Hans")]
    ZhHans,
    #[serde(rename = "en")]
    En,
}

const LANG_UNSET: u8 = 0;
const LANG_ZH: u8 = 1;
const LANG_EN: u8 = 2;

static ACTIVE_LANG: AtomicU8 = AtomicU8::new(LANG_UNSET);

/// Resolves a `UiLanguage` preference against an optional OS/browser locale string
/// (such as WebView2's `navigator.language`, `LANG`, or `LC_ALL`).
pub fn resolve_language(pref: UiLanguage, system_locale: Option<&str>) -> ResolvedLanguage {
    match pref {
        UiLanguage::ZhHans => ResolvedLanguage::ZhHans,
        UiLanguage::En => ResolvedLanguage::En,
        UiLanguage::System => {
            if let Some(loc) = system_locale.filter(|s| !s.trim().is_empty()) {
                return if loc.trim().to_ascii_lowercase().starts_with("zh") {
                    ResolvedLanguage::ZhHans
                } else {
                    ResolvedLanguage::En
                };
            }
            detect_env_locale()
        }
    }
}

fn detect_env_locale() -> ResolvedLanguage {
    for key in ["KARTO_LANG", "LC_ALL", "LC_MESSAGES", "LANG"] {
        if let Ok(val) = std::env::var(key) {
            let lower = val.trim().to_ascii_lowercase();
            if lower.is_empty() || lower == "c" || lower == "posix" {
                continue;
            }
            return if lower.starts_with("zh") {
                ResolvedLanguage::ZhHans
            } else {
                ResolvedLanguage::En
            };
        }
    }
    ResolvedLanguage::ZhHans
}

/// Applies the active runtime language across `karto-core` and returns the resolved language.
pub fn set_language(pref: UiLanguage, system_locale: Option<&str>) -> ResolvedLanguage {
    let resolved = resolve_language(pref, system_locale);
    let code = match resolved {
        ResolvedLanguage::ZhHans => LANG_ZH,
        ResolvedLanguage::En => LANG_EN,
    };
    ACTIVE_LANG.store(code, Ordering::Relaxed);
    resolved
}

pub fn current_language() -> ResolvedLanguage {
    match ACTIVE_LANG.load(Ordering::Relaxed) {
        LANG_EN => ResolvedLanguage::En,
        LANG_ZH => ResolvedLanguage::ZhHans,
        _ => {
            if let Ok(env_lang) = std::env::var("KARTO_LANG") {
                if let Some(parsed) = UiLanguage::parse(&env_lang) {
                    return resolve_language(parsed, None);
                }
            }
            ResolvedLanguage::ZhHans
        }
    }
}

#[inline]
pub fn is_english() -> bool {
    current_language() == ResolvedLanguage::En
}

#[inline]
pub fn t<'a>(zh: &'a str, en: &'a str) -> &'a str {
    if is_english() {
        en
    } else {
        zh
    }
}

#[inline]
pub fn tf(zh: impl FnOnce() -> String, en: impl FnOnce() -> String) -> String {
    if is_english() {
        en()
    } else {
        zh()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resolves_system_and_explicit_languages() {
        assert_eq!(
            resolve_language(UiLanguage::System, Some("zh-CN")),
            ResolvedLanguage::ZhHans
        );
        assert_eq!(
            resolve_language(UiLanguage::System, Some("zh-Hant-TW")),
            ResolvedLanguage::ZhHans
        );
        assert_eq!(
            resolve_language(UiLanguage::System, Some("en-US")),
            ResolvedLanguage::En
        );
        assert_eq!(
            resolve_language(UiLanguage::System, Some("ja-JP")),
            ResolvedLanguage::En
        );
        assert_eq!(
            resolve_language(UiLanguage::En, Some("zh-CN")),
            ResolvedLanguage::En
        );
        assert_eq!(
            resolve_language(UiLanguage::ZhHans, Some("en-US")),
            ResolvedLanguage::ZhHans
        );
    }

    #[test]
    fn serializes_shared_preferences_values() {
        assert_eq!(
            serde_json::to_string(&UiLanguage::System).unwrap(),
            "\"system\""
        );
        assert_eq!(
            serde_json::to_string(&UiLanguage::ZhHans).unwrap(),
            "\"zh-Hans\""
        );
        assert_eq!(serde_json::to_string(&UiLanguage::En).unwrap(), "\"en\"");
    }
}
