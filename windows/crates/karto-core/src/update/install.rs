//! Crash-safe receipt shared with the signed NSIS bootstrap. No paths or commands.
use super::{digest, read, save, Client, Error, Result, Target};
use serde::{Deserialize, Serialize};
use std::path::Path;

pub const FILE: &str = "pending-install.json";

#[derive(Serialize, Deserialize, PartialEq, Debug)]
#[serde(rename_all = "camelCase")]
pub enum Phase {
    Launching,
    Applying,
    Installed,
    Failed,
    Cancelled,
}

#[derive(Serialize, PartialEq, Debug, Clone, Copy)]
#[serde(rename_all = "camelCase")]
pub enum Outcome {
    Active,
    Failed,
    Cancelled,
    Success,
}

#[derive(Serialize, Deserialize, PartialEq, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Pending {
    pub transaction: String,
    pub source: String,
    pub source_build: u64,
    pub target: String,
    pub build: u64,
    pub installer: String,
    pub sha256: String,
    pub started: i64,
    pub phase: Phase,
}

impl Pending {
    pub fn new(client: &Client, target: &Target, transaction: String, started: i64) -> Self {
        Self {
            transaction,
            source: client.version.to_string(),
            source_build: client.build,
            target: target.version.clone(),
            build: target.build,
            installer: target.file.installer_type.clone(),
            sha256: target.file.sha256.clone(),
            started,
            phase: Phase::Launching,
        }
    }

    pub fn persist(&self, dir: &Path) -> Result<()> {
        save(dir, FILE, self)
    }

    pub fn load(dir: &Path) -> Result<Option<Self>> {
        let receipt = read::<Self>(dir, FILE)?;
        if let Some(p) = &receipt {
            let source = semver::Version::parse(&p.source).map_err(|_| Error::State)?;
            let target = semver::Version::parse(&p.target).map_err(|_| Error::State)?;
            if p.installer != "nsis"
                || !digest(&p.sha256)
                || p.transaction.len() != 32
                || !p.transaction.bytes().all(|b| b.is_ascii_hexdigit())
                || !target.cmp_precedence(&source).is_gt()
                || p.source_build >= p.build
            {
                return Err(Error::State);
            }
        }
        Ok(receipt)
    }

    // Called only after acquiring the OS lease. A live NSIS process pins it.
    pub fn waiting(&self, now: i64) -> bool {
        self.phase == Phase::Launching && (0..=120).contains(&now.saturating_sub(self.started))
    }

    pub fn outcome(&self, version: &str, build: u64, healthy_nsis: bool) -> Outcome {
        match self.phase {
            Phase::Installed if healthy_nsis && version == self.target && build == self.build => {
                Outcome::Success
            }
            Phase::Cancelled => Outcome::Cancelled,
            _ => Outcome::Failed,
        }
    }
}
