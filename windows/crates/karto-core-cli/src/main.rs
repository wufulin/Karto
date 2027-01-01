//! Thin cross-platform CLI exposing `karto-core` for CI parity verification and Windows W0/W1 checks.

use karto_core::brand::PlatformTarget;
use karto_core::catalog;
use karto_core::classifier::{group_dropped_paths, SwitchGeneration};
use karto_core::compat;
use karto_core::engine_layout;
use karto_core::keystore;
use karto_core::paths::KartoPaths;
use karto_core::prod_keys;
use karto_core::runtime::BuildSource;
use karto_core::save_adb;
use karto_core::save_vault::{self, SaveSlotKind};
use karto_core::toolchain;
use karto_core::turnip;
use karto_core::windows_engines::{self, WindowsEngineOption, WindowsExportRequest};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::ExitCode;

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    let Some(cmd) = args.first().map(String::as_str) else {
        eprintln!("Usage: karto-core-cli <stamp-key|probe|classify|validate-keys|plan-export|compat|compat-summary|runtime> [args...]");
        return ExitCode::from(2);
    };

    let paths = KartoPaths::resolved();
    let host =
        if cfg!(target_os = "macos") && matches!(cmd, "compat" | "compat-summary" | "runtime") {
            karto_core::runtime::MAC
        } else {
            karto_core::runtime::WINDOWS
        };
    let explicit = match cmd {
        "probe" => args.get(1),
        "plan-export" => args.get(3),
        _ => None,
    };
    let source = if let Some(repo) = explicit {
        BuildSource::Development(repo.into())
    } else if matches!(
        cmd,
        "probe" | "plan-export" | "compat" | "compat-summary" | "runtime"
    ) {
        match BuildSource::resolve(&paths, host, env!("CARGO_PKG_VERSION")) {
            Ok(s) => s,
            Err(e)
                if paths
                    .root
                    .join("runtimes")
                    .join(host)
                    .join("active.json")
                    .exists()
                    || matches!(cmd, "runtime" | "plan-export") =>
            {
                eprintln!("{e}");
                return ExitCode::FAILURE;
            }
            Err(_) => BuildSource::Missing,
        }
    } else {
        BuildSource::Missing
    };
    if matches!(
        cmd,
        "compat" | "compat-summary" | "probe" | "plan-export" | "runtime"
    ) {
        if let Err(e) = source.select_catalog() {
            eprintln!("{e}");
            return ExitCode::FAILURE;
        }
    }
    match cmd {
        "runtime" => {
            if let BuildSource::Managed(s) = &source {
                println!("{}", serde_json::to_string_pretty(s).unwrap());
            } else {
                println!(
                    "{}",
                    serde_json::to_string_pretty(&source.inspect()).unwrap()
                );
            }
            ExitCode::SUCCESS
        }
        "compat" => {
            let Some(tid) = args.get(1) else {
                eprintln!("Usage: karto-core-cli compat <title-id>");
                return ExitCode::from(2);
            };
            let matrix = compat::matrix_for(tid);
            println!("{}", serde_json::to_string_pretty(&matrix).unwrap());
            ExitCode::SUCCESS
        }
        "compat-summary" => {
            let s = compat::summary();
            println!("{}", serde_json::to_string_pretty(&s).unwrap());
            ExitCode::SUCCESS
        }
        "stamp-key" => {
            let Some(repo) = args
                .get(1)
                .map(PathBuf::from)
                .or_else(|| env::var_os("KARTO_REPO_ROOT").map(PathBuf::from))
            else {
                eprintln!("Usage: karto-core-cli stamp-key <repo>");
                return ExitCode::from(2);
            };
            match engine_layout::stamp_key(&repo) {
                Ok(key) => {
                    println!("{key}");
                    ExitCode::SUCCESS
                }
                Err(err) => {
                    eprintln!("stamp-key failed: {err}");
                    ExitCode::FAILURE
                }
            }
        }
        "probe" => {
            let eng = match args.get(2).map(String::as_str) {
                Some("totk") | Some("totk-pc-recomp") => WindowsEngineOption::TotkPcRecomp,
                Some("mkw") | Some("mkw-recomp") => WindowsEngineOption::MkwRecomp,
                _ => WindowsEngineOption::DroidplayX64,
            };
            let paths = KartoPaths::resolved();
            let report = toolchain::probe_source(
                &paths,
                &source,
                true,
                true,
                Some(eng),
            );
            println!("{}", serde_json::to_string_pretty(&report).unwrap());
            ExitCode::SUCCESS
        }
        "classify" => {
            let inputs: Vec<PathBuf> = args[1..].iter().map(PathBuf::from).collect();
            let groups = group_dropped_paths(&inputs);
            println!("{}", serde_json::to_string_pretty(&groups).unwrap());
            ExitCode::SUCCESS
        }
        "validate-keys" => {
            let Some(path) = args.get(1) else {
                eprintln!("Usage: karto-core-cli validate-keys <path/to/prod.keys>");
                return ExitCode::from(2);
            };
            let res = prod_keys::validate_file(Path::new(path));
            println!("{}", serde_json::to_string_pretty(&res).unwrap());
            if res.is_valid {
                ExitCode::SUCCESS
            } else {
                ExitCode::FAILURE
            }
        }
        "inspect-turnip" => {
            let Some(path) = args.get(1) else {
                eprintln!("Usage: karto-core-cli inspect-turnip <path/to/turnip.adpkg.zip|.so>");
                return ExitCode::from(2);
            };
            match turnip::inspect_turnip_driver(Path::new(path)) {
                Ok(info) => {
                    println!("{}", serde_json::to_string_pretty(&info).unwrap());
                    ExitCode::SUCCESS
                }
                Err(err) => {
                    eprintln!("inspect-turnip failed: {err}");
                    ExitCode::FAILURE
                }
            }
        }
        "plan-export" => {
            let title_id = args.get(1).cloned().unwrap_or_else(|| "0100A3501946E000".into());
            let input = args.get(2).cloned().unwrap_or_else(|| "D:\\Dumps\\Game".into());
            let gen = if title_id.starts_with("0400") {
                SwitchGeneration::Switch2
            } else {
                SwitchGeneration::Switch1
            };
            let paths = KartoPaths::resolved();
            let report = toolchain::probe_source(&paths, &source, true, true, None);
            let req = WindowsExportRequest {
                title_id: title_id.clone(),
                display_name: format!("Game-{title_id}"),
                source_path: input,
                switch_generation: gen,
                requires_prod_keys: gen == SwitchGeneration::Switch1,
                platforms: vec![PlatformTarget::WindowsX64, PlatformTarget::Android],
                windows_engine: windows_engines::default_windows_engine(&title_id, gen),
                android_export_only: true,
                android_external_romfs: true,
                android_turnip_driver_path: None,
                target_device_serial: None,
                target_device_name: None,
                export_root_dir: None,
                experimental_build: false,
            };
            let win_plan = windows_engines::plan_from_source(
                PlatformTarget::WindowsX64,
                &req,
                &paths,
                &source,
                &report.resolved,
            )
            .ok();
            let android_plan = windows_engines::plan_from_source(
                PlatformTarget::Android,
                &req,
                &paths,
                &source,
                &report.resolved,
            )
            .ok();
            let payload = serde_json::json!({
                "titleId": title_id,
                "windowsPlan": win_plan,
                "androidPlan": android_plan,
            });
            println!("{}", serde_json::to_string_pretty(&payload).unwrap());
            ExitCode::SUCCESS
        }
        "import" => {
            let paths = KartoPaths::resolved();
            let _ = paths.ensure_base_dirs();
            let mut game_inputs = Vec::new();
            for raw in &args[1..] {
                let p = PathBuf::from(raw);
                let is_keys = p
                    .file_name()
                    .and_then(|s| s.to_str())
                    .is_some_and(|n| n.eq_ignore_ascii_case("prod.keys"));
                if is_keys && p.is_file() {
                    let res = prod_keys::validate_file(&p);
                    if !res.is_valid {
                        eprintln!("Invalid prod.keys: {:?}", res.failure_reason);
                        return ExitCode::FAILURE;
                    }
                    let _ = fs::create_dir_all(paths.keys_dir());
                    if let Err(e) = fs::copy(&p, paths.prod_keys_file()) {
                        eprintln!("Failed copying prod.keys: {e}");
                        return ExitCode::FAILURE;
                    }
                } else {
                    game_inputs.push(p);
                }
            }
            let groups = group_dropped_paths(&game_inputs);
            match catalog::upsert_grouped_games(&paths, &groups) {
                Ok(entries) => {
                    println!("{}", serde_json::to_string_pretty(&entries).unwrap());
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("import failed: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        "keystore-setup" => {
            let Some(backup_dir) = args.get(1) else {
                eprintln!("Usage: karto-core-cli keystore-setup <backup-dir>");
                return ExitCode::from(2);
            };
            let paths = KartoPaths::resolved();
            match keystore::generate_and_backup(&paths, Path::new(backup_dir), Some("W1 实机验收备份")) {
                Ok(st) => {
                    println!("{}", serde_json::to_string_pretty(&st).unwrap());
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("keystore-setup failed: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        "record-export" => {
            if args.len() < 4 {
                eprintln!("Usage: karto-core-cli record-export <title-id> <windows|android> <output-dir>");
                return ExitCode::from(2);
            }
            let tid = &args[1];
            let plat = match args[2].as_str() {
                "windows" | "windowsX64" => PlatformTarget::WindowsX64,
                "android" => PlatformTarget::Android,
                other => {
                    eprintln!("Unsupported platform: {other}");
                    return ExitCode::from(2);
                }
            };
            let paths = KartoPaths::resolved();
            match catalog::record_export_artifact(&paths, tid, plat, Path::new(&args[3])) {
                Ok(entries) => {
                    println!("{}", serde_json::to_string_pretty(&entries).unwrap());
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("record-export failed: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        "save-inspect" => {
            let Some(tid) = args.get(1) else {
                eprintln!("Usage: karto-core-cli save-inspect <title-id>");
                return ExitCode::from(2);
            };
            let paths = KartoPaths::resolved();
            let dev = save_adb::first_connected_device(&paths);
            match save_adb::inspect_game_saves(&paths, tid, dev.as_ref()) {
                Ok(ov) => {
                    println!("{}", serde_json::to_string_pretty(&ov).unwrap());
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("save-inspect failed: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        "save-export" => {
            if args.len() < 4 {
                eprintln!("Usage: karto-core-cli save-export <title-id> <droidplay> <dest.zip> [game-title]");
                return ExitCode::from(2);
            }
            let Some(slot) = parse_slot(&args[2]) else {
                eprintln!("Unsupported slot: {} (expected droidplay)", args[2]);
                return ExitCode::from(2);
            };
            let paths = KartoPaths::resolved();
            let title = args.get(4).map(String::as_str).unwrap_or(&args[1]);
            match save_vault::pack_slot_to_archive(&paths, &args[1], title, slot, Path::new(&args[3])) {
                Ok(n) => {
                    println!("{}", serde_json::json!({ "exportedFiles": n, "archivePath": args[3] }));
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("save-export failed: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        "save-preview" => {
            if args.len() < 3 {
                eprintln!("Usage: karto-core-cli save-preview <title-id> <archive.zip>");
                return ExitCode::from(2);
            }
            match save_vault::preview_archive(Path::new(&args[2]), &args[1]) {
                Ok(p) => {
                    println!("{}", serde_json::to_string_pretty(&p).unwrap());
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("save-preview failed: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        "save-restore" => {
            if args.len() < 4 {
                eprintln!("Usage: karto-core-cli save-restore <title-id> <droidplay> <archive.zip> [game-title]");
                return ExitCode::from(2);
            }
            let Some(slot) = parse_slot(&args[2]) else {
                eprintln!("Unsupported slot: {} (expected droidplay)", args[2]);
                return ExitCode::from(2);
            };
            let paths = KartoPaths::resolved();
            let title = args.get(4).map(String::as_str).unwrap_or(&args[1]);
            match save_vault::restore_archive_to_slot(&paths, &args[1], title, Path::new(&args[3]), slot) {
                Ok(r) => {
                    println!("{}", serde_json::to_string_pretty(&r).unwrap());
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("save-restore failed: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        "save-pull-phone" => {
            if args.len() < 3 {
                eprintln!("Usage: karto-core-cli save-pull-phone <title-id> <serial>");
                return ExitCode::from(2);
            }
            let paths = KartoPaths::resolved();
            match save_adb::pull_phone_saves(&paths, &args[2], &args[1]) {
                Ok(r) => {
                    println!("{}", serde_json::to_string_pretty(&r).unwrap());
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("save-pull-phone failed: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        "save-push-phone" => {
            if args.len() < 4 {
                eprintln!("Usage: karto-core-cli save-push-phone <title-id> <droidplay|archive.zip> <serial>");
                return ExitCode::from(2);
            }
            let paths = KartoPaths::resolved();
            let res = if let Some(slot) = parse_slot(&args[2]) {
                save_adb::push_slot_to_phone(&paths, &args[1], &args[1], slot, &args[3])
            } else {
                save_adb::push_archive_to_phone(&paths, Path::new(&args[2]), &args[1], &args[3])
            };
            match res {
                Ok(r) => {
                    println!("{}", serde_json::to_string_pretty(&r).unwrap());
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("save-push-phone failed: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        "catalog-roundtrip" => {
            let Some(catalog_path) = args.get(1) else {
                eprintln!("Usage: karto-core-cli catalog-roundtrip <catalog.json> [--set-windows-exe <TID> <path>]");
                return ExitCode::from(2);
            };
            let raw = match fs::read_to_string(catalog_path) {
                Ok(s) => s,
                Err(e) => {
                    eprintln!("Failed reading catalog: {e}");
                    return ExitCode::FAILURE;
                }
            };
            let mut entries: Vec<catalog::GameCatalogEntry> = match serde_json::from_str(&raw) {
                Ok(v) => v,
                Err(e) => {
                    eprintln!("Failed decoding catalog: {e}");
                    return ExitCode::FAILURE;
                }
            };
            if args.get(2).map(String::as_str) == Some("--set-windows-exe") {
                if let (Some(tid), Some(exe_path)) = (args.get(3), args.get(4)) {
                    if let Some(entry) = entries.iter_mut().find(|e| e.title_id.eq_ignore_ascii_case(tid)) {
                        entry.windows_exe_path = Some(exe_path.clone());
                        if !entry.exported_platforms.contains(&PlatformTarget::WindowsX64) {
                            entry.exported_platforms.push(PlatformTarget::WindowsX64);
                        }
                    }
                }
            }
            let out_json = match serde_json::to_string_pretty(&entries) {
                Ok(s) => s + "\n",
                Err(e) => {
                    eprintln!("Failed encoding catalog: {e}");
                    return ExitCode::FAILURE;
                }
            };
            if let Err(e) = fs::write(catalog_path, &out_json) {
                eprintln!("Failed writing catalog: {e}");
                return ExitCode::FAILURE;
            }
            print!("{out_json}");
            ExitCode::SUCCESS
        }
        other => {
            eprintln!("Unknown subcommand: {other}");
            ExitCode::from(2)
        }
    }
}

fn parse_slot(raw: &str) -> Option<SaveSlotKind> {
    match raw.to_ascii_lowercase().as_str() {
        "droidplay" | "droidplayshared" | "droidplay-x64" | "dm" => Some(SaveSlotKind::DroidplayShared),
        _ => None,
    }
}
