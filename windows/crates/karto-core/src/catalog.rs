//! Game catalog persistence (`library/catalog.json`) bidirectionally compatible with macOS
//! `LibraryStore.swift` (unified camelCase wire schema: `titleID`, `coverID`, `appIconID`,
//! `applicationID`, `programID`, `artworkTitleID`, `coverSelectionMode`, `pinnedCoverSource`,
//! `iosFrameworkPath`, plus lossless preservation of any unknown extension fields).

use crate::brand::{self, PlatformTarget};
use crate::classifier::{GameImportWarning, GroupedGameInput, SwitchGeneration};
use crate::compat::{self, PlatformCompatibilityBadge};
use crate::paths::KartoPaths;
use crate::windows_engines::{self, WindowsEngineOption};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fs;
use std::io;
use std::path::PathBuf;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompatBadge {
    pub tier: String,
    pub label: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub detail: Option<String>,
    #[serde(default)]
    pub device: Option<String>,
    #[serde(default)]
    pub report_path: Option<String>,
    #[serde(default)]
    pub in_profile_index: bool,
    #[serde(default)]
    pub has_compatibility_risk: bool,
}

impl From<PlatformCompatibilityBadge> for CompatBadge {
    fn from(badge: PlatformCompatibilityBadge) -> Self {
        Self {
            tier: badge.tier.as_str().into(),
            label: badge.label,
            detail: Some(badge.detail),
            device: badge.device,
            report_path: badge.report_path,
            in_profile_index: badge.in_profile_index,
            has_compatibility_risk: badge.has_compatibility_risk,
        }
    }
}

impl Default for CompatBadge {
    fn default() -> Self {
        Self::from(compat::generic_badge(PlatformTarget::WindowsX64))
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum CoverSelectionMode {
    Auto,
    PinnedOnline,
    CustomLocal,
}

impl CoverSelectionMode {
    pub fn is_user_locked(self) -> bool {
        matches!(self, Self::PinnedOnline | Self::CustomLocal)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PinnedCoverSource {
    pub source: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub region: Option<String>,
    #[serde(rename = "nsuID", alias = "nsuId", default, skip_serializing_if = "Option::is_none")]
    pub nsu_id: Option<String>,
    pub label: String,
}

impl PinnedCoverSource {
    pub fn localized_label(&self) -> String {
        use crate::i18n::{t, tf};
        let region_name = self.region.as_deref().map(|r| match r.to_ascii_uppercase().as_str() {
            "HK" => t("港版", "HK"),
            "US" => t("美版", "US"),
            "JP" => t("日版", "JP"),
            "GB" | "EU" => t("欧版", "EU"),
            "CN" => t("国行", "CN"),
            _ => r,
        });
        match self.source.as_str() {
            "nintendoStore" | "titleDB" => match region_name {
                Some(r) => tf(|| format!("{r}官方"), || format!("{r} Official")),
                None => t("官方高清", "Official HD").into(),
            },
            "nlib" => t("高清备用图", "HD Fallback").into(),
            "embedded" | "seed" | "sidecar" => t("游戏自带图标", "Embedded Icon").into(),
            "fallbackCrop" => t("横图裁切", "Banner Crop").into(),
            _ => self.label.clone(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GameCatalogEntry {
    #[serde(rename = "titleID", alias = "titleId")]
    pub title_id: String,
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub english_title: Option<String>,
    pub switch_generation: SwitchGeneration,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub base_version: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub update_version: Option<String>,
    pub source_paths: Vec<String>,
    pub requires_prod_keys: bool,
    #[serde(default = "default_true")]
    pub has_base: bool,
    pub has_update: bool,
    pub dlc_count: usize,
    #[serde(default)]
    pub total_size_bytes: u64,
    #[serde(default)]
    pub contains_compressed_container: bool,
    #[serde(default)]
    pub warnings: Vec<GameImportWarning>,
    #[serde(default)]
    pub exported_platforms: Vec<PlatformTarget>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mac_app_path: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub windows_exe_path: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub windows_engine: Option<WindowsEngineOption>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub android_apk_path: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub android_romfs_path: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ios_framework_path: Option<String>,
    #[serde(default)]
    pub android_compat: CompatBadge,
    #[serde(default)]
    pub windows_compat: CompatBadge,
    #[serde(default)]
    pub mac_compat: CompatBadge,
    #[serde(default)]
    pub ios_compat: CompatBadge,
    #[serde(default)]
    pub in_profile_index: bool,
    #[serde(default = "Utc::now")]
    pub added_at: DateTime<Utc>,
    #[serde(default)]
    pub is_favorite: bool,
    #[serde(rename = "coverID", alias = "coverId", default, skip_serializing_if = "Option::is_none")]
    pub cover_id: Option<String>,
    #[serde(default = "default_cover_focus")]
    pub cover_focus: f64,
    #[serde(default)]
    pub cover_contain: bool,
    #[serde(default)]
    pub prefers_local_cover: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cover_selection_mode: Option<CoverSelectionMode>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pinned_cover_source: Option<PinnedCoverSource>,
    #[serde(rename = "appIconID", alias = "appIconId", default, skip_serializing_if = "Option::is_none")]
    pub app_icon_id: Option<String>,
    #[serde(rename = "applicationID", alias = "applicationId", default, skip_serializing_if = "Option::is_none")]
    pub application_id: Option<String>,
    #[serde(rename = "programID", alias = "programId", default, skip_serializing_if = "Option::is_none")]
    pub program_id: Option<String>,
    #[serde(rename = "artworkTitleID", alias = "artworkTitleId", default, skip_serializing_if = "Option::is_none")]
    pub artwork_title_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub program_index: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub identity_confidence: Option<String>,
    /// Preserves any future or platform-specific extension keys across cross-platform rewrites.
    #[serde(flatten)]
    pub extra: BTreeMap<String, serde_json::Value>,
}

fn default_true() -> bool {
    true
}

fn default_cover_focus() -> f64 {
    0.5
}

impl GameCatalogEntry {
    pub fn from_grouped(group: &GroupedGameInput) -> Self {
        let default_win =
            windows_engines::default_windows_engine(&group.base_title_id, group.generation);
        let matrix = compat::matrix_for(&group.base_title_id);

        Self {
            title_id: group.base_title_id.clone(),
            title: group.display_name.clone(),
            english_title: None,
            switch_generation: group.generation,
            base_version: group.base_version.clone(),
            update_version: group.latest_update_version.clone(),
            source_paths: group.items.iter().map(|i| i.path.clone()).collect(),
            requires_prod_keys: group.requires_prod_keys,
            has_base: group.has_base,
            has_update: group.has_update,
            dlc_count: group.dlc_count,
            total_size_bytes: group.total_size_bytes,
            contains_compressed_container: group.contains_compressed_container,
            warnings: group.warnings.clone(),
            exported_platforms: Vec::new(),
            mac_app_path: None,
            windows_exe_path: None,
            windows_engine: default_win,
            android_apk_path: None,
            android_romfs_path: None,
            ios_framework_path: None,
            android_compat: CompatBadge::from(matrix.android),
            windows_compat: CompatBadge::from(matrix.windows),
            mac_compat: CompatBadge::from(matrix.mac),
            ios_compat: CompatBadge::from(matrix.ios),
            in_profile_index: matrix.in_profile_index,
            added_at: Utc::now(),
            is_favorite: false,
            cover_id: None,
            cover_focus: 0.5,
            cover_contain: false,
            prefers_local_cover: false,
            cover_selection_mode: None,
            pinned_cover_source: None,
            app_icon_id: None,
            application_id: Some(group.base_title_id.clone()),
            program_id: Some(group.base_title_id.clone()),
            artwork_title_id: Some(group.base_title_id.clone()),
            program_index: None,
            identity_confidence: None,
            extra: BTreeMap::new(),
        }
    }

    pub fn refresh_compatibility(&mut self) {
        let matrix = compat::matrix_for(&self.title_id);
        self.in_profile_index = matrix.in_profile_index;
        self.mac_compat = CompatBadge::from(matrix.mac);
        self.android_compat = CompatBadge::from(matrix.android);
        self.windows_compat = CompatBadge::from(matrix.windows);
        self.ios_compat = CompatBadge::from(matrix.ios);
    }

    /// Mirrors Swift `GameCatalogEntry.effectiveCoverSelectionMode`:
    /// legacy entries with `prefersLocalCover == true && coverID != nil` migrate to `CustomLocal`.
    pub fn effective_cover_selection_mode(&self) -> CoverSelectionMode {
        if let Some(mode) = self.cover_selection_mode {
            return mode;
        }
        if self.prefers_local_cover && self.cover_id.is_some() {
            return CoverSelectionMode::CustomLocal;
        }
        CoverSelectionMode::Auto
    }

    pub fn effective_application_id(&self) -> &str {
        self.application_id.as_deref().unwrap_or(&self.title_id)
    }

    pub fn effective_program_id(&self) -> &str {
        self.program_id.as_deref().unwrap_or(&self.title_id)
    }

    pub fn effective_artwork_title_id(&self) -> &str {
        self.artwork_title_id
            .as_deref()
            .unwrap_or_else(|| self.effective_program_id())
    }

    /// Ordered deduplicated TitleID candidates mirroring macOS `GameIdentity.artworkLookupCandidates`.
    pub fn artwork_lookup_title_ids(&self) -> Vec<String> {
        let mut out = Vec::new();
        let mut push_norm = |raw: &str| {
            if let Ok(norm) = brand::normalize_title_id(raw) {
                if !out.contains(&norm) {
                    out.push(norm);
                }
            }
        };
        let primary = self.effective_artwork_title_id();
        push_norm(primary);
        if let Ok(norm) = brand::normalize_title_id(primary) {
            if let Ok(val) = u64::from_str_radix(&norm, 16) {
                if (val & 0xFFF) != 0 {
                    push_norm(&format!("{:016X}", val & !0xFFF));
                }
                if norm.starts_with("0400") {
                    let sw1 = format!("0100{}", &norm[4..12]) + "0000";
                    if sw1.len() == 16 {
                        push_norm(&sw1);
                    }
                    let sw1_base = format!("0100{}000", &norm[4..13]);
                    if sw1_base.len() == 16 {
                        push_norm(&sw1_base);
                    }
                }
            }
        }
        push_norm(self.effective_program_id());
        push_norm(self.effective_application_id());
        push_norm(&self.title_id);
        out
    }

    pub fn personal_cover_path(&self, paths: &KartoPaths) -> Option<PathBuf> {
        let id = self.cover_id.as_deref()?;
        let candidate = paths.personal_covers_dir().join(format!("{id}.jpg"));
        candidate.is_file().then_some(candidate)
    }

    pub fn matches_query(&self, query: &str) -> bool {
        let q = query.trim().to_ascii_lowercase();
        if q.is_empty() {
            return true;
        }
        self.title.to_ascii_lowercase().contains(&q)
            || self.title_id.to_ascii_lowercase().contains(&q)
            || self
                .english_title
                .as_deref()
                .is_some_and(|e| e.to_ascii_lowercase().contains(&q))
    }
}

pub fn load_catalog(paths: &KartoPaths) -> Vec<GameCatalogEntry> {
    let Ok(text) = fs::read_to_string(paths.catalog_file()) else {
        return Vec::new();
    };
    let mut entries: Vec<GameCatalogEntry> = serde_json::from_str(&text).unwrap_or_default();
    for entry in &mut entries {
        entry.refresh_compatibility();
        for w in &mut entry.warnings {
            w.message = w.localized_message();
        }
    }
    entries
}

pub fn set_game_favorite(
    paths: &KartoPaths,
    title_id: &str,
    is_favorite: bool,
) -> io::Result<Vec<GameCatalogEntry>> {
    let mut catalog = load_catalog(paths);
    if let Some(entry) = catalog
        .iter_mut()
        .find(|e| e.title_id.eq_ignore_ascii_case(title_id))
    {
        entry.is_favorite = is_favorite;
    }
    save_catalog(paths, &catalog)?;
    Ok(catalog)
}

pub fn save_catalog(paths: &KartoPaths, entries: &[GameCatalogEntry]) -> io::Result<()> {
    fs::create_dir_all(paths.library_dir())?;
    let json = serde_json::to_string_pretty(entries)
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))?;
    let tmp = paths.library_dir().join("catalog.json.tmp");
    fs::write(&tmp, json + "\n")?;
    fs::rename(&tmp, paths.catalog_file())
}

pub fn upsert_grouped_games(
    paths: &KartoPaths,
    groups: &[GroupedGameInput],
) -> io::Result<Vec<GameCatalogEntry>> {
    let mut catalog = load_catalog(paths);
    for group in groups {
        let incoming = GameCatalogEntry::from_grouped(group);
        if let Some(existing) = catalog.iter_mut().find(|e| e.title_id == incoming.title_id) {
            existing.source_paths = incoming.source_paths;
            existing.has_base = incoming.has_base;
            existing.has_update = incoming.has_update;
            existing.dlc_count = incoming.dlc_count;
            existing.total_size_bytes = incoming.total_size_bytes;
            existing.base_version = incoming.base_version;
            existing.update_version = incoming.update_version;
            existing.contains_compressed_container = incoming.contains_compressed_container;
            existing.warnings = incoming.warnings;
        } else {
            catalog.push(incoming);
        }
    }
    catalog.sort_by(|a, b| a.title.cmp(&b.title));
    save_catalog(paths, &catalog)?;
    Ok(catalog)
}

/// Persists real produced `.exe` or `.apk` (+ optional `.romfs`) paths into `catalog.json`.
pub fn record_export_artifact(
    paths: &KartoPaths,
    title_id: &str,
    platform: PlatformTarget,
    output_dir: &std::path::Path,
) -> io::Result<Vec<GameCatalogEntry>> {
    let mut catalog = load_catalog(paths);
    if let Some(entry) = catalog
        .iter_mut()
        .find(|e| e.title_id.eq_ignore_ascii_case(title_id))
    {
        if !entry.exported_platforms.contains(&platform) {
            entry.exported_platforms.push(platform);
        }
        if let Ok(read_dir) = fs::read_dir(output_dir) {
            let mut files: Vec<PathBuf> = read_dir
                .flatten()
                .map(|e| e.path())
                .filter(|p| p.is_file())
                .collect();
            files.sort();
            match platform {
                PlatformTarget::WindowsX64 => {
                    if let Some(exe) = files.iter().find(|p| {
                        p.extension()
                            .and_then(|s| s.to_str())
                            .is_some_and(|s| s.eq_ignore_ascii_case("exe"))
                    }) {
                        entry.windows_exe_path = Some(exe.to_string_lossy().to_string());
                    }
                }
                PlatformTarget::Android => {
                    if let Some(apk) = files.iter().find(|p| {
                        p.extension()
                            .and_then(|s| s.to_str())
                            .is_some_and(|s| s.eq_ignore_ascii_case("apk"))
                    }) {
                        entry.android_apk_path = Some(apk.to_string_lossy().to_string());
                    }
                    if let Some(romfs) = files.iter().find(|p| {
                        p.extension()
                            .and_then(|s| s.to_str())
                            .is_some_and(|s| s.eq_ignore_ascii_case("romfs"))
                    }) {
                        entry.android_romfs_path = Some(romfs.to_string_lossy().to_string());
                    }
                }
                _ => {}
            }
        }
    }
    save_catalog(paths, &catalog)?;
    Ok(catalog)
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    #[test]
    fn decodes_macos_catalog_json_backward_compatibly() {
        let mac_json = r#"[
          {
            "titleID": "0100A3501946E000",
            "title": "OCTOPATH TRAVELER II",
            "englishTitle": "Octopath Traveler II",
            "switchGeneration": "switch1",
            "sourcePaths": ["/tmp/ot2.nsz"],
            "requiresProdKeys": true,
            "hasBase": true,
            "hasUpdate": true,
            "dlcCount": 0,
            "exportedPlatforms": ["macOS", "android", "iOS"],
            "iosFrameworkPath": "/Users/test/Library/Application Support/Karto/ios-shell/frameworks/DmGame0100A3501946E000.framework",
            "isFavorite": true,
            "coverID": "11111111-2222-3333-4444-555555555555",
            "coverFocus": 0.32,
            "coverContain": true,
            "prefersLocalCover": true,
            "coverSelectionMode": "pinnedOnline",
            "pinnedCoverSource": {
              "source": "nintendoStore",
              "region": "JP",
              "nsuID": "D70010000063713",
              "label": "日版官方"
            },
            "appIconID": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
            "applicationID": "0100A3501946E000",
            "programID": "0100A3501946E000",
            "artworkTitleID": "0100A3501946E000",
            "programIndex": 0,
            "identityConfidence": "verified",
            "warnings": [{"kind": "identityConflict", "message": "conflict note"}],
            "futureCustomField": {"kept": true}
          }
        ]"#;
        let mac_entries: Vec<GameCatalogEntry> = serde_json::from_str(mac_json).unwrap();
        assert_eq!(mac_entries.len(), 1);
        let e = &mac_entries[0];
        assert_eq!(e.title_id, "0100A3501946E000");
        assert!(e.is_favorite);
        assert_eq!(e.cover_id.as_deref(), Some("11111111-2222-3333-4444-555555555555"));
        assert!((e.cover_focus - 0.32).abs() < 1e-9);
        assert!(e.cover_contain);
        assert_eq!(e.effective_cover_selection_mode(), CoverSelectionMode::PinnedOnline);
        assert_eq!(e.pinned_cover_source.as_ref().map(|s| s.label.as_str()), Some("日版官方"));
        assert_eq!(e.app_icon_id.as_deref(), Some("aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"));
        assert_eq!(e.program_index, Some(0));
        assert_eq!(e.identity_confidence.as_deref(), Some("verified"));
        assert!(e.ios_framework_path.is_some());
        assert!(e.extra.contains_key("futureCustomField"));

        // Re-serialize and verify exact canonical macOS casing (titleID, coverID, appIconID, applicationID, etc.).
        let reserialized = serde_json::to_string_pretty(&mac_entries).unwrap();
        assert!(reserialized.contains("\"titleID\""));
        assert!(!reserialized.contains("\"titleId\""));
        assert!(reserialized.contains("\"coverID\""));
        assert!(reserialized.contains("\"appIconID\""));
        assert!(reserialized.contains("\"applicationID\""));
        assert!(reserialized.contains("\"programID\""));
        assert!(reserialized.contains("\"artworkTitleID\""));
        assert!(reserialized.contains("\"nsuID\""));
        assert!(reserialized.contains("\"futureCustomField\""));

        let dir = tempdir().unwrap();
        let paths = KartoPaths::new(dir.path().join("Karto"));
        save_catalog(&paths, &mac_entries).unwrap();
        let loaded = load_catalog(&paths);
        assert_eq!(loaded.len(), 1);
        assert_eq!(loaded[0].title_id, "0100A3501946E000");
        assert!(loaded[0].in_profile_index);
        assert_eq!(loaded[0].android_compat.tier, "verified_playable");
        assert_eq!(
            loaded[0].android_compat.label,
            crate::i18n::t("已实测可玩", "Verified Playable")
        );
        assert_eq!(loaded[0].windows_compat.tier, "profile_unverified");
        assert_eq!(
            loaded[0].windows_compat.label,
            crate::i18n::t("Profile 已收录 · 本平台未验证", "Profile Indexed · Unverified")
        );
        assert!(loaded[0].is_favorite);
        assert_eq!(loaded[0].cover_id.as_deref(), Some("11111111-2222-3333-4444-555555555555"));
        assert_eq!(loaded[0].app_icon_id.as_deref(), Some("aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"));
        assert!(loaded[0].matches_query("octopath"));

        let win_out = dir.path().join("out-win");
        let and_out = dir.path().join("out-and");
        fs::create_dir_all(&win_out).unwrap();
        fs::create_dir_all(&and_out).unwrap();
        fs::write(win_out.join("game.exe"), b"MZ").unwrap();
        fs::write(and_out.join("Game.apk"), b"PK").unwrap();
        fs::write(and_out.join("Game.romfs"), b"DMROMFS1").unwrap();

        let after_win =
            record_export_artifact(&paths, "0100A3501946E000", PlatformTarget::WindowsX64, &win_out)
                .unwrap();
        assert!(after_win[0].exported_platforms.contains(&PlatformTarget::WindowsX64));
        assert_eq!(after_win[0].cover_id.as_deref(), Some("11111111-2222-3333-4444-555555555555"));
        assert!(after_win[0].is_favorite);
        assert!(after_win[0]
            .windows_exe_path
            .as_deref()
            .is_some_and(|p| p.ends_with("game.exe")));

        let after_and =
            record_export_artifact(&paths, "0100A3501946E000", PlatformTarget::Android, &and_out)
                .unwrap();
        assert!(after_and[0]
            .android_apk_path
            .as_deref()
            .is_some_and(|p| p.ends_with("Game.apk")));
        assert!(after_and[0]
            .android_romfs_path
            .as_deref()
            .is_some_and(|p| p.ends_with("Game.romfs")));
    }

    #[test]
    fn decodes_legacy_title_id_alias_from_earlier_windows_catalog() {
        let legacy_win = r#"[
          {
            "titleId": "0400C3F00006E000",
            "title": "Mario Kart World",
            "switchGeneration": "switch2",
            "sourcePaths": ["D:\\MKW.nup"],
            "requiresProdKeys": false,
            "hasUpdate": false,
            "dlcCount": 0
          }
        ]"#;
        let parsed: Vec<GameCatalogEntry> = serde_json::from_str(legacy_win).unwrap();
        assert_eq!(parsed[0].title_id, "0400C3F00006E000");
        assert!((parsed[0].cover_focus - 0.5).abs() < 1e-9);
        assert_eq!(parsed[0].effective_cover_selection_mode(), CoverSelectionMode::Auto);
    }
}
