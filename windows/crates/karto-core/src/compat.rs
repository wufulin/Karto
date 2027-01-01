//! Per-platform compatibility catalog backed by `design/profiles_index.json`.
//!
//! Strictly follows `docs/08-karto-engine-spec.md` §5:
//!   - `verified_playable`  -> 「已实测可玩」(only platforms backed by `design/verified_games.json`)
//!   - `profile_unverified` -> 「Profile 已收录 · 本平台未验证」(Android / Windows / iOS profile hit)
//!   - `nxnative_profile`   -> 「nxnative Profile」(macOS profile hit without local verified report)
//!   - `generic_mode`       -> 「通用模式」(unlisted title; warns of compatibility risk)
//!
//! Profile count is NEVER presented as playable count.

use crate::brand::{self, PlatformTarget};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};
use std::sync::{Arc, OnceLock, RwLock};

const EMBEDDED_PROFILES_INDEX: &str = include_str!("../../../../design/profiles_index.json");

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum CompatibilityTier {
    #[serde(rename = "verified_playable")]
    VerifiedPlayable,
    #[serde(rename = "profile_unverified")]
    ProfileUnverified,
    #[serde(rename = "nxnative_profile")]
    NxnativeProfile,
    #[serde(rename = "generic_mode")]
    GenericMode,
}

impl CompatibilityTier {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::VerifiedPlayable => "verified_playable",
            Self::ProfileUnverified => "profile_unverified",
            Self::NxnativeProfile => "nxnative_profile",
            Self::GenericMode => "generic_mode",
        }
    }

    pub fn default_label(self) -> &'static str {
        use crate::i18n::t;
        match self {
            Self::VerifiedPlayable => t("已实测可玩", "Verified Playable"),
            Self::ProfileUnverified => t("Profile 已收录 · 本平台未验证", "Profile Indexed · Unverified"),
            Self::NxnativeProfile => "nxnative Profile",
            Self::GenericMode => t("通用模式", "Generic Mode"),
        }
    }

    pub fn has_compatibility_risk(self) -> bool {
        matches!(self, Self::GenericMode)
    }

    pub fn is_verified_playable(self) -> bool {
        matches!(self, Self::VerifiedPlayable)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlatformCompatibilityBadge {
    pub platform: PlatformTarget,
    pub tier: CompatibilityTier,
    pub label: String,
    pub detail: String,
    #[serde(default)]
    pub device: Option<String>,
    #[serde(default)]
    pub report_path: Option<String>,
    pub in_profile_index: bool,
    pub has_compatibility_risk: bool,
    pub is_verified_playable: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GameCompatibilityMatrix {
    pub title_id: String,
    pub in_profile_index: bool,
    pub console: Option<String>,
    pub mac: PlatformCompatibilityBadge,
    pub android: PlatformCompatibilityBadge,
    pub windows: PlatformCompatibilityBadge,
    pub ios: PlatformCompatibilityBadge,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompatibilitySummary {
    pub engine_commit: String,
    pub policy: String,
    pub total_profiles: usize,
    pub switch1_profiles: usize,
    pub switch2_profiles: usize,
    pub verified_counts: BTreeMap<String, usize>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawProfilesIndex {
    engine_commit: String,
    policy: String,
    summary: RawSummary,
    profiles: HashMap<String, RawProfile>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawSummary {
    total_profiles: usize,
    switch1_profiles: usize,
    switch2_profiles: usize,
    verified_counts: BTreeMap<String, usize>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawProfile {
    console: String,
    platforms: HashMap<String, RawPlatformEntry>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
struct RawPlatformEntry {
    tier: CompatibilityTier,
    #[allow(dead_code)]
    label: String,
    #[serde(default)]
    device: Option<String>,
    #[serde(default)]
    report: Option<String>,
    #[serde(default)]
    note: Option<String>,
}

pub struct CompatibilityCatalog {
    summary: CompatibilitySummary,
    profiles: HashMap<String, RawProfile>,
}

fn platform_key(platform: PlatformTarget) -> &'static str {
    match platform {
        PlatformTarget::MacOS => "mac",
        PlatformTarget::Android => "android",
        PlatformTarget::WindowsX64 => "windows",
        PlatformTarget::IOS => "ios",
    }
}

fn platform_display(platform: PlatformTarget) -> &'static str {
    match platform {
        PlatformTarget::MacOS => "macOS",
        PlatformTarget::Android => "Android",
        PlatformTarget::WindowsX64 => "Windows 11 x64",
        PlatformTarget::IOS => "iOS",
    }
}

pub fn generic_badge(platform: PlatformTarget) -> PlatformCompatibilityBadge {
    let plat_name = platform_display(platform);
    PlatformCompatibilityBadge {
        platform,
        tier: CompatibilityTier::GenericMode,
        label: CompatibilityTier::GenericMode.default_label().into(),
        detail: crate::i18n::tf(
            || format!("未收录专属 Profile，将以通用模式在 {plat_name} 运行，可能存在渲染、内存或启动兼容风险。"),
            || format!("No dedicated profile indexed. Runs on {plat_name} in Generic Mode with potential rendering, memory, or boot risks."),
        ),
        device: None,
        report_path: None,
        in_profile_index: false,
        has_compatibility_risk: true,
        is_verified_playable: false,
    }
}

impl CompatibilityCatalog {
    pub(crate) fn parse(raw_json: &str) -> serde_json::Result<Self> {
        let parsed: RawProfilesIndex = serde_json::from_str(raw_json)?;
        let summary = CompatibilitySummary {
            engine_commit: parsed.engine_commit,
            policy: parsed.policy,
            total_profiles: parsed.summary.total_profiles,
            switch1_profiles: parsed.summary.switch1_profiles,
            switch2_profiles: parsed.summary.switch2_profiles,
            verified_counts: parsed.summary.verified_counts,
        };
        let profiles = parsed
            .profiles
            .into_iter()
            .map(|(k, v)| (k.to_ascii_uppercase(), v))
            .collect();
        Ok(Self { summary, profiles })
    }

    pub fn summary(&self) -> &CompatibilitySummary {
        &self.summary
    }

    pub fn contains_profile(&self, title_id: &str) -> bool {
        brand::normalize_title_id(title_id)
            .ok()
            .is_some_and(|tid| self.profiles.contains_key(&tid))
    }

    pub fn badge_for(&self, title_id: &str, platform: PlatformTarget) -> PlatformCompatibilityBadge {
        let Ok(tid) = brand::normalize_title_id(title_id) else {
            return generic_badge(platform);
        };
        let Some(prof) = self.profiles.get(&tid) else {
            return generic_badge(platform);
        };
        let key = platform_key(platform);
        let Some(entry) = prof.platforms.get(key) else {
            return generic_badge(platform);
        };
        let console_label = if prof.console == "switch2" {
            "Switch 2"
        } else {
            "Switch 1"
        };
        let label = entry.tier.default_label().to_string();
        let plat_name = platform_display(platform);
        let detail = match entry.tier {
            CompatibilityTier::VerifiedPlayable => {
                let mut parts = Vec::new();
                if let Some(dev) = entry.device.as_deref().filter(|s| !s.is_empty()) {
                    parts.push(dev);
                }
                if let Some(note) = entry.note.as_deref().filter(|s| !s.is_empty()) {
                    parts.push(note);
                }
                if parts.is_empty() {
                    crate::i18n::tf(
                        || format!("已在 {plat_name} 真机实测可玩（详见留档报告）"),
                        || format!("Verified playable on real {plat_name} hardware (see archived report)."),
                    )
                } else {
                    parts.join(" · ")
                }
            }
            CompatibilityTier::NxnativeProfile => crate::i18n::tf(
                || format!("已收录 {console_label} nxnative / karto-engine Profile，本机尚未实测留档。"),
                || format!("{console_label} nxnative / karto-engine profile is indexed; not yet hardware-verified on this platform."),
            ),
            CompatibilityTier::ProfileUnverified => crate::i18n::tf(
                || format!("已收录 {console_label} Profile，但 {plat_name} 尚无实机验证留档；Profile 收录数不等于可玩数量。"),
                || format!("{console_label} profile is indexed, but not yet verified on {plat_name} hardware. Profile count does not equal playable count."),
            ),
            CompatibilityTier::GenericMode => generic_badge(platform).detail,
        };

        PlatformCompatibilityBadge {
            platform,
            tier: entry.tier,
            label,
            detail,
            device: entry.device.clone(),
            report_path: entry.report.clone(),
            in_profile_index: true,
            has_compatibility_risk: entry.tier.has_compatibility_risk(),
            is_verified_playable: entry.tier.is_verified_playable(),
        }
    }

    pub fn matrix_for(&self, title_id: &str) -> GameCompatibilityMatrix {
        let norm = brand::normalize_title_id(title_id).unwrap_or_else(|_| title_id.to_ascii_uppercase());
        let prof = self.profiles.get(&norm);
        GameCompatibilityMatrix {
            title_id: norm.clone(),
            in_profile_index: prof.is_some(),
            console: prof.map(|p| p.console.clone()),
            mac: self.badge_for(&norm, PlatformTarget::MacOS),
            android: self.badge_for(&norm, PlatformTarget::Android),
            windows: self.badge_for(&norm, PlatformTarget::WindowsX64),
            ios: self.badge_for(&norm, PlatformTarget::IOS),
        }
    }
}

static CATALOG: OnceLock<RwLock<Arc<CompatibilityCatalog>>> = OnceLock::new();

fn shared() -> &'static RwLock<Arc<CompatibilityCatalog>> {
    CATALOG.get_or_init(|| {
        RwLock::new(Arc::new(
            CompatibilityCatalog::parse(EMBEDDED_PROFILES_INDEX).unwrap(),
        ))
    })
}

pub fn use_snapshot(root: Option<&std::path::Path>) -> std::io::Result<()> {
    let parsed = match root {
        Some(root) => CompatibilityCatalog::parse(&std::fs::read_to_string(
            root.join("design/profiles_index.json"),
        )?)?,
        None => CompatibilityCatalog::parse(EMBEDDED_PROFILES_INDEX)?,
    };
    *shared().write().unwrap() = Arc::new(parsed);
    Ok(())
}

pub fn catalog() -> Arc<CompatibilityCatalog> {
    shared().read().unwrap().clone()
}

pub fn summary() -> CompatibilitySummary {
    catalog().summary().clone()
}

pub fn badge_for(title_id: &str, platform: PlatformTarget) -> PlatformCompatibilityBadge {
    catalog().badge_for(title_id, platform)
}

pub fn matrix_for(title_id: &str) -> GameCompatibilityMatrix {
    catalog().matrix_for(title_id)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn embedded_catalog_separates_profile_inventory_from_verified_counts() {
        let s = summary();
        assert_eq!(s.total_profiles, 820);
        assert_eq!(s.switch2_profiles, 94);
        assert_eq!(s.switch1_profiles + s.switch2_profiles, s.total_profiles);
        for key in ["mac", "android", "windows", "ios"] {
            let count = s.verified_counts.get(key).copied().unwrap_or(0);
            assert!(count < s.total_profiles, "verified count must never equal totalProfiles");
        }
    }

    #[test]
    fn verified_playable_is_strictly_per_platform() {
        let ot2 = matrix_for("0100A3501946E000");
        assert!(ot2.in_profile_index);
        assert_eq!(ot2.mac.tier, CompatibilityTier::VerifiedPlayable);
        assert_eq!(ot2.mac.label, crate::i18n::t("已实测可玩", "Verified Playable"));
        assert_eq!(ot2.android.tier, CompatibilityTier::VerifiedPlayable);
        assert_eq!(ot2.ios.tier, CompatibilityTier::VerifiedPlayable);
        assert_eq!(ot2.windows.tier, CompatibilityTier::ProfileUnverified);
        assert_eq!(
            ot2.windows.label,
            crate::i18n::t("Profile 已收录 · 本平台未验证", "Profile Indexed · Unverified")
        );

        let sword = matrix_for("0100ABF008968000");
        assert_eq!(sword.mac.tier, CompatibilityTier::VerifiedPlayable);
        assert_eq!(sword.android.tier, CompatibilityTier::VerifiedPlayable);
        assert_eq!(sword.windows.tier, CompatibilityTier::VerifiedPlayable);
        assert_eq!(sword.ios.tier, CompatibilityTier::ProfileUnverified);
    }

    #[test]
    fn switch2_profiles_never_claim_verified_playable() {
        for tid in [
            "0400E95004038001",
            "0400C3F00006E000",
            "0400486024DEC000",
            "0400FF500E34A001",
        ] {
            let m = matrix_for(tid);
            assert!(m.in_profile_index, "missing Switch 2 profile {tid}");
            assert_eq!(m.mac.tier, CompatibilityTier::NxnativeProfile);
            assert_eq!(m.mac.label, "nxnative Profile");
            assert!(!m.mac.is_verified_playable);
            for b in [&m.android, &m.windows, &m.ios] {
                assert_eq!(b.tier, CompatibilityTier::ProfileUnverified);
                assert_eq!(
                    b.label,
                    crate::i18n::t("Profile 已收录 · 本平台未验证", "Profile Indexed · Unverified")
                );
                assert!(!b.is_verified_playable);
            }
        }
    }

    #[test]
    fn unknown_title_falls_back_to_generic_mode_with_risk_flag() {
        let m = matrix_for("0100DEADBEEF0000");
        assert!(!m.in_profile_index);
        for b in [&m.mac, &m.android, &m.windows, &m.ios] {
            assert_eq!(b.tier, CompatibilityTier::GenericMode);
            assert_eq!(b.label, crate::i18n::t("通用模式", "Generic Mode"));
            assert!(b.has_compatibility_risk);
            assert!(!b.is_verified_playable);
        }
    }
}
