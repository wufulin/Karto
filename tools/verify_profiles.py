#!/usr/bin/env python3
"""Verify all engine game profiles (dm/games/*/game.tsv) across apple, android, and x64 targets.

Implements Gate GE0b's profile verification requirement (docs/08-karto-engine-spec.md):
  - Loads dm/games/game.py from the specified engine checkout.
  - Verifies every dm/games/<TID>/game.tsv parses cleanly and generates a valid
    game_profile.h under DM_TARGET=apple, DM_TARGET=android, and DM_TARGET=x64.
  - Syntax-checks every dm/games/<TID>/patches.py.
  - Optionally checks dm/tools/nso_asm.py + patch_nso.py multi-target readiness
    and dm/windows_x64/tools/gen_x64_adapters.py generation.
"""
from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_TARGETS = ("apple", "android", "x64")
TID_RE = re.compile(r"^[0-9A-Fa-f]{16}$")
PAGE_4K = 0x1000
PAGE_16K = 0x4000
ANDROID_VA_39BIT = 1 << 39  # 512 GiB Linux/Android 39-bit user VA space
ANDROID_VA_HEADROOM = 16 << 30  # 16 GiB contiguous VA headroom beside stepped tiers
SWITCH2_ALIAS_NATIVE = 128 << 30
SWITCH_STACK_NATIVE = 2 << 30
FRONT_GUARD = 0x10000000  # 256 MiB
ANDROID_MIN_ALIGN = 0x2000000  # 32 MiB
STDALLOC_LATER = 0x10000000  # 256 MiB
SDK_NODE_AREA = 0x3E00000  # 62 MiB
MONOLITH_ORIG = 0xF00000000  # 60 GiB
MONOLITH_FIRST_ARENA = 0x100020000  # 4 GiB + 128 KiB
ANDROID_SW2_TIERS = (128 << 30, 64 << 30, 34 << 30, 16 << 30)

_DEFINE_RE = re.compile(
    r"^#define\s+(DM_GAME_[A-Z0-9_]+)\s+(?:UINT64_C\()?((?:0x[0-9a-fA-F]+)|(?:-?\d+))",
    re.MULTILINE,
)


def parse_header_int_macros(text: str) -> dict[str, int]:
    out: dict[str, int] = {}
    for name, raw in _DEFINE_RE.findall(text):
        try:
            out[name] = int(raw, 0)
        except ValueError:
            continue
    return out


def verify_switch2_android_va(
    tid: str,
    android_header: str,
    profile_dir: Path,
) -> tuple[dict, list[str]]:
    """Validate Switch 2 memory boundaries, 39-bit Android VA budget, and Monolith 60 GB sizing."""
    errs: list[str] = []
    macros = parse_header_int_macros(android_header)
    reserve = macros.get("DM_GAME_MEM_RESERVE", 0)
    alias = macros.get("DM_GAME_MEM_ALIAS", 0)
    stack = macros.get("DM_GAME_MEM_STACK", 0)
    alias_align = macros.get("DM_GAME_MEM_ALIAS_ALIGN", 0)
    app_pool = macros.get("DM_GAME_APP_POOL", 0)
    sys_resource = macros.get("DM_GAME_SYS_RESOURCE", 0)

    # Match hle_svc.c:mem_init_once() native boundary assertions for both 4K and 16K pages.
    if reserve < FRONT_GUARD or alias > reserve - FRONT_GUARD or stack > reserve - FRONT_GUARD - alias:
        errs.append(f"{tid}[sw2-va]: invalid native boundaries reserve={reserve:#x} alias={alias:#x} stack={stack:#x}")
    if (reserve | alias | stack) & (PAGE_16K - 1):
        errs.append(f"{tid}[sw2-va]: boundaries not 16 KiB aligned reserve={reserve:#x} alias={alias:#x} stack={stack:#x}")
    if alias_align and ((alias_align & (alias_align - 1)) or (alias_align & (PAGE_16K - 1))):
        errs.append(f"{tid}[sw2-va]: invalid mem_alias_align={alias_align:#x}")
    if app_pool <= 0:
        errs.append(f"{tid}[sw2-va]: missing or zero DM_GAME_APP_POOL")

    base_heap = max(0, reserve - alias - stack - FRONT_GUARD)
    pool_aligned = (app_pool + 0x1FFFFF) & ~0x1FFFFF
    android_heap = max(base_heap, pool_aligned)
    android_align = max(alias_align, ANDROID_MIN_ALIGN)
    android_pad = android_align - PAGE_4K
    stack_offset = FRONT_GUARD + android_heap

    native_block = stack_offset + SWITCH_STACK_NATIVE + SWITCH2_ALIAS_NATIVE + android_pad
    floor_block = stack_offset + SWITCH_STACK_NATIVE + alias + android_pad
    if native_block + ANDROID_VA_HEADROOM >= ANDROID_VA_39BIT:
        errs.append(
            f"{tid}[sw2-va]: native Switch 2 block + headroom ({native_block / (1<<30):.2f} GiB) exceeds 39-bit VA (512 GiB)"
        )
    if floor_block >= ANDROID_VA_39BIT:
        errs.append(f"{tid}[sw2-va]: profile floor block ({floor_block / (1<<30):.2f} GiB) exceeds 39-bit VA")

    # Detect Monolith 60 GB profiles from game.tsv / README / patches.py metadata.
    # (XC2 SW2 uses 2 containers and mem_alias=34 GiB; XC3/XCX/XCDE SW2 use 1 container.)
    tsv_text = (profile_dir / "game.tsv").read_text(encoding="utf-8", errors="replace")
    readme_text = (profile_dir / "README.md").read_text(encoding="utf-8", errors="replace") if (profile_dir / "README.md").is_file() else ""
    combined = tsv_text + "\n" + readme_text
    is_monolith = ("OBS_MONOLITH_REGION" in combined) or ("monolith_region" in combined) or ("60 GB address region" in combined)
    monolith_containers = 0
    monolith_tiers: dict[str, list[int]] = {}
    if is_monolith:
        monolith_containers = 2 if ("two Monolith containers" in combined or "60 GB x 2" in combined) else 1
        for tier in (*ANDROID_SW2_TIERS, alias):
            if tier < alias:
                continue
            tier_key = f"{tier / (1<<30):.2f}GiB"
            if tier_key in monolith_tiers:
                continue
            # Simulate monolith_region() sequential container allocation with SDK region tracking.
            reach = SDK_NODE_AREA
            caps: list[int] = []
            for idx in range(monolith_containers):
                remaining = monolith_containers - idx
                room = ((tier - reach - STDALLOC_LATER) & ~0x1FFFFFF) if tier > reach + STDALLOC_LATER else 0
                if room >= MONOLITH_ORIG * remaining:
                    cap = MONOLITH_ORIG
                else:
                    cap = min(MONOLITH_ORIG, (room // remaining) & ~0x1FFFFFF)
                caps.append(cap)
                reach += cap
                # Tiers >= 16 GiB (single) or >= 34 GiB (dual) must beat first arena + 256 MiB and 9 GiB app pool.
                if tier >= (34 << 30 if monolith_containers == 2 else 16 << 30):
                    if cap <= MONOLITH_FIRST_ARENA + (256 << 20):
                        errs.append(f"{tid}[sw2-monolith@{tier_key}]: container {idx+1}/{monolith_containers} cap {cap:#x} <= 4.25 GiB")
                    if cap <= app_pool:
                        errs.append(f"{tid}[sw2-monolith@{tier_key}]: container {idx+1}/{monolith_containers} cap {cap:#x} <= app_pool {app_pool:#x}")
            monolith_tiers[tier_key] = caps

    info = {
        "titleId": tid,
        "memReserve": reserve,
        "memAlias": alias,
        "memStack": stack,
        "memAliasAlign": alias_align,
        "appPool": app_pool,
        "sysResource": sys_resource,
        "androidHeapCap": android_heap,
        "androidNativeBlockGiB": round(native_block / (1 << 30), 2),
        "androidFloorBlockGiB": round(floor_block / (1 << 30), 2),
        "isMonolith60GB": is_monolith,
        "monolithContainers": monolith_containers,
        "monolithTiers": monolith_tiers,
    }
    return info, errs


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load module {path}")
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


def check_header_text(tid: str, target: str, text: str) -> list[str]:
    errs: list[str] = []
    if "#pragma once" not in text:
        errs.append(f"{tid}[{target}]: missing #pragma once")
    for macro in ("DM_GAME_ID", "DM_GAME_NAME", "DM_GAME_PROGRAM_ID", "DM_GAME_MODULES"):
        if macro not in text:
            errs.append(f"{tid}[{target}]: missing {macro}")
    return errs


def verify_profiles(
    engine_dir: Path,
    targets: tuple[str, ...] = DEFAULT_TARGETS,
    *,
    check_rewriter: bool = True,
    check_x64_adapters: bool = True,
    check_switch2_va: bool = True,
) -> dict:
    games_dir = engine_dir / "dm" / "games"
    game_py = games_dir / "game.py"
    if not game_py.is_file():
        raise FileNotFoundError(f"missing {game_py}")

    prev_sys_path = list(sys.path)
    prev_env = {
        k: os.environ.get(k)
        for k in ("DM_GAMES_DIR", "DM_GAMES_FIRST", "DM_TARGET", "DM_GAME")
    }
    errors: list[str] = []
    summary: dict = {
        "engineDir": str(engine_dir),
        "targets": list(targets),
        "totalProfiles": 0,
        "switch1Profiles": 0,
        "switch2Profiles": 0,
        "otherProfiles": 0,
        "multiProgramProfiles": 0,
        "patchesPyCount": 0,
        "perTargetPassed": {t: 0 for t in targets},
        "perTargetFailed": {t: 0 for t in targets},
        "rewriterTargetsOk": {},
        "x64AdaptersOk": None,
        "switch2VaChecked": 0,
        "switch2MonolithProfiles": [],
        "switch2ProfilesDetail": [],
        "errors": errors,
    }

    try:
        os.environ.pop("DM_GAMES_DIR", None)
        os.environ.pop("DM_GAMES_FIRST", None)
        sys.path.insert(0, str(games_dir))
        game_mod = load_module(game_py, "_karto_verify_game")

        profile_dirs = sorted(
            d for d in games_dir.iterdir()
            if d.is_dir() and (d / "game.tsv").is_file()
        )
        summary["totalProfiles"] = len(profile_dirs)

        for d in profile_dirs:
            tid = d.name
            if not TID_RE.fullmatch(tid):
                errors.append(f"{tid}: profile directory name is not 16 hex digits")
            if tid.upper().startswith("0400"):
                summary["switch2Profiles"] += 1
            elif tid.upper().startswith("0100"):
                summary["switch1Profiles"] += 1
            else:
                summary["otherProfiles"] += 1

            patches_py = d / "patches.py"
            if patches_py.is_file():
                summary["patchesPyCount"] += 1
                try:
                    src = patches_py.read_text(encoding="utf-8")
                    compile(src, str(patches_py), "exec")
                except Exception as exc:
                    errors.append(f"{tid}: patches.py syntax error: {exc}")

            try:
                g = game_mod.Game(d)
                if g.get("programs", ""):
                    summary["multiProgramProfiles"] += 1
            except BaseException as exc:
                errors.append(f"{tid}: failed to parse game.tsv: {exc}")
                for t in targets:
                    summary["perTargetFailed"][t] += 1
                continue

            for t in targets:
                os.environ["DM_TARGET"] = t
                try:
                    hdr = game_mod.header(g)
                    hdr_errs = check_header_text(tid, t, hdr)
                    if hdr_errs:
                        errors.extend(hdr_errs)
                        summary["perTargetFailed"][t] += 1
                    else:
                        summary["perTargetPassed"][t] += 1
                    if check_switch2_va and t == "android" and tid.upper().startswith("0400"):
                        sw2_info, sw2_errs = verify_switch2_android_va(tid, hdr, d)
                        summary["switch2VaChecked"] += 1
                        summary["switch2ProfilesDetail"].append(sw2_info)
                        if sw2_info["isMonolith60GB"]:
                            summary["switch2MonolithProfiles"].append(tid)
                        errors.extend(sw2_errs)
                except BaseException as exc:
                    errors.append(f"{tid}[{t}]: header generation failed: {exc}")
                    summary["perTargetFailed"][t] += 1

        if check_rewriter:
            tools_dir = engine_dir / "dm" / "tools"
            patch_nso = tools_dir / "patch_nso.py"
            nso_asm = tools_dir / "nso_asm.py"
            try:
                patch_src = patch_nso.read_text(encoding="utf-8")
                compile(patch_src, str(patch_nso), "exec")
                has_x64 = "nso_asm.TARGET == 'x64'" in patch_src or 'nso_asm.TARGET == "x64"' in patch_src
                has_non_apple = "nso_asm.TARGET != 'apple'" in patch_src or 'nso_asm.TARGET != "apple"' in patch_src
                if not has_x64:
                    errors.append("rewriter: patch_nso.py lost DM_TARGET=x64 handling")
                if not has_non_apple:
                    errors.append("rewriter: patch_nso.py lost non-apple TARGET tag handling")
            except Exception as exc:
                errors.append(f"rewriter: patch_nso.py compile error: {exc}")
                has_x64 = False
                has_non_apple = False

            for t in targets:
                expected_mrs = 0xAA1203E0 if t == "android" else 0xD53BD060
                probe = (
                    "import os, sys\n"
                    f"os.environ['DM_TARGET'] = {t!r}\n"
                    f"sys.path.insert(0, {str(tools_dir)!r})\n"
                    "import nso_asm\n"
                    f"assert nso_asm.TARGET == {t!r}, f'unexpected nso_asm target: {{nso_asm.TARGET!r}}'\n"
                    f"assert nso_asm.MRS_TPIDRRO(0) == {expected_mrs:#x}, f'unexpected MRS_TPIDRRO: {{nso_asm.MRS_TPIDRRO(0):#x}}'\n"
                )
                res = subprocess.run(
                    [sys.executable, "-B", "-c", probe],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                ok = res.returncode == 0 and has_x64 and has_non_apple
                summary["rewriterTargetsOk"][t] = ok
                if res.returncode != 0:
                    msg = (res.stderr or res.stdout).strip().splitlines()
                    tail = msg[-1] if msg else f"exit {res.returncode}"
                    errors.append(f"rewriter[{t}]: nso_asm target check failed ({nso_asm.name}): {tail}")

        if check_x64_adapters:
            gen_script = engine_dir / "dm" / "windows_x64" / "tools" / "gen_x64_adapters.py"
            thunks_s = engine_dir / "dm" / "gfx" / "nvn" / "nvn_thunks.S"
            protos_h = engine_dir / "dm" / "gfx" / "nvn" / "nvn_protos.h"
            if gen_script.is_file() and thunks_s.is_file() and protos_h.is_file():
                with tempfile.TemporaryDirectory(prefix="karto-x64-adapt-") as td:
                    out_c = Path(td) / "x64_nvn_adapters.c"
                    res = subprocess.run(
                        [sys.executable, "-B", str(gen_script), str(thunks_s), str(protos_h), str(out_c)],
                        capture_output=True,
                        text=True,
                        check=False,
                    )
                    ok = res.returncode == 0 and out_c.is_file() and out_c.stat().st_size > 1000
                    summary["x64AdaptersOk"] = ok
                    if not ok:
                        errors.append(
                            f"x64_adapters: gen_x64_adapters.py failed: {(res.stderr or res.stdout).strip()}"
                        )
            else:
                summary["x64AdaptersOk"] = False
                errors.append("x64_adapters: missing gen_x64_adapters.py / nvn_thunks.S / nvn_protos.h")
    finally:
        sys.path[:] = prev_sys_path
        sys.modules.pop("_karto_verify_game", None)
        for k, v in prev_env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v

    return summary


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Verify all karto-engine game profiles across targets.")
    parser.add_argument("--engine", type=Path, default=ROOT / "engine", help="Path to karto-engine checkout")
    parser.add_argument(
        "--targets",
        default=",".join(DEFAULT_TARGETS),
        help="Comma-separated DM_TARGET values (default: apple,android,x64)",
    )
    parser.add_argument("--no-rewriter", action="store_true", help="Skip patch_nso/nso_asm target import check")
    parser.add_argument("--no-x64-adapters", action="store_true", help="Skip gen_x64_adapters.py check")
    parser.add_argument("--no-switch2-va", action="store_true", help="Skip Switch 2 39-bit Android VA & Monolith check")
    parser.add_argument("--json", dest="json_out", type=Path, help="Optional path to write JSON report")
    args = parser.parse_args(argv)

    targets = tuple(t.strip() for t in args.targets.split(",") if t.strip())
    summary = verify_profiles(
        args.engine.resolve(),
        targets=targets,
        check_rewriter=not args.no_rewriter,
        check_x64_adapters=not args.no_x64_adapters,
        check_switch2_va=not args.no_switch2_va,
    )

    if args.json_out:
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(json.dumps(summary, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    print(
        f"verify_profiles: {summary['totalProfiles']} profiles "
        f"(Switch1={summary['switch1Profiles']}, Switch2={summary['switch2Profiles']}, "
        f"multi={summary['multiProgramProfiles']}, patches.py={summary['patchesPyCount']})"
    )
    for t in targets:
        print(
            f"  target={t:<8} header ok={summary['perTargetPassed'][t]} "
            f"failed={summary['perTargetFailed'][t]} "
            f"rewriter={summary['rewriterTargetsOk'].get(t, 'skip')}"
        )
    if summary["x64AdaptersOk"] is not None:
        print(f"  x64 adapters: {'PASS' if summary['x64AdaptersOk'] else 'FAIL'}")
    if summary["switch2VaChecked"]:
        print(
            f"  Switch 2 Android 39-bit VA & Monolith check: "
            f"{summary['switch2VaChecked']}/{summary['switch2Profiles']} checked "
            f"(Monolith 60 GB profiles={len(summary['switch2MonolithProfiles'])})"
        )

    if summary["errors"]:
        print(f"\nFAIL: {len(summary['errors'])} error(s):", file=sys.stderr)
        for err in summary["errors"][:50]:
            print(f"  - {err}", file=sys.stderr)
        if len(summary["errors"]) > 50:
            print(f"  ... ({len(summary['errors']) - 50} more)", file=sys.stderr)
        return 1

    print("OK: all profiles and target checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
