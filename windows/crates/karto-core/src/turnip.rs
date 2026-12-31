//! Custom ARM64 Vulkan driver inspector for Snapdragon Adreno Turnip packages (`Phase E3.3`).
//!
//! Validates AdrenoTools `.adpkg.zip` / `.zip` bundles (`meta.json` + `.so`) and standalone
//! 64-bit little-endian ARM64 (`EM_AARCH64 = 183`, `ET_DYN = 3`) ELF shared libraries.

use crate::i18n::{t, tf};
use serde::{Deserialize, Serialize};
use std::fmt;
use std::fs::{self, File};
use std::io::Read;
use std::path::Path;
use zip::ZipArchive;

const ELF_MAGIC: [u8; 4] = [0x7F, b'E', b'L', b'F'];
const ET_DYN: u16 = 3;
const EM_AARCH64: u16 = 183;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TurnipDriverInfo {
    pub source_path: String,
    pub library_name: String,
    pub display_name: String,
    pub driver_version: Option<String>,
    pub vendor: Option<String>,
    pub min_api: Option<u32>,
    pub byte_count: u64,
    pub summary_text: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TurnipDriverError {
    FileNotFound(String),
    UnsupportedExtension(String),
    InvalidZipArchive(String),
    InvalidMetaJson(String),
    MissingDriverLibrary(String),
    InvalidLibraryFilename(String),
    InvalidElfHeader(String),
    WrongArchitecture(u16),
}

impl fmt::Display for TurnipDriverError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::FileNotFound(v) => f.write_str(&tf(|| format!("找不到驱动文件：{v}"), || format!("Driver file not found: {v}"))),
            Self::UnsupportedExtension(v) => f.write_str(&tf(
                || format!("不支持的驱动文件格式（{v}）：请选择 AdrenoTools 驱动包 (.adpkg.zip / .zip) 或 ARM64 .so 文件"),
                || format!("Unsupported driver format ({v}): select an AdrenoTools package (.adpkg.zip / .zip) or ARM64 .so file"),
            )),
            Self::InvalidZipArchive(v) => f.write_str(&tf(|| format!("驱动压缩包损坏或无法读取：{v}"), || format!("Driver archive is corrupted or unreadable: {v}"))),
            Self::InvalidMetaJson(v) => f.write_str(&tf(|| format!("驱动包内 meta.json 无法解析：{v}"), || format!("Failed to parse meta.json in driver package: {v}"))),
            Self::MissingDriverLibrary(v) => f.write_str(&tf(|| format!("驱动包内未找到有效的 Vulkan .so 动态库：{v}"), || format!("No valid Vulkan .so library found in driver package: {v}"))),
            Self::InvalidLibraryFilename(v) => f.write_str(&tf(|| format!("驱动动态库文件名不合法：{v}"), || format!("Invalid driver library filename: {v}"))),
            Self::InvalidElfHeader(v) => f.write_str(&tf(|| format!("不是有效的 64 位 Android ELF 动态库（.so）：{v}"), || format!("Not a valid 64-bit Android ELF shared library (.so): {v}"))),
            Self::WrongArchitecture(m) => f.write_str(&tf(
                || format!("驱动架构不匹配：需要 ARM64 (EM_AARCH64=183)，当前文件为 e_machine={m}"),
                || format!("Driver architecture mismatch: requires ARM64 (EM_AARCH64=183), got e_machine={m}"),
            )),
        }
    }
}

impl std::error::Error for TurnipDriverError {}

#[derive(Debug, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
struct AdrenoToolsMeta {
    name: Option<String>,
    vendor: Option<String>,
    driver_version: Option<String>,
    min_api: Option<u32>,
    library_name: Option<String>,
}

pub fn inspect_turnip_driver(path: &Path) -> Result<TurnipDriverInfo, TurnipDriverError> {
    if !path.is_file() {
        return Err(TurnipDriverError::FileNotFound(
            path.to_string_lossy().to_string(),
        ));
    }
    let file_name = path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_string();
    let lower = file_name.to_ascii_lowercase();

    if lower.ends_with(".zip") {
        inspect_zip_package(path, &file_name)
    } else if lower.ends_with(".so") {
        let lib_name = sanitize_library_name(&file_name)?;
        let bytes = fs::read(path)
            .map_err(|e| TurnipDriverError::FileNotFound(format!("{}: {e}", path.display())))?;
        validate_arm64_elf_shared_object(&bytes, &lib_name)?;
        let byte_count = bytes.len() as u64;
        let summary_text = build_summary_text(&lib_name, None, &lib_name, byte_count);
        Ok(TurnipDriverInfo {
            source_path: path.to_string_lossy().to_string(),
            library_name: lib_name.clone(),
            display_name: lib_name,
            driver_version: None,
            vendor: None,
            min_api: None,
            byte_count,
            summary_text,
        })
    } else {
        Err(TurnipDriverError::UnsupportedExtension(file_name))
    }
}

pub fn validate_arm64_elf_shared_object(data: &[u8], label: &str) -> Result<(), TurnipDriverError> {
    if data.len() < 64 {
        return Err(TurnipDriverError::InvalidElfHeader(tf(|| format!("{label} 长度不足 64 字节"), || format!("{label} is shorter than 64 bytes"))));
    }
    if data[0..4] != ELF_MAGIC {
        return Err(TurnipDriverError::InvalidElfHeader(tf(|| format!("{label} 缺少 \\x7fELF 魔数"), || format!("{label} is missing the \\x7fELF magic"))));
    }
    if data[4] != 2 || data[5] != 1 {
        return Err(TurnipDriverError::InvalidElfHeader(tf(|| format!("{label} 需为 64 位小端 ELF"), || format!("{label} must be a 64-bit little-endian ELF"))));
    }
    let e_type = u16::from_le_bytes([data[16], data[17]]);
    let e_machine = u16::from_le_bytes([data[18], data[19]]);
    if e_type != ET_DYN {
        return Err(TurnipDriverError::InvalidElfHeader(tf(|| format!("{label} 需为 ET_DYN 共享库（当前 e_type={e_type}）"), || format!("{label} must be an ET_DYN shared object (got e_type={e_type})"))));
    }
    if e_machine != EM_AARCH64 {
        return Err(TurnipDriverError::WrongArchitecture(e_machine));
    }
    Ok(())
}

fn sanitize_library_name(raw: &str) -> Result<String, TurnipDriverError> {
    let normalized = raw.replace('\\', "/");
    let base = normalized
        .rsplit('/')
        .next()
        .unwrap_or("")
        .trim()
        .to_string();
    let valid_chars = base.chars().all(|c| {
        c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '+' | '-')
    });
    if base.is_empty()
        || !base.to_ascii_lowercase().ends_with(".so")
        || base.contains("..")
        || !valid_chars
    {
        return Err(TurnipDriverError::InvalidLibraryFilename(raw.to_string()));
    }
    Ok(base)
}

fn inspect_zip_package(path: &Path, archive_name: &str) -> Result<TurnipDriverInfo, TurnipDriverError> {
    let file = File::open(path)
        .map_err(|e| TurnipDriverError::InvalidZipArchive(format!("{archive_name}: {e}")))?;
    let mut zip = ZipArchive::new(file)
        .map_err(|e| TurnipDriverError::InvalidZipArchive(format!("{archive_name}: {e}")))?;

    let mut entry_names: Vec<String> = Vec::new();
    for idx in 0..zip.len() {
        let entry = zip
            .by_index(idx)
            .map_err(|e| TurnipDriverError::InvalidZipArchive(e.to_string()))?;
        let name = entry.name().replace('\\', "/");
        if !entry.is_dir() && !name.ends_with('/') && !name.starts_with("__MACOSX/") {
            entry_names.push(entry.name().to_string());
        }
    }

    let mut meta = AdrenoToolsMeta::default();
    if let Some(meta_entry_name) = entry_names.iter().find(|n| {
        n.replace('\\', "/")
            .rsplit('/')
            .next()
            .is_some_and(|b| b == "meta.json")
    }) {
        let mut entry = zip
            .by_name(meta_entry_name)
            .map_err(|e| TurnipDriverError::InvalidZipArchive(e.to_string()))?;
        let mut raw = String::new();
        entry
            .read_to_string(&mut raw)
            .map_err(|e| TurnipDriverError::InvalidMetaJson(e.to_string()))?;
        meta = serde_json::from_str(&raw)
            .map_err(|e| TurnipDriverError::InvalidMetaJson(e.to_string()))?;
    }

    let (target_entry_name, lib_name) = if let Some(raw_lib) = meta
        .library_name
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let clean = sanitize_library_name(raw_lib)?;
        let found = entry_names
            .iter()
            .find(|n| n.replace('\\', "/").rsplit('/').next() == Some(clean.as_str()))
            .cloned()
            .ok_or_else(|| {
                TurnipDriverError::MissingDriverLibrary(tf(
                    || format!("meta.json 指定的 {clean} 不在压缩包中"),
                    || format!("{clean} specified by meta.json is missing from the archive"),
                ))
            })?;
        (found, clean)
    } else {
        let so_entries: Vec<String> = entry_names
            .iter()
            .filter(|n| n.to_ascii_lowercase().ends_with(".so"))
            .cloned()
            .collect();
        if so_entries.is_empty() {
            return Err(TurnipDriverError::MissingDriverLibrary(
                t("压缩包中没有任何 .so 文件", "Archive contains no .so files").into(),
            ));
        }
        if so_entries.len() > 1 {
            return Err(TurnipDriverError::MissingDriverLibrary(
                t("压缩包内含多个 .so 文件但缺少 meta.json libraryName", "Archive contains multiple .so files without meta.json libraryName").into(),
            ));
        }
        let clean = sanitize_library_name(&so_entries[0])?;
        (so_entries[0].clone(), clean)
    };

    let mut so_bytes = Vec::new();
    {
        let mut so_entry = zip
            .by_name(&target_entry_name)
            .map_err(|e| TurnipDriverError::InvalidZipArchive(e.to_string()))?;
        so_entry
            .read_to_end(&mut so_bytes)
            .map_err(|e| TurnipDriverError::InvalidZipArchive(e.to_string()))?;
    }
    validate_arm64_elf_shared_object(&so_bytes, &lib_name)?;

    let fallback_stem = archive_name
        .strip_suffix(".adpkg.zip")
        .or_else(|| archive_name.strip_suffix(".zip"))
        .unwrap_or(archive_name);
    let display_name = meta
        .name
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(fallback_stem)
        .to_string();
    let driver_version = meta
        .driver_version
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string);
    let vendor = meta
        .vendor
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string);
    let byte_count = so_bytes.len() as u64;
    let summary_text = build_summary_text(
        &display_name,
        driver_version.as_deref(),
        &lib_name,
        byte_count,
    );

    Ok(TurnipDriverInfo {
        source_path: path.to_string_lossy().to_string(),
        library_name: lib_name,
        display_name,
        driver_version,
        vendor,
        min_api: meta.min_api,
        byte_count,
        summary_text,
    })
}

fn build_summary_text(
    display_name: &str,
    driver_version: Option<&str>,
    lib_name: &str,
    byte_count: u64,
) -> String {
    let mut parts = vec![display_name.to_string()];
    if let Some(ver) = driver_version {
        if !ver.is_empty() && !display_name.contains(ver) {
            parts.push(ver.to_string());
        }
    }
    if display_name != lib_name {
        parts.push(lib_name.to_string());
    }
    parts.push(crate::format_bytes(byte_count));
    parts.join(" · ")
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use tempfile::tempdir;
    use zip::write::SimpleFileOptions;
    use zip::{CompressionMethod, ZipWriter};

    fn synthetic_elf64_so(machine: u16) -> Vec<u8> {
        let mut buf = vec![0u8; 128];
        buf[0..4].copy_from_slice(&ELF_MAGIC);
        buf[4] = 2; // 64-bit
        buf[5] = 1; // little-endian
        buf[6] = 1; // EV_CURRENT
        buf[16..18].copy_from_slice(&ET_DYN.to_le_bytes());
        buf[18..20].copy_from_slice(&machine.to_le_bytes());
        buf
    }

    #[test]
    fn validates_adpkg_zip_and_standalone_arm64_so() {
        let dir = tempdir().unwrap();
        let so_path = dir.path().join("vulkan.adreno.so");
        fs::write(&so_path, synthetic_elf64_so(EM_AARCH64)).unwrap();
        let raw_info = inspect_turnip_driver(&so_path).unwrap();
        assert_eq!(raw_info.library_name, "vulkan.adreno.so");
        assert_eq!(raw_info.byte_count, 128);

        let zip_path = dir.path().join("turnip-v25.1.0-r2.adpkg.zip");
        {
            let f = File::create(&zip_path).unwrap();
            let mut zw = ZipWriter::new(f);
            let opts = SimpleFileOptions::default().compression_method(CompressionMethod::Deflated);
            zw.start_file("meta.json", opts).unwrap();
            zw.write_all(
                br#"{"schemaVersion":1,"name":"Mesa Turnip","vendor":"Mesa","driverVersion":"25.1.0-R2","minApi":30,"libraryName":"libvulkan_freedreno.so"}"#,
            )
            .unwrap();
            zw.start_file("libvulkan_freedreno.so", opts).unwrap();
            zw.write_all(&synthetic_elf64_so(EM_AARCH64)).unwrap();
            zw.finish().unwrap();
        }

        let pkg_info = inspect_turnip_driver(&zip_path).unwrap();
        assert_eq!(pkg_info.display_name, "Mesa Turnip");
        assert_eq!(pkg_info.driver_version.as_deref(), Some("25.1.0-R2"));
        assert_eq!(pkg_info.library_name, "libvulkan_freedreno.so");
        assert_eq!(pkg_info.min_api, Some(30));
        assert!(pkg_info.summary_text.contains("Mesa Turnip"));
        assert!(pkg_info.summary_text.contains("25.1.0-R2"));
        assert!(pkg_info.summary_text.contains("libvulkan_freedreno.so"));
    }

    #[test]
    fn rejects_x86_64_driver_and_missing_library() {
        let dir = tempdir().unwrap();
        let bad_so = dir.path().join("libvulkan_x64.so");
        fs::write(&bad_so, synthetic_elf64_so(62)).unwrap(); // EM_X86_64 = 62
        assert_eq!(
            inspect_turnip_driver(&bad_so),
            Err(TurnipDriverError::WrongArchitecture(62))
        );

        let bad_zip = dir.path().join("broken.adpkg.zip");
        {
            let f = File::create(&bad_zip).unwrap();
            let mut zw = ZipWriter::new(f);
            let opts = SimpleFileOptions::default();
            zw.start_file("meta.json", opts).unwrap();
            zw.write_all(br#"{"name":"Broken","libraryName":"missing.so"}"#)
                .unwrap();
            zw.finish().unwrap();
        }
        assert!(matches!(
            inspect_turnip_driver(&bad_zip),
            Err(TurnipDriverError::MissingDriverLibrary(_))
        ));
    }
}
