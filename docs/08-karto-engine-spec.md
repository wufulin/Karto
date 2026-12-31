# 08 · 自研引擎 `karto-engine` 架构与实施规范

> **状态**：**Phase E1 / E3 / E4（闸门 GE1 / GE3 / GE4）已完成**；**Phase E0a / E0b / E2** 已完成 Find X10 + Mac 侧实现与实机验证，Windows 11 x64 已补测当前版《剑》，仍待历史版本、双作与跨端回归（详见 [03-implementation-plan.md](03-implementation-plan.md)）。当前主仓 [`.upstream-ref`](../.upstream-ref) 锁定 [`wufulin/karto-engine`](https://github.com/wufulin/karto-engine) 提交，已包含两项 E4 Android 修复，[patches/series](../patches/series) 为空。决策见 [D-016](05-decision-log.md)。<br>
> **两个目标**：① 降低 Android（Mali / 骁龙）的掉帧与发热；② 增加能玩的游戏数量（nxnative Profile 与 Switch 2）。  
> **原则**：先剖析、后优化；Profile 收录数不等于可玩；所有帧率、耗时、电流、温度只写实测值。

---

## 1. 起点核实与现状摘要

### 1.1 沿用自上游并保留的核心能力

| 能力 | 位置 | 说明 |
|---|---|---|
| ADPF 性能提示会话 | `dm/android/plat_android.c` | `APerformanceHint`（API 33，dlsym 加载）；Phase E3 已升级为 32 帧滚动窗口线程集（最多 8 线程）+ 1 Hz `AThermal_getThermalHeadroom` 平滑退坡与单帧毛刺阻尼 |
| 自定义 Vulkan 驱动（Turnip） | `dm/android/vk_driver.c` | `DM_VK_DRIVER`：拷入内部存储加载、启动记录与崩溃回退系统驱动；Phase E3 已补齐双端桌面导入 UI 与 16 KB 对齐打包（待 Adreno 真机补测） |
| 异步录制线程 | `dm/android/gfx_vk_rec.inc` | `DM_VK_RECORDER=0\|1\|auto`；Phase E2 改为按游戏白名单自动启用 |
| KGSL 频率下限与显示节拍 | `dm/android/gfx_vk_floor.inc`、`gfx_vk_vsync.inc` | `DM_VK_GPU_FLOOR` 与 `VK_GOOGLE_display_timing` |
| 纹理压缩（Apple & Android） | `dm/gfx/tex/bc2astc_core.h`、`dm/android/shaders/bc2astc.comp` | 纯 MIT 实现的 BC1–3→ASTC 4×4 GPU 转码 + `nvn_texkey` 保留规则 + PSNR ≥ 38 dB 自动回退 |

### 1.2 E1 剖析基线与 E2 P0–P3 实测进展（OPPO Find X10）

> [!IMPORTANT]
> 引擎日志中的 `NVN submit+present` **包含帧节拍休眠**，不能直接当作 CPU 提交开销；性能优化一律以 [E1 剖析报告](reviews/phase-e1-profiling-report.md) 的 Perfetto / `simpleperf` DWARF / `prof_now` 拆分为依据。

Phase E2（`karto-engine@5b0516a7c` + `343e4b2a0c56` `DMSH_SBLEN_BANK` c27 修复）已原生落地 P0–P3 全部优化并在 OPPO Find X10（Mali-G1-Ultra MC12）完成三作与独立开关 A/B 实测：

| 样本（同 E1 场景） | 核心指标 | E1 基线 | GE2 验收目标 | E2 P0–P3 实测 |
|---|---|---:|---:|---:|
| **《歧路旅人 2》**（雷剑将战场 720p） | 热稳态 `sub_cpu p50` / `frame p50` | `13.14 ms` / `20.29 ms`（冷 `11.49 / 18.64 ms`） | `≤ 9.8 ms` / `≤ 17.0 ms`（`≥ 58.5 fps`） | **`10.26 ms`**（−21.9%）/ **`17.43 ms`**（`57.37 FPS p50`，`56.68 mean`）；逐 draw `tbuf_view` `1,577 → 10`、`ucopy` 分配 `2,719 → 43` |
| **《宝可梦 剑》**（化朗镇室内 720p） | RenderPass / `sub_cpu p50` / `GPU p50` / `FPS p50` | `366` / `10.41 ms` / `15.36 ms` / `56.02 fps` | `≤ 50` / `≤ 7.3 ms` / `≤ 10.0 ms` / `≥ 59.0 fps` | **`45`** / **`7.14 ms`** / `11.75 ms` / **`59.88 fps`**（`IB_POOL_MAX=512` 后 chunk `128 → 13`） |
| **《宝可梦传说 Z-A》**（密阿雷站 3D） | `nvn_piece_record_bad` / 帧率 | `>630k` 次报错、开场崩溃、c27 缺字；密阿雷站 `20.43 FPS` | 报错归 `0`、3D 与文字正确出画 | **`0` 报错**、c27 文字与菜单修复；密阿雷站稳态 **`40.01 FPS mean`**（E3 ADPF 进一步至 **`42.88 FPS p50`**），`0 drains` |

- **尚未关闭的原因**：RTX 4060 已在 `f4bda331` 的《剑》验证 `DM_VK_GPL=auto`（`fastLinking=1`，247 次链接，零回退），多队列修复后同树候选 `f6c76777` 重启时 245 次链接、零回退，仍缺历史同场景对照与双作长测，见[Windows 回归报告](reviews/2026-12-31-windows-regression.md)；《歧路旅人 2》热稳态 `sub_cpu p50` 距 GE2 目标尚差 `0.46 ms`（`frame p50` 差 `0.43 ms`），留待后续一并评估收口。

---

## 2. 仓库拓扑与上游同步

```mermaid
flowchart TB
    NX["seedds/nxnative (MIT)\nHLE · NVN/NVN2 · 持续更新 Profile"]
    DP["enjoyerofslop/droidplay-core (MIT)\nAndroid / Windows 移植修复"]
    subgraph KE["wufulin/karto-engine (MIT)"]
        TrNX["跟踪分支 upstream-nxnative"]
        TrDP["跟踪分支 upstream-droidplay"]
        Main["main\n原生固化四端适配与优化"]
    end
    subgraph KA["wufulin/Karto (MIT)"]
        Pin[".upstream-ref 锁定 karto-engine SHA\n+ patches/series 可选临时热修"]
    end
    NX --> TrNX -->|"分批 merge"| Main
    DP --> TrDP -->|"按需 merge / cherry-pick"| Main
    Main -->|"通用修复回馈"| DP
    Main -->|"锁定 SHA"| Pin
```

- **每次同步上游必须通过的接口守卫**：
  1. 用 `patch_nso.py` 的 `DM_TARGET=apple|android|x64` 三种目标改写校验样本；
  2. `dm/host` 新增的 Darwin API 在 `dm/android/compat/` 与 `dm/windows_x64/compat/` 同步补齐垫片；
  3. 重新验证 Windows x64 的 HLE / NVN 适配器生成（`gen_x64_adapters.py`），确保无漏项；
  4. 运行 `python3 -B tools/verify_profiles.py` 与 `python3 -B tools/generate_profiles_index.py --check`，确保三目标生成 `game_profile.h` 与双端兼容目录零漂移。
- **上游协作**：通用修复继续优先向 `droidplay-core` 与 `nxnative` 提交 PR；上游合入后，下次同步时清除 `karto-engine` 中的重复改动。

---

## 3. 分阶段演进与闸门状态

| 阶段 | 交付内容 | 当前状态 | 闸门要求与实证报告 |
|---|---|---|---|
| **E0a · 自立底座** | 建立 `wufulin/karto-engine`（MIT），原生固化 18 项补丁并完成主仓切换 | 🟡 Find X10 + Mac 通过（Win11 已补测当前版《剑》，待历史双作复测，iOS 延后） | **GE0a**（[E0a 报告](reviews/phase-e0a-regression-report.md)）：产物与 `v0.5.0` 一致、`DM_SAVE` 四端互通、五大门禁全绿 |
| **E0b · 分批合并 nxnative** | 10 批合并 `seedds/nxnative` 2,379 提交（550 Profile），新增 `verify_profiles.py` 与分层 `profiles_index.json` | 🟡 10/10 批合完，Find X10 + Mac 通过（Win11 已补测当前版《剑》，待历史双作复测，iOS 延后） | **GE0b**（[E0b 报告](reviews/phase-e0b-nxnative-merge-report.md)）：550/550 三目标零失败、两款回归游戏不退化、新测自有游戏如实记录 |
| **E1 · Find X10 剖析** | 按第 4 节规程采集 Perfetto、DWARF `simpleperf`、`prof_now`、内存与功耗基线及 10 组单变量 A/B | ✅ **GE1 达成** | **GE1**（[E1 报告](reviews/phase-e1-profiling-report.md)）：以 trace 证据锁定各游戏主瓶颈与 E2 / E3 量化阈值 |
| **E2 · Vulkan 回放优化** | P0（op 59/状态保活 + TBI 掩码）、P1（`tbuf_view` 缓存 + `dynamic_rendering` + 未读遮挡跳过）、P2（`push_descriptor` + 异步录制白名单）、P2.5（TF 合批 + 间接绘制转发 + O(1) 写回 + 零拷贝 host 缓冲）、P3（EDS1/2/3 + 4 段 GPL + 零拷贝 `tbuf_view`/小 UBO） | 🟡 P0–P3 已原生落地并过 Find X10 三作实测与开关 A/B（待 Win11 双作与历史对照） | **GE2**：主瓶颈较 E1 下降 ≥ 25%、帧率不低于基线、每项配独立开关与按驱动自动禁用、Find X10 与 RTX 4060 零视觉回归 |
| **E3 · 移动端降耗** | 纯 MIT Vulkan `bc2astc.comp`（BC1–3→ASTC 4×4 + 可选 `etc2` / `astc+eac` + PSNR ≥ 38 dB 原地回退）、ADPF 32 帧滚动窗口与 `AThermal_getThermalHeadroom` 退坡、双端桌面 Turnip 导入 UI | ✅ **GE3 达成** | **GE3**（[E3 报告](reviews/phase-e3-mobile-power-astc-report.md)）：转码显存 −74.5%～−74.9%、100% 全块 PSNR ≥ 38 dB、15 分钟 × 3 轮功耗/温升达标、Turnip UI 金样全绿（待 Adreno 真机补测） |
| **E4 · Switch 2 与兼容目录** | 39 款 Switch 2 Profile 与 Android 39 位 VA / Monolith 60 GB 校验与阶梯回退、`gfx_vk_mesh` / `gfx_vk_meshemu` 206/206 `spirv-val` 校验、macOS 与 Win11 启动器四档徽章 | ✅ **GE4 达成** | **GE4**（[E4 报告](reviews/phase-e4-switch2-compat-report.md)）：`spirv-val` 100% 通过、徽章与实测记录一致、不写无实机依据的 Switch 2 结论 |

### 3.1 不在本轮范围

- **渲染分辨率缩放**：回放层尚无渲染倍率基础设施，需单独立项（切换 Handheld 模式会改变游戏自身 LOD，不等同于渲染缩放）。
- **骁龙（Adreno）专项性能调优**：待补充 Adreno 测试机后再立项。
- **Windows x64 专项性能改造**：本轮仅保障 E0–E2 合并后功能与画面无回归。

---

## 4. 测量规程（E1～E3 通用）

| 项 | 要求 |
|---|---|
| 设备状态 | 飞行模式、屏幕亮度固定 50%、关闭自动亮度、起始电量 80%～90%、`dumpsys battery unplug`、记录环境温度（目标 25 ± 2 °C） |
| 场景 | 每款游戏使用同一份隔离 `DM_SAVE` 存档、同一地点、同一套输入路线；先热身 2 分钟（管线缓存已热） |
| 时长与次数 | 功耗/温升终验每组 15 分钟 × 3 次取中位数；生产默认态关闭诊断扩展 `DM_VK_MEMREPORT=1` |
| 帧率与耗时 | 引擎日志 `frames.tsv`（`p50` / `p95`、`GPU p50`、`sub_cpu p50`）、`prof_now` 与 Perfetto / `simpleperf` |
| 功率与电流 | 采用无线 ADB 纯电池口径，或 1 Hz 同步采集双口总功率 `P_total = P_batt + P_usb`（避免 USB VBUS 动态分流扭曲单口电池电流） |
| 温度与内存 | `dumpsys thermalservice`（起止 `SKIN` / `BATTERY`）、`dumpsys meminfo <pkg>`（`TOTAL PSS` / `Graphics`）与短窗口 `DM_VK_MEMREPORT` |
| 原始归档 | 原始 trace、日志与截图保存在本机数据目录（不提交进仓库）；公开报告只记录数值、条件与限制 |

---

## 5. 兼容性标注规则

| 标签 | 适用平台 | 判定条件 |
|---|---|---|
| **已实测可玩**（`verified_playable`） | 按平台分别判定 | 在该平台实机验证进局，并在 `design/verified_games.json` 关联 `docs/reviews/` 留档报告 |
| **Profile 已收录 · 本平台未验证**（`profile_unverified`） | Android / Windows / iOS | 命中 `karto-engine` 的 `game.tsv`，但尚无该平台实机留档报告 |
| **nxnative Profile**（`nxnative_profile`） | Mac | 命中 `game.tsv`（nxnative 调校面向 Apple Metal 路径） |
| **通用模式**（`generic_mode`） | 全部 | 未命中 Profile，走默认改写，提示兼容风险 |

- **禁止**把 Profile 收录数宣传成「可玩数量」；对外与 UI 始终分开标注「收录 Profile 数」与「已实测款数」。
- 参考第三方兼容列表时必须明确注明来源与测试设备。

---

## 6. 许可证与红线

- `karto-engine` 全仓 MIT，保留 `nxnative`、`droidplay-core`、`bcdec`、`libadrenotools`（BSD-2-Clause）、`dynarmic`（0BSD）、`libopus`（BSD-3-Clause）、`SPIRV-Cross`（按 MIT 选用）等上游版权声明，并同步更新 [THIRD_PARTY_LICENSES.md](../THIRD_PARTY_LICENSES.md) 与 [NOTICE](../NOTICE)。
- **禁止**引入 GPL / AGPL / Apache-2.0 / 无许可证源码（[D-012](05-decision-log.md)），**明确禁止 ARM `astc-encoder`（Apache-2.0）**；ASTC 转码仅使用本仓纯 MIT `bc2astc` 实现。
- 数据隔离、品牌标识与 `DM_SAVE` 路径规则严格遵循 [00-master-architecture.md](00-master-architecture.md) 第 4 节。
