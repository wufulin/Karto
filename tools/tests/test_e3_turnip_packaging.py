#!/usr/bin/env python3
"""Phase E3.3 golden tests: Snapdragon Turnip custom Vulkan driver (--vk-driver) & bc3_keep_rgba8.tsv packaging."""
from __future__ import annotations

import importlib.util
import json
import os
import struct
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOLS = ROOT / "tools"
ENGINE = ROOT / "engine"

sys.path.insert(0, str(TOOLS))
import spike_profile as SP  # noqa: E402


def _make_elf64_so(machine: int = 183, e_type: int = 3, extra: bytes = b"TURNIP_TEST_PAYLOAD") -> bytes:
    hdr = bytearray(64)
    hdr[0:4] = b"\x7fELF"
    hdr[4] = 2  # ELFCLASS64
    hdr[5] = 1  # ELFDATA2LSB
    hdr[6] = 1  # EV_CURRENT
    struct.pack_into("<HH", hdr, 16, e_type, machine)
    return bytes(hdr) + extra


def _load_build_android_module():
    script = ENGINE / "scripts/build_android_from_nsp.py"
    spec = importlib.util.spec_from_file_location("karto_build_android_e3", script)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class _FakeProfile:
    def __init__(self, gid: str, pdir: Path) -> None:
        self.id = gid
        self.dir = pdir


class TestTurnipDriverAndBc3KeepPackaging(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        if not (ENGINE / "scripts/build_android_from_nsp.py").is_file():
            raise unittest.SkipTest("engine/ is not synced; run `python3 tools/engine.py sync`")
        cls.ba = _load_build_android_module()

    def test_inspect_vk_driver_accepts_adpkg_zip_and_raw_arm64_so(self) -> None:
        arm64_so = _make_elf64_so(machine=183)
        with tempfile.TemporaryDirectory(prefix="karto-e3-drv-") as td:
            d = Path(td)
            raw_so = d / "vulkan.adreno.so"
            raw_so.write_bytes(arm64_so)
            info_so = self.ba.inspect_vk_driver(raw_so)
            self.assertEqual(info_so["lib_name"], "vulkan.adreno.so")
            self.assertEqual(info_so["bytes"], arm64_so)

            adpkg = d / "turnip-v25.1.0-r2.adpkg.zip"
            with zipfile.ZipFile(adpkg, "w", zipfile.ZIP_DEFLATED) as zf:
                zf.writestr(
                    "meta.json",
                    json.dumps(
                        {
                            "schemaVersion": 1,
                            "name": "Mesa Turnip",
                            "vendor": "Mesa",
                            "driverVersion": "25.1.0-R2",
                            "minApi": 30,
                            "libraryName": "libvulkan_freedreno.so",
                        }
                    ),
                )
                zf.writestr("libvulkan_freedreno.so", arm64_so)
            info_zip = self.ba.inspect_vk_driver(adpkg)
            self.assertEqual(info_zip["lib_name"], "libvulkan_freedreno.so")
            self.assertEqual(info_zip["display_name"], "Mesa Turnip")
            self.assertEqual(info_zip["driver_version"], "25.1.0-R2")
            self.assertEqual(info_zip["bytes"], arm64_so)

            # Reject x86_64 ELF64 (EM_X86_64 = 62)
            x64_so = d / "libvulkan_x64.so"
            x64_so.write_bytes(_make_elf64_so(machine=62))
            with self.assertRaises(self.ba.BuildError):
                self.ba.inspect_vk_driver(x64_so)

            # Reject archive missing meta.json's libraryName
            bad_zip = d / "missing.adpkg.zip"
            with zipfile.ZipFile(bad_zip, "w", zipfile.ZIP_DEFLATED) as zf:
                zf.writestr("meta.json", json.dumps({"name": "Broken", "libraryName": "missing.so"}))
            with self.assertRaises(self.ba.BuildError):
                self.ba.inspect_vk_driver(bad_zip)

    def test_make_game_app_bundles_turnip_driver_and_bc3_keep_table_into_golden_apk(self) -> None:
        tid = "0100A3501946E000"
        arm64_so = _make_elf64_so(machine=183, extra=b"KARTO_TURNIP_GOLDEN_SO" * 64)
        with tempfile.TemporaryDirectory(prefix="karto-e3-apk-") as td:
            d = Path(td)
            old_ks = self.ba.KEYSTORE
            self.ba.KEYSTORE = d / "karto-test.p12"
            try:
                pdir = d / "profile" / tid
                pdir.mkdir(parents=True)
                keep_text = "# alpha-sensitive BC3 textures\n0123456789abcdef\n"
                (pdir / "bc3_keep_rgba8.tsv").write_text(keep_text, encoding="utf-8")
                prof = _FakeProfile(tid, pdir)

                adpkg = d / "turnip.adpkg.zip"
                with zipfile.ZipFile(adpkg, "w", zipfile.ZIP_DEFLATED) as zf:
                    zf.writestr(
                        "meta.json",
                        json.dumps({"name": "Mesa Turnip", "driverVersion": "25.1.0", "libraryName": "libvulkan_freedreno.so"}),
                    )
                    zf.writestr("libvulkan_freedreno.so", arm64_so)

                work = d / "work"
                logs = work / "logs"
                logs.mkdir(parents=True)
                drv_info = self.ba.inspect_vk_driver(adpkg)
                staged_drv = self.ba.stage_vk_driver(drv_info, work)
                defaults = self.ba.defaults_text(
                    prof,
                    "zh-Hans",
                    vk_driver_rel=f"games/{tid}/vk_driver/{staged_drv[1]}",
                )
                self.assertIn(f"DM_VK_DRIVER=games/{tid}/vk_driver/libvulkan_freedreno.so\n", defaults)

                game = d / "extract" / "v0"
                game.mkdir(parents=True)
                (game / "RomFS.img").write_bytes(b"DMROMFS1" + os.urandom(4096))
                patched = d / "patched"
                patched.mkdir()
                (patched / "main.fixups.tsv").write_text("# fixups\n", encoding="utf-8")
                font = d / "font"
                font.mkdir()
                (font / "nintendo_ext.ttf").write_bytes(b"TTF0" * 32)
                spv = d / "spv"
                spv.mkdir()
                (spv / "0001.spv").write_bytes(b"\x03\x02\x23\x07" * 64)

                host_dir = d / "host_bin"
                host_dir.mkdir()
                host_so = host_dir / f"libdmhost_{tid}.so"
                host_so.write_bytes(_make_elf64_so(machine=183, extra=os.urandom(4096)))
                for lib_name in self.ba.VK_DRIVER_LIBS:
                    (host_dir / lib_name).write_bytes(_make_elf64_so(machine=183, extra=os.urandom(2048)))

                out_dir = d / "out"
                env = dict(os.environ)
                env["KARTO_DATA_DIR"] = str(d / "karto_data")
                made, inside = self.ba.make_game_app(
                    sdk=d / "no_sdk_needed",
                    g=prof,
                    game=game,
                    patched=patched,
                    spv=spv,
                    font=font,
                    aoc=d / "no_aoc",
                    defaults=defaults,
                    so=host_so,
                    meta={"title_id": tid, "name": "Octopath Turnip Golden", "version": "v0"},
                    work=work,
                    logs=logs,
                    env=env,
                    out_dir=out_dir,
                    xapk=False,
                    beside=True,
                    vk_driver=staged_drv,
                )
                self.assertFalse(inside)
                apk_path = made[0]
                self.assertTrue(apk_path.is_file())
                self.assertEqual(SP.verify_apk_alignment(apk_path), 0)

                with zipfile.ZipFile(apk_path, "r") as zf:
                    names = set(zf.namelist())
                    self.assertIn("lib/arm64-v8a/libadrenotools.so", names)
                    self.assertIn("assets/game/vk_driver/libvulkan_freedreno.so", names)
                    self.assertIn("assets/game/bc3_keep_rgba8.tsv", names)
                    self.assertEqual(zf.read("assets/game/vk_driver/libvulkan_freedreno.so"), arm64_so)
                    self.assertEqual(zf.read("assets/game/bc3_keep_rgba8.tsv").decode("utf-8"), keep_text)

                    files_list = zf.read("assets/game/files.txt").decode("utf-8").splitlines()
                    self.assertIn("vk_driver/libvulkan_freedreno.so", files_list)
                    self.assertIn("bc3_keep_rgba8.tsv", files_list)

                    dflt_text = zf.read("assets/game/defaults.txt").decode("utf-8")
                    self.assertIn(f"DM_VK_DRIVER=games/{tid}/vk_driver/libvulkan_freedreno.so", dflt_text)
            finally:
                self.ba.KEYSTORE = old_ks


if __name__ == "__main__":
    unittest.main()
