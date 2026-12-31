#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Karto Contributors
"""Build and verify Karto Windows installers for local builds and GitHub Actions."""
from __future__ import annotations

import argparse
import getpass
import json
import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Sequence

TOOLS_DIR = Path(__file__).resolve().parent
ROOT = TOOLS_DIR.parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import generate_release_sbom as release_sbom  # noqa: E402
from release_version import bundle_build, normalize_tag  # noqa: E402

WINDOWS_DIR = ROOT / "windows"
DEFAULT_APP_EXE = WINDOWS_DIR / "target" / "release" / "karto-win.exe"
DEFAULT_BUNDLE_DIR = WINDOWS_DIR / "target" / "release" / "bundle"
DEFAULT_SIGN_SCRIPT = TOOLS_DIR / "windows_sign_file.ps1"
DEFAULT_TIMESTAMP_URL = "http://timestamp.digicert.com"


class WindowsPackagingError(RuntimeError):
    """Expected operator-facing error during Windows packaging or code signing."""


def say(message: str) -> None:
    print(f"[karto-win-pkg] {message}", flush=True)


def normalize_version(raw: str) -> tuple[str, str]:
    """Return `(display_version, numeric_semver)` matching release_version.py and WiX requirements.

    Example:
      - `"v0.8.0"` -> `("0.8.0", "0.8.0")`
      - `"v1.0.0-rc.1"` -> `("1.0.0-rc.1", "1.0.0")`
    """
    try:
        _, display, semver, _ = normalize_tag(raw)
    except ValueError as exc:
        raise WindowsPackagingError(str(exc)) from exc
    return display, semver


def installer_filenames(version: str) -> tuple[str, str]:
    """Return canonical `(nsis_filename, msi_filename)` matching release.yml and build_site.py."""
    display_version, _ = normalize_version(version)
    return (
        f"Karto-{display_version}-windows-x64-setup.exe",
        f"Karto-{display_version}-windows-x64.msi",
    )


def build_tauri_override_config(
    *,
    version: str,
    sign_script: Path | None = None,
    sign_command: str | None = None,
    powershell_exe: str = "pwsh",
) -> dict:
    """Build the Tauri v2 `--config` override object.

    Uses Tauri's `CustomSignCommandConfig::CommandWithOptions` (`{cmd, args}`) when invoking the
    PowerShell signing adapter so paths containing spaces never break argument splitting, and
    never writes secrets or passwords into the config JSON.
    """
    if sign_script is not None and sign_command:
        raise WindowsPackagingError("Specify at most one of --sign-script or --sign-command.")

    display, _ = normalize_version(version)
    override: dict = {"version": display}

    if sign_script is not None:
        override["bundle"] = {
            "windows": {
                "signCommand": {
                    "cmd": powershell_exe,
                    "args": [
                        "-NoProfile",
                        "-ExecutionPolicy",
                        "Bypass",
                        "-File",
                        str(sign_script.resolve()),
                        "%1",
                    ],
                }
            }
        }
    elif sign_command:
        stripped = sign_command.strip()
        if "%1" not in stripped:
            raise WindowsPackagingError(
                "Custom --sign-command must include the '%1' binary path placeholder required by Tauri v2."
            )
        override["bundle"] = {
            "windows": {
                "signCommand": stripped,
            }
        }

    return override


def write_windows_metadata(
    meta_out: Path,
    *,
    nsis_name: str,
    msi_name: str,
    signed: bool,
    provider: str,
) -> dict:
    meta = {
        "platform": "windows-x64",
        "nsis": nsis_name,
        **({"msi": msi_name} if msi_name else {}),
        "signed": bool(signed),
        "signing_provider": provider,
    }
    meta_out.parent.mkdir(parents=True, exist_ok=True)
    meta_out.write_text(json.dumps(meta, indent=2) + "\n", encoding="utf-8")
    return meta


CMD_META_CHARS = set(" \t&|<>^();,=!")


def _detect_arm64_arch() -> str:
    for raw in (
        os.environ.get("PROCESSOR_ARCHITEW6432", ""),
        os.environ.get("PROCESSOR_ARCHITECTURE", ""),
        platform.machine(),
    ):
        upper = raw.strip().upper()
        if "ARM64" in upper or "AARCH64" in upper:
            return upper
    return ""


def ensure_windows_x64_host() -> None:
    if os.name != "nt":
        raise WindowsPackagingError(
            "Building or Authenticode-verifying Windows 11 x64 installers requires a Windows x64 host (Decision D-003)."
        )
    arm64_arch = _detect_arm64_arch()
    if arm64_arch:
        raise WindowsPackagingError(
            f"Detected Windows on Arm ({arm64_arch}). Per Karto Decision D-008, only Windows 11 x64 (AMD64) is supported."
        )


def resolve_powershell_exe() -> str:
    for candidate in ("pwsh", "powershell"):
        if shutil.which(candidate):
            return candidate
    return "powershell"


def find_signtool() -> Path:
    explicit = os.environ.get("KARTO_WIN_SIGNTOOL_PATH", "").strip()
    if explicit:
        explicit_path = Path(explicit)
        if explicit_path.is_file():
            return explicit_path
        raise WindowsPackagingError(f"KARTO_WIN_SIGNTOOL_PATH does not exist: {explicit}")

    if os.name != "nt":
        raise WindowsPackagingError("Windows SDK signtool.exe is only available on a Windows host.")

    on_path = shutil.which("signtool.exe")
    if on_path:
        return Path(on_path)

    kits_root = Path(r"C:\Program Files (x86)\Windows Kits\10\bin")
    if kits_root.is_dir():
        candidates = sorted(kits_root.glob("*/x64/signtool.exe"), reverse=True)
        if candidates:
            return candidates[0]

    raise WindowsPackagingError(
        "signtool.exe not found. Install the Windows 10/11 SDK via Visual Studio Build Tools "
        "or set KARTO_WIN_SIGNTOOL_PATH."
    )


def verify_authenticode(paths: Sequence[Path], *, signtool: Path | None = None) -> None:
    tool = signtool or find_signtool()
    for target in paths:
        if not target.is_file():
            raise WindowsPackagingError(f"Cannot verify missing file: {target}")
        say(f"Verifying Authenticode signature: {target.name}")
        res = subprocess.run(
            [str(tool), "verify", "/pa", str(target)],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode != 0:
            detail = (res.stderr or res.stdout).strip()
            raise WindowsPackagingError(
                f"signtool verify /pa failed for {target} (exit {res.returncode}): {detail}"
            )


def find_unique_file(root: Path, pattern: str, *, label: str) -> Path:
    if not root.is_dir():
        raise WindowsPackagingError(f"Expected directory does not exist for {label}: {root}")
    matches = sorted(p for p in root.rglob(pattern) if p.is_file())
    if not matches:
        raise WindowsPackagingError(f"Could not find {label} matching '{pattern}' under {root}.")
    if len(matches) > 1:
        names = ", ".join(str(p.relative_to(root)) for p in matches)
        raise WindowsPackagingError(f"Found multiple candidates for {label} under {root}: {names}")
    return matches[0]


def audit_windows_bundle_sources(repo_root: Path, audit_dir: Path) -> None:
    if audit_dir.exists():
        shutil.rmtree(audit_dir)
    audit_dir.mkdir(parents=True, exist_ok=True)
    shutil.copytree(repo_root / "windows" / "ui", audit_dir / "ui")
    for fname in release_sbom.REQUIRED_LICENSE_FILES:
        src = repo_root / fname
        if not src.is_file():
            raise WindowsPackagingError(f"Missing required license file: {src}")
        shutil.copy2(src, audit_dir / fname)
    errors = release_sbom.audit_bundle(audit_dir)
    if errors:
        raise WindowsPackagingError("Pre-bundle hygiene audit failed:\n  - " + "\n  - ".join(errors))
    say("Pre-bundle hygiene & license audit PASSED.")


def collect_bundle_installers(
    *,
    version: str,
    bundle_dir: Path,
    out_dir: Path,
    signed: bool,
    provider: str,
    meta_out: Path | None = None,
    verify: bool = False,
    verify_app: Path | None = None,
) -> tuple[Path, Path | None]:
    nsis_src = find_unique_file(bundle_dir / "nsis", "*.exe", label="NSIS setup .exe")
    msi_src = None if "-" in normalize_version(version)[0] else find_unique_file(bundle_dir / "msi", "*.msi", label="WiX .msi")
    nsis_name, msi_name = installer_filenames(version)

    out_dir.mkdir(parents=True, exist_ok=True)
    nsis_out = out_dir / nsis_name
    msi_out = out_dir / msi_name
    shutil.copy2(nsis_src, nsis_out)
    if msi_src:
        shutil.copy2(msi_src, msi_out)

    if verify:
        targets = [nsis_out, msi_out] if msi_src else [nsis_out]
        if verify_app is not None:
            targets.insert(0, verify_app)
        verify_authenticode(targets)

    if meta_out is not None:
        write_windows_metadata(
            meta_out,
            nsis_name=nsis_name,
            msi_name=msi_name if msi_src else "",
            signed=signed,
            provider=provider,
        )

    say(f"Collected NSIS: {nsis_out}")
    if msi_src:
        say(f"Collected MSI:  {msi_out}")
    return nsis_out, msi_out if msi_src else None


def clean_bundle_outputs(bundle_dir: Path) -> None:
    """Remove stale NSIS/MSI installers before a build so cross-version rebuilds stay unambiguous."""
    for subdir_name in ("nsis", "msi"):
        subdir = bundle_dir / subdir_name
        if subdir.exists():
            shutil.rmtree(subdir)


def _quote_cmd_arg(arg: str) -> str:
    if any(ch in arg for ch in ("\r", "\n", '"')):
        raise WindowsPackagingError(f"Unsupported control or quote character in command argument: {arg!r}")
    if not arg or any(ch in CMD_META_CHARS for ch in arg):
        escaped = arg
        if escaped.endswith("\\"):
            bs_count = len(escaped) - len(escaped.rstrip("\\"))
            escaped = escaped + ("\\" * bs_count)
        return f'"{escaped}"'
    return arg


def prepare_subprocess_command(
    cmd: Sequence[str],
    *,
    is_windows: bool | None = None,
    comspec: str | None = None,
) -> list[str] | str:
    """Wrap Windows `.cmd`/`.bat` calls with `cmd.exe /d /s /c` so multiple quoted paths work reliably."""
    args = [str(part) for part in cmd]
    if not args:
        raise WindowsPackagingError("Command cannot be empty.")
    windows = (os.name == "nt") if is_windows is None else is_windows
    if not windows or Path(args[0]).suffix.lower() not in {".cmd", ".bat"}:
        return args
    shell_exe = comspec or os.environ.get("COMSPEC") or shutil.which("cmd.exe") or "cmd.exe"
    inner = " ".join(_quote_cmd_arg(part) for part in args)
    return f'{_quote_cmd_arg(shell_exe)} /d /s /c "{inner}"'


def resolve_tauri_cli_command() -> list[str]:
    if shutil.which("cargo-tauri"):
        reported = subprocess.check_output(["cargo", "tauri", "--version"], text=True, timeout=15)
        if reported.strip().split()[-1] == "2.13.1":
            return ["cargo", "tauri"]
    npx = shutil.which("npx.cmd") or shutil.which("npx")
    if npx:
        return [npx, "--yes", "@tauri-apps/cli@2.13.1"]
    raise WindowsPackagingError(
        "Install tauri-cli 2.13.1 or Node.js with npx for the pinned Tauri CLI."
    )


def cmd_doctor(_args: argparse.Namespace) -> int:
    print("=== Karto Windows 11 x64 Release Packaging Doctor ===")
    print(f"Host OS:        {platform.system()} {platform.release()} ({platform.machine()})")
    arch = os.environ.get("PROCESSOR_ARCHITECTURE", platform.machine())
    arch_w6432 = os.environ.get("PROCESSOR_ARCHITEW6432", "")
    print(f"Processor Arch: {arch}" + (f" (host: {arch_w6432})" if arch_w6432 else ""))
    if os.name == "nt" and _detect_arm64_arch():
        print("Status:         UNSUPPORTED (Decision D-008: Windows on Arm is unsupported)")
        return 2

    print(f"Cargo:          {shutil.which('cargo') or 'MISSING'}")
    print(f"PowerShell:     {shutil.which('pwsh') or shutil.which('powershell') or 'MISSING'}")
    print(f"cargo-tauri:    {shutil.which('cargo-tauri') or 'not installed (will use npx)'}")
    print(f"npx:            {shutil.which('npx.cmd') or shutil.which('npx') or 'MISSING'}")

    try:
        st = find_signtool()
        print(f"signtool.exe:   {st}")
    except WindowsPackagingError as exc:
        print(f"signtool.exe:   MISSING ({exc})")

    print(f"Sign adapter:   {DEFAULT_SIGN_SCRIPT} ({'OK' if DEFAULT_SIGN_SCRIPT.is_file() else 'MISSING'})")
    return 0


def cmd_prepare_config(args: argparse.Namespace) -> int:
    sign_script = Path(args.sign_script) if args.sign_script else None
    ps_exe = args.powershell_exe or resolve_powershell_exe()
    cfg = build_tauri_override_config(
        version=args.version,
        sign_script=sign_script,
        sign_command=args.sign_command,
        powershell_exe=ps_exe,
    )
    out_path = Path(args.out).resolve()
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(cfg, indent=2) + "\n", encoding="utf-8")
    say(f"Wrote Tauri override config -> {out_path}")
    return 0


def cmd_collect(args: argparse.Namespace) -> int:
    if args.signed and args.unsigned:
        raise WindowsPackagingError("Specify at most one of --signed or --unsigned.")
    if args.verify:
        ensure_windows_x64_host()
    signed = bool(args.signed)
    provider = args.provider or ("authenticode" if signed else "none")
    verify_app = Path(args.app_exe).resolve() if args.verify_app else None
    collect_bundle_installers(
        version=args.version,
        bundle_dir=Path(args.bundle_dir).resolve(),
        out_dir=Path(args.out_dir).resolve(),
        signed=signed,
        provider=provider,
        meta_out=Path(args.meta_out).resolve() if args.meta_out else None,
        verify=bool(args.verify),
        verify_app=verify_app,
    )
    return 0


def cmd_verify(args: argparse.Namespace) -> int:
    ensure_windows_x64_host()
    verify_authenticode([Path(p).resolve() for p in args.targets])
    say(f"Verified {len(args.targets)} Authenticode target(s).")
    return 0


def cmd_build(args: argparse.Namespace) -> int:
    ensure_windows_x64_host()
    display_version, _ = normalize_version(args.version)

    mode_count = sum(bool(x) for x in (args.pfx, args.thumbprint, args.sign_command, args.unsigned))
    if mode_count > 1:
        raise WindowsPackagingError(
            "Choose only one signing mode among --pfx, --thumbprint, --sign-command, or --unsigned."
        )

    repo_root = Path(args.repo_root).resolve()
    dist_dir = Path(args.dist_dir).resolve()
    out_dir = Path(args.out_dir).resolve()
    meta_out = Path(args.meta_out).resolve()

    if not args.skip_audit:
        audit_windows_bundle_sources(repo_root, dist_dir / "audit")

    env = os.environ.copy()
    if args.build_number is not None:
        bundle_build(args.build_number)
        env["KARTO_BUILD_NUMBER"] = str(args.build_number)
    else:
        env.pop("KARTO_BUILD_NUMBER", None)
    sign_script: Path | None = None
    custom_sign_command: str | None = None
    signed = bool(args.pfx or args.thumbprint or args.sign_command)
    provider = "none"

    if args.pfx:
        pfx_path = Path(args.pfx).resolve()
        if not pfx_path.is_file():
            raise WindowsPackagingError(f"PFX certificate not found: {pfx_path}")
        pfx_password = (
            os.environ.get("KARTO_WIN_SIGN_PFX_PASSWORD")
            or os.environ.get("WINDOWS_CERT_PASSWORD")
            or ""
        )
        if not pfx_password and not args.allow_empty_password and sys.stdin.isatty():
            pfx_password = getpass.getpass("PFX password: ")
        if not pfx_password and not args.allow_empty_password:
            raise WindowsPackagingError(
                "PFX password is empty. Set KARTO_WIN_SIGN_PFX_PASSWORD (or WINDOWS_CERT_PASSWORD), "
                "run interactively, or pass --allow-empty-password."
            )
        env["KARTO_WIN_SIGN_PFX_PATH"] = str(pfx_path)
        env["KARTO_WIN_SIGN_PFX_PASSWORD"] = pfx_password
        if args.allow_empty_password:
            env["KARTO_WIN_SIGN_ALLOW_EMPTY_PASSWORD"] = "1"
        env["KARTO_WIN_SIGN_TIMESTAMP_URL"] = args.timestamp_url
        if args.skip_verify:
            env["KARTO_WIN_SIGN_SKIP_VERIFY"] = "1"
        sign_script = DEFAULT_SIGN_SCRIPT
        provider = "authenticode-pfx"
    elif args.thumbprint:
        env["KARTO_WIN_SIGN_THUMBPRINT"] = args.thumbprint.strip()
        if args.machine_store:
            env["KARTO_WIN_SIGN_STORE_MACHINE"] = "1"
        env["KARTO_WIN_SIGN_TIMESTAMP_URL"] = args.timestamp_url
        if args.skip_verify:
            env["KARTO_WIN_SIGN_SKIP_VERIFY"] = "1"
        sign_script = DEFAULT_SIGN_SCRIPT
        provider = "authenticode-store"
    elif args.sign_command:
        custom_sign_command = args.sign_command
        provider = "authenticode-custom"

    should_verify = signed and not args.skip_verify
    if sign_script is not None or should_verify:
        find_signtool()

    override_path = dist_dir / "tauri-release-override.json"
    override_cfg = build_tauri_override_config(
        version=display_version,
        sign_script=sign_script,
        sign_command=custom_sign_command,
        powershell_exe=resolve_powershell_exe(),
    )
    override_path.parent.mkdir(parents=True, exist_ok=True)
    override_path.write_text(json.dumps(override_cfg, indent=2) + "\n", encoding="utf-8")

    bundle_dir = repo_root / "windows" / "target" / "release" / "bundle"
    clean_bundle_outputs(bundle_dir)

    tauri_cmd = resolve_tauri_cli_command() + [
        "build",
        "--bundles",
        "nsis" if "-" in display_version else "nsis,msi",
        "--config",
        str(override_path),
    ]
    run_cmd = prepare_subprocess_command(tauri_cmd)
    say(f"Running Tauri 2 release build (version={display_version}, provider={provider})...")
    res = subprocess.run(run_cmd, cwd=repo_root / "windows" / "src-tauri", env=env, check=False)
    if res.returncode != 0:
        raise WindowsPackagingError(f"Tauri release build failed with exit code {res.returncode}.")

    collect_bundle_installers(
        version=display_version,
        bundle_dir=bundle_dir,
        out_dir=out_dir,
        signed=signed,
        provider=provider,
        meta_out=meta_out,
        verify=should_verify,
        verify_app=repo_root / "windows" / "target" / "release" / "karto-win.exe" if should_verify else None,
    )
    if args.build_number is not None:
        meta = json.loads(meta_out.read_text())
        meta.update(buildNumber=args.build_number, version=display_version)
        meta_out.write_text(json.dumps(meta, indent=2) + "\n", encoding="utf-8")
    say("Windows 11 x64 release packaging complete.")
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Karto Windows 11 x64 release packaging & signing helper")
    sub = parser.add_subparsers(dest="command", required=True)

    p_doc = sub.add_parser("doctor", help="Check Windows x64 build & signing prerequisites")
    p_doc.set_defaults(func=cmd_doctor)

    p_cfg = sub.add_parser("prepare-config", help="Generate Tauri v2 --config override JSON")
    p_cfg.add_argument("--version", required=True, help="Release version or SemVer (e.g. 0.8.0 or v0.8.0)")
    p_cfg.add_argument("--out", required=True, help="Output JSON path")
    p_cfg.add_argument("--sign-script", default="", help="Path to PowerShell signing adapter (sets bundle.windows.signCommand)")
    p_cfg.add_argument("--sign-command", default="", help="Explicit Tauri signCommand string containing %%1")
    p_cfg.add_argument("--powershell-exe", default="", help="PowerShell executable for --sign-script (default: pwsh/powershell)")
    p_cfg.set_defaults(func=cmd_prepare_config)

    p_col = sub.add_parser("collect", help="Collect NSIS & MSI installers from Tauri bundle output")
    p_col.add_argument("--version", required=True, help="Display version (e.g. 0.8.0)")
    p_col.add_argument("--bundle-dir", default=str(DEFAULT_BUNDLE_DIR), help="Tauri target/release/bundle directory")
    p_col.add_argument("--out-dir", required=True, help="Output directory for normalized installer filenames")
    p_col.add_argument("--meta-out", default="", help="Optional path to write windows.json metadata")
    p_col.add_argument("--signed", action="store_true", help="Record signed metadata")
    p_col.add_argument("--unsigned", action="store_true", help="Record unsigned metadata")
    p_col.add_argument("--provider", default="", help="Signing provider identifier recorded in windows.json")
    p_col.add_argument("--verify", action="store_true", help="Verify collected installers with signtool verify /pa")
    p_col.add_argument("--verify-app", action="store_true", help="Also verify target/release/karto-win.exe")
    p_col.add_argument("--app-exe", default=str(DEFAULT_APP_EXE), help="Path to karto-win.exe for --verify-app")
    p_col.set_defaults(func=cmd_collect)

    p_ver = sub.add_parser("verify", help="Verify Authenticode signatures with signtool verify /pa")
    p_ver.add_argument("targets", nargs="+", help="Binary or installer paths to verify")
    p_ver.set_defaults(func=cmd_verify)

    p_bld = sub.add_parser("build", help="Local Windows 11 x64 release build with full-chain Tauri signCommand")
    p_bld.add_argument("--build-number", type=int)
    p_bld.add_argument("--version", required=True, help="Release version (e.g. 0.8.0 or v0.8.0)")
    p_bld.add_argument("--repo-root", default=str(ROOT), help="Karto repository root")
    p_bld.add_argument("--dist-dir", default=str(ROOT / "dist"), help="Working dist directory")
    p_bld.add_argument("--out-dir", default=str(ROOT / "dist" / "out"), help="Final installers output directory")
    p_bld.add_argument("--meta-out", default=str(ROOT / "dist" / "meta" / "windows.json"), help="Metadata JSON output path")
    p_bld.add_argument("--pfx", default="", help="Path to PKCS#12 (.pfx) signing certificate")
    p_bld.add_argument("--allow-empty-password", action="store_true", help="Allow empty PFX password")
    p_bld.add_argument("--thumbprint", default="", help="SHA-1 thumbprint in Windows cert store / hardware token")
    p_bld.add_argument("--machine-store", action="store_true", help="Use LocalMachine certificate store (/sm) with --thumbprint")
    p_bld.add_argument("--sign-command", default="", help="Custom Tauri signCommand string containing %%1")
    p_bld.add_argument("--timestamp-url", default=DEFAULT_TIMESTAMP_URL, help="RFC 3161 timestamp URL (or 'none')")
    p_bld.add_argument("--unsigned", action="store_true", help="Build without signing (default)")
    p_bld.add_argument("--skip-audit", action="store_true", help="Skip pre-bundle license/hygiene audit")
    p_bld.add_argument("--skip-verify", action="store_true", help="Skip signtool verify /pa (local untrusted self-signed cert only)")
    p_bld.set_defaults(func=cmd_build)

    return parser


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return int(args.func(args))
    except WindowsPackagingError as exc:
        print(f"[karto-win-pkg] ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
