# 工程协作指南（AGENTS.md）

**Karto** 是一个纯开源、非商业的跨端原生移植与存档工作台，用于将用户从自有主机合法提取的 Switch 1 / Switch 2 软件在本地构建为 **macOS、iOS、Android 和 Windows 11 x64** 原生可运行包。新增文档和代码一律使用 **Karto** 与 `app.karto`（见 [D-013 / D-015](docs/05-decision-log.md)）。

## 1. 动手前必读

1. 决策记录：[docs/05-decision-log.md](docs/05-decision-log.md)（与已有决策冲突的改动须先追加新决策）
2. 架构与许可证边界：[docs/00-master-architecture.md](docs/00-master-architecture.md)
3. Android：[docs/01-android-spec.md](docs/01-android-spec.md)；Windows：[docs/04-windows-spec.md](docs/04-windows-spec.md) · [06](docs/06-windows-w1-design.md) · [07](docs/07-windows-w2-x64-host-design.md)
4. 自研引擎演进（D-016）：[docs/08-karto-engine-spec.md](docs/08-karto-engine-spec.md)
5. 客户端在线更新（D-019，待实施）：[docs/09-client-online-update-spec.md](docs/09-client-online-update-spec.md)
6. 界面规范：[docs/02-ui-ux-design-spec.md](docs/02-ui-ux-design-spec.md)
7. 路线图、未关闭里程碑与实机证据：[docs/03-implementation-plan.md](docs/03-implementation-plan.md)、[docs/reviews/README.md](docs/reviews/README.md)

## 2. 工程红线

### 引擎与依赖

- 四端同源通用引擎底座按 [D-016](docs/05-decision-log.md) 锁定在自有 MIT 引擎仓 **[`wufulin/karto-engine`](https://github.com/wufulin/karto-engine)**（[`.upstream-ref`](.upstream-ref)；`patches/` 仅作临时热修槽）。不在 Karto 主仓里重写引擎已有的能力；通用修复优先回馈上游 `droidplay-core` / `nxnative`。
- 引擎性能改造先剖析、后优化：Vulkan 回放改动必须以 [E1 剖析报告](docs/reviews/phase-e1-profiling-report.md) 为依据（见 [08 文档](docs/08-karto-engine-spec.md)）。
- Profile 收录数不等于可玩：启动器和文档按平台分层标注兼容性（08 文档第 5 节），不得把 Profile 数量宣传成可玩数量。
- Windows 11 x64 仅支持重编译（不支持 Windows on Arm，D-008）。通用引擎收敛为四端同源 `droidplay-x64`（`dynarmic` JIT，0BSD + MIT），单作特调支持 `totk-pc-recomp` / `mkw-recomp`（MIT）；早期候选 `kirikae` 已彻底退役移除（D-011）。

### 许可证（硬性要求）

- **禁止拷贝 GPL、AGPL，以及无许可证仓库代码**进本仓库。包括：`nx2androidX`（`nx2arm`）、`Hokkaido`、`dkb-pc-recomp`、`ssbu-recomp`、`smo-recomp`、`switch2-recomp`、`Switch2RECOMP`、`LASRecomp`，以及 `nx2android` 中 `nxnative/` 子目录以外的部分。
- 本仓库全部自研源码统一使用 **MIT** 许可，**禁止引入 S2Arm 衍生代码或 Apache-2.0 源码文件**（D-012，CI 与单测自动拦截）；`karto-engine` 同样适用，包括禁止 ARM `astc-encoder`（Apache-2.0）。
- 新引入任何第三方开源依赖，必须同步更新 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) 与 [NOTICE](NOTICE)。

### 品牌与数据隔离

- 包名、Bundle ID、数据目录统一从 `BrandConfig.swift`、`windows/crates/karto-core/src/brand.rs` 和 `tools/brand_config.py` 读取，反向域名用 `app.karto`。
- 禁止读写 NX2Apple、S2Arm、DroidPlay、nxnative 或旧品牌的数据目录和包名空间（路径见 00 文档第 4 节）。
- 引擎的存档路径（`DM_SAVE`）必须隔离在本项目的数据根目录下。

### 前端架构

- macOS 前端采用 SwiftPM 四层单向依赖：`KartoCore`（仅 Foundation）→ `KartoModel`（`@MainActor`，不 import SwiftUI 或 AppKit）→ `KartoLauncher` → `KartoApp`，禁止反向依赖。
- Windows 11 x64 启动器采用 Tauri 2 + 纯 Rust `windows/crates/karto-core` + 零打包离线前端 `windows/ui/`（D-009），与 macOS 共用 [design/tokens.json](design/tokens.json)（由 `tools/gen_tokens.py` 零漂移生成）。
- `frontend/Sources` 下单个 `.swift` 文件与 `windows/` 下单个 `.rs` 文件均不得超过 **800 行**（CI 强制拦截）。

### 交互与诚实原则

- 只在物理上做不下去时才停下，停下时用通俗语言说明原因并提供原地修复按钮。
- 唯一的强制前置拦截：首次出 Android 包时必须备份签名密钥（D-004）。
- 不编造数字：耗时、体积、帧率、速率只显示实测值或实时计算值。

### 合规与发布

- 禁止提交游戏文件、派生二进制、`prod.keys`、存档和签名私钥；不提供分享 APK / EXE 的入口，产物页面写明「仅限自用」。
- 公开文档不得包含个人计算机名称、内网 IP/端口或本机绝对路径（D-022）。
- 提交信息遵守 Conventional Commits（[D-017](docs/05-decision-log.md)）：合并到 `main` 后按前缀自动发版（`fix:` / `perf:` / `revert:` 升 PATCH，`feat:` 升 MINOR，`!:` 或 `BREAKING CHANGE:` 升 MAJOR；纯 `docs:` / `chore:` / `ci:` / `test:` / `refactor:` 不发版；顶端提交含 `[skip release]` 可暂缓至下一次发布）。

## 3. 五项验证门禁（声称完成前必须全部通过）

```bash
python3 -B tools/ci_check.py
python3 -B tools/engine.py check
python3 -B -m unittest discover -s tools/tests -v
swift test --package-path frontend
cargo test --manifest-path windows/Cargo.toml -p karto-core -p karto-core-cli
```

## 4. 客户端 UI/UX 实证验证要求

涉及客户端（macOS `frontend/`、Windows `windows/ui/` 与 `windows/src-tauri/`、iOS `ios-shell/`）的界面或交互改动，除通过上述五项门禁外，还须补齐真实界面实证与回归防线：

- **真实界面渲染核验**：macOS 使用 `KARTO_CAPTURE_SCREENS_DIR=<临时目录> swift test --package-path frontend --filter testVisualWalkthroughScreenshotCapture`（或专项截图用例 / 拉起 `KartoApp`）渲染并审阅截图（截图落盘于临时目录，严禁提交）；Windows 离线核验界面并在 Windows 宿主机运行 [tools/windows_verify.ps1](tools/windows_verify.ps1)；iOS 优先在模拟器或真机核验。若当前环境缺少对应硬件，必须在结论中如实列出未实机覆盖项与替代验证手段。
- **关键边界与状态事务**：覆盖空态/常态/加载/失败恢复、默认（`1200×750`）与最小（`980×640`）窗口、长文案与多规格素材、键盘/焦点/Esc 退出、编辑草稿「保存生效、取消完全回滚」以及并发竞态与离线降级。
- **回归固化**：对走查发现的真实 UI/状态缺陷，同步补齐自动化测试（`KartoModelTests` / `KartoLauncherTests`、`cargo test` 或 `tools/ci_check.py` 规则）。
