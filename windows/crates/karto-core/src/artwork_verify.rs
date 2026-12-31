//! Anti-misattribution store page verification, pure-Rust PNG/JPEG/WebP dimension parsing,
//! and base64 data-URL encoding shared by `artwork.rs`.

use crate::artwork::ArtworkRegion;
use crate::paths::KartoPaths;
use std::fs;
use std::path::{Path, PathBuf};

const ALLOWED_IMAGE_HOSTS: &[&str] = &[
    "api.nlib.cc",
    "assets.nintendo.com",
    "img-eshop.cdn.nintendo.net",
    "www.nintendo.com",
    "store.nintendo.com.hk",
    "store-jp.nintendo.com",
    "ec.nintendo.com",
    "fs-prod-cdn.nintendo-europe.com",
    "cdn01.nintendo-europe.com",
    "cdn02.nintendo-europe.com",
    "cdn03.nintendo-europe.com",
];

const PLACEHOLDER_TOKENS: &[&str] = &[
    "/sns.png",
    "/sns.jpg",
    "/sns.jpeg",
    "og-default",
    "og_default",
    "default-share",
    "default_share",
    "default_og",
    "nintendo-logo",
    "nintendo_logo",
    "site-logo",
    "site_logo",
    "brand-logo",
    "noimage",
    "no-image",
    "no_image",
    "placeholder",
    "/common/img/",
    "/shared/img/",
];

const ERROR_TITLE_MARKERS: &[&str] = &[
    "404",
    "page not found",
    "not found",
    "お探しのページは見つかりません",
    "ページが見つかりません",
    "找不到頁面",
    "找不到页面",
    "error | nintendo",
];

pub fn is_allowed_image_url(raw: &str) -> bool {
    let lower = raw.trim().to_ascii_lowercase();
    let Some(rest) = lower.strip_prefix("https://") else {
        return false;
    };
    let host = rest.split(['/', '?', '#']).next().unwrap_or("");
    ALLOWED_IMAGE_HOSTS.contains(&host)
        || host.ends_with(".nintendo.com")
        || host.ends_with(".nintendo.net")
        || host.ends_with(".nintendo-europe.com")
}

pub fn is_generic_placeholder_url(raw: &str) -> bool {
    let lower = raw.to_ascii_lowercase();
    PLACEHOLDER_TOKENS.iter().any(|tok| lower.contains(tok))
}

/// Verifies that a Nintendo store redirect landed on a real regional product page (rejects KR/soft-404 pages).
pub fn verify_store_product_page(
    region: ArtworkRegion,
    final_url: &str,
    html: &str,
) -> Option<Option<String>> {
    let rest = final_url.trim().strip_prefix("https://")?;
    let (host_raw, path_and_query) = rest.split_once('/')?;
    let host = host_raw.to_ascii_lowercase();
    let path = format!("/{}", path_and_query.split(['?', '#']).next().unwrap_or(""));

    if let Some(title) = extract_tag_inner(html, "<title", "</title>") {
        let low = title.to_ascii_lowercase();
        if ERROR_TITLE_MARKERS.iter().any(|m| low.contains(m)) {
            return None;
        }
    }

    match region {
        ArtworkRegion::Hk => {
            if host == "ec.nintendo.com" && path.to_ascii_lowercase().starts_with("/hk/") {
                let seg = path.rsplit('/').find(|s| !s.is_empty())?;
                if seg.len() == 14 && seg.chars().all(|c| c.is_ascii_digit()) && path.contains("/titles/") {
                    return Some(Some(seg.to_string()));
                }
            }
            if host == "store.nintendo.com.hk" {
                let seg = path.trim_matches('/');
                if seg.len() == 14 && seg.chars().all(|c| c.is_ascii_digit()) {
                    return Some(Some(seg.to_string()));
                }
            }
            None
        }
        ArtworkRegion::Us => {
            if host != "www.nintendo.com" && host != "nintendo.com" {
                return None;
            }
            let slug = path.strip_prefix("/us/store/products/")?.trim_end_matches('/');
            if slug.is_empty() || slug.contains('/') {
                return None;
            }
            Some(extract_us_next_data(html).0)
        }
        ArtworkRegion::Jp => {
            if host != "store-jp.nintendo.com" {
                return None;
            }
            let rest_path = path
                .strip_prefix("/item/software/")
                .or_else(|| path.strip_prefix("/list/software/"))?;
            let id = rest_path.trim_end_matches('/').trim_end_matches(".html");
            if id.is_empty() || id.contains('/') {
                return None;
            }
            Some(Some(id.to_string()))
        }
        ArtworkRegion::Gb => {
            if host != "www.nintendo.com" && host != "nintendo.com" {
                return None;
            }
            if !path.starts_with("/en-gb/Games/") || !path.ends_with(".html") {
                return None;
            }
            let stem = path.rsplit('/').next()?.strip_suffix(".html")?;
            let id = stem.rsplit('-').next()?;
            if !id.is_empty() && id.chars().all(|c| c.is_ascii_digit()) {
                return Some(Some(id.to_string()));
            }
            None
        }
        ArtworkRegion::Cn => None,
    }
}

pub fn extract_verified_banner_url(
    region: ArtworkRegion,
    final_url: &str,
    html: &str,
) -> Option<(String, Option<String>)> {
    let page_nsu = verify_store_product_page(region, final_url, html)?;
    let og = extract_og_image(html);
    match region {
        ArtworkRegion::Us => {
            let (next_nsu, next_img) = extract_us_next_data(html);
            let primary_nsu = next_nsu.clone().or(page_nsu);
            if let (Some(expected), Some(ref og_url)) = (&next_nsu, &og) {
                if let Some(og_nsu) = extract_assets_nsuid(og_url) {
                    if og_nsu != *expected {
                        return None;
                    }
                }
            }
            for cand in [next_img, og].into_iter().flatten() {
                if !is_allowed_image_url(&cand) || is_generic_placeholder_url(&cand) {
                    continue;
                }
                if let (Some(expected), Some(img_nsu)) = (&next_nsu, extract_assets_nsuid(&cand)) {
                    if img_nsu != *expected {
                        continue;
                    }
                }
                return Some((cand, primary_nsu));
            }
            None
        }
        ArtworkRegion::Jp => {
            let og = og?;
            if !is_allowed_image_url(&og) || is_generic_placeholder_url(&og) {
                return None;
            }
            if let Some(ref expected) = page_nsu {
                if let Some(after) = og.split("/products/").nth(1) {
                    let item = after.split('/').next().unwrap_or("");
                    if !item.is_empty() && !item.eq_ignore_ascii_case(expected) {
                        return None;
                    }
                }
            }
            Some((og, page_nsu))
        }
        ArtworkRegion::Hk | ArtworkRegion::Gb => {
            let og = og?;
            if !is_allowed_image_url(&og) || is_generic_placeholder_url(&og) {
                return None;
            }
            Some((og, page_nsu))
        }
        ArtworkRegion::Cn => None,
    }
}

fn extract_og_image(html: &str) -> Option<String> {
    let lower = html.to_ascii_lowercase();
    let mut offset = 0;
    while let Some(pos) = lower[offset..].find("<meta") {
        let start = offset + pos;
        let end = html[start..].find('>')? + start + 1;
        let tag = &html[start..end];
        let tag_low = &lower[start..end];
        if tag_low.contains("property=\"og:image\"") || tag_low.contains("property='og:image'") {
            if let Some(val) = extract_attr(tag, "content") {
                let cleaned = val.trim();
                if cleaned.starts_with("https://") {
                    return Some(cleaned.to_string());
                }
            }
        }
        offset = end;
    }
    None
}

fn extract_attr(tag: &str, name: &str) -> Option<String> {
    let low = tag.to_ascii_lowercase();
    for quote in ['"', '\''] {
        let pat = format!("{name}={quote}");
        if let Some(idx) = low.find(&pat) {
            let val_start = idx + pat.len();
            let val_end = tag[val_start..].find(quote)? + val_start;
            return Some(tag[val_start..val_end].to_string());
        }
    }
    None
}

fn extract_tag_inner(html: &str, open_prefix: &str, close_tag: &str) -> Option<String> {
    let low = html.to_ascii_lowercase();
    let start = low.find(open_prefix)?;
    let content_start = html[start..].find('>')? + start + 1;
    let content_end = low[content_start..].find(close_tag)? + content_start;
    Some(html[content_start..content_end].trim().to_string())
}

fn extract_us_next_data(html: &str) -> (Option<String>, Option<String>) {
    let low = html.to_ascii_lowercase();
    let Some(idx) = low
        .find("id=\"__next_data__\"")
        .or_else(|| low.find("id='__next_data__'"))
    else {
        return (None, None);
    };
    let Some(gt) = html[idx..].find('>') else {
        return (None, None);
    };
    let start = idx + gt + 1;
    let Some(end_rel) = low[start..].find("</script>") else {
        return (None, None);
    };
    let Ok(val) = serde_json::from_str::<serde_json::Value>(&html[start..start + end_rel]) else {
        return (None, None);
    };
    let page_props = val.get("props").and_then(|v| v.get("pageProps"));
    let product = page_props
        .and_then(|v| v.get("product"))
        .or_else(|| {
            page_props
                .and_then(|v| v.get("analytics"))
                .and_then(|v| v.get("product"))
        });
    let Some(product) = product else {
        return (None, None);
    };

    let nsu_id = product.get("nsuid").and_then(|v| {
        v.as_str()
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .or_else(|| v.as_u64().map(|n| n.to_string()))
    });
    let mut img = None;
    for key in ["productImage", "heroImage", "boxart"] {
        if let Some(raw) = product.get(key).and_then(|v| v.as_str()) {
            let cand = if raw.starts_with("https://") {
                raw.to_string()
            } else {
                format!(
                    "https://assets.nintendo.com/image/upload/c_fill,w_1200/q_auto/f_auto/{}",
                    raw.trim_start_matches('/')
                )
            };
            if is_allowed_image_url(&cand) && !is_generic_placeholder_url(&cand) {
                img = Some(cand);
                break;
            }
        }
    }
    (nsu_id, img)
}

fn extract_assets_nsuid(url: &str) -> Option<String> {
    let marker = if url.contains("/store/software/switch2/") {
        "/store/software/switch2/"
    } else if url.contains("/store/software/switch/") {
        "/store/software/switch/"
    } else {
        return None;
    };
    let rest = url.split(marker).nth(1)?;
    let id = rest.split('/').next()?;
    (id.len() >= 10 && id.chars().all(|c| c.is_ascii_digit())).then(|| id.to_string())
}

// MARK: - Pure-Rust Image Dimension Parser & Data URL Encoding

pub fn image_pixel_size(bytes: &[u8]) -> Option<(u32, u32)> {
    if bytes.len() < 16 || bytes.len() > 16 * 1024 * 1024 {
        return None;
    }
    // PNG: 8-byte signature + IHDR chunk (width @ 16..20, height @ 20..24)
    if bytes.starts_with(b"\x89PNG\r\n\x1a\n") && bytes.len() >= 24 {
        let w = u32::from_be_bytes([bytes[16], bytes[17], bytes[18], bytes[19]]);
        let h = u32::from_be_bytes([bytes[20], bytes[21], bytes[22], bytes[23]]);
        return (w > 0 && h > 0).then_some((w, h));
    }
    // JPEG: scan SOF0..SOF3 markers
    if bytes.starts_with(&[0xFF, 0xD8]) {
        let mut i = 2;
        while i + 9 < bytes.len() {
            if bytes[i] != 0xFF {
                i += 1;
                continue;
            }
            while i < bytes.len() && bytes[i] == 0xFF {
                i += 1;
            }
            if i >= bytes.len() {
                break;
            }
            let marker = bytes[i];
            i += 1;
            if matches!(marker, 0xD8 | 0xD9 | 0x01 | 0xD0..=0xD7) {
                continue;
            }
            if i + 2 > bytes.len() {
                break;
            }
            let seg_len = u16::from_be_bytes([bytes[i], bytes[i + 1]]) as usize;
            if seg_len < 2 || i + seg_len > bytes.len() {
                break;
            }
            if matches!(marker, 0xC0 | 0xC1 | 0xC2 | 0xC3) && seg_len >= 7 {
                let h = u16::from_be_bytes([bytes[i + 3], bytes[i + 4]]) as u32;
                let w = u16::from_be_bytes([bytes[i + 5], bytes[i + 6]]) as u32;
                return (w > 0 && h > 0).then_some((w, h));
            }
            i += seg_len;
        }
        return None;
    }
    // WebP (RIFF....WEBP)
    if bytes.len() >= 30 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        if &bytes[12..16] == b"VP8X" {
            let w = 1 + (bytes[24] as u32 | ((bytes[25] as u32) << 8) | ((bytes[26] as u32) << 16));
            let h = 1 + (bytes[27] as u32 | ((bytes[28] as u32) << 8) | ((bytes[29] as u32) << 16));
            return (w > 0 && h > 0).then_some((w, h));
        }
        if &bytes[12..16] == b"VP8 " && bytes[23] == 0x9D && bytes[24] == 0x01 && bytes[25] == 0x2A {
            let w = (u16::from_le_bytes([bytes[26], bytes[27]]) & 0x3FFF) as u32;
            let h = (u16::from_le_bytes([bytes[28], bytes[29]]) & 0x3FFF) as u32;
            return (w > 0 && h > 0).then_some((w, h));
        }
        if &bytes[12..16] == b"VP8L" && bytes[20] == 0x2F {
            let bits = u32::from_le_bytes([bytes[21], bytes[22], bytes[23], bytes[24]]);
            let w = (bits & 0x3FFF) + 1;
            let h = ((bits >> 14) & 0x3FFF) + 1;
            return (w > 0 && h > 0).then_some((w, h));
        }
    }
    None
}

pub fn valid_banner_dimensions(bytes: &[u8]) -> Option<(u32, u32)> {
    let (w, h) = image_pixel_size(bytes)?;
    if w < 640 || h < 240 {
        return None;
    }
    let ratio = w as f64 / h as f64;
    (1.35..=3.5).contains(&ratio).then_some((w, h))
}

pub fn valid_square_dimensions(bytes: &[u8]) -> Option<(u32, u32)> {
    let (w, h) = image_pixel_size(bytes)?;
    if w < 128 || h < 128 {
        return None;
    }
    let ratio = w as f64 / h as f64;
    (0.75..=1.35).contains(&ratio).then_some((w, h))
}

pub fn image_extension(bytes: &[u8]) -> &'static str {
    if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        "png"
    } else if bytes.len() >= 12 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        "webp"
    } else {
        "jpg"
    }
}

pub fn encode_file_as_data_url(path: &Path) -> Option<String> {
    let bytes = fs::read(path).ok()?;
    if bytes.is_empty() || bytes.len() > 8 * 1024 * 1024 {
        return None;
    }
    let mime = if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        "image/png"
    } else if bytes.len() >= 12 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        "image/webp"
    } else {
        "image/jpeg"
    };
    Some(format!("data:{mime};base64,{}", base64_encode(&bytes)))
}

fn base64_encode(input: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(input.len().div_ceil(3) * 4);
    for chunk in input.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = *chunk.get(1).unwrap_or(&0) as u32;
        let b2 = *chunk.get(2).unwrap_or(&0) as u32;
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(TABLE[((n >> 18) & 63) as usize] as char);
        out.push(TABLE[((n >> 12) & 63) as usize] as char);
        out.push(if chunk.len() > 1 {
            TABLE[((n >> 6) & 63) as usize] as char
        } else {
            '='
        });
        out.push(if chunk.len() > 2 {
            TABLE[(n & 63) as usize] as char
        } else {
            '='
        });
    }
    out
}

pub fn write_atomic(dest: &Path, bytes: &[u8]) -> std::io::Result<()> {
    if let Some(parent) = dest.parent() {
        fs::create_dir_all(parent)?;
    }
    let tmp = dest.with_extension("tmp");
    fs::write(&tmp, bytes)?;
    fs::rename(&tmp, dest)
}

pub fn find_cached_file(dir: &Path, prefix: &str) -> Option<PathBuf> {
    for ext in ["jpg", "png", "jpeg", "webp"] {
        let p = dir.join(format!("{prefix}.{ext}"));
        if p.is_file() {
            return Some(p);
        }
    }
    None
}

pub fn find_seed_icon(paths: &KartoPaths, tid: &str) -> Option<PathBuf> {
    let seed_dir = paths.build_seed_dir(tid).ok()?;
    if !seed_dir.is_dir() {
        return None;
    }
    let mut dirs = Vec::new();
    if let Ok(seed_raw) = fs::read_to_string(seed_dir.join("seed.json")) {
        if let Ok(val) = serde_json::from_str::<serde_json::Value>(&seed_raw) {
            if let Some(ver) = val
                .get("pkg_ver")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
            {
                let d = seed_dir.join("extract").join(ver);
                if d.is_dir() {
                    dirs.push(d);
                }
            }
        }
    }
    dirs.push(seed_dir);
    for dir in dirs {
        for name in [
            "icon_SimplifiedChinese.dat",
            "icon_TraditionalChinese.dat",
            "icon.jpg",
            "icon.png",
            "icon_AmericanEnglish.dat",
        ] {
            let p = dir.join(name);
            if p.is_file() {
                return Some(p);
            }
        }
    }
    None
}
