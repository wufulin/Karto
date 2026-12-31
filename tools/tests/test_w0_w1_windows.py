"""Cross-platform tests for Karto Phase W0/W1: token codegen parity, Rust stamp-key parity,
offline Windows UI integrity, and W0 RTX 4060 benchmark harness."""
from __future__ import annotations

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ROOT / "tools"))

import engine as ENGINE  # noqa: E402
import w0_benchmark as W0  # noqa: E402


class PhaseW0W1Tests(unittest.TestCase):
    def test_gen_tokens_swift_rust_css_zero_drift(self) -> None:
        res = subprocess.run(
            [sys.executable, "-B", str(ROOT / "tools" / "gen_tokens.py"), "--check"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(res.returncode, 0, msg=res.stderr or res.stdout)
        self.assertTrue((ROOT / "windows" / "ui" / "tokens.css").is_file())
        self.assertTrue((ROOT / "windows" / "crates" / "karto-core" / "src" / "design_tokens.rs").is_file())

    def test_windows_ui_assets_and_offline_integrity(self) -> None:
        ui_dir = ROOT / "windows" / "ui"
        self.assertTrue((ui_dir / "index.html").is_file())
        self.assertTrue((ui_dir / "tokens.css").is_file())
        self.assertTrue((ui_dir / "i18n.js").is_file())
        self.assertTrue((ui_dir / "fold_views.js").is_file())
        self.assertTrue((ui_dir / "assets" / "Manrope-Variable.ttf").is_file())
        self.assertTrue((ui_dir / "assets" / "KartoLogo.png").is_file())
        for brand_art in ("sky-kingdom.webp", "coastal-drift.webp", "lantern-harbor.webp"):
            self.assertTrue((ui_dir / "assets" / brand_art).is_file(), msg=f"Missing {brand_art}")
        for path in ui_dir.rglob("*"):
            if path.is_file() and path.suffix in {".html", ".css", ".js"}:
                text = path.read_text(encoding="utf-8")
                self.assertNotIn("http://", text, msg=f"External URL in {path}")
                self.assertNotIn("https://", text, msg=f"External URL in {path}")

    def test_windows_ui_fold_redesign_and_bilingual_guards(self) -> None:
        import re

        ui_dir = ROOT / "windows" / "ui"
        fold_js = (ui_dir / "fold_views.js").read_text(encoding="utf-8")
        for sym in (
            "computeFoldSpread",
            "renderFoldTopBar",
            "renderFoldHomeView",
            "renderWelcomeView",
            "renderLibraryView",
            "renderFoldArtwork",
        ):
            self.assertIn(sym, fold_js, msg=f"Missing Fold symbol {sym} in fold_views.js")

        # Round 1 walkthrough regression guards:
        styles = (ui_dir / "styles.css").read_text(encoding="utf-8")
        self.assertIn("flex-wrap: nowrap;", styles)
        self.assertIn("right: 0;", styles)
        self.assertIn("width: max(100%, 68vw);", styles)

        # Zero unlocalized CJK literals outside bi(...) and comments in UI renderers
        cjk_re = re.compile(r"[\u4e00-\u9fff]")
        bi_call_re = re.compile(
            r"""\bbi\(\s*(["'`])(?:\\.|(?!\1).)*\1\s*,\s*(["'`])(?:\\.|(?!\2).)*\2\s*,?\s*\)""",
            flags=re.S,
        )
        for fname in ("index.html", "app.js", "fold_views.js", "views.js", "save_center_view.js"):
            src = (ui_dir / fname).read_text(encoding="utf-8")
            # Strip comments, bi("zh", "en") calls, and the language picker's own autonym
            cleaned = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
            cleaned = re.sub(r"//.*", "", cleaned)
            cleaned = bi_call_re.sub("", cleaned)
            cleaned = cleaned.replace('{ id: "zh-Hans", label: "简体中文", meta: "" }', "")
            leaks = []
            for idx, line in enumerate(cleaned.splitlines(), start=1):
                if cjk_re.search(line):
                    leaks.append(f"{fname}:{idx}: {line.strip()}")
            self.assertEqual(leaks, [], msg=f"Unlocalized CJK string(s) found:\n" + "\n".join(leaks))

    def test_windows_ui_live_tauri_ipc_contracts_and_isolation(self) -> None:
        if not shutil.which("node"):
            self.skipTest("node not installed on runner")
        app_js_url = (ROOT / "windows" / "ui" / "app.js").resolve().as_uri()
        script = f"""
const events = {{}}, elements = {{}}, calls = [], favoriteWrites = [], exportRecords = [], startCalls = [];
let buildListener = null;
let catalog = [
  {{
    titleID: "0100000000000000",
    title: "测试游戏甲",
    englishTitle: "Test Game Alpha",
    sourcePaths: ["D:/Games/alpha.nsp"],
    switchGeneration: "switch1",
    hasBase: true,
    exportedPlatforms: [],
    isFavorite: false,
    warnings: [],
  }},
  {{
    titleID: "0100000000000001",
    title: "测试游戏乙",
    englishTitle: "Test Game Beta",
    sourcePaths: ["D:/Games/beta_upd.nsp"],
    switchGeneration: "switch1",
    hasBase: false,
    hasUpdate: true,
    exportedPlatforms: [],
    isFavorite: false,
    warnings: [{{ kind: "updateOnlyWithoutBase", message: "只检测到更新包，缺少游戏本体（请一并拖入本体文件）" }}],
  }},
];
const snap = () => ({{
  preferences: {{ uiLanguage: "zh-Hans", automaticArtworkMatching: false }},
  catalog: structuredClone(catalog),
  keystoreStatus: {{ canProceedWithAndroidExport: true }},
  prodKeys: {{ isValid: true, summary: "ok" }},
  host: {{ isSupportedWindowsX64: true }},
  compatibilitySummary: {{ totalProfiles: 550, switch1Profiles: 511, switch2Profiles: 39 }},
}});
globalThis.window = {{
  location: {{ search: "" }},
  addEventListener() {{}},
  __TAURI__: {{
    event: {{ listen: (name, fn) => {{ if (name === "karto://build-event") buildListener = fn; }} }},
    core: {{
      invoke: async (cmd, arg) => {{
        calls.push({{ cmd, arg }});
        switch (cmd) {{
          case "get_app_snapshot": return snap();
          case "desktop_update":
            if (Object.keys(arg).some(k => !["action","id"].includes(k))) throw new Error("Unexpected update input");
            return {{current:"0.9.0",autoCheck:true,notices:[],target:arg.action==="check" ?
              {{version:"1.0.0",kind:"msi",id:"confirmed",system:"unsigned",size:10,notes:{{en:["<b>Notes</b>"]}}}} : null}};
          case "set_ui_language": return snap();
          case "set_game_favorite":
            favoriteWrites.push(arg);
            catalog = catalog.map((g) => g.titleID === arg.titleId ? {{ ...g, isFavorite: arg.isFavorite }} : g);
            return structuredClone(catalog);
          case "probe_adb_devices": return {{ kind: "noDevice", pillText: "No Device" }};
          case "resolve_library_artwork": return {{}};
          case "available_engines_for_game": return [{{ id: "droidplayX64", shortName: "karto-engine x64", availability: "readyForW2", sharesSaveWithAndroid: true }}];
          case "probe_host_and_toolchains": return {{ components: [] }};
          case "start_export_session":
            startCalls.push(arg);
            if (startCalls.length > 1) throw new Error("already running");
            return [];
          case "record_export_completion":
            exportRecords.push(arg);
            catalog = catalog.map((g) => g.titleID === arg.titleId ? {{ ...g, exportedPlatforms: [...g.exportedPlatforms, arg.platform] }} : g);
            return structuredClone(catalog);
          default:
            throw new Error("unexpected invoke: " + cmd);
        }}
      }},
    }},
  }},
}};
Object.defineProperty(globalThis, "navigator", {{ value: {{ language: "zh-CN", languages: ["zh-CN"] }}, configurable: true }});
globalThis.requestAnimationFrame = () => {{}};
globalThis.document = {{
  documentElement: {{}},
  body: {{ classList: {{ add() {{}}, remove() {{}} }} }},
  querySelector: () => null,
  addEventListener: (k, fn) => {{ events[k] = fn; }},
  getElementById: (id) => (elements[id] ??= {{
    id,
    innerHTML: "",
    contains() {{ return false; }},
    textContent: "",
    style: {{}},
    setAttribute() {{}},
    focus() {{}},
    classList: {{ add() {{}}, remove() {{}}, toggle() {{}} }},
    addEventListener() {{}},
  }}),
}};
const flush = () => new Promise((r) => setTimeout(r, 20));
const click = async (action, data = {{}}) => {{
  await events.click({{ target: {{ closest: (sel) => sel === "[data-action]" ? {{ dataset: {{ action, ...data }} }} : null }} }});
  await flush();
}};

await import({json.dumps(app_js_url)});
await flush();

// 1. Startup must NOT write preferences via set_ui_language
const startupLangCalls = calls.filter((c) => c.cmd === "set_ui_language");
if (startupLangCalls.length !== 0) throw new Error("Startup called set_ui_language: " + JSON.stringify(startupLangCalls));

// 2. Favorite toggle persists via set_game_favorite IPC
await click("toggle-favorite");
if (favoriteWrites.length !== 1 || favoriteWrites[0].titleId !== "0100000000000000" || favoriteWrites[0].isFavorite !== true) {{
  throw new Error("Favorite toggle did not persist: " + JSON.stringify(favoriteWrites));
}}

// 3. Start export for Game A
await click("open-export");
await click("toggle-platform", {{ platform: "android" }});
await click("run-preflight");
await click("confirm-preflight");
if (startCalls.length !== 1 || !startCalls[0].sessionId || startCalls[0].request.titleId !== "0100000000000000") {{
  throw new Error("Expected bound sessionId for Game A: " + JSON.stringify(startCalls));
}}
const activeSessionId = startCalls[0].sessionId;

// 4. Ctrl+F and library navigation must be blocked while export is running
events.keydown({{ ctrlKey: true, key: "f", preventDefault() {{}} }});
await flush();
await click("open-library");
await click("select-game", {{ tid: "0100000000000001" }});
if (!elements.stage.innerHTML.includes("progress-hero")) {{
  throw new Error("Navigation escaped progress view while export was running");
}}

// 5. Switch to English mid-export -> live progress view must re-localize with zero CJK leaks
await click("set-language", {{ lang: "en" }});
const setLangCall = calls.find((c) => c.cmd === "set_ui_language");
if (!setLangCall || setLangCall.arg.persist !== true) {{
  throw new Error("Explicit language switch must call set_ui_language with persist=true");
}}
const stageEn = elements.stage.innerHTML;
if (!stageEn.includes("Building Test Game Alpha (Windows 11 x64)") || !stageEn.includes("Inspect game files")) {{
  throw new Error("Live progress did not re-localize to English: " + stageEn.slice(0, 400));
}}
if (/[\\u4e00-\\u9fff]/.test(stageEn)) {{
  throw new Error("CJK leaked in live progress view after switching to EN");
}}

// 6. Spoofed completion with wrong sessionId/titleId must be ignored; genuine completion records under Game A only
await buildListener({{ payload: {{ event: "completed", sessionId: "wrong-session", titleId: "0100000000000001", platform: "windowsX64", outputDir: "evil" }} }});
await flush();
if (exportRecords.length !== 0) throw new Error("Spoofed session completion was not ignored");

await buildListener({{ payload: {{ event: "completed", sessionId: activeSessionId, titleId: "0100000000000000", platform: "windowsX64", outputDir: "A-output" }} }});
await flush();
if (exportRecords.length !== 1 || exportRecords[0].titleId !== "0100000000000000" || exportRecords[0].outputDir !== "A-output") {{
  throw new Error("Wrong completion attribution: " + JSON.stringify(exportRecords));
}}

// 7. Navigate to Game B after completion -> stored Chinese warning renders in English
await click("go-home");
await click("select-game", {{ tid: "0100000000000001" }});
const gameBStage = elements.stage.innerHTML;
if (!gameBStage.includes("Update detected without base game")) {{
  throw new Error("Game B warning did not localize to English: " + gameBStage.slice(0, 500));
}}
if (/[\\u4e00-\\u9fff]/.test(gameBStage)) {{
  throw new Error("CJK leaked in Game B Fold view in EN mode");
}}
await click("check-updates");
const card = elements["update-card"];
if (card.hidden || !card.innerHTML.includes("1.0.0") || !card.innerHTML.includes("&lt;b&gt;Notes&lt;/b&gt;") ||
    !card.innerHTML.includes("Download & verify") || card.innerHTML.includes("<b>Notes</b>")) {{
  throw new Error("Update display or escaping failed: " + card.innerHTML);
}}
console.log("LIVE_IPC_OK");
"""
        res = subprocess.run(
            ["node", "--input-type=module", "-e", script],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(res.returncode, 0, msg=res.stderr or res.stdout)
        self.assertIn("LIVE_IPC_OK", res.stdout)

    def test_rust_core_stamp_key_matches_python_engine(self) -> None:
        if not shutil.which("cargo"):
            self.skipTest("cargo not installed on runner")
        res = subprocess.run(
            [
                "cargo",
                "run",
                "--quiet",
                "--manifest-path",
                str(ROOT / "windows" / "Cargo.toml"),
                "-p",
                "karto-core-cli",
                "--",
                "stamp-key",
                str(ROOT),
            ],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(res.returncode, 0, msg=res.stderr)
        self.assertEqual(res.stdout.strip(), ENGINE.stamp_key(ROOT))

    def test_w0_vulkan_parsers(self) -> None:
        vk_sample = """
Devices:
========
GPU0:
        apiVersion         = 1.4.311
        vendorID           = 0x8086
        deviceType         = PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU
        deviceName         = Intel(R) Iris(R) Xe Graphics
        driverInfo         = 101.6790
GPU1:
        apiVersion         = 1.3.278
        vendorID           = 0x10de
        deviceType         = PHYSICAL_DEVICE_TYPE_DISCRETE_GPU
        deviceName         = NVIDIA GeForce RTX 4060 Laptop GPU
        driverInfo         = 555.97
"""
        parsed = W0.parse_vulkaninfo_summary(vk_sample)
        self.assertIsNotNone(parsed)
        assert parsed is not None
        self.assertEqual(parsed["device_name"], "NVIDIA GeForce RTX 4060 Laptop GPU")
        self.assertEqual(parsed["api_version"], "1.3.278")
        self.assertTrue(parsed["meets_vulkan_1_3"])
        self.assertEqual(len(parsed["all_gpus"]), 2)
        self.assertTrue(W0.is_gnu_coreutils_link_path(r"C:\Program Files\Git\usr\bin\link.exe"))
        self.assertFalse(W0.is_gnu_coreutils_link_path(r"D:\BuildTools\VC\Tools\MSVC\14.41\bin\Hostx64\x64\link.exe"))

        exts = W0.parse_vulkan_extensions("VK_EXT_external_memory_host\nVK_EXT_mesh_shader\n")
        self.assertTrue(exts["VK_EXT_external_memory_host"])
        self.assertTrue(exts["VK_EXT_mesh_shader"])
        self.assertFalse(exts["VK_KHR_dynamic_rendering"])

    def test_w0_record_and_honest_report_rendering(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            d = Path(td)
            rec_file = d / "totk.json"
            rc = W0.main([
                "record",
                "--engine", "totk-pc-recomp",
                "--title-id", "0100F2C0115B6000",
                "--game-name", "Tears of the Kingdom",
                "--game-version", "1.2.1",
                "--build-seconds", "412.5",
                "--fps-p50", "60.0",
                "--fps-min", "54.2",
                "--status", "playable",
                "--save-layout", "exports\\windows\\TotK\\profile",
                "--out", str(rec_file),
            ])
            self.assertEqual(rc, 0)
            payload = json.loads(rec_file.read_text(encoding="utf-8"))
            self.assertIsNone(payload["peak_disk_gib"])

            md_file = d / "report.md"
            rc2 = W0.main(["render-report", "--in", str(d), "--out", str(md_file)])
            self.assertEqual(rc2, 0)
            md = md_file.read_text(encoding="utf-8")
            self.assertIn("totk-pc-recomp", md)
            self.assertIn("412.5 s", md)
            self.assertIn("60.0 / 54.2 fps", md)
            # Unmeasured fields must remain explicitly "未测", never fabricated
            self.assertIn("未测", md)

    def test_windows_shared_font_prefers_cjk_and_sets_default_dm_lang(self) -> None:
        win_script = ROOT / "engine" / "scripts" / "build_windows_x64_from_nsp.py"
        and_script = ROOT / "engine" / "scripts" / "build_android_from_nsp.py"
        if not win_script.is_file() or not and_script.is_file():
            self.skipTest("engine/ not synced")

        import importlib.util

        spec = importlib.util.spec_from_file_location("build_windows_x64_from_nsp", win_script)
        assert spec and spec.loader
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)

        cands = list(mod.STANDARD_FONT_CANDIDATES)
        self.assertLess(cands.index(r"C:\Windows\Fonts\msyh.ttc"), cands.index(r"C:\Windows\Fonts\arial.ttf"))
        self.assertLess(cands.index(r"C:\Windows\Fonts\Deng.ttf"), cands.index(r"C:\Windows\Fonts\arial.ttf"))
        self.assertLess(cands.index(r"C:\Windows\Fonts\simhei.ttf"), cands.index(r"C:\Windows\Fonts\arial.ttf"))

        and_src = and_script.read_text(encoding="utf-8")
        self.assertLess(and_src.index(r"C:\Windows\Fonts\msyh.ttc"), and_src.index(r"C:\Windows\Fonts\arial.ttf"))
        self.assertIn("_extract_ttc_face0", and_src)

        self.assertEqual(mod.map_locale_to_dm_lang("zh_CN.UTF-8"), "zh-Hans")
        self.assertEqual(mod.map_locale_to_dm_lang("zh-Hans-CN"), "zh-Hans")
        self.assertEqual(mod.map_locale_to_dm_lang("zh_TW.UTF-8"), "zh-Hant")
        self.assertEqual(mod.map_locale_to_dm_lang("ja_JP.UTF-8"), "ja")
        self.assertEqual(mod.map_locale_to_dm_lang("ko_KR.UTF-8"), "ko")
        self.assertEqual(mod.map_locale_to_dm_lang("C"), "en-US")

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            exe = root / "dmhost_x64_0100ABF008968000.exe"
            exe.write_bytes(b"MZ")
            code = root / "code_in"
            code.mkdir()
            (code / "main.patched.bin").write_bytes(b"\x00")
            out_dir = root / "bundle"
            mod.pack_output(
                out_dir=out_dir,
                exe_path=exe,
                tid="0100ABF008968000",
                game_name="Pokémon Sword",
                code_dir=code,
                romfs_path=None,
                spv_dir=None,
                font_dir=None,
                aoc_dir=None,
                save_dir=root / "save",
                cache_file=root / "cache" / "pipeline.cache",
                portable=True,
                progress_mode="text",
                default_lang="zh-Hans",
            )
            bat = (out_dir / "Launch.bat").read_text(encoding="utf-8")
            self.assertIn('if not defined DM_LANG set "DM_LANG=zh-Hans"', bat)
            manifest = json.loads((out_dir / "karto-win.json").read_text(encoding="utf-8"))
            self.assertEqual(manifest["defaultLang"], "zh-Hans")

    def test_catalog_json_rust_roundtrip_preserves_canonical_macos_keys(self) -> None:
        if not shutil.which("cargo"):
            self.skipTest("cargo not installed on runner")
        sample = [
            {
                "titleID": "0100F2C0115B6000",
                "title": "塞尔达传说 王国之泪",
                "englishTitle": "The Legend of Zelda: Tears of the Kingdom",
                "switchGeneration": "switch1",
                "sourcePaths": ["/Games/TotK.nsp"],
                "requiresProdKeys": True,
                "hasBase": True,
                "hasUpdate": True,
                "dlcCount": 1,
                "totalSizeBytes": 17600000000,
                "containsCompressedContainer": False,
                "warnings": [],
                "exportedPlatforms": ["macOS", "iOS"],
                "macAppPath": "/Exports/mac/TotK.app",
                "iosFrameworkPath": "/Karto/ios-shell/frameworks/DmGame0100F2C0115B6000.framework",
                "androidCompat": {"tier": "playable", "label": "droidplay 可玩"},
                "addedAt": "2026-12-07T08:30:00Z",
                "isFavorite": True,
                "coverID": "11111111-2222-3333-4444-555555555555",
                "coverFocus": 0.35,
                "coverContain": True,
                "prefersLocalCover": True,
                "coverSelectionMode": "pinnedOnline",
                "pinnedCoverSource": {
                    "source": "nintendoStore",
                    "region": "JP",
                    "nsuID": "70010000063714",
                    "label": "日版官方",
                },
                "appIconID": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
                "applicationID": "0100F2C0115B6000",
                "programID": "0100F2C0115B6001",
                "artworkTitleID": "0400F2C0115B6001",
                "programIndex": 1,
                "identityConfidence": "conflicting",
            }
        ]
        with tempfile.TemporaryDirectory() as td:
            cat = Path(td) / "catalog.json"
            cat.write_text(json.dumps(sample, ensure_ascii=False, indent=2), encoding="utf-8")
            win_exe = r"C:\Users\Demo\AppData\Local\Karto\exports\windows\TotK\totk.exe"
            res = subprocess.run(
                [
                    "cargo",
                    "run",
                    "--quiet",
                    "--manifest-path",
                    str(ROOT / "windows" / "Cargo.toml"),
                    "-p",
                    "karto-core-cli",
                    "--",
                    "catalog-roundtrip",
                    str(cat),
                    "--set-windows-exe",
                    "0100F2C0115B6000",
                    win_exe,
                ],
                cwd=ROOT,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(res.returncode, 0, msg=res.stderr)
            rt = json.loads(cat.read_text(encoding="utf-8"))
            self.assertEqual(len(rt), 1)
            entry = rt[0]
            self.assertEqual(entry["titleID"], "0100F2C0115B6000")
            self.assertNotIn("titleId", entry)
            self.assertEqual(entry["coverID"], "11111111-2222-3333-4444-555555555555")
            self.assertEqual(entry["appIconID"], "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")
            self.assertEqual(entry["coverSelectionMode"], "pinnedOnline")
            self.assertEqual(entry["pinnedCoverSource"]["nsuID"], "70010000063714")
            self.assertEqual(entry["iosFrameworkPath"], sample[0]["iosFrameworkPath"])
            self.assertEqual(entry["windowsExePath"], win_exe)
            self.assertIn("windowsX64", entry["exportedPlatforms"])
            self.assertIn("macOS", entry["exportedPlatforms"])
            self.assertIn("iOS", entry["exportedPlatforms"])


if __name__ == "__main__":
    unittest.main()
