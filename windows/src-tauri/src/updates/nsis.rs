//! Native-only U2 path. No plugin commands are granted to the webview.
use super::*;
use crate::coordinator;
use karto_core::update::{
    install::{self, Pending, Phase},
    Keys,
};
use tauri::utils::{config::BundleType, platform::bundle_type};
use tauri_plugin_updater::{Update, UpdaterExt};

// Set to the exact Authenticode subject only after GU0/GU1/GU2 acceptance.
// Neither configuration nor a signed feed can opt a production build in.
pub(super) const ACCEPTED_PUBLISHER: Option<&str> = None;
const SLOT: &str = "windows-x86_64-nsis";

#[cfg(all(windows, target_arch = "x86_64"))]
pub(super) fn native_x64() -> bool {
    use windows_sys::Win32::System::{
        SystemInformation::IMAGE_FILE_MACHINE_AMD64,
        Threading::{GetCurrentProcess, IsWow64Process2},
    };
    let (mut process, mut native) = (0, 0);
    // SAFETY: the pseudo handle is valid and both outputs are local variables.
    unsafe {
        IsWow64Process2(GetCurrentProcess(), &mut process, &mut native) != 0
            && native == IMAGE_FILE_MACHINE_AMD64
            && process == 0
    }
}
#[cfg(not(all(windows, target_arch = "x86_64")))]
pub(super) fn native_x64() -> bool {
    false
}

fn accepted_identity(client: &Client) -> bool {
    if !ACCEPTED_PUBLISHER.is_some_and(|s| !s.is_empty())
        || client.installer != "nsis"
        || !native_x64()
        || !matches!(bundle_type(), Some(BundleType::Nsis))
        || std::env::var_os("KARTO_DATA_DIR").is_some()
        || coordinator::default_updates().as_ref() != Ok(&client.dir)
    {
        return false;
    }
    let Ok(exe) = std::env::current_exe() else {
        return false;
    };
    powershell(r#"
        $ErrorActionPreference = 'Stop'
        $exe = $env:KARTO_CURRENT_EXE
        $dir = Split-Path $exe
        $app = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Karto'
        $a = Get-AuthenticodeSignature -LiteralPath $exe
        if ($a.Status -ne 'Valid' -or $a.SignerCertificate.Subject -cne $env:KARTO_EXPECTED_SIGNER -or
            $app.InstallLocation -ne $dir -or $app.KartoRoot -ne (Split-Path $dir) -or
            (Split-Path $dir -Leaf) -notmatch '^app-[0-9a-f]{32}$' -or
            ($app.KartoFiles | ConvertFrom-Json).'karto-win.exe' -ne (Get-FileHash -LiteralPath $exe).Hash) { exit 1 }
        $app.DisplayVersion
    "#, &exe).is_ok_and(|v| v == client.version.to_string())
}

pub(super) fn eligible(client: &Client, target: &Target) -> bool {
    target.can_install(
        &client.installer,
        ACCEPTED_PUBLISHER.is_some(),
        native_x64(),
    ) && accepted_identity(client)
}

fn allowed_redirect(url: &reqwest::Url, hops: usize) -> bool {
    hops == 1
        && url.as_str().starts_with(
            "https://release-assets.githubusercontent.com/github-production-release-asset/",
        )
}

pub(super) fn restore<R: tauri::Runtime>(
    app: &AppHandle<R>,
    target: &Target,
    keys: &Keys,
    transaction: Option<&str>,
) -> Result<Update> {
    let (key, signature) = target.tauri_signature(keys)?;
    let file = &target.file;
    if file.installer_type != "nsis"
        || file.platform != "windows-x64"
        || file.url
            != format!(
                "{}{}/Karto-{}-windows-x64-setup.exe",
                update::RELEASE,
                target.version,
                target.version
            )
    {
        return Err(Invalid);
    }
    // The builder requires a nonempty endpoint. Only restore_update is called.
    let mut builder = app
        .updater_builder()
        .target(SLOT)
        .pubkey(key)
        .endpoints(vec![file.url.parse().map_err(|_| Invalid)?])
        .map_err(|_| Invalid)?
        .restart_after_install(false)
        .clear_installer_args()
        // The default hook tears down the app even when ShellExecuteW fails.
        .on_before_exit(|| {})
        .configure_client(|c| {
            c.https_only(true)
                .timeout(Duration::from_secs(300))
                .connect_timeout(Duration::from_secs(10))
                .redirect(reqwest::redirect::Policy::custom(|a| {
                    if allowed_redirect(a.url(), a.previous().len()) {
                        a.follow()
                    } else {
                        a.stop()
                    }
                }))
        });
    if let Some(id) = transaction {
        builder = builder.installer_arg(format!("/KARTO={id}"));
    }
    let update = builder
        .build()
        .map_err(|_| Invalid)?
        .restore_update(serde_json::json!({
            "version": target.version,
            "platforms": { (SLOT): {"url": file.url, "signature": signature} }
        }))
        .map_err(|_| Invalid)?
        .ok_or(Changed)?;
    if update.target != SLOT
        || update.version != target.version
        || update.download_url.as_str() != file.url
        || update.signature != signature
    {
        return Err(Changed);
    }
    Ok(update)
}

pub(super) fn download(
    plugin: &Update,
    limit: usize,
    cancel: &AtomicBool,
    mut progress: impl FnMut(usize),
) -> Result<Vec<u8>> {
    tauri::async_runtime::block_on(async {
        let mut received = 0usize;
        let oversized = AtomicBool::new(false);
        let request = plugin.download(
            |n, length| {
                received = received.saturating_add(n);
                if received > limit || length.is_some_and(|s| s != limit as u64) {
                    oversized.store(true, Ordering::SeqCst);
                } else {
                    progress(received);
                }
            },
            || {},
        );
        tokio::pin!(request);
        loop {
            let result = tokio::select! {
                value = &mut request => Some(value),
                _ = tokio::time::sleep(Duration::from_millis(50)) => None,
            };
            if cancel.load(Ordering::SeqCst) {
                return Err(Cancelled);
            }
            if oversized.load(Ordering::SeqCst) {
                return Err(Invalid);
            }
            if let Some(value) = result {
                use tauri_plugin_updater::Error as PluginError;
                return value.map_err(|e| match e {
                    PluginError::Network(_) | PluginError::Reqwest(_) => Network,
                    _ => Invalid,
                });
            }
        }
    })
}

pub(super) fn verified_bytes(
    path: &Path,
    target: &Target,
    keys: &Keys,
    plugin: &Update,
) -> Result<Vec<u8>> {
    let mut opts = fs::File::options();
    opts.read(true);
    #[cfg(windows)]
    {
        use std::os::windows::fs::OpenOptionsExt;
        opts.share_mode(1); // deny write and delete throughout system verification
    }
    let mut file = opts.open(path).map_err(|_| State)?;
    let meta = fs::symlink_metadata(path).map_err(|_| State)?;
    if !meta.is_file() || meta.len() != target.file.size as u64 {
        return Err(Invalid);
    }
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes).map_err(|_| State)?;
    if !bytes.starts_with(b"MZ") {
        return Err(Invalid);
    }
    target.verify(keys, &bytes)?;
    plugin.verify(&bytes).map_err(|_| Invalid)?;
    if powershell(
        r#"
        $ErrorActionPreference = 'Stop'
        $a = Get-AuthenticodeSignature -LiteralPath $env:KARTO_UPDATE_PATH
        if ($a.Status -ne 'Valid' -or $a.SignerCertificate.Subject -cne $env:KARTO_EXPECTED_SIGNER) { exit 1 }
        (Get-Item -LiteralPath $env:KARTO_UPDATE_PATH).VersionInfo.FileVersion
    "#,
        path,
    )? != target.version
    {
        return Err(System);
    }
    Ok(bytes)
}

pub(super) fn install(
    app: &AppHandle,
    dir: &Path,
    target: &Target,
    path: &Path,
    source: &mut Transport<'_>,
) -> Result<()> {
    let _lease = coordinator::try_session()?;
    let client = client(app, dir.into())?;
    if !eligible(&client, target) {
        return Err(Unsupported);
    }
    let id = uuid::Uuid::new_v4().simple().to_string();
    let plugin = restore(app, target, &client.keys, Some(&id))?;
    let bytes = verified_bytes(path, target, &client.keys, &plugin)?;
    if client.check(source, Utc::now())?.target.as_ref() != Some(target) {
        return Err(Changed);
    }
    if source.cancelled() {
        return Err(Cancelled);
    }
    let pending = Pending::new(&client, target, id, Utc::now().timestamp());
    handoff(
        dir,
        pending,
        || source.cancelled(),
        || {
            let _ = plugin.install(bytes);
        },
    )
}

fn handoff(
    dir: &Path,
    mut pending: Pending,
    cancelled: impl FnOnce() -> bool,
    launch: impl FnOnce(),
) -> Result<()> {
    pending.persist(dir)?;
    if cancelled() {
        pending.phase = Phase::Cancelled;
        pending.persist(dir)?;
        return Err(Cancelled);
    }
    // Windows install exits on success. Any return means no confirmed handoff.
    launch();
    pending.phase = Phase::Failed;
    pending.persist(dir)?;
    Err(System)
}

pub(super) fn recover(app: &AppHandle, dir: &Path) -> Result<Option<Outcome>> {
    if !dir.join(install::FILE).try_exists().map_err(|_| State)? {
        return Ok(None);
    }
    let _lease = match coordinator::try_exclusive() {
        Err(Busy) => return Ok(Some(Outcome::Active)),
        result => result?,
    };
    let Some(mut p) = Pending::load(dir)? else {
        return Ok(None);
    };
    if p.waiting(Utc::now().timestamp()) {
        return Ok(Some(Outcome::Active));
    }
    if matches!(p.phase, Phase::Launching | Phase::Applying) {
        p.phase = Phase::Failed;
        p.persist(dir)?;
    }
    let result = match client(app, dir.into()) {
        Ok(client) => p.outcome(
            &client.version.to_string(),
            client.build,
            accepted_identity(&client) && tauri::webview_version().is_ok(),
        ),
        Err(_) => p.outcome("", 0, false),
    };
    if result == Outcome::Success {
        fs::remove_file(dir.join(install::FILE)).map_err(|_| State)?;
    }
    Ok(Some(result))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;
    use tauri::test::{mock_builder, mock_context, noop_assets};

    #[test]
    fn only_one_redirect_to_github_release_assets() {
        let asset =
            "https://release-assets.githubusercontent.com/github-production-release-asset/1/data";
        assert!(allowed_redirect(&asset.parse().unwrap(), 1));
        assert!(!allowed_redirect(&asset.parse().unwrap(), 2));
        for bad in [
            asset.replace("https:", "http:"),
            asset.replace(".com/", ".com.example/"),
            asset.replace("github-production-release-asset", "other"),
        ] {
            assert!(!allowed_redirect(&bad.parse().unwrap(), 1));
        }
    }

    #[test]
    fn restores_only_fixed_nsis_with_version_bound_signature() {
        let fixture: Value =
            serde_json::from_str(include_str!("../../../../tools/tests/update-v1.json")).unwrap();
        let config: Value = serde_json::from_str(include_str!("../../tauri.conf.json")).unwrap();
        let mut context = mock_context(noop_assets());
        context.config_mut().plugins = serde_json::from_value(config["plugins"].clone()).unwrap();
        let app = mock_builder()
            .plugin(tauri_plugin_updater::Builder::new().build())
            .build(context)
            .unwrap();
        let keys = serde_json::from_value(fixture["keys"].clone()).unwrap();
        let manifest: Value = serde_json::from_str(
            fixture["releases"][format!("{}1.0.0/update-manifest.json", update::RELEASE)]
                .as_str()
                .unwrap(),
        )
        .unwrap();
        let mut target = Target {
            id: "a".repeat(64),
            version: "1.0.0".into(),
            build: 10002,
            notes: Default::default(),
            file: serde_json::from_value(manifest["artifacts"]["windows-x64-nsis"].clone())
                .unwrap(),
        };
        test_returning_handoff(&target);
        let bytes = fixture["releases"][&target.file.url]
            .as_str()
            .unwrap()
            .as_bytes();
        let restored = restore(app.handle(), &target, &keys, None).unwrap();
        assert!(ACCEPTED_PUBLISHER.is_none());
        let mut session = Session {
            target: Some(target.clone()),
            ..Session::default()
        };
        assert!(session.confirmed(Some(&target.id)).is_err());
        session.staged = Some("verified-only.exe".into());
        assert!(session.confirmed(Some(&"another".to_owned())).is_err());
        assert!(session.confirmed(None).is_err());
        assert!(session.confirmed(Some(&target.id)).is_ok());
        assert_eq!(restored.target, "windows-x86_64-nsis");
        assert_eq!(restored.download_url.as_str(), target.file.url);
        assert_eq!(restored.version, target.version);
        restored.verify(bytes).unwrap();
        assert!(restored.verify(b"replacement").is_err());
        target.version = "1.2.3".into();
        target.file.url = target.file.url.replace("1.0.0", "1.2.3");
        assert!(restore(app.handle(), &target, &keys, None)
            .unwrap()
            .verify(bytes)
            .is_err());
        target.file.installer_type = "msi".into();
        assert!(restore(app.handle(), &target, &keys, None).is_err());
    }

    fn test_returning_handoff(target: &Target) {
        let dir = tempfile::tempdir().unwrap();
        let client = Client {
            dir: dir.path().into(),
            keys: Keys::default(),
            version: "0.9.0".parse().unwrap(),
            build: 10001,
            installer: "nsis".into(),
            os: "10.0.22621".parse().unwrap(),
        };
        for cancelled in [false, true] {
            let p = Pending::new(&client, target, "a".repeat(32), 1000);
            let result = handoff(
                dir.path(),
                p,
                || cancelled,
                || {
                    assert!(!cancelled);
                    assert_eq!(
                        Pending::load(dir.path()).unwrap().unwrap().phase,
                        Phase::Launching
                    );
                },
            );
            assert_eq!(result, Err(if cancelled { Cancelled } else { System }));
            assert_eq!(
                Pending::load(dir.path()).unwrap().unwrap().phase,
                if cancelled {
                    Phase::Cancelled
                } else {
                    Phase::Failed
                }
            );
        }
    }
}
