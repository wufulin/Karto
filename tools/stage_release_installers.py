"""Verify the release bundle and prepare direct downloads before generating the SBOM."""
import json
import os
import shutil
from pathlib import Path


def stage_installers(assets: Path, metadata: Path, *, stable: bool) -> None:
    mac = json.loads((metadata / "macos.json").read_text(encoding="utf-8"))
    win = json.loads((metadata / "windows.json").read_text(encoding="utf-8"))
    expected = {mac["artifact"], win["nsis"], win["msi"]}
    actual = {p.name for p in assets.iterdir() if p.is_file()}
    if actual != expected:
        raise ValueError(f"Release asset mismatch: expected {sorted(expected)}, got {sorted(actual)}")

    # GitHub's /releases/latest/download/ URLs need the same asset names across releases.
    if stable:
        shutil.copyfile(assets / mac["artifact"], assets / "Karto-macos-arm64.dmg")
        shutil.copyfile(assets / win["nsis"], assets / "Karto-windows-x64-setup.exe")


if __name__ == "__main__":
    stage_installers(
        Path("release-assets"), Path("release-meta"), stable=os.environ["IS_PRERELEASE"] == "false"
    )
