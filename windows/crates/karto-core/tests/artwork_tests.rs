//! Integration tests for `karto_core::artwork` and `karto_core::artwork_verify`.

use chrono::Utc;
use karto_core::artwork::{
    match_game_artwork, read_metadata, resolve_cached_artwork, ArtworkFailureKind,
    ArtworkPixelSize, ArtworkQualityTier, ArtworkRegion, ArtworkTransport, HttpResponse,
};
use karto_core::artwork_verify::extract_verified_banner_url;
use karto_core::catalog::{CoverSelectionMode, GameCatalogEntry, PinnedCoverSource};
use karto_core::classifier::SwitchGeneration;
use karto_core::paths::KartoPaths;
use std::collections::BTreeMap;
use std::fs;
use tempfile::tempdir;

fn fake_png(w: u32, h: u32) -> Vec<u8> {
    let mut buf = Vec::from(*b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0DIHDR");
    buf.extend_from_slice(&w.to_be_bytes());
    buf.extend_from_slice(&h.to_be_bytes());
    buf.extend_from_slice(&[8, 6, 0, 0, 0, 0, 0, 0, 0]);
    buf
}

struct StubTransport {
    handler: Box<dyn Fn(&str) -> Option<HttpResponse> + Send + Sync>,
}

impl ArtworkTransport for StubTransport {
    fn fetch(&self, url: &str, _ua: Option<&str>, _timeout: u64) -> Option<HttpResponse> {
        (self.handler)(url)
    }
}

fn sample_entry(tid: &str) -> GameCatalogEntry {
    GameCatalogEntry {
        title_id: tid.into(),
        title: "TotK".into(),
        english_title: Some("Tears of the Kingdom".into()),
        switch_generation: SwitchGeneration::Switch1,
        base_version: Some("v0".into()),
        update_version: None,
        source_paths: vec![],
        requires_prod_keys: true,
        has_base: true,
        has_update: false,
        dlc_count: 0,
        total_size_bytes: 0,
        contains_compressed_container: false,
        warnings: vec![],
        exported_platforms: vec![],
        mac_app_path: None,
        windows_exe_path: None,
        windows_engine: None,
        android_apk_path: None,
        android_romfs_path: None,
        ios_framework_path: None,
        android_compat: Default::default(),
        windows_compat: Default::default(),
        mac_compat: Default::default(),
        ios_compat: Default::default(),
        in_profile_index: false,
        added_at: Utc::now(),
        is_favorite: false,
        cover_id: None,
        cover_focus: 0.5,
        cover_contain: false,
        prefers_local_cover: false,
        cover_selection_mode: Some(CoverSelectionMode::Auto),
        pinned_cover_source: None,
        app_icon_id: None,
        application_id: Some(tid.into()),
        program_id: Some(tid.into()),
        artwork_title_id: Some(tid.into()),
        program_index: None,
        identity_confidence: None,
        extra: BTreeMap::new(),
    }
}

#[test]
fn verifies_store_pages_rejects_kr_soft404_and_caches_verified_banner() {
    let dir = tempdir().unwrap();
    let paths = KartoPaths::new(dir.path().join("Karto"));
    paths.ensure_base_dirs().unwrap();
    let tid = "0100F2C0115B6000";
    let hk_png = fake_png(1280, 720);

    // Reject KR-style generic catalog page + sns.png
    assert!(extract_verified_banner_url(
        ArtworkRegion::Hk,
        "https://www.nintendo.com/kr/games/switch2/",
        r#"<meta property="og:image" content="https://www.nintendo.com/common/img/sns.png">"#
    )
    .is_none());

    // Reject US page whose og:image belongs to a different recommended game's NSUID
    assert!(extract_verified_banner_url(
        ArtworkRegion::Us,
        "https://www.nintendo.com/us/store/products/tears-of-the-kingdom-switch/",
        r#"<script id="__NEXT_DATA__">{"props":{"pageProps":{"product":{"nsuid":"70010000063714"}}}}</script><meta property="og:image" content="https://assets.nintendo.com/image/upload/store/software/switch/70010000099999/other.jpg">"#
    )
    .is_none());

    let transport = StubTransport {
        handler: Box::new(move |url| {
            if url == format!("https://ec.nintendo.com/apps/{tid}/HK") {
                return Some(HttpResponse {
                    status_code: 200,
                    final_url: "https://ec.nintendo.com/HK/zh/titles/70010000063714".into(),
                    body: br#"<meta property="og:image" content="https://img-eshop.cdn.nintendo.net/i/totk-hk.png">"#.to_vec(),
                });
            }
            if url == "https://img-eshop.cdn.nintendo.net/i/totk-hk.png" {
                return Some(HttpResponse {
                    status_code: 200,
                    final_url: url.into(),
                    body: hk_png.clone(),
                });
            }
            Some(HttpResponse { status_code: 404, final_url: url.into(), body: vec![] })
        }),
    };

    let entry = sample_entry(tid);
    let res = match_game_artwork(&paths, &entry, &transport, false, Utc::now());
    assert_eq!(res.source_label.as_deref(), Some(karto_core::i18n::t("港版官方", "HK Official")));
    assert!(res.banner_data_url.as_deref().is_some_and(|u| u.starts_with("data:image/png;base64,")));
    let meta = read_metadata(&paths, tid).unwrap();
    assert_eq!(meta.banner.as_ref().unwrap().quality_tier, ArtworkQualityTier::VerifiedOfficialHD);
    assert_eq!(meta.banner.as_ref().unwrap().pixel_size, Some(ArtworkPixelSize { width: 1280, height: 720 }));

    // User-pinned JP cover must never be overwritten by auto matching!
    let mut pinned = sample_entry(tid);
    let uuid = "11111111-2222-3333-4444-555555555555";
    fs::create_dir_all(paths.personal_covers_dir()).unwrap();
    fs::write(paths.personal_covers_dir().join(format!("{uuid}.jpg")), fake_png(1280, 720)).unwrap();
    pinned.cover_id = Some(uuid.into());
    pinned.prefers_local_cover = true;
    pinned.cover_selection_mode = Some(CoverSelectionMode::PinnedOnline);
    pinned.pinned_cover_source = Some(PinnedCoverSource {
        source: "nintendoStore".into(),
        region: Some("JP".into()),
        nsu_id: Some("D700".into()),
        label: "日版官方".into(),
    });
    let locked = resolve_cached_artwork(&paths, &pinned, Utc::now());
    assert_eq!(locked.selection_mode, CoverSelectionMode::PinnedOnline);
    assert_eq!(locked.source_label.as_deref(), Some(karto_core::i18n::t("日版官方", "JP Official")));
    assert!(!locked.needs_fetch);
}

#[test]
fn reads_shared_titledb_compact_index_and_backs_off_transient_failures() {
    let dir = tempdir().unwrap();
    let paths = KartoPaths::new(dir.path().join("Karto"));
    paths.ensure_base_dirs().unwrap();
    let tid = "0100ABF008968000";
    fs::create_dir_all(paths.titledb_dir()).unwrap();
    fs::write(
        paths.titledb_dir().join("HK.zh-index.json"),
        r#"{"0100ABF008968000":{"nsuID":"70010000021296","bannerURL":"https://img-eshop.cdn.nintendo.net/i/sword-hk.png","iconURL":"https://img-eshop.cdn.nintendo.net/i/sword-icon.png"}}"#,
    )
    .unwrap();

    let banner_png = fake_png(1920, 1080);
    let icon_png = fake_png(1024, 1024);
    let transport = StubTransport {
        handler: Box::new(move |url| {
            if url == "https://img-eshop.cdn.nintendo.net/i/sword-hk.png" {
                return Some(HttpResponse { status_code: 200, final_url: url.into(), body: banner_png.clone() });
            }
            if url == "https://img-eshop.cdn.nintendo.net/i/sword-icon.png" {
                return Some(HttpResponse { status_code: 200, final_url: url.into(), body: icon_png.clone() });
            }
            Some(HttpResponse { status_code: 404, final_url: url.into(), body: vec![] })
        }),
    };

    let entry = sample_entry(tid);
    let now = Utc::now();
    let res = match_game_artwork(&paths, &entry, &transport, false, now);
    assert_eq!(res.source_label.as_deref(), Some(karto_core::i18n::t("港版官方", "HK Official")));
    assert!(res.banner_data_url.is_some());
    assert!(res.cover_data_url.is_some());
    assert!(!res.needs_fetch);

    // Offline transient failure records 15-min backoff on BOTH banner and cover slots
    let offline_tid = "0100000000010000";
    let offline_entry = sample_entry(offline_tid);
    let offline_transport = StubTransport { handler: Box::new(|_| None) };
    let res2 = match_game_artwork(&paths, &offline_entry, &offline_transport, false, now);
    assert!(res2.banner_data_url.is_none());
    assert!(!res2.needs_fetch);
    let meta2 = read_metadata(&paths, offline_tid).unwrap();
    assert_eq!(meta2.banner.as_ref().unwrap().failure_kind, Some(ArtworkFailureKind::TransientError));
    assert_eq!(meta2.cover.as_ref().unwrap().failure_kind, Some(ArtworkFailureKind::TransientError));
    assert!(meta2.banner.as_ref().unwrap().next_retry_at.unwrap() > now);
    assert!(meta2.cover.as_ref().unwrap().next_retry_at.unwrap() > now);
}
