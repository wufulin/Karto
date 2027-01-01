//! Cache only when the inputs can be positively identified without reading game contents.
use super::*;
use crate::{brand::PlatformTarget, paths::KartoPaths};

pub fn directory(
    paths: &KartoPaths,
    runtime: &Snapshot,
    target: PlatformTarget,
    source: &Path,
    tid: &str,
) -> Result<PathBuf> {
    let source = source.canonicalize()?;
    let mut inputs = Vec::new();
    let names = if source.is_dir() {
        fs::read_dir(&source)?
            .map(|e| e.map(|v| v.path()))
            .collect::<std::io::Result<Vec<_>>>()?
    } else {
        vec![source.clone()]
    };
    for file in names {
        if !matches!(
            file.extension()
                .and_then(|s| s.to_str())
                .unwrap_or_default()
                .to_ascii_lowercase()
                .as_str(),
            "nsp" | "xci" | "nsz" | "xcz" | "nup" | "nx" | "dnsp"
        ) {
            continue;
        }
        let m = file.metadata()?;
        if !m.is_file() {
            return Err(Invalid);
        }
        inputs.push((
            file,
            m.len(),
            m.modified()?
                .duration_since(std::time::UNIX_EPOCH)
                .map_err(|_| State)?
                .as_nanos(),
        ));
    }
    if inputs.is_empty() {
        return Err(Missing);
    }
    inputs.sort();
    let key = hash(&serde_json::to_vec(&(
        &runtime.engine_id,
        &runtime.stamp_key,
        &runtime.runtime_version,
        runtime.cache_format,
        target,
        tid,
        inputs,
    ))?);
    Ok(paths.build_seeds_dir().join("runtime").join(key))
}

pub fn valid(path: &Path, tid: &str, platform: PlatformTarget) -> bool {
    let Ok(Some(info)) = update::read::<serde_json::Value>(path, "seed.json") else {
        return false;
    };
    if info["schema"] != 1 || info["title_id"] != tid {
        return false;
    }
    if platform == PlatformTarget::WindowsX64 {
        // The x64 packer reads a flat seed. Never point it at a mobile extract tree.
        return info.get("exefsDir").is_none()
            && info.get("romfsPath").is_none()
            && path.join("exefs/main").is_file()
            && path.join("RomFS.img").is_file();
    }
    let Some(version) = info["pkg_ver"].as_str() else {
        return false;
    };
    if !version
        .strip_prefix('v')
        .is_some_and(|v| !v.is_empty() && v.bytes().all(|b| b.is_ascii_digit()))
        || info["versions"].get(version).is_none()
    {
        return false;
    }
    let base = path.join("extract").join(version);
    base.join("ExeFS/main").is_file() && base.join("RomFS.img").is_file()
}
