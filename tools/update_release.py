"""Build immutable update metadata. Never publishes a channel or contacts Pages."""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from brand_config import MAC_LAUNCHER_BUNDLE_ID
from stage_release_installers import direct_downloads
from release_version import (ROOT, bundle_build, extract_changelog_section,
                             generate_commit_changelog, normalize_tag, read_commits)

KEYS = ROOT / "frontend/Sources/KartoCore/Resources/update-keys.json"
RELEASE = "https://github.com/wufulin/Karto/releases/download/"


def encode(raw):
    return base64.b64encode(raw).decode("ascii")


def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def sign(path, role, keys, *, ephemeral=None):
    if ephemeral is None:
        key_id = os.environ[f"{role.upper()}_KEY_ID"]
        pem = base64.b64decode(os.environ[f"{role.upper()}_KEY_B64"], validate=True)
    else:
        key_id, pem = ephemeral
    public = keys[role][key_id]
    with tempfile.TemporaryDirectory() as scratch:
        private = Path(scratch) / "private.pem"
        private.write_bytes(pem)
        derived = subprocess.check_output(["openssl", "pkey", "-in", private, "-pubout", "-outform", "DER"],
                                          timeout=10, stdin=subprocess.DEVNULL)
        if derived != bytes.fromhex("302a300506032b6570032100") + base64.b64decode(public, validate=True):
            raise ValueError(f"{role} public key mismatch")
        signature = subprocess.check_output(["openssl", "pkeyutl", "-sign", "-rawin",
                                             "-inkey", private, "-in", path], timeout=60)
    return {"keyId": key_id, "signature": encode(signature)}


def check_keys(keys):
    if set(keys) - {"sparkle"} != {"channel", "manifest", "tauri", "dmg"}:
        raise ValueError("Missing update key roles")
    for role, group in keys.items():
        for name, key in group.items():
            raw = base64.b64decode(key, validate=True)
            if not name or (role != "tauri" and len(raw) != 32) or (
                    role == "tauri" and not raw.startswith(b"untrusted comment: ")):
                raise ValueError(f"Invalid public key for {role}")
    values = [v for group in keys.values() for v in group.values()]
    if len(values) != len(set(values)) or (values and not all(keys.values())):
        raise ValueError("Enroll independent keys for all roles together")
    return bool(values)


def sign_sparkle(path, artifact, keys, version, build, *, release=RELEASE, ephemeral=None):
    """Sparkle 2.11 signed feed format, verified against upstream sign_update in macOS tests."""
    if (path.name != f"Karto-{version}-macos-arm64.dmg" or
            artifact["url"] != f"{release}v{version}/{path.name}" or
            digest(path) != artifact["sha256"] or path.stat().st_size != artifact["size"]):
        raise ValueError("Sparkle must sign the final versioned DMG")
    signed = sign(path, "sparkle", keys, ephemeral=ephemeral)
    signature = signed["signature"]
    feed = path.parent / "appcast.xml"
    payload = (
        '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">\n'
        '<channel><title>Karto</title>\n'
        f'<sparkle:bundleIdentifier>{MAC_LAUNCHER_BUNDLE_ID}</sparkle:bundleIdentifier>\n'
        f'<item><sparkle:version>{bundle_build(build)}</sparkle:version>\n'
        f'<sparkle:shortVersionString>{version}</sparkle:shortVersionString>\n'
        '<sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>\n'
        f'<enclosure url="{artifact["url"]}" length="{artifact["size"]}" type="application/octet-stream" '
        f'kartoSHA256="{artifact["sha256"]}" kartoBundleID="{MAC_LAUNCHER_BUNDLE_ID}" '
        f'sparkle:edSignature="{signature}"/></item></channel></rss>\n'
    ).encode()
    feed.write_bytes(payload)
    seal = sign(feed, "sparkle", keys, ephemeral=ephemeral)
    if signed["keyId"] != seal["keyId"] or digest(path) != artifact["sha256"]:
        raise ValueError("Sparkle key or DMG changed while signing")
    trailer = f'<!-- sparkle-signatures:\nedSignature: {seal["signature"]}\nlength: {len(payload)}\n-->\n'
    feed.write_bytes(payload + trailer.encode())
    artifact["sparkle"] = dict(appcastUrl=f"{release}v{version}/appcast.xml",
                               keyId=signed["keyId"], edSignature=signature, appcastSha256=digest(feed))


def assemble(assets, meta, keys, version, build, commit, notes):
    tag, display, _, preview = normalize_tag(version)
    bundle_build(build)
    if version != display or not re.fullmatch("[0-9a-f]{40}", commit) or not check_keys(keys):
        raise ValueError("Invalid update identity")
    mac, win = [json.loads((meta / f"{p}.json").read_text()) for p in ("macos", "windows")]
    if any(m["version"] != version or m["buildNumber"] != build for m in (mac, win)):
        raise ValueError("Installer metadata mismatch")
    if not mac["signed"] or not mac["notarized"] or mac["sha256"] != digest(assets / mac["artifact"]):
        raise ValueError("Expected final notarized DMG")
    files = {"dmg": mac["artifact"], "nsis": win["nsis"]}
    if not preview:
        files["msi"] = win["msi"]
    aliases = {} if preview else direct_downloads(mac, win)
    if set(files.values()) | set(aliases) != {p.name for p in assets.iterdir()}:
        raise ValueError("Expected exactly the final installers and direct downloads")
    for alias, original in aliases.items():
        if digest(assets / alias) != digest(assets / original):
            raise ValueError("Direct download differs from versioned installer")
    artifacts = {}
    for kind, name in files.items():
        path = assets / name
        platform = "macos-arm64" if kind == "dmg" else "windows-x64"
        if kind == "dmg":
            signed = sign(path, "dmg", keys)
            sig = {"kind": "ed25519", "keyId": signed["keyId"], "value": signed["signature"]}
            (assets / (name + ".sig")).write_text(json.dumps(signed))
            status = "notarized"
        else:
            key_id = os.environ["TAURI_KEY_ID"]
            public = keys["tauri"][key_id]
            # Install the pinned CLI before providing this job with signing material.
            env = {k: v for k, v in os.environ.items() if k in
                   ("PATH", "HOME", "TAURI_SIGNING_PRIVATE_KEY", "TAURI_SIGNING_PRIVATE_KEY_PASSWORD")}
            subprocess.run(["tauri", "signer", "sign", "--app-version", version, path],
                           env=env, timeout=90, check=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
            value = (assets / (name + ".sig")).read_text().strip()
            subprocess.run(["cargo", "run", "--locked", "--offline", "--manifest-path", "windows/Cargo.toml",
                            "-p", "karto-core", "--example", "verify_update", "--", path, public, version, value],
                           check=True, timeout=120, env={"PATH": os.environ["PATH"], "HOME": os.environ["HOME"]})
            sig = {"kind": "tauri", "keyId": key_id, "value": value}
            status = "signed" if win["signed"] else "unsigned"
        artifacts[f"{platform}-{kind}"] = dict(
            platform=platform, installerType=kind, minOs="14.0.0" if kind == "dmg" else "10.0.22000",
            url=f"{RELEASE}{tag}/{name}", size=path.stat().st_size, sha256=digest(path),
            systemSignature=status, signature=sig)
    if keys.get("sparkle") and not preview:
        artifact = artifacts["macos-arm64-dmg"]
        if artifact["sha256"] != mac["sha256"]:
            raise ValueError("Final DMG changed after notarization")
        sign_sparkle(assets / files["dmg"], artifact, keys, version, build)
    manifest = dict(schemaVersion=1, releaseVersion=version, buildNumber=build, sourceCommit=commit,
                    notes=notes, artifacts=artifacts)
    path = assets / "update-manifest.json"
    path.write_bytes(json.dumps(manifest, ensure_ascii=False, sort_keys=True).encode())
    (assets / "update-manifest.json.sig").write_text(json.dumps(sign(path, "manifest", keys)))
    return manifest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", type=int, required=True)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--base", default="")
    args = parser.parse_args()
    keys = json.loads(KEYS.read_text())
    if not check_keys(keys):
        if os.environ.get("KARTO_UPDATE_SIGNING") == "enabled":
            raise ValueError("Signing enabled without enrolled keys")
        print("No enrolled update roots. Installer-only release.")
        return
    if os.environ.get("KARTO_UPDATE_SIGNING") != "enabled":
        raise ValueError("Enrolled update roots require the protected signing job")
    changes = extract_changelog_section(ROOT / "CHANGELOG.md", args.version) or generate_commit_changelog(
        read_commits(ROOT, args.base, args.commit))
    notes = [s.strip("# -*")[:400] for s in changes.splitlines() if s.strip("# -*")][:8]
    assemble(Path("release-assets"), Path("release-meta"), keys, args.version, args.build, args.commit, {"en": notes})


if __name__ == "__main__":
    main()
