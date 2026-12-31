//! Shared Save Vault data types, archive layout classification, and path safety guards (Phase W3).

use crate::i18n::{t, tf};
use serde::{Deserialize, Serialize};
use std::fmt;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SaveSlotKind {
    /// Four-platform shared `DM_SAVE` (`saves/<TID>/save/` + optional `save_device/`).
    DroidplayShared,
}

impl SaveSlotKind {
    pub fn display_label(self) -> &'static str {
        match self {
            Self::DroidplayShared => t("droidplay-x64（四端同源 DM_SAVE）", "droidplay-x64 (Unified DM_SAVE)"),
        }
    }

    pub fn short_slug(self) -> &'static str {
        match self {
            Self::DroidplayShared => "droidplay",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SaveSnapshotOrigin {
    Windows,
    Phone,
    Mac,
    PreRestore,
    Migration,
    Manual,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveSnapshotRecord {
    pub file_path: String,
    pub file_name: String,
    pub origin: SaveSnapshotOrigin,
    pub size_bytes: u64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveSlotStats {
    pub slot: SaveSlotKind,
    pub account_dir: String,
    pub device_dir: String,
    pub file_count: usize,
    pub total_bytes: u64,
    pub has_device_save: bool,
    pub sample_files: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveArchivePreview {
    pub archive_path: String,
    pub file_name: String,
    pub archive_bytes: u64,
    pub detected_title_id: Option<String>,
    pub title_id_matches_target: bool,
    pub detected_layout: String,
    pub save_file_count: usize,
    pub uncompressed_bytes: u64,
    pub has_device_save: bool,
    pub sample_entries: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveRestoreReport {
    pub target_slot: Option<SaveSlotKind>,
    pub restored_file_count: usize,
    pub pre_restore_backup_path: Option<String>,
    pub destination_dir: String,
    pub message: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SaveVaultError {
    InvalidTitleId(String),
    ArchiveNotFound(String),
    ArchiveInvalid(String),
    ArchiveEmpty,
    SourceSaveEmpty,
    Io(String),
}

impl fmt::Display for SaveVaultError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidTitleId(v) => f.write_str(&tf(|| format!("无效的 TitleID：{v}"), || format!("Invalid TitleID: {v}"))),
            Self::ArchiveNotFound(v) => f.write_str(&tf(|| format!("找不到存档包：{v}"), || format!("Save archive not found: {v}"))),
            Self::ArchiveInvalid(v) => f.write_str(&tf(|| format!("存档包无法读取或包含非法路径：{v}"), || format!("Unreadable save archive or invalid path: {v}"))),
            Self::ArchiveEmpty => f.write_str(t("该存档包中未包含有效的游戏存档文件", "This archive does not contain valid game save files")),
            Self::SourceSaveEmpty => f.write_str(t("本地存档目录为空，请先运行游戏并存档", "Local save folder is empty. Launch the game and save first.")),
            Self::Io(v) => f.write_str(&tf(|| format!("存档文件操作失败：{v}"), || format!("Save file operation failed: {v}"))),
        }
    }
}

impl std::error::Error for SaveVaultError {}

pub(crate) struct ClassifiedEntry<'a> {
    pub rel_path: &'a str,
    pub is_device: bool,
    pub layout_label: &'static str,
    pub is_flat: bool,
}

pub(crate) fn classify_snapshot_origin(
    file_name: &str,
    default_origin: SaveSnapshotOrigin,
) -> SaveSnapshotOrigin {
    let lower = file_name.to_ascii_lowercase();
    if lower.starts_with("pre-restore") || lower.starts_with("pre-import") {
        SaveSnapshotOrigin::PreRestore
    } else if lower.starts_with("migrate-") {
        SaveSnapshotOrigin::Migration
    } else if lower.starts_with("mac-") {
        SaveSnapshotOrigin::Mac
    } else if lower.starts_with("win-") {
        SaveSnapshotOrigin::Windows
    } else {
        default_origin
    }
}

pub(crate) fn classify_archive_entry<'a>(raw_name: &'a str, tid: &str) -> ClassifiedEntry<'a> {
    let std_label = t("Karto / Android / Mac 标准存档包", "Karto / Android / Mac Standard Save Archive");
    let dm_label = t("DM_SAVE 目录格式", "DM_SAVE Directory Layout");
    let tid_label = t("TitleID 目录格式", "TitleID Directory Layout");
    let flat_label = t("通用平铺格式", "Generic Flat Layout");

    let trimmed = raw_name.trim_start_matches('/');
    let prefix_saves_dev = format!("saves/{tid}_device/");
    if let Some(rest) = strip_prefix_case_insensitive(trimmed, &prefix_saves_dev) {
        return ClassifiedEntry { rel_path: rest, is_device: true, layout_label: std_label, is_flat: false };
    }
    let prefix_saves = format!("saves/{tid}/");
    if let Some(rest) = strip_prefix_case_insensitive(trimmed, &prefix_saves) {
        return ClassifiedEntry { rel_path: rest, is_device: false, layout_label: std_label, is_flat: false };
    }
    if let Some(after_saves) = strip_prefix_case_insensitive(trimmed, "saves/") {
        if let Some((first, rest)) = after_saves.split_once('/') {
            let clean = first.trim_end_matches("_device").trim_end_matches("_DEVICE");
            if clean.len() == 16 && clean.chars().all(|c| c.is_ascii_hexdigit()) {
                return ClassifiedEntry {
                    rel_path: rest,
                    is_device: first.to_ascii_lowercase().ends_with("_device"),
                    layout_label: std_label,
                    is_flat: false,
                };
            }
        }
    }
    let prefix_tid = format!("{tid}/");
    if let Some(rest) = strip_prefix_case_insensitive(trimmed, "save_device/") {
        return ClassifiedEntry { rel_path: rest, is_device: true, layout_label: dm_label, is_flat: false };
    }
    if let Some(rest) = strip_prefix_case_insensitive(trimmed, "save/") {
        return ClassifiedEntry { rel_path: rest, is_device: false, layout_label: dm_label, is_flat: false };
    }
    if let Some(rest) = strip_prefix_case_insensitive(trimmed, &prefix_tid) {
        return ClassifiedEntry { rel_path: rest, is_device: false, layout_label: tid_label, is_flat: false };
    }
    ClassifiedEntry { rel_path: trimmed, is_device: false, layout_label: flat_label, is_flat: true }
}

pub(crate) fn is_metadata_entry(name: &str) -> bool {
    let lower = name.to_ascii_lowercase();
    if lower.contains("__macosx/") {
        return true;
    }
    let base = lower.rsplit('/').next().unwrap_or(&lower);
    matches!(base, "readme.txt" | "xattrs.tsv" | ".ds_store" | "thumbs.db")
}

pub(crate) fn validate_zip_entry_path(name: &str) -> Result<(), SaveVaultError> {
    let normalized = name.replace('\\', "/");
    if normalized.starts_with('/')
        || normalized.contains(':')
        || normalized.split('/').any(|seg| seg == "..")
    {
        return Err(SaveVaultError::ArchiveInvalid(tf(
            || format!("检测到越界路径条目：{name}"),
            || format!("Path traversal entry detected: {name}"),
        )));
    }
    Ok(())
}

pub(crate) fn strip_prefix_case_insensitive<'a>(text: &'a str, prefix: &str) -> Option<&'a str> {
    if text.len() >= prefix.len() && text[..prefix.len()].eq_ignore_ascii_case(prefix) {
        Some(&text[prefix.len()..])
    } else {
        None
    }
}
