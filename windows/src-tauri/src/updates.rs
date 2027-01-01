mod nsis;
use crate::commands::AppState;
use chrono::Utc;
use karto_core::update::{self, Client, Error::*, Localized, Notice, Result, Source, Target};
use serde::Serialize;
use std::{
    fs,
    io::Read,
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Mutex,
    },
    time::{Duration, Instant},
};
use tauri::{AppHandle, Emitter, Manager};
use update::install::Outcome;

#[derive(Default)]
pub struct Updates {
    session: Mutex<Session>,
    cancel: AtomicBool,
}
#[derive(Default)]
struct Session {
    target: Option<Target>,
    staged: Option<PathBuf>,
    notices: Vec<Notice>,
}
impl Session {
    fn confirmed(&self, id: Option<&String>) -> Result<(&Target, &Path)> {
        let target = self
            .target
            .as_ref()
            .filter(|t| Some(&t.id) == id)
            .ok_or(Changed)?;
        Ok((target, self.staged.as_deref().ok_or(Unsupported)?))
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct View {
    current: String,
    auto_check: bool,
    notices: Vec<Notice>,
    target: Option<Preview>,
    ready: bool,
    installable: bool,
    busy: bool,
    recovery: Option<Outcome>,
}
#[derive(Serialize)]
struct Preview {
    id: String,
    version: String,
    size: usize,
    kind: String,
    notes: Localized,
    system: String,
}

fn windows_tool(name: &str) -> PathBuf {
    PathBuf::from(std::env::var_os("SystemRoot").expect("Windows installation")).join(name)
}
fn powershell(script: &str, path: &Path) -> Result<String> {
    let mut cmd = Command::new(windows_tool(
        r"System32\WindowsPowerShell\v1.0\powershell.exe",
    ));
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x08000000);
    }
    let mut child = cmd
        .args(["-NoProfile", "-NonInteractive", "-Command", script])
        .env(
            "KARTO_CURRENT_EXE",
            std::env::current_exe().map_err(|_| System)?,
        )
        .env("KARTO_UPDATE_PATH", path)
        .env(
            "KARTO_EXPECTED_SIGNER",
            nsis::ACCEPTED_PUBLISHER.unwrap_or_default(),
        )
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| System)?;
    let start = Instant::now();
    while child.try_wait().map_err(|_| System)?.is_none() {
        if start.elapsed() > Duration::from_secs(30) {
            let _ = child.kill();
            let _ = child.wait();
            return Err(System);
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    let output = child.wait_with_output().map_err(|_| System)?;
    if !output.status.success() {
        return Err(System);
    }
    Ok(String::from_utf8_lossy(&output.stdout).trim().into())
}
fn client(app: &AppHandle, dir: PathBuf) -> Result<Client> {
    let keys = update::keys();
    let build = option_env!("KARTO_BUILD_NUMBER")
        .and_then(|v| v.parse().ok())
        .ok_or(Unsupported)?;
    if !nsis::native_x64() || keys["channel"].is_empty() {
        return Err(Unsupported);
    }
    let exe = std::env::current_exe().map_err(|_| System)?;
    let parent = exe.parent().ok_or(Unsupported)?;
    if !exe.file_name().is_some_and(|n| n == "karto-win.exe") {
        return Err(Unsupported);
    }
    let installer = powershell(
        concat!(
            "& { ",
            include_str!("../installer/migration.ps1"),
            "\n} -Mode Identify -Destination $env:KARTO_UPDATE_PATH -Publisher karto"
        ),
        parent,
    )?;
    if !matches!(installer.as_str(), "nsis" | "msi")
        || (installer == "nsis" && tempfile::tempfile_in(parent).is_err())
    {
        return Err(Unsupported);
    }
    let os = powershell(
        r"'10.0.' + (Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name CurrentBuildNumber)",
        parent,
    )?
        .parse()
        .map_err(|_| System)?;
    Ok(Client {
        dir,
        keys,
        version: app.package_info().version.clone(),
        build,
        installer,
        os,
    })
}
pub(crate) struct Transport<'a> {
    cancel: &'a AtomicBool,
    plugin: Option<tauri_plugin_updater::Update>,
    app: &'a AppHandle,
    last_progress: Instant,
}

impl<'a> Transport<'a> {
    pub(crate) fn runtime(app: &'a AppHandle, cancel: &'a AtomicBool) -> Self {
        Self {
            cancel,
            app,
            plugin: None,
            last_progress: Instant::now(),
        }
    }

    fn progress(&mut self, bytes: usize, limit: usize) {
        if bytes <= limit
            && (bytes == limit || self.last_progress.elapsed() >= Duration::from_millis(200))
        {
            let _ = self.app.emit("karto://update-progress", bytes);
            self.last_progress = Instant::now();
        }
    }
}
impl Source for Transport<'_> {
    fn cancelled(&self) -> bool {
        self.cancel.load(Ordering::SeqCst)
    }
    fn get(&mut self, url: &str, limit: usize) -> Result<Vec<u8>> {
        if self
            .plugin
            .as_ref()
            .is_some_and(|p| p.download_url.as_str() == url)
        {
            let plugin = self.plugin.take().ok_or(Invalid)?;
            let result = nsis::download(&plugin, limit, self.cancel, |bytes| {
                self.progress(bytes, limit)
            });
            self.plugin = Some(plugin);
            return result;
        }
        let agent = ureq::builder()
            .tls_connector(Arc::new(
                native_tls::TlsConnector::new().map_err(|_| Network)?,
            ))
            .redirects(0)
            .timeout_connect(Duration::from_secs(10))
            .timeout_read(Duration::from_secs(20))
            .timeout(Duration::from_secs(if limit > update::META_LIMIT {
                300
            } else {
                30
            }))
            .build();
        let mut next = url.to_owned();
        for hop in 0..=1 {
            if self.cancelled() {
                return Err(Cancelled);
            }
            let response = agent
                .get(&next)
                .set("Cache-Control", "no-cache")
                .call()
                .map_err(|_| Network)?;
            if matches!(response.status(), 301 | 302 | 303 | 307 | 308) {
                let loc = response.header("Location").ok_or(Invalid)?;
                const ASSETS: &str =
                    "https://release-assets.githubusercontent.com/github-production-release-asset/";
                if hop != 0 || !url.starts_with(update::RELEASE) || !loc.starts_with(ASSETS) {
                    return Err(Invalid);
                }
                next = loc.into();
                continue;
            }
            if response.status() != 200 {
                return Err(Network);
            }
            let mut reader = response.into_reader();
            let mut bytes = Vec::new();
            let mut buf = [0; 65536];
            loop {
                if self.cancelled() {
                    return Err(Cancelled);
                }
                let n = reader.read(&mut buf).map_err(|_| Network)?;
                if n == 0 {
                    return Ok(bytes);
                }
                if bytes.len() + n > limit {
                    return Err(Invalid);
                }
                bytes.extend_from_slice(&buf[..n]);
                if url.ends_with(".exe") || url.ends_with(".msi") {
                    self.progress(bytes.len(), limit);
                }
            }
        }
        Err(Invalid)
    }
    fn system_check(&self, path: &Path, status: &str) -> Result<()> {
        let script = r#"
            $ErrorActionPreference = 'Stop'
            $a = Get-AuthenticodeSignature -LiteralPath $env:KARTO_UPDATE_PATH
            $b = Get-AuthenticodeSignature -LiteralPath $env:KARTO_CURRENT_EXE
            if ($a.Status -eq 'NotSigned' -and $b.Status -eq 'NotSigned') { 'unsigned' }
            elseif ($a.Status -eq 'Valid' -and $b.Status -eq 'Valid' -and
                $a.SignerCertificate.Subject -eq $b.SignerCertificate.Subject) { 'signed' }
            else { exit 1 }
        "#;
        if powershell(script, path)? != status {
            return Err(System);
        }
        Ok(())
    }
}

#[tauri::command]
pub fn cancel_update(state: tauri::State<'_, Updates>) {
    state.cancel.store(true, Ordering::SeqCst)
}

#[tauri::command]
pub async fn desktop_update(
    app: AppHandle,
    action: String,
    id: Option<String>,
) -> Result<Option<View>> {
    tauri::async_runtime::spawn_blocking(move || run(&app, &action, id))
        .await
        .map_err(|_| State)?
}
fn run(app: &AppHandle, action: &str, id: Option<String>) -> Result<Option<View>> {
    let state = app.state::<Updates>();
    let data = app.state::<AppState>();
    let dir = data.paths.root.join("updates");
    if action == "space" || action == "folder" {
        let mut cmd = Command::new(windows_tool("explorer.exe"));
        if action == "space" {
            cmd.arg("ms-settings:storagesense");
        } else {
            cmd.arg(dir);
        }
        cmd.spawn().map_err(|_| System)?;
        return Ok(None);
    }
    if action == "official" {
        Command::new(windows_tool("explorer.exe"))
            .arg("https://github.com/wufulin/Karto/releases")
            .spawn()
            .map_err(|_| System)?;
        return Ok(None);
    }
    let mut session = state.session.try_lock().map_err(|_| Busy)?;
    state.cancel.store(false, Ordering::SeqCst);
    fs::create_dir_all(&dir).map_err(|_| State)?;
    let lock = fs::File::options()
        .create(true)
        .write(true)
        .truncate(false)
        .open(dir.join("state.lock"))
        .map_err(|_| State)?;
    lock.try_lock().map_err(|_| Busy)?;
    let mut prefs = update::preference(&dir)?;
    let mut source = Transport {
        cancel: &state.cancel,
        plugin: None,
        app,
        last_progress: Instant::now(),
    };
    let mut recovery = None;
    let mut busy = false;
    let mut ready = false;
    match action {
        "recover" => recovery = nsis::recover(app, &dir)?,
        "status" => {}
        "enable" | "disable" | "skip" | "dismiss" => {
            match action {
                "enable" | "disable" => prefs.auto_check = Some(action == "enable"),
                "skip" => {
                    let target = session
                        .target
                        .as_ref()
                        .filter(|t| Some(&t.id) == id.as_ref())
                        .ok_or(Changed)?;
                    prefs.skipped_version = Some(target.version.clone());
                    session.staged = None;
                }
                _ => {
                    for notice in &session.notices {
                        if !prefs.seen_notice_ids.contains(&notice.id) {
                            prefs.seen_notice_ids.push(notice.id.clone())
                        }
                    }
                }
            }
            update::save(&dir, "preferences.json", &prefs)?;
        }
        "auto" | "check" => {
            let auto = action == "auto";
            if auto && !prefs.auto_check.unwrap_or(true) {
                return Ok(None);
            }
            let client = client(app, dir.clone())?;
            if !update::begin(&dir, auto, Utc::now().timestamp())? {
                return Ok(None);
            }
            *session = Session::default();
            let mut offer = client.check(&mut source, Utc::now())?;
            if source.cancelled() {
                return Err(Cancelled);
            }
            if auto {
                offer
                    .notices
                    .retain(|n| !prefs.seen_notice_ids.contains(&n.id));
                if offer
                    .target
                    .as_ref()
                    .is_some_and(|t| Some(&t.version) == prefs.skipped_version.as_ref())
                {
                    offer.target = None
                }
            }
            session.target = offer.target;
            session.notices = offer.notices;
        }
        "install" => {
            let (target, path) = session.confirmed(id.as_ref())?;
            let result = nsis::install(app, &dir, target, path, &mut source);
            if !matches!(result, Err(Busy | Cancelled | Network)) {
                session.staged = None;
            }
            result?;
        }
        "download" => {
            session.staged = None;
            let target = session
                .target
                .as_ref()
                .filter(|t| Some(&t.id) == id.as_ref())
                .ok_or(Changed)?;
            let client = client(app, dir)?;
            if client.installer != target.file.installer_type {
                return Err(Changed);
            }
            if nsis::eligible(&client, target) {
                source.plugin = Some(nsis::restore(app, target, &client.keys, None)?);
            }
            match client.download(&mut source, target) {
                Ok(path) => {
                    busy = data.runner.running() || crate::coordinator::try_session().is_err();
                    if let Some(plugin) = &source.plugin {
                        nsis::verified_bytes(&path, target, &client.keys, plugin)?;
                        session.staged = Some(path);
                    } else if !busy {
                        Command::new(windows_tool("explorer.exe"))
                            .arg("/select,")
                            .arg(path)
                            .spawn()
                            .map_err(|_| System)?;
                    }
                    if source.cancelled() {
                        session.staged = None;
                        return Err(Cancelled);
                    }
                    ready = true;
                }
                Err(e) => {
                    if matches!(e, Invalid | Changed | System) {
                        session.target = None
                    }
                    return Err(e);
                }
            }
        }
        _ => return Err(Invalid),
    }
    Ok(Some(View {
        current: app.package_info().version.to_string(),
        auto_check: prefs.auto_check.unwrap_or(true),
        notices: session.notices.clone(),
        ready,
        installable: session.staged.is_some(),
        busy,
        recovery,
        target: session.target.as_ref().map(|t| Preview {
            id: t.id.clone(),
            version: t.version.clone(),
            kind: t.file.installer_type.clone(),
            notes: t.notes.clone(),
            size: t.file.size,
            system: t.file.system_signature.clone(),
        }),
    }))
}
