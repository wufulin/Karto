"""Run inside a disposable, Git-free consumer using only a verified work copy."""
import json
from pathlib import Path
import shutil
import subprocess
import sys
import zipfile


def pack(work: Path, name: str):
    assert not shutil.which("git") and not (work / "engine/.git").exists()
    tid = "0100000000000001"
    out = Path.cwd() / name
    game = out / "game"
    code = game / "code"
    code.mkdir(parents=True)
    (code / "main.patched.bin").write_bytes(b"fixture")
    (game / "game.json").write_text(json.dumps({"title_id": tid, "name": "Fixture"}))
    so = out / f"libdmhost_{tid}.so"
    so.write_bytes(b"\x7fELF" + bytes(4096))
    apk = out / "fixture.apk"
    dex = work / "tools/dex_template/classes.dex"
    subprocess.run([sys.executable, "-B", work / "engine/dm/android/tools/build_apk.py",
                    "--game-app", tid, "--so", so, "--game-dir", game,
                    "--dex-template", dex, "--label", "Fixture",
                    "--keystore", Path.cwd() / "test.p12", "-o", apk], check=True, timeout=60)
    with zipfile.ZipFile(apk) as z:
        assert z.read("classes.dex") == dex.read_bytes()
        assert z.read(f"lib/arm64-v8a/{so.name}") == so.read_bytes()
    assert b"APK Sig Block 42" in apk.read_bytes()

    sys.path.insert(0, str(work / "engine/scripts"))
    import build_windows_x64_from_nsp as win

    exe = out / f"dmhost_x64_{tid}.exe"
    exe.write_bytes(b"MZ fixture")
    bundle = out / "bundle"
    win.pack_output(out_dir=bundle, exe_path=exe, tid=tid, game_name="Fixture",
                    code_dir=code, romfs_path=None, spv_dir=None, font_dir=None,
                    aoc_dir=None, save_dir=out / "save", cache_file=out / "cache/pipeline.cache",
                    portable=True, progress_mode="text", default_lang="zh-Hans")
    assert (bundle / exe.name).read_bytes() == exe.read_bytes()
    assert json.loads((bundle / "karto-win.json").read_bytes())["defaultLang"] == "zh-Hans"


if __name__ == "__main__":
    pack(Path(sys.argv[1]), sys.argv[2])
