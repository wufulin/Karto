//! Shared by Tauri, the CLI and the macOS bundle's non-UI validator.
//! Only the native host holding its operation lease may commit a proposed pointer.
mod archive;
pub use archive::probe;
mod catalog;
pub mod seed;
mod source;
pub use source::BuildSource;

use crate::update::{self, decode, digest, hash, Envelope, Keys};
use chrono::{DateTime, Utc};
use semver::Version;
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeSet,
    fs,
    io::{Read, Write},
    path::{Path, PathBuf},
};

pub const MAC: &str = "macos-arm64";
pub const WINDOWS: &str = "windows-x64";
const ROLES: [&str; 3] = ["runtimeChannel", "runtimeArchive", "catalogArchive"];
pub type Result<T> = std::result::Result<T, Failure>;

#[derive(Debug, thiserror::Error)]
pub enum Failure {
    #[error("Runtime channel is disabled")]
    Disabled,
    #[error("Invalid runtime signature, channel or archive")]
    Invalid,
    #[error("Runtime changed, paused or revoked")]
    Changed,
    #[error("Update the launcher first")]
    Incompatible,
    #[error("Download or repair the Karto runtime")]
    Missing,
    #[error("Runtime state is unavailable")]
    State,
    #[error("Runtime self-test failed")]
    Probe,
    #[error(transparent)]
    Io(#[from] std::io::Error),
    #[error(transparent)]
    Zip(#[from] zip::result::ZipError),
    #[error(transparent)]
    Json(#[from] serde_json::Error),
}
use Failure::*;

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Archive {
    pub url: String,
    pub sha256: String,
    pub size: usize,
    key_id: String,
    signature: String,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Target {
    host: String,
    targets: Vec<String>,
    min_launcher_version: String,
    protocol_version: u32,
    pub runtime_version: String,
    pub catalog_version: String,
    pub cache_format: u32,
    pub engine_id: String,
    pub stamp_key: String,
    engine: Archive,
    resources: Archive,
    catalog: Archive,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Feed {
    schema_version: u32,
    channel: String,
    revision: u64,
    issued_at: DateTime<Utc>,
    expires_at: DateTime<Utc>,
    host: String,
    state: String,
    target: Option<Target>,
    revoked_sha256: BTreeSet<String>,
}

#[derive(Serialize, Deserialize, Debug, Clone)]
#[serde(rename_all = "camelCase")]
pub struct Offer {
    pub id: String,
    pub target: Target,
    pub missing: Vec<Archive>,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    pub root: PathBuf,
    pub launcher_version: String,
    pub runtime_version: String,
    pub catalog_version: String,
    pub cache_format: u32,
    pub engine_id: String,
    pub stamp_key: String,
    pub patch_count: usize,
}

#[derive(Serialize, Deserialize, Default, Debug, Clone)]
pub struct Pointer {
    pub active: String,
    pub previous: Option<String>,
    // Keep the component high-water mark even after a local rollback.
    highest: String,
}

#[derive(Serialize, Debug)]
pub struct Selection {
    pub pointer: Pointer,
    pub snapshot: Snapshot,
    pub recovered: bool,
    pub observation: String,
    #[serde(rename = "validUntil")]
    pub valid_until: Option<i64>,
}

pub struct Store {
    pub dir: PathBuf,
    host: &'static str,
    launcher: Version,
    keys: Keys,
}

fn stable(s: &str) -> Result<Version> {
    Version::parse(s)
        .ok()
        .filter(|v| v.pre.is_empty() && v.build.is_empty())
        .ok_or(Invalid)
}
fn limited(path: &Path, limit: usize) -> Result<Vec<u8>> {
    let mut data = vec![];
    fs::File::open(path)?
        .take(limit as u64 + 1)
        .read_to_end(&mut data)?;
    if data.len() > limit {
        return Err(Invalid);
    }
    Ok(data)
}

impl Target {
    fn parts(&self) -> [(&str, &Archive); 3] {
        [
            ("engine", &self.engine),
            ("resources", &self.resources),
            ("catalog", &self.catalog),
        ]
    }
    fn check(&self, store: &Store, revoked: &BTreeSet<String>) -> Result<()> {
        let targets: &[&str] = if store.host == MAC {
            &["mac", "android", "ios"]
        } else {
            &["windows", "android"]
        };
        if self.host != store.host
            || self.targets != targets
            || !digest(&self.stamp_key)
            || self.engine_id.len() != 53
            || !self.engine_id.is_ascii()
            || !self.engine_id[..40]
                .bytes()
                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
            || self.engine_id[40..] != format!("-{}", &self.stamp_key[..12])
        {
            return Err(Invalid);
        }
        if self.protocol_version != 1
            || self.cache_format != 1
            || store.launcher < stable(&self.min_launcher_version)?
        {
            return Err(Incompatible);
        }
        stable(&self.runtime_version)?;
        stable(&self.catalog_version)?;
        for (name, a) in self.parts() {
            let version = if name == "catalog" {
                &self.catalog_version
            } else {
                &self.runtime_version
            };
            if !digest(&a.sha256)
                || a.size == 0
                || a.size > update::MAX_FILE
                || a.url
                    != format!(
                        "{}{version}/{}-{name}-{}.zip",
                        update::RELEASE,
                        self.host,
                        a.sha256
                    )
            {
                return Err(Invalid);
            }
            if revoked.contains(&a.sha256) {
                return Err(Changed);
            }
        }
        Ok(())
    }
    fn id(&self) -> String {
        hash(&serde_json::to_vec(self).unwrap())
    }
    fn accepts(&self, old: &Self) -> Result<()> {
        let runtime = stable(&self.runtime_version)?;
        let catalog = stable(&self.catalog_version)?;
        if runtime < stable(&old.runtime_version)?
            || catalog < stable(&old.catalog_version)?
            || (self.runtime_version == old.runtime_version
                && (self.engine.sha256 != old.engine.sha256
                    || self.resources.sha256 != old.resources.sha256
                    || self.stamp_key != old.stamp_key
                    || self.engine_id != old.engine_id
                    || self.cache_format != old.cache_format))
            || (self.catalog_version == old.catalog_version
                && self.catalog.sha256 != old.catalog.sha256)
        {
            return Err(Changed);
        }
        Ok(())
    }
}

// Tauri wraps its key in a Minisign public-key file. Compare the key bytes,
// excluding the comment, algorithm tag and eight-byte key identifier.
fn public_bytes(role: &str, value: &str) -> Result<[u8; 32]> {
    let raw = decode(value).map_err(|_| Invalid)?;
    if role == "tauri" {
        let text = std::str::from_utf8(&raw).map_err(|_| Invalid)?;
        let packet = decode(text.lines().nth(1).ok_or(Invalid)?).map_err(|_| Invalid)?;
        return packet
            .get(10..)
            .ok_or(Invalid)?
            .try_into()
            .map_err(|_| Invalid);
    }
    raw.try_into().map_err(|_| Invalid)
}

impl Store {
    pub fn installed(data: &Path, host: &'static str, launcher: &str) -> Result<Self> {
        let keys: Keys = serde_json::from_str(include_str!(
            "../../../../../frontend/Sources/KartoCore/Resources/runtime-keys.json"
        ))?;
        Self::new(data, host, launcher, keys)
    }
    fn new(data: &Path, host: &'static str, launcher: &str, keys: Keys) -> Result<Self> {
        if !matches!(host, MAC | WINDOWS)
            || keys.len() != 3
            || ROLES
                .iter()
                .any(|r| keys.get(*r).is_none_or(|g| g.is_empty()))
        {
            return Err(Disabled);
        }
        let mut seen = BTreeSet::new();
        for (role, group) in update::keys() {
            for key in group.values() {
                seen.insert(public_bytes(&role, key)?);
            }
        }
        for (id, key) in keys.values().flatten() {
            if id.is_empty() || !seen.insert(public_bytes("runtime", key)?) {
                return Err(Invalid);
            }
        }
        Ok(Self {
            dir: data.join("runtimes").join(host),
            host,
            launcher: Version::parse(launcher).map_err(|_| Incompatible)?,
            keys,
        })
    }
    pub fn feed_url(&self) -> String {
        format!(
            "https://wufulin.github.io/Karto/updates/v1/runtime-{}.json",
            self.host
        )
    }
    fn signed(&self, raw: &[u8]) -> Result<(Feed, String)> {
        if raw.len() > update::META_LIMIT {
            return Err(Invalid);
        }
        let envelope: Envelope = serde_json::from_slice(raw)?;
        let payload = decode(envelope.payload.as_deref().ok_or(Invalid)?).map_err(|_| Invalid)?;
        envelope
            .verify(&self.keys, ROLES[0], &payload)
            .map_err(|_| Invalid)?;
        let feed: Feed = serde_json::from_slice(&payload)?;
        if feed.host != self.host
            || feed.schema_version != 1
            || feed.channel != "stable"
            || feed.revision == 0
            || !matches!(feed.state.as_str(), "active" | "paused" | "revoked")
            || (feed.state == "active") != feed.target.is_some()
            || (feed.state == "revoked" && feed.revoked_sha256.is_empty())
            || !feed.revoked_sha256.iter().all(|s| digest(s))
        {
            return Err(Invalid);
        }
        Ok((feed, hash(&payload)))
    }
    fn observed(&self) -> Result<(Feed, String)> {
        self.signed(&limited(
            &self.dir.join("observed.json"),
            update::META_LIMIT,
        )?)
    }
    // Serializes the revision record only. Activation still requires the host lease.
    fn lock_revision(&self, create: bool) -> Result<fs::File> {
        // Windows LockFileEx cannot lock an append-only handle.
        let file = fs::File::options()
            .write(true)
            .create(create)
            .truncate(false)
            .open(self.dir.join("observed.lock"))?;
        fs2::FileExt::try_lock_exclusive(&file).map_err(|e| {
            if e.raw_os_error() == fs2::lock_contended_error().raw_os_error() {
                State
            } else {
                Io(e)
            }
        })?;
        Ok(file)
    }
    pub fn check(&self, raw: &[u8]) -> Result<Offer> {
        let (feed, sha) = self.signed(raw)?;
        let now = Utc::now();
        if feed.issued_at > now
            || feed.expires_at <= now
            || feed.expires_at - feed.issued_at > chrono::Duration::days(7)
        {
            return Err(Invalid);
        }
        fs::create_dir_all(&self.dir)?;
        let writer = self.lock_revision(true)?;
        if self.dir.join("observed.json").try_exists()? {
            let (prev, old_sha) = self.observed()?;
            if feed.revision < prev.revision
                || (feed.revision == prev.revision && sha != old_sha)
                || !prev.revoked_sha256.is_subset(&feed.revoked_sha256)
            {
                return Err(Changed);
            }
        } else if self.dir.join("active.json").try_exists()? {
            return Err(State);
        }
        let mut file = tempfile::NamedTempFile::new_in(&self.dir)?;
        file.write_all(raw)?;
        file.as_file().sync_all()?;
        file.persist(self.dir.join("observed.json"))
            .map_err(|_| State)?;
        for revoked in &feed.revoked_sha256 {
            let path = self.dir.join(revoked);
            if path.is_file() {
                fs::remove_file(path)?;
            }
        }
        drop(writer);
        let target = feed.target.ok_or(Changed)?;
        target.check(self, &feed.revoked_sha256)?;
        if let Some(ptr) = self.pointer()? {
            // A fresh signed copy of the identical target can repair lost metadata.
            if target.id() != ptr.highest {
                target.accepts(&self.saved(&ptr.highest)?)?;
            }
        }
        let missing = target
            .parts()
            .into_iter()
            .filter(|(name, a)| self.bytes(name, a).is_err())
            .map(|(_, a)| a.clone())
            .collect();
        Ok(Offer {
            id: target.id(),
            target,
            missing,
        })
    }
    pub fn cache_download(&self, offer: &Offer, part: &Archive, bytes: &[u8]) -> Result<()> {
        let (name, _) = offer
            .target
            .parts()
            .into_iter()
            .find(|(_, a)| *a == part)
            .ok_or(Invalid)?;
        self.cache(name, part, bytes)
    }
    fn cache(&self, name: &str, part: &Archive, bytes: &[u8]) -> Result<()> {
        self.verify(name, part, bytes)?;
        let mut file = tempfile::NamedTempFile::new_in(&self.dir)?;
        file.write_all(bytes)?;
        file.as_file().sync_all()?;
        file.persist(self.dir.join(&part.sha256))
            .map_err(|_| State)?;
        Ok(())
    }
    fn verify(&self, name: &str, part: &Archive, bytes: &[u8]) -> Result<()> {
        if bytes.len() != part.size || hash(bytes) != part.sha256 {
            return Err(Invalid);
        }
        let signature: Envelope = serde_json::from_value(serde_json::to_value(part)?)?;
        signature
            .verify(
                &self.keys,
                if name == "catalog" {
                    ROLES[2]
                } else {
                    ROLES[1]
                },
                bytes,
            )
            .map_err(|_| Invalid)
    }
    fn bytes(&self, name: &str, part: &Archive) -> Result<Vec<u8>> {
        if !digest(&part.sha256) || part.size > update::MAX_FILE {
            return Err(Invalid);
        }
        let bytes = limited(&self.dir.join(&part.sha256), part.size)?;
        self.verify(name, part, &bytes)?;
        Ok(bytes)
    }
    fn observation(&self) -> Result<String> {
        Ok(hash(&limited(
            &self.dir.join("observed.json"),
            update::META_LIMIT,
        )?))
    }
    pub fn has_previous(&self) -> bool {
        self.pointer()
            .is_ok_and(|p| p.is_some_and(|v| v.previous.is_some()))
    }
    fn pointer(&self) -> Result<Option<Pointer>> {
        update::read(&self.dir, "active.json").map_err(|_| State)
    }
    fn saved(&self, id: &str) -> Result<Target> {
        if !digest(id) {
            return Err(State);
        }
        let (f, _) = self.signed(&limited(
            &self.dir.join(format!("{id}.json")),
            update::META_LIMIT,
        )?)?;
        f.target.filter(|t| t.id() == id).ok_or(State)
    }
    fn snapshot(&self, id: &str, work: bool) -> Result<Snapshot> {
        let target = self.saved(id)?;
        target.check(self, &self.observed()?.0.revoked_sha256)?;
        let root = self.tree(&target, work)?;
        let patches: Vec<(String, String)> =
            serde_json::from_slice(&fs::read(root.join("engine/.runtime-patches.json"))?)?;
        Ok(Snapshot {
            root,
            patch_count: patches.len(),
            launcher_version: self.launcher.to_string(),
            runtime_version: target.runtime_version,
            catalog_version: target.catalog_version,
            cache_format: target.cache_format,
            engine_id: target.engine_id,
            stamp_key: target.stamp_key,
        })
    }
    pub fn current(&self, work: bool) -> Result<Selection> {
        let p = self.pointer()?.ok_or(Missing)?;
        let observation = self.observation()?;
        match self.snapshot(&p.active, work) {
            Ok(snapshot) => Ok(Selection {
                pointer: p,
                snapshot,
                recovered: false,
                observation,
                valid_until: None,
            }),
            Err(e) if p.previous.is_none() => Err(e),
            Err(_) => self.previous(p, work),
        }
    }
    fn previous(&self, p: Pointer, work: bool) -> Result<Selection> {
        let observation = self.observation()?;
        let active = p.previous.ok_or(Missing)?;
        let snapshot = self.snapshot(&active, work)?;
        Ok(Selection {
            pointer: Pointer {
                active,
                previous: None,
                highest: p.highest,
            },
            snapshot,
            recovered: true,
            observation,
            valid_until: None,
        })
    }
    pub fn rollback(&self) -> Result<Selection> {
        self.previous(self.pointer()?.ok_or(Missing)?, false)
    }
    pub fn stage(&self, raw: &[u8], confirmed: &str) -> Result<Snapshot> {
        let offer = self.check(raw)?;
        if offer.id != confirmed || !offer.missing.is_empty() {
            return Err(Changed);
        }
        let mut file = tempfile::NamedTempFile::new_in(&self.dir)?;
        file.write_all(raw)?;
        file.as_file().sync_all()?;
        file.persist(self.dir.join(format!("{confirmed}.json")))
            .map_err(|_| State)?;
        // A damaged installed directory must not be renamed during download or self-test.
        // Probe a disposable extraction. Repair only under the host's operation lease.
        match self.snapshot(confirmed, false) {
            Err(_) if self.dir.join(confirmed).try_exists()? => self.snapshot(confirmed, true),
            result => result,
        }
    }
    fn validated_tree(&self, id: &str) -> Result<Snapshot> {
        let path = self.dir.join(id);
        match self.snapshot(id, false) {
            Err(_) if path.try_exists()? => {
                let mut fresh = self.snapshot(id, true)?;
                let quarantine = tempfile::Builder::new()
                    .prefix("damaged-")
                    .tempdir_in(&self.dir)?;
                let old = quarantine.path().join("previous");
                fs::rename(&path, &old)?;
                // The signed archives remain authoritative even if power is lost between renames.
                if let Err(e) = fs::rename(&fresh.root, &path) {
                    fs::rename(old, &path)?;
                    return Err(e.into());
                }
                fresh.root = path;
                Ok(fresh)
            }
            result => result,
        }
    }
    // Called under the platform lease with a freshly fetched channel.
    pub fn proposal(&self, raw: &[u8], confirmed: &str) -> Result<Selection> {
        let offer = self.check(raw)?;
        if offer.id != confirmed || !offer.missing.is_empty() {
            return Err(Changed);
        }
        let snapshot = self.validated_tree(confirmed)?;
        let old = self.pointer()?;
        let previous = match old {
            Some(p) if p.active == confirmed => p.previous,
            Some(p) if self.snapshot(&p.active, false).is_ok() => Some(p.active),
            Some(p) => p.previous,
            None => None,
        };
        let pointer = Pointer {
            active: confirmed.into(),
            previous,
            highest: confirmed.into(),
        };
        let observation = self.observation()?;
        let (latest, _) = self.observed()?;
        if latest.expires_at <= Utc::now() || latest.target.as_ref() != Some(&offer.target) {
            return Err(Changed);
        }
        Ok(Selection {
            snapshot,
            pointer,
            recovered: false,
            observation,
            valid_until: Some(latest.expires_at.timestamp()),
        })
    }
    pub fn commit(&self, selection: &Selection) -> Result<()> {
        let _revision = self.lock_revision(false)?;
        if selection.observation != self.observation()? {
            return Err(Changed);
        }
        if !selection.recovered
            && selection
                .valid_until
                .is_none_or(|ts| ts <= Utc::now().timestamp())
        {
            return Err(Changed);
        }
        update::save(&self.dir, "active.json", &selection.pointer).map_err(|_| State)
    }
}

#[cfg(test)]
mod tests;
