"""Match the public README download links to the files staged for GitHub Releases."""
import json
import re
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

from stage_release_installers import stage_installers  # noqa: E402


class ReleaseDownloadTests(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.meta = Path(tmp.name)
        self.assets = self.meta / "assets"
        self.assets.mkdir()
        self.dmg = "Karto-1.2.3-macos-arm64.dmg"
        self.exe = "Karto-1.2.3-windows-x64-setup.exe"
        self.msi = "Karto-1.2.3-windows-x64.msi"
        (self.meta / "macos.json").write_text(json.dumps({"artifact": self.dmg}), encoding="utf-8")
        (self.meta / "windows.json").write_text(json.dumps({"nsis": self.exe, "msi": self.msi}), encoding="utf-8")
        for name in (self.dmg, self.exe, self.msi):
            (self.assets / name).write_bytes(name.encode())

    def test_stable_downloads_match_the_originals_in_every_readme(self) -> None:
        stage_installers(self.assets, self.meta, stable=True)
        downloads = {"Karto-macos-arm64.dmg": self.dmg, "Karto-windows-x64-setup.exe": self.exe}
        for alias, original in downloads.items():
            self.assertEqual((self.assets / alias).read_bytes(), (self.assets / original).read_bytes())
        self.assertTrue((self.assets / self.msi).is_file())
        for readme in ROOT.glob("README*.md"):
            with self.subTest(readme=readme.name):
                links = re.findall(
                    r'href="https://github\.com/wufulin/Karto/releases/latest/download/([^"]+)"',
                    readme.read_text(encoding="utf-8"),
                )
                self.assertCountEqual(links, downloads.keys())

    def test_prerelease_keeps_only_versioned_installers(self) -> None:
        stage_installers(self.assets, self.meta, stable=False)
        self.assertEqual({p.name for p in self.assets.iterdir()}, {self.dmg, self.exe, self.msi})

    def assert_bundle_rejected(self) -> None:
        before = set(self.assets.iterdir())
        with self.assertRaisesRegex(ValueError, "Release asset mismatch"):
            stage_installers(self.assets, self.meta, stable=True)
        self.assertEqual(set(self.assets.iterdir()), before)

    def test_extra_installer_stops_before_creating_downloads(self) -> None:
        (self.assets / "unexpected.exe").touch()
        self.assert_bundle_rejected()

    def test_missing_installer_stops_before_creating_downloads(self) -> None:
        (self.assets / self.exe).unlink()
        self.assert_bundle_rejected()
