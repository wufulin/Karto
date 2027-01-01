// Prevents an extra console window on Windows release builds.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod commands;
mod coordinator;
mod runner;
mod runtime;
mod updates;

use commands::AppState;

fn main() {
    if std::env::args_os().nth(1).as_deref() == Some(std::ffi::OsStr::new("--karto-install-check")) {
        std::process::exit(i32::from(tauri::webview_version().is_err()));
    }
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_updater::Builder::new().build())
        .setup(|app| {
            use tauri::Manager;
            app.manage(AppState::discover(app.package_info().version.to_string()));
            Ok(())
        })
        .manage(updates::Updates::default())
        .invoke_handler(tauri::generate_handler![
            commands::get_app_snapshot,
            runtime::runtime_update,
            updates::desktop_update,
            updates::cancel_update,
            commands::set_ui_language,
            commands::set_game_favorite,
            commands::probe_host_and_toolchains,
            commands::probe_adb_devices,
            commands::available_engines_for_game,
            commands::compatibility_for_game,
            commands::import_dropped_paths,
            commands::import_prod_keys,
            commands::inspect_turnip_driver,
            commands::plan_export,
            commands::generate_and_backup_keystore,
            commands::import_keystore,
            commands::start_export_session,
            commands::cancel_export_session,
            commands::record_export_completion,
            commands::survey_game_storage,
            commands::free_storage_parts,
            commands::inspect_game_saves,
            commands::list_save_snapshots,
            commands::create_save_snapshot,
            commands::export_save_archive,
            commands::preview_save_archive,
            commands::restore_save_archive,
            commands::pull_phone_saves,
            commands::push_save_to_phone,
            commands::launch_game_on_phone,
            commands::launch_windows_game,
            commands::resolve_library_artwork,
            commands::match_game_artwork,
            commands::set_automatic_artwork_matching,
            commands::reveal_in_explorer,
        ])
        .run(tauri::generate_context!())
        .expect("error while running Karto Windows launcher");
}
