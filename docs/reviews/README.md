# 实机兼容性证据与性能基准归档（`docs/reviews/`）

本目录仅保留两类可验证的公开技术证据（留档边界见 [决策 D-022](../05-decision-log.md)）：

1. **平台实机兼容性证据**：直接支撑 [design/verified_games.json](../../design/verified_games.json) 与 [design/profiles_index.json](../../design/profiles_index.json) 中的 `verified_playable`（已实测可玩）标注，由 `tools/ci_check.py` 与 `tools/tests/test_verify_profiles.py` 强制校验存在性。
2. **引擎剖析、回归与可复现基准报告**：记录 `wufulin/karto-engine` 性能瓶颈定位、显存/功耗实测与 Switch 2 离线着色器校验，作为后续优化与兼容性演进的技术依据。

> [!IMPORTANT]
> 所有结论仅限报告内记录的**具体设备、游戏版本、引擎提交与测试场景**，不外推至未测试的 GPU 或平台（例如无 Adreno 真机或 Switch 2 实机记录时不宣称可玩）。

---

## 一、平台兼容性实测证据（对应 `design/verified_games.json`）

| 报告 | 覆盖平台与样本 | 测试设备 | 引擎基线 | 测试日期 | 结论与当前限制 |
|---|---|---|---|---|---|
| [phase-e0b-nxnative-merge-report.md](phase-e0b-nxnative-merge-report.md) | **macOS**（`0100A3501946E000`）<br>**Android**（`0100A3501946E000`、`0100ABF008968000`） | Apple Silicon Mac<br>OPPO Find X10（Mali-G1-Ultra MC12） | `karto-engine@cc99704a9d0f`（550 Profile） | 2026-12-11 | Mac 60 fps / Find X10 双作进局 0 `[RED]`；`0100F43008C44000` 与 Switch 2 探针保持未升级为 `verified_playable`；Windows / iOS 实机回归待补测 |
| [phase-w3-save-migration-report.md](phase-w3-save-migration-report.md) | **macOS**（`0100ABF008968000`）及 Mac ↔ Win11 双向存档 | Apple Silicon Mac<br>Windows 11 x64（RTX 4060） | `droidplay-core@f9c4792d9a86` + 补丁队列（v0.5.0） | 2026-12-09 | Mac ↔ Win11 双向 `DM_SAVE` 真实读档与 `pre-restore` 回滚通过；对应 v0.5.0 历史基线 |
| [phase-w2-droidplay-x64-report.md](phase-w2-droidplay-x64-report.md) | **Windows 11 x64**（`0100ABF008968000`） | Windows 11 x64（RTX 4060） | `droidplay-core@f9c4792d9a86` + `windows_x64`（v0.5.0） | 2026-12-08 | 1080p 锁 30 fps、WASAPI 0 underrun；对应 v0.5.0 基线，待在 `karto-engine`（E0a/E0b/E2）上复测 |
| [phase-i-ios-shell-report.md](phase-i-ios-shell-report.md) | **iOS 26+**（`0100A3501946E000`） | iPhone 15（Apple A16 GPU） | `droidplay-core@f9c4792d9a86` + 12 补丁（v0.3.0） | 2026-12-07 | 共享壳 USB-C 部署、A16 BC→ASTC 58 fps 0 `[RED]`；对应 v0.3.0 基线，待在 `karto-engine` 上复测 |

---

## 二、引擎回归、性能剖析与兼容性技术报告

| 报告 | 主题 | 测试设备 / 环境 | 引擎基线 | 日期 | 核心价值 |
|---|---|---|---|---|---|
| [2026-12-31-windows-regression.md](2026-12-31-windows-regression.md) | Windows x64 离屏进局、隔离存档与 Vulkan 对照 | RTX 4060 Laptop | `karto-engine@f4bda331` + 两项热修 | 2026-12-31 | 《剑》GPL auto 零回退，旧版第二条 NVN 队列报 RED，历史双作回归未齐 |
| [NVN 多队列复测](2026-12-31-windows-regression.md#nvn-多队列复测) | 《剑》离屏存读、GPL 对照、室内 15 分钟 | RTX 4060 Laptop | `f6c76777`（合并后同树 `f16b4930`） | 2027-01-01 | 四组无 RED，旧队列恢复仅 CPU 测试覆盖，调度告警仍在 |
| [phase-e0a-regression-report.md](phase-e0a-regression-report.md) | E0a 引擎自立回归与 Mac ↔ Android 存档闭环 | OPPO Find X10 + Apple Silicon Mac | `karto-engine@3642d6470bbc`（`v0.6.0-e0a-base`） | 2026-12-11 | 验证 `karto-engine` 切换零漂移及 `nvn_bcdec.c` 跨端编译修复 |
| [phase-e1-profiling-report.md](phase-e1-profiling-report.md) | E1 Find X10 全栈性能与功耗剖析（Perfetto / simpleperf / `prof_now`） | OPPO Find X10（Mali-G1-Ultra MC12） | `karto-engine@cc99704a9d0f` | 2026-12-11 | 锁定 E2/E3 瓶颈根因、10 组单变量 A/B 对照与量化阈值（后续 Vulkan 回放优化依据） |
| [phase-e3-mobile-power-astc-report.md](phase-e3-mobile-power-astc-report.md) | E3 Vulkan BC1–3→ASTC 4×4、ADPF 热余量调优与 15 分钟 × 3 轮功耗终验 | OPPO Find X10（Mali-G1-Ultra MC12） | `karto-engine@c3396c3a2edb` | 2026-12-14 | 转码显存 −74.5%～−74.9%、PSNR ≥ 38 dB、功耗/温升实测与 Turnip UI 金样验证（待 Adreno 真机补测） |
| [phase-e4-switch2-compat-report.md](phase-e4-switch2-compat-report.md) | E4 Switch 2 39 位 VA、mesh/meshemu 206/206 `spirv-val` 与双端徽章 | 离线工具链校验 + 双端启动器测试 | `karto-engine@c3396c3a2edb` + 2 项 E4 热修 | 2026-12-30 | 39/39 Switch 2 Profile 39 位 VA 校验、206/206 SPIR-V 通过、四档诚实徽章（无 Switch 2 实机结论） |

> 早期研发过程文档（首版方案评审、D-016 修订前审阅、Phase S/G2/P2/W0/W1 阶段验收报告）已按 [D-022](../05-decision-log.md) 移出公开仓库，原件单独离线/私人归档保存。
