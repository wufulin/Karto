//! Implements the D-004 mandatory Android signing key generation/import & backup gate.
//!
//! Shares the exact `config/preferences.json` JSON format with macOS `KeystoreManager.swift`
//! and generates/verifies RSA-2048 PKCS#12 `karto-user.p12` without requiring JDK.

use crate::brand::{KEYSTORE_ALIAS, KEYSTORE_DNAME, KEYSTORE_FILENAME};
use crate::engine_layout::sha256_hex;
use crate::i18n::{self, UiLanguage};
use crate::paths::KartoPaths;
use crate::toolchain::{find_openssl_binary, which_binary};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fmt;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct KartoPreferences {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub keystore_backup_confirmed_at: Option<DateTime<Utc>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub keystore_backup_location: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub keystore_fingerprint_sha256: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub custom_export_directory: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub automatic_artwork_matching: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ui_language: Option<UiLanguage>,
    #[serde(flatten)]
    pub extra: BTreeMap<String, serde_json::Value>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct KeystoreBackupStatus {
    pub keystore_exists: bool,
    pub fingerprint_sha256: Option<String>,
    pub backup_confirmed_at: Option<DateTime<Utc>>,
    pub backup_location_hint: Option<String>,
    pub can_proceed_with_android_export: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum KeystoreError {
    BackupAcknowledgementRequired,
    SourceFileInvalid(String),
    GeneratorMissing,
    GeneratorFailed(String),
    BackupVerificationFailed,
    PreferencesCorrupt(String),
    Io(String),
}

impl fmt::Display for KeystoreError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::BackupAcknowledgementRequired => f.write_str(i18n::t("请先勾选确认你已在安全位置保留了该密钥的备份", "Confirm that you have backed up this signing key in a safe location")),
            Self::SourceFileInvalid(r) => write!(f, "{}{r}", i18n::t("密钥文件无效：", "Invalid key file: ")),
            Self::GeneratorMissing => f.write_str(i18n::t("未找到签名密钥生成工具（openssl 或 keytool）", "No signing key generator found (openssl or keytool)")),
            Self::GeneratorFailed(d) => write!(f, "{}{d}", i18n::t("生成签名密钥失败：", "Failed to generate signing key: ")),
            Self::BackupVerificationFailed => f.write_str(i18n::t("备份副本校验未通过，请重试或更换备份目录", "Backup copy verification failed; retry or pick another folder")),
            Self::PreferencesCorrupt(d) => write!(f, "{}{d}", i18n::t("配置文件无法解析，已拒绝覆盖以保护现有设置：", "Preferences file could not be parsed; refused to overwrite existing settings: ")),
            Self::Io(e) => write!(f, "{}{e}", i18n::t("文件系统错误：", "File system error: ")),
        }
    }
}

impl std::error::Error for KeystoreError {}

/// Strictly reads `config/preferences.json`. Returns `Ok(default)` only when the file does not
/// exist yet; returns `Err` when an existing file cannot be read or parsed so callers never
/// silently clobber user settings (such as D-004 keystore backup records).
pub fn read_preferences(paths: &KartoPaths) -> Result<KartoPreferences, KeystoreError> {
    let file = paths.preferences_file();
    if !file.exists() {
        return Ok(KartoPreferences::default());
    }
    let text = fs::read_to_string(&file).map_err(|e| KeystoreError::Io(e.to_string()))?;
    serde_json::from_str(&text).map_err(|e| KeystoreError::PreferencesCorrupt(e.to_string()))
}

pub fn load_preferences(paths: &KartoPaths) -> KartoPreferences {
    read_preferences(paths).unwrap_or_default()
}

pub fn save_preferences(paths: &KartoPaths, prefs: &KartoPreferences) -> Result<(), KeystoreError> {
    fs::create_dir_all(paths.config_dir()).map_err(|e| KeystoreError::Io(e.to_string()))?;
    let json = serde_json::to_string_pretty(prefs).map_err(|e| KeystoreError::Io(e.to_string()))?;
    let tmp = paths.config_dir().join("preferences.json.tmp");
    fs::write(&tmp, json + "\n").map_err(|e| KeystoreError::Io(e.to_string()))?;
    fs::rename(&tmp, paths.preferences_file()).map_err(|e| KeystoreError::Io(e.to_string()))
}

pub fn current_status(paths: &KartoPaths) -> KeystoreBackupStatus {
    let prefs = load_preferences(paths);
    let exists = paths.default_keystore_file().is_file();
    let confirmed_at = if exists {
        prefs.keystore_backup_confirmed_at
    } else {
        None
    };
    KeystoreBackupStatus {
        keystore_exists: exists,
        fingerprint_sha256: if exists {
            prefs.keystore_fingerprint_sha256
        } else {
            None
        },
        backup_confirmed_at: confirmed_at,
        backup_location_hint: if exists {
            prefs.keystore_backup_location
        } else {
            None
        },
        can_proceed_with_android_export: exists && confirmed_at.is_some(),
    }
}

/// Generates `config/keystore/karto-user.p12` (if absent), writes a SHA-256 verified backup copy
/// to `backup_dir`, and records confirmation in `config/preferences.json`.
pub fn generate_and_backup(
    paths: &KartoPaths,
    backup_dir: &Path,
    location_label: Option<&str>,
) -> Result<KeystoreBackupStatus, KeystoreError> {
    fs::create_dir_all(paths.keystore_dir()).map_err(|e| KeystoreError::Io(e.to_string()))?;
    let ks_path = paths.default_keystore_file();

    if !ks_path.is_file() {
        let password = std::env::var("KARTO_KEYSTORE_PASS").unwrap_or_else(|_| "android".into());
        if let Some(openssl) = find_openssl_binary() {
            generate_with_openssl(&openssl, &ks_path, &password)?;
        } else if let Some(keytool) = which_binary(if cfg!(target_os = "windows") {
            "keytool.exe"
        } else {
            "keytool"
        }) {
            generate_with_keytool(&keytool, &ks_path, &password)?;
        } else {
            return Err(KeystoreError::GeneratorMissing);
        }
    }

    let source_bytes = fs::read(&ks_path).map_err(|e| KeystoreError::Io(e.to_string()))?;
    let digest = sha256_hex(&source_bytes);

    fs::create_dir_all(backup_dir).map_err(|e| KeystoreError::Io(e.to_string()))?;
    let backup_file = backup_dir.join(KEYSTORE_FILENAME);
    fs::write(&backup_file, &source_bytes).map_err(|e| KeystoreError::Io(e.to_string()))?;

    let verify_bytes = fs::read(&backup_file).map_err(|e| KeystoreError::Io(e.to_string()))?;
    if sha256_hex(&verify_bytes) != digest {
        return Err(KeystoreError::BackupVerificationFailed);
    }

    let mut prefs = read_preferences(paths)?;
    let now = Utc::now();
    prefs.keystore_backup_confirmed_at = Some(now);
    prefs.keystore_backup_location = Some(
        location_label
            .map(str::to_string)
            .unwrap_or_else(|| backup_file.to_string_lossy().to_string()),
    );
    prefs.keystore_fingerprint_sha256 = Some(digest);
    save_preferences(paths, &prefs)?;

    Ok(current_status(paths))
}

/// Imports an existing `.p12` / `.jks` keystore; enforces mandatory backup confirmation (D-004).
pub fn import_existing(
    paths: &KartoPaths,
    source_file: &Path,
    acknowledged_backup: bool,
) -> Result<KeystoreBackupStatus, KeystoreError> {
    if !acknowledged_backup {
        return Err(KeystoreError::BackupAcknowledgementRequired);
    }
    if !source_file.is_file() {
        return Err(KeystoreError::SourceFileInvalid(i18n::t("所选文件不存在", "Selected file does not exist").into()));
    }
    let ext = source_file
        .extension()
        .and_then(|s| s.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    if !matches!(ext.as_str(), "p12" | "pfx" | "jks" | "keystore") {
        return Err(KeystoreError::SourceFileInvalid(
            i18n::t("仅支持 .p12 / .pfx / .jks / .keystore 密钥文件", "Only .p12 / .pfx / .jks / .keystore key files are supported").into(),
        ));
    }

    let data = fs::read(source_file).map_err(|e| KeystoreError::Io(e.to_string()))?;
    if data.len() < 64 {
        return Err(KeystoreError::SourceFileInvalid(
            i18n::t("密钥文件体积异常（过小或已损坏）", "Key file is unexpectedly small or corrupted").into(),
        ));
    }
    let digest = sha256_hex(&data);

    fs::create_dir_all(paths.keystore_dir()).map_err(|e| KeystoreError::Io(e.to_string()))?;
    fs::write(paths.default_keystore_file(), &data)
        .map_err(|e| KeystoreError::Io(e.to_string()))?;

    let mut prefs = read_preferences(paths)?;
    prefs.keystore_backup_confirmed_at = Some(Utc::now());
    let src_display = source_file.to_string_lossy();
    prefs.keystore_backup_location = Some(i18n::tf(
        || format!("已导入（用户已确认外部备份）：{src_display}"),
        || format!("Imported (external backup confirmed): {src_display}"),
    ));
    prefs.keystore_fingerprint_sha256 = Some(digest);
    save_preferences(paths, &prefs)?;

    Ok(current_status(paths))
}

fn generate_with_openssl(openssl: &Path, dest: &Path, password: &str) -> Result<(), KeystoreError> {
    let tmp_dir = dest
        .parent()
        .unwrap_or_else(|| Path::new("."))
        .join(format!(".karto-p12-{}", std::process::id()));
    fs::create_dir_all(&tmp_dir).map_err(|e| KeystoreError::Io(e.to_string()))?;

    let key_pem = tmp_dir.join("key.pem");
    let crt_pem = tmp_dir.join("crt.pem");
    let subj = format!("/{KEYSTORE_DNAME}");

    let res = (|| {
        let req = Command::new(openssl)
            .args([
                "req",
                "-x509",
                "-newkey",
                "rsa:2048",
                "-nodes",
                "-keyout",
                &key_pem.to_string_lossy(),
                "-out",
                &crt_pem.to_string_lossy(),
                "-days",
                "10000",
                "-subj",
                &subj,
                "-sha256",
            ])
            .output()
            .map_err(|e| KeystoreError::GeneratorFailed(e.to_string()))?;
        if !req.status.success() {
            return Err(KeystoreError::GeneratorFailed(
                String::from_utf8_lossy(&req.stderr).trim().to_string(),
            ));
        }

        let exp = Command::new(openssl)
            .args([
                "pkcs12",
                "-export",
                "-inkey",
                &key_pem.to_string_lossy(),
                "-in",
                &crt_pem.to_string_lossy(),
                "-out",
                &dest.to_string_lossy(),
                "-name",
                KEYSTORE_ALIAS,
                "-passout",
                &format!("pass:{password}"),
            ])
            .output()
            .map_err(|e| KeystoreError::GeneratorFailed(e.to_string()))?;
        if !exp.status.success() {
            return Err(KeystoreError::GeneratorFailed(
                String::from_utf8_lossy(&exp.stderr).trim().to_string(),
            ));
        }
        Ok(())
    })();

    let _ = fs::remove_dir_all(&tmp_dir);
    res
}

fn generate_with_keytool(keytool: &Path, dest: &Path, password: &str) -> Result<(), KeystoreError> {
    let out = Command::new(keytool)
        .args([
            "-genkeypair",
            "-keystore",
            &dest.to_string_lossy(),
            "-storetype",
            "PKCS12",
            "-storepass",
            password,
            "-keypass",
            password,
            "-alias",
            KEYSTORE_ALIAS,
            "-keyalg",
            "RSA",
            "-keysize",
            "2048",
            "-validity",
            "10000",
            "-dname",
            KEYSTORE_DNAME,
        ])
        .output()
        .map_err(|e| KeystoreError::GeneratorFailed(e.to_string()))?;
    if !out.status.success() {
        return Err(KeystoreError::GeneratorFailed(
            String::from_utf8_lossy(&out.stderr).trim().to_string(),
        ));
    }
    Ok(())
}

/// Suggests convenient backup folders on Windows / macOS.
pub fn suggested_backup_locations() -> Vec<(String, PathBuf)> {
    let mut out = Vec::new();
    if let Ok(onedrive) = std::env::var("OneDrive") {
        let p = PathBuf::from(onedrive);
        if p.is_dir() {
            out.push((i18n::t("OneDrive 云盘", "OneDrive").into(), p.join("Karto-KeyBackup")));
        }
    }
    let home = std::env::var("USERPROFILE")
        .or_else(|_| std::env::var("HOME"))
        .map(PathBuf::from)
        .unwrap_or_else(|_| PathBuf::from("."));
    out.push((i18n::t("文稿目录 (Documents)", "Documents").into(), home.join("Documents").join("Karto-KeyBackup")));
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    #[test]
    fn enforces_d004_backup_gate_for_generate_and_import() {
        let dir = tempdir().unwrap();
        let paths = KartoPaths::new(dir.path().join("Karto"));
        assert!(!current_status(&paths).can_proceed_with_android_export);

        // Import without acknowledgement must fail
        let fake_p12 = dir.path().join("existing.p12");
        fs::write(&fake_p12, vec![0x30u8; 128]).unwrap();
        assert_eq!(
            import_existing(&paths, &fake_p12, false),
            Err(KeystoreError::BackupAcknowledgementRequired)
        );

        // Import WITH acknowledgement unlocks Android export
        let st = import_existing(&paths, &fake_p12, true).unwrap();
        assert!(st.can_proceed_with_android_export);
        assert!(st.fingerprint_sha256.is_some());

        // Real OpenSSL generation + backup in a fresh sandbox (when openssl is present on host)
        if find_openssl_binary().is_some() {
            let paths2 = KartoPaths::new(dir.path().join("Karto2"));
            let backup = dir.path().join("backup");
            let gen = generate_and_backup(&paths2, &backup, Some("测试备份")).unwrap();
            assert!(gen.can_proceed_with_android_export);
            assert!(backup.join(KEYSTORE_FILENAME).is_file());
        }
    }
}
