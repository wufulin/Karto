# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Karto Contributors
"""Finder metadata for the Karto installation disk. Does not launch Finder or require a GUI."""
from __future__ import annotations

import plistlib
import struct
from pathlib import Path

import brand_config as BC

BACKGROUND = Path(".background/sky-islands.tiff")
WINDOW_SIZE = (640, 360)
ICON_SIZE = 112
ICON_CENTERS = {"Applications": (482, 162), f"{BC.APP_NAME}.app": (158, 162)}


def background_alias(volume: Path, volume_name: str) -> bytes:
    """HFS+ Alias v2 for the mounted volume, without a reference to the build host's DMG.

    Field definitions: https://mac-alias.readthedocs.io/en/latest/alias_fmt.html
    """
    image = volume / BACKGROUND
    target = image.stat()
    # HFS+ creation times have one-second granularity and use the 1904 epoch.
    volume_time = int(volume.stat().st_birthtime) + 2082844800
    file_time = int(target.st_birthtime) + 2082844800

    def tag(kind: int, data: bytes) -> bytes:
        return struct.pack(">hH", kind, len(data)) + data + bytes(len(data) % 2)

    # File, HFS+ ejectable disk, parent and file catalog IDs, no relative search.
    record = struct.pack(
        ">H28pI2sHI64pII8xhh16x",
        0, volume_name.encode("ascii"), volume_time, b"H+", 5, image.parent.stat().st_ino,
        image.name.encode("ascii"), target.st_ino, file_time, -1, -1,
    )
    record += tag(0, image.parent.name.encode("ascii"))
    record += tag(16, struct.pack(">Q", volume_time << 16))
    record += tag(17, struct.pack(">Q", file_time << 16))
    # The legacy Pascal string above holds only 27 bytes, e.g. long prerelease tags need this.
    record += tag(15, struct.pack(">H", len(volume_name)) + volume_name.encode("utf-16be"))
    record += tag(18, f"/{BACKGROUND}".encode("utf-8"))
    record += tag(19, f"/Volumes/{volume_name}".encode("utf-8"))
    record += tag(-1, b"")
    return struct.pack(">4xHH", len(record) + 8, 2) + record


def finder_layout(alias: bytes) -> bytes:
    """Encode the volume view and two icon locations as a single-leaf .DS_Store."""
    width, height = WINDOW_SIZE
    window = {
        "WindowBounds": f"{{{{180, 160}}, {{{width}, {height}}}}}",
        "ShowToolbar": False, "ShowStatusBar": False, "ShowPathbar": False,
        "ShowSidebar": False, "ContainerShowSidebar": False, "ShowTabView": False,
    }
    icons = {
        "viewOptionsVersion": 1, "arrangeBy": "none", "labelOnBottom": True,
        "showIconPreview": True, "showItemInfo": False, "iconSize": float(ICON_SIZE),
        "textSize": 14.0, "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
        "scrollPositionX": 0.0, "scrollPositionY": 0.0,
        "backgroundType": 2, "backgroundImageAlias": alias,
        # Finder on macOS 26 ignores the image and icon size without all three RGB values.
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
    }

    def blob(data: bytes) -> bytes:
        return b"blob" + struct.pack(">I", len(data)) + data

    records = [
        (".", b"bwsp", blob(plistlib.dumps(window, fmt=plistlib.FMT_BINARY))),
        (".", b"icvp", blob(plistlib.dumps(icons, fmt=plistlib.FMT_BINARY))),
        (".", b"vSrn", b"long" + struct.pack(">I", 1)),
        (".", b"vstl", b"typeicnv"),
    ]
    for name, (x, y) in sorted(ICON_CENTERS.items()):
        records.append((name, b"Iloc", blob(struct.pack(">IIIHH", x, y, 0xFFFFFFFF, 0xFFFF, 0))))

    # https://metacpan.org/dist/Mac-Finder-DSStore/view/DSStoreFormat.pod
    # Offsets start after the 4-byte version. Block 0 is the allocation directory
    # at 2048, block 1 the tree header at 32, block 2 the only page at 4096.
    page = struct.pack(">II", 0, len(records))
    for name, key, value in records:
        utf16 = name.encode("utf-16be")
        page += struct.pack(">I", len(utf16) // 2) + utf16 + key + value
    if len(page) > 4096:
        raise ValueError("Finder layout exceeds one .DS_Store page")

    header = struct.pack(">I4sIII16x", 1, b"Bud1", 2048, 2048, 2048)
    tree = struct.pack(">IIIII", 2, 0, len(records), 1, 4096)
    # Block addresses encode log2(size) in their five low bits. Pad to 256 entries.
    directory = struct.pack(">IIIII", 3, 0, 2048 | 11, 32 | 5, 4096 | 12).ljust(8 + 1024, b"\0")
    directory += struct.pack(">I5pI", 1, b"DSDB", 1)
    # Only the buddies between the tree and directory, and above the page, are free.
    for power in range(32):
        if 6 <= power <= 10 or 13 <= power <= 30:
            directory += struct.pack(">II", 1, 1 << power)
        else:
            directory += bytes(4)
    return (header + tree).ljust(4 + 2048, b"\0") + directory.ljust(2048, b"\0") + page.ljust(4096, b"\0")
