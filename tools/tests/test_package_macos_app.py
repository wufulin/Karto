#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Karto Contributors
"""Unit tests for Karto macOS .app/.dmg packaging, Developer ID signing, and notarization CLI."""
from __future__ import annotations

import argparse
import io
import os
import plistlib
import struct
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch

TOOLS_DIR = Path(__file__).resolve().parent.parent
REPO_ROOT = TOOLS_DIR.parent
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

import brand_config as BC  # noqa: E402
import dmg_layout  # noqa: E402
import package_macos_app as pkg  # noqa: E402


SAMPLE_FIND_IDENTITY_OUTPUT = """\
  1) 8B7461FB8F5BF8E196E28347C045ADAB0F16267E "Apple Development: Test User (7P2NGTQAUU)"
  2) 1098A9ABD32CD2FDE2D0544059C9F907821BE3F5 "Developer ID Application: Example Corp (KMNAZ2VVPJ)"
  3) AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA "Developer ID Application: Expired Corp (EXPIRED123)" (CSSMERR_TP_CERT_EXPIRED)
     3 valid identities found
"""


def read_finder_records(data: bytes) -> dict:
    """Follow the .DS_Store directory and tree pointers independently of the writer."""
    stream = io.BytesIO(data)

    def integer() -> int:
        return struct.unpack(">I", stream.read(4))[0]

    if stream.read(8) != b"\0\0\0\1Bud1":
        raise ValueError("Missing Finder store header")
    stream.seek(4 + integer())
    count = integer()
    stream.read(4)
    blocks = [4 + (integer() & ~31) for _ in range(count)]
    stream.seek((256 - count) * 4, io.SEEK_CUR)
    if integer() != 1 or stream.read(5) != b"\x04DSDB":
        raise ValueError("Missing Finder tree")
    tree = blocks[integer()]
    stream.seek(tree)
    leaf = blocks[integer()]
    stream.seek(leaf)
    if integer() != 0:
        raise ValueError("Expected one leaf")
    records = {}
    for _ in range(integer()):
        name = stream.read(2 * integer()).decode("utf-16be")
        key, kind = stream.read(4), stream.read(4)
        records[name, key] = stream.read(integer() if kind == b"blob" else 4)
    return records


class PackageMacOSAppTests(unittest.TestCase):
    def test_normalize_version(self) -> None:
        self.assertEqual(pkg.normalize_version("v0.6.0"), ("0.6.0", "0.6.0"))
        self.assertEqual(pkg.normalize_version("v0.7.0-rc.1"), ("0.7.0-rc.1", "0.7.0"))
        self.assertEqual(pkg.normalize_version("main"), ("main", "0.0.0"))
        self.assertEqual(pkg.normalize_version("   "), ("0.0.0-dev", "0.0.0"))

    def test_parse_and_resolve_signing_identities(self) -> None:
        identities = pkg.parse_codesign_identities(SAMPLE_FIND_IDENTITY_OUTPUT)
        self.assertEqual(len(identities), 3)
        self.assertFalse(identities[0].is_developer_id_application)
        self.assertTrue(identities[1].is_developer_id_application)
        self.assertEqual(identities[1].team_id, "KMNAZ2VVPJ")
        self.assertFalse(identities[2].is_developer_id_application)

        sign_arg, is_dev, label = pkg.resolve_signing_identity("auto", identities=identities)
        self.assertTrue(is_dev)
        self.assertEqual(sign_arg, "Developer ID Application: Example Corp (KMNAZ2VVPJ)")
        self.assertEqual(label, sign_arg)

        # Explicit SHA-1 lookup resolves to the matching valid identity
        sha_arg, is_dev_sha, _ = pkg.resolve_signing_identity(
            "1098a9abd32cd2fde2d0544059c9f907821be3f5", identities=identities
        )
        self.assertTrue(is_dev_sha)
        self.assertEqual(sha_arg, "Developer ID Application: Example Corp (KMNAZ2VVPJ)")

        # Expired certificate is rejected
        with self.assertRaises(pkg.PackagingError):
            pkg.resolve_signing_identity(
                "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", identities=identities
            )

        # Unsigned explicit mode
        u_arg, u_dev, _ = pkg.resolve_signing_identity("-", identities=identities)
        self.assertEqual(u_arg, "-")
        self.assertFalse(u_dev)

        # Fallback when no valid Developer ID exists
        no_dev = [identities[0]]
        with self.assertRaises(pkg.PackagingError):
            pkg.resolve_signing_identity("auto", allow_unsigned=False, identities=no_dev)
        fb_arg, fb_dev, _ = pkg.resolve_signing_identity("auto", allow_unsigned=True, identities=no_dev)
        self.assertEqual(fb_arg, "-")
        self.assertFalse(fb_dev)

        # Multiple valid Developer IDs require explicit selection
        dup_dev = [
            identities[1],
            pkg.SigningIdentity(
                sha1="BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB",
                name="Developer ID Application: Second Corp (TEAM222222)",
            ),
        ]
        with self.assertRaises(pkg.PackagingError):
            pkg.resolve_signing_identity("auto", identities=dup_dev)

    def test_required_notarization_rejects_missing_credentials_before_build(self) -> None:
        args = pkg.build_parser().parse_args(["build", "--version", "1.0.0", "--require-notarize"])
        identities = pkg.parse_codesign_identities(SAMPLE_FIND_IDENTITY_OUTPUT)
        with patch.object(pkg, "list_codesign_identities", return_value=identities), patch.dict(
            pkg.os.environ, {}, clear=True
        ), self.assertRaisesRegex(pkg.PackagingError, "no notarization credentials"):
            pkg.cmd_build(args)

    def test_notarized_dmg_requires_valid_final_signatures_and_hardened_app(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            dmg = Path(tmp) / "test.dmg"
            dmg.touch()

            def run(cmd, **kwargs):
                if cmd[:2] == ["hdiutil", "attach"]:
                    (Path(cmd[-2]) / "Karto.app").mkdir()
                if cmd[:2] == ["codesign", "-dvv"]:
                    flags = "" if failure == "runtime" else "flags=0x10000(runtime)"
                    team = "ZZZZZZZZZZ" if failure == "team" and cmd[-1] == str(dmg) else "KMNAZ2VVPJ"
                    identifier = "other" if failure == "bundle" else BC.MAC_LAUNCHER_BUNDLE_ID
                    authority = "Apple Development" if failure == "authority" else "Developer ID Application"
                    info = f"{flags}\nIdentifier={identifier}\nAuthority={authority}: Example\nTeamIdentifier={team}"
                    return subprocess.CompletedProcess(cmd, 0, "", info)
                target = "dmg" if cmd[-1] == str(dmg) else "app"
                failed = cmd[:2] == ["codesign", "--verify"] and failure == target
                return subprocess.CompletedProcess(cmd, int(failed), "", "")

            with patch.object(pkg, "run_cmd", side_effect=run):
                for failure in ("dmg", "app", "runtime", "team", "bundle", "authority"):
                    with self.subTest(failure=failure), self.assertRaises(pkg.PackagingError):
                        pkg.verify_dmg_artifact(dmg, expect_notarized=True)
                failure = None
                result = pkg.verify_dmg_artifact(dmg, expect_notarized=True)
                self.assertTrue(result["app_gatekeeper_accepted"])

    def test_resolve_notary_auth_modes(self) -> None:
        base_args = argparse.Namespace(
            notary_profile="",
            notary_keychain="",
            notary_key="",
            notary_key_id="",
            notary_issuer="",
            apple_id="",
            apple_team_id="",
            apple_password="",
        )
        self.assertIsNone(pkg.resolve_notary_auth(base_args, env={}))

        # Keychain profile takes precedence
        prof_auth = pkg.resolve_notary_auth(
            base_args, env={"KARTO_NOTARY_PROFILE": "karto-notary"}
        )
        assert prof_auth is not None
        self.assertEqual(prof_auth.mode, "keychain_profile")
        self.assertEqual(prof_auth.to_cli_args(), ["--keychain-profile", "karto-notary"])

        # API Key auto-discovers unique AuthKey_<ID>.p8 when issuer is supplied
        with tempfile.TemporaryDirectory() as tmp:
            keys_dir = Path(tmp)
            p8 = keys_dir / "AuthKey_82MLATK4UM.p8"
            p8.write_text("DUMMY-KEY-NOT-REAL\n", encoding="utf-8")

            api_auth = pkg.resolve_notary_auth(
                base_args,
                env={"APPLE_API_ISSUER_ID": "11111111-2222-3333-4444-555555555555"},
                private_keys_dir=keys_dir,
            )
            assert api_auth is not None
            self.assertEqual(api_auth.mode, "api_key")
            self.assertEqual(api_auth.api_key_id, "82MLATK4UM")
            self.assertEqual(api_auth.api_key_path, str(p8))
            self.assertEqual(
                api_auth.to_cli_args(),
                [
                    "--key",
                    str(p8),
                    "--key-id",
                    "82MLATK4UM",
                    "--issuer",
                    "11111111-2222-3333-4444-555555555555",
                ],
            )

        # Incomplete API key raises actionable error
        with self.assertRaises(pkg.PackagingError):
            pkg.resolve_notary_auth(
                base_args,
                env={"APPLE_API_KEY_ID": "82MLATK4UM"},
                private_keys_dir=Path("/nonexistent-karto-dir"),
            )

        # Apple ID + app-specific password mode
        id_auth = pkg.resolve_notary_auth(
            base_args,
            env={
                "APPLE_ID": "dev@example.com",
                "APPLE_TEAM_ID": "KMNAZ2VVPJ",
                "APPLE_APP_PASSWORD": "xxxx-xxxx-xxxx-xxxx",
            },
        )
        assert id_auth is not None
        self.assertEqual(id_auth.mode, "apple_id")
        self.assertNotIn("xxxx-xxxx-xxxx-xxxx", id_auth.safe_summary())
        cmd = ["xcrun", "notarytool", "submit", "foo.dmg", *id_auth.to_cli_args()]
        redacted = pkg._redact_indices_for_notary(cmd)
        self.assertEqual(cmd[next(iter(redacted))], "xxxx-xxxx-xxxx-xxxx")

    def test_build_info_plist_uses_brand_config(self) -> None:
        raw = pkg.build_info_plist(display_version="0.6.0-rc1", plist_version="0.6.0")
        info = plistlib.loads(raw)
        self.assertEqual(info["CFBundleIdentifier"], BC.MAC_LAUNCHER_BUNDLE_ID)
        self.assertEqual(info["CFBundleName"], BC.APP_NAME)
        self.assertEqual(info["CFBundleExecutable"], "KartoApp")
        self.assertEqual(info["CFBundleShortVersionString"], "0.6.0")
        self.assertEqual(info["KartoReleaseVersion"], "0.6.0-rc1")
        self.assertEqual(info["CFBundleVersion"], "0.6.0")
        self.assertEqual(info["LSMinimumSystemVersion"], "14.0")
        self.assertEqual(info["CFBundleLocalizations"], ["en", "zh-Hans"])
        self.assertTrue(info["NSHighResolutionCapable"])

    def test_assemble_app_bundle_and_nested_sign_discovery(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            bin_dir = tmp_path / "bin"
            bin_dir.mkdir()
            # Fake arm64 Mach-O header
            (bin_dir / "KartoApp").write_bytes(b"\xcf\xfa\xed\xfe" + b"\x00" * 64)
            res_bundle = bin_dir / "Karto_KartoLauncher.bundle" / "Contents" / "Resources"
            res_bundle.mkdir(parents=True)
            (res_bundle / "KartoLogo.png").write_bytes(b"PNG")
            (bin_dir / "Karto_KartoLauncher.bundle" / "Contents" / "Info.plist").write_text(
                "<plist/>", encoding="utf-8"
            )

            stage_dir = tmp_path / "stage"
            framework = bin_dir / "Sparkle.framework"
            version = framework / "Versions/B"
            for name in ("Sparkle", "Autoupdate", "Updater.app/Contents/MacOS/Updater",
                         "XPCServices/Downloader.xpc/Contents/MacOS/Downloader",
                         "XPCServices/Installer.xpc/Contents/MacOS/Installer"):
                binary = version / name
                binary.parent.mkdir(parents=True, exist_ok=True)
                binary.write_bytes(b"\xcf\xfa\xed\xfe" + bytes(64))
                binary.chmod(0o755)
            (version / "Resources").mkdir()
            (version / "Resources/Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "2.11.0"}))
            (framework / "Sparkle").symlink_to("Versions/B/Sparkle")

            app = pkg.assemble_app_bundle(
                repo_root=REPO_ROOT,
                bin_dir=bin_dir,
                stage_dir=stage_dir,
                display_version="0.6.0",
                plist_version="0.6.0",
                generate_icon=False,
            )

            self.assertTrue((app / "Contents" / "MacOS" / "KartoApp").is_file())
            self.assertTrue((app / "Contents" / "Info.plist").is_file())
            self.assertTrue((app / "Contents" / "Resources" / "Karto_KartoLauncher.bundle").is_dir())
            self.assertEqual(pkg.release_sbom.audit_bundle(stage_dir), [])
            for req in ("LICENSE", "NOTICE", "THIRD_PARTY_LICENSES.md"):
                bundled = app / "Contents" / "Resources" / "LICENSES" / req
                self.assertEqual(bundled.read_bytes(), (REPO_ROOT / req).read_bytes())
            self.assertEqual(list(stage_dir.iterdir()), [app])

            # Resource-only .bundle is NOT returned as a nested Mach-O signing target
            targets = pkg.find_nested_sign_targets(app)
            self.assertEqual(len(targets), 9)
            self.assertEqual(targets[-1].name, "Sparkle.framework")
            self.assertTrue((targets[-1] / "Sparkle").is_symlink())
            self.assertFalse(any(p.suffix == ".bundle" for p in targets))

            # Nested Mach-O dylib IS discovered for inside-out signing
            nested_dylib = app / "Contents" / "Frameworks" / "libhelper.dylib"
            nested_dylib.parent.mkdir(parents=True, exist_ok=True)
            nested_dylib.write_bytes(b"\xcf\xfa\xed\xfe" + b"\x00" * 32)
            self.assertCountEqual(pkg.find_nested_sign_targets(app), [*targets, nested_dylib])

    @unittest.skipUnless(
        sys.platform == "darwin" and os.environ.get("KARTO_TEST_PACKAGED_LAUNCH") == "1",
        "requires an interactive macOS session and explicit app launch",
    )
    def test_installed_app_launches_without_swiftpm_build_tree(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            scratch = root / "build"
            build = ["swift", "build", "--package-path", str(REPO_ROOT / "frontend"),
                     "--scratch-path", str(scratch), "--product", "KartoApp", "-c", "release"]
            subprocess.run(build, check=True, timeout=600)
            bin_dir = Path(subprocess.check_output([*build, "--show-bin-path"], text=True).strip())
            self.assertIn(scratch, bin_dir.resolve().parents)
            app = pkg.assemble_app_bundle(
                repo_root=REPO_ROOT, bin_dir=bin_dir, stage_dir=root / "installed",
                display_version="0.0.0-test", plist_version="0.0.0", build_number=10001,
                generate_icon=False,
            )
            pkg.embed_runtime_validator(REPO_ROOT, app)
            self.assertIn(app / "Contents/MacOS/karto-runtime", pkg.find_nested_sign_targets(app))
            pkg.sign_app_bundle(app, sign_identity="-", is_developer_id=False)
            # SwiftPM embeds the original resource path, masking broken lookup on the build host.
            scratch.rename(root / "unavailable")
            data = root / "data"
            (data / "config").mkdir(parents=True)
            (data / "config/preferences.json").write_text('{"automaticArtworkMatching":false}')
            with subprocess.Popen(
                [app / "Contents/MacOS/KartoApp"], cwd=root,
                env={**os.environ, "KARTO_DATA_DIR": str(data)},
            ) as process:
                try:
                    # KartoRootView calls bootstrap after the update client has initialized.
                    deadline = time.monotonic() + 20
                    while not (data / "saves").is_dir():
                        self.assertIsNone(process.poll(), "installed app exited before bootstrap")
                        self.assertLess(time.monotonic(), deadline, "installed app did not bootstrap")
                        time.sleep(0.1)
                    self.assertIsNone(process.poll())
                finally:
                    if process.poll() is None:
                        process.terminate()
                        try:
                            process.wait(timeout=5)
                        except subprocess.TimeoutExpired:
                            process.kill()

    def test_finder_drag_path_and_window(self) -> None:
        records = read_finder_records(dmg_layout.finder_layout(b"volume alias"))
        self.assertEqual(records[".", b"vstl"], b"icnv")
        window = plistlib.loads(records[".", b"bwsp"])
        self.assertFalse(window["ShowToolbar"])
        self.assertFalse(window["ShowSidebar"])
        self.assertTrue(window["WindowBounds"].endswith("{640, 360}}"))
        view = plistlib.loads(records[".", b"icvp"])
        self.assertEqual(view["arrangeBy"], "none")
        self.assertEqual(view["backgroundType"], 2)
        for channel in ("Red", "Green", "Blue"):
            self.assertEqual(view[f"backgroundColor{channel}"], 1.0)
        self.assertEqual(view["backgroundImageAlias"], b"volume alias")
        self.assertEqual(view["iconSize"], 112)
        self.assertEqual(struct.unpack_from(">II", records["Karto.app", b"Iloc"]), (158, 162))
        self.assertEqual(struct.unpack_from(">II", records["Applications", b"Iloc"]), (482, 162))

    @unittest.skipUnless(sys.platform == "darwin", "Requires macOS disk images")
    def test_compressed_dmg_keeps_background_on_its_own_volume(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            stage = root / "stage"
            (stage / "Karto.app").mkdir(parents=True)
            pkg.stage_installer_files(REPO_ROOT, stage)
            dmg = pkg.create_and_sign_dmg(
                stage_dir=stage, dmg_path=root / "test.dmg", volume_name="Karto Test",
                sign_identity="-", is_developer_id=False,
            )
            volume = root / "remounted"
            volume.mkdir()
            pkg.run_cmd([
                "hdiutil", "attach", "-nobrowse", "-noautoopen", "-readonly",
                "-mountpoint", str(volume), str(dmg),
            ])
            try:
                visible = sorted(p.name for p in volume.iterdir() if not p.name.startswith("."))
                self.assertEqual(visible, ["Applications", "Karto.app"])
                self.assertEqual((volume / "Applications").readlink(), Path("/Applications"))
                background = volume / ".background" / "sky-islands.tiff"
                self.assertEqual(background.read_bytes(), (REPO_ROOT / "design" / background.name).read_bytes())
                records = read_finder_records((volume / ".DS_Store").read_bytes())
                alias = plistlib.loads(records[".", b"icvp"])["backgroundImageAlias"]
                self.assertNotIn(str(root).encode(), alias)
                self.assertIn(b"/.background/sky-islands.tiff", alias)
                self.assertEqual(struct.unpack_from(">I", alias, 46)[0], background.parent.stat().st_ino)
                self.assertEqual(struct.unpack_from(">I", alias, 114)[0], background.stat().st_ino)
            finally:
                pkg.run_cmd(["hdiutil", "detach", str(volume), "-quiet"])


if __name__ == "__main__":
    unittest.main()
