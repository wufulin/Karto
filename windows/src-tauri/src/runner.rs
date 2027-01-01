//! Real streaming build process runner with process-tree cancellation and Tauri event emission.

use karto_core::brand::PlatformTarget;
use karto_core::build_log::{self, BuildProgressUpdate, ExportFailureInfo, ExportMilestoneKind};
use karto_core::i18n::{t, tf};
use karto_core::windows_engines::PlannedCommand;
use serde::Serialize;
use std::fs;
use std::io::{BufRead, BufReader};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::Arc;
use tauri::{AppHandle, Emitter};

pub const BUILD_EVENT_CHANNEL: &str = "karto://build-event";

#[derive(Debug, Clone, Serialize)]
#[serde(
    tag = "event",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
pub enum BuildStreamEvent {
    Started {
        session_id: String,
        title_id: String,
        platform: PlatformTarget,
        summary: String,
    },
    Progress {
        session_id: String,
        title_id: String,
        platform: PlatformTarget,
        update: BuildProgressUpdate,
    },
    Completed {
        session_id: String,
        title_id: String,
        platform: PlatformTarget,
        output_dir: String,
    },
    Failed {
        session_id: String,
        title_id: String,
        platform: PlatformTarget,
        failure: ExportFailureInfo,
    },
    Cancelled {
        session_id: String,
        title_id: String,
        platform: PlatformTarget,
    },
}

pub struct RunGuard {
    _lease: crate::coordinator::Lease,
    is_running: Arc<AtomicBool>,
    active_pid: Arc<AtomicU32>,
}

impl Drop for RunGuard {
    fn drop(&mut self) {
        self.active_pid.store(0, Ordering::SeqCst);
        self.is_running.store(false, Ordering::SeqCst);
    }
}

#[derive(Default)]
pub struct ActiveBuildController {
    is_running: Arc<AtomicBool>,
    active_pid: Arc<AtomicU32>,
    cancelled: Arc<AtomicBool>,
}

impl ActiveBuildController {
    pub fn running(&self) -> bool {
        self.is_running.load(Ordering::SeqCst)
    }

    pub fn cancel(&self) -> bool {
        self.cancelled.store(true, Ordering::SeqCst);
        let pid = self.active_pid.load(Ordering::SeqCst);
        if pid == 0 {
            return self.is_running.load(Ordering::SeqCst);
        }
        terminate_process_tree(pid);
        true
    }

    pub fn reserve(&self) -> Result<RunGuard, String> {
        let lease = crate::coordinator::try_runtime_switch()?;
        if self
            .is_running
            .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
            .is_err()
        {
            return Err(t(
                "已有出包任务正在进行中，请先等待完成或取消",
                "An export job is already running. Wait for it to finish or cancel it first.",
            )
            .into());
        }
        self.cancelled.store(false, Ordering::SeqCst);
        Ok(RunGuard {
            _lease: lease,
            is_running: Arc::clone(&self.is_running),
            active_pid: Arc::clone(&self.active_pid),
        })
    }

    pub fn spawn_planned_queue(
        &self,
        guard: RunGuard,
        app: AppHandle,
        session_id: String,
        title_id: String,
        plans: Vec<PlannedCommand>,
        workspace: crate::runtime::Workspace,
    ) -> Result<(), String> {
        let active_pid = Arc::clone(&self.active_pid);
        let cancelled = Arc::clone(&self.cancelled);

        std::thread::Builder::new()
            .spawn(move || {
                let _guard = guard;
                let _workspace = workspace;
                for plan in plans {
                    if cancelled.load(Ordering::SeqCst) {
                        let _ = app.emit(
                            BUILD_EVENT_CHANNEL,
                            BuildStreamEvent::Cancelled {
                                session_id: session_id.clone(),
                                title_id: title_id.clone(),
                                platform: plan.platform,
                            },
                        );
                        break;
                    }
                    let ok = run_single_plan(
                        &app,
                        &session_id,
                        &title_id,
                        &plan,
                        &active_pid,
                        &cancelled,
                    );
                    if !ok {
                        break;
                    }
                }
            })
            .map_err(|err| err.to_string())?;
        Ok(())
    }
}

fn run_single_plan(
    app: &AppHandle,
    session_id: &str,
    title_id: &str,
    plan: &PlannedCommand,
    active_pid: &AtomicU32,
    cancelled: &AtomicBool,
) -> bool {
    let _ = fs::create_dir_all(&plan.output_dir);
    let _ = app.emit(
        BUILD_EVENT_CHANNEL,
        BuildStreamEvent::Started {
            session_id: session_id.to_string(),
            title_id: title_id.to_string(),
            platform: plan.platform,
            summary: plan.summary.clone(),
        },
    );

    let mut cmd = Command::new(&plan.executable);
    cmd.args(&plan.arguments)
        .current_dir(&plan.working_dir)
        .envs(&plan.env_overrides)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    let mut child = match cmd.spawn() {
        Ok(c) => c,
        Err(err) => {
            let logs = vec![tf(
                || format!("无法启动 {}：{err}", plan.executable),
                || format!("Failed to start {}: {err}", plan.executable),
            )];
            let failure = build_log::classify_failure(
                &logs,
                plan.platform,
                ExportMilestoneKind::CheckProfileAndExtract,
            );
            let _ = app.emit(
                BUILD_EVENT_CHANNEL,
                BuildStreamEvent::Failed {
                    session_id: session_id.to_string(),
                    title_id: title_id.to_string(),
                    platform: plan.platform,
                    failure,
                },
            );
            return false;
        }
    };

    active_pid.store(child.id(), Ordering::SeqCst);
    if cancelled.load(Ordering::SeqCst) {
        terminate_process_tree(child.id());
    }
    let mut logs: Vec<String> = Vec::new();
    let mut last_milestone = ExportMilestoneKind::CheckProfileAndExtract;

    // Drain stdout & stderr concurrently so Windows' 4 KiB pipe buffer can never deadlock
    let (tx, rx) = std::sync::mpsc::channel::<String>();
    let mut readers = Vec::new();
    if let Some(stdout) = child.stdout.take() {
        let tx_out = tx.clone();
        readers.push(std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                let _ = tx_out.send(line);
            }
        }));
    }
    if let Some(stderr) = child.stderr.take() {
        let tx_err = tx.clone();
        readers.push(std::thread::spawn(move || {
            for line in BufReader::new(stderr).lines().map_while(Result::ok) {
                let _ = tx_err.send(line);
            }
        }));
    }
    drop(tx);

    for line in rx {
        logs.push(line.clone());
        if let Some(update) = build_log::parse_line(&line, plan.platform) {
            if let Some(ms) = update.milestone {
                last_milestone = ms;
            }
            let _ = app.emit(
                BUILD_EVENT_CHANNEL,
                BuildStreamEvent::Progress {
                    session_id: session_id.to_string(),
                    title_id: title_id.to_string(),
                    platform: plan.platform,
                    update,
                },
            );
        }
    }
    for handle in readers {
        let _ = handle.join();
    }

    let status = child.wait();
    active_pid.store(0, Ordering::SeqCst);

    if cancelled.load(Ordering::SeqCst) {
        let _ = app.emit(
            BUILD_EVENT_CHANNEL,
            BuildStreamEvent::Cancelled {
                session_id: session_id.to_string(),
                title_id: title_id.to_string(),
                platform: plan.platform,
            },
        );
        return false;
    }

    match status {
        Ok(s) if s.success() => {
            if let Err(err) = crate::runtime::record(plan, title_id) {
                eprintln!("Karto runtime record: {err}");
            }
            let _ = app.emit(
                BUILD_EVENT_CHANNEL,
                BuildStreamEvent::Completed {
                    session_id: session_id.to_string(),
                    title_id: title_id.to_string(),
                    platform: plan.platform,
                    output_dir: plan.output_dir.clone(),
                },
            );
            true
        }
        _ => {
            let failure = build_log::classify_failure(&logs, plan.platform, last_milestone);
            let _ = app.emit(
                BUILD_EVENT_CHANNEL,
                BuildStreamEvent::Failed {
                    session_id: session_id.to_string(),
                    title_id: title_id.to_string(),
                    platform: plan.platform,
                    failure,
                },
            );
            false
        }
    }
}

fn terminate_process_tree(pid: u32) {
    #[cfg(target_os = "windows")]
    {
        let _ = Command::new("taskkill")
            .args(["/F", "/T", "/PID", &pid.to_string()])
            .status();
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = Command::new("kill")
            .args(["-TERM", &pid.to_string()])
            .status();
    }
}
