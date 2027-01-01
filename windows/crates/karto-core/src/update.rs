//! Stable channel. Signed payloads are verified as bytes, never reserialized.
use base64::{engine::general_purpose::STANDARD, Engine};
use chrono::{DateTime, Utc};
use ed25519_dalek::{Signature, VerifyingKey};
use semver::Version;
use serde::{de::DeserializeOwned, Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    collections::BTreeMap,
    fs,
    io::Write,
    path::{Path, PathBuf},
};

pub mod install;

pub const FEED: &str = "https://wufulin.github.io/Karto/updates/v1/stable.json";
pub const RELEASE: &str = "https://github.com/wufulin/Karto/releases/download/v";
pub const META_LIMIT: usize = 1024 * 1024;
pub const MAX_FILE: usize = 256 * META_LIMIT;
pub type Localized = BTreeMap<String, Vec<String>>;
pub type Keys = BTreeMap<String, BTreeMap<String, String>>;
pub type Result<T> = std::result::Result<T, Error>;

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Error {
    Network,
    Invalid,
    State,
    Cancelled,
    Space(u64),
    Changed,
    System,
    Busy,
    Unsupported,
}
use Error::*;

pub fn keys() -> Keys {
    serde_json::from_str(include_str!(
        "../../../../frontend/Sources/KartoCore/Resources/update-keys.json"
    ))
    .unwrap()
}
pub fn hash(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}
pub(crate) fn digest(s: &str) -> bool {
    s.len() == 64
        && s.bytes()
            .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase())
}
fn json<T: DeserializeOwned>(v: &[u8]) -> Result<T> {
    serde_json::from_slice(v).map_err(|_| Invalid)
}
pub(crate) fn decode(s: &str) -> Result<Vec<u8>> {
    STANDARD.decode(s).map_err(|_| Invalid)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Envelope {
    key_id: String,
    signature: String,
    pub(crate) payload: Option<String>,
}
impl Envelope {
    pub(crate) fn verify(&self, keys: &Keys, role: &str, raw: &[u8]) -> Result<()> {
        let key = keys
            .get(role)
            .and_then(|k| k.get(&self.key_id))
            .ok_or(Invalid)?;
        let public = VerifyingKey::from_bytes(&decode(key)?.try_into().map_err(|_| Invalid)?)
            .map_err(|_| Invalid)?;
        let signature = Signature::from_slice(&decode(&self.signature)?).map_err(|_| Invalid)?;
        public.verify_strict(raw, &signature).map_err(|_| Invalid)
    }
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Index {
    schema_version: u32,
    channel: String,
    revision: u64,
    issued_at: DateTime<Utc>,
    expires_at: DateTime<Utc>,
    targets: BTreeMap<String, Pointer>,
    revoked_sha256: Vec<String>,
    notices: Vec<Notice>,
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Pointer {
    state: String,
    manifest_url: Option<String>,
    manifest_sha256: Option<String>,
}
#[derive(Deserialize, Serialize, Debug, Clone)]
#[serde(rename_all = "camelCase")]
pub struct Notice {
    pub id: String,
    platform: String,
    min_version: String,
    max_version: String,
    expires_at: DateTime<Utc>,
    pub text: Localized,
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Manifest {
    schema_version: u32,
    release_version: String,
    build_number: u64,
    source_commit: String,
    notes: Localized,
    artifacts: BTreeMap<String, Artifact>,
}
#[derive(Deserialize, Clone, PartialEq, Debug)]
#[serde(rename_all = "camelCase")]
pub struct Artifact {
    pub platform: String,
    pub installer_type: String,
    min_os: String,
    pub url: String,
    pub size: usize,
    pub sha256: String,
    pub system_signature: String,
    signature: FileSignature,
}
#[derive(Deserialize, Clone, PartialEq, Debug)]
#[serde(rename_all = "camelCase")]
struct FileSignature {
    kind: String,
    key_id: String,
    value: String,
}
#[derive(Clone, PartialEq, Debug)]
pub struct Target {
    pub id: String,
    pub version: String,
    pub build: u64,
    pub notes: Localized,
    pub file: Artifact,
}
impl Target {
    pub fn can_install(&self, installed: &str, accepted: bool, native_x64: bool) -> bool {
        accepted
            && native_x64
            && installed == "nsis"
            && self.file.platform == "windows-x64"
            && self.file.installer_type == "nsis"
            && self.file.system_signature == "signed"
    }

    pub fn tauri_signature<'a>(&'a self, keys: &'a Keys) -> Result<(&'a str, &'a str)> {
        let s = &self.file.signature;
        if s.kind != "tauri" {
            return Err(Invalid);
        }
        let key = keys
            .get("tauri")
            .and_then(|k| k.get(&s.key_id))
            .ok_or(Invalid)?;
        Ok((key, &s.value))
    }

    pub fn verify(&self, keys: &Keys, bytes: &[u8]) -> Result<()> {
        if bytes.len() != self.file.size || hash(bytes) != self.file.sha256 {
            return Err(Invalid);
        }
        let (key, value) = self.tauri_signature(keys)?;
        verify_tauri(bytes, key, &self.version, value)
    }
}
pub fn verify_tauri(bytes: &[u8], key: &str, version: &str, value: &str) -> Result<()> {
    let pk =
        minisign_verify::PublicKey::decode(&String::from_utf8(decode(key)?).map_err(|_| Invalid)?)
            .map_err(|_| Invalid)?;
    let signature = minisign_verify::Signature::decode(
        &String::from_utf8(decode(value)?).map_err(|_| Invalid)?,
    )
    .map_err(|_| Invalid)?;
    pk.verify(bytes, &signature, false).map_err(|_| Invalid)?;
    if !signature
        .trusted_comment()
        .ends_with(&format!("\tversion:{}", version))
    {
        return Err(Invalid);
    }
    Ok(())
}

#[derive(Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase", default)]
pub struct Preferences {
    pub auto_check: Option<bool>,
    pub channel: Option<String>,
    pub skipped_version: Option<String>,
    pub seen_notice_ids: Vec<String>,
    #[serde(flatten)]
    extra: BTreeMap<String, serde_json::Value>,
}
#[derive(Serialize, Deserialize)]
struct Revision {
    revision: u64,
    sha256: String,
}
pub fn read<T: DeserializeOwned>(dir: &Path, name: &str) -> Result<Option<T>> {
    match fs::read(dir.join(name)) {
        Ok(v) => serde_json::from_slice(&v).map(Some).map_err(|_| State),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(_) => Err(State),
    }
}
pub fn save(dir: &Path, name: &str, value: &impl Serialize) -> Result<()> {
    let mut f = tempfile::NamedTempFile::new_in(dir).map_err(|_| State)?;
    serde_json::to_writer(&mut f, value).map_err(|_| State)?;
    f.as_file().sync_all().map_err(|_| State)?;
    f.persist(dir.join(name)).map_err(|_| State)?;
    Ok(())
}
pub fn preference(dir: &Path) -> Result<Preferences> {
    let pref = read::<Preferences>(dir, "preferences.json")?.unwrap_or_default();
    if pref.channel.as_deref().unwrap_or("stable") != "stable" {
        return Err(State);
    }
    Ok(pref)
}
pub fn begin(dir: &Path, auto: bool, now: i64) -> Result<bool> {
    if auto
        && (!preference(dir)?.auto_check.unwrap_or(true)
            || read::<i64>(dir, "last-check.json")?
                .is_some_and(|last| now.saturating_sub(last) < 86400))
    {
        return Ok(false);
    }
    save(dir, "last-check.json", &now)?;
    Ok(true)
}
pub struct Client {
    pub dir: PathBuf,
    pub keys: Keys,
    pub version: Version,
    pub build: u64,
    pub installer: String,
    pub os: Version,
}
#[derive(Debug)]
pub struct Offer {
    pub target: Option<Target>,
    pub notices: Vec<Notice>,
}
pub trait Source {
    fn get(&mut self, url: &str, limit: usize) -> Result<Vec<u8>>;
    fn cancelled(&self) -> bool {
        false
    }
    fn available_space(&self, dir: &Path) -> Result<u64> {
        fs2::available_space(dir).map_err(|_| State)
    }
    fn system_check(&self, path: &Path, status: &str) -> Result<()>;
}
impl Client {
    fn cache(&self, sha: &str) -> PathBuf {
        self.dir.join(format!(
            "{sha}.{}",
            if self.installer == "nsis" {
                "exe"
            } else {
                "msi"
            }
        ))
    }
    pub fn check(&self, source: &mut impl Source, now: DateTime<Utc>) -> Result<Offer> {
        let envelope: Envelope = json(&source.get(FEED, META_LIMIT)?)?;
        let raw = decode(envelope.payload.as_ref().ok_or(Invalid)?)?;
        envelope.verify(&self.keys, "channel", &raw)?;
        let index: Index = json(&raw)?;
        if index.schema_version != 1
            || index.channel != "stable"
            || index.revision == 0
            || index.issued_at > now
            || index.expires_at <= now
            || index.revoked_sha256.iter().any(|v| !digest(v))
        {
            return Err(Invalid);
        }
        let current = Revision {
            revision: index.revision,
            sha256: hash(&raw),
        };
        if let Some(old) = read::<Revision>(&self.dir, "revision.json")? {
            if old.revision == 0 || !digest(&old.sha256) {
                return Err(State);
            }
            if old.revision > current.revision
                || old.revision == current.revision && old.sha256 != current.sha256
            {
                return Err(Invalid);
            }
        }
        save(&self.dir, "revision.json", &current)?;
        for revoked in &index.revoked_sha256 {
            for ext in ["exe", "msi"] {
                let p = self.dir.join(format!("{revoked}.{ext}"));
                if p.try_exists().map_err(|_| State)? {
                    fs::remove_file(p).map_err(|_| State)?
                }
            }
        }
        let notices = index
            .notices
            .into_iter()
            .filter(|n| {
                n.platform == "windows-x64"
                    && n.expires_at > now
                    && Version::parse(&n.min_version)
                        .is_ok_and(|v| !self.version.cmp_precedence(&v).is_lt())
                    && Version::parse(&n.max_version)
                        .is_ok_and(|v| !self.version.cmp_precedence(&v).is_gt())
            })
            .collect();
        let mut offer = Offer {
            target: None,
            notices,
        };
        let slot = format!("windows-x64-{}", self.installer);
        let Some(pointer) = index.targets.get(&slot) else {
            return Ok(offer);
        };
        if pointer.state == "paused" {
            return Ok(offer);
        }
        if pointer.state != "active" {
            return Err(Invalid);
        }
        let id = pointer.manifest_sha256.as_ref().ok_or(Invalid)?;
        let url = pointer.manifest_url.as_deref().ok_or(Invalid)?;
        let version = url
            .strip_prefix(RELEASE)
            .and_then(|v| v.strip_suffix("/update-manifest.json"))
            .ok_or(Invalid)?;
        let candidate = Version::parse(version).map_err(|_| Invalid)?;
        if !candidate.pre.is_empty() || !digest(id) {
            return Err(Invalid);
        }
        let raw = source.get(url, META_LIMIT)?;
        if hash(&raw) != *id {
            return Err(Invalid);
        }
        let sig: Envelope = json(&source.get(&format!("{url}.sig"), 4096)?)?;
        sig.verify(&self.keys, "manifest", &raw)?;
        let mut m: Manifest = json(&raw)?;
        if m.schema_version != 1
            || m.release_version != version
            || m.source_commit.len() != 40
            || !m.source_commit.bytes().all(|c| c.is_ascii_hexdigit())
            || !(10000..=99999999).contains(&m.build_number)
        {
            return Err(Invalid);
        }
        if !candidate.cmp_precedence(&self.version).is_gt() || m.build_number <= self.build {
            return Ok(offer);
        }
        let file = m.artifacts.remove(&slot).ok_or(Invalid)?;
        let suffix = match self.installer.as_str() {
            "nsis" => "-setup.exe",
            "msi" => ".msi",
            _ => return Err(Unsupported),
        };
        if file.platform != "windows-x64"
            || file.installer_type != self.installer
            || file.url != format!("{RELEASE}{version}/Karto-{version}-windows-x64{suffix}")
            || !(1..=MAX_FILE).contains(&file.size)
            || !digest(&file.sha256)
            || file.signature.kind != "tauri"
            || !self
                .keys
                .get("tauri")
                .is_some_and(|k| k.contains_key(&file.signature.key_id))
        {
            return Err(Invalid);
        }
        if self.os < Version::parse(&file.min_os).map_err(|_| Invalid)?
            || !matches!(file.system_signature.as_str(), "signed" | "unsigned")
        {
            return Err(System);
        }
        if !index.revoked_sha256.contains(&file.sha256) {
            offer.target = Some(Target {
                id: id.clone(),
                version: version.into(),
                build: m.build_number,
                notes: m.notes,
                file,
            })
        }
        Ok(offer)
    }
    pub fn download(&self, source: &mut impl Source, confirmed: &Target) -> Result<PathBuf> {
        let same = |source: &mut _| {
            if self.check(source, Utc::now())?.target.as_ref() != Some(confirmed) {
                return Err(Changed);
            }
            Ok(())
        };
        if source.cancelled() {
            return Err(Cancelled);
        }
        same(source)?;
        if source.cancelled() {
            return Err(Cancelled);
        }
        let file = &confirmed.file;
        let path = self.cache(&file.sha256);
        if !path.try_exists().map_err(|_| State)? {
            let free = source.available_space(&self.dir)?;
            if free < file.size as u64 {
                return Err(Space(file.size as u64 - free));
            }
            let bytes = source.get(&file.url, file.size)?;
            if source.cancelled() {
                return Err(Cancelled);
            }
            confirmed.verify(&self.keys, &bytes)?;
            let mut tmp = tempfile::NamedTempFile::new_in(&self.dir).map_err(|_| State)?;
            tmp.write_all(&bytes).map_err(|_| State)?;
            tmp.persist_noclobber(&path).map_err(|_| State)?;
        }
        same(source)?;
        if source.cancelled() {
            return Err(Cancelled);
        }
        let result = (|| {
            let meta = fs::symlink_metadata(&path).map_err(|_| State)?;
            if !meta.is_file() || meta.len() != file.size as u64 {
                return Err(Invalid);
            }
            confirmed.verify(&self.keys, &fs::read(&path).map_err(|_| State)?)?;
            source.system_check(&path, &file.system_signature)
        })();
        if let Err(e) = result {
            fs::remove_file(path).map_err(|_| State)?;
            return Err(e);
        }
        if source.cancelled() {
            return Err(Cancelled);
        }
        Ok(path)
    }
}
