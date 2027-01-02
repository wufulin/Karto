"""Make a short-lived, loopback-only GU3 pair. No publishing or installation."""
from __future__ import annotations

import datetime as dt
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

import package_macos_app as pkg
import update_release as release
from release_version import bundle_build

ORIGIN = "https://localhost:18443/"
A, B = "0.0.1", "0.0.2"
SLOT = "macos-arm64-dmg"
SIGN_UPDATE = release.ROOT / "frontend/.build/artifacts/frontend/Sparkle/bin/sign_update"


def openssl(*args, data=b""):
    return subprocess.check_output(["openssl", *args], input=data, timeout=20)


def disposable_keys():
    secrets, roots = {}, {}
    for role in ("sparkle", "dmg", "manifest", "channel"):
        pem = openssl("genpkey", "-algorithm", "ED25519")
        public = openssl("pkey", "-pubout", "-outform", "DER", data=pem)[-32:]
        roots[role] = {"gu3": release.encode(public)}
        secrets[role] = pem
    return roots, secrets


def check_binary(path):
    executable = path.read_bytes()
    if (any((ORIGIN + suffix).encode() not in executable for suffix in ("stable.json", "v"))
            or b"https://wufulin.github.io/Karto/updates/v1/stable.json" in executable):
        raise ValueError("Expected the isolated KARTO_GU3 arm64 binary")
    # Xcode 16 treats every argument after -verify_arch as an architecture.
    subprocess.run(["lipo", path, "-verify_arch", "arm64"], check=True, timeout=15)


def inspect_app(app, roots, version, build, *, signed):
    contents = app / "Contents"
    plist = plistlib.loads((contents / "Info.plist").read_bytes())
    embedded = pkg.update_keys_resource(contents / "Resources")
    expected = plistlib.loads(pkg.build_info_plist(display_version=version, plist_version=version,
                                                 build_number=build, sparkle_key=roots["sparkle"]["gu3"]))
    if expected != plist or json.loads(embedded.read_bytes()) != roots:
        raise ValueError("Mounted GU3 version, update policy or public keys differ")
    check_binary(contents / "MacOS/KartoApp")
    framework = contents / "Frameworks/Sparkle.framework"
    nested = [framework / "Versions/B" / name for name in (
        "Autoupdate", "Updater.app", "XPCServices/Installer.xpc", "XPCServices/Downloader.xpc")]
    team = None
    for component in [app, framework, *nested]:
        pkg.run_cmd(["codesign", "--verify", "--strict", str(component)])
        if signed:
            info = pkg.run_cmd(["codesign", "-dvv", str(component)]).stderr
            match = re.search(r"^TeamIdentifier=([A-Z0-9]{10})$", info, re.MULTILINE)
            if (not match or (team and team != match[1]) or "(runtime)" not in info
                    or "Timestamp=" not in info or "Authority=Developer ID Application:" not in info):
                raise ValueError(f"Untrusted nested signature: {component.name}")
            team = match[1]
    return team


def write_feed(root, meta, roots, secrets, commit):
    version, build = meta["version"], meta["buildNumber"]
    directory = root / "site" / ("v" + B)
    path = directory / meta["artifact"]
    if (version != B or not meta["signed"] or not meta["notarized"] or not meta["notary_submission_id"]
            or meta["sha256"] != release.digest(path) or meta["size_bytes"] != path.stat().st_size):
        raise ValueError("Expected final, notarized GU3 B")
    base = ORIGIN + directory.name + "/"
    manual = release.sign(path, "dmg", roots, ephemeral=("gu3", secrets["dmg"]))
    artifact = dict(platform="macos-arm64", installerType="dmg", minOs="14.0.0", systemSignature="notarized",
                    url=base + path.name, size=meta["size_bytes"], sha256=meta["sha256"],
                    signature=dict(kind="ed25519", keyId="gu3", value=manual["signature"]))
    release.sign_sparkle(path, artifact, roots, version, build, release=ORIGIN,
                         ephemeral=("gu3", secrets["sparkle"]))
    manifest = directory / "update-manifest.json"
    pkg.write_metadata(manifest, dict(schemaVersion=1, buildNumber=build, releaseVersion=version,
                                     sourceCommit=commit, artifacts={SLOT: artifact},
                                     notes={"en": ["Isolated GU3 rehearsal"], "zh-Hans": ["GU3 隔离演练"]}))
    seal = release.sign(manifest, "manifest", roots, ephemeral=("gu3", secrets["manifest"]))
    pkg.write_metadata(directory / (manifest.name + ".sig"), seal)
    pointer = dict(state="active", manifestUrl=base + manifest.name, manifestSha256=release.digest(manifest))
    now = dt.datetime.now(dt.timezone.utc)
    with tempfile.TemporaryDirectory() as tmp:
        payload = Path(tmp) / "payload"
        for revision, name in enumerate(("stable", "paused", "revoked"), 1):
            index = dict(schemaVersion=1, revision=revision, channel="stable", notices=[],
                         targets={SLOT: {"state": "paused"} if name == "paused" else pointer},
                         issuedAt=now.strftime("%Y-%m-%dT%H:%M:%SZ"),
                         expiresAt=(now + dt.timedelta(days=3)).strftime("%Y-%m-%dT%H:%M:%SZ"),
                         revokedSha256=[artifact["sha256"]] if name == "revoked" else [])
            pkg.write_metadata(payload, index)
            envelope = release.sign(payload, "channel", roots, ephemeral=("gu3", secrets["channel"]))
            envelope["payload"] = release.encode(payload.read_bytes())
            folder = root / "site" if name == "stable" else root / "withdrawals"
            pkg.write_metadata(folder / (name + ".json"), envelope)

    verify_sparkle(secrets["sparkle"], path, artifact["sparkle"]["edSignature"])
    if release.digest(path) != meta["sha256"]:
        raise ValueError("B changed after signing")


def verify_sparkle(key, path, signature):
    seed = openssl("pkey", "-outform", "DER", data=key)[-32:]
    for args in ([path, signature], [path.with_name("appcast.xml")]):
        subprocess.run([SIGN_UPDATE, "--verify", "--ed-key-file", "-", *args],
                       input=release.encode(seed).encode(), timeout=60, check=True)


def main():
    args = pkg.build_parser().parse_args()
    if (args.command != "build" or not args.require_notarize or args.skip_verify_mount
            or os.environ.get("GITHUB_REF") != "refs/heads/main"
            or os.environ.get("GITHUB_EVENT_NAME") != "workflow_dispatch"):
        raise ValueError("GU3 requires the manual main signing job with full notarization checks")
    check_binary(Path(args.bin_dir) / "KartoApp")
    root = Path("dist/gu3")
    root.mkdir(parents=True)
    roots, secrets = disposable_keys()
    commit = os.environ["GITHUB_SHA"]
    teams, pair = [], {}
    for version, build in ((A, args.build_number), (B, args.build_number + 1)):
        args.version, args.build_number = version, build
        args.out_dir = str(root / "baseline" if version == A else root / "site" / ("v" + B))
        pkg.cmd_build(args, gu3_keys=roots, inspect_app=lambda app: teams.append(
            inspect_app(app, roots, version, build, signed=True)))
        meta = json.loads(Path(args.meta_out).read_bytes())
        del meta["sign_identity"]
        pair[version] = meta
        print(f"Verified GU3 {version} ({bundle_build(build)}), embedded roots and nested code")
    if len(teams) != 2 or not teams[0] or teams[0] != teams[1]:
        raise ValueError("GU3 signer changed")
    write_feed(root, pair[B], roots, secrets, commit)
    pkg.write_metadata(root / "pair.json", dict(commit=commit, keys=roots, versions=pair))


if __name__ == "__main__":
    main()
