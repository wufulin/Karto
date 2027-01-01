# 03 · 路线图与当前状态（Roadmap & Milestone Status）

> 本文由早期分阶段实施计划收敛而来（路径按 [D-022](05-decision-log.md) 保持稳定），记录 Karto 已交付里程碑、尚未关闭的待办事项与实测基线，以及当前的硬件验证边界。版本级变更明细见 [CHANGELOG.md](../CHANGELOG.md)，实机验证证据汇总见 [docs/reviews/README.md](reviews/README.md)。

---

## 1. 已交付能力总览

| 阶段 / 版本 | 核心交付 | 状态与依据 |
|---|---|---|
| **P0 / P1（`v0.1.0`）** | 四层 SwiftPM macOS 启动器、锁版本引擎与 `build-seeds`、独立 `app.karto.*` 品牌隔离、D-004 Android 签名密钥强制备份、ADB 设备层与 `.romfs` 自动寻址 | ✅ 已完成 |
| **P2（`v0.2.0`）** | 免 JDK / 免 Android `build-tools` 精简打包（预编译 DEX 模板 + `mkapk` / `apksign` 16 KB 对齐）、跨端存档互推中心、锁存档 `FreeSpaceView`、Mali `spv_readonly` 上游 PR | ✅ 已完成 |
| **Phase I（`v0.3.0`）** | iOS 26+ 共享壳（`ios-shell/`）、`DMMSLTR1` 着色器尾挂、A16 GPU BC→ASTC 4×4 实时转码与 USB-C 部署 | ✅ 已完成（[iOS 报告](reviews/phase-i-ios-shell-report.md)） |
| **Phase W（`v0.4.0`–`v0.5.0`）** | Windows 11 x64 Tauri 2 + Rust 核心层启动器（免 Mac/JDK 双端出包）、四端同源 `droidplay-x64` 宿主（`dynarmic` JIT + Vulkan + WASAPI）、Mac ↔ Win11 双向存档验收，按 [D-011](05-decision-log.md) 退役 `kirikae` | ✅ 已完成（[W2 报告](reviews/phase-w2-droidplay-x64-report.md) · [W3 报告](reviews/phase-w3-save-migration-report.md)） |
| **合规、引擎自立与体验升级（`v0.6.0`–`v0.9.x`）** | 净室纯 MIT 重写（D-012）、Karto / `app.karto` 品牌升级（D-013 / D-015）、纯开源非商业与自动发版（D-014 / D-017 / D-020 / D-021）、`wufulin/karto-engine` 建仓与 550 Profile 合并、**Phase E1 / E3 / E4（GE1 / GE3 / GE4）**、macOS / Windows 双端折页 UI、4 阶段封面匹配与双语切换 | ✅ 已完成（[E1](reviews/phase-e1-profiling-report.md) · [E3](reviews/phase-e3-mobile-power-astc-report.md) · [E4](reviews/phase-e4-switch2-compat-report.md)） |

---

## 2. 进行中与待办事项（8 项未关闭里程碑）

以下 8 项为当前尚未正式关闭的工程任务（涵盖引擎 **Phase E** 剩余 3 项回归/优化收口，以及桌面客户端在线更新 **Phase U** 5 个阶段，其中 U0～U2 待验收，U3 已接入隔离演练，U4 待实施）：

### 2.1 自研引擎 `karto-engine` 剩余事项（`E0a` / `E0b` / `E2`）

详细架构、测量规程与兼容分级规范见 [08-karto-engine-spec.md](08-karto-engine-spec.md)。

| ID | 任务内容 | 当前进展 | 关闭条件（闸门） |
|---|---|---|---|
| **E0a** | 建立 `wufulin/karto-engine`（MIT），原生固化 18 项 `app.karto` 补丁并完成主仓切换锁定 | 🟡 **Windows 部分回归**：主仓切换、树哈希零漂移、Find X10 双作共存进局、Mac 共享种子出包与 Mac ↔ Find X10 `DM_SAVE` 往返均已通过（见 [E0a 报告](reviews/phase-e0a-regression-report.md)）；iOS 复测延后，当前版《剑》补测见[Windows 回归报告](reviews/2026-12-31-windows-regression.md)，历史版本与双作仍待验证 | **GE0a**：在 `karto-engine` 上补齐 Windows 11 x64（RTX 4060）实机 `.exe` 编译进局与跨端 `DM_SAVE` 回归，且五大门禁全绿 |
| **E0b** | 分 10 批合入 `seedds/nxnative`（2,379 提交，550 Profile），落地 `verify_profiles.py` 与分层 `profiles_index.json` | 🟡 **Windows 部分回归**：10/10 批合入完成（550/550 Profile 三目标 + `gen_x64_adapters.py` 全过），Find X10 与 Mac 实机回归全部通过（见 [E0b 报告](reviews/phase-e0b-nxnative-merge-report.md)）；iOS 复测延后，当前版《剑》补测见[Windows 回归报告](reviews/2026-12-31-windows-regression.md)，历史版本与双作仍待验证 | **GE0b**：补齐 Windows 11 x64（RTX 4060）实机回归无退化并更新留档报告 |
| **E2** | 按 [E1 剖析报告](reviews/phase-e1-profiling-report.md) 落地 Vulkan 回放优化（P0：op 59/状态保活 + `ctl_e` TBI 掩码；P1：`tbuf_view` 缓存 + `dynamic_rendering` + 未读遮挡查询自动跳过；P2：`push_descriptor` + 异步录制白名单；P2.5：TF 合批 + 间接绘制转发 + O(1) 写回索引 + 零拷贝 host 几何/UBO；P3：EDS1/2/3 + 4 段 GPL + 零拷贝 `tbuf_view`/小 UBO） | 🟡 **待 Windows 回归与 OT2 差距评估**：P0–P3 已全部原生落地 `karto-engine`（`5b0516a7c` 及后续 `343e4b2a0c56` `DMSH_SBLEN_BANK` c27 文字渲染修复），并通过 OPPO Find X10 三作实机与全部独立开关 A/B 验证（详见下方实测表）；待补齐 Windows 历史对照与双作长测并评估《歧路旅人 2》剩余差距 | **GE2**：见下方量化门槛表；每项优化配独立开关与按驱动自动禁用；Find X10 与 RTX 4060 零视觉回归 |

#### E2 当前 Find X10 实测基线与 GE2 验收目标对照（`karto-engine@5b0516a7c`，零崩溃、零新增 `[RED]`）

| 样本（同 E1 场景） | 验收指标 | E1 基线 | GE2 验收目标 | E2 P0–P3 实测 | 状态 |
|---|---|---:|---:|---:|---|
| **《歧路旅人 2》**<br>（雷剑将战场 720p） | 热稳态 `sub_cpu p50` | `13.14 ms`（冷 `11.49 ms`） | `≤ 9.8 ms`（冷 `≤ 8.6 ms`，降 ≥ 25%） | **`10.26 ms`**（较热稳态 **−21.9%**） | 🟡 尚差 `0.46 ms` |
| 同上 | `frame p50` / `FPS p50` | `18.64 ms`（热 `20.29 ms`） | `≤ 17.0 ms`（`≥ 58.5 fps`） | **`17.43 ms`**（`57.37 FPS p50` / `56.68 mean`） | 🟡 尚差 `0.43 ms` |
| 同上 | 关键热路径计数 | 逐 draw `tbuf_view` `1,577`；`ucopy` 分配 `2,719` | 零视觉回归、独立开关可回退 | `tbuf_view` → **`10`**（−99.4%）；`ucopy` → **`43`**（−98.4%）；`PSO_CHECK` `85,668` 次 0 偏差；GPL 219 条 0 回退（`auto` 仅 `fastLinking!=0` 启用） | ✅ 开关与正确性通过 |
| **《宝可梦 剑》**<br>（化朗镇室内 720p） | 每帧 RenderPass 数 | `366` | `≤ 50` | **`45`**（`IB_POOL_MAX=512` 后 chunk `128 → 13`） | ✅ 达标 |
| 同上 | `sub_cpu p50` | `10.41 ms` | `≤ 7.3 ms`（降 ≥ 30%） | **`7.14 ms`** | ✅ 达标 |
| 同上 | `GPU p50` / `FPS p50` | `15.36 ms` / `56.02 fps` | `GPU ≤ 10.0 ms`（1080p `≤ 12.0 ms`）；720p `≥ 59.0 fps` | `GPU 11.75 ms` / **`59.88 fps`** | 🟡 帧率达标，GPU 待进一步评估 |
| **《宝可梦传说 Z-A》**<br>（密阿雷站 3D / 捏脸） | 正确性与稳定性 | `>630k` `nvn_piece_record_bad` + `op 59` + c27 缺字 | `nvn_piece_record_bad = 0`、3D 序幕与文字正确出画 | **`nvn_piece_record_bad = 0`**、`op 59 = 0`、c27 中文字幕与菜单修复；密阿雷站 3D 稳态 `20.43 → 40.01 FPS mean`（E3 ADPF 进一步至 `42.88 FPS p50`），`0 drains` | ✅ 正确性与大幅提速通过 |

> 注：以上 E2 P0–P3 实测数据均采集于 OPPO Find X10（Mali-G1-Ultra MC12）；Windows 11 x64（RTX 4060）已在《剑》验证 `DM_VK_GPL=auto`（`fastLinking=1`），多队列修复后《剑》离屏室内 15 分钟未复现 RED，仍缺历史双作对照，详见[Windows 回归报告](reviews/2026-12-31-windows-regression.md)。

---

### 2.2 桌面客户端在线更新（`U0`～`U4`，[D-019](05-decision-log.md) U0～U3 待验收）

按 [D-023](05-decision-log.md)，以首个正式发布版本为在线更新验收基线。保留历史目录迁移保护，历史版本迁移不再作为发布前提。完整验收矩阵见 [09-client-online-update-spec.md](09-client-online-update-spec.md)。

| ID | 阶段交付内容 | 当前状态 | 验收条件（闸门） |
|---|---|---|---|
| **U0** | Windows 程序与用户数据目录分离、版本与构建号规则、签名发布基线 | 🟡 已实现，待实机与发布演练 | **GU0**：验证全新安装、卸载重装与数据保留、预发布版本顺序、最终文件更新签名与发布后不自动推送 |
| **U1** | macOS / Windows 稳定频道检查、固定目标验签下载与手动安装 | 🟡 已实现，待双端验收 | **GU1**：从基线版本更新至后续版本，核对重启后的版本和用户数据，验证确认后目标变化拦截、暂停、撤回、官网重部署、离线工作与失败恢复 |
| **U2** | Windows 11 x64 的 NSIS 原地升级（Rust 调度 Tauri Updater） | 🟡 [已接入](architecture.md)，生产关闭，待正式签名演练 | **GU2**：实机验证出包互斥、同类型升级、重启自检与用户数据保留；MSI 维持手动安装 |
| **U3** | macOS 正式签名、公证与 Sparkle 2 原地升级 | 🟡 已接入，生产关闭，正式签名 A → B 待验 | **GU3**：实机验证首次手动过渡、固定 DMG 验签、退出取消、重启与数据保留 |
| **U4** | 独立交付与回退引擎、构建资源（DEX 模板 / iOS 共享壳）及兼容目录 | 🟡 已接入隔离验证，生产关闭，[分平台证据待补](reviews/u4-runtime.md) | **GU4**：无源码仓库和 Git 依赖时完成出包，验证同提交不同补丁（`engineId`）、目录刷新、离线与回退 |

---

## 3. 持续跟进项与硬件验证边界

1. **通用修复回馈**：Phase E4 的 Android 39 位 VA 阶梯回退与 SPIR-V 1.4 校验修复已随 [引擎 PR #3](https://github.com/wufulin/karto-engine/pull/3) 合入，主仓已清空 [临时队列](../patches/series)。向 `droidplay-core` / `nxnative` 回馈仍待另行安排。
2. **Windows 11 x64（RTX 4060）实机复测**：当前版《剑》已通过离屏进局及隔离读写。仍须补齐 E0a 跨端往返、E0b 各批稳定性和 E2 历史对照，保留原有 `design/verified_games.json` 验证范围；iOS 共享壳同步待后续在 `karto-engine` 上复测。
3. **Adreno（骁龙）Turnip 真机验证**：因缺少 Adreno 测试机，双端启动器 Turnip 导入与 16 KB 对齐打包目前仅通过金样单测，真机运行保持「待 Adreno 真机补测」标注。
4. **Switch 2 真机验证**：[design/profiles_index.json](../design/profiles_index.json) 当前收录的 94 份 Switch 2 Profile（E4 验收基线 39 份，已随 `.upstream-ref` 同步扩充）仅完成离线三目标生成、39 位 VA 边界与 `spirv-val` 校验，未作任何 Switch 2 实机可玩宣称。
5. **后续独立工程整理**：`windows/ui/bridge.js` 离线预览模拟数据与正式客户端逻辑拆分、`wufulin/karto-engine` 独立仓文档整理，均另行立项推进。
