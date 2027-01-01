//! Presence, not mutex ownership, is the lease. This lets the planning thread
//! move its handle into the queue and lets NSIS pin it in a helper process.
use karto_core::{
    brand,
    i18n::t,
    update::{install::Pending, Error, Result as UpdateResult},
};
use std::path::{Path, PathBuf};

#[cfg(windows)]
pub struct Lease {
    _handle: std::os::windows::io::OwnedHandle,
}

#[cfg(windows)]
fn acquire(name: &str) -> UpdateResult<Lease> {
    use std::os::windows::io::{FromRawHandle, OwnedHandle};
    use windows_sys::Win32::{
        Foundation::{GetLastError, ERROR_ALREADY_EXISTS},
        System::Threading::CreateMutexW,
    };
    let wide: Vec<_> = name.encode_utf16().chain([0]).collect();
    // SAFETY: wide is terminated, no security attributes or inherited handle.
    // Read last error before any other Windows call, even on success.
    let (handle, code) = unsafe {
        let h = CreateMutexW(std::ptr::null(), 0, wide.as_ptr());
        (h, GetLastError())
    };
    if handle.is_null() {
        return Err(Error::System);
    }
    // SAFETY: CreateMutexW returns one independently owned handle per call.
    let handle = unsafe { OwnedHandle::from_raw_handle(handle) };
    if code == ERROR_ALREADY_EXISTS {
        return Err(Error::Busy);
    }
    Ok(Lease { _handle: handle })
}

#[cfg(not(windows))]
pub struct Lease;
#[cfg(not(windows))]
fn acquire(_: &str) -> UpdateResult<Lease> {
    Err(Error::Unsupported)
}

pub(crate) fn default_updates() -> UpdateResult<PathBuf> {
    let local = std::env::var_os("LOCALAPPDATA").ok_or(Error::State)?;
    Ok(PathBuf::from(local)
        .join(brand::DATA_DIR_NAME)
        .join("updates"))
}

pub(crate) fn try_exclusive() -> UpdateResult<Lease> {
    acquire(&format!(
        r"Global\{}.session",
        brand::WINDOWS_LAUNCHER_APP_ID
    ))
}

fn check_gap(dir: &Path) -> UpdateResult<()> {
    if Pending::load(dir)?.is_some_and(|p| p.waiting(chrono::Utc::now().timestamp())) {
        return Err(Error::Busy);
    }
    Ok(())
}

pub(crate) fn try_session() -> UpdateResult<Lease> {
    let lease = try_exclusive()?;
    check_gap(&default_updates()?)?;
    Ok(lease)
}

pub fn try_runtime_switch() -> Result<Lease, String> {
    try_session().map_err(|e| {
        match e {
            Error::Busy => t(
                "出包、安装或运行时切换正在进行，请稍后重试。",
                "An export, install or runtime switch is in progress. Try again later.",
            ),
            _ => t(
                "请先检查更新目录和安装记录。",
                "Check the updates folder and install record first.",
            ),
        }
        .into()
    })
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;
    use std::process::Command;

    #[test]
    fn another_instance() {
        if let Ok(dir) = std::env::var("KARTO_TEST_CRASH") {
            let _lease = acquire(&std::env::var("KARTO_TEST_MUTEX").unwrap()).unwrap();
            let p = Pending {
                transaction: "a".repeat(32),
                source: "1.0.0".into(),
                source_build: 10000,
                target: "1.1.0".into(),
                build: 10001,
                installer: "nsis".into(),
                sha256: "b".repeat(64),
                started: chrono::Utc::now().timestamp(),
                phase: karto_core::update::install::Phase::Launching,
            };
            p.persist(Path::new(&dir)).unwrap();
            std::process::exit(23); // no Rust destructors, just like a successful handoff
        }
        if let Ok(name) = std::env::var("KARTO_TEST_MUTEX") {
            assert!(acquire(&name).is_err());
        }
    }

    #[test]
    fn parent_exit_leaves_bounded_reservation_until_takeover() {
        let dir = tempfile::tempdir().unwrap();
        let name = format!(r"Local\karto-crash-{}", std::process::id());
        let status = Command::new(std::env::current_exe().unwrap())
            .env("KARTO_TEST_MUTEX", &name)
            .env("KARTO_TEST_CRASH", dir.path())
            .args(["--exact", "coordinator::tests::another_instance"])
            .status()
            .unwrap();
        assert_eq!(status.code(), Some(23));
        let _lease = acquire(&name).unwrap();
        assert_eq!(check_gap(dir.path()), Err(Error::Busy));
        let mut record = Pending::load(dir.path()).unwrap().unwrap();
        record.started -= 121;
        record.persist(dir.path()).unwrap();
        check_gap(dir.path()).unwrap();
    }

    #[test]
    fn competing_queue_and_switch_have_one_winner() {
        use std::sync::{Arc, Barrier};
        let gate = Arc::new(Barrier::new(8));
        let workers: Vec<_> = (0..8)
            .map(|_| {
                let gate = gate.clone();
                std::thread::spawn(move || {
                    let name = format!(r"Local\karto-race-{}", std::process::id());
                    gate.wait();
                    let lease = acquire(&name);
                    gate.wait();
                    lease.is_ok()
                })
            })
            .collect();
        assert_eq!(
            workers
                .into_iter()
                .map(|t| t.join().unwrap())
                .filter(|&ok| ok)
                .count(),
            1
        );
    }

    #[test]
    fn session_spans_planning_thread_gaps_and_children() {
        let name = format!(r"Local\karto-test-{}", std::process::id());
        let lease = acquire(&name).unwrap();
        assert!(acquire(&name).is_err());
        let other = name.clone();
        std::thread::spawn(move || {
            for _ in 0..2 {
                assert!(Command::new(std::env::current_exe().unwrap())
                    .env("KARTO_TEST_MUTEX", &other)
                    .args(["--exact", "coordinator::tests::another_instance"])
                    .status()
                    .unwrap()
                    .success());
                assert!(acquire(&other).is_err());
            }
            drop(lease);
        })
        .join()
        .unwrap();
        assert!(acquire(&name).is_ok());
    }
}
