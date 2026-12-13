# 进度与交接账本（progress.md）

## 2026-12-05 · 方案审核、定名 CastNX 与 PR #1 独立复审闭环

### 已完成
1. **首版方案审核**：归档快照见 [docs/reviews/2026-12-05-plan-review.md](docs/reviews/2026-12-05-plan-review.md)。识别出 `droidplay-core` 已实现 Android 路线、首版工期严重低估及 `OmniNX` 撞名三大问题。
2. **核心决策落盘**（见 [docs/05-decision-log.md](docs/05-decision-log.md) D-001～D-008）：
   - **D-001**：ARM64 家族基于锁定版本的 `droidplay-core` + 补丁队列；
   - **D-002 / D-008**：四端覆盖（macOS · iOS · Android · Windows 11 x64，不支持 Windows on Arm）；
   - **D-003**：Windows 产物由后续独立的 Windows 版启动器在本机构建；
   - **D-004**：Android 采用每款游戏独立 APK，并在 MVP 内补齐自动装机、`.romfs` 自动寻址与游戏内存档导出/导入；
   - **D-005**：MVP 聚焦 Home、出包页（Mac + Android）、密钥强制备份、空间预检、进度页与 adb 安装；
   - **D-006**：验证机为 OPPO Find X10（天玑 9600，Mali GPU）与 RTX 4060 游戏本；
   - **D-007**：品牌定名为 **CastNX**（反向域名 `io.github.wufulin.castnx`），GitHub 仓库与本地目录已改名。
3. **完成 PR #1 独立复审修复**：
   - 对齐 `.NET SDK 10` 等真实依赖说明，消除 MVP（P0/P1）与 P2 的排期倒挂，修正 Windows 引擎与 `nxnative` 专属 `RomFS.img` / `build-seeds` 的管线边界；
   - 修正特调引擎存档互通标注、Switch 2 免密钥非阻断引导、拼音检索拼写与弹窗排版，重绘双语架构图并加固 `tools/ci_check.py` 防护门禁。

### 下一步
1. 合并 PR #1 到 `main`（✅ 已完成）。
2. 启动 **Phase S（Spike）**：在 OPPO Find X10 与开发 Mac 上按 [docs/01-android-spec.md](docs/01-android-spec.md) 第 6 节逐项跑通 `droidplay-core` 验证清单（闸门 G1）。

---

## 2026-12-05 · Phase S（Spike）全部 8/8 项及闸门 G1 闭环通过

### 已完成
1. **工具链与隔离脚本就绪**：新增 [tools/spike_profile.py](tools/spike_profile.py)（S1 设备画像 + 16 KB 对齐检测）、[tools/spike_run.py](tools/spike_run.py)（独立 `HOME` 沙箱隔离），并修复 [tools/ci_check.py](tools/ci_check.py) 对 `engines/` / `.venv/` / `toolchains/` 的统一跳过规则。
2. **Phase S 全部 8/8 项真机实测通过（闸门 G1 放行）**（详录见 [docs/reviews/phase-s-spike-report.md](docs/reviews/phase-s-spike-report.md)）：
   - **S1**：OPPO Find X10（`PMW110`，MT6993，`Mali-G1-Ultra MC12`，4 KB 页，Vulkan 1.3.305 / 177 扩展，Android 17 / ColorOS V17.0.0，11.04 GiB RAM，`/data` 剩余 177.65 GiB）。
   - **S2 + S3 + S4**：《歧路旅人 2》v1.1.1（`0100A3501946E000`）264 s 产出 `331 MB` APK + `5.5 GB` `.romfs`，经 ColorOS `InstallGuideActivity` 装机并由 OBB 自动免手选挂载；卡纳尔布来因实机进局 `26–29 fps`（`GPU p50 9.8–11.2 ms`，`PSS 3.41 GiB`，0 报错）。
   - **S5**：《宝可梦 剑》v1.3.2（`0100ABF008968000`，含 2 项 DLC / 41,516 着色器）通过 `spv.zip` 压缩补丁将 `2.83 GiB` 着色器压至 `0.88 GiB` 突破独立 APK 上限；Find X10 3D 进局锁稳 **`30 fps`**（`GPU p50 16.4–22.6 ms`，首启 575 条管线累计编译 `8.42 s`，`PSS 1.70 GiB`，0 报错）。
   - **S6**：同一棵 `droidplay-core` 树复用解包缓存产出 `7.6 GB` Mac `.app`（`io.github.wufulin.castnx.macgame.0100a3501946e000`），Apple M5 Pro Metal `1920×1080` 出画正常（`GPU p50 5.6–5.9 ms`）。
   - **S7**：在独立 APK 暂停菜单补齐 `GameAppSaves` 导出/导入（`Android/media/<pkg>/{export,import}`），实测手机导出槽位 1 → Mac `.app` 读取进局并写出槽位 2（`MJSaveData2`）→ 推回手机确认导入（自动备份 `pre-import-*.zip` + `GameStart` 冷启前原子换档）→ 手机成功加载进局，双向闭环通过。
   - **S8**：使用 CastNX 独立包名 `io.github.wufulin.castnx.game.t<tid>`、私有 PKCS12 密钥 `castnx-user.p12` 与 `.so` `ZIP_STORED` 16 KB 对齐重封两款游戏，均通过 `spike_profile.py verify-apk` 并在 Find X10 上四包同机共存零冲突。
3. **回馈上游（2 个 PR 已提交）**：
   - [enjoyerofslop/droidplay-core#564](https://github.com/enjoyerofslop/droidplay-core/pull/564)：修复多包 `.nsz` 更新路径未刷新 Bug（含回归测试，114/114 通过）。
   - [enjoyerofslop/droidplay-core#565](https://github.com/enjoyerofslop/droidplay-core/pull/565)：`spv.zip` 内部 `ZIP_DEFLATED(level=1)` + 外层 APK `ZIP_STORED`，解锁 > 2 GiB 着色器游戏的 `--game-apk` 打包（JDK 21 全量 113/113 零跳过通过）。

### 下一步
1. 合并 `phase-s` 分支至 `main`（PR #2 已提交）。
2. 正式启动 **Phase P0（引擎与前端基线）**（✅ 已完成，见下方记录）。

---

## 2026-12-05 · Phase P0（引擎与前端基线）全部 4/4 项完成

### 已完成
1. **PR #2 与 Spike 空间清理**：
   - `phase-s` 已推送至远端并创建 PR #2（`wufulin/CastNX#2`）。
   - 清理本机与手机 Spike 临时构建产物：Mac 可用空间由 `44 GiB` 回收至 **`84 GiB`（+40 GiB）**，Find X10 可用空间由 `146 GiB` 回收至 **`178 GiB`（+32 GiB）**。
2. **P0.1 · 锁版本引擎管理与 `build-seeds`**：
   - 新增 [.upstream-ref](.upstream-ref)（锁定 `enjoyerofslop/droidplay-core@f9c4792d9a86`）、[tools/brand_config.py](tools/brand_config.py)、[tools/engine.py](tools/engine.py)（支持 `sync` / `stale` / `status` / `check` / `stamp-key` / `export` / `tree`）及 [patches/series](patches/series) + [patches/README.md](patches/README.md)。
   - 新增跨端共享构建种子补丁 `patches/apple/0001-build-add-shared-castnx-build-seeds-cache-for-mac-an.patch`（`dm/tools/build_seed.py` Schema v1 + APFS CoW 克隆 + `DMROMFS1` 完整性校验，同时接入 `build_ipa_from_nsp.py` 与 `build_android_from_nsp.py`）。
3. **P0.2 · 品牌、包名、签名密钥与 `DM_SAVE` 隔离**：
   - `patches/brand/0001-…`：独立 Android 包名 `io.github.wufulin.castnx.game.t<tid>`、Manifest 包名派生字段（permission / provider authority / taskAffinity）重写、CastNX 隔离数据目录、私有 PKCS12 密钥 `castnx-user.p12` 与 `.so` `ZIP_STORED` + 16 KB 对齐。
   - `patches/brand/0002-…`：macOS `DM_SAVE` / `DM_ROOT` 重定向至 `~/Library/Application Support/CastNX/saves/<tid>`、日志至 `~/Library/Logs/CastNX/`、iCloud 存档至 `CastNX Saves`，Mac/iOS 默认 Bundle ID 切换至 `io.github.wufulin.castnx.{macgame,iosgame}.<tid>`。
4. **P0.3 · Android 独立 APK 闭环补丁**：
   - 固化已提交上游的 PR #564（`.nsz` 更新路径刷新）与 PR #565（`spv.zip` 压缩），并新增 `--install-game-apk` 64 MiB 分块 SHA-256 校验推送 + `.romfs.sha256` 同哈希跳过、`GameStart` 自动发现 `Android/media/<pkg>/*.romfs` 以及 S7 实机验证通过的暂停菜单 `GameAppSaves` 导出/导入。
5. **P0.4 · 四层 SwiftPM 前端底座**：
   - 建立 [frontend/Package.swift](frontend/Package.swift)：`CastNXCore`（纯 Foundation/CryptoKit：`BrandConfig`、`CastNXPaths`、`EngineLayout`、`PlatformTarget`、`GameInputClassifier`）→ `CastNXModel`（`@MainActor`，零 SwiftUI/AppKit：`LibraryStore`、`EngineStatusStore`、`AppStore`）→ `CastNXLauncher`（`CastNXTheme`、`CastNXRootView`）→ `CastNXApp`。
   - Swift `EngineLayout.stampKey` 与 Python `tools/engine.py stamp-key` 实现字节级 SHA-256 一致；`tools/ci_check.py` 与 `.github/workflows/ci.yml` 新增四层导入边界及黄金测试门禁。
6. **全量验证门禁**：
   - `python3 tools/ci_check.py`：PASSED
   - `python3 tools/engine.py check`：PASSED（7 个补丁在 `f9c4792d9a86` 上全量干净应用）
   - `python3 -m unittest discover -s tools/tests -v`：7/7 PASSED（含真机工具链 `aapt2` + `javac` + `d8` + `zipalign -P 16` + `apksigner` PKCS12 黄金 APK 测试）
   - `swift test --package-path frontend`：7/7 PASSED（Swift 6.4.2，零警告零失败）

### 下一步
1. 推送 `phase-p0` 并合入（✅ 已在 `phase-p1` 上完整承接提交 `ee2105b`）。
2. 启动 **Phase P1（MVP 启动器 · 闸门 G2 → v0.1.0）**（✅ `P1.1`～`P1.6` 全部实现并通过自动化与真机探针验收，待完成闸门 G2 交互走通后发布 v0.1.0）。

---

## 2026-12-06 · Phase P1（MVP 启动器 · P1.1～P1.6）全部落地并通过真机探针与门禁

### 已完成
1. **P1.1 · 设计 Token 与内嵌 Manrope 主题**：
   - 新增共享数据源 [design/tokens.json](design/tokens.json) 与生成器 [tools/gen_tokens.py](tools/gen_tokens.py)（接入 `tools/ci_check.py` 做零漂移检查），自动生成纯 Foundation 常量 [DesignTokens.swift](frontend/Sources/KartoCore/DesignTokens.swift)。
   - 在 `CastNXLauncher` 内嵌官方可变字体 `Manrope-Variable.ttf` + `Manrope-OFL.txt`（SIL OFL 1.1），移植 S2Arm 样式与排版底座（[CastNXTheme.swift](frontend/Sources/KartoLauncher/KartoTheme.swift)、[LauncherTypography.swift](frontend/Sources/KartoLauncher/LauncherTypography.swift)），完整保留 `Apache-2.0` 文件头并标注 CastNX 修改。
2. **P1.2 · Home 主界面（画廊、全拼多音字检索、拖入归组、Switch 2 免密钥空状态）**：
   - 增强 [GameInputClassifier.swift](frontend/Sources/KartoCore/GameInputClassifier.swift)（递归子目录识别 `DLC/`、版本提取、体积统计、缺本体冲突警告），新增 [PinyinSearch.swift](frontend/Sources/KartoCore/PinyinSearch.swift)（支持中文/英文/TitleID/全拼及 `saierda`/`seerda` 等多音字，按 D-005 不做首字母缩写）与 [ProdKeysValidator.swift](frontend/Sources/KartoCore/ProdKeysValidator.swift)。
   - 实现 [HomeView.swift](frontend/Sources/KartoLauncher/HomeView.swift)、[HomeBackdropView.swift](frontend/Sources/KartoLauncher/HomeBackdropView.swift)、[TopBarView.swift](frontend/Sources/KartoLauncher/TopBarView.swift) 与 [MacDesktopHelpers.swift](frontend/Sources/KartoLauncher/MacDesktopHelpers.swift)（窗口级拖入、键盘 `←`/`→`/`Enter`/`Esc` 及 `GameController` 手柄导航）。
3. **P1.3 · 出包页、按平台引擎抽屉与工具链自检**：
   - 新增 [EngineCatalog.swift](frontend/Sources/KartoCore/EngineCatalog.swift)（精确对齐 NX2Apple 的 12 款 `MacNativeGames`、5 款统一构建存档互通名单及 `Kid with Sword` / `No Lag Kart` 白名单，多平台默认通用引擎，仅在不互通且涉及 Android 时显示警告）与 [ToolchainProbe.swift](frontend/Sources/KartoCore/ToolchainProbe.swift)（真实探测并支持原地修复引擎/Python venv/`.NET 10`/JDK 21/Android SDK/Xcode Metal 及 Mac 磁盘空间）。
   - 实现 [ExportView.swift](frontend/Sources/KartoLauncher/ExportView.swift)、[ExportEngineDrawerView.swift](frontend/Sources/KartoLauncher/ExportEngineDrawerView.swift) 与 [PreflightOverlayView.swift](frontend/Sources/KartoLauncher/PreflightOverlayView.swift)（四端平台卡、Switch 2 免密钥预检与原地修复）。
4. **P1.4 · ADB 设备层、`df /data` 空间预检与桌面端备份手机存档**：
   - 新增 [AdbClient.swift](frontend/Sources/KartoCore/AdbClient.swift)、[AndroidDeviceStore.swift](frontend/Sources/KartoModel/AndroidDeviceStore.swift) 与 [DeviceStatusViews.swift](frontend/Sources/KartoLauncher/DeviceStatusViews.swift)（完整覆盖 §4.4 七种空闲/连接态、ColorOS 优先 USB 调试指引、无线配对、`adb shell df -k /data` 空间差额预检，以及从 `/sdcard/Android/media/<pkg>/export/` 拉回手机导出存档到 `saves/<TID>/phone-backups/`）。
   - **OPPO Find X10 真机实测**：`AdbClient` 实时识别 `OPPO Find X10 · MT6993 · Android 17 · 剩余 175.8 GB · GPU Mali-G1-Ultra MC12`（自动判定 `Mali` 置灰 Turnip），`df -k /data` 5 GB 放行 / 1 TB 准确拦截并报出差额。
5. **P1.5 · 签名密钥强制备份弹窗（D-004）**：
   - 新增 [KeystoreManager.swift](frontend/Sources/KartoCore/KeystoreManager.swift)（持久化 `config/preferences.json`、真实调用 OpenJDK `keytool` 生成 RSA-2048 PKCS12 `castnx-user.p12` 并写盘校验备份副本、导入已有密钥强制勾选备份确认）与 [SigningKeyModalView.swift](frontend/Sources/KartoLauncher/SigningKeyModalView.swift)（560pt 宽、单行底栏不折行）。
6. **P1.6 · 进度页、实时构建管线、5 种失败恢复与完成卡片**：
   - 新增 [ExportSessionTypes.swift](frontend/Sources/KartoCore/ExportSessionTypes.swift)、[BuildLogParser.swift](frontend/Sources/KartoCore/BuildLogParser.swift)（解析 `--progress json` NDJSON 与控制台日志、识别 ColorOS 确认态 / 同哈希跳过 / `MiB/s` 真实速率、分类 5 种失败原因、诊断摘要自动脱敏用户目录/序列号/密钥）、[ExportPipelineRunner.swift](frontend/Sources/KartoCore/ExportPipelineRunner.swift)、[ExportSessionStore.swift](frontend/Sources/KartoModel/ExportSessionStore.swift)、[ExportSessionView.swift](frontend/Sources/KartoLauncher/ExportSessionView.swift) 与 [SessionPlatformCardView.swift](frontend/Sources/KartoLauncher/SessionPlatformCardView.swift)。
7. **桌面体验视觉升级（品牌 Logo、游戏封面/全屏渲染背景、macOS 26 Tahoe 窗口圆角规范）**：
   - 新增 CastNX 品牌视觉资源（`CastNXLogo.png` 顶栏徽标 + `CastNXDockIcon.png` Apple HIG Dock 图标 + 关于面板图标，[CastNXBrandAssets.swift](frontend/Sources/KartoLauncher/KartoBrandAssets.swift)）。
   - 新增隔离的封面与 16:9 渲染背景缓存管线（[ArtworkCache.swift](frontend/Sources/KartoCore/ArtworkCache.swift) + [ArtworkStore.swift](frontend/Sources/KartoModel/ArtworkStore.swift)，落盘于 `library/covers/`）：自动从 `api.nlib.cc` 获取 Switch 1 的 1080p/720p 宽屏主视觉与 512/256 正方形封面，并回退至 `ec.nintendo.com` 商店页支持 Switch 2（`0400...`）及自动居中裁切 1:1 封面；[HomeBackdropView.swift](frontend/Sources/KartoLauncher/HomeBackdropView.swift) 去除白/灰黑边并铺满整个窗口（Home 电影暗角遮罩 + 出包/进度页 42pt 柔焦氛围背景）。
   - 新增 [UnifiedTitlebarChrome.swift](frontend/Sources/KartoLauncher/UnifiedTitlebarChrome.swift)（启用原生 `NSToolbar` `.unified` 样式与 `.none` 分隔线），让 macOS 26 Tahoe 原生应用 **26pt 连续同心窗口大圆角**（同步更新 [design/tokens.json](design/tokens.json) `radii.window: 26.0` 与同心内圆角 `emptyCard: 22` / `modal: 20` / `tile: 18` / `card: 16`，右上角 `32pt` 胶囊按钮 `10pt` 边距 `10 + 16 = 26pt` 严格同心，拖拽高亮框同步同心），红黄绿交通灯垂直居中于 52pt 顶栏中轴，且全量 10 张实时 WindowServer 截图走查无遮挡、无白块。
8. **全量门禁与桌面二进制实测**：
   - `python3 -B tools/ci_check.py`：**PASSED**（含 `design/tokens.json` 零漂移校验、品牌隔离、Swift 四层边界与 `< 800` 行检查；最大文件 691 行）
   - `python3 -B tools/engine.py check`：**PASSED**
   - `python3 -B -m unittest discover -s tools/tests -v`：**7/7 PASSED**
   - `swift test --package-path frontend`：**21/21 PASSED**（含 `CastNXCoreTests` 13 项、`CastNXModelTests` 5 项、`CastNXLauncherTests` 3 项，验证内嵌 Manrope 加载与 Apache-2.0 头）
   - `CASTNX_LIVE_HARDWARE_TEST=1 swift test ... testLiveHardwareProbeOnFindX10AndMac`：**PASSED**（OPPO Find X10 实时探针 + 本机工具链探针 + 真实 `keytool` PKCS12 备份生成）
   - `CastNXApp` 桌面可执行程序隔离沙箱启动实测：正常拉起零报错并自动初始化隔离数据目录。

### 下一步
1. **执行闸门 G2 真机端到端验收**（✅ 已完成，见下方记录）。
2. 发布 **v0.1.0（MVP）** 并进入 **Phase P2**（免 JDK `mkapk` 精简打包、跨端存档中心与空间清理 `FreeSpaceView`）。

---

## 2026-12-07 · 闸门 G2 实机验收全项通过（MVP v0.1.0 达标）

### 已完成
1. **双端 × 双类型游戏端到端实机通过**（完整报告见 [docs/reviews/gate-g2-acceptance-report.md](docs/reviews/gate-g2-acceptance-report.md)）：
   - **入库、封面与密钥门禁**：拖入 `prod.keys`、《歧路旅人 2》（`.nsz` + 更新 + DLC）、《宝可梦 剑》（`.xci` + 更新 + 2 DLC）与 Switch 2 `.nup` 均正确归组并拉取 1:1 封面与 16:9 渲染主视觉；D-004 密钥硬门禁在备份前可靠拦截，生成 `castnx-user.p12` 并 SHA-256 校验备份后放行。
   - **2D 游戏《歧路旅人 2》（`0100A3501946E000`）**：Mac `.app`（7.7 GB，58–60 fps，存档/日志严格隔离在 `CastNX/saves/` 与 `Logs/CastNX/`）与 Find X10 独立 APK（356 MB 16 KB 对齐 + 5.5 GB `.romfs` 免手选自动挂载，`GPU p50 2 ms`）均实机进局。
   - **3D 游戏《宝可梦 剑》（`0100ABF008968000`）**：Mac `.app`（16.9 GB，锁稳 30.0 fps，`GPU p50 4.50 ms`，构建工作目录隔离在 `CastNX/build-work/`）与 Find X10 独立 APK（956 MB 16 KB 对齐 + 12.12 GiB `.romfs` 23.6 MiB/s 零重传全量 SHA-256 校验一致）双包共存零冲突，免手选挂载直达 3D 球场开场画面（`GPU p50 4 ms`）。
   - **手机存档导出 → CastNX 桌面拉回备份**：从 Find X10 暂停菜单导出《歧路旅人 2》存档后，通过 `AdbClient.backupPhoneSaves` 0.95 秒拉回 `phone-backups/*.zip` 并验证内含完整 `saves/0100A3501946E000/MJSystemData`。
2. **现场捕获并闭环修复 6 项真机问题**：
   - 升级 `patches/android/0003` 的 `adb_push_verified` 为 16 MiB + `adb push -z brotli` 校验分块与 4 MiB 自动降级重试（彻底解决 Find X10 USB 大块偶发静默翻转，实测 12.12 GiB 零重传通过），并上报真实 `MiB/s`；
   - 修复 macOS 26 iCloud 云盘 TCC 直写拦截（`KeystoreManager` 检测权限 + `SigningKeyModalView` 自动走访达授权弹窗并补充文稿目录快捷项）；
   - Mac 构建统一通过 `--work-dir` 收口至 `CastNX/build-work/<TID>` 并修正 `patches/brand/0002` 结尾日志路径文案；
   - 修复 `BuildLogParser` / `ExportSessionStore` 推送期里程碑回退与 ColorOS `pm install` 超时归类（附单元测试回归防护）。

### 下一步
1. 推送 `gate-g2` 分支合入 `main` 并发布 **v0.1.0（MVP）**（✅ 已完成，`v0.1.0` 已打标发布）。
2. 启动 **Phase P2**（✅ 全部 3/3 项已完成，见下方记录）。

---

## 2026-12-07 · Phase P2（打包精简与体验扩展 · P2.1～P2.3）全部完成

### 已完成（详录见 [docs/reviews/phase-p2-verification-report.md](docs/reviews/phase-p2-verification-report.md)）
1. **P2.1 · 免 JDK / 免 Android `build-tools` 精简打包**：
   - 新增 [tools/build_dex_template.py](tools/build_dex_template.py) 并入仓预编译 DEX 模板 [tools/dex_template/classes.dex](tools/dex_template/classes.dex)（`161,116` 字节）与默认图标，并接入 `tools/ci_check.py` 一致性校验。
   - 新增补丁 `patches/android/0005-android-add-jdk-free-mkapk-and-apksign-standalone-ap.patch`（严格仅移植 `shirai91/nx2android` 的 MIT `nxnative/` 子目录）：实现流式 ZIP32 + 16 KiB `.so` 页对齐 + 1 MiB 分块 APK v2 签名 + 系统 `/usr/bin/openssl` 免 JDK PKCS#12 密钥兼容（与 v0.1.0 OpenJDK `castnx-user.p12` 证书 SHA-256 指纹完全一致）。
   - 更新 [ToolchainProbe.swift](frontend/Sources/KartoCore/ToolchainProbe.swift)、[KeystoreManager.swift](frontend/Sources/KartoCore/KeystoreManager.swift) 与 [ExportPipelineRunner.swift](frontend/Sources/KartoCore/ExportPipelineRunner.swift)，并在剥离 `PATH=/usr/bin:/bin` 且无 `--sdk` 环境下实测出包，经 Google `apksigner verify`、`aapt2 dump`、`zipalign -c -P 16` 与 `spike_profile.py verify-apk` 全量交叉验签通过。
2. **P2.2 · 跨端存档互推中心与存储空间可视化清理（`FreeSpaceView`）**：
   - 新增 [SaveVaultManager.swift](frontend/Sources/KartoCore/SaveVaultManager.swift)、[SaveCenterStore.swift](frontend/Sources/KartoModel/SaveCenterStore.swift) 与 [SaveCenterView.swift](frontend/Sources/KartoLauncher/SaveCenterView.swift)：支持 Mac ↔ Android 双向存档备份、SHA-256 校验推送（自动清理旧 `import/*.zip`）、覆盖前包内容预览与 `pre-restore-*.zip` 自动回滚备份。
   - 新增 [StorageManager.swift](frontend/Sources/KartoCore/StorageManager.swift)、[StorageStore.swift](frontend/Sources/KartoModel/StorageStore.swift) 与移植自 S2Arm 的 [FreeSpaceView.swift](frontend/Sources/KartoLauncher/FreeSpaceView.swift)（完整保留 `Apache-2.0` 文件头与 CastNX 修改标注）：5 项可重建清理类别与全局存储总览，编译期 + 运行期双重锁定存档、密钥与外部源文件，UI 存档行加锁且无勾选框，经 13 张实时 WindowServer 截图走查确认无遮挡、无截断。
3. **P2.3 · Mali 路径问题最小复现与上游 PR**：
   - 定位并修复 `dm/android/spv_readonly.h`（Mali `!vertexPipelineStoresAndAtomics` 重写器）的 3 项写追踪缺陷（只读 SSBO `OpLoad` 标量传入 `OpFunctionCall` 误报、遗漏 `OpAtomicFMinEXT`/`OpAtomicFMaxEXT`/`OpAtomicFlagTestAndSet`/`OpAtomicFlagClear`、遗漏 `OpBitcast`/`OpSelect`/`OpPhi` 指针合流）及 `dm/tools/tests/test_spv_readonly.py` macOS 宿主编译失败问题。
   - 已提交上游 PR [enjoyerofslop/droidplay-core#567](https://github.com/enjoyerofslop/droidplay-core/pull/567)，并同步固化为本仓补丁 `patches/android/0006-android-fix-spv-readonly-mali-write-tracking-and-ato.patch`；在 40,506 个真实顶点着色器（《歧路旅人 2》3,820 + 《宝可梦 剑》36,686）上全量通过 `spirv-val`。
4. **OPPO Find X10 现场真机抽检通过**：
   - 在剥离 `PATH=/usr/bin:/bin` 且省略 `--sdk` 条件下 `3.30 s` 产出 `356 MB` 免 JDK 《歧路旅人 2》APK（`p2-jdkfree`），`adb install -r` **`12 s` 直接覆盖安装**到已装 v0.1.0 包的 Find X10（免卸载、`firstInstallTime` 与存档保留），启动自动挂载 `5.87 GB` `.romfs` 稳定渲染 2,200+ 帧（`frame time p50 16.66 ms`，`GPU p50 13.14 ms`，`0 [RED]`）。
   - 现场检查真实 Mac 存档目录捕获并修复 `DM_SAVE` 路径（`saves/<TID>/save/` 与 `save_device/`，与同级 `pso_archive/` / `pso_user.tsv` 隔离），拆分 `SaveVaultTypes.swift` 保持单文件 `< 800` 行，并真机跑通 Find X10 `export/` 拉取 → 预览恢复 → 机端 `sha256sum` 校验推送闭环。

### 下一步
1. 推送 `phase-p2` 分支合入 `main`（✅ 已合入并打标发布 **`v0.2.0`**）。
2. 启动下一阶段：**Phase I（iOS 26+ 共享壳出包，✅ 已合入并打标 `v0.3.0`）** 与 **Phase W（Windows 11 x64 原生重编译探索与启动器，见下方记录）**。

---

## 2026-12-07 · Phase I（I1 · iOS 26+ 共享壳出包）完成并通过 iPhone 15 真机实测

### 已完成（详录见 [docs/reviews/phase-i-ios-shell-report.md](docs/reviews/phase-i-ios-shell-report.md)）
1. **引擎补丁队列扩展（`patches/apple/0002`～`0004`，合计 12 项补丁）**：
   - `patches/apple/0002-ios-add-bc-cpu-decode-and-gpu-bc-to-astc-4x4-transco.patch`：为无硬件 BC 压缩纹理的 iPhone GPU（如 A16）增加 GPU BC1–3 → ASTC 4×4 实时转码、GPU BC1–5 解压与 CPU `bcdec` 兜底（`BC6H → RGB9E5`、BC7、3D），移除非 BC GPU 启动阻断。
   - `patches/apple/0003-ios-support-DMMSLTR1-shader-trailer-in-romfs.img.patch`：支持在 `16 KiB` 对齐 `romfs.img` 尾部追加 64 字节 `DMMSLTR1` 着色器归档，保持 Android `fd:` 挂载与 `DMROMFSID1` 身份尾挂字节不变（`test_msl_trailer.py` 3/3 PASS）。
   - `patches/apple/0004-ios-add-shell-framework-build-mode-for-CastNX-shell.patch`：`build_ipa_from_nsp.py --shell-framework`（`DM_FRAMEWORK_ONLY`）模式产出独立 `DmGame<TID>.framework`（`-mcpu=apple-m1`、`-D_mh_execute_header=_mh_dylib_header`），`compile_check.py` 266 + 8 项 0 失败。
2. **CastNX 独立 iOS 26+ 共享壳（[ios-shell/](ios-shell/)）**：
   - 新建 [project-shell.yml](ios-shell/project-shell.yml)、[build_shell.sh](ios-shell/build_shell.sh) 与 `ios-shell/App/`（完全隔离的 `io.github.wufulin.castnx.shell`、URL Scheme `castnx`、`com.apple.developer.kernel.increased-memory-limit`、`.nxpart.NNN` 分块拼接、`DMMSLTR1` 尾挂校验与 `DM_SHELL_PLAY` 启动参数），并纳入 `tools/ci_check.py` 品牌隔离校验。
3. **SwiftPM 四层前端全链路解锁 iOS**：
   - `CastNXCore`：解锁 `.iOS` 平台并新增 [AppleDeviceControl.swift](frontend/Sources/KartoCore/AppleDeviceControl.swift)、[AppleDeviceDiscovery.swift](frontend/Sources/KartoCore/AppleDeviceDiscovery.swift)、[IOSShellLibrary.swift](frontend/Sources/KartoCore/IOSShellLibrary.swift)、[IOSShellInstall.swift](frontend/Sources/KartoCore/IOSShellInstall.swift)（APFS CoW 克隆 + `DMMSLTR1` 尾挂追加、免费团队自动降级、256 MiB `.nxpart` 断点续传兜底）。
   - `CastNXModel` / `CastNXLauncher`：新增 [AppleDeviceStore.swift](frontend/Sources/KartoModel/AppleDeviceStore.swift)、[ExportSessionPreflight.swift](frontend/Sources/KartoModel/ExportSessionPreflight.swift) 与 [IOSDeviceBarView.swift](frontend/Sources/KartoLauncher/IOSDeviceBarView.swift)，打通出包页设备/签名团队选择条、Wi-Fi USB 线缆提示、A16 BC→ASTC 徽章、5 阶段 iOS 里程碑与完成卡片；所有 `.swift` 文件均 `< 620` 行，实时 WindowServer 截图新增 `14-export-ios-shell.png` 与 `15-session-ios-completed.png` 走查通过。
4. **物理 iPhone 15（`iPhone15,4`，Apple A16 GPU，iOS `27.2.1`）端到端实测通过**：
   - 复用共享种子产出《歧路旅人 2》v1.1.1（`0100A3501946E000`）`DmGame0100A3501946E000.framework`（`138.1 MiB`，`13,980/13,980` Metal 着色器）、`romfs.img`（`7.39 GiB`，含 `DMMSLTR1` 尾挂 `b-1a0d0a59a263`）与签名版 `CastNX.app`（`163.1 MiB`，`io.github.wufulin.castnx.shell`，与机内既有 `org.nxnative.*` 共存零冲突）。
   - 经 USB-C `226 s`（`33.5 MiB/s`）推送 `7.39 GiB` 镜像并自动拉起进局：实时启用 `BC1-3 → ASTC 4x4` GPU 转码、`BC1-5` GPU 解压与 `BC6H → RGB9E5`，预热 837 条管线仅 `4.96 s`，稳态渲染 **`58.0 fps`**（`frame time p50 16.64 ms / p95 17.63 ms`，`GPU p50 13.73 ms / p95 14.92 ms / max 15.49 ms`，`CPU 0.63 W`，内存常驻 `2335 MB` / 距系统上限余量 **`1760 MB`**，音频 `2000` 回调 `0 underruns`，280 行日志 **`0` 条 `[RED]` 报错**）。
5. **合规与测试同步**：更新 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)、[NOTICE](NOTICE)、[patches/README.md](patches/README.md)，新增 [test_phase_i_ios_shell.py](tools/tests/test_phase_i_ios_shell.py)（4 项）、[PhaseICoreTests.swift](frontend/Tests/KartoCoreTests/PhaseICoreTests.swift)（5 项）与 [PhaseIModelTests.swift](frontend/Tests/KartoModelTests/PhaseIModelTests.swift)（1 项）。

---

## 2026-12-07 · Phase W1 技术选型、跨平台 Rust 核心层、Tauri 2 启动器原型与 W0 实测套件（Mac 先行阶段）

### 已完成
1. **技术选型定案（[docs/05-decision-log.md](docs/05-decision-log.md) D-009 & [docs/06-windows-w1-design.md](docs/06-windows-w1-design.md)）**：
   - 经源码与许可证核查（确认 `LNPANDY/NX2Apple/frontend-qt` 为 Python + PySide6 `QWidgets` / LGPL-3.0，WinUI 3 无法在 Mac 迭代），正式选定 **Tauri 2（纯 Rust 跨平台核心层 `castnx-core` + 系统 WebView2 + 零打包标准 ES Module 前端 `windows/ui/`）**。
   - 复用 `kirikae` 必需的 Rust (`cargo`) + MSVC，**无需在 RTX 4060 目标机额外安装 Node.js / npm**，许可证全链路 MIT / Apache-2.0（同步更新 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) 与 [NOTICE](NOTICE)）。
2. **三端设计 Token 单源零漂移与 CI 门禁扩展**：
   - 扩展 [tools/gen_tokens.py](tools/gen_tokens.py)，由单一真源 [design/tokens.json](design/tokens.json) 同步生成 `DesignTokens.swift`、[windows/ui/tokens.css](windows/ui/tokens.css) 与 [windows/crates/castnx-core/src/design_tokens.rs](windows/crates/karto-core/src/design_tokens.rs)（`--check` 零漂移校验）。
   - 扩展 [tools/ci_check.py](tools/ci_check.py)（新增 `.exe`/`.dll`/`.msi`/`.pdb`/`.nx` 禁止提交防护、`windows/` 品牌隔离与 `< 800` 行 Rust 文件上限、`windows/ui/` 离线零外网 URL 检查）与 [.github/workflows/ci.yml](.github/workflows/ci.yml)（新增 `ubuntu-latest` + `windows-latest` 矩阵运行 `cargo test -p castnx-core -p castnx-core-cli`）。
3. **纯 Rust 跨平台核心层（[windows/crates/castnx-core](windows/crates/karto-core/src/lib.rs) + [castnx-core-cli](windows/crates/karto-core-cli/src/main.rs)）**：
   - 完整对齐 `CastNXCore` 并扩展 Windows 11 x64 能力：`brand.rs`（`io.github.wufulin.castnx.win`）、`paths.rs`（`%LOCALAPPDATA%\CastNX\` 与 `CASTNX_DATA_DIR` 隔离）、`engine_layout.rs`（与 `tools/engine.py stamp-key` 字节级 SHA-256 一致）、`classifier.rs`（支持 NSP/XCI/NSZ/XCZ、Kirikae `.dnsp`/解密目录、Switch 2 `.nup`/`.nx` 免密钥归组）、`prod_keys.rs`、`catalog.rs`（向下兼容 macOS `catalog.json`）、`windows_engines.rs`（严格仅限 MIT/Apache-2.0/0BSD：`kirikae` 短 `CARGO_TARGET_DIR` + `KIRIKAE_SAVES` 隔离、`totk-pc-recomp`、`mkw-recomp`、W2 规划 `droidplay-x64` 占位，及 Windows→Android 免 JDK `build_android_from_nsp.py` 命令规划）、`toolchain.rs`（D-008 拒绝 Windows on Arm、Vulkan 1.3 解析、Rust/MSVC/Git OpenSSL/NDK/.NET 10 探针）、`adb.rs`（7 种空闲态、Mali 自动置灰 Turnip、`df -k /data`）、`keystore.rs`（D-004 强制备份硬门禁）、`build_log.rs`（`droidplay-core` NDJSON + `KIRIKAE_STATS=1` + 脱敏）、`storage.rs`（`FreeSpaceView` 编译期+运行期双锁存档）及 `save_vault.rs`（纯 Rust `zip` 预览与 `pre-restore-*.zip` 自动回滚）。
   - 25 项纯 Rust 单元测试全绿（耗时 0.06 s），最大 `.rs` 文件 631 行。
4. **Tauri 2 桌面壳（[windows/src-tauri](windows/src-tauri/src/main.rs)）与零打包前端原型（[windows/ui](windows/ui/index.html)）**：
   - 封装 18 项强类型 IPC 命令与流式子进程取消器（`runner.rs`），内嵌 `Manrope-Variable.ttf`、`CastNXLogo.png` 与 PNG/ICO 图标；`windows/ui/bridge.js` 自动支持 **Tauri 实时 IPC** 与 **浏览器离线交互原型**双模式，覆盖 Home（含非阻断空状态与手柄/键盘导航）、出包页四平台卡与引擎抽屉、预检、D-004 签名密钥弹窗、进度页、存档中心与锁存档 `FreeSpaceView`。
   - 在本机 macOS 直接完成 `castnx-win` 编译与实窗口启动截图走查：成功修复 Serde tagged enum `rename_all_fields = "camelCase"` 问题（实测顶栏实时识别已插线的 **`OPPO Find X10 · 已连接`**）并启用深色原生标题栏与对齐首启双栏卡片。
5. **W0 RTX 4060 实测套件与一键核验脚本**：
   - 新增 [tools/w0_benchmark.py](tools/w0_benchmark.py)（`profile` / `kirikae` / `record` / `render-report`，严格不编造未测数值）、[tools/windows_verify.ps1](tools/windows_verify.ps1)（Windows 11 x64 一键跑全门禁 + 构建 `castnx-win.exe`）与 [tools/tests/test_w0_w1_windows.py](tools/tests/test_w0_w1_windows.py)。

---

## 2026-12-08 · RTX 4060 Windows 11 x64 实机联调（W1 原生构建验收 + W0 Kirikae Pass 1/2 PGO 基准）

### 已完成（详录见 [docs/reviews/phase-w0-benchmark-report.md](docs/reviews/phase-w0-benchmark-report.md)）
1. **远程环境部署与 W1 Windows 11 x64 原生构建全绿**：
   - 在 `wufulin win11`（`NVIDIA GeForce RTX 4060 Laptop GPU` / Vulkan `1.3.278` / `20` 线程 / `31.63 GiB` RAM，数据与工具链全部隔离在 `D:`）注册 Paseo 工作区 `CastNX · Win11 4060 (Phase W)`（`D:\CastNX`），完成 Rust `1.100.1`、VS 2022 Build Tools C++（`D:\BuildTools`）、`.NET SDK 10.0.404`、`droidplay-core` 与 `Cor3Duo/kirikae v0.1.2` 就绪。
   - `tools\windows_verify.ps1` 全 5 步通过（`ci_check.py`、`engine.py check`、`w0_benchmark.py profile`、`cargo test` 26/26、`cargo build -p castnx-win` 6m 27s 产出 `castnx-win.exe`）；实机启动 `castnx-win.exe` 验证 WebView2 窗口（`TITLE=CastNX`）正常运行并优雅退出。
2. **W0 · `Cor3Duo/kirikae v0.1.2`《宝可梦 剑》（`0100ABF008968000` v1.0.0）Pass 1 + Pass 2 PGO 实测**：
   - 经局域网传入完整《宝可梦 剑》本体 XCI（`10,622,726,144 B`）、更新 NSP（`3,145,514,571 B`）与 2 个 DLC，使用 `.NET 10` `nx_extract.exe` 解密后 `kirikae info` 测得 **`9,795,824` 条 ARM64 指令中 `97.39%` 静态提升**。
   - **Pass 1（无 `.profile`）**：冷构建 **`204.95 s`**（`418.42 MiB` EXE，单轮空间 `21.16 GiB`）；RTX 4060 Vulkan 正常初始化，`43.6 s` 抵达 `hid 525`、`45.5 s` 在 `friend:u` cmd 0 桩函数处空指针崩溃（`nn::friends::GetFriendList`），产出 `1,213 B` `.profile`。
   - **Pass 2（使用 Pass 1 `.profile` PGO）**：热缓存重编仅 **`86.44 s`**（**2.37× 提速**），启动至 Vulkan / `hid 525` 由 `43.6 s` 降至 **`3.1 s`（14.06× 提速）**；核验 `kirikae` 源码确认 `KIRIKAE_SAVES` 环境变量直控存档根目录。
3. **现场捕获并修复 4 项 Windows 真机跨平台问题**：
   - 双显卡 Optimus 核显/独显优先级与 Git GNU `link.exe` 误判（`b2ec917`）；
   - 修复 [tools/build_dex_template.py](tools/build_dex_template.py) 与 `patches/android/0005`（`mkapk.py`）在 Windows `WindowsPath` 大小写不敏感排序下导致的 `classes.dex` 模板 SHA-256 漂移；
   - 扩展 [tools/w0_benchmark.py](tools/w0_benchmark.py) 解析 Kirikae v0.1.2 真实日志（`native calls, ... interpreted` / `without the limit`）并修正 MSVC 未装文案。

---

## 2026-12-08 · Phase W1（Windows 11 x64 启动器 MVP）实机双端出包验收通过

### 已完成（详录见 [docs/reviews/phase-w1-acceptance-report.md](docs/reviews/phase-w1-acceptance-report.md)）
1. **双端出包管线加固与零 JDK Windows 环境闭环**：
   - 新增 `tools/windows_kirikae_build.py`（后按 D-011 退役移除）自动承接加密 XCI/NSP 解密、`.profile` 自动复用与隔离 `BaseIntermediateOutputPath`；升级 [toolchain.rs](windows/crates/karto-core/src/toolchain.rs) 支持嵌套 `kirikae.exe`、用户空间 `.NET 10` / Android SDK 探测与 Python 3.12+ 硬校验；修复 [runner.rs](windows/src-tauri/src/runner.rs) 并发 `stdout`/`stderr` 流防 Windows 管道死锁，并新增 `catalog::record_export_artifact` + `record_export_completion` IPC 与双平台进度切换。
   - 在 `wufulin win11`（`D:` 盘）部署 `Python 3.12.16` 隔离 venv 与最小化 Android SDK（仅 `platform-tools` + `cmake;3.22.1` + `ndk;28.2.13676358`，零 JDK、零 `build-tools`），`castnx-core-cli.exe probe` 全 `11/11` 组件绿灯（`allReady: true`）。
2. **全程无需 Mac、无需 JDK 的双端实机出包验收（《宝可梦 剑》 `0100ABF008968000`）**：
   - **D-004 密钥门禁**：经 Git OpenSSL 生成 `castnx-user.p12` 并完成 SHA-256 备份核验（`ebe45d954e35f9be...`）。
   - **Windows `.exe`**：从原始加密 `.xci` 自动解密并经 `kirikae v0.1.2` + MSVC 构建完成（全链路 `192.57 s`，其中 Kirikae `40 s`），产出 `kirikae-dump.exe`（`418.42 MiB`，`PE\x00\x00` / `0x8664`）。
   - **Android 独立 `.apk` + `.romfs`**：在 Windows 11 上全 8 阶段走通（含 `v458752` 更新 + 2 项 DLC + `41,516` 着色器零失败翻译 + NDK/CMake 编译 + 免 JDK `mkapk`/`apksign v2` 封包仅 `6.89 s`），产出 `Pokémon Sword.apk`（`942.22 MiB`）与 `Pokémon Sword.romfs`（`12.12 GiB`）；4 个 `.so` 全量通过 16 KB 对齐检验，`APK Sig Block 42` v2 签名与隔离包名 `io.github.wufulin.castnx.game.t0100abf008968000` 均核验通过。
   - **`castnx-win.exe` 实机桌面截屏**：确认 Windows 11 WebView2 窗口正常渲染 `全部 1` · `Windows 可玩 1` · `已出 Android 包 1` 与 `Pokemon Sword` 双端 `WIN` + `APK` 徽标。
3. **关闭 `W1`**：已在 [feature_list.json](feature_list.json) 将 `W1` 状态更新为 `done`。

### 下一步
1. 合入 PR #7（`phase-w1-design-w0-benchmark` → `main`）（✅ 已合入 `e63a238`）。
2. 为 Kirikae 实现 `friend:u` 空好友服务，将《宝可梦 剑》在 RTX 4060 上推进至实机出画并记录真实帧率（✅ 已完成，见下方记录）。

---

## 2026-12-08 · PR #7 合入 `main` 与 Kirikae MIT `friend:*` 插件 RTX 4060 实测

### 已完成
1. **PR #7 合入主干（`e63a238`）**：合并解决 `origin/main`（Phase I1 iOS `v0.3.0`）两处冲突，经 12 项引擎补丁、`ci_check.py`、19/19 Python 测试、26/26 Rust 测试与 25 项 Swift 测试全绿后合入 `main`。
2. **最小 MIT Kirikae `--plugin`（`tools/kirikae_plugins/castnx_friend_plugin/src/lib.rs` + `stage_plugin.py`，后按 D-011 退役移除）**：
   - 为 `kirikae-rt/src/services/mod.rs` 幂等提供 10 行 `services::register` 服务注册钩子，并实现离线 `friend:*`（`IServiceCreator` / `IFriendService` / `INotificationService`），同步接入 `tools/windows_kirikae_build.py` 与 [tools/w0_benchmark.py](tools/w0_benchmark.py)。
3. **RTX 4060 实机推进至 `1920×1080` Vulkan 首帧呈出与 `100.0%` Native 命中**（详录见 [docs/reviews/phase-w0-benchmark-report.md](docs/reviews/phase-w0-benchmark-report.md)）：
   - **Pass 3（Pass 1 `.profile` + `castnx-friend-plugin`）**：`44.98 s` 重编，零崩溃越过 `friend:u` cmd 0 / `GetFriendList`，成功在 RTX 4060 创建 `1920×1080`（`B8G8R8A8_SRGB` / `MAILBOX`）Vulkan 交换链、编译 `6` 条管线、执行 `34` 次提交 / `6` 次 draw / `117` 次 clear 并**呈出首帧**（`display: first frame presented`），Native 命中率从 `1.13%` 跃升至 **`66.99%`**。
   - **合并 PGO（Pass 1+3 共 `254` 项地址 + `castnx-friend-plugin`）**：重编耗时降至 **`27.14 s`**（较 Pass 1 提速 **7.55×**），实测 **`35,174,463` native calls / `0` interpreted（`100.0%` Native 执行）**。
   - 精准定位下一处上游运行时阻塞点：首帧呈出后 `InterProcessEventImplByHorizon::TryWait` 对未知句柄 `0x20046` 轮询 `SVC 0x18`，属 `kirikae-rt` 上游事件句柄生命周期问题，稳态帧率诚实保持 `未测`。

### 下一步
1. 可向 `Cor3Duo/kirikae` 上游反馈 `services::register` 插件服务钩子、`friend:u` 离线空服务与 `0x20046` 事件句柄复现日志；或补充《王国之泪》1.2.1 /《马力欧卡丁车世界》实测以闭环 `W0`。
2. 进入 **Phase W2 / W3**（`droidplay-core` x64 宿主与 Windows ↔ ARM64 跨端存档迁移）（✅ **Phase W2 已完成**，见下方记录）。

---

## 2026-12-08 · Phase W2（`droidplay-core` Windows 11 x64 四端同源宿主 `droidplay-x64`）全链路落地与 RTX 4060 实机验收通过

### 已完成（详录见 [docs/reviews/phase-w2-droidplay-x64-report.md](docs/reviews/phase-w2-droidplay-x64-report.md)）
1. **架构决策与许可合规（D-010）**：
   - 追加决策 [D-010](docs/05-decision-log.md) 与设计文档 [docs/07-windows-w2-x64-host-design.md](docs/07-windows-w2-x64-host-design.md)，选定 `llvm-mingw`（UCRT x86_64 Clang，ISC / Apache-2.0 WITH LLVM-exception）+ `lioncash/dynarmic`（0BSD）+ `Boost` 头文件（BSL-1.0），同步更新 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) 与 [NOTICE](NOTICE)。
2. **W2.0 · `dynarmic` 探针验证**：
   - 在 `wufulin win11`（`D:\CastNX-Data\toolchains\`）编译安装 `dynarmic`（`a41c3802`）与 `llvm-mingw`（Clang 23.1.7），`t_x64_spike.cpp` **6/6** 通过（含真实《宝可梦 剑》`sdk` `strlen`、TLS/SVC、10 参+浮点+嵌套回调用、4 线程 `ExclusiveMonitor` 与 VEH `PAGE_READONLY` 脏页追踪）。
3. **W2.1 · `dm/windows_x64/` 核心宿主与无头启动**：
   - 新增 `DM_TARGET=x64` 改写支持（`nso_asm.py`/`patch_nso.py`）、29 个 Darwin/POSIX 兼容头、`plat_windows.c`、`x64_bridge.{h,c}`、`x64_jit.{h,cpp}`、743 槽 NVN 适配器生成器及 `libvpx` 通用 C 配置生成器，并在共享 `dm/host` + `hle_nvn.c` 完成 `constructor(101)` 注册顺序、`dm_x64_thread_exit` 优雅退线程与 NTFS 事务存档恢复适配。
   - 无头启动（`DM_GFX=null`）实测《宝可梦 剑》v1.3.2 + 2 DLC 102.1 ms 加载 4 模块（`426` 强制接管、`stubs=0`），稳态呈出 600+ 帧（p50 `33.60 ms`），0 `[RED]`。
4. **W2.2 · Win32 Vulkan 渲染 + WASAPI 音频 + XInput/键盘（RTX 4060 实机 3D 验证）**：
   - 复用 `dm/android/gfx_vk.c`（最小化 `VK_KHR_win32_surface` 守卫 + 双显卡独立 GPU 优先选择，支持 `DM_VK_GPU` 覆盖），新增 `vk_driver_win.c`、`front_windows.c`（Win32 窗口、sRGB 交换链、XInput 4 手柄与键盘映射）与 `audio_wasapi.c`（WASAPI 共享事件模式 + 无设备静默回退）。
   - **RTX 4060 实机 60 s 3D 实测**：完整通过语言选择 → 角色确认 → 存档提示 → 伽勒尔体育场洛兹 3D 开场过场，1920×1080 锁定 **`30.0 FPS`（p50 `33.35 ms` / p95 `41.12 ms`）**，GPU 负载 **`3.63–11.65 ms`**（热缓存复启仅 **`1.79 ms`**），`143` 条图形管线 0 失败并落盘 `1.28 MB` `pipeline.cache`（热启动 `157 ms` 重建，提速 ~15×），`10,000` 次 WASAPI 5 ms 音频回调 **`0` underrun / `0.0 ms` 补零**，6 张 1920×1080 实机截图目视核验零瑕疵。
5. **W2.3 · 打包脚本、锁版本补丁队列与 Windows 启动器开放 `droidplay-x64`**：
   - 新增 `engine/scripts/build_windows_x64_from_nsp.py`（复用 `build-seeds`、`DM_TARGET=x64` 重写与 Vulkan SPIR-V 缓存），实机 40 s 产出 `PokemonSword-W2`（`14.36 MiB` EXE + `castnx-win.json` + `Launch.bat` + `README-SELF-USE-ONLY.txt`）并通过 `Launch.bat` 冒烟启动。
   - 全量导出 5 份规范补丁至 `patches/windows_x64/` 并登记于 [patches/series](patches/series) 与 [patches/README.md](patches/README.md)，`python3 -B tools/engine.py sync --force && python3 -B tools/engine.py check` **17/17 补丁零漂移通过**。
   - 在 [windows_engines.rs](windows/crates/karto-core/src/windows_engines.rs)、[x64_toolchain.rs](windows/crates/karto-core/src/x64_toolchain.rs)、[toolchain.rs](windows/crates/karto-core/src/toolchain.rs)、[commands.rs](windows/src-tauri/src/commands.rs) 与 [windows/ui](windows/ui/views.js) 正式开放 `droidplay-x64`（四端同源 `DM_SAVE`，支持 Switch 1/2 完整更新与 DLC），关闭 [feature_list.json](feature_list.json) 中的 `W2`。

### 下一步
1. 进入 **Phase W3**（Windows `kirikae` / 特调引擎 ↔ `droidplay-core` ARM64/x64 跨端存档迁移工具；`droidplay-x64` 与 Mac / iOS / Android 已原生共用 `DM_SAVE` 布局）（✅ **已完成**，见下方记录）。
2. 按需向上游 `enjoyerofslop/droidplay-core` 回馈 `patches/windows_x64/` 核心补丁，并继续补充 `W0`（`totk-pc-recomp` / `mkw-recomp`）实测。

---

## 2026-12-09 · Phase W3（ARM64 家族 ↔ Windows 11 x64 跨端存档迁移与双向实机验收）全部完成

### 已完成（详录见 [docs/reviews/phase-w3-save-migration-report.md](docs/reviews/phase-w3-save-migration-report.md)）
1. **纯 Rust 跨平台存档库与 ADB 同步引擎（`windows/crates/castnx-core/`）**：
   - 新增 [save_types.rs](windows/crates/karto-core/src/save_types.rs)、[save_adb.rs](windows/crates/karto-core/src/save_adb.rs) 并升级 [save_vault.rs](windows/crates/karto-core/src/save_vault.rs) 与 [paths.rs](windows/crates/karto-core/src/paths.rs)：完整实现与 Android `GameAppSaves.java` / macOS `SaveVaultManager.swift` 字节兼容的 `saves/<TID>/`（及可选 `saves/<TID>_device/`）便携 ZIP 打包/预览/安全恢复，支持 `droidplay-x64`（`DM_SAVE`）↔ `Cor3Duo/kirikae`（`<tid_lower>/account-0000000070736e65/` 与 `device-*`）↔ 特调平铺包一键双向转换；覆盖前自动写入 `win-snapshots/pre-restore-*.zip` 并清理目标旧文件与残留 `save.work/`；补全 Windows 端 ADB 手机存档拉取、`sha256sum` 校验推送与唤醒手机游戏。
   - 在 [castnx-core-cli/src/main.rs](windows/crates/karto-core-cli/src/main.rs) 开放 `save-inspect` / `save-export` / `save-preview` / `save-restore` / `save-migrate` / `save-pull-phone` / `save-push-phone` 全部子命令。
2. **Windows 启动器跨端存档中心 & macOS 端 Windows 布局兼容**：
   - 升级 [commands.rs](windows/src-tauri/src/commands.rs)、[main.rs](windows/src-tauri/src/main.rs) 与 [save_center_view.js](windows/ui/save_center_view.js) / [views.js](windows/ui/views.js) / [app.js](windows/ui/app.js) / [bridge.js](windows/ui/bridge.js)，提供三卡片状态总览（`droidplay-x64` / `Kirikae AOT` / `Android 手机`）、一键引擎互转、覆盖前预览与目标槽位切换、SHA-256 手机互推及锁保护历史快照管理。
   - 增强 macOS [SaveVaultManager.swift](frontend/Sources/KartoCore/SaveVaultManager.swift) 支持直接导入 Windows `Kirikae` 布局并自动清理 `save.work/`。
3. **Mac (ARM64) ↔ Win11 (RTX 4060 x64) 实机双向迁移与读档验收通过（《宝可梦 剑》v1.3.2）**：
   - **Mac → Win11**：本机 Apple Silicon `P剑.app` 实机创建训练家 `CastNX` 并在化朗镇保存 `save/main`（`1,603,146 B`，`00:07`，SHA-256 `5b0ef6ca…`）→ 导出便携 ZIP → Win11 `castnx-core-cli.exe` 恢复至 `droidplay-x64` 并同步迁移至 `Kirikae`（两处 SHA-256 均精确为 `5b0ef6ca…`）→ Win11 RTX 4060 `PokemonSword-W2` 实机跳过语言选择直接进客厅读档（`REPORT` 确认上一次记录 `2026/12/09 00:07`），移动并写出新版 Win11 存档（`00:20`，SHA-256 变更为 `5270ffbd…`）。
   - **Win11 → Mac**：Win11 导出新版 ZIP 回传 Mac 并恢复（自动写入 `pre-restore-0100ABF008968000-*.zip` 保留原 `00:07` Mac 存档）→ Mac `P剑.app` 实机读档进客厅，`REPORT` 画面清晰显示 **`上一次的记录 2026/12/09 00:20`**。
4. **关闭 `W3`**：已在 [feature_list.json](feature_list.json) 将 `W3` 状态更新为 `done`（全项目 28 项任务已完成 27 项，仅余 `W0` 待补充单作特调实测）。

### 下一步
1. 推送 `phase-w3-save-migration` 分支并创建 PR 合入 `main`（✅ 已合入 PR #10 `17feba7`，并同步合入 Windows 中文字体修复 PR #11 `709b1f4`）。
2. 收尾 `W0`（补充 `totk-pc-recomp` 实测并收敛 `mkw-recomp` 范围）并打标发布 **`v0.5.0`**（✅ 已完成，见下方记录）。

---

## 2026-12-09 · Phase W0 收尾验收（`totk-pc-recomp` 1.4.3 NSZ RTX 4060 实测与 `mkw-recomp` 范围收敛）与 `v0.5.0` 发布准备

### 已完成（详录见 [docs/reviews/phase-w0-benchmark-report.md](docs/reviews/phase-w0-benchmark-report.md)）
1. **`valentderah/totk-pc-recomp v0.5.3-rc1`（MIT）RTX 4060 全链路实测通过（《王国之泪》1.4.3 双 `.nsz`）**：
   - 经局域网将自有《王国之泪》v1.0.0 本体 `.nsz`（`15.22 GiB`）、v1.4.3 更新 `.nsz`（`460.09 MiB`）与 `prod.keys` 传至 `wufulin win11`（`D:` 盘），直接以 `TotK-Setup-0.5.3-rc1-windows` 无头 CLI（`python -m installer ... --dlss`）完成构建：
   - **原生 `.nsz` 解包与哈希校验**：`check` 阶段 `112.6 s` 自动还原字节级一致 `.nsp` 并通过全部校验；全流程总耗时 **`1,841.54 s`**（其中 `extract` `378.2 s`、`lift` `137.6 s`、`compile` `493.7 s` 产出 `224.94 MiB` `totk.exe`、`prepare` `491.9 s` 离线转译 `46,671` 着色器并打包 `shader-cache.pack`、`dlss` `117.9 s` 拉取 `nvngx_dlss.dll` `310.9.1`）。
   - **实测磁盘与运行性能**：不含原 `.nsz` 峰值 **`49.52 GiB`**（完成后安装目录 `18.92 GiB`）；RTX 4060 独显自动命中（Vulkan `1.3.278` / `555.97` / `graphicsPipelineLibrary=1`），`start_ms 5481`（`5.48 s` 启动），60 秒试跑稳定呈现 **`2,935` 帧 / `56.4 s`（均帧 `52.1 fps`，1% low `41.2 fps`）**，`1920×1200` 16:10 适配输出、`302` 条 GPL 快速管线 `0` 失败、显存峰值 `2,406 MiB`、`CloseMainWindow()` 优雅退出零崩溃；并实机核验便携式存档布局 `profile\save\<32位UID>\` 与自动滚动备份 `profile\save-backup\`。
   - 同步修正 `windows_engines.rs` / `windows/ui/bridge.js` 中 `TotK Recomp` 的 `.nsz` 实测空间提示（NSP 约 36 GiB / NSZ 实测峰值约 49.5 GiB）。
2. **收尾关闭 `W0`（全项目 28 / 28 项任务全部 `done`）**：
   - `mkw-recomp` 已确认 RTX 4060 满足 `VK_EXT_mesh_shader=true`，按 D-006 同等原则诚实标注为「缺自有 Switch 2 MKW 测试包、留待后续补测」并收敛 W0 范围；在 [feature_list.json](feature_list.json) 正式将 `W0` 标记为 `done`。

### 下一步
1. 合入 W0 收尾 PR 至 `main`，打标发布 **`v0.5.0`**（✅ 已合入 PR #12/#13 并发布 `v0.5.0`）。
2. 后续持续跟进：按需向上游 `enjoyerofslop/droidplay-core` 回馈 `patches/windows_x64/` 核心补丁；获得 Switch 2《马力欧卡丁车：世界》测试资产后补测 `mkw-recomp`。

---

## 2026-12-09 · 决策 D-011：彻底移除 `kirikae`，Windows 通用引擎收敛为 `droidplay-x64` 四端同源

### 已完成
1. **追加决策 [D-011](docs/05-decision-log.md)**：基于 W0/W2/W3 实机对比结果，正式退役 Windows 通用 AOT 引擎 `Cor3Duo/kirikae`，收敛为 **`droidplay-x64`（四端同源默认通用）+ `totk-pc-recomp` / `mkw-recomp`（单作特调）**。
2. **代码层面彻底清零**：
   - 删除 `tools/kirikae_plugins/` 与 `tools/windows_kirikae_build.py`，精简 `tools/w0_benchmark.py` 及 Python 单元测试；
   - 清理 `windows/crates/castnx-core`（`windows_engines.rs`、`toolchain.rs`、`paths.rs`、`classifier.rs`、`catalog.rs`、`build_log.rs`、`storage.rs`、`save_types.rs`、`save_vault.rs`、`save_adb.rs`）、`castnx-core-cli`、`windows/src-tauri`、`windows/ui` 与 macOS `SaveVaultManager.swift` 中全部 `Kirikae` 枚举、工具链 Rust/MSVC 检查、`.dnsp` 分类及跨引擎槽位分支（`windows/`、`frontend/`、`tools/` 零残留）；
   - 同步更新 [README.md](README.md)、[README.en.md](README.en.md)、[docs/00-master-architecture.md](docs/00-master-architecture.md)、[docs/04-windows-spec.md](docs/04-windows-spec.md)、[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) 与 [NOTICE](NOTICE)，保留 `docs/reviews/` 历史实测报告及旧决策条目原样留档。
3. **PR #14 合入与全仓文档同步（`8ebb822`）**：
   - PR #14 已通过全部 5 项 GitHub Actions 跨平台 CI 并合入 `main`；
   - 同步刷新 [AGENTS.md](AGENTS.md)、[docs/00-master-architecture.md](docs/00-master-architecture.md)、[docs/01-android-spec.md](docs/01-android-spec.md)、[docs/02-ui-ux-design-spec.md](docs/02-ui-ux-design-spec.md)、[docs/03-implementation-plan.md](docs/03-implementation-plan.md)、[docs/04-windows-spec.md](docs/04-windows-spec.md)、[docs/06-windows-w1-design.md](docs/06-windows-w1-design.md) 与 [docs/07-windows-w2-x64-host-design.md](docs/07-windows-w2-x64-host-design.md)，清除过时的「设计阶段 / 后续版本」状态与 `kirikae` 残留描述。

---

## 2026-12-09 · D-012 彻底清除 S2Arm 衍生代码并净室重写 macOS 启动器视图（统一纯 MIT）

### 已完成
1. **10 个 `CastNXLauncher` 视图文件彻底净室重写为纯 MIT**：
   - 基于 [docs/02-ui-ux-design-spec.md](docs/02-ui-ux-design-spec.md)、[design/tokens.json](design/tokens.json) 与 `CastNXCore`/`CastNXModel` 接口契约，从零重写 [CastNXTheme.swift](frontend/Sources/KartoLauncher/KartoTheme.swift)、[LauncherTypography.swift](frontend/Sources/KartoLauncher/LauncherTypography.swift)、[CastNXBrandAssets.swift](frontend/Sources/KartoLauncher/KartoBrandAssets.swift)、[UnifiedTitlebarChrome.swift](frontend/Sources/KartoLauncher/UnifiedTitlebarChrome.swift)、[HomeBackdropView.swift](frontend/Sources/KartoLauncher/HomeBackdropView.swift)、[HomeView.swift](frontend/Sources/KartoLauncher/HomeView.swift)、[ExportView.swift](frontend/Sources/KartoLauncher/ExportView.swift)、[ExportSessionView.swift](frontend/Sources/KartoLauncher/ExportSessionView.swift)、[SessionPlatformCardView.swift](frontend/Sources/KartoLauncher/SessionPlatformCardView.swift) 与 [FreeSpaceView.swift](frontend/Sources/KartoLauncher/FreeSpaceView.swift)。
   - 采用全新底层实现：`OSAllocatedUnfairLock` + CoreText URL 可变字体缓存、`CGContext` 原始像素水平黑边扫描、Apple 官方 `NSTitlebarAccessoryViewController` 顶栏控件挂载、FNV-1a 氛围色板与流光进度胶囊；单文件全部严控 `< 800` 行且零 Swift 6 并发警告。
2. **许可证统一、决策记录与 CI 防回流门禁**：
   - 追加决策 [D-012](docs/05-decision-log.md)，更新 [NOTICE](NOTICE)、[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)、[AGENTS.md](AGENTS.md)、[README.md](README.md)、[README.en.md](README.en.md)、[docs/00-master-architecture.md](docs/00-master-architecture.md)、[docs/02-ui-ux-design-spec.md](docs/02-ui-ux-design-spec.md)、[docs/03-implementation-plan.md](docs/03-implementation-plan.md) 与 [feature_list.json](feature_list.json)。
   - 升级 [tools/ci_check.py](tools/ci_check.py) 与 [CastNXLauncherTests.swift](frontend/Tests/KartoLauncherTests/KartoLauncherTests.swift)，强制拦截任何 `Apache-2.0` 或 `S2Arm contributors` 声明进入 `frontend/Sources/`。

---

## 2026-12-09 · 决策 D-013：品牌全量升级为 Karto、重编 DEX 模板与刷新视觉资产

### 已完成
1. **追加决策 [D-013](docs/05-decision-log.md)**：经多轮查重与定位收敛，正式将品牌名由 `CastNX` 升级为 **`Karto`**（5 字母、2 音节，源自 Cartridge 卡带，避免 `Cast` 带来的投屏/串流歧义），反向域名切换为 `io.github.wufulin.karto`。
2. **全仓代码与补丁队列彻底切换**：
   - 统一更新 [tools/brand_config.py](tools/brand_config.py)、[BrandConfig.swift](frontend/Sources/KartoCore/BrandConfig.swift)、[brand.rs](windows/crates/karto-core/src/brand.rs) 与 [design/tokens.json](design/tokens.json)，重新生成 Swift / Rust / CSS（`--karto-*`）设计 Token；
   - 重命名 SwiftPM 四层模块（`KartoCore` / `KartoModel` / `KartoLauncher` / `KartoApp` 及测试）、iOS 共享壳（`ios-shell/`）、Rust/Tauri Windows 启动器（`karto-core` / `karto-core-cli` / `karto-win`）与全部环境变量（`KARTO_*`）；
   - 更新全部 18 项 [patches/series](patches/series) 补丁队列，重新同步 `engine/` 并使用 OpenJDK 21 + Android SDK 重编 [tools/dex_template/classes.dex](tools/dex_template/classes.dex) 与 `manifest.json`；
   - 在 [tools/ci_check.py](tools/ci_check.py) 中新增 `CastNX`、`io.github.wufulin.castnx`、`castnx-user.p12`、`Application Support/CastNX` 遗留标识拦截门禁，防止旧品牌回流；保留 `docs/reviews/` 历史报告与 D-001～D-012 决策原样留档（仅修正已更名文件的相对链接目标）。
3. **品牌视觉资产刷新**：
   - 生成全新 **Karto** 应用图标（方案 D3 · 双色金属满幅拼合：左喷砂黑曜石 × 右拉丝枪灰钛金属满幅零留白，中间蓝/绿/橙三色光棱咬合出抽象 `K`），同步更新 macOS Dock 图标、顶栏 Logo、Windows UI 资源及 Tauri `icon.png` / `32x32.png` / `128x128.png` / `icon.ico`；
   - 重新渲染 `3200px` 高清中英文架构图（[architecture-zh.jpg](docs/images/architecture-zh.jpg)、[architecture-en.jpg](docs/images/architecture-en.jpg)），同步反映 Karto 品牌与 v0.5.0 / D-011 架构。

---

## 2026-12-10 · 决策 D-015：反向域名去个人化（`app.karto`）与对外文档精简

### 已完成
1. **追加决策 [D-015](docs/05-decision-log.md)**：将全仓反向域名由 `io.github.wufulin.karto` 统一切换为 `app.karto`（覆盖 Swift / Rust / Python / `patches/` / `ios-shell/` / `tauri.conf.json` / `.github/workflows/release.yml` 及全部单测），并在 [tools/ci_check.py](tools/ci_check.py) 中拦截 `io.github.wufulin.karto` 回流。
2. **重编 DEX 模板与刷新双语架构图**：重新同步 18 项补丁队列、重编 [tools/dex_template/classes.dex](tools/dex_template/classes.dex)，同步刷新 [architecture-zh.jpg](docs/images/architecture-zh.jpg) 与 [architecture-en.jpg](docs/images/architecture-en.jpg) 页脚包名与文案。
3. **对外文档与仓库简介精简**：按要求清理 [README.md](README.md)、[README.en.md](README.en.md)、[AGENTS.md](AGENTS.md)、[docs/00-master-architecture.md](docs/00-master-architecture.md) 与 GitHub 仓库简介中的历史曾用名声明、引擎对比表及底层细节表述。

---

## 2026-12-10 · 决策 D-016 与 Phase E0a：创建 `wufulin/karto-engine`（MIT）并完成主仓切换

### 已完成
1. **对齐 `origin/main` 并顺延决策 [D-016](docs/05-decision-log.md)**：快进对齐 `origin/main`（`fb31063`，含 D-014 纯开源定位与 D-015 `app.karto` 反向域名及刷新后的 18 项补丁），将引擎自立决策正式定编为 **D-016**，归档独立审阅报告 [docs/reviews/2026-12-10-d016-engine-spec-review.md](docs/reviews/2026-12-10-d016-engine-spec-review.md) 并落地修订后的 [docs/08-karto-engine-spec.md](docs/08-karto-engine-spec.md)。
2. **创建并推送独立 MIT 引擎仓 [`wufulin/karto-engine`](https://github.com/wufulin/karto-engine)**：
   - 保留 `droidplay-core@f9c4792d9a86` 完整提交历史（供 E0b 3-way 合并 `nxnative`），建立 `upstream-droidplay` 跟踪分支；
   - 在 `main` 上原生合入 `origin/main` 的全部 18 项 `app.karto` 补丁，并补齐 MIT `README.md` 与 `LICENSE` 版权声明（提交 **`c69d8c52367a8ed598465635d5505ae724e8b821`**，标签 **`v0.6.0-e0a-base`**）；
   - **树哈希逐字节零漂移校验**：`karto-engine` `main:dm`（`7872de8418ce`）与 `main:scripts`（`01b3dc4ded3d`）和 `origin/main` `droidplay-core@f9c4792d + 18 patches` 树完全逐字节一致，零上游新提交混入。
3. **完成 `wufulin/Karto` 主仓切换与补丁队列清零**：
   - 更新 `.upstream-ref`（`c69d8c52367a8ed598465635d5505ae724e8b821`）、[tools/brand_config.py](tools/brand_config.py)、[BrandConfig.swift](frontend/Sources/KartoCore/BrandConfig.swift)、[brand.rs](windows/crates/karto-core/src/brand.rs) 与 [tools/engine.py](tools/engine.py)（新增 `upstream` remote 自动更新、`engines/karto-engine` 优先探测与 `--scope windows_x64`）；
   - 清空 [patches/series](patches/series) 并移除已原生固化的 18 份 `.patch` 文件，同步更新 macOS / Windows 启动器文案、仓库标识、单测与全套治理/架构文档（`AGENTS.md`、`THIRD_PARTY_LICENSES.md`、`NOTICE`、`README*`、`CONTRIBUTING.md`、`docs/00, 01, 03, 04`）。

### 实机回归进展（2026-12-11，详录见 [docs/reviews/phase-e0a-regression-report.md](docs/reviews/phase-e0a-regression-report.md)）
1. **现场捕获并原生修复 `nvn_bcdec.c` Android/Win64 编译回归**：在 `wufulin/karto-engine` 主干直接提交 [`3642d647`](https://github.com/wufulin/karto-engine/commit/3642d6470bbcb52641b0ff19a8aca5602b38b8a2)（Android/Win64 `CMakeLists.txt` 排除 Apple 专属 `nvn_bcdec.c` 并补充非 Apple 条件编译兜底），同步更新 `.upstream-ref` 与 `v0.6.0-e0a-base` 标签。
2. **Find X10 + Mac + 跨端存档实机回归全项通过**：
   - Find X10（`app.karto.game.t0100a3501946e000`《歧路旅人 2》`356 MB`、`0 [RED]`、`frame p50 16.77 ms`；`app.karto.game.t0100abf008968000`《宝可梦 剑》v1.3.2 + 2 DLC `956 MB`、`0 [RED]`、锁稳 `30 fps`、`GPU p50 22.08 ms`，与两旧包四包共存零冲突，免手选自动挂载 `.romfs`）；
   - Mac（`app.karto.macgame.0100a3501946e000`《歧路旅人 2》从共享 `build-seeds` 免密钥产出 `7.7 GB` `.app`，`0 [RED]`、`GPU p50 5.71 ms`、`DM_SAVE` 严格隔离）；
   - Mac ↔ Find X10 `DM_SAVE` 真实双向往返（`MJSystemData` `1,889 B` SHA-256 `d2549322c28c1f8a…` 手机导出 → Mac 零错加载 → 手机回导生成 `pre-import-*.zip` 备份并冷启原子换档，`0 [RED]`、`p50 16.68 ms`）。
3. **待补齐项**：按用户指示本轮跳过 iOS 回归；RTX 4060（`wufulin win11`）持续离线，`E0a` 暂保持 `pending` 待 Win11 补测后正式关闭。

---

## 2026-12-11 · PR #21 合并与 Phase E0b（10 批全量合并 `seedds/nxnative` 2,379 提交 · 550 Profile）

### 已完成
1. **合并 PR #21 并落地 `v0.6.0` 基线**：PR #21 已合入 `origin/main`（`00e5539`）。
2. **10 批全量合入 `seedds/nxnative` 至 `wufulin/karto-engine` 主干**（最终提交 [`cc99704a9d0f`](https://github.com/wufulin/karto-engine/commit/cc99704a9d0f639517093ae1d6837bf2029f3db4)，详录见 [docs/reviews/phase-e0b-nxnative-merge-report.md](docs/reviews/phase-e0b-nxnative-merge-report.md)）：
   - 按时间序拆 10 批合入 `6c676444c..61b000a36` 全部 **2,379** 个上游提交（`git rev-list --count HEAD..61b000a36 == 0`），每批全量通过许可证/品牌红线、三目标 Profile 校验、Android NDK 16 KB 编译链接、macOS `dmhost --check-tables`、iOS 清单与上游单测；
   - 补齐 Android/Windows 原生 `libopus` 1.5.2、离线 `dm_net_*`/`dm_ssl_*` 桩、`dispatch_after_f`、零拷贝 NV12 `mavc_take_picture` 与 `gfx_vk.c`/`gfx_null.c` 全套接口；
   - 逐文件完成第三方许可证审计并在 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) 与 [NOTICE](NOTICE) 登记 `libopus`（BSD-3-Clause）、`lzham_codec`（Public Domain）、`smol-v`（Public Domain）、`SPIRV-Cross`（18/18 文件均为 `Apache-2.0 OR MIT` 或 `MIT`，按 MIT 选用）等，零 GPL/AGPL 及 ARM `astc-encoder`；
   - 在端到端出包实测中额外捕获并原生修复 5 项深层跨端回归（`4c99a0a93`～`cc99704a9`：Android 脚本适配原生免 `.NET` 工具链与派生着色器表、`nx_extract` 源码对齐、移除 `shader_split.py` 重复遮蔽读器、恢复 `ue_legacy_oodle`、对齐 Ryujinx `StructuredProgram.cs` 与 `dmsh_chain.h`）。
3. **主仓同步、Profile 校验器与分层兼容性索引**：
   - 更新 `.upstream-ref` 至 `cc99704a9d0f639517093ae1d6837bf2029f3db4` 并同步 `engine/`；
   - 新增 [tools/verify_profiles.py](tools/verify_profiles.py)（`550/550` Profile 覆盖 `apple`/`android`/`x64` 及 `gen_x64_adapters.py` 全过，Switch 1 = `511`、Switch 2 = `39`）、[tools/generate_profiles_index.py](tools/generate_profiles_index.py)、[design/verified_games.json](design/verified_games.json)、[design/profiles_index.json](design/profiles_index.json) 与 [tools/tests/test_verify_profiles.py](tools/tests/test_verify_profiles.py)（严格守门：Profile 数不等于可玩数，仅留档实测报告可标 `verified_playable`）。
4. **OPPO Find X10 + Apple Silicon Mac 真机实测闭环（见 [phase-e0b-nxnative-merge-report.md](docs/reviews/phase-e0b-nxnative-merge-report.md)）**：
   - **Find X10 回归 #1《歧路旅人 2》（`0100A3501946E000`）**：免 `.NET` 翻译 `13,980 / 13,980` SPIR-V（`25 s` 0 失败）、产出 `355 MB` APK（`4/4` `.so` 16 KB 对齐）；Find X10 自动挂载 `5.4 GB` `.romfs`，45 秒运行 **1,900+ 帧、`0 [RED]`**，frame p50 `16.74 ms`（~59.7 fps，vs E0a `16.77 ms` 零退化）、GPU p50 `12.40 ms`、`23/23` 管线零失败、`TOTAL PSS 2.70 GiB`；
   - **Find X10 回归 #2《宝可梦 剑》（`0100ABF008968000` v1.3.2 + 2 DLC）**：构建提速 26%（`2m59s`、`41,516` SPIR-V 0 失败、`1.0 GB` APK 16 KB 对齐）；Find X10 四包共存自动挂载 `12 GB` `.romfs`，55 秒运行 **1,626+ 帧、`0 [RED]`**，E0b 原生 60 Hz 调度器生效使帧时从 v0.6.0 的 `32.65 ms`（30 fps）跃升至 **`16.66–18.59 ms`（53.8–60.0 fps）**、GPU p50 `10.30–12.17 ms`、`TOTAL PSS 928 MiB`；
   - **Find X10 E0b 更新 Profile 实测《宝可梦传说 Z-A》（`0100F43008C44000` `.nup` + 1 DLC）**：Mac Oodle 解码 `28,603 / 28,603` SPIR-V 0 失败、产出 `1.1 GB` APK + `5.6 GB` `.romfs`（16 KB 对齐、五包共存）；Find X10 运行 **1,539+ 帧**（p50 `17.24–17.98 ms` / ~58 fps、GPU p50 `12.69–12.82 ms`、0 音频欠载、`PSS 1.40 GiB`），同时如实捕获 `hle_nvn.c:1589` `nvn_piece_record_bad` 告警留待 Phase E1/E2 排查（保持 `profile_unverified`）；
   - **Apple Silicon Mac 实机回归**：《歧路旅人 2》共享种子 `.app` 构建提速 2.5×（`344 s`），35 秒运行 **1,800+ 帧 `0 [RED]`**，稳锁 **60.0 fps**（frame p50 `16.70–16.74 ms`、GPU p50 `3.97–5.40 ms`、submit+present p50 `0.46–1.41 ms`）；Switch 2 `Pokemon Pokopia`（`0400A3A01EE4C000` NVN2 免 `prod.keys`）拆分 `131,426` 条着色器并实机运行 **1,500+ 帧**（p50 `16.61–17.05 ms`、0 宿主错误，保持 `nxnative Profile`；Android 端全量 SPIR-V 需 `93.2 GB` 临时空间受本机 `61.3 GB` 余量限制安全拦截并如实留档）。
5. **待补齐项**：Windows 11 RTX 4060 宿主机持续离线、iOS 按指示延后；`E0b` 暂保持 `pending` 待 Win11 补测留档后正式关闭，Find X10 已就绪可随时进入 Phase E1 性能剖析。


---

## 2026-12-11 · Phase E1（Find X10 Perfetto + simpleperf + Vulkan 硬件时间戳剖析 · 闸门 GE1 达成）

### 已完成
1. **三款游戏标准化全栈剖析（`wufulin/karto-engine@cc99704a9d0f`，零代码修改，详录见 [docs/reviews/phase-e1-profiling-report.md](docs/reviews/phase-e1-profiling-report.md)）**：
   - 核实 Find X10（MT6993 / `Mali-G1-Ultra MC12` `v1.r54p1-11eac0` / Vulkan `1.3.305`）硬件能力：支持全部 E2 目标扩展（`VK_KHR_push_descriptor`、`VK_KHR_dynamic_rendering`、`VK_EXT_extended_dynamic_state{,2,3}`、`VK_EXT_graphics_pipeline_library`、`VK_EXT_descriptor_buffer`、`wideLines=1`）及 `ETC2=1` / `ASTC_LDR=1`（`BC=0`）；原始 trace 存档于 `~/Library/Application Support/Karto/profiling/phase-e1/`（不入库）。
   - **《歧路旅人 2》（雷剑将战场，`53.06 fps`，`frame p50 18.64 ms`，`GPU p50 12.38 ms`，`P_total 5.25 W`，`TOTAL PSS 3,217 MB`，`image memory 966 MB`，`0 [RED]`）**：确认主瓶颈为 `NVN queue replay` 单线程 CPU（占全进程 `43.87%` 周期、`sub_cpu p50 11.49 ms`，`2,040 draws/帧`）：`stage_set` `35.34%`（`3,272` 套/帧）、`gc_get + bind_vbufs` `19.47%`、`draw_view` `10.11%`、`tbuf_view` `10.00%`（每 draw 现建/销毁 `VkBufferView`，同时引发 `vk-done` `13.21%` `je_free` 抖动）、`ucopy` `9.44%`、`chunk_submit` `8.22%`（`~32` 次/帧，`mali-event-hand` 18 s 切换 `67,178` 次）；此外 `MID_DRAWS=64` 切出 `35` 片续传占 `52.5%` GPU，216 万次无消费遮挡查询占 `19.1%` GPU 活跃时间。
   - **《宝可梦 剑》（化朗镇民居 3D 室内，`52.49 fps`，`frame p50 17.85 ms`，`GPU p50 15.36 ms`，`sync_wait 3.63 ms`，`P_total 4.26 W`，`TOTAL PSS 1,281 MB`）**：实锤根因为 `draw_state_is()`（`gfx_vk_draw.inc:1241`）缺失 `OP_LINE_WIDTH`（op 59，日志 `[RED] command op 59 is not replayed on Vulkan: skipped`）导致每帧 `364` draw 被打碎为 **`366` 个 RenderPass（`324` 次同帧缓冲 TBDR 续传消耗 `10,831 µs` = `75.3%` Mali GPU 时间，且 `rp_start + rp_end` 占 `30.19%` 回放 CPU）**；1080p Docked 下 GPU 升至 `18.00 ms`、电池电流翻倍至 `901.1 mA`（`6.29 W`）；同时发现 ADPF 会话 `{23739, 23763}` 全程漏掉 `NVN queue replay`（`23762`）。
   - **《宝可梦传说 Z-A》（3D 捏脸 `1920×1080`，`48.41 fps`，`frame p50 20.58 ms`，`GPU p50 12.99 ms`，`P_total 2.40 W`）**：精准定位到比特位——`nvn_obj.h:138` `ctl_e()` 未掩码 Android 11+ ARM64 Scudo TBI 顶字节 `0xb4`，导致每个 piece 长度恒定多加 `0xb4000 = 737,280` 字节，110 s 触发 **`>630,000` 次 `nvn_piece_record_bad`**（`RenderWorker` `33.55%` 耗在 `nvn_queue_submit` 并导致序幕 3D 丢件）；并定位 `7` 个零绘制清屏通道（`11.93%` 回放 CPU + `1.8 ms` GPU）、`17,760` 次写保护缺页（`1,221 ms` `mprotect`）及 6 个 guest 线程全挤在 `cpu0–3@771 MHz`。
2. **10 组单变量 A/B 探针与 5 分钟持续温控跑测**：
   - 证实 `DM_VK_SET_REUSE=1` 虽复用 `56.2%` 描述符集却令 `sub_cpu` 反慢 `+0.75 ms`（直接坐实直上 `VK_KHR_push_descriptor`）；`DM_VK_MID_DRAWS=512` 降活跃 GPU `-13.2%` 与整机功耗 `-0.66 W` 但单独推迟首次提交损失重叠；`DM_VK_RECORDER=1` 在更热机身下令 OT2 上报帧工作降 `-15.6%`、剑上则因 GPU 受限零收益（证实需按游戏 allowlist）；`DM_VK_OCCLUSION=0` 降 OT2 活跃 GPU `-19.1%`；`DM_VK_UCLAMP_MIN` 返回 `EPERM` 且 `DM_VK_PIN` 被 `fpsgo` 覆盖，确认 ADPF 为唯一合规调度路径。
   - 5 分钟持续稳态跑测（`14,527` 帧，`0 [RED]`，`TOTAL PSS` 零泄漏）：`SKIN` 由 `39.35` 升至 `42.25 °C`（未破 `47 °C` 温控上限），FPS 稳定在 `48.43 fps`，整机总功率稳定在 `5.04 W`，并校准发现 USB VBUS 动态分流会导致单独读 `battery/current_now` 失真，据此锁定 E3 双口总功率/无线纯电池验收口径。
3. **锁定 E2 / E3 优先级与量化阈值**：已更新 [feature_list.json](feature_list.json)（标记 `E1` 为 `done`，将 P0–P3 优化排序与 GE2/GE3 量化阈值回填至 `E2`/`E3`）并同步更新 [docs/08-karto-engine-spec.md](docs/08-karto-engine-spec.md) 状态。

### 下一步
1. 进入 **Phase E2（Vulkan 回放优化）**：先落地 P0（`draw_state_is` 补齐 `OP_LINE_WIDTH` 等 5 个状态 op + `ctl_e()` ARM64 TBI 掩码，✅ 已落地 `13dcd64bd` 并在 Find X10 实测修复 Z-A 开场后崩溃），随后按序推进 P1（`tbuf_view` 缓存 + `VK_KHR_dynamic_rendering` 附件剪枝 + 未读遮挡查询自动跳过）、P2（`VK_KHR_push_descriptor` + `DM_VK_RECORDER` allowlist）与 P3（`EDS` + `GPL`）。

---

## 2026-12-11 · 修复《宝可梦传说 Z-A》Find X10 开场动画后崩溃（`karto-engine@13dcd64bd` · E2 P0.1/P0.2）

### 根因定位
- 从用户 Find X10 上崩溃后的 `log.prev.txt` 与 `dumpsys activity exit-info` 捕获确凿现场：`exit status=134`（`SIGABRT`），在开场动画后第 `4,290` 帧附近由 `RenderWorker` 触发 `[dm] FATAL queue snapshot: unknown command 1701319458`。
- 根因为 **E1 发现的 Android 11+ ARM64 Scudo TBI 顶字节泄漏（P0.2）**：`dm/gfx/nvn/hle_nvn.c` 的 `hostseg_take()` / `ctlseg_take()` 使用 `malloc()` 分配 256 KB 借出命令段，在 Android 11+ ARM64 Scudo 上返回带顶字节标签 `0xb4` 的指针（`0xb4000072…`）；`dm/gfx/nvn/nvn_obj.h` 的 `ctl_e()` 将 `(uintptr_t)addr >> 3` 直接打包而未掩码高位，导致 `0xb4` 泄漏进 `len >> 3` 字段，每段片长虚增 `+0xb4000`（`+737,280 B`）。在全新清零段上会命中 `0` 并产生 91.8 万次 `nvn_piece_record_bad`；当 256 KB 借出段被复用且真实片尾之后的残留数据恰好满足 8 字节对齐长度校验（`size=0x33000`、`op=0x65681722 = 1701319458`）时，`nvn_piece_record()` 将垃圾数据当成合法记录提交，随即在 `nvn_queue.inc:412` `die()` 触发 `SIGABRT`。
- 同次日志亦伴随 `[RED] [vk] command op 59 is not replayed on Vulkan: skipped`（`OP_LINE_WIDTH`，E2 P0.1）。

### 修复与 Find X10 实机验证
1. **引擎原生修复（[`wufulin/karto-engine@13dcd64bd`](https://github.com/wufulin/karto-engine/commit/13dcd64bddeec69d044042e183c3400965664037)）**：
   - `dm/gfx/nvn/nvn_obj.h`：`ctl_e()` 对 `len >> 3`（17 bit）与 `addr >> 3`（44 bit）严格掩码，杜绝顶字节串扰；
   - `dm/gfx/nvn/hle_nvn.c`：新增 `nvn_seg_alloc()`，POSIX/Android/Apple 改用匿名 `mmap()` 分配无 TBI/MTE 顶字节标签、页对齐的 `< 2^47` 命令段内存（`_WIN32` 保持 `malloc`）；
   - `dm/gfx/tests/t_nvn.c`：新增 4 项模拟 `0xb4` 顶字节标签指针的回归断言，`make -C dm/gfx/tests GAME=0100F43008C44000 t_nvn && ./t_nvn` 通过 **`664/664`（0 失败）**；
   - `dm/android/gfx_vk.h` / `gfx_vk_draw.inc` / `gfx_vk_rec.inc`：同步落地 E2 P0.1（`DM_VK_STATE_NO_BREAK=1`，`OP_LINE_WIDTH` / `OP_PATCH_SIZE` / `OP_DEPTH_BOUNDS` / `OP_VP_SWIZZLE` / `OP_BEGIN` 不再打断 RenderPass，并接入 `VK_DYNAMIC_STATE_LINE_WIDTH` + `vkCmdSetLineWidth`）。
2. **主仓同步与重编装机**：同步 [.upstream-ref](.upstream-ref) 至 `13dcd64bddeec69d044042e183c3400965664037`（`0` 补丁，stamp key `d7b15f538452`），按 `build_android_from_nsp.py` 标准参数重编 `libdmhost_0100F43008C44000.so`（`14.8 MB`，16 KB 对齐，`swhle` 节完整）并使用 Karto 持久化密钥 `karto-user.p12` 重签覆盖安装至 Find X10（原 `5.5 GB` `.romfs` 完好保留）。
3. **OPPO Find X10 完整开场到密阿雷站实机通关验证（6 分钟，`10,600+` 帧，孤立存档）**：
   - 全程顺利通过语言选择 → 捏脸 → 棱镜塔开场动画 → 列车车厢过场 → 过场黑屏切换（原 `4,290` 帧必崩点）→ **下车进入可操作 3D 密阿雷站站台**（`711–730 draws/帧`）并正常写出 `3.19 MB` 自动存档 `main`；
   - 累计借出 256 KB 命令段 **`20,480` 次**，**`nvn_piece_record_bad = 0`**（修复前 `>918,000` 次）、**`op 59` `[RED] = 0`**、**`FATAL / CRASH = 0`**；
   - 实测密阿雷站 3D 站台帧时 `p50 44.7–46.2 ms`（`GPU p50 11.5–11.8 ms`，`submit+present p50 41.1–42.4 ms`），证实下一步 E2 P1/P2 CPU 回放优化可释放充裕 GPU 余量（暂保持 `profile_unverified` 直至 E2 优化达标）。


---

## 2026-12-11 · Phase E2 P1（`karto-engine@9f95b1f07` · `tbuf_view` 缓存、`VK_KHR_dynamic_rendering` + `LOAD_OP_CLEAR` 合并、`DM_VK_OCCLUSION=auto`）

### 已完成
1. **引擎原生落地三项 P1 优化（[`wufulin/karto-engine@9f95b1f07`](https://github.com/wufulin/karto-engine/commit/9f95b1f076d18cba1a7a5fcc83ceb3f97dba11b5)，每项均配独立开关与回退）**：
   - **P1.1 · `tbuf_view()` 格式能力缓存 + 两级 `VkBufferView` 复用**（开关 `DM_VK_TBUF_CACHE=0`）：静态缓存 `vkGetPhysicalDeviceFormatProperties`；为 `gc_blk` 启用 `VK_BUFFER_USAGE_UNIFORM_TEXEL_BUFFER_BIT`，对稳定只读 buffer texture 走 `gc_get` 写保护持久缓存 + 持久 `g_tbuf_views`（消除每 draw 拷贝及 `vk-done` 逐个 `vkDestroyBufferView`），对动态只读 buffer texture 走同 chunk epoch 内复用（`C->tbv[64]`）。
   - **P1.2 · `VK_KHR_dynamic_rendering` + `LOAD_OP_CLEAR` 合并 + 细粒度屏障 + `MID_DRAWS=192`**（开关 `DM_VK_DYNAMIC_RENDERING=0`，扩展/特征/入口缺失自动回退 `VkRenderPass`）：
     - 在 `vkb()` 探测启用 `VK_KHR_dynamic_rendering` 与 `VK_EXT_dynamic_rendering_unused_attachments`（扩充 `dext[28]`）；
     - 适配 `pipe_make`、`prewarm_thread`、`clear_pipe`、`cdz_pipe` 挂载 `VkPipelineRenderingCreateInfoKHR`，并在 `gfx_vk_rec.inc` 中新增 `R_BEGINREND` / `R_ENDREND` 异步录制支持；
     - 主渲染通道 `rp_prepare_` 跳过 `VkRenderPass` / `VkFramebuffer` 创建，全屏无 mask 的 `clear_color_pass` / `clear_ds_pass` 在 `!P.active` 时延迟合并到 `rp_start()` 的 `VK_ATTACHMENT_LOAD_OP_CLEAR`（消除 TBDR 冗余 `LOAD_OP_LOAD` 与零绘制清屏浪费），并在换 RT / 非绘制操作时通过 `rp_flush_clears()` 安全冲刷；
     - 用精确图形阶段屏障 `cb_rp_barrier()` / `cb_rp_end_barrier()` 替代 `VkSubpassDependency` 的 `ALL_COMMANDS` 全管线屏障，并将动态渲染默认 `g_mid_draws` 由 `64` 调优至 `192`（仍可由 `DM_VK_MID_DRAWS` 覆盖）。
   - **P1.3 · 未消费遮挡查询自动跳过**（开关 `DM_VK_OCCLUSION=auto|precise|any|0`，默认 `auto`）：观察前 `2,048` 次 `samples-passed` report，若 `OP_RENDER_COND` 读取为 `0` 则自动切入零查询路径（省去 Mali 数百万次遮挡查询）；一旦任意时刻出现 `render_cond` 读取则立刻锁定恢复硬件查询。
2. **主仓同步与编译/门禁验证**：
   - 更新 [.upstream-ref](.upstream-ref) 至 `9f95b1f076d18cba1a7a5fcc83ceb3f97dba11b5`；
   - Android NDK `28.2.13676358` ARM64 交叉编译 `dmhost` 与 `libdmhost_0100A3501946E000.so` 零警告零错误通过，验证 `3/3` `PT_LOAD` 16 KB 对齐；`t_nvn` 通过 `664/664`；五大验证门禁全绿。

### Find X10 实机对比验证（2026-12-11，`karto-engine@9f95b1f07`，三款均零崩溃、零视觉回归、`op 59` / `nvn_piece_record_bad` 归 0）
1. **《宝可梦 剑》（化朗镇民居 3D 室内 · 同场景 `364 draws/帧`）**：
   - RenderPass 数：`366` → **`46`**（**−87.4%**，达标 GE2 ≤ 50）；
   - TBDR 续传片：`324` 片（`10,831 µs`）→ **`4` 片（`1,560 µs`）**（**−85.6%**）；
   - `prof_now` 活跃 GPU：`14,375 µs` → **`9,761 µs`**（**−32.1%**）；
   - `GPU p50`：`15.36 ms` → **`12.44 ms`**（**−19.0%**）；`sub_cpu p50`：`10.41 ms` → **`8.06 ms`**（**−22.6%**）；`frame p50`：`17.85 ms` → **`16.83 ms`**；累计合并 `67,508` 次 `LOAD_OP_CLEAR`。
2. **《歧路旅人 2》（雷剑将战场 · 同场景 `2,056 draws/帧`）**：
   - `tbuf_view` 缓存：命中 **`3,814,855` 次**（`3,179,796` 次 `gc_get` 持久缓存 + `635,059` 次同 chunk 复用，命中率 `54.8%`；待优化：`cb_rp_barrier` 不应使同 chunk `tbv` 失效，拆独立 CPU 写 epoch 可进一步拉高命中率）；
   - RenderPass / 切分：`86` → **`64`** 通道/帧（**−25.6%**），TBDR 续传片 `35` 片（`6,813 µs`）→ **`13` 片（`5,007 µs`）**（**−26.5%**），`prof_now` 活跃 GPU `12,974` → **`11,636 µs`**（**−10.3%**），累计合并 `108,937` 次 `LOAD_OP_CLEAR`；
   - `DM_VK_OCCLUSION=auto`：探测 `3,157` 次确认 `0` 次 `render_cond` 读取后自动跳过 **`1,420,782` 次**未消费遮挡查询；
   - 注：热机连跑下 `sub_cpu p50` 仍为 `14.11 ms`，主因头号热点 `stage_set`（35.34%）留待 E2 P2 `VK_KHR_push_descriptor` 直砍。
3. **《宝可梦传说 Z-A》（`1920×1080`）**：
   - `nvn_piece_record_bad = 0`、`op 59` `[RED] = 0`、零崩溃；`frame p50 16.85 ms`（`sub_cpu p50 2.75 ms`）、TBDR 续传降至 `1` 片（`221 µs`），累计合并 `23,071` 次 `LOAD_OP_CLEAR`。

### 下一步
1. 推进 **E2 P2**（`VK_KHR_push_descriptor` + `tbuf_view` 独立 CPU 写 epoch + `DM_VK_RECORDER=auto` allowlist）。

---

## 2026-12-11 · Phase E2 P2（`karto-engine@4d9cb72f0` · `VK_KHR_push_descriptor`、Mali 驱动绕过、`tbuf_view` 独立 CPU 写 epoch、`DM_VK_RECORDER=auto` 白名单）

### 已完成
1. **引擎原生落地三项 P2 优化（[`wufulin/karto-engine@4d9cb72f0`](https://github.com/wufulin/karto-engine/commit/4d9cb72f068d7cc6c58965c6d2730c733770b691)，均配独立开关与回退）**：
   - **P2.0 · `tbuf_view` 同 chunk 缓存独立 CPU 写 epoch + `stage_set` 无纹理锁消除**：新增 `g_cpu_wr_ep`（仅在 `mtl_sub_copy` / `mtl_sub_fill` / `OP_UPDATE_UB` 写 guest 内存时递增，不再受 GPU pass 屏障误清空），`TBV_CH_MAX` 由 `64` 扩至 `128`；`stage_set()` 在 `s->ntx == 0 && s->nim == 0` 时跳过 `g_reg_mu` 互斥锁。
   - **P2.1 · `VK_KHR_push_descriptor` + 异步录制 `R_PUSHDESC` + Mali `v1.r54p1` 驱动 Bug 绕过**（开关 `DM_VK_PUSH_DESC=0`；若 `DM_VK_SET_REUSE=1` 或驱动 `maxPushDescriptors < 8` 自动关闭）：
     - `sh_get()` 为符合条件（`!ndyn && !modvsf && (set & 3) <= 1 && tot <= maxPushDescriptors`）的着色器创建 `dsl_push`；
     - `pipe_make()` 每条图形管线布局择最热阶段作为唯一 push set（优先 FS `i=1`，无 FS 如阴影 pass 时退选 VS `i=0`），`cpipe_make()` 为计算 set 0 启用 `dsl_push`；`stage_set()` 走 `pset == NULL` 直包 `g_push_buf` 跳过 `ds_get` 与 `vkUpdateDescriptorSets`，并同步适配 `gfx_vk_mesh.inc` / `gfx_vk_meshemu.inc` / `gfx_vk_rec.inc`（`R_PUSHDESC`）；
     - **Mali `v1.r54p1` 驱动崩溃定位与修复**：OT2 战场首次进入阴影 depth-only pass（`setLayoutCount == 1` 推 `set=0`）后切回着色 pass 推 `set=1` 时，Mali 驱动在 `libGLES_mali.so+0x9bf97c`（`addr=0x5c`）触发 `SIGSEGV`；以独立 NDK 复现程序 0.1 秒精确复现并确认系驱动未校验 `set < prev_layout->setLayoutCount` 直接解引用 `prev_layout->sets[1]`（`NULL+0x5c`）。在 `pipe_make()` 中开启 `g_push_desc` 时保底 `nset >= 2`（`sets[1]` 以 `g_empty_dsl` 填充）彻底消除崩溃。
   - **P2.2 · `DM_VK_RECORDER=auto` 按游戏白名单启用**（开关 `DM_VK_RECORDER=0|1|auto`，显式 `0`/`1` 始终覆盖）：当前仅收录 E1/E2 实测高 draw CPU 瓶颈作《歧路旅人 2》（`0100A3501946E000`）。
2. **主仓同步**：更新 [.upstream-ref](.upstream-ref) 至 `4d9cb72f068d7cc6c58965c6d2730c733770b691`（`0` 补丁），刷新 [design/profiles_index.json](design/profiles_index.json)。

### Find X10 实机三作验证（2026-12-11，`karto-engine@4d9cb72f0`，均零崩溃、零视觉回归、`DM_VK_SET_STATS=1` 零异常）
1. **《歧路旅人 2》（雷剑将战场 720p · 默认配置 `DM_VK_PUSH_DESC=1` + `DM_VK_RECORDER=auto`，`7,627` 帧）**：
   - 累计 **`6,067,340` 次** `vkCmdPushDescriptorSetKHR` 调用，**`0` 崩溃、`0` `[RED]`**，描述符校验 `0 / 9,989,875` 异常；战场画面正常。
   - 每帧分配/回收描述符集由 ~3,300 降至 **`1,238`**（**−62.5%**）；`tbuf_view` 同 chunk 缓存命中 **`1,052,529` 次**（战场约 `370` 次/帧，总缓存命中 `510.6 万` 次）。
   - 同温热机 A/B 对比（同开 `DM_VK_RECORDER=auto`，战场尾 600 帧）：`DM_VK_PUSH_DESC=0` → **`1`**：FPS `49.57` → **`50.67`**（尾 300 帧 `48.69` → **`50.27`**），`frame p50` `19.49` → **`19.09 ms`**（300 帧稳态 `18.09 ms`），`frame p95` `28.12` → **`27.26 ms`**，`sub_cpu p50` `13.07` → **`12.65 ms`**（`p95` `19.71` → **`18.32 ms`**，`log` 300 帧均值 `11.21–11.64 ms`）。
2. **《宝可梦 剑》（化朗镇民居 3D 室内 720p · 默认配置，`5,400+` 帧）**：
   - 累计 **`1,339,885` 次** `vkCmdPushDescriptorSetKHR` 调用，描述符校验 `0 / 3,384,417` 异常，零崩溃、零视觉回归、零 Vulkan/op-59 `[RED]`。
   - 每帧描述符集降至 **`321`**（较 P1 −53%），`sub_cpu p50` `8.05` → **`7.96 ms`**（300 帧稳态室内 **`7.75 ms`**，回放线程 `7.44 ms`），`sub_cpu p95` `10.24` → **`9.54 ms`**，`frame p50` 稳态 `16.79 ms`（600 帧含过渡 `17.02 ms`），`passes = 50.7`。
   - **A/B 验证 `DM_VK_RECORDER=1`**：开启后虽把 `sub_cpu p50` 压至 `6.44 ms`，但每帧 `1.32 ms` drain 同步开销导致帧率反向退化（`54.89` → `52.93 fps`，`frame p50` `17.02` → `17.62 ms`），**确认不将《剑》加入白名单**。
3. **《宝可梦传说 Z-A》（密阿雷站 3D 站台 `722 draws/帧`，`1,653` 帧）**：
   - 累计 **`583,006` 次** `vkCmdPushDescriptorSetKHR` 调用，`0` 崩溃、`nvn_piece_record_bad = 0`、`op 59 [RED] = 0`，描述符校验 `0 / 1,351,112` 异常，3D 密阿雷站台画面正常无伪影。

### 当前 GE2 差距与下一步（E2 P3 线索）
- 已清理 Find X10 三作测试 `env.txt` 与临时 `.tsv` 文件；Win11 RTX 4060 主机仍离线，GE2 暂未关闭。
- 实测计数器显示 OT2 战场剩余约 `2–3 ms` CPU 差距集中在两处高频热路径，为下一轮 **E2 P3** 提供精确量化切入点：
  1. 每帧仍有 **`~1,545` 次** `tbuf_view` 未命中缓存触发每 draw `vkCreateBufferView` + `vkDestroyBufferView`（46.6% miss）；
  2. 每帧 **`~4,021` 次** `ucopy` miss 与 **`~8,935` 次** `ucopy` 字节比对（`DM_VK_UB_TRUST` 未启，arena + shadow 双拷）；
  3. 叠加计划内 **P3 `VK_EXT_extended_dynamic_state{,2,3}` + `VK_EXT_graphics_pipeline_library`** 进一步压低管线切换与编译毛刺。

---

## 2026-12-12 · Phase E2 P2.5（`karto-engine@adfd67da5` · 《宝可梦传说 Z-A》GPU 驱动管线专项剖析与通用回放优化）

### 背景
- Find X10 上《宝可梦传说 Z-A》（`0100F43008C44000`）密阿雷车站 3D 场景基线仅 **`20.43 FPS`（p50 `20.13 FPS`，`frame p50 49.69 / p95 55.18 ms`，`@nvn_ms 43.91 ms`，`@proc_cpu_ms 77.13 ms`）**。
- 经 `simpleperf` 与引擎计数剖析，锁定七类通用回放瓶颈：GPU 快照回读走非缓存 arena（`vk-done` `14.80 ms/帧`）、`nvn_dirty.c prep_write` 线性扫池、每帧 150 次 Transform Feedback 逐次开/关通道与死拷贝、每帧 2 次 GPU 间接绘制管线 drain、`c0[0x644]` 补丁切碎 49 个 RenderPass、写回表 `O(N_wb)` 扫描（`fwd_hit` / `stream_fwd` / `dep_log` / `chunk_hits` / `wb_promote`）、以及每帧 `22.8 MB` 动态顶点缓冲 + `8.58 MB` 常量缓冲双拷与标量 16→32 位索引扩宽。

### 已完成
1. **引擎原生落地七项通用 MIT 优化（[`wufulin/karto-engine@adfd67da5`](https://github.com/wufulin/karto-engine/commit/adfd67da537caa6b058527b27715affa9411111f)，全部配备独立开关与安全回退）**：
   - **GPU 快照缓存回读**（`w->gsnap`，开关 `DM_VK_GSNAP_RB=0`）：`vk-done` 写回落地耗时 `14.80 → 2.2 ms/帧`（**−85%**）。
   - **`nvn_dirty.c` `prep_write()` 线程局部 O(1) 池缓存**：通过全部 6 套宿主机并发/槽复用单测（`t_nvn` + 5 组 `t_dirty_*`）。
   - **Transform Feedback 通道合批 + GPU 直连转发 + 全步长死拷贝消除**（`DM_VK_TF_BATCH=0` / `DM_VK_TF_FWD=0`、`tf_full`）：150 次 TF 共享 1 个空通道，跳过 `6.65 MB/帧` 冗余拷贝。
   - **GPU 间接绘制转发 + SPIR-V `c0[0x644]` `BaseInstance` 重写**（`DM_VK_DRAW_IND_FWD=0`、`DM_VK_SPV_BINST=0`，新增自包含头文件 `dm/android/spv_binst.h`）：全量审计 Z-A `spv.zip` 28,603 份着色器中全部 `775` 个 VS（`1,550/1,550` 模块通过 `spirv-val --target-env vulkan1.2`），消除 100% GPU drain（`guest reads of draws: 0/0`）与 `49` 次 RenderPass 断裂（`121.9 → 71.8`）。
   - **O(1) 增量 2048 位 `wb_filter` + 64 KiB 粒度写回倒排索引 + `dep_log`/`wb_promote` 短路**（`DM_VK_WB_INDEX=0`，通过 `test_wb_filter.py` 10/10）。
   - **基于 `VK_EXT_external_memory_host` 的分块零拷贝顶点/索引/UBO 缓冲**（`DM_VK_EXT_HOST_MEM=0`、`DM_VK_VBUF_HOST=0`、`DM_VK_UBO_HOST=0`）：16 MB/8 MB 步进分块，按 64 KiB 块 dirty-tracking 隔离静态与动态区，动态区记录精确 4 KiB 页位图并在 `chunk_submit()` 一次性合批 `vkFlushMappedMemoryRanges`（`234 → 7.5 次/帧`，仅 `0.95 ms/帧`），`bind_vbufs` 拷贝降 **−97%**，`ucopy` 拷贝从 `8.58 MB` 降至 **`0.29 MB/帧`（−96.6%）**。
   - **原生宽度 16/32 位直接索引路径 + ARM64 NEON 上下界扫描**（`idx_minmax_u16` / `idx_minmax_u32`）：`vk_draw_` 热点占比由 `9.7%` 压至 `2.8%`。
2. **主仓同步与门禁**：更新 [.upstream-ref](.upstream-ref) 至 `adfd67da537caa6b058527b27715affa9411111f`（`0` 补丁），刷新 [design/profiles_index.json](design/profiles_index.json)，五大门禁全绿。

### Find X10 实机三作验证（2026-12-12，`karto-engine@adfd67da5`，均零崩溃、零新增 `[RED]`、画面逐像素正常）
1. **《宝可梦传说 Z-A》（密阿雷车站 3D 站台 · 同存档 `e2_verify_save`，最终干净包 `za_final`）**：
   - **稳态（Find X10 默认省电 ~1.2 GHz）**：FPS **`20.43` → `38.45 FPS`（+88.2%，p50 `20.13` → `38.45 FPS`）**，`frame_ms` **`49.69 / p95 55.18 ms` → `26.01 / p95 29.99 ms`**，`@nvn_ms` **`43.91` → `19.08 ms`（−56.5%）**，`@sub_cpu_ms` `19.81` → `17.39 ms`，`@proc_cpu_ms` **`77.13` → `58.57 ms`（−24.1%）**。
   - **高频窗口（2.7–2.9 GHz，如游戏空间/性能模式）**：同场景可达 **`~49–50 FPS`**（`frame_ms ~20.1 ms`，`@sub_cpu_ms ~10.6 ms`，`@proc_cpu_ms ~29.1 ms`）。
   - **A/B 确认**：`DM_VK_RECORDER=1` 在 Z-A 上仅 +1 FPS 却增耗 +8.5 ms 总 CPU，不加入白名单。
2. **《宝可梦 剑》（化朗镇民居 3D 室内 · `e1_saves/postwick_out`）**：
   - `FPS = 56.79 (p50 59.89)`（基线 `56.88 / p50 59.56`），`@sub_cpu_ms` `7.83 → 7.48 ms`，`@proc_cpu_ms` `25.80 → 24.82 ms`，零新增 `[RED]`，0 drains。
3. **《歧路旅人 2》（雷剑将开场战场 · `e1_saves/ot2_hikari`）**：
   - `FPS = 50.03 (p50 51.24)`（基线 `51.55 / p50 52.54`），`0` `[RED]`，`0` drains，零拷贝直绑 `627 万` 次 UBO 与 `43 万` 次 VB 均画面正常。
- 已确认 Find X10 三款游戏均已清除 `env.txt` 与临时 `.tsv`，并保留最终优化版 Z-A APK 安装在机内（不触碰玩家真存档）。

---

## 2026-12-13 · Phase E2 P3（`karto-engine@5b0516a7c` · `EDS1/2/3`、4 段 `GPL`、零拷贝 `tbuf_view`、小 UBO 零拷贝与宿主池上限修复）

### 已完成
1. **引擎原生落地三项 P3 优化与两轮 `simpleperf` 热路径收口（[`wufulin/karto-engine@5b0516a7c`](https://github.com/wufulin/karto-engine/commit/5b0516a7c842c84bd63090c9917bae4d6d44b7fc)，全 MIT、全部配独立开关与回退）**：
   - **P3.1 · `VK_EXT_extended_dynamic_state{,2,3}`（开关 `DM_VK_EDS=0|1`，默认 `1`）**：
     - 在 `vk_try()` 逐位查询 EDS1/2/3 特性与 `dynamicPrimitiveTopologyUnrestricted`（OPPO Find X10 `Mali-G1-Ultra MC12` 实测支持 `EDS1 + EDS2 + EDS3.depthClampEnable`，`topoUnr=0`、`logicOp/polygonMode/a2c/cbEn/cbEq/cwm=0`），通过 `vkGetDeviceProcAddr` 加载全部入口（兼容 `VK_NO_PROTOTYPES` 与 Windows x64）。
     - `pipe_key_eds_canon()` 将动态状态折叠出 `pipe_key`（`topoUnr=0` 时保持拓扑类内规范化，`k->tf != 0` 与 `mesh` 管线安全排除），`prewarm_thread()` 同步归一化 `.keys4` 记录；修复 `apipe_ok()` 读取真实 `D.ds.*` 状态；扩展 `g_bf.ok` 为 64 位去重掩码，并在 `gfx_vk_rec.inc` 中增加 `R_EDS_U32 / R_EDS_SOP / R_EDS_CBEN / R_EDS_CBEQ / R_EDS_CWM` 异步录制指令；适配 `gfx_vk_mesh.inc` 与 `gfx_vk_meshemu.inc`。
   - **P3.2 · `VK_EXT_graphics_pipeline_library` 4 段管线库缓存与快速链接（开关 `DM_VK_GPL=0|1|auto`，默认 `auto`）**：
     - 按 `VI / PR / FS / FO` 四段建立 `g_gpl_mu` 线程安全缓存（支持后台 `apipe_thread` 与 `prewarm_thread` 并发编译）、`VK_PIPELINE_LAYOUT_CREATE_INDEPENDENT_SETS_BIT_EXT` 独立集布局（保留 Mali `push_descriptor` `nset >= 2` 绕过）以及链接失败自动回退单体 `lm_pipeline()`。
     - Find X10（Mali `fastLinking=0`）冷缓存实测验证 `DM_VK_GPL=1` 全部 `219` 条管线零回退（`VI=16, PR=78, FS=206, FO=42, fallback=0`）、`0 [RED]`、画面正常，但因驱动 `fastLinking=0` 链接编译耗时 `3,824 ms` vs 单体 `39 ms`，实测校准 `DM_VK_GPL=auto` 仅在 `fastLinking != 0`（如 RTX 4060 / Turnip）自动启用。
   - **P3.3 · 零拷贝 `tbuf_view`、小 UBO 阈值下调与热路径收口**：
     - 新增 `tbuf_host_get()`（开关 `DM_VK_TBUF_HOST=0|1`，默认 `1`）：为导入的 `VK_EXT_external_memory_host` 池块追加 `VK_BUFFER_USAGE_UNIFORM_TEXEL_BUFFER_BIT`（不兼容自动回退），在 `tbuf_view()` 中新增 L0 零拷贝路径 + 4,096 槽直映视图缓存 `g_tbv_fast` + 256 槽 NVN 格式表缓存，并在 `ib_pool_drop()` 中于 `all_wait()` 后安全销毁对应持久 `VkBufferView`（`tbuf_views_drop_buf()`）。
     - 下调 `ubo_host_get()` 阈值至 `DM_VK_UBO_HOST_MIN=16`（默认 `16`，可用 `=128` 回退对比）并改为校验 `al <= avail`；在 `stage_set()` 零拷贝命中时跳过冗余 `mtl_addr()`（消除 `simpleperf` 实测 `tlsdesc_resolver_dynamic` 热点）。
     - 将 `host_chunk_get()` 升级为 1,024 槽内联提示快路径、`ib_pool_flush_range()` 增加动态块免 `nvn_dirty_now()` 原子快路径；同时根据《宝可梦 剑》实测日志修复极小 `c1` 池（`< 64 KiB`）占满 `IB_POOL_MAX=128` 导致主 UBO 池无法零拷贝的问题（上限提至 `IB_POOL_MAX=512` 并跳过 `< 64 KiB` 小池）。
2. **宿主机单测与主仓同步**：
   - `engines/karto-engine/dm/gfx/tests/t_nvn`：**664 / 664 通过**；三款游戏 Android 宿主库（OT2 / 剑 / Z-A）均零告警通过 NDK 编译与 16 KiB 对齐验签。
   - 推送 `wufulin/karto-engine@5b0516a7c842c84bd63090c9917bae4d6d44b7fc`，同步主仓 [.upstream-ref](.upstream-ref)（`0` 补丁）与文档进度。

### Find X10 实机三作验证与独立开关 A/B（2026-12-13，`karto-engine@5b0516a7c`，零崩溃、零新增 `[RED]`、截图逐像素正常）
1. **《歧路旅人 2》（雷剑将开场战场 720p · `e1_saves/ot2_hikari`，`2,056 draws / 64 passes`，末 600 帧）**：
   - **P2.5 基线（`adfd67da5`）→ P3 全开（`5b0516a7c`）**：
     - `FPS mean` **`51.81` → `56.68 FPS`（+4.87 FPS / +9.4%）**，`FPS p50` **`52.38` → `57.37 FPS`（+4.99 FPS / +9.5%）**
     - `frame p50` **`19.09` → `17.43 ms`（−1.66 ms）**，`sub_cpu p50` **`12.70` → `10.26 ms`（−2.44 ms / −19.2%）**，`nvn p50` **`14.36` → `12.76 ms`（−1.60 ms）**，`proc_cpu p50` **`50.23` → `42.60 ms`（−7.63 ms / −15.2%）**，`0 [RED]`，稳态 `0 drains`（较 E1 热稳态基线 `13.14 ms` 已降 **−21.9%**）。
     - 每帧逐 draw `tbuf_view` 创建由 `1,577` 降至 **`10`（−99.4%）**；每帧 `ucopy` 分配由 `2,719` 降至 **`43`（−98.4%）**；`pso_memo` 命中率 `94.0%`，`bf_pipeline` 跳过率 `93.4%`，动态状态去重 `97.1%`。
   - **独立开关 A/B 与正确性校验（同机同二进制）**：
     - **`DM_VK_EDS=1` vs `0`**：实机玩法 `54.55 → 56.68 FPS`（`+2.13 FPS`）、`sub_cpu p50` `11.30 → 10.26 ms`（`−1.04 ms`）、`sub_cpu p95` `20.78 → 17.16 ms`（`−3.62 ms`）；冷缓存（`--clear-pcache`）管线编译耗时 `67 → 39 ms`（`−41.8%`），`DM_VK_PSO_CHECK=1` 实测 **85,668 次 draw 校验 0 偏差**。
     - **`DM_VK_GPL=1` vs `0`（冷缓存）**：`219` 条管线全部 4 段库成功链接（`VI=16, PR=78, FS=206, FO=42, fallback=0`），`0 [RED]`、画面正常，耗时 `3,824 ms` vs 单体 `39 ms`（验证 Mali `fastLinking=0` 下 `auto` 自动关闭正确）。
     - **`DM_VK_TBUF_HOST=1` vs `0`**：`48.69 → 56.68 FPS`（`+7.99 FPS`）、`sub_cpu p50` `14.51 → 10.26 ms`（`−4.25 ms / −29.3%`）、每帧逐 draw `tbuf_view` 创建 `1,561 → 10`。
     - **`DM_VK_UBO_HOST_MIN=16` vs `128`**：`sub_cpu p50` `10.63 → 10.26 ms`（`−0.37 ms`），累计 `ucopy` 分配由 `915.9 万（714 MB）` 降至 `19.1 万（240 MB，−97.9%）`。
2. **《宝可梦 剑》（化朗镇民居 3D 室内 720p · `e1_saves/postwick_out`）**：
   - 修复小池占满 `IB_POOL_MAX` 后，导入 chunk 由 `128`（饱和）降至 `13`，**`sub_cpu p50` 降至 `7.14 ms`（达成 GE2 `<= 7.3 ms` 门槛）**，`GPU p50` `11.75 ms`，`FPS p50` **`59.88 FPS`**，`frame p50` `16.70 ms`，`0` 新增 `[RED]`，截图画面正常。
3. **《宝可梦传说 Z-A》（密阿雷车站 3D 站台 · `e2_verify_save`）**：
   - 稳态 **`40.01 FPS mean / 39.90 FPS p50`**（`frame p50 25.06 ms`、`GPU p50 13.85 ms`、`0 drains`、`0` 崩溃），较 P2.5 稳态（`38.45 FPS`）继续提升 `+1.56 FPS`，截图画面正常。
- 已核验 Find X10 三款游戏均已清除 `env.txt` 与临时 `.tsv`，不触碰玩家真存档。

### 当前状态与下一步
- `wufulin win11`（RTX 4060）仍离线，**E0a / E0b / E2** 保持 `pending` 待 Win11 回归补测；OT2 720p 热稳态 `sub_cpu p50` 已压至 `10.26 ms`（距 E1 设定的 `<= 9.8 ms` 目标仅差 `0.46 ms`，且在 `SKIN 35–36 °C` 热态下跑出 `57.37 FPS p50`）。
- 后续可根据优先级推进 **Phase E3（Vulkan BC1–3→ASTC 4×4 降耗与显存优化 + ADPF 调优 + 桌面 Turnip UI）**，或在 Win11 上线后一口气补齐 `GE0a / GE0b / GE2` 回归并验证 RTX 4060 下 `DM_VK_GPL=auto`（`fastLinking=1`）快速链接收益。

---

## 2026-12-13 · 修复 Android / Windows Vulkan `DMSH_SBLEN_BANK`（c27）缺失导致《宝可梦传说 Z-A》中文字幕与菜单全消失（`karto-engine@343e4b2a0c56`）

### 背景与根因
- OPPO Find X10 上《宝可梦传说 Z-A》（`0100F43008C44000`）全部游戏对话与菜单文字均未渲染。
- 经 SPIR-V 反编译与 Find X10 帧级 dump 定位：离线着色器翻译器 `dmsh_xlate` 开启 `TranslationFlags.MetalStorageBounds`，会在每个游戏 SSBO 读写/原子指令前插入常量缓冲槽 **27（`DMSH_SBLEN_BANK`，`dmsh_abi.h`）** 的 `(idx + c27[2*slot]) < c27[2*slot+1]` 越界保护。Z-A Android 着色器集中共有 **656 个着色器**声明使用 `slot 27`，包括动态字形顶点着色器 `c7ee515f1d3883a0`（`main#BNSH@0x3ef8000#var0`，从 `vp_s0` 读取字形四边形位置/尺寸/颜色/UV/层索引）。
- Android Vulkan 与 Windows `droidplay-x64` 共用的 `dm/android/gfx_vk_draw.inc` `stage_set()` 未处理 `slot == DMSH_SBLEN_BANK`，落入 16 字节全零回退（`[dump] c27: no source, 16 bytes`），导致 `inBounds` 恒为假、所有 SSBO 读返回 `0`，字形四边形全部塌缩不可见。

### 已完成
1. **引擎原生修复（[`wufulin/karto-engine@343e4b2a0c56`](https://github.com/wufulin/karto-engine/commit/343e4b2a0c563d216f417ba9a7c095f00e1be4e3)，基于含 Phase E2 P3 的 `5b0516a7c`）**：
   - 新增纯 MIT 自包含头文件 `dm/android/sblen.h`（`VK_SBLEN_WORDS`、`vk_sblen_init`、`vk_sblen_put`，按 `dmsh_abi.h` 布局填充 `before = 0`、`total = min(bound_bytes >> 2, UINT32_MAX)` 并清零稀疏元数据尾段 `[64..191]`）。
   - 在 `dm/android/gfx_vk_draw.inc` `stage_set()` 延迟至 `sbufs` 解析完成（覆盖 `gm_inplace` / `gm_inplace_w` 及转发缓冲）后写入 `DMSH_SBLEN_BANK`（c27），清零 `DMSH_TBIAS_BANK`（c26）至着色器声明长度，初始化 `dump_on()` 栈变量 `vb[0] = 0`，并将 `CB_MAX` 由 `20` 扩至 `22`（同步更新 `gfx_vk_mesh.inc` / `gfx_vk_meshemu.inc` 的 `dyn[CB_MAX]`）。
   - 新增宿主机 C-via-ctypes 回归测试 `dm/tools/tests/test_vk_sblen.py`（4/4 通过）。
2. **主仓同步**：更新 [.upstream-ref](.upstream-ref) 至 `343e4b2a0c563d216f417ba9a7c095f00e1be4e3`（`0` 补丁），刷新 [design/profiles_index.json](design/profiles_index.json)。
3. **OPPO Find X10 实机复验（默认配置，无 `env.txt`，保留原存档）**：
   - 对话框（「是密阿雷市啊！▼」）、教程弹窗（「记录（保存）」及多段中文正文/高亮/按键图标）、主菜单（「腰包」、「初次造访密阿雷市」、「₽10000」）、场景交互提示（「对话」）及底栏按键提示均清晰正常渲染。
   - 使用最终推送的 `343e4b2a0c56` 重编并签名 16 KB 对齐 APK（`4 .so` 校验通过）覆盖安装至 Find X10，日志确认 `build: commit 343e4b2a0c56`、`force: 470 entries hit`，实跑 `1,800+` 帧稳态 `frame p50 24.68 / p95 28.06 ms`、`GPU p50 13.67 ms`、`852,631` 次 `vkCmdPushDescriptorSetKHR`，零着色器/描述符 `[RED]` 报错；已清理手机端临时诊断文件。

---

## 2026-12-14 · Phase E3（`karto-engine@c3396c3a2` · Vulkan BC1–3→ASTC 4×4 GPU 转码、PSNR 闸门、ADPF 热余量调优、双端 Turnip UI 与闸门 GE3 达成）

### 已完成
1. **E3.1 · 纯 MIT Vulkan BC1–3→ASTC 4×4 计算着色器转码 + ETC2 / EAC 评估 + PSNR ≥ 38 dB 画质闸门（[`wufulin/karto-engine@c3396c3a2edb`](https://github.com/wufulin/karto-engine/commit/c3396c3a2edba1b6f897005c645371fb80761b72)）**：
   - 新增 `dm/android/shaders/bc2astc.comp`（纯 32 位 Vulkan 1.1 GLSL，通过 `spirv-val` 与 200,000 随机块逐比特一致单测 `t_bc2astc --unit` 821/821，严禁 Apache-2.0 `astc-encoder`）、`dm/gfx/tex/nvn_bc_xlat.{h,c}` 与 `dm/android/gfx_vk_bc2astc.inc`。
   - 支持 `DM_VK_BC_MODE=astc|decode|etc2|astc+eac`（兼容 `DM_NO_BC_ASTC=0` / `DM_VK_BC_EAC=1`，BC6H/BC7 保持 `bcdec`）、`<DM_ROOT>/bc3_keep_rgba8.tsv`（`nvn_texkey`）保留规则、分层/全块 `PSNR >= 38.0 dB` 门禁及 `etc2 -> astc -> rgba8` 原地 `vkCmdBlitImage` 无损回退；修复 Game Freak / Trinity 对所有压缩贴图置位 `NVN_TEXTURE_FLAGS_IMAGE` 的误排除。
   - **OPPO Find X10 三作多模式显存与 100% 全块 PSNR 实测**：
     - 《歧路旅人 2》（雷剑将战场 720p）：`astc` 转码 `502–550` 张节省 **74.5%–74.7%**（`113.0 vs 444.1 MB` RGBA8，`DM_VK_MEMREPORT` `device memory` `1,016.2 → 744.6 MB` 净省 `271.6 MB`，`PSNR min 38.00 / mean 54.87–55.51 dB`，`101–161` 张 UE4 通道打包遮罩自动原地回退 RGBA8）；`etc2` 节省 **80.0%**（`89.0 vs 444.7 MB`，`42` 张级联回退 ASTC，因流式 CPU 编码 FPS 降至 `43.36`，确立 GPU `astc` 为默认、`etc2`/`astc+eac` 为可选）。
     - 《宝可梦 剑》（化朗镇室内 720p）：`astc` `135/135` 张节省 **74.8%**（`12.9 vs 51.2 MB`，`PSNR min 39.60 / mean 61.40 dB`，`0` 回退）；`etc2` 节省 **85.5%**（`7.2 vs 49.5 MB`）；`astc+eac` 另转码 `64` 张 BC4–5 节省 `49.0%`。
     - 《宝可梦传说 Z-A》（密阿雷站 3D）：`astc` `35/35` 张节省 **74.9%**（`13.9 vs 55.6 MB`，`PSNR min 40.76 / mean 59.06 dB`，`0` 回退）。
2. **E3.2 · ADPF 32 帧滚动窗口线程集修复与 1 Hz `AThermal_getThermalHeadroom` 平滑退坡**：
   - `dm/android/plat_android.c` 升级为 32 帧滚动位图评分 + `APerformanceHint_setThreads` 原地更新（上限 8 线程，`DM_VK_ADPF_THREADS=rolling|legacy`），在 `hle_nvn.c` / `hle_hid.c` 低开销采样活跃 guest 线程，拦截 `< 8 ms` 音频混音线程覆盖帧目标，并按 Find X10 实测校准 `0.58–0.66`（`LIGHT`）至 `1.00` 热余量平滑退坡与单帧毛刺阻尼。
   - 真机日志确认：《宝可梦 剑》会话补齐为 **5 线程**（纳入 `NVN queue replay`）、《歧路旅人 2》纳入 **6 线程**、《Z-A》纳入 **8 线程**（密阿雷站 `FPS p50` 由 `39.90` 升至 **`42.88 FPS`**）；同时隔离定位 Mali `v1.r54p1` 驱动在开启诊断扩展 `DM_VK_MEMREPORT=1` 时的万帧级内部跟踪累积现象并记入报告。
3. **GE3 · 15 分钟 × 3 轮真机功耗、放电电流与温升终验基准**（详录见 [docs/reviews/phase-e3-mobile-power-astc-report.md](docs/reviews/phase-e3-mobile-power-astc-report.md)）：
   - **《宝可梦 剑》720p 三轮中位数**：**`P_total = 3.153 W`**（`r1 3.153 / r2 3.153 / r3 3.113 W`，较 E1 `4.26 W` **−26.0%**，达成 `≤ 3.8 W`），电池放电电流 **`197.2 mA`（−54.8%）**，**`FPS p50 = 59.99`**（`16.67 ms`），15 分钟 `SKIN ΔT = +0.95 °C`、`BATTERY ΔT = +0.8 °C`，全程 45 分钟 `thermal_status = 0`。
   - **《歧路旅人 2》720p**：同温 30 秒 **`P_total = 4.468 W`**（较 `5.25 W` **−14.9%**，达成 `≤ 4.6 W`，电流 **−26.8%**）；**15 分钟 × 3 轮热稳态中位数**：`FPS p50 = 52.14`（高于 E1 热稳态 `49.29`），同高 VBUS 档电流 **`208.7 mA`（−13.8%）**，单帧能耗 `104.1 → 95.3 mJ/帧`（`−8.5%`，退坡前 `92.4 mJ` `−11.2%`），高热稳态 15 分钟 `SKIN ΔT = +1.04 °C`（较 E1 5 分钟 `+2.90 °C` **下降 −1.86 °C ≥ 1.5 °C**），累计 >21 万帧 `0 [RED]`、零内存泄漏，测毕已完整还原手机状态并清除全部临时文件。
4. **E3.3 · 双端桌面启动器 Turnip 驱动导入 UI 与 `--vk-driver` 16 KB 对齐打包**：
   - 新增 macOS（[TurnipDriverPackage.swift](frontend/Sources/KartoCore/TurnipDriverPackage.swift) + `ExportSessionStore` + `ExportEngineDrawerView`）、Windows 11（[turnip.rs](windows/crates/karto-core/src/turnip.rs) + Tauri `inspect_turnip_driver` + 离线 UI）与引擎 `--vk-driver` + `mkapk.py`/`build_apk.py` 任意路径 `.so` 16 KB `ZIP_STORED` 对齐、Mali 真机直装自动置灰及 [test_e3_turnip_packaging.py](tools/tests/test_e3_turnip_packaging.py) 金样单测，双端统一如实标注 **「待 Adreno 真机补测」**。
5. **主仓同步与五大门禁**：锁定 [.upstream-ref](.upstream-ref) 至 `c3396c3a2edba1b6f897005c645371fb80761b72`（`0` 补丁），刷新 [design/profiles_index.json](design/profiles_index.json)，五大门禁全绿。

### 下一步
1. 启动 **Phase E4（Switch 2 Profile 39 位地址分配器验证、内置与样本 mesh / meshemu 着色器全量 `spirv-val` 离线校验、Mac 与 Win11 启动器按平台显示兼容徽章 · 闸门 GE4）**。
2. 待 `wufulin win11`（RTX 4060）上线后补齐 **E0a / E0b / E2** Windows 端回归测试并关闭 `GE0a / GE0b / GE2`。
