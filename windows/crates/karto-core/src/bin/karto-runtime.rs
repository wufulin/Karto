//! Embedded macOS validator. No network access, no activation command, no arbitrary executable.
use karto_core::runtime::{self, Failure, Store, MAC};
use std::{
    env, fs,
    path::{Path, PathBuf},
};

fn run() -> runtime::Result<serde_json::Value> {
    let args: Vec<String> = env::args().skip(1).collect();
    let arg = |n: usize| args.get(n).map(String::as_str).ok_or(Failure::Invalid);
    let store = Store::installed(Path::new(arg(0)?), MAC, arg(1)?)?;
    let feed = || -> runtime::Result<Vec<u8>> {
        let file = PathBuf::from(arg(3)?);
        if fs::metadata(&file)?.len() > 1024 * 1024 {
            return Err(Failure::Invalid);
        }
        Ok(fs::read(file)?)
    };
    let value = match arg(2)? {
        "check" => serde_json::to_value(store.check(&feed()?)?)?,
        "stage" => serde_json::to_value(store.stage(&feed()?, arg(4)?)?)?,
        "proposal" => serde_json::to_value(store.proposal(&feed()?, arg(4)?)?)?,
        "current" => serde_json::to_value(store.current(false)?)?,
        "work" => serde_json::to_value(store.current(true)?)?,
        "rollback" => serde_json::to_value(store.rollback()?)?,
        _ => return Err(Failure::Invalid),
    };
    Ok(value)
}

fn main() {
    match run() {
        Ok(v) => println!("{v}"),
        Err(e) => {
            eprintln!("{e}");
            std::process::exit(if matches!(e, Failure::Incompatible) {
                2
            } else {
                1
            });
        }
    }
}
