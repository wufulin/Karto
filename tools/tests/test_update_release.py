"""Offline release, channel and Pages invariants. Contains no signing credentials."""
import base64
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))
import build_site
import package_macos_app
import release_version
from stage_release_installers import stage_installers
import update_channel
import update_release


class Updates(unittest.TestCase):
    def setUp(self):
        self.fixture = json.loads(Path(__file__).with_name("update-v1.json").read_text())
        self.now = datetime(2027, 1, 1, tzinfo=timezone.utc)

    def test_versions_build_limits_and_installer_identity(self):
        for number, expected in [(10000, "1.0.0"), (10001, "1.0.1"), (99999999, "9999.99.99")]:
            self.assertEqual(expected, release_version.bundle_build(number))
        for num in (9999, 100000000):
            with self.assertRaises(ValueError):
                release_version.bundle_build(num)
        for v in self.fixture["versions"]:
            plist = plistlib.loads(package_macos_app.build_info_plist(
                display_version=v, plist_version="0.9.0", build_number=10001))
            self.assertEqual((plist["KartoReleaseVersion"], plist["CFBundleShortVersionString"],
                              plist["KartoBuildNumber"], plist["CFBundleVersion"]), (v, "0.9.0", 10001, "1.0.1"))
        for version in ("0.9.0-beta.01", "0.9.0-a..b"):
            with self.assertRaises(ValueError):
                release_version.normalize_tag(version)

    def test_independent_roots_and_rotation(self):
        keys = self.fixture["keys"]
        enrolled = json.loads(update_release.KEYS.read_text())
        update_release.check_keys(enrolled)
        for role, ring in keys.items():
            self.assertTrue(set(enrolled[role].values()).isdisjoint(ring.values()))
        keys["channel"]["new"] = base64.b64encode(bytes(range(32))).decode()
        self.assertTrue(update_release.check_keys(keys))
        keys["manifest"]["new"] = keys["channel"]["new"]
        with self.assertRaises(ValueError):
            update_release.check_keys(keys)

    def test_channel_requires_verified_stable_and_carries_other_slots(self):
        with tempfile.TemporaryDirectory() as tmp:
            assets = Path(tmp)
            for url, data in self.fixture["releases"].items():
                if "/v1.0.0/" in url:
                    (assets / url.split("/")[-1]).write_bytes(data.encode())
            path = assets / "update-manifest.json"
            m = json.loads(path.read_bytes())
            slot = "windows-x64-msi"
            file = m["artifacts"][slot]
            digest = hashlib.sha256((assets / file["url"].split("/")[-1]).read_bytes()).hexdigest()
            active = dict(tag="v1.0.0", manifest=str(path), sourceCommit=m["sourceCommit"], draft=False,
                          prerelease=False, acceptance="isolated", state="active", verifiedSha256=digest)
            def propose(decision):
                return update_channel.snapshot({}, {"baseRevision": 0, "targets": {slot: decision}},
                                               self.now, self.fixture["keys"])
            first = propose(active)
            self.assertEqual(first["targets"][slot]["manifestSha256"], update_release.digest(path))
            for change in (dict(draft=True), dict(prerelease=True), dict(acceptance=""),
                           dict(verifiedSha256="f"*64), dict(sourceCommit="c"*40)):
                with self.assertRaises(ValueError):
                    propose(active | change)
            with self.assertRaises(ValueError):
                update_channel.snapshot(first, {"baseRevision": 0, "targets": {}}, self.now, self.fixture["keys"])
            second = update_channel.snapshot(first, {"baseRevision": 1, "targets": {
                "macos-arm64-dmg": {"state": "paused"}}}, self.now, self.fixture["keys"])
            self.assertEqual(first["targets"][slot], second["targets"][slot])
            self.assertEqual(second["revision"], 2)
            path.write_bytes(path.read_bytes() + b" ")
            with self.assertRaises(ValueError):
                propose(active)

    def test_release_staging_and_signing_agree_on_direct_downloads_and_preview_msi(self):
        for preview in (False, True):
            with self.subTest(preview=preview), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                assets = root / "assets"
                assets.mkdir()
                version = "1.0.0-beta.1" if preview else "1.0.0"
                common = dict(version=version, buildNumber=10001)
                dmg = f"Karto-{version}-macos-arm64.dmg"
                win = dict(common, nsis=f"Karto-{version}-windows-x64-setup.exe", signed=False)
                if not preview:
                    win["msi"] = f"Karto-{version}-windows-x64.msi"
                for name in [dmg, win["nsis"]] + ([] if preview else [win["msi"]]):
                    (assets / name).write_bytes(name.encode())
                mac = dict(common, signed=True, notarized=True, artifact=dmg,
                           sha256=update_release.digest(assets / dmg))
                (root / "macos.json").write_text(json.dumps(mac))
                (root / "windows.json").write_text(json.dumps(win))
                stage_installers(assets, root, stable=not preview)
                args = (assets, root, self.fixture["keys"], version, 10001, "b"*40, {})
                with patch.object(update_release, "sign", side_effect=RuntimeError("signing reached")):
                    with self.assertRaisesRegex(RuntimeError, "signing reached"):
                        update_release.assemble(*args)
                if not preview:
                    (assets / "Karto-macos-arm64.dmg").write_bytes(b"replacement")
                    with self.assertRaisesRegex(ValueError, "Direct download differs"):
                        update_release.assemble(*args)

    def test_pages_redeploy_keeps_exact_approved_feed(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            approved = root / "stable.json"
            approved.write_bytes(json.dumps(self.fixture["feed"]["A"]).encode())
            roots = root / "roots.json"
            roots.write_text(json.dumps(self.fixture["keys"]))
            with patch.object(build_site, "APPROVED_FEED", approved), patch.object(build_site, "KEYS", roots):
                for v in ("1.0.0", "1.1.0"):
                    release = {"tag_name": "v"+v, "assets": [f"Karto-{v}-macos-arm64.dmg",
                                                            f"Karto-{v}-windows-x64-setup.exe"]}
                    build_site.build(release, root / v)
                    self.assertEqual((root / v / "updates/v1/stable.json").read_bytes(), approved.read_bytes())
                broken = self.fixture["feed"]["A"] | {"signature": self.fixture["feed"]["B"]["signature"]}
                approved.write_text(json.dumps(broken))
                with self.assertRaises(ValueError):
                    build_site.build(release, root / "bad")
