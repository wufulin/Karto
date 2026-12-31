//! Cross-platform artwork cache, verified Nintendo regional store & TitleDB matcher,
//! and `<TID>-meta.json` reader/writer mirroring macOS `ArtworkCache.swift` / `ArtworkFetchPipeline.swift`.
//!
//! Zero external HTTP crate bloat: uses Windows 11 / macOS built-in `curl` via a pluggable
//! `ArtworkTransport` trait (fully mocked in unit tests), delegating anti-misattribution &
//! image dimension verification to `artwork_verify.rs`.

use crate::artwork_verify::{
    encode_file_as_data_url, extract_verified_banner_url, find_cached_file, find_seed_icon,
    image_extension, is_allowed_image_url, is_generic_placeholder_url, valid_banner_dimensions,
    valid_square_dimensions, write_atomic,
};
use crate::brand;
use crate::catalog::{CoverSelectionMode, GameCatalogEntry};
use crate::paths::KartoPaths;
use chrono::{DateTime, Duration, Utc};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fs;
use std::process::Command;

pub use crate::artwork_verify::{
    encode_file_as_data_url as file_to_data_url, extract_verified_banner_url as verify_banner_url,
    image_pixel_size, verify_store_product_page,
};

pub const BROWSER_USER_AGENT: &str =
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum ArtworkRegion {
    #[serde(rename = "HK")]
    Hk,
    #[serde(rename = "US")]
    Us,
    #[serde(rename = "JP")]
    Jp,
    #[serde(rename = "GB")]
    Gb,
    #[serde(rename = "CN")]
    Cn,
}

impl ArtworkRegion {
    pub const DEFAULT_ORDER: &'static [Self] = &[Self::Hk, Self::Us, Self::Jp, Self::Gb];

    pub fn code(self) -> &'static str {
        match self {
            Self::Hk => "HK",
            Self::Us => "US",
            Self::Jp => "JP",
            Self::Gb => "GB",
            Self::Cn => "CN",
        }
    }

    pub fn display_name(self) -> &'static str {
        use crate::i18n::t;
        match self {
            Self::Hk => t("港版", "HK"),
            Self::Us => t("美版", "US"),
            Self::Jp => t("日版", "JP"),
            Self::Gb => t("欧版", "EU"),
            Self::Cn => t("国行", "CN"),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ArtworkQualityTier {
    LegacyUnverified,
    FallbackCrop,
    Embedded,
    Nlib,
    VerifiedOfficialHD,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ArtworkFailureKind {
    NotFound,
    TransientError,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ArtworkPixelSize {
    pub width: u32,
    pub height: u32,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ArtworkSlotMetadata {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub source: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub region: Option<ArtworkRegion>,
    #[serde(rename = "nsuID", alias = "nsuId", default, skip_serializing_if = "Option::is_none")]
    pub nsu_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pixel_size: Option<ArtworkPixelSize>,
    pub quality_tier: ArtworkQualityTier,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub fetched_at: Option<DateTime<Utc>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_attempt_at: Option<DateTime<Utc>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub failure_kind: Option<ArtworkFailureKind>,
    #[serde(default)]
    pub consecutive_failures: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub next_retry_at: Option<DateTime<Utc>>,
}

impl ArtworkSlotMetadata {
    pub fn can_retry(&self, now: DateTime<Utc>) -> bool {
        self.next_retry_at.is_none_or(|t| now >= t)
    }

    pub fn human_label(&self) -> Option<String> {
        use crate::i18n::{t, tf};
        match self.source.as_deref() {
            Some("nintendoStore") | Some("titleDB") => Some(match self.region {
                Some(r) => tf(|| format!("{}官方", r.display_name()), || format!("{} Official", r.display_name())),
                None => t("官方高清", "Official HD").into(),
            }),
            Some("nlib") => Some(t("高清备用图", "HD Fallback").into()),
            Some("embedded") | Some("seed") | Some("sidecar") => Some(t("游戏自带图标", "Embedded Icon").into()),
            Some("fallbackCrop") => Some(t("横图裁切", "Banner Crop").into()),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GameArtworkMetadata {
    pub schema_version: u32,
    #[serde(rename = "titleID", alias = "titleId")]
    pub title_id: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub banner: Option<ArtworkSlotMetadata>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cover: Option<ArtworkSlotMetadata>,
}

/// UI-ready resolved artwork summary delivered to `windows/ui/` via Tauri IPC.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ResolvedGameArtwork {
    #[serde(rename = "titleID")]
    pub title_id: String,
    pub selection_mode: CoverSelectionMode,
    pub pinned_label: Option<String>,
    pub source_label: Option<String>,
    pub banner_path: Option<String>,
    pub cover_path: Option<String>,
    pub banner_data_url: Option<String>,
    pub cover_data_url: Option<String>,
    pub cover_focus: f64,
    pub cover_contain: bool,
    pub needs_fetch: bool,
}

#[derive(Debug, Clone)]
pub struct HttpResponse {
    pub status_code: u16,
    pub final_url: String,
    pub body: Vec<u8>,
}

pub trait ArtworkTransport: Send + Sync {
    fn fetch(&self, url: &str, user_agent: Option<&str>, timeout_secs: u64) -> Option<HttpResponse>;
}

/// Uses Windows 11 / macOS built-in `curl` with strict timeout and redirect tracking (`%{url_effective}`).
pub struct CurlArtworkTransport;

impl ArtworkTransport for CurlArtworkTransport {
    fn fetch(&self, url: &str, user_agent: Option<&str>, timeout_secs: u64) -> Option<HttpResponse> {
        let exe = if cfg!(target_os = "windows") { "curl.exe" } else { "curl" };
        let marker = "\n__KARTO_META__:";
        let mut cmd = Command::new(exe);
        cmd.args([
            "-sSL",
            "--max-redirs",
            "6",
            "--max-time",
            &timeout_secs.to_string(),
            "-H",
            "Accept-Language: zh-HK,zh-TW;q=0.9,zh-CN;q=0.8,en-US;q=0.7",
            "-w",
            &format!("{marker}%{{http_code}}|%{{url_effective}}"),
        ]);
        if let Some(ua) = user_agent {
            cmd.args(["-A", ua]);
        }
        cmd.arg(url);
        let output = cmd.output().ok()?;
        if !output.status.success() {
            return None;
        }
        let raw = output.stdout;
        let needle = marker.as_bytes();
        let pos = raw.windows(needle.len()).rposition(|w| w == needle)?;
        let body = raw[..pos].to_vec();
        let trailer = std::str::from_utf8(&raw[pos + needle.len()..]).ok()?;
        let (code_str, final_url) = trailer.split_once('|')?;
        let status_code = code_str.trim().parse::<u16>().ok()?;
        Some(HttpResponse {
            status_code,
            final_url: final_url.trim().to_string(),
            body,
        })
    }
}

pub fn resolve_cached_artwork_now(
    paths: &KartoPaths,
    entry: &GameCatalogEntry,
) -> ResolvedGameArtwork {
    resolve_cached_artwork(paths, entry, Utc::now())
}

pub fn match_game_artwork_now(
    paths: &KartoPaths,
    entry: &GameCatalogEntry,
    transport: &dyn ArtworkTransport,
    force_refresh: bool,
) -> ResolvedGameArtwork {
    match_game_artwork(paths, entry, transport, force_refresh, Utc::now())
}

/// Reads cached & personal artwork for a single catalog entry without network I/O.
pub fn resolve_cached_artwork(
    paths: &KartoPaths,
    entry: &GameCatalogEntry,
    now: DateTime<Utc>,
) -> ResolvedGameArtwork {
    let tid = brand::normalize_title_id(&entry.title_id).unwrap_or_else(|_| entry.title_id.to_uppercase());
    let mode = entry.effective_cover_selection_mode();
    let pinned_label = entry.pinned_cover_source.as_ref().map(|s| s.localized_label());

    if mode.is_user_locked() {
        if let Some(personal) = entry.personal_cover_path(paths) {
            let data_url = encode_file_as_data_url(&personal);
            let path_str = personal.to_string_lossy().to_string();
            return ResolvedGameArtwork {
                title_id: tid,
                selection_mode: mode,
                pinned_label: pinned_label.clone(),
                source_label: pinned_label.or_else(|| Some(crate::i18n::t("本地图片", "Local Image").into())),
                banner_path: Some(path_str.clone()),
                cover_path: Some(path_str),
                banner_data_url: data_url.clone(),
                cover_data_url: data_url,
                cover_focus: entry.cover_focus,
                cover_contain: entry.cover_contain,
                needs_fetch: false,
            };
        }
    }

    let lookup = entry.artwork_lookup_title_ids();
    let banner_file = find_cached_file(&paths.covers_dir(), &format!("{tid}-banner"));
    let cover_file = find_cached_file(&paths.covers_dir(), &format!("{tid}-cover"))
        .or_else(|| lookup.iter().find_map(|id| find_seed_icon(paths, id)))
        .or_else(|| find_cached_file(&paths.covers_dir(), &format!("{tid}-embedded")))
        .or_else(|| entry.personal_cover_path(paths));
    let meta = read_metadata(paths, &tid);

    let needs_banner = match (&banner_file, meta.as_ref().and_then(|m| m.banner.as_ref())) {
        (None, Some(slot)) => slot.can_retry(now),
        (None, None) => true,
        (Some(_), None) => true,
        (Some(_), Some(slot)) => slot.quality_tier < ArtworkQualityTier::VerifiedOfficialHD && slot.can_retry(now),
    };
    let needs_cover = match (&cover_file, meta.as_ref().and_then(|m| m.cover.as_ref())) {
        (None, Some(slot)) => slot.can_retry(now),
        (None, None) => true,
        (Some(_), Some(slot)) => slot.quality_tier < ArtworkQualityTier::Nlib && slot.can_retry(now),
        (Some(_), None) => false,
    };

    let source_label = meta
        .as_ref()
        .and_then(|m| m.banner.as_ref().and_then(ArtworkSlotMetadata::human_label))
        .or_else(|| {
            if banner_file.is_some() {
                Some(crate::i18n::t("高清封面", "HD Cover").into())
            } else if cover_file.is_some() {
                Some(crate::i18n::t("游戏图标", "Game Icon").into())
            } else {
                None
            }
        });

    ResolvedGameArtwork {
        title_id: tid,
        selection_mode: mode,
        pinned_label,
        source_label,
        banner_data_url: banner_file.as_deref().and_then(encode_file_as_data_url),
        cover_data_url: cover_file.as_deref().and_then(encode_file_as_data_url),
        banner_path: banner_file.map(|p| p.to_string_lossy().to_string()),
        cover_path: cover_file.map(|p| p.to_string_lossy().to_string()),
        cover_focus: entry.cover_focus,
        cover_contain: entry.cover_contain,
        needs_fetch: needs_banner || needs_cover,
    }
}

/// Fetches verified banner & square cover for an `.auto` catalog entry (or forced manual refresh),
/// updating `library/covers/<TID>-{banner,cover,meta}` atomically and preserving existing images on failure.
pub fn match_game_artwork(
    paths: &KartoPaths,
    entry: &GameCatalogEntry,
    transport: &dyn ArtworkTransport,
    force_refresh: bool,
    now: DateTime<Utc>,
) -> ResolvedGameArtwork {
    let mode = entry.effective_cover_selection_mode();
    if mode.is_user_locked() && !force_refresh {
        return resolve_cached_artwork(paths, entry, now);
    }

    let Ok(tid) = brand::normalize_title_id(&entry.title_id) else {
        return resolve_cached_artwork(paths, entry, now);
    };
    let lookup = entry.artwork_lookup_title_ids();
    let existing_banner = find_cached_file(&paths.covers_dir(), &format!("{tid}-banner"));
    let existing_cover = find_cached_file(&paths.covers_dir(), &format!("{tid}-cover"));
    let has_local_icon = lookup.iter().any(|id| find_seed_icon(paths, id).is_some())
        || find_cached_file(&paths.covers_dir(), &format!("{tid}-embedded")).is_some();
    let mut meta = read_metadata(paths, &tid).unwrap_or(GameArtworkMetadata {
        schema_version: 1,
        title_id: tid.clone(),
        banner: None,
        cover: None,
    });

    let should_banner = force_refresh
        || match (&existing_banner, &meta.banner) {
            (None, Some(s)) => s.can_retry(now),
            (None, None) => true,
            (Some(_), None) => true,
            (Some(_), Some(s)) => s.quality_tier < ArtworkQualityTier::VerifiedOfficialHD && s.can_retry(now),
        };

    if should_banner {
        let current_tier = meta
            .banner
            .as_ref()
            .map(|s| s.quality_tier)
            .unwrap_or(ArtworkQualityTier::LegacyUnverified);
        let outcome = fetch_banner_bytes(
            paths,
            &lookup,
            transport,
            existing_banner.is_some(),
            current_tier,
            force_refresh,
        );
        match outcome {
            BannerFetch::Found { bytes, source, region, nsu_id, width, height, tier } => {
                let ext = image_extension(&bytes);
                let _ = write_atomic(&paths.covers_dir().join(format!("{tid}-banner.{ext}")), &bytes);
                meta.banner = Some(ArtworkSlotMetadata {
                    source: Some(source),
                    region,
                    nsu_id,
                    pixel_size: Some(ArtworkPixelSize { width, height }),
                    quality_tier: tier,
                    fetched_at: Some(now),
                    last_attempt_at: Some(now),
                    failure_kind: None,
                    consecutive_failures: 0,
                    next_retry_at: None,
                });
            }
            BannerFetch::Failed { transient } => {
                let kind = if transient {
                    ArtworkFailureKind::TransientError
                } else {
                    ArtworkFailureKind::NotFound
                };
                let prev_failures = meta.banner.as_ref().map(|s| s.consecutive_failures).unwrap_or(0);
                let failures = if transient { prev_failures + 1 } else { 0 };
                let mut preserved = meta.banner.unwrap_or(ArtworkSlotMetadata {
                    source: existing_banner.as_ref().map(|_| "legacy".into()),
                    region: None,
                    nsu_id: None,
                    pixel_size: None,
                    quality_tier: ArtworkQualityTier::LegacyUnverified,
                    fetched_at: None,
                    last_attempt_at: None,
                    failure_kind: None,
                    consecutive_failures: 0,
                    next_retry_at: None,
                });
                preserved.last_attempt_at = Some(now);
                preserved.failure_kind = Some(kind);
                preserved.consecutive_failures = failures;
                preserved.next_retry_at = Some(now + backoff_duration(kind, failures));
                meta.banner = Some(preserved);
            }
        }
    }

    let should_cover = !has_local_icon
        && (force_refresh
            || match (&existing_cover, &meta.cover) {
                (None, Some(s)) => s.can_retry(now),
                (None, None) => true,
                (Some(_), Some(s)) => s.quality_tier < ArtworkQualityTier::Nlib && s.can_retry(now),
                (Some(_), None) => false,
            });
    if should_cover {
        match fetch_square_cover_bytes(paths, &lookup, transport) {
            SquareFetch::Found { bytes, source, region, nsu_id, width, height, tier } => {
                let ext = image_extension(&bytes);
                let _ = write_atomic(&paths.covers_dir().join(format!("{tid}-cover.{ext}")), &bytes);
                meta.cover = Some(ArtworkSlotMetadata {
                    source: Some(source),
                    region,
                    nsu_id,
                    pixel_size: Some(ArtworkPixelSize { width, height }),
                    quality_tier: tier,
                    fetched_at: Some(now),
                    last_attempt_at: Some(now),
                    failure_kind: None,
                    consecutive_failures: 0,
                    next_retry_at: None,
                });
            }
            SquareFetch::Failed { transient } => {
                let kind = if transient {
                    ArtworkFailureKind::TransientError
                } else {
                    ArtworkFailureKind::NotFound
                };
                let prev_failures = meta.cover.as_ref().map(|s| s.consecutive_failures).unwrap_or(0);
                let failures = if transient { prev_failures + 1 } else { 0 };
                let mut preserved = meta.cover.unwrap_or(ArtworkSlotMetadata {
                    source: existing_cover.as_ref().map(|_| "legacy".into()),
                    region: None,
                    nsu_id: None,
                    pixel_size: None,
                    quality_tier: ArtworkQualityTier::LegacyUnverified,
                    fetched_at: None,
                    last_attempt_at: None,
                    failure_kind: None,
                    consecutive_failures: 0,
                    next_retry_at: None,
                });
                preserved.last_attempt_at = Some(now);
                preserved.failure_kind = Some(kind);
                preserved.consecutive_failures = failures;
                preserved.next_retry_at = Some(now + backoff_duration(kind, failures));
                meta.cover = Some(preserved);
            }
        }
    }

    write_metadata(paths, &meta);
    resolve_cached_artwork(paths, entry, now)
}

enum BannerFetch {
    Found {
        bytes: Vec<u8>,
        source: String,
        region: Option<ArtworkRegion>,
        nsu_id: Option<String>,
        width: u32,
        height: u32,
        tier: ArtworkQualityTier,
    },
    Failed {
        transient: bool,
    },
}

fn fetch_banner_bytes(
    paths: &KartoPaths,
    lookup: &[String],
    transport: &dyn ArtworkTransport,
    has_existing: bool,
    current_tier: ArtworkQualityTier,
    force_refresh: bool,
) -> BannerFetch {
    let mut saw_transient = false;

    // Priority 1: Verified Nintendo regional stores (HK -> US -> JP -> GB)
    for tid in lookup {
        for &region in ArtworkRegion::DEFAULT_ORDER {
            let store_url = format!("https://ec.nintendo.com/apps/{tid}/{}", region.code());
            let Some(resp) = transport.fetch(&store_url, Some(BROWSER_USER_AGENT), 10) else {
                saw_transient = true;
                continue;
            };
            if resp.status_code == 429 || resp.status_code >= 500 {
                saw_transient = true;
                continue;
            }
            if resp.status_code != 200 {
                continue;
            }
            let html = String::from_utf8_lossy(&resp.body);
            let Some((img_url, nsu_id)) = extract_verified_banner_url(region, &resp.final_url, &html) else {
                continue;
            };
            let Some(img_resp) = transport.fetch(&img_url, Some(BROWSER_USER_AGENT), 10) else {
                saw_transient = true;
                continue;
            };
            if img_resp.status_code == 429 || img_resp.status_code >= 500 {
                saw_transient = true;
                continue;
            }
            if img_resp.status_code == 200 {
                if let Some((w, h)) = valid_banner_dimensions(&img_resp.body) {
                    return BannerFetch::Found {
                        bytes: img_resp.body,
                        source: "nintendoStore".into(),
                        region: Some(region),
                        nsu_id,
                        width: w,
                        height: h,
                        tier: ArtworkQualityTier::VerifiedOfficialHD,
                    };
                }
            }
        }
    }

    // Priority 2: Local TitleDB compact reverse index (shared layout with macOS)
    for (region, hit_url, nsu_id) in lookup_titledb_urls(paths, lookup, true) {
        let Some(img_resp) = transport.fetch(&hit_url, Some(BROWSER_USER_AGENT), 10) else {
            saw_transient = true;
            continue;
        };
        if img_resp.status_code == 429 || img_resp.status_code >= 500 {
            saw_transient = true;
            continue;
        }
        if img_resp.status_code == 200 {
            if let Some((w, h)) = valid_banner_dimensions(&img_resp.body) {
                return BannerFetch::Found {
                    bytes: img_resp.body,
                    source: "titleDB".into(),
                    region: Some(region),
                    nsu_id: Some(nsu_id),
                    width: w,
                    height: h,
                    tier: ArtworkQualityTier::VerifiedOfficialHD,
                };
            }
        }
    }

    // Priority 3: api.nlib.cc 1080p -> 720p (never downgrade verifiedOfficialHD)
    let allow_nlib = !has_existing
        || current_tier < ArtworkQualityTier::Nlib
        || (force_refresh && current_tier <= ArtworkQualityTier::Nlib);
    if allow_nlib {
        for tid in lookup {
            for suffix in ["banner/1080p", "banner/720p"] {
                let url = format!("https://api.nlib.cc/nx/{tid}/{suffix}");
                let Some(resp) = transport.fetch(&url, None, 10) else {
                    saw_transient = true;
                    continue;
                };
                if resp.status_code == 429 || resp.status_code >= 500 {
                    saw_transient = true;
                    continue;
                }
                if resp.status_code == 200 {
                    if let Some((w, h)) = valid_banner_dimensions(&resp.body) {
                        return BannerFetch::Found {
                            bytes: resp.body,
                            source: "nlib".into(),
                            region: None,
                            nsu_id: None,
                            width: w,
                            height: h,
                            tier: ArtworkQualityTier::Nlib,
                        };
                    }
                }
            }
        }
    }

    BannerFetch::Failed { transient: saw_transient }
}

enum SquareFetch {
    Found {
        bytes: Vec<u8>,
        source: String,
        region: Option<ArtworkRegion>,
        nsu_id: Option<String>,
        width: u32,
        height: u32,
        tier: ArtworkQualityTier,
    },
    Failed {
        transient: bool,
    },
}

fn fetch_square_cover_bytes(
    paths: &KartoPaths,
    lookup: &[String],
    transport: &dyn ArtworkTransport,
) -> SquareFetch {
    let mut saw_transient = false;
    for (region, hit_url, nsu_id) in lookup_titledb_urls(paths, lookup, false) {
        let Some(resp) = transport.fetch(&hit_url, Some(BROWSER_USER_AGENT), 10) else {
            saw_transient = true;
            continue;
        };
        if resp.status_code == 429 || resp.status_code >= 500 {
            saw_transient = true;
            continue;
        }
        if resp.status_code == 200 {
            if let Some((w, h)) = valid_square_dimensions(&resp.body) {
                return SquareFetch::Found {
                    bytes: resp.body,
                    source: "titleDB".into(),
                    region: Some(region),
                    nsu_id: Some(nsu_id),
                    width: w,
                    height: h,
                    tier: ArtworkQualityTier::VerifiedOfficialHD,
                };
            }
        }
    }
    for tid in lookup {
        for suffix in ["icon/512", "icon/256", "icon"] {
            let url = format!("https://api.nlib.cc/nx/{tid}/{suffix}");
            let Some(resp) = transport.fetch(&url, None, 10) else {
                saw_transient = true;
                continue;
            };
            if resp.status_code == 429 || resp.status_code >= 500 {
                saw_transient = true;
                continue;
            }
            if resp.status_code == 200 {
                if let Some((w, h)) = valid_square_dimensions(&resp.body) {
                    return SquareFetch::Found {
                        bytes: resp.body,
                        source: "nlib".into(),
                        region: None,
                        nsu_id: None,
                        width: w,
                        height: h,
                        tier: ArtworkQualityTier::Nlib,
                    };
                }
            }
        }
    }
    SquareFetch::Failed { transient: saw_transient }
}

fn backoff_duration(kind: ArtworkFailureKind, consecutive_failures: u32) -> Duration {
    match kind {
        ArtworkFailureKind::NotFound => Duration::days(7),
        ArtworkFailureKind::TransientError => match consecutive_failures {
            0 | 1 => Duration::minutes(15),
            2 => Duration::minutes(30),
            _ => Duration::minutes(60),
        },
    }
}

fn lookup_titledb_urls(
    paths: &KartoPaths,
    lookup: &[String],
    want_banner: bool,
) -> Vec<(ArtworkRegion, String, String)> {
    let order = [
        ("HK.zh", ArtworkRegion::Hk),
        ("CN.zh", ArtworkRegion::Cn),
        ("US.en", ArtworkRegion::Us),
        ("JP.ja", ArtworkRegion::Jp),
    ];
    let prefer_sw2 = lookup.iter().any(|id| id.starts_with("0400"));
    let mut out = Vec::new();
    for (prefix, region) in order {
        let file = paths.titledb_dir().join(format!("{prefix}-index.json"));
        let Ok(raw) = fs::read_to_string(&file) else { continue };
        let Ok(map) = serde_json::from_str::<BTreeMap<String, serde_json::Value>>(&raw) else { continue };
        for tid in lookup {
            let Some(rec) = map.get(tid) else { continue };
            let target = if prefer_sw2 {
                rec.get("switch2Variant").filter(|v| v.is_object()).unwrap_or(rec)
            } else {
                rec
            };
            let key = if want_banner { "bannerURL" } else { "iconURL" };
            let url = target
                .get(key)
                .and_then(|v| v.as_str())
                .or_else(|| rec.get(key).and_then(|v| v.as_str()));
            let nsu = target
                .get("nsuID")
                .and_then(|v| v.as_str())
                .or_else(|| rec.get("nsuID").and_then(|v| v.as_str()))
                .unwrap_or("");
            if let Some(u) = url.filter(|u| is_allowed_image_url(u) && !is_generic_placeholder_url(u)) {
                out.push((region, u.to_string(), nsu.to_string()));
                break;
            }
        }
    }
    out
}

pub fn read_metadata(paths: &KartoPaths, title_id: &str) -> Option<GameArtworkMetadata> {
    let tid = brand::normalize_title_id(title_id).ok()?;
    let file = paths.covers_dir().join(format!("{tid}-meta.json"));
    let text = fs::read_to_string(file).ok()?;
    serde_json::from_str(&text).ok()
}

pub fn write_metadata(paths: &KartoPaths, meta: &GameArtworkMetadata) {
    let file = paths.covers_dir().join(format!("{}-meta.json", meta.title_id));
    if let Ok(json) = serde_json::to_string_pretty(meta) {
        let _ = write_atomic(&file, (json + "\n").as_bytes());
    }
}

