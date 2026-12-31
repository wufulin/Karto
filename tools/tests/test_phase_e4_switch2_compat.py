#!/usr/bin/env python3
"""Phase E4 (GE4) verification suite: Switch 2 39-bit VA / Monolith allocator, mesh/meshemu spirv-val, and dual-launcher badges."""
from __future__ import annotations

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOLS = ROOT / "tools"
ENGINE = ROOT / "engine"

if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

import verify_mesh_shaders  # noqa: E402
import verify_profiles  # noqa: E402


class TestPhaseE4Switch2AndMeshCompat(unittest.TestCase):
    def test_switch2_profiles_and_android_39bit_va_monolith(self) -> None:
        if not (ENGINE / "dm" / "games" / "game.py").is_file():
            self.skipTest("engine/ not synced")

        summary = verify_profiles.verify_profiles(
            ENGINE,
            targets=("android",),
            check_rewriter=False,
            check_x64_adapters=False,
            check_switch2_va=True,
        )
        self.assertEqual(summary["errors"], [], f"Switch 2 profile VA errors: {summary['errors'][:5]}")
        index = json.loads((ROOT / "design/profiles_index.json").read_text(encoding="utf-8"))
        switch2_ids = {tid for tid, profile in index["profiles"].items() if profile["console"] == "switch2"}
        self.assertEqual(len(switch2_ids), 94)
        self.assertEqual(summary["switch2Profiles"], len(switch2_ids))
        self.assertEqual(summary["switch2VaChecked"], len(switch2_ids))
        self.assertSetEqual({item["titleId"] for item in summary["switch2ProfilesDetail"]}, switch2_ids)
        self.assertIn("0400E95004038001", summary["switch2MonolithProfiles"])

        # Compile and run the real C hle_svc.c Android 39-bit VA step-down & Monolith test in a temp dir.
        clang = shutil.which("clang")
        if clang and sys.platform == "darwin" and (ENGINE / "dm/host/tests/t_svc_memory.c").is_file():
            with tempfile.TemporaryDirectory(prefix="karto-e4-mem-") as td:
                exe = Path(td) / "t_svc_memory_android"
                cmd = [
                    clang,
                    "-O1",
                    "-Wall",
                    "-Werror",
                    "-Wno-unused-function",
                    "-fsanitize=undefined",
                    "-DDM_ANDROID=1",
                    "-DDM_GAME_APP_POOL=UINT64_C(0x01700000)",
                    f"-I{ENGINE / 'dm/host/tests/memory_profile'}",
                    f"-I{ENGINE / 'dm/host'}",
                    "-framework",
                    "CoreFoundation",
                    str(ENGINE / "dm/host/tests/t_svc_memory.c"),
                    "-o",
                    str(exe),
                ]
                res_cc = subprocess.run(cmd, capture_output=True, text=True, check=False)
                self.assertEqual(res_cc.returncode, 0, f"clang compile failed:\n{res_cc.stderr}")
                res_run = subprocess.run([str(exe), "--android-heap"], capture_output=True, text=True, check=False)
                self.assertEqual(res_run.returncode, 0, f"t_svc_memory_android failed:\n{res_run.stderr}")

    def test_mesh_and_meshemu_100_percent_spirv_val(self) -> None:
        if not (ENGINE / "dm" / "android" / "gfx_vk_mesh.inc").is_file():
            self.skipTest("engine/ not synced")
        if not (
            verify_mesh_shaders.find_tool("spirv-val")
            and verify_mesh_shaders.find_tool("spirv-as")
            and verify_mesh_shaders.find_tool("glslangValidator")
            and verify_mesh_shaders.find_tool("clang")
        ):
            self.skipTest("spirv-val / spirv-as / glslangValidator / clang not installed on host")

        summary = verify_mesh_shaders.verify_mesh_shaders(ENGINE)
        self.assertEqual(summary["errors"], [], f"spirv-val failures: {summary['errors'][:10]}")
        c = summary["counts"]
        self.assertGreaterEqual(c["builtinTotal"], 15)
        self.assertEqual(c["builtinPassed"], c["builtinTotal"])
        self.assertGreaterEqual(c["meshSamplesTotal"], 50)
        self.assertEqual(c["meshSamplesPassed"], c["meshSamplesTotal"])
        self.assertGreaterEqual(c["meshemuSamplesTotal"], 50)
        self.assertEqual(c["meshemuSamplesPassed"], c["meshemuSamplesTotal"])
        self.assertGreaterEqual(c["rewriterSamplesTotal"], 75)
        self.assertEqual(c["rewriterSamplesPassed"], c["rewriterSamplesTotal"])
        self.assertTrue(all(summary["e2Invariants"].values()), f"E2 invariant failure: {summary['e2Invariants']}")

    def test_dual_launcher_compatibility_badge_parity(self) -> None:
        canonical = ROOT / "design" / "profiles_index.json"
        swift_copy = ROOT / "frontend" / "Sources" / "KartoCore" / "Resources" / "profiles_index.json"
        self.assertEqual(
            swift_copy.read_bytes(),
            canonical.read_bytes(),
            "macOS KartoCore bundled profiles_index.json must match design/profiles_index.json byte-for-byte",
        )
        idx = json.loads(canonical.read_text(encoding="utf-8"))
        self.assertEqual(idx["engineCommit"], (ROOT / ".upstream-ref").read_text(encoding="utf-8").strip())

        # Check Windows karto-core-cli JSON output parity with design/profiles_index.json
        cargo = shutil.which("cargo")
        if cargo:
            summary_raw = subprocess.check_output(
                [cargo, "run", "-q", "--manifest-path", str(ROOT / "windows/Cargo.toml"), "-p", "karto-core-cli", "--", "compat-summary"],
                cwd=ROOT,
                text=True,
            )
            win_sum = json.loads(summary_raw)
            self.assertEqual(win_sum["totalProfiles"], idx["summary"]["totalProfiles"])
            self.assertEqual(win_sum["switch1Profiles"], idx["summary"]["switch1Profiles"])
            self.assertEqual(win_sum["switch2Profiles"], idx["summary"]["switch2Profiles"])
            self.assertEqual(win_sum["verifiedCounts"], idx["summary"]["verifiedCounts"])

            checks = {
                "0100A3501946E000": ("verified_playable", "verified_playable", "profile_unverified", "verified_playable"),
                "0100ABF008968000": ("verified_playable", "verified_playable", "verified_playable", "profile_unverified"),
                "0400E95004038001": ("nxnative_profile", "profile_unverified", "profile_unverified", "profile_unverified"),
                "0100DEADBEEF0000": ("generic_mode", "generic_mode", "generic_mode", "generic_mode"),
            }
            for tid, (m_t, a_t, w_t, i_t) in checks.items():
                out = subprocess.check_output(
                    [cargo, "run", "-q", "--manifest-path", str(ROOT / "windows/Cargo.toml"), "-p", "karto-core-cli", "--", "compat", tid],
                    cwd=ROOT,
                    text=True,
                )
                mat = json.loads(out)
                self.assertEqual(mat["mac"]["tier"], m_t)
                self.assertEqual(mat["android"]["tier"], a_t)
                self.assertEqual(mat["windows"]["tier"], w_t)
                self.assertEqual(mat["ios"]["tier"], i_t)
                if tid == "0100DEADBEEF0000":
                    self.assertFalse(mat["inProfileIndex"])
                    self.assertTrue(mat["windows"]["hasCompatibilityRisk"])
                    self.assertEqual(mat["windows"]["label"], "通用模式")

        # Ensure Windows UI preview fixtures never claim unverified profiles as playable.
        bridge_text = (ROOT / "windows" / "ui" / "bridge.js").read_text(encoding="utf-8")
        self.assertNotIn("droidplay 可玩", bridge_text)
        self.assertIn("Profile 已收录 · 本平台未验证", bridge_text)
        self.assertIn("已实测可玩", bridge_text)
        self.assertIn("nxnative Profile", bridge_text)
        self.assertIn("通用模式", bridge_text)


if __name__ == "__main__":
    unittest.main()
