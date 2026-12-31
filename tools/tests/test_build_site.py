"""Check public Karto Pages assets and installer selection without GitHub access."""
from pathlib import Path
import re
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build_site  # noqa: E402


class SiteTests(unittest.TestCase):
    def test_public_artifact_and_mixed_signing(self):
        release = {
            "tag_name": "v1.2.3",
            "assets": [
                "Karto-1.2.3-macos-arm64-unsigned.dmg",
                "Karto-1.2.3-windows-x64-setup.exe",
                "Karto-1.2.3-windows-x64.msi",
            ],
        }
        with tempfile.TemporaryDirectory() as tmp:
            site = Path(tmp) / "Karto"
            build_site.build(release, site)
            page = (site / "index.html").read_text(encoding="utf-8")
            self.assertEqual({p.name for p in site.iterdir()}, {
                "index.html", "site.js", "site.css", "128x128.png", "Manrope-Variable.ttf",
                "Manrope-OFL.txt", "sky-kingdom.webp", "coastal-drift.webp", "lantern-harbor.webp",
            })
            for url in re.findall(r'(?:src|href)="([^"]+)"', page):
                if not url.startswith(("https://", "#", "?")):
                    self.assertTrue((site / url).is_file() and not url.startswith("/"), url)
            downloads = re.findall(r'class="file" href="([^"]+)"(.*?)</a>', page, re.S)
            self.assertEqual([url for url, _ in downloads], [
                f"https://github.com/wufulin/Karto/releases/download/v1.2.3/{name}"
                for name in release["assets"][:2]
            ])
            self.assertEqual(re.findall(r'href="\?lang=([^"]+)">([^<]+)</a>', page), [
                ("zh", "简体中文"), ("zh-TW", "繁體中文"), ("en", "English"),
                ("ja", "日本語"), ("es", "Español"), ("fr", "Français"),
            ])
            for label in ("Unsigned", "未签名", "未簽署", "未署名", "Sin firma", "Non signé"):
                self.assertIn(label, downloads[0][1])
                self.assertNotIn(label, downloads[1][1])

    def test_windows_download_preserves_legacy_url_and_prefers_new_name(self):
        legacy = "Karto-0.9.0-windows-x64-setup-unsigned.exe"
        current = "Karto-0.9.0-windows-x64-setup.exe"
        for assets, expected in (([legacy], legacy), ([legacy, current], current)):
            with self.subTest(assets=assets), tempfile.TemporaryDirectory() as tmp:
                site = Path(tmp) / "Karto"
                build_site.build({
                    "tag_name": "v0.9.0",
                    "assets": ["Karto-0.9.0-macos-arm64.dmg", *assets],
                }, site)
                page = (site / "index.html").read_text(encoding="utf-8")
                url, button = re.findall(r'class="file" href="([^"]+)"(.*?)</a>', page, re.S)[1]
                self.assertTrue(url.endswith("/v0.9.0/" + expected))
                self.assertIn("<small>x64 · EXE</small>", button)

    def test_upgrade_does_not_reuse_cached_bilingual_css_or_script(self):
        release = {"tag_name": "v1.2.3", "assets": [
            "Karto-1.2.3-macos-arm64.dmg", "Karto-1.2.3-windows-x64-setup.exe",
        ]}
        with tempfile.TemporaryDirectory() as tmp:
            site = Path(tmp) / "Karto"
            build_site.build(release, site)
            page = (site / "index.html").read_text(encoding="utf-8")
            self.assertNotIn('href="site.css"', page)
            self.assertNotIn('src="site.js"', page)
            head, body = page.split("</head>")
            css = (site / "site.css").read_text(encoding="utf-8")
            js = (site / "site.js").read_text(encoding="utf-8")
            self.assertIn(f"<style>\n{css}</style>", head)
            self.assertIn(f"<script>\n{js}</script>", body.partition("</dialog>")[2])

    def test_no_publication_with_invalid_or_missing_installer(self):
        with tempfile.TemporaryDirectory() as tmp:
            site = Path(tmp) / "Karto"
            for tag in ('v1.2.3" href="', "v1.2.3"):
                with self.subTest(tag=tag), self.assertRaises(ValueError):
                    build_site.build({"tag_name": tag, "assets": ["Karto-1.2.3-macos-arm64.dmg"]}, site)
                self.assertFalse(site.exists())

    def test_refuse_existing_output_directory(self):
        with tempfile.TemporaryDirectory() as tmp:
            release = {"tag_name": "v1.2.3", "assets": [
                "Karto-1.2.3-macos-arm64.dmg", "Karto-1.2.3-windows-x64-setup.exe",
            ]}
            with self.assertRaises(FileExistsError):
                build_site.build(release, Path(tmp))
