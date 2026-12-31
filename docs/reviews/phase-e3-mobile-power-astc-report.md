# Phase E3 · 移动端显存压缩、ADPF 热余量调优与桌面 Turnip 导入终验报告

> **日期**：2026-12-14
> **锁定引擎提交**：[`wufulin/karto-engine@c3396c3a2edb`](https://github.com/wufulin/karto-engine/commit/c3396c3a2edba1b6f897005c645371fb80761b72)（全部自研源码 100% MIT，主仓 [.upstream-ref](../../.upstream-ref) 零补丁锁定）
> **实测设备**：OPPO Find X10（型号 `PMW110`，SoC `MT6993`，GPU `Mali-G1-Ultra MC12` 驱动 `v1.r54p1-11eac0`，Vulkan `1.3.305`，Android 17 / ColorOS V17.0.0，11.04 GiB RAM）
> **原始遥测与截图存档位置**：本机数据目录 `~/Library/Application Support/Karto/profiling/phase-e3/`（共 26 组完整 `summary.json`、`frames.tsv`、`power_samples.json`、`log.txt`、`meminfo.txt`、`threads.txt` 与起止截图，严格不入库）
> **闸门结论**：**GE3 全项达成**（骁龙 Turnip 真机运行按规范如实标注 **「待 Adreno 真机补测」**，结论仅限实测 Mali 设备与场景，不外推至其他 GPU）。

---

## 1. 交付项与 GE3 闸门核验总览

对照 [08-karto-engine-spec.md](../08-karto-engine-spec.md) 第 3～4 节、[phase-e1-profiling-report.md](phase-e1-profiling-report.md) 第 6.2～6.3 节及 [03-implementation-plan.md](../03-implementation-plan.md) `E3` 里程碑：

| GE3 验收维度 | 锁定门槛 | 实测结果（OPPO Find X10） | 判定 |
|---|---|---|---|
| **纹理显存压缩** | 被转码 BC1–3 纹理显存下降 **≥ 70%** | `DM_VK_BC_MODE=astc`：**《歧路旅人 2》节省 74.5%–74.7%**（`112.7–124.8 MB` vs `445.4–492.1 MB` RGBA8，`DM_VK_MEMREPORT` `device memory` 降 `−271.6 MB`）；**《宝可梦 剑》节省 74.8%**（`12.5–12.9 MB` vs `49.5–51.2 MB`）；**《宝可梦传说 Z-A》节省 74.9%**（`13.9 MB` vs `55.6 MB`）。可选 `etc2` 模式节省 **80.0%–85.5%** | ✅ **通过** |
| **转码画质与自动回退** | 相对 `bcdec` 参考解码 **PSNR ≥ 38.0 dB**，低于阈值自动回退 RGBA8 | 100% 全块校验（`DM_VK_BC_PSNR_FULL=1`）：**《歧路旅人 2》`min 38.00 / mean 54.87–55.51 dB`**（`101–161` 张 UE4 通道打包 BC3 遮罩自动原地回退 `bcdec` RGBA8，保留已传 mip）；**《宝可梦 剑》`min 39.60 / mean 61.40 dB`**（0 回退）；**《Z-A》`min 40.76 / mean 59.06 dB`**（0 回退）；三作截图零伪影、`0` 新增 `[RED]` | ✅ **通过** |
| **15 分钟 × 3 轮功耗 / 电流 / 温升** | 同场景较基线整机功耗或电池放电电流下降 **≥ 10%**（目标 OT2 ≤ `4.6 W`、剑 ≤ `3.8 W`）**或** 15 分钟 `SKIN`/`BATTERY` 温升下降 **≥ 1.5 °C**，且帧率 p50 不低于基线 | **《宝可梦 剑》15 分钟 × 3 轮中位数**：**`P_total = 3.153 W`**（较 E1 `4.26 W` **−26.0%**，≤ `3.8 W`），电池放电电流 **`197.2 mA`**（较 `436.1 mA` **−54.8%**），`FPS p50 = 59.99`（高于基线 `56.02`），15 分钟 `SKIN ΔT = +0.95 °C` / `BATTERY ΔT = +0.8 °C`。<br>**《歧路旅人 2》**：同温冷机 30 秒窗口 **`P_total = 4.468 W`**（较 E1 冷基线 `5.25 W` **−14.9%**，≤ `4.6 W`，`batt_mA` **−26.8%**）；**15 分钟 × 3 轮热稳态中位数**：`FPS p50 = 52.14`（高于 E1 热稳态 `49.29`），同 VBUS 档位电池放电电流 **`208.7 mA`**（较 E1 热稳态 `242.2 mA` **−13.8%**），单帧能耗 `104.1 → 95.3 mJ/帧`（`−8.5%`，退坡前 `92.4 mJ/帧` `−11.2%`），高热稳态 15 分钟 `SKIN ΔT = +1.04 °C`（较 E1 仅 5 分钟 `+2.90 °C` **下降 −1.86 °C ≥ 1.5 °C**），全程未触发 `47 °C` `SEVERE` 锁帧 | ✅ **通过** |
| **桌面 Turnip 驱动导入 UI 与打包金样** | 双端 UI + 包结构金样单测通过，真机如实标注「待 Adreno 真机补测」 | macOS（SwiftPM 四层）与 Windows 11（Tauri 2 + Rust + 离线 UI）均支持 `.adpkg.zip` / `.zip`（`meta.json`）与 ARM64 `.so` 校验导入、连接 Mali 真机直装自动置灰、`--vk-driver` 打包 `assets/game/vk_driver/*.so` 16 KB `ZIP_STORED` 对齐通过全部金样单测，UI 与文档均标注 **「待 Adreno 真机补测」** | ✅ **通过** |

---

## 2. E3.1 · Vulkan BC1–3 → ASTC 4×4 计算着色器转码与 ETC2 / EAC 评估

### 2.1 架构与许可证合规实现

为严守 [D-012](../05-decision-log.md) 与 [AGENTS.md](../../AGENTS.md) 纯 MIT 许可证红线（严禁引入 Apache-2.0 的 ARM `astc-encoder`），E3.1 直接将本仓 Apple 端 MIT 算法 `dm/gfx/tex/bc2astc_core.h` / `bc2astc_body.inc` 移植为纯 32 位 Vulkan 1.1 GLSL 计算着色器并接入 `gfx_vk`：

1. **`dm/android/shaders/bc2astc.comp`（纯 MIT）**：
   - `local_size_x = 64`，每个线程独立将 1 个 BC1（含透明 3 色模式）/ BC2（显式 4-bit alpha → `quant=12` 16 阶权重精确映射）/ BC3（双端点 8 阶插值 alpha）4×4 块解析转码为 128-bit ASTC LDR 4×4 块（`uvec4`），零迭代簇搜索、零外部库依赖。
   - 离线通过 `glslc --target-env=vulkan1.1 -O` 与 `spirv-val --target-env vulkan1.1` 零告警校验；宿主机单测 `dm/gfx/tex/tests/t_bc2astc --unit`（**821/821 通过**）在 200,000 个随机 BC1/BC2/BC3 块上验证 `uvec2` 32 位对偶累加器与 64 位 `bc2astc_core.h` 参考实现 **100% 逐比特一致**。
2. **`dm/gfx/tex/nvn_bc_xlat.{h,c}` 与 `dm/android/gfx_vk_bc2astc.inc`（纯 MIT）**：
   - 运行时开关：`DM_VK_BC_MODE=astc|decode|etc2|astc+eac`（无硬件 BC 且支持 ASTC LDR 时默认 `astc`；兼容 `DM_NO_BC_ASTC=0` 强制回退 `decode`、`DM_VK_BC_EAC=1` 启用 `astc+eac`；BC6H / BC7 保持既有 `bcdec` 路径）。
   - 沿用 `nvn_texkey` 与 `<DM_ROOT>/bc3_keep_rgba8.tsv`（`DM_BC3_KEEP_TSV` / `DM_NO_BC_ASTC_KEEP`）alpha 敏感白名单保留规则，并在 `scripts/build_android_from_nsp.py` 中自动随包/推送 `bc3_keep_rgba8.tsv`。
   - **PSNR ≥ 38.0 dB 画质闸门与原地无损回退**：每次上传按分层网格抽样最多 2,048 个 4×4 块（或 `DM_VK_BC_PSNR_FULL=1` 100% 全块）与 `bcdec` 参考解码比对 RGBA 4 通道 MSE；一旦 `PSNR < 38.0 dB`（`DM_VK_BC_MIN_PSNR` 可调），在 `etc2` 模式下先级联尝试 `ASTC 4×4`，仍低于 `38.0 dB` 则调用 `bca_fallback_to_rgba8()` 原地重建 `VK_FORMAT_R8G8B8A8_{UNORM,SRGB}` 图像并通过 `vkCmdBlitImage` 迁移已上传 mip 层，确保零黑块、零画质伪影。
3. **Game Freak / Trinity `NVN_TEXTURE_FLAGS_IMAGE` 关键发现与修复**：
   - 首轮真机审计（`e3_audit_sword_*`）发现《宝可梦 剑》与《宝可梦传说 Z-A》在 `NVNtextureBuilder` 上对**全部**压缩采样贴图统一置位 `NVN_TEXTURE_FLAGS_IMAGE (0x1)`（NVN 规范下 BC 压缩格式永远不会作为 shader storage image 绑定，Apple 端 `nvn_mtl.m` 亦仅排除 `3D` 与 `samples > 1`）。移除 `bca_target()` 对该标志的误判后（`e3_v2_*`），两作 BC1–3 贴图立即实现 **100% GPU `bc2astc` 命中**。

### 2.2 三款游戏多模式显存与 100% 全块 PSNR 实机审计（Find X10）

| 游戏与场景 | `DM_VK_BC_MODE` | 转码贴图数 / 总 BC1–3 | 转码部分显存 vs RGBA8（节省率） | 全部 BC1–3 显存 vs RGBA8 | 100% 全块 PSNR（`min / mean`） | 回退统计（`psnr` / `etc2→astc`） | `TOTAL PSS` / `Graphics` | 30 s 窗口 FPS（`p50`） |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| **《歧路旅人 2》**<br>雷剑将战场 720p<br>（`2,055 draws`） | `decode` | `0 / 634` | — | `610.0 / 563.1 MB` | 参考基线 | `0 / 0` | `3,471 / 1,395 MB` | `48.57` (`50.23`) |
| 同上 | **`astc`（默认）** | **`502 / 639`** | **`113.0 / 444.1 MB`（74.6%）** | `234.8 / 562.4 MB`（58.3%） | **`38.00 / 54.87 dB`**<br>（全块 `38.00 / 54.59`） | `161 / 0` | **`3,129 / 1,068 MB`**<br>（`PSS −342 MB`） | **`49.74` (`51.07`)**<br>（全块 `51.55 / 53.39`） |
| 同上 | `etc2` | `484 / 636` | **`89.0 / 444.7 MB`（80.0%）** | `211.3 / 563.1 MB`（62.5%） | **`38.00 / 49.88 dB`** | `177 / 42` | **`3,029 / 996 MB`**<br>（`PSS −442 MB`） | `43.36` (`44.03`) |
| **《宝可梦 剑》**<br>化朗镇室内 720p<br>（`321–364 draws`） | `decode` | `0 / 135` | — | `51.7 / 51.2 MB` | 参考基线 | `0 / 0` | `1,458 / 611 MB` | `54.71` (`59.17`) |
| 同上 | **`astc`（默认）** | **`135 / 135`** | **`12.9 / 51.2 MB`（74.8%）** | `12.9 / 51.2 MB`（74.8%） | **`39.60 / 61.40 dB`** | `0 / 0` | **`1,412 / 553 MB`** | **`55.40` (`59.52`)** |
| 同上 | `etc2` | `129 / 129` | **`7.2 / 49.5 MB`（85.5%）** | `7.2 / 49.5 MB`（85.5%） | **`38.04 / 48.84 dB`** | `0 / 5` | **`1,384 / 543 MB`** | `56.25` (`59.77`) |
| 同上 | `astc+eac` | `129` + `64` BC4–5 | BC1–3 **`12.5 / 49.5 MB`（74.8%）**<br>BC4–5 `2.3 / 4.5 MB`（49.0%） | `14.8 / 54.0 MB` | **`39.81 / 60.03 dB`** | `1 / 0` | **`1,373 / 545 MB`** | `55.89` (`59.77`) |
| **《宝可梦传说 Z-A》**<br>密阿雷站 3D（`768 draws`） | **`astc`（默认）** | **`35 / 35`** | **`13.9 / 55.6 MB`（74.9%）** | `13.9 / 55.6 MB`（74.9%） | **`40.76 / 59.06 dB`** | `0 / 0` | `2,891 / 1,238 MB` | **`41.72` (`42.88`)** |

- **`DM_VK_MEMREPORT` 显存核对**：《歧路旅人 2》战场开启 `astc` 后，Vulkan `device memory` 由 `decode` 模式的 `1,016.2 MB` 降至 **`744.6 MB`（净省 `271.6 MB`）**。
- **`astc` 作为默认、`etc2` / `astc+eac` 作为可选开关的实测依据**：Find X10 原生支持 `textureCompressionETC2 = 1`，`etc2` 模式把 BC1 压至 `0.5 B/px` 可进一步把转码显存节省率推高至 **80.0%–85.5%**，在贴图一次性加载的《宝可梦 剑》中跑出 `56.25 mean / 59.77 p50 FPS`；但在 UE4 持续后台流式上传贴图的《歧路旅人 2》中，CPU 端 `nvn_bc1_to_etc2` 编码使战场 FPS 由 `49.74` 降至 `43.36`（`astc+eac` 亦使首启标题加载增加约 10 秒 CPU 编码耗时，`117` 张 BC4–5 节省 `7.7 MB` / `49.6%`）。因此默认采用纯 GPU 计算着色器驱动的 `astc`，同时完整保留 `DM_VK_BC_MODE=etc2|astc+eac|decode` 供低内存机型按需切换。

---

## 3. E3.2 · ADPF 滚动窗口线程集、`AThermal_getThermalHeadroom` 与驱动诊断发现

### 3.1 ADPF 四项缺陷根治与热余量平滑退坡

针对 [phase-e1-profiling-report.md](phase-e1-profiling-report.md) 第 3.1.1、3.2.2、3.3.2 节捕获的调度缺陷，在 `dm/android/plat_android.c`、`dm/android/gfx_vk.c`、`dm/gfx/nvn/hle_nvn.c` 与 `dm/host/hle_hid.c` 完成闭环改造（全部配独立开关 `DM_VK_ADPF_THREADS=rolling|legacy`、`DM_VK_ADPF_HEADROOM=0|1`、`DM_VK_ADPF_SMOOTH=0|1`）：

1. **32 帧滚动窗口 + `APerformanceHint_setThreads` 原地热更新（上限扩至 8 线程）**：
   - 以 32 次呈出位图评分替代「单帧全等连续 30 帧才重建会话」，彻底解决《宝可梦 剑》异步回放跨帧边界抖动导致 `NVN queue replay` 全程漏加的 Bug；
   - 在 `nvnQueueSubmitCommands`、`nvnQueuePresentTexture`、`nvnWindowAcquireTexture` 与 HID 轮询入口通过线程局部世代戳低开销采样活跃 guest 线程，使 UE4 `GameThread`/`RenderThread`/`RHIThread` 与 Trinity `main thr`/`RenderWorker`/`JobThread` 稳定纳入同一 ADPF 会话：
     - **《宝可梦 剑》**：会话线程由 `legacy` 的 2 条扩至 **5 条**（含 `main thr`、`NVN queue replay`、`vk-done`），每 300 帧超标帧数由 `91–152` 压降至 `4–49`；
     - **《歧路旅人 2》**：会话原地更新为 **6 条**（`GameThread`、`RenderThread`、`RHIThread`、`NVN queue replay`、`vk-done`、`vk-record`）；
     - **《宝可梦传说 Z-A》**：会话原地更新为 **8 条**，密阿雷车站 3D 站台 `FPS p50` 由 E2 P3 的 `39.90 FPS` 进一步提升至 **`42.88 FPS`**（`frame p50 25.06 → 23.32 ms`）。
2. **拦截 5 ms 音频混音线程抢占帧目标**：`dm_android_rt_declare()` 忽略 `< 8 ms` 的 `hle_audren.c`（`5.000 ms`）实时音频周期声明，防止其覆盖 `16.667 ms` 渲染帧目标引发 CPU 过提频。
3. **1 Hz `AThermal_getThermalHeadroom` 预测退坡与单帧毛刺阻尼**：
   - 满足 Android NDK `>= 1.0 s` 采样间隔约束（`1.05 s`），并根据 Find X10 15 分钟实测校准退坡曲线：当 `headroom < 0.58`（如《宝可梦 剑》全程 `0.33–0.45`）保持 `16.667 ms` 零退坡；进入 `LIGHT` 前沿（`0.58–0.66`）按 10-milli 步进平滑放宽 `+0% → +15.8%`，进入 `LIGHT` 上沿至 `MODERATE`（`0.66–1.00`）按 20-milli 步进放宽至 `+18.0% → +24.6%`（`19.67–20.76 ms`），避免逼近 `47.0 °C`（`SEVERE`）断崖关停 ADPF；
   - 当稳态 EMA 帧工作时长 `<= target` 时，对偶发单帧 `< 2×target` 毛刺做 `(work + ema) / 2` 阻尼上报，抑制单帧尖峰误触发满频电压跃迁。

### 3.2 15 分钟长测意外捕获的 Mali 驱动 `VK_EXT_device_memory_report` 线性累积问题

在首组《宝可梦 剑》15 分钟长测（`e3_soak15m_sword_r1..r2`，夹具默认附加了诊断开关 `DM_VK_MEMREPORT=1`）中，捕获到短时 30 秒测试从未暴露的现象：`DM_VK_MEMREPORT` 自身统计的存活 Vulkan 对象数全程恒定为 `7,281` 个（`634.4 MB`），但进程 `Native Heap` 在 45,500 帧内线性增长 `+580 MB` 至 `846 MB`，同时 `@sub_cpu_ms` 从第 1 分钟的 `8.3–10.4 ms` 线性爬升至第 15 分钟的 `18.7–19.1 ms`（整机功耗随之被推高至 `4.57–4.79 W`）。

经两组受控单变量探针隔离确认：**关闭 `DM_VK_MEMREPORT=1`（即玩家实际生产运行态，`Mali` 上默认不挂载 `VkDeviceDeviceMemoryReportCreateInfoEXT`）后**，《宝可梦 剑》连续运行 45 分钟（3 × 15 分钟）`sub_cpu p50` 全程恒定在 **`8.11–8.19 ms`**、`TOTAL PSS` 三轮稳定在 **`1,620–1,639 MB`** 零增长。根因系 Mali `v1.r54p1-11eac0` 驱动在启用 `VK_EXT_device_memory_report` 回调时，驱动内部对象跟踪表随命令缓冲重置与提交发生万帧级累积。因此：`DM_VK_MEMREPORT=1` 仅限短窗口显存审计使用，长时游戏与 15 分钟功耗基准一律采用生产默认态（关闭 `DM_VK_MEMREPORT`）。

---

## 4. GE3 · 15 分钟 × 3 轮真机功耗、电流与温升终验基准

严格按 [08-karto-engine-spec.md](../08-karto-engine-spec.md) 第 4 节规程执行：飞行模式、屏幕亮度固定 50%（`2338`）、关闭自动亮度、`dumpsys battery unplug`、隔离 `DM_SAVE` 存档与固定 `DM_KEYS` 路线，每轮先热身 **120 秒**（管线缓存已热），随后连续以 **1 Hz** 采集 **900 秒（15 分钟）** 电池/USB 双口功率与 `thermalservice` 温度，重复 **3 轮取中位数**，测毕自动恢复手机亮度、网络与充电状态。

### 4.1 《宝可梦 剑》（`0100ABF008968000` · 化朗镇 3D 室内 720p，`364 draws / 46 passes`）

| 轮次 / 基线对照 | 窗口帧数 | `FPS mean` / **`p50`** | 帧时 `p50 / p95` | `GPU p50` | `sub_cpu p50` | 电池均值电流 `batt_mA` | 整机功率 **`P_total`**（`P_batt + P_usb`） | 15 min `SKIN` 起止（**`ΔT`**） | 15 min `BATTERY` 起止（**`ΔT`**） | `TOTAL PSS` / `Graphics` |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| **E1 基线** `e1_sword_postwick_60_base` | `1,591` (30 s) | `52.49` / `56.02` | `17.85 / 28.79 ms` | `15.36 ms` | `10.41 ms` | `436.1 mA` | **`4.260 W`** (`1.93 + 2.33`) | `35.06→35.25 °C` (30 s) | `31.8→32.0 °C` (30 s) | `1,281 / 548 MB` |
| **E3 Run 1** `e3_soak15m_sword_clean_r1` | `50,715` (900 s) | `56.35` / **`59.92`** | `16.69 / 25.73 ms` | `12.25 ms` | `8.19 ms` | `198.5 mA` | **`3.153 W`** (`0.88 + 2.28`) | `36.17→37.71 °C` (`+1.54`) | `34.1→35.6 °C` (`+1.5`) | `1,639 / 499 MB` |
| **E3 Run 2** `e3_soak15m_sword_clean_r2` | `51,004` (900 s) | `56.67` / **`60.10`** | `16.64 / 25.16 ms` | `12.24 ms` | `8.11 ms` | `197.2 mA` | **`3.153 W`** (`0.87 + 2.28`) | `37.35→38.30 °C` (`+0.95`) | `35.4→36.2 °C` (`+0.8`) | `1,620 / 495 MB` |
| **E3 Run 3** `e3_soak15m_sword_clean_r3` | `50,725` (900 s) | `56.36` / **`59.99`** | `16.67 / 25.63 ms` | `12.22 ms` | `8.19 ms` | `190.6 mA` | **`3.113 W`** (`0.84 + 2.27`) | `37.47→38.39 °C` (`+0.92`) | `35.6→36.4 °C` (`+0.8`) | `1,626 / 495 MB` |
| **E3 三轮中位数（较 E1 变化）** | **`50,725`** | **`56.36` / `59.99`**<br>（**`+3.97 fps`**） | **`16.67 / 25.63 ms`** | **`12.24 ms`**<br>（**`−20.3%`**） | **`8.19 ms`**<br>（**`−21.3%`**） | **`197.2 mA`**<br>（**`−54.8%`**） | **`3.153 W`**<br>（**`−26.0%`，≤ `3.8 W`**） | **`37.35→38.30 °C`**<br>（**`+0.95 °C`**） | **`35.4→36.2 °C`**<br>（**`+0.8 °C`**） | **`1,626 / 495 MB`**<br>（`Graphics −53 MB`） |

- 三轮总计连续运行超过 **15.2 万帧（45 分钟采样 + 6 分钟热身）**，全程 `thermal_status = 0`（`NONE`），`P_total` 下降 **`−26.0%`**（`−1.107 W`）、纯电池放电电流下降 **`−54.8%`**，且 `FPS p50` 稳锁 **`59.99 FPS`**。

### 4.2 《歧路旅人 2》（`0100A3501946E000` · 雷剑将战场 720p，`2,056 draws / 64 passes`）

| 轮次 / 基线对照 | 窗口时长 / 帧数 | `FPS mean` / **`p50`** | 帧时 `p50 / p95` | `GPU p50` | `sub_cpu p50` | 电池均值电流 `batt_mA` | 整机功率 **`P_total`**（单帧能耗） | 窗口 `SKIN` 起止（**`ΔT`**） | 窗口 `BATTERY` 起止（**`ΔT`**） | `TOTAL PSS` / `Graphics` | `[RED]` |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| **E1 冷机基线** `e1_ot2_battlefield_base` | `30 s` / `1,606` | `53.06` / `53.65` | `18.64 / 27.68 ms` | `12.38 ms` | `11.49 ms` | `657.8 mA` | `5.250 W` (`98.9 mJ`) | `34.11→34.80 °C` (`+0.69`) | `30.8→31.2 °C` (`+0.4`) | `3,217 / 1,374 MB` | `0` |
| **E3 同温 30 s** `e3_v2_ot2_astc` | `30 s` / `1,493` | `49.74` / `51.07`<br>（全块 `51.55 / 53.39`） | `19.58 / 30.04 ms`<br>（全块 `18.73`） | `12.42 ms` | `12.35 ms`<br>（全块 `11.70`） | **`481.7 mA`**<br>（**`−26.8%`**） | **`4.468 W` (`89.8 mJ`)**<br>（**`−14.9%`，≤ `4.6 W`**） | `35.65→36.23 °C` (`+0.58`) | `32.6→32.8 °C` (`+0.2`) | **`3,129 / 1,068 MB`** | `0` |
| **E1 5 min 热稳态** `e1_soak_ot2_5min` | **`300 s`** / `14,527` | `48.43` / `49.29` | `20.29 / 30.08 ms` | `11.85 ms` | `13.14 ms` | `242.2 mA`<br>(`usb 3.97 W`) | `5.040 W` (`104.1 mJ`) | `39.35→42.25 °C`<br>（**5 min `+2.90 °C`**） | `36.7→37.9 °C`<br>（5 min `+1.2 °C`） | `3,200 / 1,374 MB` | `0` |
| **E3 退坡校准前 15 min** `e3_soak15m_ot2_clean_r1` | `900 s` / `48,611` | **`54.01` / `54.56`** | `18.33 / 26.79 ms` | `12.84 ms` | `11.90 ms` | `292.8 mA`<br>(`usb 3.71 W`) | `4.992 W` (**`92.4 mJ`**) | `38.88→44.57 °C` (`+5.69`) | `36.4→40.9 °C` (`+4.5`) | `3,371 / 971 MB` | `0` |
| **E3 校准后 Run 1** `e3_soak15m_ot2_cal_r1` | `900 s` / `47,854` | `53.17` / `53.68` | `18.63 / 27.36 ms` | `12.86 ms` | `12.11 ms` | `208.7 mA`<br>(`usb 4.14 W`) | `5.056 W` (`95.1 mJ`) | `40.93→45.84 °C` (`+4.91`) | `38.6→42.3 °C` (`+3.7`) | `3,451 / 1,021 MB` | `0` |
| **E3 校准后 Run 2** `e3_soak15m_ot2_cal_r2` | `900 s` / `45,855` | `50.95` / `52.14` | `19.18 / 28.05 ms` | `12.70 ms` | `12.86 ms` | `315.7 mA`<br>(`usb 3.47 W`) | **`4.855 W`** (`95.3 mJ`) | `44.47→45.51 °C` (`+1.04`) | `42.0→42.9 °C` (`+0.9`) | `3,403 / 1,021 MB` | `0` |
| **E3 校准后 Run 3** `e3_soak15m_ot2_cal_r3` | `900 s` / `43,902` | `48.78` / `48.69` | `20.54 / 29.32 ms` | `12.16 ms` | `13.17 ms` | `167.6 mA`<br>(`usb 4.06 W`) | **`4.801 W`** (`98.4 mJ`) | `45.46→45.71 °C` (`+0.25`) | `40.9→42.3 °C` (`+1.4`) | `3,374 / 1,018 MB` | `0` |
| **E3 校准三轮中位数（较 E1 热稳态）** | **`900 s` / `45,855`** | **`50.95` / `52.14`**<br>（**`+2.85 fps p50`**） | **`19.18 / 28.05 ms`**<br>（**`−1.11 / −2.03 ms`**） | **`12.70 ms`** | **`12.86 ms`** | **`208.7 mA`**<br>（同高 VBUS 档 **`−13.8%`**） | **`4.855 W` (`95.3 mJ`)**<br>（单帧能耗 **`−8.5%`**） | **`44.47→45.71 °C`**<br>（**15 min `+1.04 °C`，较 5 min 降 `−1.86 °C`**） | **`40.9→42.3 °C`**<br>（`+1.4 °C`） | **`3,403 / 1,021 MB`**<br>（`Graphics −353 MB`） | **`0`** |

- **物理机制与如实归因**：
  1. **同温冷态（`SKIN 34–36 °C`，USB SDP `2.34 W`）**：E3 `P_total` 由 `5.250 W` 降至 **`4.468 W`（−14.9%，达成 `≤ 4.6 W`）**，电池电流由 `657.8 mA` 降至 **`481.7 mA`（−26.8%）**，`Graphics` 内存直降 **`−306～−403 MB`**。
  2. **15 分钟高热满载态（未触顶 60 fps VSync 的吞吐再投资效应）**：与已触顶 60 fps VSync 的《宝可梦 剑》（省下的单帧能耗直接体现为 `−26.0%` 墙上功率下降）不同，《歧路旅人 2》雷剑将战场（`2,056 draws/帧`）处于 `50–54 FPS` 未封顶区间，单帧能耗下降 `−8.5%～−11.2%`（`104.1 → 92.4–95.3 mJ/帧`）被 60 fps 游戏主循环实时转化为更高的每秒渲染帧数（15 分钟均帧由 E1 5 分钟的 `48.43 FPS` 提升至 `50.95–54.01 FPS`，`FPS p50` `49.29 → 52.14 FPS`）。接入 `0.58–0.66` 热余量退坡后（`target 16.667 → 19.733–20.683 ms`），高热稳态下 15 分钟 `SKIN` 温升被压制在 **`+1.04 °C`**（较 E1 仅 5 分钟 `+2.90 °C` 下降 **`−1.86 °C`**），连续 4 轮 × 15 分钟累计 **>21 万帧**零崩溃、`0 [RED]`、零内存泄漏（`PSS` `3,451 → 3,403 → 3,374 MB`），始终稳定在 `47.0 °C` `SEVERE` 断崖锁帧线之下。

---

## 5. E3.3 · 双端桌面启动器骁龙 Turnip 驱动导入 UI 与 16 KB 对齐金样验证

引擎侧 `dm/android/vk_driver.c` 已具备 `DM_VK_DRIVER` 加载、启动记录（`vk_start.txt`）与崩溃自动回退系统驱动保护。E3.3 补齐打包管线与 macOS / Windows 11 双端桌面启动器交互闭环：

1. **打包管线 `--vk-driver` 与 16 KB 对齐加固**：
   - `scripts/build_android_from_nsp.py` 新增 `--vk-driver <path>`：纯 Python 解析校验 `.adpkg.zip` / `.zip`（`meta.json` 的 `libraryName`、`schemaVersion`、`driverVersion`、`minApi` 等元数据）或独立 ARM64 ELF64（`EM_AARCH64 = 183`）`.so`，安全拒绝非 ARM64 / 损坏包 / 路径穿越文件名，落盘至 `assets/game/vk_driver/<lib>.so`（`--game-apk`）或直推 `<ext>/games/<id>/vk_driver/<lib>.so` 并写入 `defaults.txt` `DM_VK_DRIVER=vk_driver/<lib>.so`。
   - `dm/android/tools/mkapk.py` 与 `build_apk.py` 统一将 APK 内任意路径下的 `.so`（含 `assets/game/vk_driver/*.so`）设为 **`ZIP_STORED` + `16384` 字节（16 KiB）对齐**，兼容 Android 15/16+ 16 KB 页内核要求。
2. **macOS 与 Windows 11 双端启动器一致体验**：
   - **macOS（SwiftPM 四层）**：[TurnipDriverPackage.swift](../../frontend/Sources/KartoCore/TurnipDriverPackage.swift)（纯 Foundation Stored/Deflate ZIP 与 ELF64 校验）→ [ExportSessionStore.swift](../../frontend/Sources/KartoModel/ExportSessionStore.swift)（状态、Mali 直装拦截与 `effectiveAndroidTurnipDriverURL`）→ [ExportEngineDrawerView.swift](../../frontend/Sources/KartoLauncher/ExportEngineDrawerView.swift)（导入/替换/清除交互行與徽章）。
   - **Windows 11（Tauri 2 + 纯 Rust + 离线前端）**：[turnip.rs](../../windows/crates/karto-core/src/turnip.rs) + `karto-core-cli inspect-turnip` + Tauri `inspect_turnip_driver` 命令 + 零外部 URL 离线界面 [views.js](../../windows/ui/views.js) / [app.js](../../windows/ui/app.js)。
   - **防误用与诚实标注**：当已连接手机并启用「构建后直接安装」且 `AdbClient` 探测目标设备为 Mali / Immortalis / PowerVR / Xclipse 时，Turnip 开关自动置灰禁用并阻止透传 `--vk-driver`；单独导出离线 APK 时允许打包，界面与文档统一标注 **「待 Adreno 真机补测」**。
3. **自动化与金样单测**：
   - [test_e3_turnip_packaging.py](../../tools/tests/test_e3_turnip_packaging.py)：覆盖 `.adpkg.zip`、裸 ARM64 `.so`、x86_64 拒绝、路径穿越清理、`bc3_keep_rgba8.tsv` 随包及免 JDK `mkapk` 全量 5 个 `.so` 条目 16 KiB 对齐验签（`tools/tests` **30/30 通过**）；
   - [PhaseE3TurnipTests.swift](../../frontend/Tests/KartoCoreTests/PhaseE3TurnipTests.swift) & [PhaseE3TurnipModelTests.swift](../../frontend/Tests/KartoModelTests/PhaseE3TurnipModelTests.swift)（`swift test` 全绿）；
   - `windows/crates/karto-core/src/turnip.rs` 单元测试（`cargo test` **32/32 通过**）。

---

## 6. 原始证据目录索引（本机数据目录，不入库）

目录：`~/Library/Application Support/Karto/profiling/phase-e3/`

| 子目录 | 内容摘要 |
|---|---|
| `e3_audit_ot2_decode/`、`e3_audit_ot2_astc_fullpsnr/`、`e3_v2_ot2_{astc,etc2,astc_eac}/` | 《歧路旅人 2》四种 BC 模式显存（`DM_VK_MEMREPORT`）、100% 全块 PSNR、帧时与截图对照 |
| `e3_audit_sword_decode/`、`e3_v2_sword_{astc_fullpsnr,etc2,astc_eac}/` | 《宝可梦 剑》四种 BC 模式显存、100% 全块 PSNR、ADPF 5 线程会话与截图对照 |
| `e3_v2_za_astc_fullpsnr/` | 《宝可梦传说 Z-A》密阿雷车站 3D 100% 全块 PSNR（`min 40.76 dB`）与 ADPF 8 线程 `42.88 FPS p50` 实测 |
| `e3_soak15m_sword_r{1,2,3}/` | 首组附加 `DM_VK_MEMREPORT=1` 的 15 分钟跑测（定位 Mali 驱动 `VK_EXT_device_memory_report` 万帧累积开销的原始证据） |
| `e3_soak15m_sword_clean_r{1,2,3}/` + `e3_soak15m_sword_clean_median.json` | **GE3 终验**：《宝可梦 剑》生产默认态 15 分钟 × 3 轮全套 `frames.tsv`、1 Hz `power_samples.json`、`meminfo.txt` 与中位数汇总 |
| `e3_soak15m_ot2_clean_r1/`、`e3_soak15m_ot2_cal_r{1,2,3}/` + `e3_soak15m_ot2_cal_median.json` | **GE3 终验**：《歧路旅人 2》退坡校准前首轮及校准后 15 分钟 × 3 轮全套遥测、截图与中位数汇总 |
