"""Create detached Karto runtime candidates locally. Never upload or change a channel."""
from __future__ import annotations

import argparse
import base64
import datetime as dt
import hashlib
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

import engine
from build_dex_template import hash_java_sources
from update_release import ROOT, RELEASE, digest, encode, sign

KEYS = ROOT / "frontend/Sources/KartoCore/Resources/runtime-keys.json"
MAC = "macos-arm64"
WINDOWS = "windows-x64"
NATIVE = ("dm/tools/nx_extract_bin/nx_extract", "dm/gfx/tools/dmsh_xlate_bin/dmsh_xlate",
          "dm/gfx/tools/spirv_cross_bin/spirv-cross")
ICON = "frontend/Sources/KartoLauncher/Resources/Brand/KartoDockIcon.png"


def dump(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(json.dumps(value, sort_keys=True, separators=(",", ":")).encode())


def audit_native(tree, evidence):
    for name in NATIVE:
        path = tree / name
        item = evidence.get(name, {})
        if not (item.get("sha256") == digest(path) and item.get("source") and item.get("license")
                and item.get("notarization") and re.fullmatch("[A-Z0-9]{10}", item.get("team", ""))):
            raise ValueError(f"Missing native tool audit: {name}")
        subprocess.run(["lipo", path, "-verify_arch", "arm64"], check=True, timeout=15)
        subprocess.run(["codesign", "--verify", "--strict", "-R",
                        f'anchor apple generic and certificate leaf[subject.OU] = "{item["team"]}"', path],
                       check=True, timeout=15)
        subprocess.run(["spctl", "--assess", "--type", "execute", path], check=True, timeout=30)


def prepare(base, host, catalog_version, evidence):
    tree = base / "engine/engine"
    subprocess.run([sys.executable, "-B", ROOT / "tools/engine.py", "tree", "--out", tree],
                   check=True, timeout=300, cwd=ROOT)
    identity = dict(engineId=engine.engine_id(ROOT), stampKey=engine.stamp_key(ROOT))
    if host == MAC:
        audit_native(tree, evidence)
    else:
        for file in NATIVE:
            (tree / file).unlink()
    patches = [[rel, hashlib.sha256(engine.read_lf_bytes(ROOT / "patches" / rel)).hexdigest()]
               for rel in engine.read_series(ROOT)]
    dump(tree / ".runtime-patches.json", patches)
    (tree / "VERSION").write_bytes((identity["engineId"] + "\n").encode())
    (tree / "dm/android/tools/build_commit").write_bytes((engine.pin(ROOT) + "\n").encode())
    files = sorted(p.relative_to(tree).as_posix() for p in tree.rglob("*")
                   if p.is_file() and p.name != ".engine-files")
    (tree / ".engine-files").write_bytes(("\n".join(files) + "\n").encode())
    dex = ROOT / "tools/dex_template"
    manifest = json.loads((dex / "manifest.json").read_bytes())
    if (manifest["dex_sha256"] != digest(dex / "classes.dex")
            or manifest["java_sources_sha256"] != hash_java_sources(tree / "dm/android/java")[0]):
        raise ValueError("Rebuild classes.dex from the pinned Java sources")
    resources = ["tools/dex_template/" + n for n in ("classes.dex", "manifest.json", "default_icon.png")]
    if host == MAC:
        resources += [ICON, "ios-shell/build_shell.sh", "ios-shell/project-shell.yml"]
        resources += subprocess.check_output(["git", "ls-files", "ios-shell/App"], cwd=ROOT,
                                             text=True, timeout=15).splitlines()
    for name in resources:
        dest = base / "resources" / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        if (ROOT / name).is_symlink():
            raise ValueError(name)
        shutil.copy2(ROOT / name, dest)
    design = base / "catalog/design"
    dump(design / "runtime.json", dict(identity, catalogVersion=catalog_version))
    for name in ("profiles_index.json", "verified_games.json"):
        shutil.copyfile(ROOT / "design" / name, design / name)
    return identity


def public_bytes(role, encoded):
    raw = base64.b64decode(encoded, validate=True)
    if role == "tauri":
        lines = raw.splitlines()
        if len(lines) < 2:
            raise ValueError("Invalid Tauri public key")
        raw = base64.b64decode(lines[1], validate=True)[10:]
    if len(raw) != 32:
        raise ValueError("Invalid public key length")
    return raw


def create(args, keys):
    for version in (args.runtime, args.catalog, args.launcher):
        if not re.fullmatch(r"(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*)){2}", version):
            raise ValueError("Stable versions required")
    if args.revision < 1 or (args.state == "revoked" and not args.revoked) or any(not re.fullmatch("[0-9a-f]{64}", h) for h in args.revoked):
        raise ValueError("Invalid revision or revoked digest")
    if set(keys) != {"runtimeChannel", "runtimeArchive", "catalogArchive"} or not all(keys.values()):
        raise ValueError("Runtime signing is disabled")
    public = [public_bytes(role, v) for role, group in keys.items() for v in group.values()]
    existing = json.loads(KEYS.with_name("update-keys.json").read_bytes())
    desktop = {public_bytes(role, v) for role, group in existing.items() for v in group.values()}
    if len(set(public)) != len(public) or desktop.intersection(public):
        raise ValueError("Use independent signing keys")
    args.out.mkdir(parents=True, exist_ok=False)
    host = args.host
    now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
    feed = dict(schemaVersion=1, channel="stable", revision=args.revision, issuedAt=now.isoformat(),
                expiresAt=(now + dt.timedelta(days=7)).isoformat(), host=host, state=args.state,
                revokedSha256=args.revoked)
    with tempfile.TemporaryDirectory() as temp:
        base = Path(temp)
        if args.state == "active":
            audit = json.loads(args.audit.read_bytes()) if args.audit else {}
            target = prepare(base, host, args.catalog, audit)
            target.update(protocolVersion=1, host=host, cacheFormat=1, runtimeVersion=args.runtime,
                          catalogVersion=args.catalog, minLauncherVersion=args.launcher,
                          targets=["mac", "android", "ios"] if host == MAC else ["windows", "android"])
            for part in ("engine", "resources", "catalog"):
                src = base / part
                if any(p.is_symlink() for p in src.rglob("*")):
                    raise ValueError("Links are not supported")
                archive = base / "part.zip"
                engine.write_zip(src, archive)
                sha = digest(archive)
                if sha in args.revoked:
                    raise ValueError("Revoked archive")
                path = args.out / f"{host}-{part}-{sha}.zip"
                shutil.move(archive, path)
                version = args.catalog if part == "catalog" else args.runtime
                signature = sign(path, "catalogArchive" if part == "catalog" else "runtimeArchive", keys)
                target[part] = dict(signature, url=f"{RELEASE}v{version}/{path.name}", size=path.stat().st_size, sha256=sha)
            feed["target"] = target
        raw = base / "payload.json"
        dump(raw, feed)
        dump(args.out / f"runtime-{host}.json",
             dict(sign(raw, "runtimeChannel", keys), payload=encode(raw.read_bytes())))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", choices=[WINDOWS, MAC], required=True)
    for arg in ("runtime", "catalog", "launcher"):
        parser.add_argument("--" + arg, required=True)
    parser.add_argument("--state", default="active", choices=["active", "paused", "revoked"])
    parser.add_argument("--revoked", action="append", default=[])
    parser.add_argument("--revision", type=int, required=True)
    parser.add_argument("--audit", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    create(parser.parse_args(), json.loads(KEYS.read_bytes()))
