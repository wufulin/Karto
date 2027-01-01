//! The webview can confirm a previously displayed ID. It never supplies a path, URL or command.
use crate::{commands::AppState, coordinator::try_runtime_switch, updates::Transport};
use karto_core::{
    brand,
    i18n::t,
    paths::KartoPaths,
    runtime::{self, BuildSource, Failure, Offer, Snapshot, Store, WINDOWS},
    toolchain,
    update::{self, Source},
};
use serde::Serialize;
use std::{
    fs,
    sync::{atomic::AtomicBool, Mutex, RwLock},
};
use tauri::{AppHandle, Manager};

#[derive(Default)]
pub struct RuntimeHost {
    version: String,
    selected: RwLock<BuildSource>,
    confirmed: Mutex<Option<String>>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Preview {
    id: String,
    engine_id: String,
    runtime_version: String,
    catalog_version: String,
}

impl From<Offer> for Preview {
    fn from(offer: Offer) -> Self {
        Self {
            id: offer.id,
            engine_id: offer.target.engine_id,
            runtime_version: offer.target.runtime_version,
            catalog_version: offer.target.catalog_version,
        }
    }
}

impl RuntimeHost {
    pub fn load(paths: &KartoPaths, version: String) -> Self {
        let host = Self {
            version,
            ..Self::default()
        };
        if let Some(dev) = BuildSource::development() {
            *host.selected.write().unwrap() = dev;
        } else if let Ok(store) = host.store(paths) {
            if let Ok(mut current) = store.current(false) {
                if current.recovered {
                    let Ok(_lease) = try_runtime_switch() else {
                        return host;
                    };
                    let Ok(fresh) = store.current(false) else {
                        return host;
                    };
                    if fresh.recovered && store.commit(&fresh).is_err() {
                        return host;
                    }
                    current = fresh;
                }
                if let Err(err) = host.select(current.snapshot) {
                    eprintln!("Karto runtime: {err}");
                }
            }
        }
        host
    }
    fn store(&self, paths: &KartoPaths) -> runtime::Result<Store> {
        Store::installed(&paths.root, WINDOWS, &self.version)
    }
    pub fn status(&self, paths: &KartoPaths) -> (bool, bool, bool) {
        let Ok(store) = self.store(paths) else {
            return (false, false, false);
        };
        let source = self.source();
        if matches!(source, BuildSource::Development(_)) {
            return (false, false, false);
        }
        let changed = if let BuildSource::Managed(snapshot) = source {
            let records = paths.root.join("build-records");
            fs::read_dir(records)
                .into_iter()
                .flatten()
                .flatten()
                .any(|entry| {
                    if brand::normalize_title_id(&entry.file_name().to_string_lossy()).is_err() {
                        return false;
                    }
                    ["windowsX64.json", "android.json"].into_iter().any(|name| {
                        update::read::<Snapshot>(&entry.path(), name).is_ok_and(|r| {
                            r.is_some_and(|v| {
                                v.engine_id != snapshot.engine_id
                                    || v.stamp_key != snapshot.stamp_key
                            })
                        })
                    })
                })
        } else {
            false
        };
        (true, store.has_previous(), changed)
    }
    pub fn source(&self) -> BuildSource {
        self.selected.read().unwrap().clone()
    }
    fn select(&self, snapshot: Snapshot) -> runtime::Result<()> {
        let mut selected = self.selected.write().unwrap();
        let new = BuildSource::Managed(snapshot);
        new.select_catalog()?;
        *selected = new;
        Ok(())
    }
    // Called once per queue, after the export lease is acquired, never per child.
    pub fn workspace(&self, paths: &KartoPaths) -> Result<Workspace, String> {
        let source = self.source();
        let BuildSource::Managed(old) = &source else {
            return Ok(Workspace(source));
        };
        let store = self.store(paths).map_err(message)?;
        let work = store.current(true).map_err(message)?;
        let workspace = Workspace(BuildSource::Managed(work.snapshot));
        if work.recovered || old.root.file_name() != Some(work.pointer.active.as_ref()) {
            return Err(message(Failure::Changed));
        }
        Ok(workspace)
    }
}

pub struct Workspace(pub BuildSource);
impl Drop for Workspace {
    fn drop(&mut self) {
        if let BuildSource::Managed(s) = &self.0 {
            if let Err(err) = fs::remove_dir_all(&s.root) {
                eprintln!("Karto runtime workspace cleanup: {err}");
            }
        }
    }
}

fn message(e: Failure) -> String {
    match e {
        Failure::Incompatible => t("请先升级 Karto", "Update Karto first"),
        Failure::Disabled => t("运行时频道尚未开放", "The runtime channel is not enabled"),
        Failure::Changed => t(
            "目标已变化或撤回，请重新检查",
            "Target changed or revoked. Check again.",
        ),
        Failure::Missing => t(
            "没有可用运行时，请检查下载",
            "No runtime available. Check for downloads.",
        ),
        Failure::Probe => t(
            "运行时自检失败，请检查 Python 3.12+",
            "Runtime self-test failed. Check Python 3.12+.",
        ),
        _ => t(
            "无法验证运行时，请检查文件和可用空间",
            "Could not verify runtime. Check files and available space.",
        ),
    }
    .into()
}

#[tauri::command]
pub async fn runtime_update(
    app: AppHandle,
    action: String,
    id: Option<String>,
) -> Result<Option<Preview>, String> {
    tauri::async_runtime::spawn_blocking(move || run(&app, &action, id))
        .await
        .map_err(|e| e.to_string())?
}

fn run(app: &AppHandle, action: &str, id: Option<String>) -> Result<Option<Preview>, String> {
    let data = app.state::<AppState>();
    let host = &data.runtime;
    if matches!(host.source(), BuildSource::Development(_)) {
        return Err(t(
            "开发模式使用指定仓库",
            "Development mode uses the selected checkout",
        )
        .into());
    }
    if !toolchain::current_host_architecture().is_supported_windows_x64 {
        return Err(message(Failure::Incompatible));
    }
    let store = host.store(&data.paths).map_err(message)?;
    let mut session = host
        .confirmed
        .try_lock()
        .map_err(|_| t("请稍候", "Please wait"))?;
    let cancel = AtomicBool::new(false);
    let mut transport = Transport::runtime(app, &cancel);
    let network = |_| t("请检查网络连接", "Check the network connection").to_string();
    let fetch = |source: &mut Transport<'_>| {
        source
            .get(&store.feed_url(), update::META_LIMIT)
            .map_err(network)
    };
    let _lease;
    let selection = match action {
        "check" => {
            *session = None;
            let offer = store.check(&fetch(&mut transport)?).map_err(message)?;
            *session = Some(offer.id.clone());
            return Ok(Some(offer.into()));
        }
        "install" => {
            let confirmed = session
                .as_deref()
                .filter(|s| Some(*s) == id.as_deref())
                .ok_or_else(|| message(Failure::Changed))?;
            let raw = fetch(&mut transport)?;
            let offer = store.check(&raw).map_err(message)?;
            if offer.id != confirmed {
                return Err(message(Failure::Changed));
            }
            for part in &offer.missing {
                let bytes = transport.get(&part.url, part.size).map_err(network)?;
                store
                    .cache_download(&offer, part, &bytes)
                    .map_err(message)?;
            }
            let staged = store.stage(&raw, confirmed).map_err(message)?;
            let _repair = if staged.root.file_name() != Some(confirmed.as_ref()) {
                Some(Workspace(BuildSource::Managed(staged.clone())))
            } else {
                None
            };
            let python = toolchain::find_python_binary(&data.paths)
                .ok_or_else(|| message(Failure::Probe))?;
            runtime::probe(&staged, &python).map_err(message)?;
            _lease = try_runtime_switch()?;
            store
                .proposal(&fetch(&mut transport)?, confirmed)
                .map_err(message)?
        }
        "rollback" => {
            _lease = try_runtime_switch()?;
            store.rollback().map_err(message)?
        }
        _ => return Err(message(Failure::Invalid)),
    };
    store.commit(&selection).map_err(message)?;
    host.select(selection.snapshot).map_err(message)?;
    *session = None;
    Ok(None)
}

pub fn record(
    plan: &karto_core::windows_engines::PlannedCommand,
    title: &str,
) -> runtime::Result<()> {
    if let Some(snapshot) = &plan.runtime {
        let tid = brand::normalize_title_id(title).map_err(|_| Failure::Invalid)?;
        let directory = KartoPaths::resolved().root.join("build-records").join(tid);
        fs::create_dir_all(&directory)?;
        let platform = if plan.platform == brand::PlatformTarget::Android {
            "android"
        } else {
            "windowsX64"
        };
        update::save(&directory, &format!("{platform}.json"), snapshot)
            .map_err(|_| Failure::State)?;
    }
    Ok(())
}
