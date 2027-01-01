# Third-Party Licenses & Upstream Attributions

The project is licensed under the [MIT License](LICENSE). The table below lists every upstream it integrates, ports from, or references, with the license and how it may be used. Copyright holders are taken from each project's LICENSE file (checked 2026-12-05); see [NOTICE](NOTICE).

## 1. May be included or fetched on demand (permissive)

| Component | Repository | License | Use |
|---|---|---|---|
| Sparkle 2.11.0 | [sparkle-project/Sparkle](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.0) | MIT, BSD-2-Clause, Zlib | macOS KartoApp only. SwiftPM archive SHA-256 `f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15`. Full notices in NOTICE. |
| Zstandard | [facebook/zstd](https://github.com/facebook/zstd), [Zstd_jll](https://github.com/JuliaBinaryWrappers/Zstd_jll.jl) | BSD-3-Clause (elected) | On-demand macOS CLI and library, 1.6.0+1. License retained under `share/licenses/Zstd`. |
| glslang | [KhronosGroup/glslang](https://github.com/KhronosGroup/glslang), [glslang_jll](https://github.com/JuliaBinaryWrappers/glslang_jll.jl) | BSD-3-Clause, BSD-2-Clause, MIT and component notices | On-demand macOS shader tool, 15.0.0+0. Full notices retained under `share/licenses/glslang`. |
| karto-engine | [wufulin/karto-engine](https://github.com/wufulin/karto-engine) | MIT | Karto's own four-platform unified engine repository (pinned commit, D-016), built on `droidplay-core` & `nxnative` |
| droidplay-core | [enjoyerofslop/droidplay-core](https://github.com/enjoyerofslop/droidplay-core) | MIT | Upstream Android / Vulkan engine lineage inherited by `karto-engine` |
| nxnative | [seedds/nxnative](https://github.com/seedds/nxnative) | MIT | Upstream of droidplay-core & `karto-engine` (synced through `28ae8bf`) |
| d2r-mobile | [jhaizhou-ops/d2r-mobile](https://github.com/jhaizhou-ops/d2r-mobile) | MIT | Early host, NSO rewriter, graphics and iOS shell code inherited through nxnative ([license](https://github.com/wufulin/karto-engine/blob/c29297883d3977f057ec28b0f4c98c5271d584b9/dm/third_party/d2r-mobile/LICENSE)) |
| Ryujinx (shader translation libs, v1.3.2) | [Ryujinx/Ryujinx](https://github.com/Ryujinx/Ryujinx) | MIT | `Ryujinx.Graphics.Shader`, `Ryujinx.Common`, `Spv.Generator` used by `dmsh_xlate` via `karto-engine` |
| libopus (1.5.2) | [xiph/opus](https://github.com/xiph/opus) | BSD-3-Clause | Native host `hwopus` audio decoder across macOS / iOS / Android / Windows (via `karto-engine`) |
| dav1d (1.5.4) | [videolan/dav1d](https://code.videolan.org/videolan/dav1d) | BSD-2-Clause | Software AV1 movie decoder for `hle_movie_av1.c` (via `karto-engine`) |
| libvpx (v1.17.0) | [webmproject/libvpx](https://chromium.googlesource.com/webm/libvpx) | BSD-3-Clause (+ PATENTS) | VP9 movie decoder for `hle_movie.c` (via `karto-engine`) |
| stb_vorbis (1.22) | [nothings/stb](https://github.com/nothings/stb) | MIT OR Public Domain | Ogg Vorbis audio decoder for WebM movies (via `karto-engine`) |
| lzham_codec (`d379b1f`) | [richgel999/lzham_codec](https://github.com/richgel999/lzham_codec) | Public Domain | Decompressor for LZHAM-compressed `.DATNX` shader archives in `dm/gfx/tools/` (via `karto-engine`) |
| smol-v | [aras-p/smol-v](https://github.com/aras-p/smol-v) | Public Domain | Compact SPIR-V decoder/encoder in `dm/gfx/tools/smolv/` (via `karto-engine`) |
| SPIRV-Cross (`41c2648c`, core + MSL subset) | [KhronosGroup/SPIRV-Cross](https://github.com/KhronosGroup/SPIRV-Cross) | Apache-2.0 OR MIT (**elected: MIT**) | Runtime SPIR-V → MSL fallback on Apple Vulkan layer (`dm/gfx/vk/vk_spirv.cpp`, via `karto-engine`; all 18 vendored files audited as `Apache-2.0 OR MIT` or `MIT`, used under MIT) |
| Vulkan-Headers (1.4.363) | [KhronosGroup/Vulkan-Headers](https://github.com/KhronosGroup/Vulkan-Headers) | Apache-2.0 OR MIT (**elected: MIT**) | Vulkan C API headers (via `karto-engine`, used under MIT) |
| NX2Apple | [LNPANDY/NX2Apple](https://github.com/LNPANDY/NX2Apple) | MIT | Launcher base, `engine.py` patch queue, Apple patches (BC→ASTC, `DMMSLTR1` trailer, Route C shared shell, `DeviceControl`/`ShellInstall`) |
| bcdec | [iOrange/bcdec](https://github.com/iOrange/bcdec) | MIT OR Unlicense | CPU BC1–7 texture block decoder (bundled via droidplay-core / `apple/0002` for non-BC iOS GPUs) |
| MacNativeGames | [ly05010419/MacNativeGames](https://github.com/ly05010419/MacNativeGames) | MIT | Optional on-demand Mac tuned engine (12 titles) |
| kid-with-sword-remake | [cheemu21/kid-with-sword-remake](https://github.com/cheemu21/kid-with-sword-remake) | MIT | Optional on-demand OoT (Switch 2) tuned engine |
| no-lag-kart | [kingbumi31/no-lag-kart](https://github.com/kingbumi31/no-lag-kart) | MIT | Optional on-demand Mario Kart World tuned engine |
| Swap2-Native / BananaNative | [mamcjr/Swap2-Native](https://github.com/mamcjr/Swap2-Native), [Raphix91/BananaNative](https://github.com/Raphix91/BananaNative) | MIT | Switch 2 on Android reference |
| nx2android (`nxnative/` subtree only) | [shirai91/nx2android](https://github.com/shirai91/nx2android) | MIT (subtree) | `mkapk.py`, `apksign.py` for JDK-free packaging (P2). **The rest of the repo has no license and is not used** |
| libadrenotools | [bylaws/libadrenotools](https://github.com/bylaws/libadrenotools) | BSD-2-Clause | Custom Vulkan driver loading on Adreno (via droidplay-core) |
| liblinkernsbypass | [bylaws/liblinkernsbypass](https://github.com/bylaws/liblinkernsbypass) | BSD-2-Clause | Android Bionic linker namespace bypass (via libadrenotools) |
| totk-pc-recomp | [valentderah/totk-pc-recomp](https://github.com/valentderah/totk-pc-recomp) | MIT | Windows per-game engine |
| mkw-recomp | [adriadam10/mkw-recomp](https://github.com/adriadam10/mkw-recomp) | MIT | Windows per-game engine (downloads NVIDIA `nvdisasm`/`ptxas` under NVIDIA's license on the user's machine) |
| dynarmic | [lioncash/dynarmic](https://github.com/lioncash/dynarmic) | 0BSD | Windows 11 x64 `karto-engine` host A64→x64 JIT recompiler (W2, with bundled MIT/BSD externals: fmt, mcl, robin-map, xbyak, zydis) |
| Boost (headers only) | [boostorg/boost](https://github.com/boostorg/boost) | BSL-1.0 | Header-only containers/ICL required at build time by `dynarmic` (fetched into user toolchain dir on demand) |
| llvm-mingw | [mstorsjo/llvm-mingw](https://github.com/mstorsjo/llvm-mingw) | ISC / Apache-2.0 WITH LLVM-exception | Portable `x86_64-w64-mingw32` Clang + LLD + winpthreads toolchain for building `dm/windows_x64` on Windows 11 x64 |
| ed25519-dalek 2.2.0 | [dalek-cryptography](https://github.com/dalek-cryptography/curve25519-dalek) | BSD-3-Clause | Verify signed channels and manifests |
| tauri-plugin-updater 2.14.1 | [Tauri plugins](https://github.com/tauri-apps/plugins-workspace/tree/v2/plugins/updater) | MIT (elected) | Native Windows NSIS restore, verification and install |
| reqwest, tokio, tokio-macros, hyper-tls, tokio-native-tls, rustls-pki-types | [reqwest](https://github.com/seanmonstar/reqwest), [Tokio](https://github.com/tokio-rs/tokio), [Windows dependency lock](windows/Cargo.lock) | MIT (elected) | HTTPS, redirect restrictions and cancellation |
| windows-sys, uuid | [windows-rs](https://github.com/microsoft/windows-rs), [uuid](https://github.com/uuid-rs/uuid) | MIT (elected) | Native architecture, session mutex and transaction identifiers |
| minisign-verify 0.2.4 and 0.3.2 | [minisign-verify](https://github.com/jedisct1/rust-minisign-verify) | MIT | Verify Tauri installer signatures and signed versions |
| ureq, native-tls | [ureq](https://github.com/algesten/ureq), [native-tls](https://github.com/rust-native-tls/rust-native-tls) | MIT (elected) | HTTPS in the native Windows host |
| base64, semver, fs2, tempfile | [crates.io](https://crates.io/) | MIT (elected) | Encoding, version ordering, disk capacity and atomic staging |
| Tauri 2 (and Rust crates: serde, serde_json, sha2, zip, thiserror, chrono) | [tauri-apps/tauri](https://github.com/tauri-apps/tauri) | MIT OR Apache-2.0 | Windows 11 x64 launcher shell & cross-platform Rust core (`windows/`, D-009) |
| titledb | [blawar/titledb](https://github.com/blawar/titledb) | MIT | Optional runtime regional game metadata & Nintendo CDN artwork index fetched on demand to user local cache when automatic cover matching is enabled (never bundled in repository) |
| Manrope | [sharanda/manrope](https://github.com/sharanda/manrope) | SIL OFL 1.1 | UI typeface (bundled in macOS & Windows desktop clients and on the Karto website) |

## 2. Must NOT be copied into this repository

| Project | License | Allowed relationship |
|---|---|---|
| zFitness/nx2androidX (now nx2arm), pavelgajdo/Hokkaido | GPL-3.0 | Reference only |
| Lucas-blip-png/dkb-pc-recomp, OpenSmash-Ultimate/ssbu-recomp, Coz-0/smo-recomp, drakolordx7/switch2-recomp, drakolordx7/nxrecomp | GPL-3.0 | At most an external program the user obtains and runs separately |
| SwitchRECOMP-Dev/Switch2RECOMP | AGPL-3.0 | Not integrated |
| peiikai/LASRecomp, darkuni/cruisn-blast-recomp, ChrisColeTech/nxrs, zeldaret/botw, MonsterDruide1/OdysseyDecomp | None / NOASSERTION | Not integrated |
