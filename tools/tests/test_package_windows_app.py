#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Karto Contributors
"""Cross-platform unit tests for Karto Windows 11 x64 release packaging, signCommand, and CI wiring."""
from __future__ import annotations

import json
import re
import sys
import tempfile
import unittest
from unittest import mock
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent.parent
REPO_ROOT = TOOLS_DIR.parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import package_windows_app as win_pkg  # noqa: E402


class WindowsPackagingTests(unittest.TestCase):
    def test_normalize_version_and_canonical_installer_filenames(self) -> None:
        self.assertEqual(win_pkg.normalize_version("v0.8.0"), ("0.8.0", "0.8.0"))
        self.assertEqual(win_pkg.normalize_version("0.8.0"), ("0.8.0", "0.8.0"))
        self.assertEqual(win_pkg.normalize_version("v1.2.3-rc.1"), ("1.2.3-rc.1", "1.2.3"))
        with self.assertRaises(win_pkg.WindowsPackagingError):
            win_pkg.normalize_version("invalid")
        with self.assertRaises(win_pkg.WindowsPackagingError):
            win_pkg.normalize_version("1.2.3-rc/other")

        self.assertEqual(
            win_pkg.installer_filenames("v0.8.0"),
            ("Karto-0.8.0-windows-x64-setup.exe", "Karto-0.8.0-windows-x64.msi"),
        )
        self.assertEqual(
            win_pkg.installer_filenames("v1.2.3-rc.1"),
            ("Karto-1.2.3-rc.1-windows-x64-setup.exe", "Karto-1.2.3-rc.1-windows-x64.msi"),
        )

    def test_build_tauri_override_config_sign_command_modes(self) -> None:
        plain = win_pkg.build_tauri_override_config(version="v1.0.0-rc.2")
        self.assertEqual(plain, {"version": "1.0.0"})

        script_path = REPO_ROOT / "tools" / "windows_sign_file.ps1"
        script_cfg = win_pkg.build_tauri_override_config(
            version="v0.8.0",
            sign_script=script_path,
            powershell_exe="pwsh",
        )
        self.assertEqual(script_cfg["version"], "0.8.0")
        sign_cmd = script_cfg["bundle"]["windows"]["signCommand"]
        self.assertIsInstance(sign_cmd, dict)
        self.assertEqual(sign_cmd["cmd"], "pwsh")
        self.assertIn("-File", sign_cmd["args"])
        self.assertIn(str(script_path.resolve()), sign_cmd["args"])
        self.assertEqual(sign_cmd["args"][-1], "%1")
        # Never embed passwords or secrets in generated config JSON
        serialized = json.dumps(script_cfg)
        self.assertNotIn("PASSWORD", serialized.upper())

        custom_cfg = win_pkg.build_tauri_override_config(
            version="0.8.0",
            sign_command="trusted-signing-cli -e https://example.invalid %1",
        )
        self.assertEqual(
            custom_cfg["bundle"]["windows"]["signCommand"],
            "trusted-signing-cli -e https://example.invalid %1",
        )

        with self.assertRaises(win_pkg.WindowsPackagingError):
            win_pkg.build_tauri_override_config(version="0.8.0", sign_command="signtool sign")

        with self.assertRaises(win_pkg.WindowsPackagingError):
            win_pkg.build_tauri_override_config(
                version="0.8.0",
                sign_script=script_path,
                sign_command="signtool sign %1",
            )

    def test_build_defaults_to_no_signing_with_stable_artifact_names(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bundle = root / "windows/target/release/bundle"
            # Pre-seed stale installers from an earlier version to verify rebuild cleanup.
            for folder, stale_name in (("nsis", "Karto_0.9.0_x64-setup.exe"), ("msi", "Karto_0.9.0_x64_en-US.msi")):
                (bundle / folder).mkdir(parents=True)
                (bundle / folder / stale_name).write_bytes(b"stale")
            out = root / "out"
            meta = root / "windows.json"
            args = [
                "build", "--version", "1.2.3-rc.1", "--repo-root", str(root),
                "--dist-dir", str(root / "dist"), "--out-dir", str(out), "--meta-out", str(meta),
            ]
            (root / "windows/ui").mkdir(parents=True)
            for name in ("LICENSE", "NOTICE", "THIRD_PARTY_LICENSES.md"):
                (root / name).write_text("license")

            def fake_tauri_build(cmd, **_kwargs):
                self.assertFalse((bundle / "nsis").exists())
                self.assertFalse((bundle / "msi").exists())
                (bundle / "nsis").mkdir(parents=True)
                (bundle / "msi").mkdir(parents=True)
                (bundle / "nsis" / "Karto_1.2.3_x64-setup.exe").write_bytes(b"nsis-new")
                (bundle / "msi" / "Karto_1.2.3_x64_en-US.msi").write_bytes(b"msi-new")
                return mock.Mock(returncode=0)

            with (
                mock.patch.object(win_pkg, "ensure_windows_x64_host"),
                mock.patch.object(win_pkg, "resolve_tauri_cli_command", return_value=["tauri"]),
                mock.patch.object(win_pkg.subprocess, "run", side_effect=fake_tauri_build) as run,
            ):
                self.assertEqual(win_pkg.main(args), 0)
                run.assert_called_once()
                config = Path(run.call_args.args[0][-1])
                self.assertEqual(json.loads(config.read_text()), {"version": "1.2.3"})
            names = ("Karto-1.2.3-rc.1-windows-x64-setup.exe", "Karto-1.2.3-rc.1-windows-x64.msi")
            self.assertEqual({p.name for p in out.iterdir()}, set(names))
            self.assertEqual((out / names[0]).read_bytes(), b"nsis-new")
            self.assertEqual((out / names[1]).read_bytes(), b"msi-new")
            self.assertEqual(json.loads(meta.read_text()), {
                "platform": "windows-x64", "nsis": names[0], "msi": names[1],
                "signed": False, "signing_provider": "none",
            })

    def test_prepare_subprocess_command_wraps_windows_batch_scripts(self) -> None:
        npx_cmd = [
            r"C:\Program Files\nodejs\npx.cmd",
            "--yes",
            "@tauri-apps/cli@2",
            "build",
            "--bundles",
            "nsis,msi",
            "--config",
            r"C:\Users\John Doe\Karto\dist\tauri-release-override.json",
        ]
        wrapped = win_pkg.prepare_subprocess_command(
            npx_cmd,
            is_windows=True,
            comspec=r"C:\Windows\System32\cmd.exe",
        )
        self.assertIsInstance(wrapped, str)
        self.assertEqual(
            wrapped,
            r'C:\Windows\System32\cmd.exe /d /s /c ""C:\Program Files\nodejs\npx.cmd" '
            r'--yes @tauri-apps/cli@2 build --bundles "nsis,msi" --config '
            r'"C:\Users\John Doe\Karto\dist\tauri-release-override.json""',
        )

        amp_wrapped = win_pkg.prepare_subprocess_command(
            [r"C:\nodejs\npx.cmd", "--config", r"D:\a&b\override.json"],
            is_windows=True,
            comspec="cmd.exe",
        )
        self.assertEqual(amp_wrapped, r'cmd.exe /d /s /c "C:\nodejs\npx.cmd --config "D:\a&b\override.json""')

        slash_wrapped = win_pkg.prepare_subprocess_command(
            [r"C:\Program Files\nodejs\npx.cmd", r"C:\dir with space\\"],
            is_windows=True,
            comspec="cmd.exe",
        )
        self.assertIn(r'"C:\dir with space\\\\"', slash_wrapped)

        cargo_cmd = ["cargo", "tauri", "build", "--config", r"C:\Users\John Doe\override.json"]
        self.assertEqual(win_pkg.prepare_subprocess_command(cargo_cmd, is_windows=True), cargo_cmd)
        self.assertEqual(win_pkg.prepare_subprocess_command(npx_cmd, is_windows=False), npx_cmd)

        with self.assertRaises(win_pkg.WindowsPackagingError):
            win_pkg.prepare_subprocess_command([r"C:\nodejs\npx.cmd", 'bad"arg'], is_windows=True)

    def test_build_signing_modes_preflight_and_conflict_checks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bundle = root / "windows/target/release/bundle"
            app_exe = root / "windows/target/release/karto-win.exe"
            app_exe.parent.mkdir(parents=True)
            app_exe.write_bytes(b"app")
            (root / "windows/ui").mkdir(parents=True)
            for name in ("LICENSE", "NOTICE", "THIRD_PARTY_LICENSES.md"):
                (root / name).write_text("license")
            pfx = root / "dev.pfx"
            pfx.write_bytes(b"pfx")
            out = root / "out"
            meta = root / "windows.json"
            base_args = [
                "build", "--version", "0.9.1", "--repo-root", str(root),
                "--dist-dir", str(root / "dist"), "--out-dir", str(out), "--meta-out", str(meta),
            ]

            def fake_tauri_build(_cmd, **_kwargs):
                (bundle / "nsis").mkdir(parents=True, exist_ok=True)
                (bundle / "msi").mkdir(parents=True, exist_ok=True)
                (bundle / "nsis" / "Karto_0.9.1_x64-setup.exe").write_bytes(b"nsis")
                (bundle / "msi" / "Karto_0.9.1_x64_en-US.msi").write_bytes(b"msi")
                return mock.Mock(returncode=0)

            clean_env = {
                k: v for k, v in win_pkg.os.environ.items()
                if k not in {"KARTO_WIN_SIGN_PFX_PASSWORD", "WINDOWS_CERT_PASSWORD"}
            }

            # 1. Conflicting signing flags fail before running Tauri.
            with (
                mock.patch.object(win_pkg, "ensure_windows_x64_host"),
                mock.patch.object(win_pkg.subprocess, "run") as run,
            ):
                self.assertEqual(win_pkg.main([*base_args, "--pfx", str(pfx), "--unsigned"]), 1)
                run.assert_not_called()

            # 2. Non-interactive PFX build without password fails fast before running Tauri.
            with (
                mock.patch.dict(win_pkg.os.environ, clean_env, clear=True),
                mock.patch.object(win_pkg, "ensure_windows_x64_host"),
                mock.patch.object(win_pkg.sys.stdin, "isatty", return_value=False),
                mock.patch.object(win_pkg.subprocess, "run") as run,
            ):
                self.assertEqual(win_pkg.main([*base_args, "--pfx", str(pfx)]), 1)
                run.assert_not_called()

            # 3. Missing signtool.exe fails fast before running Tauri in signing modes.
            with (
                mock.patch.dict(win_pkg.os.environ, {**clean_env, "KARTO_WIN_SIGN_PFX_PASSWORD": "secret"}, clear=True),
                mock.patch.object(win_pkg, "ensure_windows_x64_host"),
                mock.patch.object(win_pkg, "find_signtool", side_effect=win_pkg.WindowsPackagingError("missing")),
                mock.patch.object(win_pkg.subprocess, "run") as run,
            ):
                self.assertEqual(win_pkg.main([*base_args, "--pfx", str(pfx)]), 1)
                run.assert_not_called()

            # 4. PFX signing wires adapter env and verifies karto-win.exe + both installers.
            with (
                mock.patch.dict(win_pkg.os.environ, {**clean_env, "KARTO_WIN_SIGN_PFX_PASSWORD": "secret"}, clear=True),
                mock.patch.object(win_pkg, "ensure_windows_x64_host"),
                mock.patch.object(win_pkg, "find_signtool", return_value=Path("/fake/signtool.exe")),
                mock.patch.object(win_pkg, "resolve_tauri_cli_command", return_value=["tauri"]),
                mock.patch.object(win_pkg, "verify_authenticode") as verify_mock,
                mock.patch.object(win_pkg.subprocess, "run", side_effect=fake_tauri_build) as run,
            ):
                self.assertEqual(win_pkg.main([*base_args, "--pfx", str(pfx)]), 0)
                run_env = run.call_args.kwargs["env"]
                self.assertEqual(run_env["KARTO_WIN_SIGN_PFX_PATH"], str(pfx.resolve()))
                self.assertEqual(run_env["KARTO_WIN_SIGN_PFX_PASSWORD"], "secret")
                verified = verify_mock.call_args.args[0]
                self.assertEqual([p.name for p in verified], [
                    "karto-win.exe",
                    "Karto-0.9.1-windows-x64-setup.exe",
                    "Karto-0.9.1-windows-x64.msi",
                ])
                self.assertEqual(json.loads(meta.read_text()), {
                    "platform": "windows-x64",
                    "nsis": "Karto-0.9.1-windows-x64-setup.exe",
                    "msi": "Karto-0.9.1-windows-x64.msi",
                    "signed": True,
                    "signing_provider": "authenticode-pfx",
                })

            # 5. Store thumbprint mode sets thumbprint + machine-store env.
            with (
                mock.patch.dict(win_pkg.os.environ, clean_env, clear=True),
                mock.patch.object(win_pkg, "ensure_windows_x64_host"),
                mock.patch.object(win_pkg, "find_signtool", return_value=Path("/fake/signtool.exe")),
                mock.patch.object(win_pkg, "resolve_tauri_cli_command", return_value=["tauri"]),
                mock.patch.object(win_pkg, "verify_authenticode") as verify_mock,
                mock.patch.object(win_pkg.subprocess, "run", side_effect=fake_tauri_build) as run,
            ):
                self.assertEqual(
                    win_pkg.main([*base_args, "--thumbprint", "ABCDEF1234", "--machine-store"]),
                    0,
                )
                run_env = run.call_args.kwargs["env"]
                self.assertEqual(run_env["KARTO_WIN_SIGN_THUMBPRINT"], "ABCDEF1234")
                self.assertEqual(run_env["KARTO_WIN_SIGN_STORE_MACHINE"], "1")
                verify_mock.assert_called_once()
                self.assertEqual(json.loads(meta.read_text())["signing_provider"], "authenticode-store")

            # 6. Custom sign-command with --skip-verify does not require signtool.exe.
            with (
                mock.patch.dict(win_pkg.os.environ, clean_env, clear=True),
                mock.patch.object(win_pkg, "ensure_windows_x64_host"),
                mock.patch.object(win_pkg, "find_signtool", side_effect=AssertionError("should not probe signtool")),
                mock.patch.object(win_pkg, "resolve_tauri_cli_command", return_value=["tauri"]),
                mock.patch.object(win_pkg, "verify_authenticode") as verify_mock,
                mock.patch.object(win_pkg.subprocess, "run", side_effect=fake_tauri_build),
            ):
                self.assertEqual(
                    win_pkg.main([*base_args, "--sign-command", "custom-signer %1", "--skip-verify"]),
                    0,
                )
                verify_mock.assert_not_called()
                self.assertEqual(json.loads(meta.read_text())["signing_provider"], "authenticode-custom")

    def test_ensure_windows_x64_host_blocks_wow64_arm64_emulation(self) -> None:
        with (
            mock.patch.object(win_pkg.os, "name", "nt"),
            mock.patch.dict(
                win_pkg.os.environ,
                {"PROCESSOR_ARCHITECTURE": "AMD64", "PROCESSOR_ARCHITEW6432": "ARM64"},
                clear=True,
            ),
            mock.patch.object(win_pkg.platform, "machine", return_value="AMD64"),
        ):
            with self.assertRaises(win_pkg.WindowsPackagingError):
                win_pkg.ensure_windows_x64_host()

    def test_collect_unsigned_mode_and_conflict_rejection(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bundle_dir = root / "bundle"
            (bundle_dir / "nsis").mkdir(parents=True)
            (bundle_dir / "msi").mkdir(parents=True)
            (bundle_dir / "nsis" / "Karto_0.8.0_x64-setup.exe").write_bytes(b"nsis")
            (bundle_dir / "msi" / "Karto_0.8.0_x64_en-US.msi").write_bytes(b"msi")

            out_dir = root / "out"
            meta_out = root / "windows.json"
            self.assertEqual(
                win_pkg.main(
                    [
                        "collect",
                        "--version",
                        "0.8.0",
                        "--bundle-dir",
                        str(bundle_dir),
                        "--out-dir",
                        str(out_dir),
                        "--meta-out",
                        str(meta_out),
                        "--unsigned",
                    ]
                ),
                0,
            )
            meta = json.loads(meta_out.read_text(encoding="utf-8"))
            self.assertEqual(meta["nsis"], "Karto-0.8.0-windows-x64-setup.exe")
            self.assertEqual(meta["msi"], "Karto-0.8.0-windows-x64.msi")
            self.assertFalse(meta["signed"])
            self.assertEqual(meta["signing_provider"], "none")

            self.assertEqual(
                win_pkg.main(
                    [
                        "collect",
                        "--version",
                        "0.8.0",
                        "--bundle-dir",
                        str(bundle_dir),
                        "--out-dir",
                        str(out_dir),
                        "--signed",
                        "--unsigned",
                    ]
                ),
                1,
            )

    def test_windows_sign_adapter_and_release_workflow_contracts(self) -> None:
        sign_ps1 = (REPO_ROOT / "tools" / "windows_sign_file.ps1").read_text(encoding="utf-8")
        self.assertIn("KARTO_WIN_SIGN_PFX_PATH", sign_ps1)
        self.assertIn("KARTO_WIN_SIGN_PFX_PASSWORD", sign_ps1)
        self.assertIn("KARTO_WIN_SIGN_THUMBPRINT", sign_ps1)
        self.assertIn("nsis_tauri_utils.dll", sign_ps1)
        self.assertIn("function Invoke-SignTool", sign_ps1)
        self.assertIn('$ErrorActionPreference = "Continue"', sign_ps1)
        self.assertIn("verify", sign_ps1)
        self.assertIn("/pa", sign_ps1)
        self.assertIn("SHA256", sign_ps1)

        release_ps1 = (REPO_ROOT / "tools" / "package_windows_release.ps1").read_text(encoding="utf-8")
        self.assertIn("package_windows_app.py", release_ps1)
        self.assertIn("ARM64", release_ps1)
        self.assertIn("PROCESSOR_ARCHITEW6432", release_ps1)

        workflow = (REPO_ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
        # GitHub Actions forbids referencing `secrets.` directly inside `if:` expressions
        for lineno, line in enumerate(workflow.splitlines(), start=1):
            if re.match(r"^\s*if:\s*", line):
                self.assertNotIn("secrets.", line, f"Invalid secrets reference in if: at release.yml:{lineno}")

        self.assertIn("PROCESSOR_ARCHITEW6432", workflow)
        self.assertIn(r"tools\package_windows_app.py build --version", workflow)
        self.assertIn("name: karto-macos-release", workflow)
        self.assertIn("name: karto-windows-release", workflow)
        self.assertIn("Clean up temporary Windows signing certificate", workflow)


if __name__ == "__main__":
    unittest.main()
