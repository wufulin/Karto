# 04 · Windows 11 端方案（仅 x86-64）

> **支持范围**：仅支持 **Windows 11 x64**，不支持 Windows on Arm（[05-decision-log.md](05-decision-log.md) D-008）。  
> **状态**：已落地（`v0.5.0+`）。Windows 通用引擎按 [D-011](05-decision-log.md) 收敛为四端同源 **`droidplay-x64`**，辅以单作特调 `totk-pc-recomp` / `mkw-recomp`（早期候选 `kirikae` 已彻底退役移除）。按 [D-016](05-decision-log.md)，四端同源通用宿主已原生并入自有 MIT 仓库 [`wufulin/karto-engine`](https://github.com/wufulin/karto-engine)（内部引擎 ID `droidplay-x64` 保持兼容）。  
> **关联文档**：Windows 启动器架构与核验手册见 [06-windows-w1-design.md](06-windows-w1-design.md)；`droidplay-x64` 宿主架构见 [07-windows-w2-x64-host-design.md](07-windows-w2-x64-host-design.md)；实机报告见 [phase-w2-droidplay-x64-report.md](reviews/phase-w2-droidplay-x64-report.md) 与 [phase-w3-save-migration-report.md](reviews/phase-w3-save-migration-report.md)。

---

## 1. 为什么 Windows x64 需要重编译

ARM64 三端（macOS / iOS / Android）原生执行游戏自身的 ARM64 指令，构建期只需改写操作系统不允许的少数指令。x86-64 处理器无法直接执行 ARM64 指令，Windows x64 也不提供 ARM64 模拟，因此游戏代码必须被重编译为 x86-64：

| 方式 | 说明 | 代价 |
|---|---|---|
| **运行时 JIT** | 运行时按基本块将 ARM64 动态翻译为 x86-64 并缓存（如 `dynarmic`） | 首次执行代码有翻译开销；易于与现有 C 版 HLE 与 Profile 共享同一套宿主代码 |
| **AOT 静态重编译** | 构建期将 ARM64 函数翻译为 C 或 x86-64 机器码并链接为 `.exe` | 构建耗时与磁盘占用大；适合单作深度特调 |

跨架构正确性核心要点：独占访存（`ldxr`/`stxr` 映射为 `cmpxchg` + 独占监视器）、FPCR 舍入/FTZ/NaN 语义、NEON → SSE/AVX 映射，以及 x86 TSO 内存模型。

---

## 2. 引擎架构与许可证边界

| 引擎 | 类型 | 许可证 | 状态与定位 | 存档与资产复用 |
|---|---|---|---|---|
| **`droidplay-x64`**（默认通用 · [07 宿主设计](07-windows-w2-x64-host-design.md)） | 运行时 JIT（`lioncash/dynarmic` A64→x64 + 自动生成 AAPCS64 适配器） | 引擎 MIT + `dynarmic` 0BSD + Boost BSL-1.0 | **默认四端同源通用引擎**。复用 `karto-engine` 的 `dm/host` HLE、游戏 Profile 目录（[profiles_index.json](../design/profiles_index.json)）、`build-seeds`、`gfx_vk.c` Vulkan 回放、WASAPI 音频与 XInput；支持 Switch 1 / Switch 2 与完整更新/DLC | **四端同源**：直接共用 `DM_SAVE`（`saves/<TID>/save`）与 Mac / Android / iOS 互通 |
| **[valentderah/totk-pc-recomp](https://github.com/valentderah/totk-pc-recomp)** | 单作 AOT（《王国之泪》1.1.0 / 1.2.1 / 1.4.3） | MIT | 单作特调（仅匹配 `0100F2C0115B6000` 显示），支持 DLSS / FSR / 超宽屏 / Mod | 独立便携布局 `profile\save\<32位UID>\`；支持通过存档中心导入导出通用 ZIP |
| **[adriadam10/mkw-recomp](https://github.com/adriadam10/mkw-recomp)** | 单作 AOT（Switch 2，1.0.0 / 1.8.0 / 1.9.0，NVN2→Vulkan） | MIT（构建期按 NVIDIA 许可由引擎自行下载 `nvdisasm`/`ptxas`） | 单作特调（仅匹配 `0400C3F00006E000` 显示）；RTX 4060 已核验 `VK_EXT_mesh_shader=true`，因缺自有 Switch 2 测试包保持未测 | 独立目录，支持通用 ZIP 迁移 |
| `dkb-pc-recomp`、`ssbu-recomp`、`smo-recomp`、`switch2-recomp` | 单作或通用 | **GPL-3.0** | **禁止拷贝代码、禁止随包分发**；仅可作为外部程序由用户自行获取 | — |
| `Switch2RECOMP`、`LASRecomp`、`cruisn-blast-recomp` | — | **AGPL-3.0** 或无许可证 | **禁止集成** | — |

> **历史决策说明（[D-011](05-decision-log.md)）**：早期评估的通用 AOT 候选 `Cor3Duo/kirikae` 因仅支持 Switch 1 纯本体、依赖 Rust/MSVC 与多轮 PGO 且与四端不共享 HLE/存档，已从代码、工具链探针与 UI 中彻底移除。

---

## 3. RTX 4060 实机验证基线摘要

> 测试环境：Windows 11 x64，NVIDIA GeForce RTX 4060 Laptop GPU（Vulkan 1.3.278，驱动 555.97，31.63 GiB RAM）。所有数字均来自实机日志，未测项如实标注。

| 引擎 | 样本与版本 | 构建耗时与空间 | 实机运行实测 | 存档布局与状态 |
|---|---|---|---|---|
| **`droidplay-x64`**（v0.5.0 基线，详录见 [W2 报告](reviews/phase-w2-droidplay-x64-report.md)） | 《宝可梦 剑》v1.3.2 + 2 DLC（`0100ABF008968000`） | 编译打包约 `40 s`，产物 EXE `14.36 MiB` | `1920×1080` 锁稳 **`30.0 FPS`**（p50 `33.35 ms`），GPU `3.63–11.65 ms`（热缓存 `1.79 ms`），`143` 条管线 0 失败，WASAPI `0 underrun` | 共用 `DM_SAVE`，已完成 Mac ↔ Win11 双向读档（[W3 报告](reviews/phase-w3-save-migration-report.md)）；待在最新 `karto-engine` 上复测 |
| **`totk-pc-recomp`** `v0.5.3-rc1`（单作特调） | 《王国之泪》v1.4.3（本体 + 更新双 `.nsz`，`0100F2C0115B6000`） | 总耗时 **`1,841.54 s`**（含 `.nsz` 解包 `112.6 s`、离线转译 `46,671` 着色器 `491.9 s`、DLSS `310.9.1` `117.9 s`）；不含原 `.nsz` 峰值 **`49.52 GiB`**（成品目录 `18.92 GiB`，`totk.exe` `224.94 MiB`） | `1920×1200`（16:10），`5.48 s` 启动，60 s 试跑 **`2,935` 帧（均帧 `52.1 fps`，1% low `41.2 fps`）**，`302` 条 GPL 管线 0 失败，显存峰值 `2,406 MiB` | 便携式 `<install_dir>\profile\save\<32位UID>\` + `profile\save-backup\`（与原生 Switch 存档一致）；UI 预检对 `.nsz` 输入按 `52 GiB` 峰值提示空间 |
| **`mkw-recomp`** | Switch 2（`0400C3F00006E000`） | 未测 | 未测（已核验 RTX 4060 `VK_EXT_mesh_shader=true`） | 缺自有 Switch 2 测试包，诚实保持未测 |

---

## 4. Windows 启动器概览（详案见 [06-windows-w1-design.md](06-windows-w1-design.md)）

| 项 | 现行实现 |
|---|---|
| 目标能力 | 本机构建 Windows 11 x64 `.exe` 与免 JDK Android 独立 APK（`mkapk`/`apksign` + `adb` 安装），**无需 Mac** |
| 技术栈（[D-009](05-decision-log.md)） | **Tauri 2 + 纯 Rust 跨平台核心层 `windows/crates/karto-core` + 系统 WebView2 + 零打包离线前端 `windows/ui/`**；与 macOS 共用 `design/tokens.json` 与折页交互规范（[02-ui-ux-design-spec.md](02-ui-ux-design-spec.md)） |
| 运行期工具链探测 | 拒绝 Windows on Arm（D-008）、Vulkan 1.3 与独显优先校验；`droidplay-x64` 使用便携式 `llvm-mingw` + `dynarmic`（0BSD）+ `glslc`；Android 端使用 Python 3.12+、.NET SDK 10、NDK、CMake、`adb` 与 Git `openssl.exe`（免 JDK 与 `build-tools`，退役 `kirikae` 后用户运行出包不再需要 Rust / MSVC） |
| 产物与隔离 | 数据根目录 `%LOCALAPPDATA%\Karto\`（可通过 `KARTO_DATA_DIR` 覆盖），产物位于 `exports\windows\<Game>\` 与 `exports\android\<TID>\`；仅限自用，不提供分发入口 |

---

## 5. 当前已知局限与风险

1. **`karto-engine` 最新基线待 Windows 实机复测**：`E0a` / `E0b` / `E2`（含 `DM_VK_GPL=auto` `fastLinking=1` 路径）待 Windows 11 x64（RTX 4060）测试机上线后补测闭环（见 [03-implementation-plan.md](03-implementation-plan.md)）。
2. **单作特调的磁盘与构建开销**：`totk-pc-recomp` 使用 `.nsz` 输入时实测构建峰值达 `49.52 GiB`（约 30 分钟），须在预检阶段诚实提示磁盘余量。
3. **Switch 2 `mkw-recomp` 待补测**：硬件扩展已满足，但无自有测试资产前保持未测状态。
4. **严格遵守 MIT 许可证边界**：拒绝合入任何 GPL / AGPL / 无许可证重编译项目代码。
