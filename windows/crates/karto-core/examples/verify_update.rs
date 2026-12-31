use karto_core::update::verify_tauri;

fn main() {
    let args = std::env::args().collect::<Vec<_>>();
    let bytes = std::fs::read(&args[1]).expect("read installer");
    verify_tauri(&bytes, &args[2], &args[3], &args[4]).expect("update signature and version");
}
