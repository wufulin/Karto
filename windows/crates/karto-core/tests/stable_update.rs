use chrono::Utc;
use karto_core::update::*;
use serde_json::Value;
use std::{fs, path::Path};

struct Local {
    data: Value,
    feed: Vec<&'static str>,
    downloads: usize,
    cancelled: bool,
    bad_system: bool,
    space: u64,
}
impl Source for Local {
    fn get(&mut self, url: &str, limit: usize) -> Result<Vec<u8>> {
        let bytes = if url == FEED {
            let label = self.feed.remove(0);
            if label == "offline" {
                return Err(Error::Network);
            }
            serde_json::to_vec(&self.data["feed"][label]).unwrap()
        } else {
            if url.ends_with(".exe") || url.ends_with(".msi") {
                self.downloads += 1
            }
            self.data["releases"][url]
                .as_str()
                .unwrap()
                .as_bytes()
                .to_vec()
        };
        assert!(bytes.len() <= limit);
        Ok(bytes)
    }
    fn available_space(&self, _: &Path) -> Result<u64> {
        Ok(self.space)
    }
    fn cancelled(&self) -> bool {
        self.cancelled
    }
    fn system_check(&self, _: &Path, status: &str) -> Result<()> {
        if self.bad_system || status != "unsigned" {
            Err(Error::System)
        } else {
            Ok(())
        }
    }
}
fn fixture(kind: &str) -> (tempfile::TempDir, Client, Local) {
    let dir = tempfile::tempdir().unwrap();
    let data: Value =
        serde_json::from_str(include_str!("../../../../tools/tests/update-v1.json")).unwrap();
    let client = Client {
        dir: dir.path().into(),
        keys: serde_json::from_value(data["keys"].clone()).unwrap(),
        version: "0.9.0".parse().unwrap(),
        build: 10001,
        installer: kind.into(),
        os: "10.0.22621".parse().unwrap(),
    };
    (
        dir,
        client,
        Local {
            data,
            feed: vec!["A"],
            downloads: 0,
            cancelled: false,
            bad_system: false,
            space: 4096,
        },
    )
}

#[test]
fn nsis_requires_accepted_native_identity_and_signed_target() {
    for kind in ["nsis", "msi"] {
        let (_dir, c, mut s) = fixture(kind);
        let mut t = c.check(&mut s, Utc::now()).unwrap().target.unwrap();
        assert!(!t.can_install(kind, true, true));
        t.file.system_signature = "signed".into();
        assert!(!t.can_install(kind, false, true));
        assert!(!t.can_install(kind, true, false));
        assert!(!t.can_install("unknown", true, true));
        assert_eq!(t.can_install(kind, true, true), kind == "nsis");
    }
}

#[test]
fn interrupted_handoff_never_infers_success_from_version_alone() {
    use install::{Outcome, Pending, Phase};
    let (dir, c, mut s) = fixture("nsis");
    let t = c.check(&mut s, Utc::now()).unwrap().target.unwrap();
    let mut p = Pending::new(&c, &t, "a".repeat(32), 1000);
    p.persist(dir.path()).unwrap();
    assert_eq!(Pending::load(dir.path()).unwrap().unwrap(), p);
    assert!(p.waiting(1119));
    assert!(!p.waiting(1121));
    let result = |p: &Pending| p.outcome(&t.version, t.build, true);
    assert_eq!(result(&p), Outcome::Failed);
    p.phase = Phase::Cancelled;
    assert_eq!(result(&p), Outcome::Cancelled);
    p.phase = Phase::Applying;
    assert_eq!(result(&p), Outcome::Failed);
    p.phase = Phase::Installed;
    assert_eq!(p.outcome(&t.version, t.build, false), Outcome::Failed);
    assert_eq!(p.outcome(&t.version, t.build + 1, true), Outcome::Failed);
    assert_eq!(p.outcome("0.9.0", t.build, true), Outcome::Failed);
    assert_eq!(result(&p), Outcome::Success);
    fs::write(dir.path().join("pending-install.json"), b"{").unwrap();
    assert_eq!(Pending::load(dir.path()), Err(Error::State));
}

#[test]
fn manual_same_installer_bound_through_refresh() {
    for kind in ["nsis", "msi"] {
        let (_dir, c, mut s) = fixture(kind);
        let versions: Vec<semver::Version> = s.data["versions"]
            .as_array()
            .unwrap()
            .iter()
            .map(|v| v.as_str().unwrap().parse().unwrap())
            .collect();
        assert!(versions
            .windows(2)
            .all(|v| v[0].cmp_precedence(&v[1]).is_lt()));
        let target = c.check(&mut s, Utc::now()).unwrap().target.unwrap();
        assert_eq!(target.file.installer_type, kind);
        s.feed = vec!["A", "renew"];
        let p = c.download(&mut s, &target).unwrap();
        assert_eq!(hash(&fs::read(&p).unwrap()), target.file.sha256);
        s.feed = vec!["renew", "renew"];
        fs::write(&p, b"replacement").unwrap();
        assert_eq!(c.download(&mut s, &target), Err(Error::Invalid));
        assert!(!p.exists());
        s.feed = vec!["renew", "B"];
        assert_eq!(c.download(&mut s, &target), Err(Error::Changed));
        s.feed = vec!["B"];
        assert_eq!(
            c.check(&mut s, Utc::now()).unwrap().target.unwrap().version,
            "1.1.0"
        );
        for label in ["fork", "expired", "A"] {
            s.feed = vec![label];
            assert_eq!(c.check(&mut s, Utc::now()).unwrap_err(), Error::Invalid);
        }
    }
}
#[test]
fn preflight_changed_revoked_and_cancelled() {
    for label in ["B", "pause", "revoke", "offline"] {
        let (_dir, c, mut s) = fixture("nsis");
        let target = c.check(&mut s, Utc::now()).unwrap().target.unwrap();
        s.feed = vec![label];
        assert!(c.download(&mut s, &target).is_err());
        assert_eq!(s.downloads, 0);
    }
    let (_dir, c, mut s) = fixture("nsis");
    let target = c.check(&mut s, Utc::now()).unwrap().target.unwrap();
    s.space = 1;
    s.feed = vec!["A"];
    assert_eq!(
        c.download(&mut s, &target),
        Err(Error::Space(target.file.size as u64 - 1))
    );
    s.cancelled = true;
    s.feed = vec!["A"];
    assert_eq!(c.download(&mut s, &target), Err(Error::Cancelled));
    assert_eq!(s.downloads, 0);
}
#[test]
fn offline_recovery_purge_and_system_failure() {
    let (_dir, c, mut s) = fixture("nsis");
    let target = c.check(&mut s, Utc::now()).unwrap().target.unwrap();
    s.feed = vec!["A", "offline"];
    assert_eq!(c.download(&mut s, &target), Err(Error::Network));
    s.feed = vec!["A", "A"];
    let path = c.download(&mut s, &target).unwrap();
    assert_eq!(s.downloads, 1);
    s.feed = vec!["revoke"];
    assert!(c.check(&mut s, Utc::now()).unwrap().target.is_none());
    assert!(!path.exists());
    let (_dir, c, mut s) = fixture("nsis");
    let target = c.check(&mut s, Utc::now()).unwrap().target.unwrap();
    s.feed = vec!["A", "A"];
    s.bad_system = true;
    assert_eq!(c.download(&mut s, &target), Err(Error::System));
}
#[test]
fn immutable_revision_identity_and_preferences() {
    let (d, mut c, mut s) = fixture("msi");
    let root = d.path();
    save(
        root,
        "preferences.json",
        &serde_json::json!({"autoCheck":false,"future":true}),
    )
    .unwrap();
    assert!(!begin(root, true, 90000).unwrap());
    assert!(begin(root, false, 90000).unwrap());
    let mut pref = preference(root).unwrap();
    pref.auto_check = Some(true);
    save(root, "preferences.json", &pref).unwrap();
    assert!(!begin(root, true, 90001).unwrap());
    assert!(begin(root, true, 176400).unwrap());
    assert_eq!(
        read::<Value>(root, "preferences.json").unwrap().unwrap()["future"],
        true
    );
    c.version = "1.0.0+old".parse().unwrap();
    assert!(c.check(&mut s, Utc::now()).unwrap().target.is_none());
    c.version = "0.9.0".parse().unwrap();
    c.build = 10010;
    s.feed = vec!["A"];
    assert!(c.check(&mut s, Utc::now()).unwrap().target.is_none());
    fs::write(root.join("revision.json"), "bad").unwrap();
    s.feed = vec!["A"];
    assert_eq!(c.check(&mut s, Utc::now()).unwrap_err(), Error::State);
    s.feed = vec!["B"];
    s.data["feed"]["B"]["keyId"] = "unknown".into();
    assert_eq!(c.check(&mut s, Utc::now()).unwrap_err(), Error::Invalid);
}
