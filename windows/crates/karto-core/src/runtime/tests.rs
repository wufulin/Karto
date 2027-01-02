use super::*;
use base64::{engine::general_purpose::STANDARD, Engine};
use ed25519_dalek::{Signer, SigningKey};
use serde_json::{json, Value};
use std::io::Cursor;

fn key(role: usize) -> SigningKey {
    SigningKey::from_bytes(&[role as u8 + 1; 32])
}
fn keys() -> Keys {
    ROLES
        .iter()
        .enumerate()
        .map(|(i, s)| {
            (
                s.to_string(),
                [(
                    "test".into(),
                    STANDARD.encode(key(i).verifying_key().as_bytes()),
                )]
                .into(),
            )
        })
        .collect()
}
fn signed(feed: &Value) -> Vec<u8> {
    let raw = serde_json::to_vec(feed).unwrap();
    serde_json::to_vec(&json!({"payload":STANDARD.encode(&raw),"keyId":"test","signature":STANDARD.encode(key(0).sign(&raw).to_bytes())})).unwrap()
}
fn pack(files: &[(&str, Vec<u8>)]) -> Vec<u8> {
    let mut zip = zip::ZipWriter::new(Cursor::new(Vec::new()));
    for (name, data) in files {
        zip.start_file(
            *name,
            zip::write::SimpleFileOptions::default().unix_permissions(0o644),
        )
        .unwrap();
        zip.write_all(data).unwrap();
    }
    zip.finish().unwrap().into_inner()
}
fn archive(name: &str, version: &str, bytes: &[u8]) -> Archive {
    let sha = hash(bytes);
    Archive {
        url: format!("{}{version}/{WINDOWS}-{name}-{sha}.zip", update::RELEASE),
        size: bytes.len(),
        sha256: sha,
        key_id: "test".into(),
        signature: STANDARD.encode(
            key(if name == "catalog" { 2 } else { 1 })
                .sign(bytes)
                .to_bytes(),
        ),
    }
}

fn fixture(store: &Store, r: u64, c: u64, patch: &str) -> Value {
    let pin = "1".repeat(40);
    let sha = hash(patch.as_bytes());
    let stamp = hash(format!("pin {pin}\npatch fix.patch\n{sha}\n").as_bytes());
    let id = format!("{pin}-{}", &stamp[..12]);
    let runtime = format!("1.0.{r}");
    let catalog = format!("1.0.{c}");
    let mut files = vec![
        ("engine/.engine-id", id.as_bytes().to_vec()),
        ("engine/VERSION", id.as_bytes().to_vec()),
        ("engine/.upstream-ref", pin.as_bytes().to_vec()),
        (
            "engine/dm/android/tools/build_commit",
            pin.as_bytes().to_vec(),
        ),
        (
            "engine/.runtime-patches.json",
            json!([["fix.patch", sha]]).to_string().into_bytes(),
        ),
    ];
    for name in [
        "engine/scripts/build_windows_x64_from_nsp.py",
        "engine/scripts/build_android_from_nsp.py",
        "engine/scripts/build_ipa_from_nsp.py",
        "engine/dm/android/tools/build_apk.py",
        "engine/dm/android/tools/mkapk.py",
        "engine/dm/android/tools/apksign.py",
        "engine/dm/tools/build_seed.py",
        "engine/dm/tools/nx_extract/Program.cs",
        "engine/dm/tools/nx_extract/nx_extract.csproj",
        "engine/dm/gfx/tools/dmsh_xlate/dmsh_xlate.csproj",
        "engine/dm/windows_x64/CMakeLists.txt",
    ] {
        files.push((name, b"pass".to_vec()));
    }
    files.sort();
    let list = files
        .iter()
        .map(|(p, _)| &p[7..])
        .collect::<Vec<_>>()
        .join("\n");
    files.push(("engine/.engine-files", list.into_bytes()));
    let engine = pack(&files);
    let dex = format!("dex\n{r}").into_bytes();
    let info =
        json!({"dex_sha256":hash(&dex),"dex_size_bytes":dex.len(),"java_sources_sha256":hash(b"")});
    let resources = pack(&[
        ("tools/dex_template/classes.dex", dex),
        ("tools/dex_template/default_icon.png", vec![1]),
        (
            "tools/dex_template/manifest.json",
            info.to_string().into_bytes(),
        ),
    ]);
    let index = json!({"schema":1,"engineCommit":pin,"labels":{},"policy":catalog,"profiles":{},
        "summary":{"totalProfiles":0,"switch1Profiles":0,"switch2Profiles":0,"verifiedCounts":{"mac":0,"android":0,"ios":0,"windows":0}}});
    let design = pack(&[
        ("design/profiles_index.json", index.to_string().into_bytes()),
        (
            "design/verified_games.json",
            json!({"schema":1,"platforms":{"mac":{},"windows":{},"ios":{},"android":{}}})
                .to_string()
                .into_bytes(),
        ),
        (
            "design/runtime.json",
            json!({"engineId":id,"stampKey":stamp,"catalogVersion":catalog})
                .to_string()
                .into_bytes(),
        ),
    ]);
    let mut target = json!({"engineId":id,"stampKey":stamp,"host":WINDOWS,"targets":["windows","android"],
        "protocolVersion":1,"cacheFormat":1,"runtimeVersion":runtime,"catalogVersion":catalog,"minLauncherVersion":"1.0.0"});
    fs::create_dir_all(&store.dir).unwrap();
    for (name, bytes, version) in [
        ("engine", engine, &runtime),
        ("resources", resources, &runtime),
        ("catalog", design, &catalog),
    ] {
        let a = archive(name, version, &bytes);
        store.cache(name, &a, &bytes).unwrap();
        target[name] = json!(a);
    }
    json!({"host":WINDOWS,"schemaVersion":1,"channel":"stable","revision":r+c+1,"issuedAt":Utc::now()-chrono::Duration::minutes(1),
        "expiresAt":Utc::now()+chrono::Duration::days(1),"state":"active","revokedSha256":[],"target":target})
}
fn stage(s: &Store, feed: &Value) -> Selection {
    let raw = signed(feed);
    let id = s.check(&raw).unwrap().id;
    s.stage(&raw, &id).unwrap();
    s.proposal(&raw, &id).unwrap()
}

#[test]
fn revision_lock_blocks_both_check_and_commit_until_released() {
    let temp = tempfile::tempdir().unwrap();
    let store = Store::new(temp.path(), WINDOWS, "1.0.0", keys()).unwrap();
    let feed = fixture(&store, 0, 0, "A");
    let selection = stage(&store, &feed);
    let observed = store.observation().unwrap();
    let next = signed(&fixture(&store, 1, 0, "A"));

    let lock = store.lock_revision(false).unwrap();
    assert!(matches!(store.check(&next), Err(State)));
    assert!(matches!(store.commit(&selection), Err(State)));
    assert_eq!(store.observation().unwrap(), observed);
    assert!(store.pointer().unwrap().is_none());
    drop(lock);

    store.commit(&selection).unwrap();
    assert_eq!(store.current(false).unwrap().snapshot, selection.snapshot);
    store.check(&next).unwrap();
    assert_ne!(store.observation().unwrap(), observed);
}

#[test]
fn independent_components_interrupted_activation_offline_and_recovery() {
    let temp = tempfile::tempdir().unwrap();
    let s = Store::new(temp.path(), WINDOWS, "1.0.0", keys()).unwrap();
    let first = fixture(&s, 0, 0, "A");
    let a = stage(&s, &first);
    assert!(s.current(false).is_err());
    s.commit(&a).unwrap();
    let dex = fixture(&s, 1, 0, "A");
    let b = stage(&s, &dex);
    assert_eq!(s.current(false).unwrap().snapshot, a.snapshot);
    assert_eq!(a.snapshot.engine_id, b.snapshot.engine_id);
    assert_ne!(a.snapshot.runtime_version, b.snapshot.runtime_version);
    s.commit(&b).unwrap();
    let catalog = fixture(&s, 1, 1, "A");
    let c = stage(&s, &catalog);
    assert_eq!(c.snapshot.runtime_version, b.snapshot.runtime_version);
    assert_eq!(dex["target"]["engine"], catalog["target"]["engine"]);
    s.commit(&c).unwrap();
    let patch = fixture(&s, 2, 2, "B");
    let d = stage(&s, &patch);
    assert_ne!(c.snapshot.engine_id, d.snapshot.engine_id);
    assert_eq!(c.snapshot.engine_id[..40], d.snapshot.engine_id[..40]);
    s.commit(&d).unwrap();
    assert_eq!(s.rollback().unwrap().snapshot, c.snapshot);
    let work = s.current(true).unwrap().snapshot;
    assert_ne!(d.snapshot.root, work.root);
    assert!(!work.root.join(".git").exists() && !work.root.join("engine/.git").exists());
    fs::write(work.root.join("engine/VERSION"), "modified").unwrap();
    assert_eq!(s.current(false).unwrap().snapshot, d.snapshot);
    fs::write(d.snapshot.root.join("engine/VERSION"), "damaged").unwrap();
    let recovered = s.current(false).unwrap();
    assert!(recovered.recovered);
    assert_eq!(recovered.snapshot, c.snapshot);
    s.commit(&recovered).unwrap();
    assert!(s.check(&signed(&first)).is_err());
    let mut downgrade = catalog.clone();
    downgrade["revision"] = json!(11);
    assert!(s.check(&signed(&downgrade)).is_err());
}

#[test]
fn rejects_replay_incompatible_changed_revoked_and_wrong_roles() {
    let temp = tempfile::tempdir().unwrap();
    let s = Store::new(temp.path(), WINDOWS, "1.0.0", keys()).unwrap();
    let first = fixture(&s, 0, 0, "A");
    let a = stage(&s, &first);
    s.commit(&a).unwrap();
    let mut f = fixture(&s, 1, 1, "B");
    let raw = signed(&f);
    assert!(s.proposal(&raw, &a.pointer.active).is_err());
    let mut bad = f.clone();
    bad["target"]["host"] = json!(MAC);
    assert!(s.check(&signed(&bad)).is_err());
    f["revision"] = json!(4);
    f["target"]["minLauncherVersion"] = json!("2.0.0");
    assert!(matches!(s.check(&signed(&f)), Err(Incompatible)));
    let mut expired = f.clone();
    expired["revision"] = json!(5);
    expired["expiresAt"] = json!(Utc::now());
    assert!(matches!(s.check(&signed(&expired)), Err(Invalid)));
    f["revision"] = json!(6);
    f["state"] = json!("paused");
    f["target"] = Value::Null;
    assert!(s.check(&signed(&f)).is_err());
    assert_eq!(s.current(false).unwrap().snapshot, a.snapshot);
    f["revision"] = json!(7);
    f["revokedSha256"] = json!([first["target"]["engine"]["sha256"]]);
    assert!(s.check(&signed(&f)).is_err());
    assert!(s.current(false).is_err());
    assert!(s
        .cache("catalog", &archive("engine", "1.0.0", b"bytes"), b"bytes")
        .is_err());
    let raw = key(0).verifying_key().to_bytes();
    let packet = STANDARD.encode([b"Ed12345678".as_slice(), &raw].concat());
    let tauri = STANDARD.encode(format!("untrusted comment: test\n{packet}\n"));
    assert_eq!(public_bytes("tauri", &tauri).unwrap(), raw);
    let mut duplicate = keys();
    duplicate.insert(ROLES[2].into(), duplicate[ROLES[1]].clone());
    assert!(Store::new(temp.path(), WINDOWS, "1.0.0", duplicate).is_err());
}

#[test]
fn full_stamp_and_corrupt_bytes_fail_before_activation() {
    let temp = tempfile::tempdir().unwrap();
    let s = Store::new(temp.path(), WINDOWS, "1.0.0", keys()).unwrap();
    let mut f = fixture(&s, 0, 0, "A");
    let key = f["target"]["stampKey"].as_str().unwrap();
    f["target"]["stampKey"] = json!(format!("{}{}", &key[..12], "0".repeat(52)));
    let raw = signed(&f);
    let offer = s.check(&raw).unwrap();
    assert!(s.stage(&raw, &offer.id).is_err());
    fs::write(s.dir.join(&offer.target.engine.sha256), b"interrupted").unwrap();
    assert_eq!(s.check(&raw).unwrap().missing.len(), 1);
    assert!(s.cache("engine", &offer.target.engine, b"wrong").is_err());
    assert!(!s.dir.join("active.json").exists());
    fs::write(s.dir.join("observed.json"), "{").unwrap();
    assert!(s.check(&raw).is_err());
}

#[test]
#[ignore = "optional acceptance with a locally signed export and disposable public keys"]
fn exported_tree() {
    let p = PathBuf::from(std::env::var_os("KARTO_RUNTIME_FIXTURE").unwrap());
    let temp = tempfile::tempdir().unwrap();
    let s = Store::new(
        temp.path(),
        WINDOWS,
        "1.0.0",
        serde_json::from_slice(&fs::read(p.join("keys.json")).unwrap()).unwrap(),
    )
    .unwrap();
    let raw = fs::read(p.join("windows/runtime-windows-x64.json")).unwrap();
    let offer = s.check(&raw).unwrap();
    for (name, a) in offer.target.parts() {
        s.cache(
            name,
            a,
            &fs::read(p.join("windows").join(a.url.rsplit('/').next().unwrap())).unwrap(),
        )
        .unwrap();
    }
    let snapshot = s.stage(&raw, &offer.id).unwrap();
    probe(
        &snapshot,
        Path::new(&std::env::var_os("KARTO_RUNTIME_PYTHON").unwrap()),
    )
    .unwrap();
    let selection = s.proposal(&raw, &offer.id).unwrap();
    s.commit(&selection).unwrap();
    assert_eq!(s.current(false).unwrap().snapshot, snapshot);
    let work = s.current(true).unwrap().snapshot;
    // Exercise real import/argument parsing in an isolated PATH without a Git binary or checkout.
    let bare = p.join("consumer");
    fs::create_dir(&bare).unwrap();
    for script in [
        "build_windows_x64_from_nsp.py",
        "build_android_from_nsp.py",
        "build_ipa_from_nsp.py",
    ] {
        let result = std::process::Command::new(std::env::var_os("KARTO_RUNTIME_PYTHON").unwrap())
            .arg("-B")
            .arg(work.root.join("engine/scripts").join(script))
            .arg("--help")
            .current_dir(&bare)
            .env("PATH", &bare)
            .env("HOME", &bare)
            .env("KARTO_DATA_DIR", &bare)
            .env_remove("KARTO_REPO_ROOT")
            .env_remove("PYTHONPATH")
            .output()
            .unwrap();
        assert!(
            result.status.success(),
            "{script}: {}",
            String::from_utf8_lossy(&result.stderr)
        );
    }
    let pack = |work: Snapshot, name: &str| {
        let result = std::process::Command::new(std::env::var_os("KARTO_RUNTIME_PYTHON").unwrap())
            .args(["-I", "-B"])
            .arg(p.join("pack.py"))
            .arg(&work.root)
            .arg(name)
            .current_dir(&bare)
            .env("PATH", &bare)
            .env("HOME", &bare)
            .env("KARTO_DATA_DIR", &bare)
            .env_remove("KARTO_REPO_ROOT")
            .env_remove("KARTO_DEX_TEMPLATE")
            .env_remove("KARTO_KEYSTORE_PASS")
            .env_remove("KARTO_KEY_ALIAS")
            .output()
            .unwrap();
        assert!(
            result.status.success(),
            "{name}: {}",
            String::from_utf8_lossy(&result.stderr)
        );
        fs::remove_dir_all(work.root).unwrap();
    };
    pack(work, "initial");
    let next = p.join("catalog-only");
    let raw = fs::read(next.join("runtime-windows-x64.json")).unwrap();
    let offer = s.check(&raw).unwrap();
    let catalog = &offer.target.catalog;
    assert_eq!(offer.missing, [catalog.clone()]);
    let bytes = fs::read(next.join(catalog.url.rsplit('/').next().unwrap())).unwrap();
    assert!(s
        .cache_download(&offer, catalog, &bytes[..bytes.len() - 1])
        .is_err());
    s.cache_download(&offer, catalog, &bytes).unwrap();
    let staged = s.stage(&raw, &offer.id).unwrap();
    probe(
        &staged,
        Path::new(&std::env::var_os("KARTO_RUNTIME_PYTHON").unwrap()),
    )
    .unwrap();
    assert_eq!(s.current(false).unwrap().snapshot, snapshot);
    let selected = s.proposal(&raw, &offer.id).unwrap();
    s.commit(&selected).unwrap();
    // Reopen using only the installed data root and public keys, with no source or transport.
    let keys = s.keys.clone();
    drop(s);
    let offline = Store::new(temp.path(), WINDOWS, "1.0.0", keys).unwrap();
    let updated = offline.current(true).unwrap().snapshot;
    assert_eq!(updated.catalog_version, "1.0.1");
    pack(updated, "updated");
    offline.commit(&offline.rollback().unwrap()).unwrap();
    assert_eq!(offline.current(false).unwrap().snapshot, snapshot);
    pack(offline.current(true).unwrap().snapshot, "rollback");
}

#[test]
fn rejects_late_revocation_replacement_and_broken_fallback() {
    let temp = tempfile::tempdir().unwrap();
    let s = Store::new(temp.path(), WINDOWS, "1.0.0", keys()).unwrap();
    let first = fixture(&s, 0, 0, "A");
    let a = stage(&s, &first);
    s.commit(&a).unwrap();
    let mut swapped = fixture(&s, 1, 0, "A");
    swapped["target"]["runtimeVersion"] = json!("1.0.0");
    for name in ["engine", "resources"] {
        swapped["target"][name]["url"] = json!(swapped["target"][name]["url"]
            .as_str()
            .unwrap()
            .replace("v1.0.1/", "v1.0.0/"));
    }
    assert!(matches!(s.check(&signed(&swapped)), Err(Changed)));
    let mut feed = fixture(&s, 2, 2, "B");
    let b = stage(&s, &feed);
    feed["revision"] = json!(7);
    feed["revokedSha256"] = json!([first["target"]["resources"]["sha256"]]);
    let revised = signed(&feed);
    s.check(&revised).unwrap();
    assert!(matches!(s.commit(&b), Err(Changed)));
    assert!(s.current(false).is_err());
    s.commit(&s.proposal(&revised, &b.pointer.active).unwrap())
        .unwrap();
    assert!(s.rollback().is_err());
    let engine = b.snapshot.root.join("engine/VERSION");
    fs::write(&engine, "broken").unwrap();
    let metadata = s.dir.join(format!("{}.json", b.pointer.active));
    fs::write(&metadata, "truncated").unwrap();
    assert!(s.current(false).is_err());
    let staged = s.stage(&revised, &b.pointer.active).unwrap();
    assert_ne!(staged.root, b.snapshot.root);
    assert_eq!(fs::read_to_string(&engine).unwrap(), "broken");
    let repair = s.proposal(&revised, &b.pointer.active).unwrap();
    s.commit(&repair).unwrap();
    assert_eq!(s.current(false).unwrap().snapshot, b.snapshot);
}

#[test]
fn managed_plans_ignore_legacy_and_mismatched_inputs() {
    use crate::{
        brand::PlatformTarget::{Android, WindowsX64},
        classifier::SwitchGeneration,
        paths::KartoPaths,
        toolchain::ResolvedWindowsToolchains,
        windows_engines::{plan_from_source, WindowsEngineOption, WindowsExportRequest},
    };
    let temp = tempfile::tempdir().unwrap();
    let paths = KartoPaths::new(temp.path());
    let store = Store::new(temp.path(), WINDOWS, "1.0.0", keys()).unwrap();
    let snapshot = stage(&store, &fixture(&store, 0, 0, "A")).snapshot;
    let source = BuildSource::Managed(snapshot.clone());
    let tid = "0100ABF008968000";
    let input = temp.path().join("inputs");
    fs::create_dir_all(&input).unwrap();
    fs::write(input.join("game.nsp"), "synthetic").unwrap();
    let req = WindowsExportRequest {
        title_id: tid.into(),
        display_name: "test".into(),
        source_path: input.to_string_lossy().into_owned(),
        switch_generation: SwitchGeneration::Switch1,
        requires_prod_keys: true,
        platforms: vec![WindowsX64, Android],
        windows_engine: Some(WindowsEngineOption::DroidplayX64),
        android_export_only: true,
        android_external_romfs: false,
        android_turnip_driver_path: None,
        target_device_serial: None,
        target_device_name: None,
        export_root_dir: None,
        experimental_build: false,
    };
    let tools = ResolvedWindowsToolchains {
        python_path: Some("test-python".into()),
        dex_template_path: Some("unrelated.dex".into()),
        ..Default::default()
    };
    let plan = |platform| plan_from_source(platform, &req, &paths, &source, &tools).unwrap();
    let legacy = paths.build_seed_dir(tid).unwrap();
    fs::create_dir_all(&legacy).unwrap();
    fs::write(legacy.join("seed.json"), "{}").unwrap();
    for platform in [WindowsX64, Android] {
        let cmd = plan(platform);
        assert!(!cmd.reused_seed);
        assert_eq!(Path::new(&cmd.working_dir), snapshot.root);
        assert_eq!(
            Path::new(&cmd.env_overrides["KARTO_DEX_TEMPLATE"]),
            snapshot.root.join("tools/dex_template/classes.dex")
        );
        assert!(cmd.arguments.contains(&req.source_path));
    }
    let x64 = plan(WindowsX64);
    let data = Path::new(&x64.env_overrides["KARTO_DATA_DIR"]);
    assert!(data.starts_with(&paths.root) && !data.starts_with(&snapshot.root));
    fs::create_dir_all(data.join("build-work")).unwrap();
    fs::create_dir_all(data.join("cache")).unwrap();
    fs::write(data.join("cache/pipeline.cache"), "game").unwrap();
    let session = store
        .snapshot(snapshot.root.file_name().unwrap().to_str().unwrap(), true)
        .unwrap();
    assert_eq!(session.x64_data(&paths), data);
    session.prepare_x64(&paths).unwrap();
    fs::remove_dir_all(session.root).unwrap();
    assert!(!data.join("build-work").exists());
    assert_eq!(
        fs::read(data.join("cache/pipeline.cache")).unwrap(),
        b"game"
    );
    let dir = seed::directory(&paths, &snapshot, Android, &input, tid)
        .unwrap()
        .join(tid);
    fs::create_dir_all(dir.join("extract/v1/ExeFS")).unwrap();
    fs::write(
        dir.join("seed.json"),
        json!({"schema":1,"title_id":tid,"pkg_ver":"v1","versions":{"v1":{}}}).to_string(),
    )
    .unwrap();
    assert!(!plan(Android).reused_seed);
    for part in ["ExeFS/main", "RomFS.img"] {
        fs::write(dir.join("extract/v1").join(part), "fixture").unwrap();
    }
    assert!(plan(Android).reused_seed);
    assert!(!plan(WindowsX64).reused_seed);
    fs::write(input.join("patch.nsp"), "new").unwrap();
    assert!(!plan(Android).reused_seed);
    assert!(plan_from_source(Android, &req, &paths, &BuildSource::Missing, &tools).is_err());
}
