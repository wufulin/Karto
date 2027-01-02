use super::*;
use sha2::{Digest, Sha256};
use std::{
    io::Cursor,
    process::{Command, Stdio},
    time::{Duration, Instant},
};
use zip::ZipArchive;

const LIMIT: u64 = 1024 * 1024 * 1024;
const COUNT: usize = 20000;
const NATIVE: [&str; 3] = [
    "engine/dm/tools/nx_extract_bin/nx_extract",
    "engine/dm/gfx/tools/dmsh_xlate_bin/dmsh_xlate",
    "engine/dm/gfx/tools/spirv_cross_bin/spirv-cross",
];

fn safe(name: &str) -> bool {
    name.len() <= 512
        && name.is_ascii()
        && name.split('/').count() <= 32
        && name.split('/').all(|p| {
            let base = p.split('.').next().unwrap().trim_end().to_ascii_uppercase();
            !p.is_empty()
                && !p.ends_with(['.', ' '])
                && !p.eq_ignore_ascii_case(".git")
                && !p
                    .bytes()
                    .any(|b| b.is_ascii_control() || b":*?<>|\"\\~".contains(&b))
                && !matches!(
                    base.as_str(),
                    "AUX" | "NUL" | "PRN" | "CON" | "CONIN$" | "CONOUT$"
                )
                && !(base.len() == 4
                    && base.starts_with("COM")
                    && base.as_bytes()[3].is_ascii_digit())
                && !(base.len() == 4
                    && base.starts_with("LPT")
                    && base.as_bytes()[3].is_ascii_digit())
        })
}

fn files(root: &Path, dir: &Path, out: &mut BTreeSet<String>) -> Result<()> {
    for item in fs::read_dir(dir)? {
        let p = item?.path();
        let rel = p
            .strip_prefix(root)
            .unwrap()
            .to_str()
            .ok_or(Invalid)?
            .replace('\\', "/");
        let meta = fs::symlink_metadata(&p)?;
        #[cfg(windows)]
        {
            use std::os::windows::fs::MetadataExt;
            if meta.file_attributes() & 0x400 != 0 {
                return Err(Invalid);
            }
        }
        if !safe(&rel) || meta.is_symlink() || out.len() > COUNT {
            return Err(Invalid);
        }
        if meta.is_dir() {
            files(root, &p, out)?;
        } else if meta.is_file() {
            out.insert(rel);
        } else {
            return Err(Invalid);
        }
    }
    Ok(())
}

#[derive(Default)]
struct Contents {
    files: BTreeSet<String>,
    normalized: BTreeSet<String>,
    total: u64,
}

impl Contents {
    fn read(&mut self, root: &Path, component: &str, bytes: Vec<u8>, create: bool) -> Result<()> {
        let mut zip = ZipArchive::new(Cursor::new(bytes))?;
        if zip.is_empty() || self.files.len() + zip.len() > COUNT {
            return Err(Invalid);
        }
        for i in 0..zip.len() {
            let mut file = zip.by_index(i)?;
            let name = file.name().to_owned();
            let allowed =
                match component {
                    "engine" => name.starts_with("engine/"),
                    "resources" => name.starts_with("tools/dex_template/")
                        || name.starts_with("ios-shell/")
                        || name
                            == "frontend/Sources/KartoLauncher/Resources/Brand/KartoDockIcon.png",
                    "catalog" => matches!(
                        name.as_str(),
                        "design/profiles_index.json"
                            | "design/verified_games.json"
                            | "design/runtime.json"
                    ),
                    _ => false,
                };
            let mode = file.unix_mode().ok_or(Invalid)?;
            if !allowed
                || !safe(&name)
                || !file.is_file()
                || file.name_raw() != name.as_bytes()
                || !matches!(mode, 0o100644 | 0o100755)
                || !self.normalized.insert(name.to_ascii_lowercase())
                || file.size() > 64 * 1024 * 1024
                || file.size() > LIMIT - self.total
            {
                return Err(Invalid);
            }
            self.total += file.size();
            let path = root.join(&name);
            let mut data = Vec::new();
            let size = file.size();
            file.by_ref().take(size + 1).read_to_end(&mut data)?;
            if data.len() as u64 != size {
                return Err(Invalid);
            }
            let macho = matches!(
                data.get(..4),
                Some(b"\xca\xfe\xba\xbe" | b"\xcf\xfa\xed\xfe")
            );
            if macho != NATIVE.contains(&name.as_str())
                || data.starts_with(b"MZ")
                || data.starts_with(b"\x7fELF")
                || ((macho || name == "ios-shell/build_shell.sh") && mode != 0o100755)
            {
                return Err(Invalid);
            }
            if create {
                fs::create_dir_all(path.parent().unwrap())?;
                let mut out = fs::File::create_new(&path)?;
                out.write_all(&data)?;
                #[cfg(unix)]
                {
                    use std::os::unix::fs::PermissionsExt;
                    out.set_permissions(fs::Permissions::from_mode(mode & 0o777))?;
                }
            } else {
                if limited(&path, data.len())? != data {
                    return Err(Invalid);
                }
                #[cfg(unix)]
                {
                    use std::os::unix::fs::PermissionsExt;
                    if fs::metadata(&path)?.permissions().mode() & 0o777 != mode & 0o777 {
                        return Err(Invalid);
                    }
                }
            }
            self.files.insert(name);
        }
        Ok(())
    }
    fn validate(&self, root: &Path, t: &Target) -> Result<()> {
        let engine = root.join("engine");
        let pin = &t.engine_id[..40];
        let text = |name: &str| fs::read_to_string(engine.join(name));
        let listed = text(".engine-files")?;
        let actual = self
            .files
            .iter()
            .filter_map(|f| f.strip_prefix("engine/"))
            .filter(|f| *f != ".engine-files")
            .collect::<Vec<_>>();
        if listed.lines().collect::<Vec<_>>() != actual
            || text(".upstream-ref")?.trim() != pin
            || text(".engine-id")?.trim() != t.engine_id
            || text("VERSION")?.trim() != t.engine_id
            || text("dm/android/tools/build_commit")?.trim() != pin
        {
            return Err(Invalid);
        }
        let patches: Vec<(String, String)> = serde_json::from_str(&text(".runtime-patches.json")?)?;
        let mut stamp = format!("pin {pin}\n");
        for (name, sha) in patches {
            if !safe(&name) || !digest(&sha) {
                return Err(Invalid);
            }
            stamp.push_str(&format!("patch {name}\n{sha}\n"));
        }
        if hash(stamp.as_bytes()) != t.stamp_key {
            return Err(Invalid);
        }
        let mut required = vec![
            "engine/scripts/build_android_from_nsp.py",
            "engine/scripts/build_ipa_from_nsp.py",
            "engine/dm/android/tools/build_apk.py",
            "engine/dm/android/tools/mkapk.py",
            "engine/dm/android/tools/apksign.py",
            "engine/dm/tools/build_seed.py",
            "engine/dm/tools/nx_extract/Program.cs",
            "engine/dm/tools/nx_extract/nx_extract.csproj",
            "engine/dm/gfx/tools/dmsh_xlate/dmsh_xlate.csproj",
            "tools/dex_template/default_icon.png",
        ];
        if t.host == MAC {
            required.extend(NATIVE);
            required.extend([
                "ios-shell/build_shell.sh",
                "ios-shell/project-shell.yml",
                "ios-shell/App/ShellApp.swift",
                "ios-shell/App/ShellMain.m",
                "engine/dm/host/Makefile",
                "engine/dm/mac/pack_app.py",
                "engine/dm/mac/min_os.mk",
                "engine/dm/mac/launcher.c",
                "engine/dm/mac/Launcher.swift",
                "engine/dm/tools/romfs_image.py",
                "engine/dm/tools/make_ext_font.py",
                "frontend/Sources/KartoLauncher/Resources/Brand/KartoDockIcon.png",
            ]);
        } else {
            if NATIVE.iter().any(|p| self.files.contains(*p)) {
                return Err(Invalid);
            }
            required.extend([
                "engine/scripts/build_windows_x64_from_nsp.py",
                "engine/dm/windows_x64/CMakeLists.txt",
            ]);
        }
        for p in required {
            if fs::metadata(root.join(p))?.len() == 0 {
                return Err(Invalid);
            }
        }
        let dex = fs::read(root.join("tools/dex_template/classes.dex"))?;
        let info: serde_json::Value =
            serde_json::from_slice(&fs::read(root.join("tools/dex_template/manifest.json"))?)?;
        let mut java = Sha256::new();
        for p in self
            .files
            .iter()
            .filter(|p| p.starts_with("engine/dm/android/java/") && p.ends_with(".java"))
        {
            java.update(p.strip_prefix("engine/dm/android/java/").unwrap());
            java.update([0]);
            java.update(fs::read_to_string(root.join(p))?.replace("\r\n", "\n"));
            java.update([0]);
        }
        if !dex.starts_with(b"dex\n")
            || info["dex_sha256"] != hash(&dex)
            || info["dex_size_bytes"] != dex.len()
            || info["java_sources_sha256"] != format!("{:x}", java.finalize())
        {
            return Err(Invalid);
        }
        catalog::validate(root, t)
    }
}

impl Store {
    pub(super) fn tree(&self, t: &Target, work: bool) -> Result<PathBuf> {
        let final_dir = self.dir.join(t.id());
        let create = work || !final_dir.try_exists()?;
        let temp = tempfile::Builder::new()
            .prefix(if work { "work-" } else { "stage-" })
            .tempdir_in(&self.dir)?;
        let root = if create { temp.path() } else { &final_dir };
        let mut existing = BTreeSet::new();
        if !create {
            let meta = fs::symlink_metadata(root)?;
            if !meta.is_dir() || meta.is_symlink() {
                return Err(Invalid);
            }
            #[cfg(windows)]
            {
                use std::os::windows::fs::MetadataExt;
                if meta.file_attributes() & 0x400 != 0 {
                    return Err(Invalid);
                }
            }
            files(root, root, &mut existing)?;
        }
        let mut contents = Contents::default();
        for (name, a) in t.parts() {
            contents.read(root, name, self.bytes(name, a)?, create)?;
        }
        if !create && existing != contents.files {
            return Err(Invalid);
        }
        contents.validate(root, t)?;
        if work {
            return Ok(temp.keep());
        }
        if create {
            fs::rename(temp.path(), &final_dir)?;
        }
        Ok(final_dir)
    }
}

// The host selects the already probed Python interpreter. Never run an archive-specified command.
pub fn probe(snapshot: &Snapshot, python: &Path) -> Result<()> {
    let root = &snapshot.root;
    let run = |mut cmd: Command| -> Result<()> {
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            cmd.creation_flags(0x08000000);
        }
        let mut child = cmd
            .current_dir(root)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()?;
        let start = Instant::now();
        loop {
            if let Some(status) = child.try_wait()? {
                return if status.success() { Ok(()) } else { Err(Probe) };
            }
            if start.elapsed() > Duration::from_secs(20) {
                let _ = child.kill();
                let _ = child.wait();
                return Err(Probe);
            }
            std::thread::sleep(Duration::from_millis(30));
        }
    };
    let mut cmd = Command::new(python);
    cmd.args(["-I","-B","-c",r#"import pathlib,sys
if sys.version_info < (3,12): sys.exit(1)
for p in list(pathlib.Path('engine/scripts').glob('build_*_from_nsp.py')) + list(pathlib.Path('engine/dm/android/tools').glob('*.py')):
    compile(p.read_bytes(), str(p), 'exec')"#]);
    run(cmd)?;
    for script in ["build_windows_x64_from_nsp.py", "build_android_from_nsp.py"] {
        let mut probe = Command::new(python);
        probe
            .arg("-B")
            .arg(root.join("engine/scripts").join(script))
            .arg("--help");
        run(probe)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn rejects_links_collisions_unsafe_paths_and_expansion() {
        for bad in [
            "/tmp",
            "engine/../file",
            "engine/C:",
            "engine/AUX.txt",
            "engine/a\\b",
            "engine/file.",
            "engine/.Git/HEAD",
        ] {
            assert!(!safe(bad));
        }
        let temp = tempfile::tempdir().unwrap();
        let mut zip = zip::ZipWriter::new(Cursor::new(Vec::new()));
        zip.add_symlink(
            "engine/link",
            "../escape",
            zip::write::SimpleFileOptions::default(),
        )
        .unwrap();
        let bytes = zip.finish().unwrap().into_inner();
        assert!(Contents::default()
            .read(temp.path(), "engine", bytes, true)
            .is_err());
        let mut zip = zip::ZipWriter::new(Cursor::new(Vec::new()));
        for name in ["engine/file", "engine/FILE"] {
            zip.start_file(name, zip::write::SimpleFileOptions::default())
                .unwrap();
            zip.write_all(b"test").unwrap();
        }
        let bytes = zip.finish().unwrap().into_inner();
        let mut full = Contents {
            total: LIMIT,
            ..Contents::default()
        };
        assert!(full
            .read(temp.path(), "engine", bytes.clone(), true)
            .is_err());
        assert!(Contents::default()
            .read(temp.path(), "engine", bytes, true)
            .is_err());
    }
}
