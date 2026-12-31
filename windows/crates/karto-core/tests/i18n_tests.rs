//! Bilingual (`zh-Hans` / `en`) integration tests for `karto-core`.
//! Lives in its own integration test binary with a mutex guard so mutating global `i18n`
//! state never races with parallel unit tests in `src/lib.rs`.

use karto_core::adb;
use karto_core::brand::PlatformTarget;
use karto_core::build_log::{self, ExportMilestoneKind};
use karto_core::catalog::PinnedCoverSource;
use karto_core::compat;
use karto_core::i18n::{self, ResolvedLanguage, UiLanguage};
use karto_core::keystore::{self, KartoPreferences};
use karto_core::paths::KartoPaths;
use karto_core::save_types::SaveSlotKind;
use karto_core::storage::{self, StorageDeletablePartId};
use karto_core::toolchain;
use karto_core::turnip::TurnipDriverError;
use karto_core::windows_engines::WindowsEngineOption;
use std::sync::Mutex;
use tempfile::tempdir;

static LANG_LOCK: Mutex<()> = Mutex::new(());

struct LangResetGuard;
impl Drop for LangResetGuard {
    fn drop(&mut self) {
        i18n::set_language(UiLanguage::ZhHans, None);
    }
}

fn has_cjk(s: &str) -> bool {
    s.chars().any(|c| ('\u{4E00}'..='\u{9FFF}').contains(&c))
}

#[test]
fn core_outputs_switch_cleanly_between_english_and_chinese() {
    let _lock = LANG_LOCK.lock().unwrap();
    let _guard = LangResetGuard;

    // 1. Switch to English and assert zero stray CJK characters across all user-facing APIs
    assert_eq!(i18n::set_language(UiLanguage::En, None), ResolvedLanguage::En);
    assert!(i18n::is_english());

    let ot2 = compat::matrix_for("0100A3501946E000");
    assert_eq!(ot2.mac.label, "Verified Playable");
    assert!(!has_cjk(&ot2.mac.detail));
    assert_eq!(ot2.windows.label, "Profile Indexed · Unverified");
    assert!(!has_cjk(&ot2.windows.detail));

    let unknown = compat::matrix_for("0100DEADBEEF0000");
    assert_eq!(unknown.windows.label, "Generic Mode");
    assert!(!has_cjk(&unknown.windows.detail));

    for guide in adb::usb_debugging_guides() {
        assert!(!has_cjk(&guide.brand), "USB guide brand leaked CJK: {}", guide.brand);
        for step in &guide.steps {
            assert!(!has_cjk(step), "USB guide step leaked CJK: {step}");
        }
    }

    for eng in [
        WindowsEngineOption::TotkPcRecomp,
        WindowsEngineOption::MkwRecomp,
        WindowsEngineOption::DroidplayX64,
    ] {
        let d = eng.descriptor();
        assert!(!has_cjk(&d.display_name), "Engine display_name leaked CJK: {}", d.display_name);
        assert!(!has_cjk(&d.short_name), "Engine short_name leaked CJK: {}", d.short_name);
        assert!(!has_cjk(&d.accepted_inputs));
        assert!(!has_cjk(&d.save_badge));
        assert!(!has_cjk(&d.notes));
    }

    for part in [
        StorageDeletablePartId::BuildWork,
        StorageDeletablePartId::BuildSeed,
        StorageDeletablePartId::WindowsExport,
        StorageDeletablePartId::AndroidExport,
        StorageDeletablePartId::CoverCache,
    ] {
        assert!(!has_cjk(part.title()));
        assert!(!has_cjk(part.rebuild_note()));
    }

    let dir = tempdir().unwrap();
    let paths = KartoPaths::new(dir.path().join("Karto"));
    paths.ensure_base_dirs().unwrap();
    let survey = storage::survey_game_storage(&paths, "0100A3501946E000", "OT2", None, &[]).unwrap();
    for item in &survey.protected_items {
        assert!(!has_cjk(&item.title), "Protected item leaked CJK: {}", item.title);
        assert!(!has_cjk(&item.detail), "Protected detail leaked CJK: {}", item.detail);
    }

    let woa = toolchain::assess_host_architecture("windows", "aarch64");
    assert!(woa.message.contains("D-008"));
    assert!(!has_cjk(&woa.message));

    let fail = build_log::classify_failure(
        &["INSTALL_FAILED_UPDATE_INCOMPATIBLE".into()],
        PlatformTarget::Android,
        ExportMilestoneKind::InstallAndPushData,
    );
    assert!(!has_cjk(&fail.headline));
    assert!(!has_cjk(&fail.detail));

    assert!(!has_cjk(SaveSlotKind::DroidplayShared.display_label()));
    assert!(!has_cjk(&TurnipDriverError::WrongArchitecture(62).to_string()));

    let pinned = PinnedCoverSource {
        source: "nintendoStore".into(),
        region: Some("JP".into()),
        nsu_id: Some("70010000058042".into()),
        label: "日版官方".into(),
    };
    assert_eq!(pinned.localized_label(), "JP Official");

    // 2. Switch back to Simplified Chinese
    assert_eq!(i18n::set_language(UiLanguage::ZhHans, None), ResolvedLanguage::ZhHans);
    assert_eq!(compat::matrix_for("0100A3501946E000").mac.label, "已实测可玩");
    assert_eq!(compat::matrix_for("0100DEADBEEF0000").windows.label, "通用模式");
    assert_eq!(pinned.localized_label(), "日版官方");
}

#[test]
fn preferences_ui_language_roundtrips_with_macos_schema() {
    let dir = tempdir().unwrap();
    let paths = KartoPaths::new(dir.path().join("Karto"));
    paths.ensure_base_dirs().unwrap();

    let mut prefs = KartoPreferences::default();
    prefs.ui_language = Some(UiLanguage::En);
    keystore::save_preferences(&paths, &prefs).unwrap();

    let raw = std::fs::read_to_string(paths.preferences_file()).unwrap();
    assert!(raw.contains("\"uiLanguage\""));
    assert!(raw.contains("\"en\""));

    let loaded = keystore::load_preferences(&paths);
    assert_eq!(loaded.ui_language, Some(UiLanguage::En));
}

#[test]
fn preferences_read_tolerates_bcp47_and_refuses_to_overwrite_corrupt_file() {
    let dir = tempdir().unwrap();
    let paths = KartoPaths::new(dir.path().join("Karto"));
    paths.ensure_base_dirs().unwrap();

    // 1. BCP-47 locale value ("en-US") and unknown fields must round-trip without wiping keystore/export prefs
    let raw = r#"{
  "keystoreBackupConfirmedAt": "2026-11-02T00:00:00Z",
  "customExportDirectory": "D:/Exports",
  "automaticArtworkMatching": false,
  "uiLanguage": "en-US",
  "macosCustomFlag": true
}"#;
    std::fs::write(paths.preferences_file(), raw).unwrap();

    let mut prefs = keystore::read_preferences(&paths).expect("en-US must deserialize cleanly");
    assert_eq!(prefs.ui_language, Some(UiLanguage::En));
    assert!(prefs.keystore_backup_confirmed_at.is_some());
    assert_eq!(prefs.custom_export_directory.as_deref(), Some("D:/Exports"));
    assert_eq!(prefs.automatic_artwork_matching, Some(false));
    assert_eq!(prefs.extra.get("macosCustomFlag"), Some(&serde_json::json!(true)));

    prefs.ui_language = Some(UiLanguage::ZhHans);
    keystore::save_preferences(&paths, &prefs).unwrap();

    let after = keystore::read_preferences(&paths).unwrap();
    assert_eq!(after.ui_language, Some(UiLanguage::ZhHans));
    assert!(after.keystore_backup_confirmed_at.is_some());
    assert_eq!(after.custom_export_directory.as_deref(), Some("D:/Exports"));
    assert_eq!(after.automatic_artwork_matching, Some(false));
    assert_eq!(after.extra.get("macosCustomFlag"), Some(&serde_json::json!(true)));

    // 2. Truly corrupt preferences.json must return Err so callers never clobber disk settings
    let corrupt = r#"{"keystoreBackupConfirmedAt": "not-a-timestamp", "customExportDirectory": "D:/KeepMe"}"#;
    std::fs::write(paths.preferences_file(), corrupt).unwrap();
    let err = keystore::read_preferences(&paths).unwrap_err();
    assert!(matches!(err, keystore::KeystoreError::PreferencesCorrupt(_)));
    assert_eq!(std::fs::read_to_string(paths.preferences_file()).unwrap(), corrupt);
}

#[test]
fn catalog_favorite_persists_and_import_warnings_relocalize_on_reload() {
    let _lock = LANG_LOCK.lock().unwrap();
    let _guard = LangResetGuard;

    let dir = tempdir().unwrap();
    let paths = KartoPaths::new(dir.path().join("Karto"));
    paths.ensure_base_dirs().unwrap();

    let seed_json = r#"[
  {
    "titleID": "0100A3501946E000",
    "title": "歧路旅人 II",
    "englishTitle": "OCTOPATH TRAVELER II",
    "switchGeneration": "switch1",
    "sourcePaths": ["D:/Games/ot2_upd.nsp"],
    "requiresProdKeys": true,
    "hasBase": false,
    "hasUpdate": true,
    "dlcCount": 0,
    "totalSizeBytes": 1024,
    "containsCompressedContainer": false,
    "warnings": [
      {
        "kind": "updateOnlyWithoutBase",
        "message": "只检测到更新包，缺少游戏本体（请一并拖入本体文件）"
      }
    ],
    "exportedPlatforms": [],
    "isFavorite": false
  }
]"#;
    std::fs::write(paths.catalog_file(), seed_json).unwrap();

    // Persist favorite toggle to disk
    let updated = karto_core::catalog::set_game_favorite(&paths, "0100A3501946E000", true).unwrap();
    assert!(updated[0].is_favorite);
    let raw_after = std::fs::read_to_string(paths.catalog_file()).unwrap();
    assert!(raw_after.contains("\"isFavorite\": true"));

    // Switch to English and reload catalog -> warning message dynamically updates to English
    i18n::set_language(UiLanguage::En, None);
    let reloaded = karto_core::catalog::load_catalog(&paths);
    assert!(reloaded[0].is_favorite);
    assert_eq!(reloaded[0].warnings.len(), 1);
    assert!(!has_cjk(&reloaded[0].warnings[0].message));
    assert!(reloaded[0].warnings[0].message.contains("Update detected without base game"));
}
