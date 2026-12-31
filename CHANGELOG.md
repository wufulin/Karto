# Changelog

All notable changes to **Karto** are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

> **Note:** Earlier tags (`v0.1.0` – `v0.5.0`) were released under the project's former name (`CastNX`) prior to the brand upgrade in [Decision D-013](docs/05-decision-log.md).

---

## [Unreleased]

---

## [0.8.0] - 2026-12-31

### Added
- **4-Stage Game Cover Matching, TitleDB Reverse Index & Cross-Platform Catalog**:
  - Added unified game identity model, local metadata repair, verified store artwork lookup, cover selection modes, interactive candidate picker, direct-drag cover framing, and versioned cover cache invalidation on macOS.
  - Added TitleDB reverse index with candidate disambiguation and title enrichment, cross-platform catalog round-trip, Windows artwork UI, and independent per-game export app icons.
- **macOS Floating-Island DMG Installer**: Guides installation from `Karto.app` to `Applications` with a dashed arrow between two floating islands; license files travel with the app in `Contents/Resources/LICENSES/`.
- **Phase E4 Switch 2 39-bit VA Allocator, Mesh/Meshemu SPIR-V Validation & Dual-Launcher Compatibility Badges (Gate GE4)**:
  - **Switch 2 Profiles (39/39) & Android 39-bit VA Step-Down**: Extended `tools/verify_profiles.py` to validate 4K/16K alignment, Android 39-bit VA budgets (`512 GiB`), and Monolith 60 GB dynamic allocator tiers across all 39 Switch 2 profiles; staged MIT hotfix `patches/android/0001-mem-android-39bit-va-stepdown-for-switch2-and-monolith.patch` adding `reserve_guest_as_android()` (`128 -> 64 -> 34 -> 16 GiB -> profile mem_alias` with `16 GiB` contiguous VA headroom) and `t_svc_memory.c` regression tests.
  - **100% Offline `spirv-val` Validation for `gfx_vk_mesh` / `gfx_vk_meshemu`**: Added `tools/verify_mesh_shaders.py` validating **206/206** built-in, mesh, meshemu, and runtime C rewriter SPIR-V modules plus 9/9 Phase E2 pipeline invariants; staged MIT hotfix `patches/android/0002-vk-fix-spirv-1-4-mesh-meshemu-tgspill-wg32-validation.patch` fixing duplicate `BuiltIn` inputs in `spv_mesh.py`, SPIR-V 1.4 `Block + StorageBuffer` emission in `spv_meshemu.py`, and SPIR-V 1.4 `OpEntryPoint` interfaces in `spv_tgspill.h` / `spv_wg32.h`.
  - **Dual-Launcher Per-Platform Compatibility Badges**: Wired zero-drift `design/profiles_index.json` into both macOS (`KartoCore/CompatibilityCatalog.swift`, bundled `Karto_KartoCore.bundle`, folding Home, Library overview, Export 4-platform cards & Engine Drawer) and Windows 11 (`karto-core/src/compat.rs`, `karto-core-cli`, Tauri IPC `compatibility_for_game`, and offline `windows/ui/`) strictly enforcing the four honest tiers (`已实测可玩` / `Profile 已收录 · 本平台未验证` / `nxnative Profile` / `通用模式`) with zero Switch 2 hardware claims; archived [docs/reviews/phase-e4-switch2-compat-report.md](docs/reviews/phase-e4-switch2-compat-report.md).
- **Automated SemVer Tagging & Auto-Publish Pipeline ([D-017](docs/05-decision-log.md))**: Added `tools/release_version.py` and updated `.github/workflows/release.yml` so merges to `main` automatically compute `vMAJOR.MINOR.PATCH` (`fix`/`perf`/`revert` → PATCH, `feat` → MINOR, `!:`/`BREAKING CHANGE:` → MAJOR; pure `docs`/`chore`/`ci`/`test`/`refactor` skipped), pass all five verification gates, tag and publish GitHub Releases automatically, and trigger GitHub Pages to refresh download links.

### Fixed
- **macOS Window & FoldHome Polish**: Eliminated four-corner white window halo, fixed topbar label truncation and AttributeGraph cycle in cover framing, composited FoldHome pages before bevel clipping, and simplified the device popover.

---

## [0.7.0] - 2026-12-30

### Added
- **macOS Developer ID Signing & Apple Notarization (`tools/package_macos_app.py`)**: Added unified macOS `.app` / `.dmg` packaging, Hardened Runtime inside-out Developer ID Application signing, Apple Notary Service submission (Keychain profile, App Store Connect API Key `.p8`, and Apple ID), ticket stapling, and Gatekeeper (`spctl`) verification; refactored `.github/workflows/release.yml` to share the same packager and added `.p8` / `.dmg` hygiene guards.
- **macOS Folding Game Library & Cover Editor**: Added the folding game library view and custom cover editor on macOS along with unified titlebar, IME focus, artwork fallback, and Switch 2 `.nup` metadata improvements.
- **Phase E0b Profile Verification & Per-Platform Catalog**: Merged upstream `seedds/nxnative` history (2,379 commits, 550 profiles: 511 Switch 1 + 39 Switch 2) into `wufulin/karto-engine`; added `tools/verify_profiles.py`, `tools/generate_profiles_index.py`, `design/verified_games.json`, and `design/profiles_index.json` enforcing strict per-platform compatibility tiers (never conflating profile count with verified playability).
- **Phase E1 Hardware Profiling Baseline (Gate GE1)**: Completed standardized Perfetto, DWARF `simpleperf`, Vulkan hardware timestamp (`prof_now`), memory, and power profiling on OPPO Find X10 (Mali-G1-Ultra MC12) and archived [docs/reviews/phase-e1-profiling-report.md](docs/reviews/phase-e1-profiling-report.md).
- **Phase E2 Vulkan Replay Optimizations (`karto-engine@5b0516a7c`, P0–P3)**:
  - **P0**: Fixed ARM64 Android Scudo TBI top-byte leakage in `ctl_e()` / `hostseg` allocation and kept active render passes across `OP_LINE_WIDTH` (`op 59`) and state-only commands (`DM_VK_STATE_NO_BREAK=1`).
  - **P1**: Added two-level `tbuf_view` caching (`DM_VK_TBUF_CACHE`), `VK_KHR_dynamic_rendering` with `LOAD_OP_CLEAR` coalescing and fine-grained barriers (`DM_VK_DYNAMIC_RENDERING`), and automatic unread occlusion-query skipping (`DM_VK_OCCLUSION=auto`).
  - **P2**: Added `VK_KHR_push_descriptor` with Mali `v1.r54p1` layout workaround (`DM_VK_PUSH_DESC`), decoupled `tbuf_view` CPU-write epoch, and per-title `DM_VK_RECORDER=auto` allowlist.
  - **P2.5**: Added cached GPU snapshot readback (`DM_VK_GSNAP_RB`), thread-local O(1) `prep_write` pool cache, Transform Feedback pass batching/forwarding (`DM_VK_TF_BATCH`/`DM_VK_TF_FWD`), GPU indirect-draw forwarding with SPIR-V `BaseInstance` rewriting (`spv_binst.h`, `DM_VK_DRAW_IND_FWD`/`DM_VK_SPV_BINST`), O(1) writeback inverted index (`DM_VK_WB_INDEX`), chunked `VK_EXT_external_memory_host` zero-copy vertex/index/UBO paths (`DM_VK_EXT_HOST_MEM`/`DM_VK_VBUF_HOST`/`DM_VK_UBO_HOST`), and ARM64 NEON native-width index minmax scanning.
  - **P3**: Added per-feature-gated `VK_EXT_extended_dynamic_state{,2,3}` (`DM_VK_EDS`) with async command-recorder opcodes and `prewarm` key canonicalization, thread-safe 4-part `VK_EXT_graphics_pipeline_library` caching and independent-sets linking (`DM_VK_GPL=0|1|auto`, auto-enabled only when `fastLinking != 0` with monolithic fallback), zero-copy host texel buffer views with direct-mapped L0 cache and safe pool-drop cleanup (`DM_VK_TBUF_HOST`), lowered small-UBO zero-copy threshold (`DM_VK_UBO_HOST_MIN=16`), 1,024-slot inline host-chunk hints with `IB_POOL_MAX=512` and `< 64 KiB` tiny-pool filtering, and zero-copy fast-path `mtl_addr` / `nvn_dirty_now` elision.
- **Phase E3 Mobile VRAM Compression, ADPF Thermal Tuning & Desktop Turnip Driver UI (Gate GE3, `karto-engine@c3396c3a2edb`)**:
  - **Vulkan BC1–3 → ASTC 4×4 GPU Transcoding & Quality Gate**: Ported Karto's pure-MIT `bc2astc_core.h` to Vulkan 1.1 compute (`bc2astc.comp` + `gfx_vk_bc2astc.inc` + `nvn_bc_xlat.{h,c}`) with `DM_VK_BC_MODE=astc|decode|etc2|astc+eac`, `<DM_ROOT>/bc3_keep_rgba8.tsv` (`nvn_texkey`) preservation, and a `PSNR >= 38.0 dB` quality gate vs `bcdec` with automatic in-place RGBA8 (`vkCmdBlitImage`) / `etc2 -> astc` cascade fallback, saving **74.5%–74.9%** VRAM on transcoded BC1–3 textures across *Octopath Traveler II*, *Pokémon Sword*, and *Pokémon Legends: Z-A* (80.0%–85.5% in optional `etc2` mode).
  - **ADPF Rolling Thread Window & `AThermal_getThermalHeadroom` Tapering**: Upgraded Android ADPF session management (`plat_android.c`) to a 32-present rolling bitmap with in-place `APerformanceHint_setThreads` updates (up to 8 host+guest threads), sub-8 ms audio-thread deadline filtering, single-frame outlier damping, and 1 Hz `AThermal_getThermalHeadroom` predictive target tapering; archived 15-min × 3-run OPPO Find X10 power and thermal benchmarks in [docs/reviews/phase-e3-mobile-power-astc-report.md](docs/reviews/phase-e3-mobile-power-astc-report.md).
  - **Desktop Snapdragon Turnip Driver Import UI**: Added `.adpkg.zip` / `.zip` (`meta.json`) and ARM64 ELF64 `.so` Turnip driver validation, import UI, Mali live-install auto-gray guard, and `--vk-driver` 16 KiB `ZIP_STORED` APK packaging across both macOS (`frontend/`) and Windows 11 (`windows/`), honestly labeled pending physical Adreno device verification.

---

## [0.6.0] - 2026-12-10

### Added
- **Decision D-016 & Phase E0a (`wufulin/karto-engine`)**: Established independent MIT engine repository `wufulin/karto-engine` with all 18 Karto patches natively folded in, switched `.upstream-ref` and `tools/engine.py` to pin `karto-engine`, and published [docs/08-karto-engine-spec.md](docs/08-karto-engine-spec.md).
- **Native Desktop Installers**: Added macOS `.dmg` and Windows NSIS/MSI installer packaging (`tools/package_macos_app.py`, `.github/workflows/release.yml`), and fixed `Karto_KartoLauncher.bundle` resource resolution inside `.app/Contents/Resources`.
- **Decision D-015 ([docs/05-decision-log.md](docs/05-decision-log.md))**: Replaced personal reverse-domain package IDs (`io.github.wufulin.karto.*`) with `app.karto.*` across macOS, iOS, Android, Windows, patches, and release packaging, and streamlined public docs.
- **Decision D-014 ([docs/05-decision-log.md](docs/05-decision-log.md))**: Formally established Karto as a pure open-source, non-commercial MIT project with strict BYOG communication and community guidelines.
- **Governance & Community Docs**: Added [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md), [CHANGELOG.md](CHANGELOG.md), and anti-piracy GitHub Issue templates under `.github/ISSUE_TEMPLATE/`.
- **Automated Release Pipeline (`.github/workflows/release.yml`)**: Tag-triggered (`v*`) and manually dispatchable workflow that runs all five mandatory verification gates before packaging macOS and Windows launcher artifacts, supports optional macOS Developer ID signing/notarization and Windows Authenticode signing (falling back to clearly labeled unsigned draft builds when certificates are absent), bundles `LICENSE` / `NOTICE` / `THIRD_PARTY_LICENSES.md`, generates `SHA256SUMS.txt` and an SPDX 2.3 JSON SBOM (`tools/generate_release_sbom.py`), and publishes a GitHub Draft Release.

### Changed
- **Brand Upgrade to Karto ([D-013](docs/05-decision-log.md))**: Migrated all first-party modules, bundle/package identifiers (`app.karto.*`), data directories, icons, architecture diagrams, and documentation from `CastNX` to `Karto`.
- **Clean-Room Pure MIT License ([D-012](docs/05-decision-log.md))**: Clean-room rewrote macOS launcher SwiftUI views to remove all remaining Apache-2.0 / S2Arm-derived files, unifying all first-party repository source code under MIT.
- **Windows Engine Convergence ([D-011](docs/05-decision-log.md))**: Retired the early `kirikae` generic AOT candidate and converged the Windows 11 x64 generic runtime on the four-platform unified `droidplay-x64` host.
- **README Overhaul**: Refocused [README.md](README.md) and [README.en.md](README.en.md) on user-facing overview, BYOG & non-commercial compliance boundaries, platform support, and release downloads; moved build and development instructions to [CONTRIBUTING.md](CONTRIBUTING.md).

---

## [0.5.0] - 2026-12-09

### Added
- **Four-Platform Unified `droidplay-x64` Host (Phase W2, [D-010](docs/05-decision-log.md))**: Added `patches/windows_x64/` integrating `dynarmic` (0BSD) AArch64-to-x86-64 JIT, 1:1 `fastmem_pointer=0` memory model with VEH dirty-page tracking, Vulkan rendering (`gfx_vk.c`), WASAPI audio, and XInput support on Windows 11 x64.
- **Cross-Platform Save Migration (Phase W3)**: Implemented portable ZIP save export/import across macOS, Android, and Windows 11 (`DM_SAVE`) with pre-restore preview and automatic `pre-restore` rollback snapshots.
- **Windows Shared Font & Locale Defaults**: Improved CJK shared font selection and default `DM_LANG` behavior on Windows builds.

---

## [0.4.0] - 2026-12-08

### Added
- **Windows 11 x64 Desktop Launcher MVP (Phase W1, [D-009](docs/05-decision-log.md))**: Built native Tauri 2 launcher shell (`windows/src-tauri`), cross-platform pure-Rust core (`windows/crates/karto-core` + CLI), and zero-bundle offline UI (`windows/ui/`) sharing `design/tokens.json` with macOS.
- **Windows Dual-Target Export**: Enabled building both Windows 11 x64 executables and JDK-free Android standalone APKs directly on Windows without a Mac.
- **Toolchain & Environment Hardening**: Added Windows x64 architecture guard ([D-008](docs/05-decision-log.md)), Python 3.12+ and `PYTHONUTF8=1` enforcement, Git for Windows `openssl.exe` detection for JDK-free APK signing, and discrete Vulkan GPU preference.

---

## [0.3.0] - 2026-12-07

### Added
- **iOS 26+ Shared Shell Export (Phase I)**: Added shared-shell project packaging (`ios-shell/`), USB-C deployment workflow, real-time GPU `BC -> ASTC` texture transcoding for Apple GPUs, and `DMMSLTR1` shader trailer support.

---

## [0.2.0] - 2026-12-07

### Added
- **JDK-Free Android APK Packaging (Phase P2)**: Integrated pure-Python `mkapk` / `apksign` with 16 KB `.so` alignment, APK Signature Scheme v2, and isolated package/authority rewriting without requiring a JDK installation.
- **Save Center & `FreeSpaceView`**: Added cross-platform save management and save-locked storage cleanup UI.
- **Upstream Contributions**: Contributed Mali `spv_readonly` fix back to upstream `droidplay-core` (PR #567).

---

## [0.1.0] - 2026-12-07

### Added
- **Initial MVP Launcher (Phase P0 + P1)**: Established pinned `droidplay-core` + patch queue (`tools/engine.py`), four-layer SwiftPM macOS launcher (`Core -> Model -> Launcher -> App`), Home library view, Export view, mandatory Android signing-key backup gate ([D-004](docs/05-decision-log.md)), disk preflight checks, build progress view, and `adb` installation.
- **Repository CI Gates**: Added unified `tools/ci_check.py` enforcing brand/data isolation, forbidden-asset blocking, Swift file size/layer checks, token parity, and documentation link verification.
