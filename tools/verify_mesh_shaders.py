#!/usr/bin/env python3
"""Offline spirv-val verification for gfx_vk_mesh, gfx_vk_meshemu, and built-in Vulkan shaders.

Implements Gate GE4 (docs/08-karto-engine-spec.md §3 Phase E4):
  1. Compiles and validates 100% of built-in GLSL shaders in engine/dm/android/shaders/
     and validates every precompiled *_*.inc SPIR-V word array binary.
  2. Exercises gfx_vk_mesh (spv_mesh.py TaskEXT/MeshEXT wrapper + C spv_perprim / spv_drop_inputs)
     across SPIR-V 1.3/1.4, primitive modes, per-primitive outputs, gl depth variants, existing
     built-ins, BufferBlock SSBO conversion, and sblen (c27) UBO bindings.
  3. Exercises gfx_vk_meshemu (spv_meshemu.py compute emulation direct/non-direct/pack=1/pack=2
     + pass-through vertex shader) across SPIR-V 1.3 & 1.4.
  4. Compiles runtime C SPIR-V rewriters (spv_tgspill.h, spv_wg32.h, spv_bind.h, spv_readonly.h,
     spv_vsinit.h, spv_wide.h, spv_limits.h) and validates rewritten mesh/meshemu outputs with spirv-val.
  5. Audits Phase E2 pipeline compatibility markers in gfx_vk_mesh.inc & gfx_vk_meshemu.inc
     (dynamic_rendering, push_descriptor, EDS, GPL mesh exclusion, sblen c27).
"""
from __future__ import annotations

import argparse
import ctypes
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def find_tool(name: str) -> str | None:
    found = shutil.which(name)
    if found:
        return found
    for candidate in (
        f"/opt/homebrew/bin/{name}",
        f"/usr/local/bin/{name}",
    ):
        if Path(candidate).is_file():
            return candidate
    return None


def spirv_validate(spv_val: str, data: bytes, target_env: str, label: str, td: Path) -> str | None:
    out_path = td / f"{re.sub(r'[^A-Za-z0-9_.-]+', '_', label)}.spv"
    out_path.write_bytes(data)
    res = subprocess.run(
        [spv_val, "--target-env", target_env, str(out_path)],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        detail = (res.stderr or res.stdout).strip()
        return f"{label} ({target_env}): {detail}"
    return None


def assemble_spv(spv_as: str, asm_text: str, target_env: str, td: Path, name: str) -> bytes:
    src = td / f"{name}.spvasm"
    dst = td / f"{name}.spv"
    src.write_text(asm_text, encoding="utf-8")
    res = subprocess.run(
        [spv_as, "--target-env", target_env, str(src), "-o", str(dst)],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        raise RuntimeError(f"spirv-as failed for {name}: {(res.stderr or res.stdout).strip()}")
    return dst.read_bytes()


def verify_builtin_shaders(
    engine_dir: Path,
    glslang: str | None,
    spv_val: str,
    td: Path,
) -> tuple[list[dict], list[str]]:
    shaders_dir = engine_dir / "dm" / "android" / "shaders"
    results: list[dict] = []
    errors: list[str] = []
    if not shaders_dir.is_dir():
        return results, [f"missing shaders directory: {shaders_dir}"]

    # 1. Precompiled *_*.inc word arrays (clear_vert.inc, clear_frag.inc, meshlaunch_comp.inc, etc.)
    for inc in sorted(shaders_dir.glob("*.inc")):
        text = inc.read_text(encoding="utf-8")
        words = [int(m, 0) for m in re.findall(r"0x[0-9a-fA-F]+", text)]
        if not words or words[0] != 0x07230203:
            errors.append(f"builtin-inc {inc.name}: invalid SPIR-V magic")
            results.append({"name": inc.name, "kind": "builtin-inc", "ok": False})
            continue
        blob = struct.pack(f"<{len(words)}I", *words)
        err = spirv_validate(spv_val, blob, "vulkan1.1", f"inc_{inc.name}", td)
        err13 = spirv_validate(spv_val, blob, "vulkan1.3", f"inc13_{inc.name}", td)
        ok = err is None and err13 is None
        results.append({"name": inc.name, "kind": "builtin-inc", "words": len(words), "ok": ok})
        if err:
            errors.append(err)
        if err13:
            errors.append(err13)

    # 2. GLSL built-in shader sources (.comp, .vert, .frag)
    glsl_files = sorted(
        p for p in shaders_dir.iterdir()
        if p.is_file() and p.suffix in {".comp", ".vert", ".frag"}
    )
    if not glslang:
        errors.append("glslangValidator not found; cannot compile built-in GLSL shaders")
        return results, errors

    for glsl in glsl_files:
        spv_out = td / f"glsl_{glsl.name}.spv"
        res = subprocess.run(
            [glslang, "-V", "--target-env", "vulkan1.1", str(glsl), "-o", str(spv_out)],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode != 0:
            errors.append(f"builtin-glsl {glsl.name}: glslangValidator failed: {(res.stderr or res.stdout).strip()}")
            results.append({"name": glsl.name, "kind": "builtin-glsl", "ok": False})
            continue
        blob = spv_out.read_bytes()
        err11 = spirv_validate(spv_val, blob, "vulkan1.1", f"glsl11_{glsl.name}", td)
        err13 = spirv_validate(spv_val, blob, "vulkan1.3", f"glsl13_{glsl.name}", td)
        ok = err11 is None and err13 is None
        results.append({"name": glsl.name, "kind": "builtin-glsl", "bytes": len(blob), "ok": ok})
        if err11:
            errors.append(err11)
        if err13:
            errors.append(err13)

    return results, errors


def build_c_rewriter_lib(engine_dir: Path, clang: str, td: Path) -> ctypes.CDLL:
    android_dir = engine_dir / "dm" / "android"
    mesh_inc = (android_dir / "gfx_vk_mesh.inc").read_text(encoding="utf-8")
    draw_inc = (android_dir / "gfx_vk_draw.inc").read_text(encoding="utf-8")

    # Extract spv_perprim from gfx_vk_mesh.inc and priv_ptr + spv_drop_inputs from gfx_vk_draw.inc directly
    m_perprim = re.search(
        r"(static uint32_t \*spv_perprim\(.*?\n\}\n)",
        mesh_inc,
        re.DOTALL,
    )
    m_drop = re.search(
        r"(static uint32_t priv_ptr\(.*?static uint32_t \*spv_drop_inputs\(.*?\n\}\n)",
        draw_inc,
        re.DOTALL,
    )
    if not m_perprim or not m_drop:
        raise RuntimeError("failed to extract spv_perprim or spv_drop_inputs from engine sources")

    wrapper_c = td / "e4_spv_rewriters.c"
    wrapper_c.write_text(
        f"""
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include "spv_tgspill.h"
#include "spv_wg32.h"
#include "spv_bind.h"
#include "spv_readonly.h"
#include "spv_vsinit.h"
#include "spv_wide.h"
#include "spv_limits.h"

{m_drop.group(1)}
{m_perprim.group(1)}

size_t wrap_perprim(const uint32_t *w, size_t n, uint32_t prim, uint32_t *out, size_t cap) {{
    size_t on = 0;
    uint32_t *res = spv_perprim(w, n, prim, &on);
    if (!res) return 0;
    if (on > cap) {{ free(res); return 0; }}
    memcpy(out, res, on * 4);
    free(res);
    return on;
}}

size_t wrap_drop_inputs(const uint32_t *w, size_t n, uint32_t miss, uint32_t *out, size_t cap) {{
    size_t on = 0;
    uint32_t *res = spv_drop_inputs(w, n, miss, &on);
    if (!res) return 0;
    if (on > cap) {{ free(res); return 0; }}
    memcpy(out, res, on * 4);
    free(res);
    return on;
}}

size_t wrap_tgspill(const uint32_t *w, size_t n, uint32_t binding, uint32_t *out, size_t cap) {{
    if (n < 5 || !w[3]) return 0;
    uint32_t *sc = calloc(4 * (size_t)w[3], sizeof(uint32_t));
    if (!sc) return 0;
    size_t k = spv_tgspill(w, n, binding, sc, out, cap);
    free(sc);
    return k;
}}

size_t wrap_wg32(const uint32_t *w, size_t n, uint32_t sg_size, uint32_t *out, size_t cap, int *what_out) {{
    if (n < 5 || !w[3]) return 0;
    uint32_t bound = w[3];
    uint8_t *div = malloc(bound);
    size_t sc_words = SPV_WG32_DIV_SC(bound, n);
    if (sc_words < 2 * (size_t)bound) sc_words = 2 * (size_t)bound;
    uint32_t *sc = calloc(sc_words, sizeof(uint32_t));
    if (!div || !sc) {{ free(div); free(sc); return 0; }}
    spv_wg32_div(w, n, div, sc);
    size_t need = 0;
    int what = 0, made = 0, part = 0;
    size_t k = spv_wg32(w, n, sg_size, div, sc, out, cap, &need, &what, &made, &part);
    if (what_out) *what_out = what;
    free(div);
    free(sc);
    return k;
}}

size_t wrap_bind_remap(uint32_t *w, size_t n, const uint32_t *bindings, int nb) {{
    spv_bmap m;
    if (spv_bmap_make(bindings, nb, &m) <= 0) return 0;
    return spv_bind_remap(w, n, &m);
}}

size_t wrap_readonly(const uint32_t *w, size_t n, uint32_t *out, size_t cap, int *wr_out) {{
    if (n < 5 || !w[3]) return 0;
    uint32_t *sc = calloc(2 * (size_t)w[3], sizeof(uint32_t));
    if (!sc) return 0;
    int wr = 0;
    size_t k = spv_readonly(w, n, sc, out, cap, &wr);
    if (wr_out) *wr_out = wr;
    free(sc);
    return k;
}}

size_t wrap_vsinit(const uint32_t *w, size_t n, uint32_t *out, size_t cap) {{
    if (n < 5 || !w[3]) return 0;
    uint8_t *sc = calloc(2 * (size_t)w[3], 1);
    if (!sc) return 0;
    size_t k = spv_vsinit(w, n, sc, out, cap);
    free(sc);
    return k;
}}

size_t wrap_wide(const uint32_t *w, size_t n, uint32_t sg_stages, uint32_t *out, size_t cap, int *what_out) {{
    if (n < 5 || !w[3]) return 0;
    uint32_t *sc = calloc(2 * (size_t)w[3], sizeof(uint32_t));
    if (!sc) return 0;
    size_t need = 0;
    int what = 0;
    size_t k = spv_wide(w, n, sg_stages, sc, out, cap, &need, &what);
    if (what_out) *what_out = what;
    free(sc);
    return k;
}}

size_t wrap_limits(const uint32_t *w, size_t n, uint32_t sg_stages, uint32_t *out, size_t cap, int *what_out) {{
    if (n < 5 || !w[3]) return 0;
    uint32_t *sc = calloc(2 * (size_t)w[3], sizeof(uint32_t));
    if (!sc) return 0;
    size_t need = 0;
    int what = 0;
    size_t k = spv_limits(w, n, sg_stages, sc, out, cap, &need, &what);
    if (what_out) *what_out = what;
    free(sc);
    return k;
}}
""",
        encoding="utf-8",
    )

    ext = ".dylib" if sys.platform == "darwin" else ".so"
    lib_path = td / f"libe4_spv_rewriters{ext}"
    cmd = [
        clang,
        "-shared",
        "-fPIC",
        "-O1",
        "-Wall",
        "-Wno-unused-function",
        f"-I{android_dir}",
        str(wrapper_c),
        "-o",
        str(lib_path),
    ]
    res = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if res.returncode != 0:
        raise RuntimeError(f"clang compile failed:\n{res.stderr}")

    lib = ctypes.CDLL(str(lib_path))
    u32p = ctypes.POINTER(ctypes.c_uint32)
    intp = ctypes.POINTER(ctypes.c_int)
    lib.wrap_perprim.argtypes = [u32p, ctypes.c_size_t, ctypes.c_uint32, u32p, ctypes.c_size_t]
    lib.wrap_perprim.restype = ctypes.c_size_t
    lib.wrap_drop_inputs.argtypes = [u32p, ctypes.c_size_t, ctypes.c_uint32, u32p, ctypes.c_size_t]
    lib.wrap_drop_inputs.restype = ctypes.c_size_t
    lib.wrap_tgspill.argtypes = [u32p, ctypes.c_size_t, ctypes.c_uint32, u32p, ctypes.c_size_t]
    lib.wrap_tgspill.restype = ctypes.c_size_t
    lib.wrap_wg32.argtypes = [u32p, ctypes.c_size_t, ctypes.c_uint32, u32p, ctypes.c_size_t, intp]
    lib.wrap_wg32.restype = ctypes.c_size_t
    lib.wrap_bind_remap.argtypes = [u32p, ctypes.c_size_t, u32p, ctypes.c_int]
    lib.wrap_bind_remap.restype = ctypes.c_size_t
    lib.wrap_readonly.argtypes = [u32p, ctypes.c_size_t, u32p, ctypes.c_size_t, intp]
    lib.wrap_readonly.restype = ctypes.c_size_t
    lib.wrap_vsinit.argtypes = [u32p, ctypes.c_size_t, u32p, ctypes.c_size_t]
    lib.wrap_vsinit.restype = ctypes.c_size_t
    lib.wrap_wide.argtypes = [u32p, ctypes.c_size_t, ctypes.c_uint32, u32p, ctypes.c_size_t, intp]
    lib.wrap_wide.restype = ctypes.c_size_t
    lib.wrap_limits.argtypes = [u32p, ctypes.c_size_t, ctypes.c_uint32, u32p, ctypes.c_size_t, intp]
    lib.wrap_limits.restype = ctypes.c_size_t
    return lib


def bytes_to_u32_buf(data: bytes):
    n = len(data) // 4
    arr = (ctypes.c_uint32 * n).from_buffer_copy(data)
    return arr, n


def u32_buf_to_bytes(arr, count: int) -> bytes:
    return ctypes.string_at(ctypes.addressof(arr), count * 4)


def make_kernel_spvasm(
    words: int,
    prim_word: int,
    out_b: int,
    in_b: int,
    *,
    spirv14: bool = False,
    direct_form: bool = True,
    with_builtins: bool = False,
    far_binding: bool = False,
) -> str:
    """Synthetic NVN2 task/mesh compute kernel exercising stage memory, sblen c27 UBO, SSBO, ballots/shuffles."""
    sb_dec = "Block" if spirv14 else "BufferBlock"
    sb_sc = "StorageBuffer" if spirv14 else "Uniform"
    ssbo_bind = 2101266 if far_binding else 1
    iface_vars = ["%lane"]
    if with_builtins:
        iface_vars.extend(["%lid_in", "%wg_in"])
    if spirv14:
        iface_vars.extend(["%mem", "%ssbo", "%sblen_ubo", "%ltmask"])
    else:
        iface_vars.append("%ltmask")

    bi_decor = (
        "OpDecorate %lid_in BuiltIn LocalInvocationIndex\n"
        "OpDecorate %wg_in BuiltIn WorkgroupId\n"
        if with_builtins else ""
    )
    bi_decls = (
        "%v3u = OpTypeVector %u32 3\n"
        "%pin_v3 = OpTypePointer Input %v3u\n"
        "%lid_in = OpVariable %pin Input\n"
        "%wg_in = OpVariable %pin_v3 Input\n"
        if with_builtins else ""
    )
    bi_use = (
        "%l_bi = OpLoad %u32 %lid_in\n"
        "%w_bi = OpLoad %v3u %wg_in\n"
        "%wx_bi = OpCompositeExtract %u32 %w_bi 0\n"
        "%bi_mix = OpIAdd %u32 %l_bi %wx_bi\n"
        if with_builtins else
        "%bi_mix = OpCopyObject %u32 %c0\n"
    )
    direct_body = (
        """%hdr = OpAccessChain %pwu %mem %c0
%h0 = OpLoad %u32 %hdr
%ad = OpShiftLeftLogical %u32 %id %c2u
%a0 = OpIAdd %u32 %ad %cout0
%w0 = OpShiftRightLogical %u32 %a0 %c2u
%p0 = OpAccessChain %pwu %mem %w0
OpStore %p0 %h0
%a1 = OpIAdd %u32 %ad %cout1
%w1 = OpShiftRightLogical %u32 %a1 %c2u
%p1 = OpAccessChain %pwu %mem %w1
OpStore %p1 %cv
%wi = OpShiftRightLogical %u32 %cin1 %c2u
%pi = OpAccessChain %pwu %mem %wi
%in1 = OpLoad %u32 %pi
%ai = OpIAdd %u32 %ad %cin0
%wj = OpShiftRightLogical %u32 %ai %c2u
%pj = OpAccessChain %pwu %mem %wj
%inj = OpLoad %u32 %pj
%bal = OpGroupNonUniformBallot %v4u %c3 %z
%bx = OpCompositeExtract %u32 %bal 0
%ltm = OpLoad %v4u %ltmask
%ltx = OpCompositeExtract %u32 %ltm 0
%sh = OpGroupNonUniformShuffle %u32 %c3 %inj %c1
%sbl_p = OpAccessChain %puu_cb %sblen_ubo %c0 %c0
%sbl_v = OpLoad %u32 %sbl_p
%sum0 = OpIAdd %u32 %bx %sh
%sum1 = OpIAdd %u32 %sum0 %ltx
%sum2 = OpIAdd %u32 %sum1 %sbl_v
%sum = OpIAdd %u32 %sum2 %bi_mix
%px = OpAccessChain %psb_u %ssbo %c0 %c4
OpStore %px %sum
"""
        if direct_form else
        """%sbl_p = OpAccessChain %puu_cb %sblen_ubo %c0 %c0
%sbl_v = OpLoad %u32 %sbl_p
%sum = OpIAdd %u32 %sbl_v %bi_mix
%px = OpAccessChain %psb_u %ssbo %c0 %c4
OpStore %px %sum
"""
    )

    return f"""OpCapability Shader
OpCapability GroupNonUniform
OpCapability GroupNonUniformBallot
OpCapability GroupNonUniformShuffle
%glsl = OpExtInstImport "GLSL.std.450"
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" {' '.join(iface_vars)}
OpExecutionMode %main LocalSize 32 1 1
OpDecorate %lane BuiltIn SubgroupLocalInvocationId
OpDecorate %ltmask BuiltIn SubgroupLtMask
{bi_decor}OpDecorate %rt ArrayStride 4
OpDecorate %sb {sb_dec}
OpMemberDecorate %sb 0 Offset 0
OpDecorate %ssbo DescriptorSet 0
OpDecorate %ssbo Binding {ssbo_bind}
OpDecorate %uarr ArrayStride 16
OpDecorate %cb Block
OpMemberDecorate %cb 0 Offset 0
OpDecorate %sblen_ubo DescriptorSet 0
OpDecorate %sblen_ubo Binding 27
%void = OpTypeVoid
%fn = OpTypeFunction %void
%u32 = OpTypeInt 32 0
%bool = OpTypeBool
%f32 = OpTypeFloat 32
%v4u = OpTypeVector %u32 4
%pff = OpTypePointer Function %f32
%c2 = OpConstant %f32 2
%c0 = OpConstant %u32 0
%c1 = OpConstant %u32 1
%c2u = OpConstant %u32 2
%c3 = OpConstant %u32 3
%c4 = OpConstant %u32 4
%c16 = OpConstant %u32 16
%cat = OpConstant %u32 {prim_word}
%cv = OpConstant %u32 0x03000000
%nw = OpConstant %u32 {words}
%cout0 = OpConstant %u32 {out_b}
%cout1 = OpConstant %u32 {out_b + 128}
%cin0 = OpConstant %u32 {in_b}
%cin1 = OpConstant %u32 {in_b + 4}
%arr = OpTypeArray %u32 %nw
%parr = OpTypePointer Workgroup %arr
%mem = OpVariable %parr Workgroup
%pwu = OpTypePointer Workgroup %u32
%rt = OpTypeRuntimeArray %u32
%sb = OpTypeStruct %rt
%psb = OpTypePointer {sb_sc} %sb
%ssbo = OpVariable %psb {sb_sc}
%psb_u = OpTypePointer {sb_sc} %u32
%uarr = OpTypeArray %u32 %c16
%cb = OpTypeStruct %uarr
%pcb = OpTypePointer Uniform %cb
%sblen_ubo = OpVariable %pcb Uniform
%puu_cb = OpTypePointer Uniform %u32
%pin = OpTypePointer Input %u32
%pin_v4 = OpTypePointer Input %v4u
%lane = OpVariable %pin Input
%ltmask = OpVariable %pin_v4 Input
{bi_decls}%main = OpFunction %void None %fn
%l0 = OpLabel
%loc = OpVariable %pff Function
%id = OpLoad %u32 %lane
%z = OpIEqual %bool %id %c0
OpSelectionMerge %l2 None
OpBranchConditional %z %l1 %l3
%l3 = OpLabel
OpReturn
%l1 = OpLabel
{bi_use}{direct_body}%p = OpAccessChain %pwu %mem %cat
OpStore %p %cv
%q = OpAccessChain %psb_u %ssbo %c0 %c0
%lv = OpLoad %f32 %loc
%twice = OpFMul %f32 %lv %c2
%tb = OpBitcast %u32 %twice
OpStore %q %tb
OpBranch %l2
%l2 = OpLabel
OpReturn
OpFunctionEnd
"""


FRAG_PERPRIM_SPVASM = """OpCapability Shader
%glsl = OpExtInstImport "GLSL.std.450"
OpMemoryModel Logical GLSL450
OpEntryPoint Fragment %main "main" %in0 %in1 %in2 %out0
OpExecutionMode %main OriginUpperLeft
OpDecorate %in0 Location 0
OpDecorate %in1 Location 1
OpDecorate %in2 Location 2
OpDecorate %out0 Location 0
OpDecorate %rt ArrayStride 4
OpDecorate %sb BufferBlock
OpMemberDecorate %sb 0 Offset 0
OpDecorate %ssbo DescriptorSet 0
OpDecorate %ssbo Binding 2101266
OpDecorate %uarr ArrayStride 16
OpDecorate %cb Block
OpMemberDecorate %cb 0 Offset 0
OpDecorate %sblen_ubo DescriptorSet 0
OpDecorate %sblen_ubo Binding 27
%void = OpTypeVoid
%fn = OpTypeFunction %void
%f32 = OpTypeFloat 32
%u32 = OpTypeInt 32 0
%v4f = OpTypeVector %f32 4
%pin = OpTypePointer Input %v4f
%pout = OpTypePointer Output %v4f
%in0 = OpVariable %pin Input
%in1 = OpVariable %pin Input
%in2 = OpVariable %pin Input
%out0 = OpVariable %pout Output
%c0 = OpConstant %u32 0
%c16 = OpConstant %u32 16
%rt = OpTypeRuntimeArray %u32
%sb = OpTypeStruct %rt
%psb = OpTypePointer Uniform %sb
%ssbo = OpVariable %psb Uniform
%puu = OpTypePointer Uniform %u32
%uarr = OpTypeArray %u32 %c16
%cb = OpTypeStruct %uarr
%pcb = OpTypePointer Uniform %cb
%sblen_ubo = OpVariable %pcb Uniform
%main = OpFunction %void None %fn
%l0 = OpLabel
%v0 = OpLoad %v4f %in0
%v1 = OpLoad %v4f %in1
%v2 = OpLoad %v4f %in2
%s0 = OpFAdd %v4f %v0 %v1
%s1 = OpFAdd %v4f %s0 %v2
%p = OpAccessChain %puu %ssbo %c0 %c0
%u = OpLoad %u32 %p
%pb = OpAccessChain %puu %sblen_ubo %c0 %c0
%ub = OpLoad %u32 %pb
%sum = OpIAdd %u32 %u %ub
%sf = OpConvertUToF %f32 %sum
%sv = OpCompositeConstruct %v4f %sf %sf %sf %sf
%res = OpFAdd %v4f %s1 %sv
OpStore %out0 %res
OpReturn
OpFunctionEnd
"""


def audit_e2_pipeline_integration(engine_dir: Path) -> tuple[dict, list[str]]:
    android_dir = engine_dir / "dm" / "android"
    mesh_src = (android_dir / "gfx_vk_mesh.inc").read_text(encoding="utf-8")
    meshemu_src = (android_dir / "gfx_vk_meshemu.inc").read_text(encoding="utf-8")
    draw_src = (android_dir / "gfx_vk_draw.inc").read_text(encoding="utf-8")

    checks = {
        "mesh_dynamic_rendering_rp_hooks": "rp_prepare_(0)" in mesh_src and "rp_start()" in mesh_src,
        "meshemu_dynamic_rendering_rp_hooks": "rp_prepare_(0)" in meshemu_src and "rp_start()" in meshemu_src and "rp_end()" in meshemu_src,
        "mesh_push_descriptor_dispatch": "push_desc_emit(" in mesh_src,
        "meshemu_push_descriptor_dispatch": "push_desc_emit(" in meshemu_src,
        "mesh_eds_is_mesh_flag": "draw_dyn_state(" in mesh_src and ", 1)" in mesh_src,
        "meshemu_eds_vertex_flag": "draw_dyn_state(" in meshemu_src and ", 0)" in meshemu_src,
        "gpl_excludes_native_mesh": "use_gpl =" in draw_src and "&& !mesh" in draw_src,
        "sblen_c27_cb_max_22_draw": "#define CB_MAX 22" in draw_src and "DMSH_SBLEN_BANK" in draw_src,
        "sblen_c27_cb_max_mesh_and_meshemu": "dyn[4][CB_MAX]" in mesh_src and "dyn[CB_MAX]" in meshemu_src,
    }
    errs = [f"e2-audit: invariant failed: {k}" for k, ok in checks.items() if not ok]
    return checks, errs


def verify_mesh_shaders(
    engine_dir: Path,
    sample_dir: Path | None = None,
) -> dict:
    spv_val = find_tool("spirv-val")
    spv_as = find_tool("spirv-as")
    glslang = find_tool("glslangValidator")
    clang = find_tool("clang")

    errors: list[str] = []
    if not spv_val or not spv_as:
        raise RuntimeError("spirv-val and spirv-as are required on PATH")
    if not clang:
        raise RuntimeError("clang is required to compile runtime SPIR-V rewriter headers")

    tools_android = engine_dir / "dm" / "android" / "tools"
    tools_gfx = engine_dir / "dm" / "gfx" / "tools"
    prev_sys_path = list(sys.path)
    sys.path.insert(0, str(tools_android))
    sys.path.insert(0, str(tools_gfx))

    summary: dict = {
        "engineDir": str(engine_dir),
        "tools": {
            "spirvVal": spv_val,
            "spirvAs": spv_as,
            "glslangValidator": glslang,
            "clang": clang,
        },
        "counts": {
            "builtinTotal": 0,
            "builtinPassed": 0,
            "meshSamplesTotal": 0,
            "meshSamplesPassed": 0,
            "meshemuSamplesTotal": 0,
            "meshemuSamplesPassed": 0,
            "rewriterSamplesTotal": 0,
            "rewriterSamplesPassed": 0,
            "externalSamplesTotal": 0,
            "externalSamplesPassed": 0,
        },
        "builtins": [],
        "e2Invariants": {},
        "errors": errors,
    }

    try:
        import dmsh_meshstage as ms_  # type: ignore
        import spv_android as sa  # type: ignore
        import spv_mesh as sm  # type: ignore
        import spv_meshemu as sme  # type: ignore

        with tempfile.TemporaryDirectory(prefix="karto-e4-spv-") as td_str:
            td = Path(td_str)

            # 1. Built-in shaders (100% of engine/dm/android/shaders/)
            builtins, b_errs = verify_builtin_shaders(engine_dir, glslang, spv_val, td)
            summary["builtins"] = builtins
            summary["counts"]["builtinTotal"] = len(builtins)
            summary["counts"]["builtinPassed"] = sum(1 for b in builtins if b["ok"])
            errors.extend(b_errs)

            # 2. E2 integration invariants
            e2_checks, e2_errs = audit_e2_pipeline_integration(engine_dir)
            summary["e2Invariants"] = e2_checks
            errors.extend(e2_errs)

            # 3. Compile runtime C SPIR-V rewriters
            lib = build_c_rewriter_lib(engine_dir, clang, td)

            def record(bucket: str, err: str | None) -> None:
                summary["counts"][f"{bucket}Total"] += 1
                if err is None:
                    summary["counts"][f"{bucket}Passed"] += 1
                else:
                    errors.append(err)

            def mesh_info(task: bool, prim: bool, verts: int = 3, psiz: bool = False) -> dict:
                return {
                    "kind": "ms",
                    "threads": 32,
                    "payload": 64,
                    "task": task,
                    "verts": verts,
                    "max_v": 64,
                    "max_p": 32,
                    "vertex": ([("psiz", 0)] if psiz else [])
                    + [(None, c) for c in range(4)]
                    + [(0, 0), (0, 1), (2, 3)],
                    "primitive": [(1, 0), (1, 2)] if prim else [],
                }

            # 4. gfx_vk_mesh sample matrix (TaskEXT + MeshEXT + spv_perprim + spv_drop_inputs + bind remap)
            ts_info = {"kind": "ts", "threads": 32, "payload": 256}
            ts_lay, ts_size = ms_.memory(ts_info)
            for spirv14 in (False, True):
                for with_bi in (False, True):
                    asm = make_kernel_spvasm(
                        ts_size // 4,
                        ts_lay[3] >> 2,
                        ts_lay[2],
                        ts_lay[1],
                        spirv14=spirv14,
                        direct_form=True,
                        with_builtins=with_bi,
                        far_binding=True,
                    )
                    raw = assemble_spv(spv_as, asm, "vulkan1.3" if spirv14 else "vulkan1.1", td, f"ts_{int(spirv14)}_{int(with_bi)}")
                    wrapped, mask = sm.wrap(raw, ts_info, ts_lay)
                    assert mask == 0
                    hdr, ins = sa.process(wrapped, "ts")[:2]
                    proc = sa.emit(hdr, ins)
                    record("meshSamples", spirv_validate(spv_val, proc, "vulkan1.3", f"mesh_ts_v14={spirv14}_bi={with_bi}", td))

                    # Test bind remap on TaskEXT
                    arr, nw = bytes_to_u32_buf(proc)
                    b_in = (ctypes.c_uint32 * 2)(27, 2101266)
                    changed = lib.wrap_bind_remap(arr, nw, b_in, 2)
                    assert changed >= 1, "expected far binding remap in TaskEXT"
                    record("rewriterSamples", spirv_validate(spv_val, u32_buf_to_bytes(arr, nw), "vulkan1.3", f"bind_ts_v14={spirv14}_bi={with_bi}", td))

            for task in (False, True):
                for prim in (False, True):
                    for verts, psiz in ((3, False), (1, True), (2, False)):
                        info = mesh_info(task, prim, verts, psiz)
                        lay, size = ms_.memory(info)
                        for with_bi in (False, True):
                            asm = make_kernel_spvasm(
                                size // 4,
                                lay[3] >> 2,
                                lay[2],
                                lay[1],
                                spirv14=False,
                                direct_form=not prim,
                                with_builtins=with_bi,
                                far_binding=True,
                            )
                            raw = assemble_spv(spv_as, asm, "vulkan1.1", td, f"ms_t{int(task)}_p{int(prim)}_v{verts}_b{int(with_bi)}")
                            for gl in (False, True):
                                wrapped, mask = sm.wrap(raw, info, lay, gl)
                                assert mask == (0b10 if prim else 0)
                                hdr, ins = sa.process(wrapped, "ms")[:2]
                                proc = sa.emit(hdr, ins)
                                record("meshSamples", spirv_validate(spv_val, proc, "vulkan1.3", f"mesh_ms_t{int(task)}_p{int(prim)}_v{verts}_gl{int(gl)}_bi{int(with_bi)}", td))

            # Fragment shader spv_perprim + spv_drop_inputs + spv_bind_remap
            frag_raw = assemble_spv(spv_as, FRAG_PERPRIM_SPVASM, "vulkan1.1", td, "frag_perprim_base")
            record("meshSamples", spirv_validate(spv_val, frag_raw, "vulkan1.1", "frag_base_v11", td))
            f_arr, f_nw = bytes_to_u32_buf(frag_raw)
            out_buf = (ctypes.c_uint32 * (f_nw * 4 + 512))()
            # Drop missing location 2, then decorate location 1 PerPrimitiveEXT (SPIR-V 1.4)
            dn = lib.wrap_drop_inputs(f_arr, f_nw, 1 << 2, out_buf, len(out_buf))
            assert dn > 0, "spv_drop_inputs returned 0"
            dropped_bytes = u32_buf_to_bytes(out_buf, dn)
            record("rewriterSamples", spirv_validate(spv_val, dropped_bytes, "vulkan1.1", "frag_drop_loc2", td))
            d_arr, d_nw = bytes_to_u32_buf(dropped_bytes)
            pn = lib.wrap_perprim(d_arr, d_nw, 1 << 1, out_buf, len(out_buf))
            assert pn > 0, "spv_perprim returned 0"
            b_in = (ctypes.c_uint32 * 2)(27, 2101266)
            assert lib.wrap_bind_remap(out_buf, pn, b_in, 2) >= 1
            record("meshSamples", spirv_validate(spv_val, u32_buf_to_bytes(out_buf, pn), "vulkan1.3", "frag_drop_perprim_bind_v14", td))

            # 5. gfx_vk_meshemu sample matrix (SPIR-V 1.3 & 1.4, direct & non-direct, pack=1 & pack=2, vertex & z-vertex)
            for spirv14 in (False, True):
                env = "vulkan1.3" if spirv14 else "vulkan1.1"
                # Task compute emulation
                asm_ts = make_kernel_spvasm(ts_size // 4, ts_lay[3] >> 2, ts_lay[2], ts_lay[1], spirv14=spirv14, direct_form=True, with_builtins=True)
                raw_ts = assemble_spv(spv_as, asm_ts, env, td, f"me_ts_in_{int(spirv14)}")
                for direct in (False, True):
                    for pack in (1, 2):
                        cs_bytes, keep, pk, _dr = sme.compute(raw_ts, ts_info, ts_lay, pack=pack, direct=direct)
                        assert pk == pack
                        hdr, ins = sa.process(cs_bytes, "cs", None, keep)[:2]
                        proc = sa.emit(hdr, ins)
                        record("meshemuSamples", spirv_validate(spv_val, proc, env, f"meshemu_ts_v14={spirv14}_d={direct}_p={pack}", td))

                # Mesh compute emulation + runtime rewriters (tgspill, wg32, bind, wide, limits)
                for task in (False, True):
                    for prim in (False, True):
                        info = mesh_info(task, prim, 3, False)
                        lay, size = ms_.memory(info)
                        asm_ms = make_kernel_spvasm(size // 4, lay[3] >> 2, lay[2], lay[1], spirv14=spirv14, direct_form=not prim, with_builtins=True, far_binding=True)
                        raw_ms = assemble_spv(spv_as, asm_ms, env, td, f"me_ms_in_{int(spirv14)}_{int(task)}_{int(prim)}")
                        for pack in (1, 2):
                            if prim and pack == 2 and 2 * (size // 4) * 4 > sme.PACK_SHARED:
                                continue
                            cs_bytes, keep, pk, _dr = sme.compute(raw_ms, info, lay, pack=pack)
                            assert pk == pack
                            hdr, ins = sa.process(cs_bytes, "cs", None, keep)[:2]
                            proc = sa.emit(hdr, ins)
                            tag = f"meshemu_ms_v14={spirv14}_t={task}_p={prim}_pk={pack}"
                            record("meshemuSamples", spirv_validate(spv_val, proc, env, tag, td))

                            # Test runtime C rewriters on pack=1 (32-lane workgroup) modules
                            if pack == 1:
                                c_arr, c_nw = bytes_to_u32_buf(proc)
                                rw_cap = max(c_nw * 8 + 4096, 16384)
                                rw_out = (ctypes.c_uint32 * rw_cap)()

                                # spv_tgspill (both SPIR-V 1.3 and SPIR-V 1.4!)
                                tgn = lib.wrap_tgspill(c_arr, c_nw, 110, rw_out, rw_cap)
                                assert tgn > 0, f"spv_tgspill returned 0 for {tag}"
                                record("rewriterSamples", spirv_validate(spv_val, u32_buf_to_bytes(rw_out, tgn), env, f"tgspill_{tag}", td))

                                # spv_wg32 (subgroup sizes 16 and 8, both SPIR-V 1.3 and SPIR-V 1.4!)
                                if not prim:
                                    for sg_size in (16, 8):
                                        what = ctypes.c_int(0)
                                        wgn = lib.wrap_wg32(c_arr, c_nw, sg_size, rw_out, rw_cap, ctypes.byref(what))
                                        assert wgn > 0, f"spv_wg32(sg={sg_size}) returned 0 for {tag} (what={what.value})"
                                        wg_bytes = u32_buf_to_bytes(rw_out, wgn)
                                        record("rewriterSamples", spirv_validate(spv_val, wg_bytes, env, f"wg32_sg{sg_size}_{tag}", td))

                                        # Chained: spv_wg32 -> spv_tgspill (Adreno/Mali combined spill path)
                                        wg_arr, wg_nw = bytes_to_u32_buf(wg_bytes)
                                        rw_out2 = (ctypes.c_uint32 * (wg_nw * 8 + 4096))()
                                        tgn2 = lib.wrap_tgspill(wg_arr, wg_nw, 110, rw_out2, len(rw_out2))
                                        assert tgn2 > 0, f"chained wg32->tgspill returned 0 for {tag}"
                                        record("rewriterSamples", spirv_validate(spv_val, u32_buf_to_bytes(rw_out2, tgn2), env, f"wg32_tgspill_sg{sg_size}_{tag}", td))

                                # spv_wide (subgroup size > 32, e.g. Adreno 64-wide wave)
                                what_w = ctypes.c_int(0)
                                wn = lib.wrap_wide(c_arr, c_nw, 0x20, rw_out, rw_cap, ctypes.byref(what_w))
                                if wn > 0:
                                    record("rewriterSamples", spirv_validate(spv_val, u32_buf_to_bytes(rw_out, wn), env, f"wide_{tag}", td))

                                # spv_limits (subgroup stages disabled fallback)
                                what_l = ctypes.c_int(0)
                                ln = lib.wrap_limits(c_arr, c_nw, 0x0, rw_out, rw_cap, ctypes.byref(what_l))
                                if ln > 0:
                                    record("rewriterSamples", spirv_validate(spv_val, u32_buf_to_bytes(rw_out, ln), env, f"limits_{tag}", td))

                                # spv_bind_remap
                                b_arr = (ctypes.c_uint32 * 2)(27, 2101266)
                                assert lib.wrap_bind_remap(c_arr, c_nw, b_arr, 2) >= 1
                                record("rewriterSamples", spirv_validate(spv_val, u32_buf_to_bytes(c_arr, c_nw), env, f"bind_{tag}", td))

            # Pass-through vertex shaders (.pvs.spv and .pvs.z.spv) + spv_readonly + spv_vsinit
            for prim in (False, True):
                for verts, psiz in ((3, False), (1, True), (1, False), (2, False)):
                    info = mesh_info(False, prim, verts, psiz)
                    for gl in (False, True):
                        pvs = sme.vertex(info, gl)
                        tag = f"pvs_p{int(prim)}_v{verts}_ps{int(psiz)}_gl{int(gl)}"
                        record("meshemuSamples", spirv_validate(spv_val, pvs, "vulkan1.1", tag, td))
                        record("meshemuSamples", spirv_validate(spv_val, pvs, "vulkan1.3", f"{tag}_v13", td))

                        p_arr, p_nw = bytes_to_u32_buf(pvs)
                        rw_out = (ctypes.c_uint32 * (p_nw * 4 + 1024))()
                        wr = ctypes.c_int(0)
                        rn = lib.wrap_readonly(p_arr, p_nw, rw_out, len(rw_out), ctypes.byref(wr))
                        if rn > 0:
                            assert wr.value == 0, f"pvs wrote storage resource: {tag}"
                            record("rewriterSamples", spirv_validate(spv_val, u32_buf_to_bytes(rw_out, rn), "vulkan1.1", f"readonly_{tag}", td))
                        vn = lib.wrap_vsinit(p_arr, p_nw, rw_out, len(rw_out))
                        if vn > 0:
                            record("rewriterSamples", spirv_validate(spv_val, u32_buf_to_bytes(rw_out, vn), "vulkan1.1", f"vsinit_{tag}", td))

            # 6. Optional external translated game task/mesh shader directory (--sample-dir)
            if sample_dir and sample_dir.is_dir():
                jobs_json = sample_dir / "jobs.json"
                if jobs_json.is_file():
                    jobs = {j["key"]: j for j in json.loads(jobs_json.read_text(encoding="utf-8"))}
                    for key, job in sorted(jobs.items()):
                        spv_path = sample_dir / f"{key}.spv"
                        if not spv_path.is_file() or "mesh_stage" not in job:
                            continue
                        raw = spv_path.read_bytes()
                        info = job["mesh_stage"]
                        lay = job["stage_memory"]
                        for gl in ((False, True) if info["kind"] == "ms" else (False,)):
                            wrapped, _ = sm.wrap(raw, info, lay, gl)
                            hdr, ins = sa.process(wrapped, info["kind"])[:2]
                            record("externalSamples", spirv_validate(spv_val, sa.emit(hdr, ins), "vulkan1.3", f"ext_mesh_{key}_gl{int(gl)}", td))
                        cs_bytes, keep, _, _ = sme.compute(raw, info, lay)
                        hdr, ins = sa.process(cs_bytes, "cs", None, keep)[:2]
                        record("externalSamples", spirv_validate(spv_val, sa.emit(hdr, ins), "vulkan1.1", f"ext_me_{key}", td))
                        if info["kind"] == "ms":
                            for gl in (False, True):
                                record("externalSamples", spirv_validate(spv_val, sme.vertex(info, gl), "vulkan1.1", f"ext_pvs_{key}_gl{int(gl)}", td))
    finally:
        sys.path[:] = prev_sys_path

    return summary


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Offline spirv-val verification for gfx_vk_mesh & gfx_vk_meshemu.")
    parser.add_argument("--engine", type=Path, default=ROOT / "engine", help="Path to karto-engine checkout")
    parser.add_argument("--sample-dir", type=Path, default=None, help="Optional directory of translated mesh shaders + jobs.json")
    parser.add_argument("--json", dest="json_out", type=Path, default=None, help="Optional path to write JSON report")
    args = parser.parse_args(argv)

    summary = verify_mesh_shaders(args.engine.resolve(), args.sample_dir.resolve() if args.sample_dir else None)
    if args.json_out:
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(json.dumps(summary, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    c = summary["counts"]
    total = (
        c["builtinTotal"]
        + c["meshSamplesTotal"]
        + c["meshemuSamplesTotal"]
        + c["rewriterSamplesTotal"]
        + c["externalSamplesTotal"]
    )
    passed = (
        c["builtinPassed"]
        + c["meshSamplesPassed"]
        + c["meshemuSamplesPassed"]
        + c["rewriterSamplesPassed"]
        + c["externalSamplesPassed"]
    )
    print(
        f"verify_mesh_shaders: {passed}/{total} SPIR-V checks passed "
        f"(builtin={c['builtinPassed']}/{c['builtinTotal']}, "
        f"gfx_vk_mesh={c['meshSamplesPassed']}/{c['meshSamplesTotal']}, "
        f"gfx_vk_meshemu={c['meshemuSamplesPassed']}/{c['meshemuSamplesTotal']}, "
        f"rewriters={c['rewriterSamplesPassed']}/{c['rewriterSamplesTotal']}, "
        f"e2_invariants={sum(1 for v in summary['e2Invariants'].values() if v)}/{len(summary['e2Invariants'])})"
    )
    if summary["errors"]:
        print(f"\nFAIL: {len(summary['errors'])} error(s):", file=sys.stderr)
        for err in summary["errors"][:30]:
            print(f"  - {err}", file=sys.stderr)
        return 1
    print("OK: 100% spirv-val offline validation passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
