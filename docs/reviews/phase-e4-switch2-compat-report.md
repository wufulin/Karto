# Phase E4（GE4）验收报告：Switch 2 Profile 39 位地址分配器、mesh/meshemu SPIR-V 全量校验与双端兼容徽章

- **日期**：2026-12-30
- **引擎基线**：[`wufulin/karto-engine@c3396c3a2edb`](https://github.com/wufulin/karto-engine/commit/c3396c3a2edba1b6f897005c645371fb80761b72) + 2 项 E4 MIT 热修补丁（[patches/series](../../patches/series)，series key `f309e1e4d0d6`）
- **参考规范**：[docs/08-karto-engine-spec.md](../08-karto-engine-spec.md)（第 3 节 E4、第 5 节兼容性标注规则）、[docs/05-decision-log.md](../05-decision-log.md)（D-012 / D-015 / D-016）
- **结论**：**闸门 GE4 达成**。全部 39 份 Switch 2 Profile 与 Android 39 位 VA / Monolith 60 GB 动态分配器通过边界审计与 C 单元测试；`gfx_vk_mesh`、`gfx_vk_meshemu`、全部内置着色器与运行期 SPIR-V 重写器实现 **206/206（100%）** 离线 `spirv-val` 通过（修复 4 项真实 `spirv-val` 缺陷）；macOS 与 Windows 11 双端启动器已零漂移接入 [design/profiles_index.json](../../design/profiles_index.json) 并严格按四档分层展示兼容徽章；五大验证门禁全绿。

> [!IMPORTANT]
> **诚实边界声明（Switch 2 无实机结论）**：本阶段未对自有未验证 Switch 2 游戏做 Android / Windows / iOS 实机试玩，因此**不撰写任何 Switch 2 实机可玩结论**。全部 39 款 Switch 2 Profile 在 [design/profiles_index.json](../../design/profiles_index.json) 与双端启动器中均如实标注为 Mac `nxnative Profile`、Android / Windows / iOS `Profile 已收录 · 本平台未验证`，没有任何 Switch 2 作品被提升为「已实测可玩」。

---

## 1. Switch 2 Profile（39/39）与 Android 39 位虚拟地址空间 / Monolith 60 GB 分配器验证

### 1.1 全量 Profile 边界与 39 位 VA 预算审计（[tools/verify_profiles.py](../../tools/verify_profiles.py)）

对 `wufulin/karto-engine` 全部 **550 份** `game.tsv`（Switch 1 `511` 份、Switch 2 `39` 份、多程序 `10` 份、`patches.py` `92` 份）执行三目标（`apple` / `android` / `x64`）头文件生成、`nso_asm` 改写器校验、`gen_x64_adapters.py` 适配器生成，以及新增的 **Switch 2 Android 39 位 VA 与 Monolith 60 GB 专项校验**：

| 检查项 | 实测结果 |
|---|---|
| 全量 `game.tsv` 三目标生成（`apple` / `android` / `x64`） | **550 / 550**（0 失败） |
| `patch_nso.py` / `nso_asm.py` 多目标与 `gen_x64_adapters.py` | **全部通过** |
| Switch 2 Profile 边界与 4 KiB / 16 KiB 页对齐检查 | **39 / 39** 通过（0 违例） |
| Switch 2 `app_pool` 配置一致性 | 39 / 39 均为 `0x240000000`（9.00 GiB） |
| Switch 2 `mem_alias` 分布（39 款） | `0.25 GiB`×7、`4.0 GiB`×1、`4.375 GiB`×16、`8.0 GiB`×1、`12.0 GiB`×1、`16.0 GiB`×4、`20.0 GiB`×1、`34.0 GiB`×1、`36.0 GiB`×1、`40.0 GiB`×5、`64.0 GiB`×1 |
| Android 原生 Switch 2 保留块（256 MiB 前导 + 9 GiB 堆上限 + 2 GiB 栈 + 128 GiB alias + 32 MiB 对齐垫片） | **`139.28 GiB`**（占 39 位 VA `512 GiB` 的 27.2%） |
| Android 阶梯回退至 Profile 底线（`mem_alias`）后的保留块范围 | **`11.53 GiB – 75.28 GiB`**（均远低于 512 GiB） |
| 命中 Monolith 60 GB 动态分配器的 Switch 2 Profile | **4 款**：`0400453019AA8001`、`040074F013262001`、`0400E95004038001`（双容器、`mem_alias = 34 GiB`）、`0400FF500E34A001` |

### 1.2 定位并修复 Android 39 位 VA 碎片化缺陷（补丁 0001）

- **问题根因**：在 `dm/host/dm.h` 与 `dm/host/hle_svc.c` 中，原先仅 `TARGET_OS_IPHONE` 具备虚拟地址空间探测与回退逻辑；在 `DM_ANDROID` 环境下，Switch 2（`dm_sdk_ounce() == 1`）无条件向内核一次性请求 `128 GiB` alias（总连续块 `139.28 GiB`）。在 39 位内核（`512 GiB` 用户态 VA 与 ART、Scudo、ASLR、Vulkan 驱动及 NSO 模块共享）碎片化场景下，单次 `mmap(PROT_NONE)` 失败会直接触发 `die()` 中止启动，或挤压 Vulkan 驱动剩余 VA。
- **修复方案**（[patches/android/0001-mem-android-39bit-va-stepdown-for-switch2-and-monolith.patch](../../patches/android/0001-mem-android-39bit-va-stepdown-for-switch2-and-monolith.patch)）：
  - 在 `dm/host/hle_svc.c` 新增 `android_alias_stepdown_allowed()` 与 `reserve_guest_as_android()`：当未显式指定 `DM_ALIAS_SIZE` 且默认 alias 大于 Profile 底线 `DM_GAME_MEM_ALIAS` 时，按严格递减档位 **`128 GiB → 64 GiB → 34 GiB → 16 GiB → DM_GAME_MEM_ALIAS`** 探测连续 VA；高于底线的档位额外验证并裁切 **`16 GiB`** 连续 VA 余量（`ANDROID_VA_HEADROOM`）以保护 Vulkan / ART 空间，回退到底线档位时直接申请以最大化兼容。
  - 若用户显式设置 `DM_ALIAS_SIZE`，严格尊重用户配置，不静默降档。
- **Monolith 60 GB 动态分配器（`OBS_MONOLITH_REGION` / `monolith_region()`）各档位容器实测计算**：

| Android 实际分配 alias 档位 | `alias_room()` 可用空间 | 单容器（XC3 / XCX / XCDE SW2） | 双容器（XC2 SW2 `0400E95004038001`，底线 34 GiB） | 是否大于 `4.25 GiB` 首区与 `9.00 GiB` 应用池 |
|---|---|---|---|---|
| **128 GiB**（无碎片） | `127.69 GiB` | `60.00 GiB`（原生 `0xf00000000`） | `60.00 GiB × 2`（原生） | 是（0 `[RED]`） |
| **64 GiB**（轻度碎片） | `63.69 GiB` | `60.00 GiB`（原生 `0xf00000000`） | `31.84 GiB × 2`（`0x7f6000000`） | 是（0 `[RED]`） |
| **34 GiB**（中度碎片） | `33.69 GiB` | `33.69 GiB`（`0x86c000000`） | `16.84 GiB × 2`（`0x436000000`） | 是（0 `[RED]`） |
| **16 GiB**（重度碎片） | `15.69 GiB` | `15.69 GiB`（`0x3ec000000`） | 不适用（Profile 底线保护为 34 GiB） | 是（0 `[RED]`） |

- **回归测试**：在 `dm/host/tests/t_svc_memory.c` 新增 `android_39bit_va_stepdown()` 与 `monolith_region_gate()` 64 GiB 双容器分支测试，已通过全套 `make -C engine/dm/host/tests GAME=0400E95004038001 memory`（含 UBSan、ASan 16K 页与 `t_svc_memory_android --android-heap`），并纳入 `tools/tests/test_phase_e4_switch2_compat.py` 自动编译执行。

---

## 2. `gfx_vk_mesh` 与 `gfx_vk_meshemu` 着色器全量 `spirv-val` 离线校验

### 2.1 自动化校验工具与覆盖范围（[tools/verify_mesh_shaders.py](../../tools/verify_mesh_shaders.py)）

使用宿主机 `glslangValidator`、`spirv-as`、`spirv-val` 与 `clang`（编译引擎真实 C 头文件与 `spv_perprim`/`spv_drop_inputs`）在 Phase E2 新管线特性组合下执行全量离线校验：

| 校验类别 | 通过 / 总数 | 覆盖明细 |
|---|---|---|
| 引擎内置着色器（`dm/android/shaders/`） | **15 / 15（100%）** | 全部 12 份 GLSL 源码（`bc2astc.comp`、`bc_decode.comp`、`clear.{vert,frag}`、`ds_copy*.{vert,frag}`、`gmem_*.comp`、`meshlaunch.comp`、`upscale_square.comp`）+ 3 份预编译二进制词数组（`clear_vert.inc`、`clear_frag.inc`、`meshlaunch_comp.inc`），均通过 `vulkan1.1` 与 `vulkan1.3` 双环境校验 |
| `gfx_vk_mesh` 样本矩阵 | **54 / 54（100%）** | `spv_mesh.py` TaskEXT（SPIR-V 1.3/1.4 × 含/不含已有内置变量）、MeshEXT（`task`×`prim`×点/线/三角×`psiz`×`gl` 深度变体×含/不含已有内置变量、含 `BufferBlock` SSBO 与 `sblen` c27 UBO），以及 C 端 `spv_drop_inputs` + `spv_perprim`（SPIR-V 1.4 `PerPrimitiveEXT`）+ `spv_bind_remap` 片段着色器变体 |
| `gfx_vk_meshemu` 样本矩阵 | **56 / 56（100%）** | `spv_meshemu.py` Task/Mesh 计算模拟（SPIR-V 1.3 & 1.4、`direct=False/True`、`pack=1/2`、含 ballot/shuffle/ltmask 与 `sblen` c27）+ 直通顶点着色器 `.pvs.spv` / `.pvs.z.spv`（点/线/三角、`psiz`、逐图元角点展开，`vulkan1.1` & `vulkan1.3`） |
| 运行期 C SPIR-V 重写器（mesh/meshemu 输出再重写） | **81 / 81（100%）** | `spv_tgspill.h`（1.3 & 1.4）、`spv_wg32.h`（subgroup=8/16，1.3 & 1.4）、`spv_wg32 → spv_tgspill` 串联、`spv_wide.h`、`spv_limits.h`、`spv_bind.h`、`spv_readonly.h`（Mali 无 vertex stores）、`spv_vsinit.h` |
| **SPIR-V 离线校验合计** | **206 / 206（100%）** | **0 条 `spirv-val` 报错** |
| Phase E2 管线集成不变量审计 | **9 / 9（100%）** | `VK_KHR_dynamic_rendering`（`rp_prepare_(0)`/`rp_start`/`rp_end`）、`VK_KHR_push_descriptor`（`push_desc_emit`）、`EDS1/2/3`（`draw_dyn_state(..., is_mesh)` 区分 mesh 与 meshemu）、`GPL`（`use_gpl = ... && !mesh` 保持原生 mesh 单体管线、meshemu 兼容 4 段 GPL）、`DMSH_SBLEN_BANK` c27（`CB_MAX = 22`） |

### 2.2 本轮校验定位并修复的 4 项真实 `spirv-val` 缺陷（补丁 0002）

见 [patches/android/0002-vk-fix-spirv-1-4-mesh-meshemu-tgspill-wg32-validation.patch](../../patches/android/0002-vk-fix-spirv-1-4-mesh-meshemu-tgspill-wg32-validation.patch)：

1. **`dm/android/tools/spv_mesh.py`**：当被包装的 Task / Mesh 计算内核自身已声明 `BuiltIn LocalInvocationIndex` 或 `BuiltIn WorkgroupId` 输入变量时，原代码无条件追加第二个同类 `BuiltIn` 输入变量，触发 `spirv-val` 报错 `[VUID-StandaloneSpirv-OpEntryPoint-09658] OpEntryPoint contains duplicate input variables`。修复为复用已有内置变量（与 `spv_meshemu.py` 的 `_builtin()` 行为一致）。
2. **`dm/android/tools/spv_meshemu.py`**：`_buffer()` 在输入模块为 SPIR-V 1.4 时仍生成已废弃的 `OpDecorate BufferBlock` + `StorageClass Uniform`，触发 `spirv-val --target-env vulkan1.3` 报错 `operand BufferBlock(3) requires SPIR-V version 1.3 or earlier`。修复为在 `m.hdr[1] >= VERSION_1_4` 时改用 `Block` + `StorageBuffer`。
3. **`dm/android/spv_tgspill.h`**：对 SPIR-V 1.4 计算模块执行共享内存溢出重写时，新声明的全局 `spill`（`StorageBuffer`）与 `base`（`Private`）变量未加入 `OpEntryPoint` 接口列表，导致 `spirv-val` 拒收。修复为在 `w[1] >= 0x00010400u` 时追加 `spill` 与 `base`。
4. **`dm/android/spv_wg32.h`**：对 SPIR-V 1.4 计算模块执行宽工作组 32-lane 模拟重写时，新声明的全局 `sh`（`Workgroup`）与 `mv[0..4]`（`Private`）变量未加入 `OpEntryPoint` 接口列表，导致 `spirv-val` 拒收。修复为在 `w[1] >= 0x00010400u` 时一并追加至 `OpEntryPoint`。

---

## 3. macOS 与 Windows 11 双端启动器兼容徽章接入

### 3.1 单一真源与零漂移机制

- **权威数据源**：[design/profiles_index.json](../../design/profiles_index.json)（由 [tools/generate_profiles_index.py](../../tools/generate_profiles_index.py) 基于引擎 `game.tsv` + [design/verified_games.json](../../design/verified_games.json) 生成，当前收录 `550` 份 Profile：`511` Switch 1 + `39` Switch 2；已实测留档计数按平台独立统计：Mac `2`、Android `2`、Windows `1`、iOS `1`）。
- **四档分层徽章（严格按 [08 文档第 5 节](../08-karto-engine-spec.md)）**：
  1. **`已实测可玩`**（`verified_playable`）：仅当该平台在 `design/verified_games.json` 具备 `docs/reviews/` 实测报告时显示，附带实测设备与留档说明；
  2. **`Profile 已收录 · 本平台未验证`**（`profile_unverified`）：Android / Windows / iOS 命中 `game.tsv` 但该平台无实机留档报告（中性灰样式，绝不使用绿色可玩标识）；
  3. **`nxnative Profile`**（`nxnative_profile`）：Mac 命中 `game.tsv` 但无本机实测留档；
  4. **`通用模式`**（`generic_mode`）：未命中任何 Profile，以琥珀色告警样式展示并附带兼容风险提示。
- **反夸大红线**：双端启动器界面与摘要提示中明确区分「收录 Profile 数」与「已实测可玩数」，绝不将 `550` 份 Profile 宣传或展示为可玩数量。

### 3.2 macOS 启动器改动（`frontend/`，SwiftPM 四层严守，单文件均 `< 800` 行）

- **`KartoCore`（仅依赖 Foundation）**：新增 [CompatibilityCatalog.swift](../../frontend/Sources/KartoCore/CompatibilityCatalog.swift) 并通过 `Package.swift` 打包离线资源 [frontend/Sources/KartoCore/Resources/profiles_index.json](../../frontend/Sources/KartoCore/Resources/profiles_index.json)（安全解析可重定位 `.app/Contents/Resources/Karto_KartoCore.bundle`，由 `ci_check.py` 与 `generate_profiles_index.py --check` 强制字节级零漂移）；更新 [EngineCatalog.swift](../../frontend/Sources/KartoCore/EngineCatalog.swift) 取消旧 `README.md` 字符串抓取，全部收口到 `CompatibilityCatalog`。
- **`KartoModel`（`@MainActor`，零 SwiftUI/AppKit）**：[LibraryStore.swift](../../frontend/Sources/KartoModel/LibraryStore.swift) 在 `GameCatalogEntry` 暴露 `compatibilityBadge(for:)` 及四端只读属性，并在加载/刷新时自动覆盖历史旧徽章缓存。
- **`KartoLauncher`**：新增 [CompatibilityBadgeViews.swift](../../frontend/Sources/KartoLauncher/CompatibilityBadgeViews.swift)，接入折境首页（[FoldHero.swift](../../frontend/Sources/KartoLauncher/FoldHero.swift)）、游戏库总览卡片（[FoldLibraryView.swift](../../frontend/Sources/KartoLauncher/FoldLibraryView.swift)）、出包页四张平台卡与通用模式风险横幅（[ExportView.swift](../../frontend/Sources/KartoLauncher/ExportView.swift)）以及引擎抽屉平台兼容性明细与诚实说明脚注（[ExportEngineDrawerView.swift](../../frontend/Sources/KartoLauncher/ExportEngineDrawerView.swift)）。
- **新增测试**：[PhaseE4CompatibilityTests.swift](../../frontend/Tests/KartoCoreTests/PhaseE4CompatibilityTests.swift)、[PhaseE4CompatibilityModelTests.swift](../../frontend/Tests/KartoModelTests/PhaseE4CompatibilityModelTests.swift)。

### 3.3 Windows 11 启动器改动（`windows/`，纯 Rust + 零外网离线 UI，单文件均 `< 800` 行）

- **`karto-core`**：新增 [compat.rs](../../windows/crates/karto-core/src/compat.rs) 通过 `include_str!("../../../../design/profiles_index.json")` 编译期零漂移内嵌目录，提供 `summary()`、`badge_for()` 与四端 `matrix_for()`（含 4 项单元测试）；[catalog.rs](../../windows/crates/karto-core/src/catalog.rs) 移除早期硬编码字符串，加载与归组时自动从 `compat` 刷新四端徽章并保持与 macOS `catalog.json` 向下兼容。
- **`karto-core-cli` & Tauri IPC**：新增 `karto-core-cli compat <TID>` / `compat-summary` 子命令，[commands.rs](../../windows/src-tauri/src/commands.rs) 在 `AppSnapshot` 暴露 `compatibilitySummary` 并注册 `compatibility_for_game` IPC 命令。
- **离线 UI（`windows/ui/`）**：更新 [bridge.js](../../windows/ui/bridge.js)（清理旧示例中的「droidplay 可玩」不实标注，全部对齐 `profiles_index.json` 四档）、[views.js](../../windows/ui/views.js) 与 [styles.css](../../windows/ui/styles.css)，在 Home Hero、侧边信息卡、出包页四张平台卡、通用模式风险横幅与引擎抽屉中完整呈现分平台兼容徽章与政策说明；保持零 `http://`/`https://` 外网引用并通过 `node --check` 语法检查。

---

## 4. 全量验证门禁结果

| 门禁命令 | 结果 | 关键产出 |
|---|---|---|
| `python3 -B tools/ci_check.py` | **PASSED** | 含 `profiles_index.json` ↔ `KartoCore` 零漂移校验、`verified_games.json` 报告存在性、品牌隔离、Swift/Rust `< 800` 行与四层边界、离线 UI、文档断链 |
| `python3 -B tools/engine.py check` | **PASSED** | 2 项 E4 MIT 热修补丁在 `wufulin/karto-engine@c3396c3a2edb` 上干净应用（key `f309e1e4d0d6`） |
| `python3 -B -m unittest discover -s tools/tests -v` | **PASSED** | **33 / 33** 全部通过（含新增 [test_phase_e4_switch2_compat.py](../../tools/tests/test_phase_e4_switch2_compat.py)：39 款 Switch 2 39 位 VA + C `t_svc_memory_android` + 206/206 `spirv-val` + 双端徽章一致） |
| `swift test --package-path frontend` | **PASSED** | `KartoCoreTests`（38 项，2 项实机跳过）、`KartoModelTests`（21 项，1 项实机跳过）、`KartoLauncherTests`（15 项，1 项实机跳过）全部 0 失败 |
| `cargo test --manifest-path windows/Cargo.toml -p karto-core -p karto-core-cli` | **PASSED** | **36 / 36** 全部通过（含 4 项 `compat` 四档与 Switch 2 边界测试） |
| `python3 -B tools/verify_profiles.py --engine engine` | **PASSED** | 550/550 三目标全过 + 39/39 Switch 2 Android 39 位 VA & 4 款 Monolith 60 GB 校验全过 |
| `python3 -B tools/verify_mesh_shaders.py --engine engine` | **PASSED** | **206 / 206**（100%）`spirv-val` 通过 + 9/9 E2 管线不变量通过 |
| `make -C engine/dm/host/tests GAME=0400E95004038001 memory` | **PASSED** | 全套 8 组主机/Ounce/16K ASan/Android 内存 SVC 与 39 位 VA / Monolith 回归通过 |

---

## 5. 遗留项与后续推进

1. **热修补丁上收**：当前 2 项 E4 引擎修复已按 [patches/README.md](../../patches/README.md) 规范以临时热修形式暂存于 `patches/android/`；后续推送至 `wufulin/karto-engine` 主干后，仅需前移 `.upstream-ref` 并清空 `patches/series`，同时向 `droidplay-core` / `nxnative` 提交上游 PR。
2. **实机回归收口**：待 Windows 11 x64（RTX 4060）测试机恢复上线后补测 E0a / E0b / E2 回归；待获得自有 Adreno 设备与 Switch 2 游戏后，再按同样实测留档标准追加 `design/verified_games.json`。
