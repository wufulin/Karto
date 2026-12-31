fn main() {
    println!("cargo:rerun-if-env-changed=KARTO_BUILD_NUMBER");
    tauri_build::build();
}
