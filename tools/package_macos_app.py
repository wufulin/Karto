#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Karto Contributors
"""Build, Developer ID sign, Apple-notarize, staple, and verify Karto macOS .app/.dmg installers.

Zero third-party Python dependencies (Python 3.12 stdlib only). Shared single source of truth for
both local macOS releases and `.github/workflows/release.yml`.

Subcommands:
  doctor   Inspect local Developer ID certificates and notarization credential readiness
  build    Build Karto.app, audit licenses/hygiene, sign, package .dmg, and optionally notarize
  notarize Submit an already-signed .dmg to Apple Notary Service, staple, and verify Gatekeeper
  verify   Verify codesign, Hardened Runtime, notarization staple, and Gatekeeper on a .dmg
"""
from __future__ import annotations

import argparse
import dataclasses
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Sequence

TOOLS_DIR = Path(__file__).resolve().parent
ROOT = TOOLS_DIR.parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import brand_config as BC  # noqa: E402
import dmg_layout  # noqa: E402
import generate_release_sbom as release_sbom  # noqa: E402

IDENTITY_LINE_RE = re.compile(r'^\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"([^"]+)"(?:\s+\(([^)]+)\))?\s*$')
TEAM_ID_RE = re.compile(r"\(([A-Z0-9]{10})\)\s*$")
SEMVER_PREFIX_RE = re.compile(r"^(\d+\.\d+\.\d+)")
AUTHKEY_FILENAME_RE = re.compile(r"^AuthKey_([A-Za-z0-9]+)\.p8$")
MACHO_MAGICS = {
    b"\xfe\xed\xfa\xce",  # MH_MAGIC
    b"\xce\xfa\xed\xfe",  # MH_CIGAM
    b"\xfe\xed\xfa\xcf",  # MH_MAGIC_64
    b"\xcf\xfa\xed\xfe",  # MH_CIGAM_64
    b"\xca\xfe\xba\xbe",  # FAT_MAGIC
    b"\xbe\xba\xfe\xca",  # FAT_CIGAM
    b"\xca\xfe\xba\xbf",  # FAT_MAGIC_64
    b"\xbf\xba\xfe\xca",  # FAT_CIGAM_64
}
ICON_SOURCE_REL = Path("frontend/Sources/KartoLauncher/Resources/Brand/KartoDockIcon.png")
MINIMUM_MACOS_VERSION = "14.0"


class PackagingError(RuntimeError):
    """Expected operator-facing error during macOS packaging, signing, or notarization."""


@dataclasses.dataclass(frozen=True)
class SigningIdentity:
    sha1: str
    name: str
    status: str = ""

    @property
    def is_developer_id_application(self) -> bool:
        return self.name.startswith("Developer ID Application:") and not self.status

    @property
    def team_id(self) -> str:
        match = TEAM_ID_RE.search(self.name)
        return match.group(1) if match else ""


@dataclasses.dataclass(frozen=True)
class NotaryAuth:
    mode: str  # "keychain_profile" | "api_key" | "apple_id"
    keychain_profile: str = ""
    keychain_path: str = ""
    api_key_path: str = ""
    api_key_id: str = ""
    api_issuer: str = ""
    apple_id: str = ""
    apple_team_id: str = ""
    apple_password: str = ""

    def to_cli_args(self) -> list[str]:
        if self.mode == "keychain_profile":
            args = ["--keychain-profile", self.keychain_profile]
            if self.keychain_path:
                args.extend(["--keychain", self.keychain_path])
            return args
        if self.mode == "api_key":
            return [
                "--key",
                self.api_key_path,
                "--key-id",
                self.api_key_id,
                "--issuer",
                self.api_issuer,
            ]
        if self.mode == "apple_id":
            return [
                "--apple-id",
                self.apple_id,
                "--team-id",
                self.apple_team_id,
                "--password",
                self.apple_password,
            ]
        raise PackagingError(f"Unsupported notarization auth mode: {self.mode}")

    def safe_summary(self) -> str:
        if self.mode == "keychain_profile":
            return f"keychain profile '{self.keychain_profile}'"
        if self.mode == "api_key":
            return f"App Store Connect API key {self.api_key_id} ({Path(self.api_key_path).name})"
        if self.mode == "apple_id":
            return f"Apple ID {self.apple_id} (team {self.apple_team_id})"
        return self.mode


def say(msg: str) -> None:
    print(f"[macos-pkg] {msg}", flush=True)


def run_cmd(
    cmd: Sequence[str],
    *,
    cwd: Path | None = None,
    check: bool = True,
    capture: bool = True,
    redact_indices: set[int] | None = None,
) -> subprocess.CompletedProcess[str]:
    res = subprocess.run(
        list(cmd),
        cwd=str(cwd) if cwd else None,
        capture_output=capture,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=False,
    )
    if check and res.returncode != 0:
        safe_cmd = [
            "<redacted>" if (redact_indices and idx in redact_indices) else part
            for idx, part in enumerate(cmd)
        ]
        detail = (res.stderr or res.stdout or "").strip()
        raise PackagingError(
            f"Command failed ({res.returncode}): {' '.join(safe_cmd)}"
            + (f"\n{detail}" if detail else "")
        )
    return res


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def normalize_version(raw_version: str) -> tuple[str, str]:
    """Return `(safe_display_version, numeric_plist_version)` matching release.yml semantics."""
    stripped = raw_version.strip().lstrip("vV")
    safe_version = re.sub(r"[^A-Za-z0-9._-]+", "-", stripped).strip("-")
    if not safe_version:
        safe_version = "0.0.0-dev"
    match = SEMVER_PREFIX_RE.match(safe_version)
    plist_version = match.group(1) if match else "0.0.0"
    return safe_version, plist_version


def detect_git_version(repo_root: Path) -> str:
    res = run_cmd(["git", "describe", "--tags", "--always"], cwd=repo_root, check=False)
    if res.returncode == 0 and res.stdout.strip():
        return res.stdout.strip()
    return "0.0.0-dev"


def parse_codesign_identities(output: str) -> list[SigningIdentity]:
    identities: list[SigningIdentity] = []
    for line in output.splitlines():
        match = IDENTITY_LINE_RE.match(line)
        if not match:
            continue
        identities.append(
            SigningIdentity(
                sha1=match.group(1).upper(),
                name=match.group(2).strip(),
                status=(match.group(3) or "").strip(),
            )
        )
    return identities


def list_codesign_identities(keychain: str = "") -> list[SigningIdentity]:
    cmd = ["security", "find-identity", "-v", "-p", "codesigning"]
    if keychain:
        cmd.append(keychain)
    res = run_cmd(cmd, check=False)
    if res.returncode != 0:
        return []
    return parse_codesign_identities(res.stdout)


def resolve_signing_identity(
    requested: str,
    *,
    allow_unsigned: bool = False,
    identities: Sequence[SigningIdentity] | None = None,
    keychain: str = "",
) -> tuple[str, bool, str]:
    """Resolve `(codesign_arg, is_developer_id, human_label)`.

    - `requested == "-"`: explicit ad-hoc unsigned mode.
    - `requested == "auto"` (or empty): auto-select unique valid `Developer ID Application` identity.
    - Any other value: use that explicit identity (matched against Keychain when available).
    """
    raw = requested.strip()
    if raw == "-":
        return "-", False, "ad-hoc (unsigned)"

    available = list(identities) if identities is not None else list_codesign_identities(keychain)
    dev_ids = [ident for ident in available if ident.is_developer_id_application]

    if not raw or raw.lower() == "auto":
        if len(dev_ids) == 1:
            chosen = dev_ids[0]
            return chosen.name, True, chosen.name
        if len(dev_ids) > 1:
            listing = "\n".join(f"  - {d.name} [{d.sha1}]" for d in dev_ids)
            raise PackagingError(
                "Multiple Developer ID Application certificates found; pass --sign-identity explicitly:\n"
                + listing
            )
        if allow_unsigned:
            return "-", False, "ad-hoc (unsigned)"
        raise PackagingError(
            "No valid 'Developer ID Application' certificate found in Keychain. "
            "Install a Developer ID Application certificate or pass --unsigned / --allow-unsigned."
        )

    upper = raw.upper()
    for ident in available:
        if ident.name == raw or ident.sha1 == upper:
            if ident.status:
                raise PackagingError(
                    f"Signing identity '{ident.name}' is not valid ({ident.status})."
                )
            return ident.name, ident.is_developer_id_application, ident.name

    # Allow explicit identity names even in isolated test/CI environments where keychain lookup
    # may differ from the search list; validate prefix for Developer ID classification.
    is_dev_id = raw.startswith("Developer ID Application:") or bool(re.fullmatch(r"[0-9A-Fa-f]{40}", raw))
    return raw, is_dev_id, raw


def discover_local_api_keys(search_dir: Path | None = None) -> list[tuple[str, Path]]:
    base = search_dir if search_dir is not None else (Path.home() / ".appstoreconnect" / "private_keys")
    if not base.is_dir():
        return []
    found: list[tuple[str, Path]] = []
    for child in sorted(base.iterdir()):
        if not child.is_file():
            continue
        match = AUTHKEY_FILENAME_RE.match(child.name)
        if match:
            found.append((match.group(1), child))
    return found


def resolve_notary_auth(
    args: argparse.Namespace,
    *,
    env: dict[str, str] | None = None,
    private_keys_dir: Path | None = None,
) -> NotaryAuth | None:
    env_map = os.environ if env is None else env

    profile = (
        getattr(args, "notary_profile", "")
        or env_map.get("KARTO_NOTARY_PROFILE", "")
        or env_map.get("APPLE_NOTARY_PROFILE", "")
    ).strip()
    keychain_path = (
        getattr(args, "notary_keychain", "") or env_map.get("KARTO_NOTARY_KEYCHAIN", "")
    ).strip()
    if profile:
        return NotaryAuth(
            mode="keychain_profile",
            keychain_profile=profile,
            keychain_path=keychain_path,
        )

    api_key_path = (
        getattr(args, "notary_key", "") or env_map.get("APPLE_API_KEY_PATH", "")
    ).strip()
    api_key_id = (
        getattr(args, "notary_key_id", "") or env_map.get("APPLE_API_KEY_ID", "")
    ).strip()
    api_issuer = (
        getattr(args, "notary_issuer", "") or env_map.get("APPLE_API_ISSUER_ID", "")
    ).strip()

    if api_issuer or api_key_path or api_key_id:
        # Auto-resolve key_id / key_path from AuthKey_<ID>.p8 when possible
        if api_key_path and not api_key_id:
            match = AUTHKEY_FILENAME_RE.match(Path(api_key_path).name)
            if match:
                api_key_id = match.group(1)
        if not api_key_path:
            discovered = discover_local_api_keys(private_keys_dir)
            if api_key_id:
                for kid, path in discovered:
                    if kid == api_key_id:
                        api_key_path = str(path)
                        break
            elif len(discovered) == 1:
                api_key_id, key_file = discovered[0]
                api_key_path = str(key_file)

        if api_key_path and api_key_id and api_issuer:
            resolved_key = Path(api_key_path).expanduser()
            if not resolved_key.is_file():
                raise PackagingError(f"App Store Connect API key file not found: {resolved_key}")
            return NotaryAuth(
                mode="api_key",
                api_key_path=str(resolved_key),
                api_key_id=api_key_id,
                api_issuer=api_issuer,
            )
        missing = [
            name
            for name, val in (
                ("--notary-key / APPLE_API_KEY_PATH", api_key_path),
                ("--notary-key-id / APPLE_API_KEY_ID", api_key_id),
                ("--notary-issuer / APPLE_API_ISSUER_ID", api_issuer),
            )
            if not val
        ]
        raise PackagingError(
            "Incomplete App Store Connect API Key notarization configuration; missing: "
            + ", ".join(missing)
        )

    apple_id = (getattr(args, "apple_id", "") or env_map.get("APPLE_ID", "")).strip()
    apple_team_id = (getattr(args, "apple_team_id", "") or env_map.get("APPLE_TEAM_ID", "")).strip()
    apple_password = (
        getattr(args, "apple_password", "") or env_map.get("APPLE_APP_PASSWORD", "")
    ).strip()

    if apple_id or apple_password:
        if apple_id and apple_team_id and apple_password:
            return NotaryAuth(
                mode="apple_id",
                apple_id=apple_id,
                apple_team_id=apple_team_id,
                apple_password=apple_password,
            )
        missing = [
            name
            for name, val in (
                ("--apple-id / APPLE_ID", apple_id),
                ("--apple-team-id / APPLE_TEAM_ID", apple_team_id),
                ("--apple-password / APPLE_APP_PASSWORD", apple_password),
            )
            if not val
        ]
        raise PackagingError(
            "Incomplete Apple ID notarization configuration; missing: " + ", ".join(missing)
        )

    return None


def build_info_plist(*, display_version: str, plist_version: str, build_number: int | None = None,
                     sparkle_key: str | None = None) -> bytes:
    from release_version import bundle_build
    payload = {
        "CFBundleDevelopmentRegion": "en",
        "CFBundleDisplayName": BC.APP_NAME,
        "CFBundleExecutable": "KartoApp",
        "CFBundleIconFile": "AppIcon",
        "CFBundleIdentifier": BC.MAC_LAUNCHER_BUNDLE_ID,
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundleLocalizations": ["en", "zh-Hans"],
        "CFBundleName": BC.APP_NAME,
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": plist_version,
        "KartoReleaseVersion": display_version,
        "CFBundleVersion": bundle_build(build_number) if build_number is not None else plist_version,
        **({"KartoBuildNumber": build_number} if build_number is not None else {}),
        "LSApplicationCategoryType": "public.app-category.utilities",
        "LSMinimumSystemVersion": MINIMUM_MACOS_VERSION,
        "NSHighResolutionCapable": True,
        "NSHumanReadableCopyright": "Copyright © 2026 Karto Contributors. MIT License.",
        "NSPrincipalClass": "NSApplication",
        "SUEnableAutomaticChecks": False,
        "SUAutomaticallyUpdate": False,
        "SUAllowsAutomaticUpdates": False,
        "SUSendProfileInfo": False,
        "SUVerifyUpdateBeforeExtraction": True,
        "SURequireSignedFeed": True,
        "SURequireFeedBundleIdentifier": True,
        "SUSignedFeedFailureExpirationInterval": 0,
        "SUAllowsKeyRotationBeforeExtraction": False,
        "SUAllowsPackageUpdates": False,
        **({"SUPublicEDKey": sparkle_key} if sparkle_key else {}),
    }
    return plistlib.dumps(payload, fmt=plistlib.FMT_XML, sort_keys=True)


def generate_icns(icon_src: Path, dest_icns: Path) -> bool:
    if not icon_src.is_file():
        return False
    with tempfile.TemporaryDirectory(prefix="karto-iconset-") as tmp:
        iconset = Path(tmp) / "AppIcon.iconset"
        iconset.mkdir(parents=True, exist_ok=True)
        for sz in (16, 32, 128, 256, 512):
            run_cmd(
                ["sips", "-z", str(sz), str(sz), str(icon_src), "--out", str(iconset / f"icon_{sz}x{sz}.png")]
            )
            dbl = sz * 2
            run_cmd(
                [
                    "sips",
                    "-z",
                    str(dbl),
                    str(dbl),
                    str(icon_src),
                    "--out",
                    str(iconset / f"icon_{sz}x{sz}@2x.png"),
                ]
            )
        dest_icns.parent.mkdir(parents=True, exist_ok=True)
        run_cmd(["iconutil", "-c", "icns", str(iconset), "-o", str(dest_icns)])
    return dest_icns.is_file()


def is_macho_file(path: Path) -> bool:
    if not path.is_file() or path.is_symlink():
        return False
    try:
        with path.open("rb") as fh:
            magic = fh.read(4)
    except OSError:
        return False
    return magic in MACHO_MAGICS


def find_nested_sign_targets(app_bundle: Path) -> list[Path]:
    """Return nested Mach-O binaries/frameworks inside `app_bundle` in inside-out order.

    Excludes the main app executable (`Contents/MacOS/KartoApp`) and resource-only `.bundle`
    directories (such as `Karto_KartoLauncher.bundle`) which are sealed into the main app signature.
    """
    main_exec = (app_bundle / "Contents" / "MacOS" / "KartoApp").resolve()
    targets: list[Path] = []
    for path in sorted(app_bundle.rglob("*"), key=lambda p: (-len(p.parts), str(p))):
        if path.is_symlink():
            continue
        if path.is_file() and is_macho_file(path):
            if path.resolve() == main_exec:
                continue
            targets.append(path)
        elif path.is_dir() and path.suffix in {".framework", ".xpc", ".appex", ".app"}:
            if path.resolve() == app_bundle.resolve():
                continue
            targets.append(path)
    return targets


def clean_bundle_detritus(root: Path) -> None:
    for ds in root.rglob(".DS_Store"):
        if ds.is_file():
            ds.unlink()
    if sys.platform == "darwin":
        run_cmd(["xattr", "-cr", str(root)], check=False)


def update_keys_resource(resources: Path) -> Path:
    # SwiftPM's Darwin bundle layout depends on the selected build system.
    resource, = (resources / "Karto_KartoCore.bundle").rglob("update-keys.json")
    return resource


def assemble_app_bundle(
    *,
    repo_root: Path,
    bin_dir: Path,
    stage_dir: Path,
    display_version: str,
    plist_version: str,
    build_number: int | None = None,
    generate_icon: bool = True,
    gu3_keys: dict | None = None,
) -> Path:
    executable = bin_dir / "KartoApp"
    if not executable.is_file():
        raise PackagingError(f"Built KartoApp executable not found at {executable}")

    if stage_dir.exists():
        shutil.rmtree(stage_dir)
    app_bundle = stage_dir / f"{BC.APP_NAME}.app"
    macos_dir = app_bundle / "Contents" / "MacOS"
    resources_dir = app_bundle / "Contents" / "Resources"
    licenses_dir = resources_dir / "LICENSES"
    macos_dir.mkdir(parents=True, exist_ok=True)
    licenses_dir.mkdir(parents=True, exist_ok=True)

    dest_exec = macos_dir / "KartoApp"
    shutil.copy2(executable, dest_exec)
    dest_exec.chmod(0o755)

    framework = bin_dir / "Sparkle.framework"
    version = framework / "Versions/B"
    for component in ("Autoupdate", "Sparkle", "Updater.app/Contents/MacOS/Updater",
                      "XPCServices/Downloader.xpc/Contents/MacOS/Downloader",
                      "XPCServices/Installer.xpc/Contents/MacOS/Installer"):
        if not (version / component).is_file() or not os.access(version / component, os.X_OK):
            raise PackagingError(f"Missing Sparkle executable: {component}")
    info = plistlib.loads((version / "Resources/Info.plist").read_bytes())
    if info["CFBundleShortVersionString"] != "2.11.0" or not (framework / "Sparkle").samefile(version / "Sparkle"):
        raise PackagingError("Wrong Sparkle version or broken framework links")
    shutil.copytree(framework, app_bundle / "Contents/Frameworks/Sparkle.framework", symlinks=True)
    roots = json.loads((repo_root / "frontend/Sources/KartoCore/Resources/update-keys.json").read_text())
    if gu3_keys is not None:
        roots = gu3_keys
    sparkle = roots.get("sparkle", {})
    if len(sparkle) > 1:
        raise PackagingError("Rotate Sparkle keys with a manual bridge release")

    for bundle in sorted(bin_dir.glob("*.bundle")):
        if bundle.is_dir():
            shutil.copytree(bundle, resources_dir / bundle.name, symlinks=True)

    if gu3_keys is not None:
        # Only change the staged copy. Never edit SwiftPM inputs or its cached bundle.
        update_keys_resource(resources_dir).write_text(json.dumps(gu3_keys))

    if generate_icon:
        icon_src = repo_root / ICON_SOURCE_REL
        if icon_src.is_file():
            generate_icns(icon_src, resources_dir / "AppIcon.icns")

    (app_bundle / "Contents" / "Info.plist").write_bytes(
        build_info_plist(display_version=display_version, plist_version=plist_version, build_number=build_number,
                         sparkle_key=next(iter(sparkle.values()), None))
    )

    for license_name in release_sbom.REQUIRED_LICENSE_FILES:
        src = repo_root / license_name
        if not src.is_file():
            raise PackagingError(f"Required license file missing from repository: {src}")
        shutil.copy2(src, licenses_dir / license_name)

    clean_bundle_detritus(stage_dir)
    return app_bundle


def stage_installer_files(repo_root: Path, stage_dir: Path) -> None:
    source = repo_root / "design" / dmg_layout.BACKGROUND.name
    if not source.is_file():
        raise PackagingError(f"Missing DMG background: {source}")
    background = stage_dir / dmg_layout.BACKGROUND
    background.parent.mkdir()
    shutil.copyfile(source, background)
    (stage_dir / "Applications").symlink_to("/Applications")


def sign_app_bundle(
    app_bundle: Path,
    *,
    sign_identity: str,
    is_developer_id: bool,
    entitlements: Path | None = None,
    keychain: str = "",
) -> None:
    clean_bundle_detritus(app_bundle)

    if not is_developer_id:
        say(f"Ad-hoc signing {app_bundle.name} (unsigned distribution build)")
        run_cmd(["codesign", "--force", "--deep", "--sign", "-", str(app_bundle)])
        run_cmd(["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(app_bundle)])
        return

    say(f"Developer ID signing {app_bundle.name} with Hardened Runtime + timestamp")
    base_flags = ["--force", "--options", "runtime", "--timestamp", "--sign", sign_identity]
    if keychain:
        base_flags.extend(["--keychain", keychain])

    for nested in find_nested_sign_targets(app_bundle):
        say(f"  Signing nested code: {nested.relative_to(app_bundle)}")
        run_cmd(["codesign", *base_flags, str(nested)])

    app_cmd = ["codesign", *base_flags]
    if entitlements is not None:
        app_cmd.extend(["--entitlements", str(entitlements)])
    app_cmd.append(str(app_bundle))
    run_cmd(app_cmd)

    say(f"Verifying code signature on {app_bundle.name}")
    run_cmd(["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(app_bundle)])


def create_and_sign_dmg(
    *,
    stage_dir: Path,
    dmg_path: Path,
    volume_name: str,
    sign_identity: str,
    is_developer_id: bool,
    keychain: str = "",
) -> Path:
    dmg_path.parent.mkdir(parents=True, exist_ok=True)
    say(f"Creating DMG with Finder installation layout: {dmg_path.name}")
    # The background alias needs the real HFS+ file IDs. Convert the same volume
    # after writing its metadata so compression preserves those IDs.
    with tempfile.TemporaryDirectory(prefix="karto-dmg-") as tmp:
        writable = Path(tmp) / "installer.dmg"
        volume = Path(tmp) / "volume"
        volume.mkdir()
        run_cmd([
            "hdiutil", "create", "-fs", "HFS+", "-volname", volume_name,
            "-srcfolder", str(stage_dir), "-format", "UDRW", str(writable),
        ])
        run_cmd([
            "hdiutil", "attach", "-nobrowse", "-noautoopen", "-mountpoint", str(volume), str(writable),
        ])
        try:
            alias = dmg_layout.background_alias(volume, volume_name)
            (volume / ".DS_Store").write_bytes(dmg_layout.finder_layout(alias))
        finally:
            run_cmd(["hdiutil", "detach", str(volume), "-quiet"])
        run_cmd(["hdiutil", "convert", str(writable), "-format", "UDZO", "-ov", "-o", str(dmg_path)])

    if is_developer_id:
        say(f"Signing DMG with Developer ID + timestamp: {dmg_path.name}")
        cmd = ["codesign", "--force", "--timestamp", "--sign", sign_identity]
        if keychain:
            cmd.extend(["--keychain", keychain])
        cmd.append(str(dmg_path))
        run_cmd(cmd)
        run_cmd(["codesign", "--verify", "--verbose=2", str(dmg_path)])

    return dmg_path


def _redact_indices_for_notary(cmd: Sequence[str]) -> set[int]:
    redacted: set[int] = set()
    for idx, arg in enumerate(cmd):
        if arg in {"--password", "-p"} and idx + 1 < len(cmd):
            redacted.add(idx + 1)
    return redacted


def notarize_and_staple_dmg(dmg_path: Path, auth: NotaryAuth) -> dict:
    if not dmg_path.is_file():
        raise PackagingError(f"DMG file not found for notarization: {dmg_path}")

    say(f"Submitting {dmg_path.name} to Apple Notary Service via {auth.safe_summary()}...")
    auth_args = auth.to_cli_args()
    submit_cmd = [
        "xcrun",
        "notarytool",
        "submit",
        str(dmg_path),
        *auth_args,
        "--wait",
        "--output-format",
        "json",
    ]
    res = run_cmd(submit_cmd, check=False, redact_indices=_redact_indices_for_notary(submit_cmd))

    payload: dict = {}
    if res.stdout.strip():
        try:
            payload = json.loads(res.stdout)
        except json.JSONDecodeError:
            payload = {"raw_stdout": res.stdout.strip()}

    submission_id = str(payload.get("id", "")).strip()
    status = str(payload.get("status", "")).strip()

    if res.returncode != 0 or status != "Accepted":
        log_detail = ""
        if submission_id:
            log_cmd = ["xcrun", "notarytool", "log", submission_id, *auth_args]
            log_res = run_cmd(
                log_cmd,
                check=False,
                redact_indices=_redact_indices_for_notary(log_cmd),
            )
            log_detail = (log_res.stdout or log_res.stderr or "").strip()
        raise PackagingError(
            f"Apple notarization did not succeed (rc={res.returncode}, status={status!r}, id={submission_id!r})."
            + (f"\nstderr: {res.stderr.strip()}" if res.stderr.strip() else "")
            + (f"\nnotarytool log:\n{log_detail}" if log_detail else "")
        )

    say(f"Notarization ACCEPTED (submission id: {submission_id})")
    say(f"Stapling notarization ticket to {dmg_path.name}")
    run_cmd(["xcrun", "stapler", "staple", str(dmg_path)])
    run_cmd(["xcrun", "stapler", "validate", str(dmg_path)])
    say("Stapler validation PASSED")
    return payload


def verify_dmg_artifact(dmg_path: Path, *, expect_notarized: bool = False, verify_mount: bool = True,
                        inspect_app=None) -> dict:
    if not dmg_path.is_file():
        raise PackagingError(f"DMG not found: {dmg_path}")

    dmg_codesign = run_cmd(["codesign", "--verify", "--verbose=2", str(dmg_path)], check=False)
    dmg_signed = dmg_codesign.returncode == 0

    stapler = run_cmd(["xcrun", "stapler", "validate", str(dmg_path)], check=False)
    stapled = stapler.returncode == 0

    spctl_dmg = run_cmd(
        [
            "spctl",
            "--assess",
            "--type",
            "open",
            "--context",
            "context:primary-signature",
            "--verbose=4",
            str(dmg_path),
        ],
        check=False,
    )
    spctl_dmg_detail = (spctl_dmg.stderr or spctl_dmg.stdout or "").strip()

    app_codesign_ok = False
    app_spctl_ok = False
    app_spctl_detail = ""
    hardened_runtime = False

    if verify_mount:
        with tempfile.TemporaryDirectory(prefix="karto-dmg-mount-") as mount_tmp:
            mount_point = Path(mount_tmp) / "mnt"
            mount_point.mkdir(parents=True, exist_ok=True)
            run_cmd(
                [
                    "hdiutil",
                    "attach",
                    "-nobrowse",
                    "-noautoopen",
                    "-readonly",
                    "-mountpoint",
                    str(mount_point),
                    str(dmg_path),
                ]
            )
            try:
                mounted_app = mount_point / f"{BC.APP_NAME}.app"
                if not mounted_app.is_dir():
                    raise PackagingError(f"{BC.APP_NAME}.app not found inside mounted DMG {dmg_path.name}")

                app_verify = run_cmd(
                    ["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(mounted_app)],
                    check=False,
                )
                app_codesign_ok = app_verify.returncode == 0

                app_display = run_cmd(["codesign", "-dvv", str(mounted_app)], check=False)
                app_info_text = (app_display.stderr or "") + "\n" + (app_display.stdout or "")
                hardened_runtime = "flags=0x10000(runtime)" in app_info_text or "(runtime)" in app_info_text
                if expect_notarized:
                    dmg_display = run_cmd(["codesign", "-dvv", str(dmg_path)])
                    dmg_info = dmg_display.stderr + "\n" + dmg_display.stdout
                    team = re.search(r"^TeamIdentifier=([A-Z0-9]{10})$", app_info_text, re.MULTILINE)
                    if (not team or team.group(0) not in dmg_info.splitlines()
                            or f"Identifier={BC.MAC_LAUNCHER_BUNDLE_ID}" not in app_info_text.splitlines()
                            or not all("Authority=Developer ID Application:" in info for info in (app_info_text, dmg_info))):
                        raise PackagingError("Developer ID, team or app bundle identifier mismatch")

                app_spctl = run_cmd(
                    ["spctl", "--assess", "--type", "execute", "--verbose=4", str(mounted_app)],
                    check=False,
                )
                app_spctl_ok = app_spctl.returncode == 0
                app_spctl_detail = (app_spctl.stderr or app_spctl.stdout or "").strip()
                if inspect_app is not None:
                    inspect_app(mounted_app)
            finally:
                run_cmd(["hdiutil", "detach", str(mount_point), "-quiet"], check=False)

    if expect_notarized and (
        not dmg_signed or not stapled or spctl_dmg.returncode != 0
        or (verify_mount and not (app_codesign_ok and hardened_runtime and app_spctl_ok))
    ):
        raise PackagingError(
            "Gatekeeper / notarization verification failed for notarized DMG:\n"
            f"  DMG signature: {dmg_signed}\n"
            f"  App signature: {app_codesign_ok}, Hardened Runtime: {hardened_runtime} (mount: {verify_mount})\n"
            f"  stapler validate: {'OK' if stapled else 'FAILED'}\n"
            f"  spctl (dmg): {spctl_dmg_detail}\n"
            f"  spctl (app): {app_spctl_detail}"
        )

    return {
        "dmg": str(dmg_path),
        "dmg_signed": dmg_signed,
        "stapled": stapled,
        "dmg_gatekeeper_accepted": spctl_dmg.returncode == 0,
        "dmg_gatekeeper_detail": spctl_dmg_detail,
        "app_codesign_ok": app_codesign_ok,
        "hardened_runtime": hardened_runtime,
        "app_gatekeeper_accepted": app_spctl_ok,
        "app_gatekeeper_detail": app_spctl_detail,
    }


def write_metadata(meta_out: Path, payload: dict) -> None:
    meta_out.parent.mkdir(parents=True, exist_ok=True)
    meta_out.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def cmd_doctor(args: argparse.Namespace) -> int:
    identities = list_codesign_identities(args.keychain)
    dev_ids = [i for i in identities if i.is_developer_id_application]
    api_keys = discover_local_api_keys()

    print("=== Karto macOS Signing & Notarization Doctor ===")
    if dev_ids:
        print(f"Developer ID Application certificates ({len(dev_ids)}):")
        for ident in dev_ids:
            print(f"  [OK] {ident.name}  (SHA-1: {ident.sha1}, Team: {ident.team_id or 'unknown'})")
    else:
        print("Developer ID Application certificates: NONE FOUND")

    notary_ver = run_cmd(["xcrun", "notarytool", "--version"], check=False)
    print(
        "notarytool:",
        notary_ver.stdout.strip() if notary_ver.returncode == 0 else "NOT AVAILABLE",
    )

    if api_keys:
        print(f"Local App Store Connect API keys (~/.appstoreconnect/private_keys):")
        for kid, path in api_keys:
            print(f"  - Key ID: {kid}  ({path})")
    else:
        print("Local App Store Connect API keys: none found in ~/.appstoreconnect/private_keys")

    env_flags = [
        "KARTO_NOTARY_PROFILE",
        "APPLE_API_KEY_PATH",
        "APPLE_API_KEY_ID",
        "APPLE_API_ISSUER_ID",
        "APPLE_ID",
        "APPLE_TEAM_ID",
        "APPLE_APP_PASSWORD",
    ]
    configured_envs = [name for name in env_flags if os.environ.get(name, "").strip()]
    print("Configured notarization env vars:", ", ".join(configured_envs) if configured_envs else "(none)")

    if dev_ids:
        print("\nNext steps:")
        if api_keys:
            kid, key_path = api_keys[0]
            print(
                "  1) Save a reusable Keychain profile (one-time, using your App Store Connect Issuer UUID):\n"
                f"     xcrun notarytool store-credentials karto-notary \\\n"
                f"       --key {key_path} --key-id {kid} --issuer <YOUR-ISSUER-UUID>"
            )
        else:
            team = dev_ids[0].team_id or "<TEAM_ID>"
            print(
                "  1) Save a reusable Keychain profile (one-time):\n"
                f"     xcrun notarytool store-credentials karto-notary --apple-id <APPLE_ID> --team-id {team}"
            )
        print(
            "  2) Build, Developer ID sign, notarize, staple, and Gatekeeper-verify DMG:\n"
            "     python3 -B tools/package_macos_app.py build --version v0.6.0 --notary-profile karto-notary"
        )
    return 0


def embed_runtime_validator(repo_root: Path, app_bundle: Path) -> None:
    # Keep the helper in MacOS so the existing inside-out signing pass covers it.
    target = repo_root / "windows/target"
    run_cmd(["cargo", "build", "--release", "--locked", "--target-dir", str(target),
             "--manifest-path", str(repo_root / "windows/Cargo.toml"), "-p", "karto-core",
             "--bin", "karto-runtime"], cwd=repo_root, capture=False)
    source = target / "release/karto-runtime"
    if not is_macho_file(source):
        raise PackagingError("Missing native runtime validator")
    shutil.copy2(source, app_bundle / "Contents/MacOS/karto-runtime")


def cmd_build(args: argparse.Namespace, *, gu3_keys=None, inspect_app=None) -> int:
    repo_root = Path(args.repo_root).resolve()
    raw_version = args.version or detect_git_version(repo_root)
    safe_version, plist_version = normalize_version(raw_version)

    requested_identity = "-" if args.unsigned else args.sign_identity
    sign_identity, is_dev_id, identity_label = resolve_signing_identity(
        requested_identity,
        allow_unsigned=args.allow_unsigned,
        keychain=args.keychain,
    )

    notary_auth: NotaryAuth | None = None
    if not args.no_notarize:
        notary_auth = resolve_notary_auth(args)

    if args.require_notarize:
        if not is_dev_id:
            raise PackagingError("--require-notarize requires a valid Developer ID Application signing identity.")
        if notary_auth is None:
            raise PackagingError(
                "--require-notarize was specified, but no notarization credentials were configured "
                "(--notary-profile, --notary-key/--notary-key-id/--notary-issuer, or --apple-id/--apple-team-id/--apple-password)."
            )

    if args.bin_dir:
        bin_dir = Path(args.bin_dir).resolve()
    else:
        say("Building KartoApp (SwiftPM release configuration)...")
        run_cmd(
            ["swift", "build", "-c", "release", "--package-path", str(repo_root / "frontend"), "--product", "KartoApp"],
            cwd=repo_root,
            capture=False,
        )
        bin_res = run_cmd(
            ["swift", "build", "-c", "release", "--package-path", str(repo_root / "frontend"), "--show-bin-path"],
            cwd=repo_root,
        )
        bin_dir = Path(bin_res.stdout.strip()).resolve()

    stage_dir = Path(args.stage_dir).resolve()
    out_dir = Path(args.out_dir).resolve()
    entitlements = Path(args.entitlements).resolve() if args.entitlements else None

    say(f"Assembling {BC.APP_NAME}.app (version={safe_version}, CFBundleShortVersionString={plist_version})")
    app_bundle = assemble_app_bundle(
        repo_root=repo_root,
        bin_dir=bin_dir,
        stage_dir=stage_dir,
        display_version=safe_version,
        build_number=args.build_number,
        plist_version=plist_version,
        gu3_keys=gu3_keys,
    )

    embed_runtime_validator(repo_root, app_bundle)
    sign_app_bundle(
        app_bundle,
        sign_identity=sign_identity,
        is_developer_id=is_dev_id,
        entitlements=entitlements,
        keychain=args.keychain,
    )

    stage_installer_files(repo_root, stage_dir)
    say("Auditing staging directory hygiene and bundled license files...")
    audit_errors = release_sbom.audit_bundle(stage_dir)
    if audit_errors:
        raise PackagingError("Bundle audit failed:\n" + "\n".join(f"  - {e}" for e in audit_errors))

    suffix = "" if is_dev_id else "-unsigned"
    dmg_name = f"{BC.APP_NAME}-{safe_version}-macos-arm64{suffix}.dmg"
    dmg_path = out_dir / dmg_name

    create_and_sign_dmg(
        stage_dir=stage_dir,
        dmg_path=dmg_path,
        volume_name=f"{BC.APP_NAME} {safe_version}",
        sign_identity=sign_identity,
        is_developer_id=is_dev_id,
        keychain=args.keychain,
    )

    notarized = False
    notary_submission_id = ""
    if is_dev_id and notary_auth is not None:
        notary_result = notarize_and_staple_dmg(dmg_path, notary_auth)
        notarized = True
        notary_submission_id = str(notary_result.get("id", ""))
    elif is_dev_id and not args.no_notarize:
        say("Skipping Apple notarization (no notarization credentials provided).")

    verify_summary = verify_dmg_artifact(
        dmg_path,
        expect_notarized=notarized,
        inspect_app=inspect_app,
        verify_mount=not args.skip_verify_mount,
    )

    dmg_sha256 = sha256_file(dmg_path)
    meta = {
        "platform": "macos-arm64",
        "version": safe_version,
        "buildNumber": args.build_number,
        "artifact": dmg_name,
        "signed": is_dev_id,
        "notarized": notarized,
        "sign_identity": identity_label if is_dev_id else "",
        "notary_submission_id": notary_submission_id,
        "sha256": dmg_sha256,
        "size_bytes": dmg_path.stat().st_size,
    }
    if args.meta_out:
        write_metadata(Path(args.meta_out).resolve(), meta)

    say(f"Done: {dmg_path} ({meta['size_bytes'] / (1024 * 1024):.2f} MiB)")
    say(f"  SHA-256:   {dmg_sha256}")
    say(f"  Signed:    {is_dev_id} ({identity_label})")
    say(f"  Hardened:  {verify_summary['hardened_runtime']}")
    say(f"  Notarized: {notarized}")
    if verify_summary["dmg_gatekeeper_detail"]:
        say(f"  Gatekeeper (DMG): {verify_summary['dmg_gatekeeper_detail']}")
    if verify_summary["app_gatekeeper_detail"]:
        say(f"  Gatekeeper (App): {verify_summary['app_gatekeeper_detail']}")
    return 0


def cmd_notarize(args: argparse.Namespace) -> int:
    dmg_path = Path(args.dmg).resolve()
    auth = resolve_notary_auth(args)
    if auth is None:
        raise PackagingError(
            "No notarization credentials provided. Pass --notary-profile, "
            "--notary-key/--notary-key-id/--notary-issuer, or --apple-id/--apple-team-id/--apple-password."
        )

    result = notarize_and_staple_dmg(dmg_path, auth)
    verify_summary = verify_dmg_artifact(
        dmg_path,
        expect_notarized=True,
        verify_mount=not args.skip_verify_mount,
    )
    dmg_sha256 = sha256_file(dmg_path)

    if args.meta_out:
        meta_path = Path(args.meta_out).resolve()
        meta: dict = {}
        if meta_path.is_file():
            meta = json.loads(meta_path.read_text(encoding="utf-8"))
        meta.update(
            {
                "platform": meta.get("platform", "macos-arm64"),
                "artifact": dmg_path.name,
                "signed": True,
                "notarized": True,
                "notary_submission_id": str(result.get("id", "")),
                "sha256": dmg_sha256,
                "size_bytes": dmg_path.stat().st_size,
            }
        )
        write_metadata(meta_path, meta)

    say(f"Notarized & stapled: {dmg_path}")
    say(f"  SHA-256:          {dmg_sha256}")
    say(f"  Gatekeeper (DMG): {verify_summary['dmg_gatekeeper_detail']}")
    if verify_summary["app_gatekeeper_detail"]:
        say(f"  Gatekeeper (App): {verify_summary['app_gatekeeper_detail']}")
    return 0


def cmd_verify(args: argparse.Namespace) -> int:
    dmg_path = Path(args.dmg).resolve()
    summary = verify_dmg_artifact(
        dmg_path,
        expect_notarized=args.require_notarized,
        verify_mount=not args.skip_verify_mount,
    )
    print(json.dumps(summary, indent=2, ensure_ascii=False))
    if not summary["dmg_signed"] or (not args.skip_verify_mount and not summary["app_codesign_ok"]):
        return 1
    return 0


def _add_notary_args(parser: argparse.ArgumentParser) -> None:
    group = parser.add_argument_group("Apple Notarization (notarytool)")
    group.add_argument("--notary-profile", default="", help="Keychain profile created with `xcrun notarytool store-credentials`")
    group.add_argument("--notary-keychain", default="", help="Optional Keychain path for --notary-profile")
    group.add_argument("--notary-key", default="", help="Path to App Store Connect API Key .p8 file")
    group.add_argument("--notary-key-id", default="", help="App Store Connect API Key ID (e.g. 82MLATK4UM)")
    group.add_argument("--notary-issuer", default="", help="App Store Connect API Issuer UUID")
    group.add_argument("--apple-id", default="", help="Apple ID email (alternative to API Key / profile)")
    group.add_argument("--apple-team-id", default="", help="10-char Apple Developer Team ID")
    group.add_argument("--apple-password", default="", help="App-specific password (prefer env APPLE_APP_PASSWORD or --notary-profile)")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Build, Developer ID sign, notarize, and verify Karto macOS .app/.dmg installers"
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_doc = sub.add_parser("doctor", help="Check local Developer ID identities and notarization readiness")
    p_doc.add_argument("--keychain", default="", help="Optional Keychain path to inspect")
    p_doc.set_defaults(func=cmd_doctor)

    p_build = sub.add_parser("build", help="Build Karto.app, sign, package .dmg, and optionally notarize")
    p_build.add_argument("--build-number", type=int)
    p_build.add_argument("--version", default="", help="Release version or tag (e.g. v0.6.0)")
    p_build.add_argument("--repo-root", default=str(ROOT), help="Repository root directory")
    p_build.add_argument("--bin-dir", default="", help="Existing SwiftPM release bin directory (skips swift build)")
    p_build.add_argument("--stage-dir", default="dist/stage", help="Staging directory for Karto.app")
    p_build.add_argument("--out-dir", default="dist/out", help="Output directory for .dmg")
    p_build.add_argument("--meta-out", default="", help="Optional JSON metadata output path (e.g. dist/meta/macos.json)")
    p_build.add_argument(
        "--sign-identity",
        default="auto",
        help="Signing identity name/SHA-1, 'auto' (default), or '-' for ad-hoc unsigned",
    )
    p_build.add_argument("--unsigned", action="store_true", help="Force ad-hoc unsigned build (same as --sign-identity -)")
    p_build.add_argument(
        "--allow-unsigned",
        action="store_true",
        help="Fall back to ad-hoc unsigned build if --sign-identity auto finds no Developer ID",
    )
    p_build.add_argument("--keychain", default="", help="Optional Keychain path containing the signing certificate")
    p_build.add_argument("--entitlements", default="", help="Optional entitlements plist path")
    p_build.add_argument("--no-notarize", action="store_true", help="Skip Apple notarization even if credentials are set")
    p_build.add_argument(
        "--require-notarize",
        action="store_true",
        help="Fail if Developer ID certificate or notarization credentials are missing",
    )
    p_build.add_argument("--skip-verify-mount", action="store_true", help="Skip mounting final DMG for Karto.app verification")
    _add_notary_args(p_build)
    p_build.set_defaults(func=cmd_build)

    p_notarize = sub.add_parser("notarize", help="Notarize, staple, and Gatekeeper-verify an existing signed .dmg")
    p_notarize.add_argument("--dmg", required=True, help="Path to Developer ID signed .dmg")
    p_notarize.add_argument("--meta-out", default="", help="Optional macos.json metadata file to create or update")
    p_notarize.add_argument("--skip-verify-mount", action="store_true", help="Skip mounting final DMG for Karto.app verification")
    _add_notary_args(p_notarize)
    p_notarize.set_defaults(func=cmd_notarize)

    p_verify = sub.add_parser("verify", help="Verify codesign, staple, and Gatekeeper status of a .dmg")
    p_verify.add_argument("--dmg", required=True, help="Path to .dmg installer")
    p_verify.add_argument("--require-notarized", action="store_true", help="Exit non-zero unless stapled and Gatekeeper accepted")
    p_verify.add_argument("--skip-verify-mount", action="store_true", help="Skip mounting DMG for Karto.app verification")
    p_verify.set_defaults(func=cmd_verify)

    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return int(args.func(args))
    except PackagingError as exc:
        print(f"[macos-pkg] ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
