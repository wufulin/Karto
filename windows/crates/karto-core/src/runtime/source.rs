use super::*;
use crate::{
    compat,
    engine_layout::{self, EngineSyncState},
    i18n::t,
    paths::KartoPaths,
};

#[derive(Debug, Clone, Default)]
pub enum BuildSource {
    Development(PathBuf),
    Managed(Snapshot),
    #[default]
    Missing,
}

impl BuildSource {
    pub fn development() -> Option<Self> {
        std::env::var_os("KARTO_REPO_ROOT")
            .map(PathBuf::from)
            .filter(|p| p.is_absolute())
            .map(Self::Development)
    }
    pub fn resolve(paths: &KartoPaths, host: &'static str, version: &str) -> Result<Self> {
        if let Some(dev) = Self::development() {
            return Ok(dev);
        }
        let store = Store::installed(&paths.root, host, version)?;
        let selection = store.current(false)?;
        Ok(Self::Managed(selection.snapshot))
    }
    pub fn root(&self) -> Option<&Path> {
        match self {
            Self::Development(p) => Some(p),
            Self::Managed(s) => Some(&s.root),
            Self::Missing => None,
        }
    }
    pub fn inspect(&self) -> Option<EngineSyncState> {
        match self {
            Self::Development(p) => Some(engine_layout::inspect(p)),
            Self::Managed(s) => Some(EngineSyncState::UpToDate {
                summary: format!(
                    "{} {} · {} {} · {} {}…{}",
                    t("运行时", "Runtime"),
                    s.runtime_version,
                    t("目录", "Catalog"),
                    s.catalog_version,
                    t("引擎", "Engine"),
                    &s.engine_id[..12],
                    &s.engine_id[40..]
                ),
                pin: s.engine_id[..40].into(),
                key: s.stamp_key.clone(),
                patch_count: s.patch_count,
            }),
            Self::Missing => None,
        }
    }
    pub fn select_catalog(&self) -> Result<()> {
        compat::use_snapshot(match self {
            Self::Managed(s) => Some(&s.root),
            _ => None,
        })?;
        Ok(())
    }
}

impl Snapshot {
    // The x64 packer embeds <data>/cache in Launch.bat and karto-win.json.
    // It must survive disposal of the per-export engine copy.
    pub fn x64_data(&self, paths: &KartoPaths) -> PathBuf {
        let id = hash(
            format!(
                "{}:{}:{}",
                self.stamp_key, self.runtime_version, self.cache_format
            )
            .as_bytes(),
        );
        paths.root.join("x64-runtime").join(id)
    }

    /// Only called under the host export lease. CMake caches an absolute source
    /// directory that changes with each copy. Retire it without moving game caches.
    pub fn prepare_x64(&self, paths: &KartoPaths) -> std::io::Result<()> {
        let old = self.x64_data(paths).join("build-work");
        if old.try_exists()? {
            fs::rename(old, self.root.join("previous-x64-build"))?;
        }
        Ok(())
    }
}
