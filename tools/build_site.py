"""Assemble the public Karto page from an official release asset list."""
from __future__ import annotations

import argparse
from html import escape
import json
from pathlib import Path
import re
import shutil
from string import Template

from update_channel import read_snapshot
from update_release import KEYS

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / "frontend/Sources/KartoLauncher/Resources"
STYLESHEET = ROOT / "site/site.css"
SCRIPT = ROOT / "site/site.js"
APPROVED_FEED = ROOT / "updates/v1/stable.json"
PUBLIC_FILES = (
    # Previously cached HTML still references these standalone URLs.
    STYLESHEET,
    SCRIPT,
    ROOT / "windows/src-tauri/icons/128x128.png",
    RESOURCES / "Fonts/Manrope-Variable.ttf",
    RESOURCES / "Fonts/Manrope-OFL.txt",
    RESOURCES / "Brand/sky-kingdom.webp",
    RESOURCES / "Brand/lantern-harbor.webp",
    RESOURCES / "Brand/coastal-drift.webp",
)


def translations() -> dict[str, str]:
    locales = json.loads((ROOT / "site/locales.json").read_text(encoding="utf-8"))
    fields = {
        key: "".join(
            f'<span class="i18n" lang="{lang}">{escape(copy[key])}</span>'
            for lang, copy in locales.items()
        )
        for key in locales["en"]
    }
    fields["language_links"] = "".join(
        f'<a lang="{lang}" href="?lang={lang if lang != "zh-CN" else "zh"}">{escape(copy["name"])}</a>'
        for lang, copy in locales.items()
    )
    return fields


def build(release: dict, output: Path) -> None:
    tag = release["tag_name"]
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        raise ValueError(f"Unexpected stable release tag: {tag!r}")
    fields = {"tag": tag, **translations()}
    for key, target, suffix in (("mac", "macos-arm64", "dmg"), ("windows", "windows-x64-setup", "exe")):
        stem = f"Karto-{tag[1:]}-{target}"
        for variant in ("", "-unsigned"):
            name = f"{stem}{variant}.{suffix}"
            if name in release["assets"]:
                fields[key] = f"https://github.com/wufulin/Karto/releases/download/{tag}/{name}"
                if key == "mac":
                    fields["mac_note"] = "·&nbsp;" + fields["unsigned"] if variant else ""
                break
        else:
            raise ValueError(f"No {target} installer in {tag}")

    # Ship the markup and its language rules as one cacheable document.
    fields["stylesheet"] = STYLESHEET.read_text(encoding="utf-8")
    fields["script"] = SCRIPT.read_text(encoding="utf-8")
    html = Template((ROOT / "site/index.html").read_text(encoding="utf-8")).substitute(fields)
    output.mkdir(parents=True)
    for asset in PUBLIC_FILES:
        shutil.copyfile(asset, output / asset.name)
    (output / "index.html").write_text(html, encoding="utf-8")
    # Only carry the last independently approved snapshot. Never derive it from latest.
    if APPROVED_FEED.is_file():
        data = APPROVED_FEED.read_bytes()
        read_snapshot(data, json.loads(KEYS.read_text()))
        target = output / "updates/v1/stable.json"
        target.parent.mkdir(parents=True)
        target.write_bytes(data)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("release", type=Path, help="JSON with tag_name and assets (names only)")
    parser.add_argument("output", type=Path, help="New directory for the Pages artifact")
    args = parser.parse_args()
    build(json.loads(args.release.read_text(encoding="utf-8")), args.output)
