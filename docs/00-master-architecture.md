# 00 · 总体架构（四端版）

> 状态：**已落地运行**（当前演进里程碑见 [03-implementation-plan.md](03-implementation-plan.md)）。品牌名为 **Karto**（反向域名 `app.karto`，见 [D-013 / D-015](05-decision-log.md)）；按 [D-016](05-decision-log.md)，四端同源通用引擎底座为自有 MIT 引擎仓 **`wufulin/karto-engine`**（详案见 [08-karto-engine-spec.md](08-karto-engine-spec.md)），所有标识在代码里统一从 `BrandConfig` / `brand.rs` / `brand_config.py` 读取。

## 1. 定位

一个产品，把用户自己合法提取的 Switch 1 / Switch 2 游戏变成 **macOS、iOS、Android、Windows 11 x64** 上的原生程序，并给出暗色主机风格的零配置体验。

**差异化**：

1. 同类项目最多覆盖两三端：droidplay 覆盖 Mac / iPhone / Android，S2Arm 覆盖 Mac / iOS / Android，kirikae 覆盖 Windows / Linux。我们是**唯一的四端**。
2. 一个游戏库，四端出包；Mac 和 Windows 两个启动器的体验保持一致。
3. 存档在不同平台与引擎之间统一管理快照与迁移（互通边界见第 6 节）。

**不做的事**：不分发任何游戏、密钥或固件；不提供「分享 APK / EXE」入口。产物里含有游戏代码，仅供自用。

---

## 2. 关键技术事实：为什么是「两大引擎家族」

| | ARM64 家族（Mac / iOS / Android） | x86-64 家族（Windows 11 x64，不支持 Windows on Arm） |
|---|---|---|
| CPU 执行方式 | 游戏自身的 ARM64 指令**原生执行**，构建期只改写操作系统不允许的指令（TLS、x18、svc 等） | x86-64 处理器不能执行 ARM64 指令，只能**重编译**：构建期 AOT 或运行时 JIT |
| 引擎底座 | **[`wufulin/karto-engine`](https://github.com/wufulin/karto-engine)**（MIT，D-016；基于 `droidplay-core` / `nxnative` 血统，原生固化四端适配） | **`karto-engine` x64 宿主**（`dynarmic` JIT，0BSD + MIT，**四端同源**，已落地）；单作特调 `totk-pc-recomp`、`mkw-recomp`（MIT）；早期候选 `kirikae` 已按 [D-011](05-decision-log.md) 退役 |
| HLE 系统服务 | nxnative 的 C 版 HLE（`dm/host`） | `droidplay-x64` 复用同一套 `dm/host` C 版 HLE |
| 图形 | Apple 走 NVN→Metal（`nvn_mtl.m`）；Android 走 NVN→Vulkan 回放（`gfx_vk.c`） | Vulkan（`droidplay-x64` 复用 `gfx_vk.c`） |

> 结论：「四端」指的是一个产品 + 统一归组与存档仓库 + 两大引擎家族，**不是一个二进制引擎跑四端**。随着 Phase W2（`droidplay-x64`，决策 D-010）与 D-011 落地，Windows 通用引擎已与 ARM64 三端共用同一套 `dm/host` HLE、Profile、`RomFS.img`、`build-seeds`、Vulkan 回放与 `DM_SAVE` 存档（见 [04-windows-spec.md](04-windows-spec.md)）。

---

## 3. 系统拓扑

```mermaid
flowchart TB
    subgraph Launchers["1. 启动器 (共享设计 Token 与交互规范)"]
        MacL["macOS 启动器 (SwiftUI)\n目标: Mac · Android · iOS"]
        WinL["Windows 启动器 (Tauri 2 + Rust)\n目标: Windows x64 · Android"]
    end

    subgraph CommonAssets["2A. 四端通用资产层"]
        Import["导入与归组\n按 TitleID 合并本体/更新/DLC\n(NS1 用 prod.keys; NS2 .nup/导出目录免密钥)"]
        Saves["存档仓库 (Save Vault)\n按 TitleID 管理备份快照与迁移"]
    end

    subgraph NxAssets["2B. nxnative 系专属构建缓存"]
        Extract["nx_extract 解包 (.NET 10 构建)\nExeFS + RomFS.img (DMROMFS1) + NACP/图标"]
        Seeds["build-seeds 构建种子\n删除原始 NSP 后仍可重新出包"]
    end

    subgraph Arm64["3A. ARM64 引擎家族: karto-engine (锁定提交, MIT)"]
        Rewriter["patch_nso.py 改写器\nDM_TARGET = apple / android"]
        HLE["dm/host C 版 HLE"]
        Metal["Apple: NVN→Metal\n(可选 Mac 单作特调)"]
        Vk["Android: NVN→Vulkan 回放"]
        Apk["每款游戏一个 APK\n(免 JDK mkapk/apksign + 用户专属签名)"]
    end

    subgraph X64["3B. x86-64 引擎家族 (Windows 11 x64)"]
        DynX64["karto-engine x64 宿主 (dynarmic JIT, 四端同源)"]
        Tuned["单作特调: totk-pc-recomp · mkw-recomp"]
    end

    MacL --> Import
    WinL --> Import
    Import --> Extract --> Seeds
    Seeds --> Rewriter --> HLE
    HLE --> Metal
    HLE --> Vk --> Apk
    Seeds -->|"四端同源宿主复用"| DynX64
    Import -->|"原件 / .nup 直读"| Tuned
    Saves -.-> HLE
    Saves -.-> DynX64
```

---

## 4. 品牌与数据隔离

| 维度 | 取值 |
|---|---|
| 反向域名 | `app.karto`（独立项目命名空间，不含个人名称，见 D-015） |
| macOS 启动器 Bundle ID | `app.karto.mac` |
| macOS 游戏产物 Bundle ID | `app.karto.macgame.<tid16>` |
| Android 游戏 APK 包名 | `app.karto.game.t<tid16>`（小写） |
| iOS 共享壳 | `app.karto.shell` |
| macOS 数据根目录 | `~/Library/Application Support/Karto/` |
| Windows 数据根目录 | `%LOCALAPPDATA%\Karto\` |
| 引擎存档路径 | **必须打补丁**：nxnative 默认把存档写到 `~/Library/Application Support/nxnative/<TID>/`（`DM_SAVE`），要改到我们自己的数据根目录下，否则会和本机已装的 NX2Apple / nxnative 共用存档 |

与本机已安装工具的隔离对照（已按源码核实）：

| 工具 | 实际占用的标识与路径 |
|---|---|
| NX2Apple | `org.nxnative.NSPortBuilder`；`~/Library/Application Support/NS Port Builder/`、`…/NX2Apple/`、`…/nxnative/<TID>/`、`~/Library/Caches/NX2Apple/`；共享壳 `org.nxnative.shell` |
| S2Arm | `org.s2arm.*`；`~/Library/Application Support/S2Arm/`；`~/.s2arm/` |
| droidplay | Android 端 `org.nxnative.android`、`org.nxnative.game.t<tid>`；桌面端 `%LOCALAPPDATA%\nxnative\`、`~/.local/share/nxnative/android/`、`~/.android/nxnative-debug.jks` |

> 注意：droidplay-core 默认的 Android 包名 `org.nxnative.game.t<tid>` 与签名密钥路径 `~/.android/nxnative-debug.jks` 必须改成我们自己的独立包名与私有密钥路径，否则会和用户设备上已经安装的 DroidPlay 游戏冲突。

---

## 5. macOS 数据目录

```text
~/Library/Application Support/Karto/
├── config/
│   ├── preferences.json             # 签名备份确认、导出目录、自动匹配封面开关
│   └── keystore/karto-user.p12     # Android 专属签名密钥（首次出包时生成，并强制引导备份）
├── keys/prod.keys                   # Switch 1 解密密钥（Switch 2 .nup / 导出目录无需此文件）
├── library/
│   ├── catalog.json                 # 路径引用、版本、出包状态、名称、收藏和封面选项
│   ├── personal-covers/<UUID>.jpg    # 用户选图或游戏自带图标的本地副本
│   └── covers/                      # 可重新获取的横幅与方图缓存
├── engines/
│   ├── arm64/                       # karto-engine 锁定提交 + 可选热修队列生成的引擎树
│   └── tuned/                       # Mac 单作特调引擎（MacNativeGames / Kid with Sword / No Lag Kart，按需拉取）
├── toolchains/                      # 按需下载到私有目录，不污染系统全局环境
│   ├── venv/                        # Python 3.12+ 隔离环境（lz4, capstone, fonttools, zbic 等）
│   ├── dotnet/                      # .NET SDK 10（按需编译或运行辅助工具）
│   ├── zstd/bin/zstd               # Apple 构建压缩工具
│   ├── glslangValidator/bin/        # Apple 构建着色器编译工具
│   ├── xcodegen/bin/                # iOS 共享壳工程生成器
│   ├── cmake/                       # CMake 3.22+（编译 Android 原生宿主 .so）
│   ├── jdk/                         # OpenJDK 21（默认免 JDK mkapk/apksign 无需此项，仅 --legacy-sdk-pack 回退使用）
│   └── android-sdk/                 # NDK + platform-tools (adb)（默认免 JDK 打包无需 build-tools 与 platforms）
├── build-seeds/<TitleID16>/         # nxnative 系持久化构建种子
├── exports/
│   ├── mac/<Game>.app
│   └── android/<TitleID16>/
│       ├── <Game>.apk               # 每款游戏独立的签名 APK（< 2 GiB 小游戏可直接内嵌数据）
│       └── <Game>.romfs             # > 2 GiB 或勾选外置时的游戏数据（含对齐拼接的外置 DLC）
└── saves/<TitleID16>/               # Mac 端存档（引擎打补丁后写到这里）+ 从手机备份拉回的快照
```

**Apple 出包预检与恢复**（仅 macOS / iOS 目标）

- 按所选 SDK 执行 `xcrun -sdk <macosx|iphoneos> metal --version`。即使占位程序存在，编译器无法启动时仍提示下载 Metal 组件。预检、构建、设备发现、安装与传输沿用同一 `DEVELOPER_DIR`，不修改系统选择。
- 对 `zstd` 和 `glslangValidator` 先试运行私有目录和已有环境中的命令。缺失时按架构从 JuliaBinaryWrappers 下载固定版本（Zstd 1.6.0+1、glslang 15.0.0+0），校验 SHA-256、解压并试运行，复检通过后把对应目录加入构建子进程的 `PATH`。Python 包按实际 venv 版本选择，3.12 / 3.13 需要 `backports.zstd`。
- 下载归档在目标目录同卷暂存。验证入口后再首次移入或原子交换，验证或交换失败保留原目录。更新后如需回退，退出 Karto，移走对应私有工具目录并恢复已知可用的版本，再重新预检。无需改动游戏或存档。
- 检查和修复期间暂停关闭、切换目标及重复提交。重新进入出包页会使旧会话失效，即使选择同一游戏，迟到的结果也不能改写新预检。

### 5.1 macOS 游戏库与封面

- `GameInputClassifier` 按游戏 ID 归组，`GameImportMetadata` 读取可用的本地名称和图标。选择文件后先在内存中生成 `GameDraft`，用户确认后 `LibraryStore` 才写入游戏库。索引只引用源文件路径。再次添加同一款的更新或 DLC 时保留已有的名称、收藏、封面和出包记录。
- 个人封面在本地转为 JPEG，先写入新的 UUID 文件，再原子替换索引。失败时回收本次写入的图片，成功后清理不再被引用的旧图。索引损坏时阻止写入。移出游戏不会删除源文件、出包产物或存档。
- `config/preferences.json` 中的 `automaticArtworkMatching` 缺省开启，配置不可读时暂停匹配。启动、预览和重新开启匹配时，`ArtworkStore` 先读缓存，再通过现有 nlib 接口按 TitleID 查询缺失的封面，横幅还可通过 Nintendo 区域商店补齐。最多同时匹配三款，关闭开关会取消队列并保留缓存。此过程不上传游戏文件、用户输入的标题或个人图片。取消添加不会撤销已发出的查询或清空缓存。
- 旧索引按未收藏、自动选图、居中取景读取，无需批量迁移。降级前应备份 `library/` 和 `config/preferences.json`，旧版写回可能丢弃新字段。恢复时退出应用并一起还原索引、图片和偏好。

---

## 6. 跨端复用：哪些成立，哪些要验证

| 复用项 | 结论 | 依据 |
|---|---|---|
| `RomFS.img`（DMROMFS1）在 Mac / Android 之间复用 | **成立（解包层）** | `nx_extract --romfs-image` 生成一次 `RomFS.img`；Mac 直接使用，Android `--game-apk` 小于 2 GiB 时打进 APK，大于 2 GiB 时克隆（或拼接外置 DLC）为 `<Game>.romfs` |
| 着色器 SPIR-V 两端共用 | **部分成立** | `dmsh_xlate` 先产出 SPIR-V。Apple 端还要经过 `spirv-cross` 转 MSL 并在 MSL 层做修补；Android 端由 droidplay-core 的 `spv_build.py` 和 `spv_android.py` 处理。中间拆分可共享，最终产物两端各做一份 |
| `build-seeds` | **已移植，供四端同源引擎复用** | 覆盖 Mac / iOS / Android 及 Windows `droidplay-x64`。**单作特调 `totk-pc-recomp` / `mkw-recomp` 不能读取 `RomFS.img` 或 `build-seeds`**，它们直接读取原始 NSP/NSZ 或 `.nup` |
| Mac ↔ Android 存档（含特调引擎边界） | **同源引擎成立，特调按引擎区分** | 通用引擎（droidplay-core）、`Kid with Sword`（时之笛 NS2）与 `No Lag Kart`（马车世界）共用 `dm/host` 存档结构，互通；`MacNativeGames` 仅 5 款统一构建作品（含王国之泪、旷野之息、时之笛 NS2、咚奇刚 蕉力全开、Pokopia）支持共享存档，其余 7 款独立移植及 `nxkit` / `s2arm` 不互通 |
| ARM64 ↔ Windows（`droidplay-x64`）存档 | **实机双向验收通过** | 与 Mac / iOS / Android 共用 `DM_SAVE` 布局与标准 `saves/<TID>/` 便携 ZIP（详录见 [phase-w3-save-migration-report.md](reviews/phase-w3-save-migration-report.md)） |

---

## 7. 引擎仓库组织

按 [D-016](05-decision-log.md)，四端共用 [karto-engine](https://github.com/wufulin/karto-engine)。品牌、存档隔离和平台移植代码维护在引擎仓内，通用修复优先回馈 droidplay-core 和 nxnative。

- [`.upstream-ref`](../.upstream-ref) 锁定引擎提交。`python3 -B tools/engine.py sync` 按 [补丁队列](../patches/series) 顺序叠加临时热修。提交和补丁内容共同决定引擎版本。
- [引擎 PR #3](https://github.com/wufulin/karto-engine/pull/3) 已内置 Android 39 位地址空间回退和 Vulkan 着色器校验修复，主仓不再重复应用。SDK 0 和要求低地址的游戏仍优先使用专用预留逻辑，失败后才进入 [Android 回退路径](01-android-spec.md)。
- 升级时运行 `python3 -B tools/engine.py check`，同步后用 `python3 -B tools/generate_profiles_index.py` 更新双端兼容目录。若升级涉及 Vulkan 全局内存布局变更，需重新生成着色器缓存。回退时一并恢复原锁定提交、补丁队列和兼容目录，再重新同步并构建。

---

## 8. 许可证边界

| 来源 | 许可证 | 使用方式 |
|---|---|---|
| droidplay-core、nxnative、NX2Apple、MacNativeGames、kid-with-sword-remake、no-lag-kart、BananaNative、Swap2-Native、totk-pc-recomp、mkw-recomp | MIT | 可以纳入代码或作为按需拉取引擎，保留版权声明 |
| S2Arm | Apache-2.0 | **不纳入仓库**（见 D-012：macOS 启动器视图已全部净室重写为纯 MIT） |
| dynarmic | 0BSD | 可以纳入代码 |
| nx2android | 仓库级无许可证 | **只有 `nxnative/` 子目录**能按 MIT 使用（例如 `mkapk.py`、`apksign.py`） |
| nx2androidX（nx2arm）、Hokkaido、dkb-pc-recomp、ssbu-recomp、smo-recomp、switch2-recomp | GPL-3.0 | **禁止拷贝代码**。最多作为外部程序由用户自行下载和运行 |
| Switch2RECOMP | AGPL-3.0 | 不集成 |
| LASRecomp、cruisn-blast-recomp、zeldaret/botw、OdysseyDecomp | 无许可证或 NOASSERTION | 不集成 |

## 9. README 下载与对外网站

六种语言的 README 都使用 GitHub Releases 的 `releases/latest/download/<文件名>`。发布流程先核对带版本号的 DMG、EXE 和 MSI，再为稳定版的 DMG 和 EXE 各生成一份固定名称的副本。两份副本与原件一起纳入 SPDX 和 SHA-256 清单。预发布版不生成副本。只有 GitHub 将包含这两个文件的版本标为最新正式版后，直链才可用。若回退到缺少副本的旧版本，应同时将按钮改回[发行列表](https://github.com/wufulin/Karto/releases)。[客户端更新频道](09-client-online-update-spec.md)仍独立放行。

[多语言落地页](https://wufulin.github.io/Karto/) 与客户端独立。构建时将[六种语言的文案](../site/locales.json)嵌入页面，默认匹配浏览器语言，未匹配时显示英文。页首切换语言后可直接分享当前链接。参数 `?lang=zh`、`zh-TW`、`en`、`ja`、`es`、`fr` 分别对应简体中文、繁體中文、英语、日语、西班牙语和法语。卡带使用仓库里的原创示例插画。网页不读取个人游戏库，也不提供游戏、固件、密钥或游戏构建产物。

仓库的 Pages 来源设为 GitHub Actions。[Pages 工作流](../.github/workflows/pages.yml) 在网站相关文件合入 `main`、发布 Release 或从 `main` 手动触发时，使用主线的 [构建脚本](../tools/build_site.py) 和最新公开正式版的安装包清单生成静态站点。构建时将样式和交互脚本直接嵌入 HTML，避免浏览器把新版页面和缓存的旧版语言规则混用。保留独立的 `site.css` 和 `site.js` 供仍在缓存中的旧页面加载。其余静态资源仅包括图标、三张插画及 Manrope 字体和许可。构建任务只读，部署任务通过 `github-pages` 环境发布。安装包直接链接至对应版本的 GitHub Release，macOS 保留原有签名提示。按 [D-021](05-decision-log.md)，Windows 优先使用固定名称的 EXE，历史版本仍按附件清单匹配旧名称。签名状态由构建流程写入 `windows.json`，不参与 Windows 文件命名。

本地可在仓库根目录运行以下命令检查待部署目录，输出目录必须是新目录。

```sh
work=$(mktemp -d)
gh api repos/wufulin/Karto/releases/latest --jq '{tag_name, assets: [.assets[].name]}' > "$work/release.json"
python3 -B tools/build_site.py "$work/release.json" "$work/Karto"
```

若版本号或安装包命名不符合发布约定，构建会失败，线上保留上次成功部署。修正发布清单后从主线重新运行工作流。页面改动需回滚时，在主线通过 PR 撤销对应改动并重新部署。

## 10. macOS 安装映像

[打包脚本](../tools/package_macos_app.py) 先把 `LICENSE`、`NOTICE` 和 `THIRD_PARTY_LICENSES.md` 放入 `Karto.app/Contents/Resources/LICENSES/` 再签名。Finder 默认只显示左侧的应用与右侧指向 `/Applications` 的符号链接。[浮空岛背景](../design/sky-islands.tiff) 包含中文提示和虚线箭头，提供 640 × 360 和 1280 × 720 两种分辨率。图标和文件名由 Finder 绘制。

本机和 CI 都用 `hdiutil` 挂载临时可写的 HFS+ 映像。[布局脚本](../tools/dmg_layout.py) 根据卷内文件编号生成背景引用，向卷根的 `.DS_Store` 写入 640 × 360 点的窗口和图标坐标。卸载后将同一卷压缩为只读 DMG，再执行原有签名和公证流程。替换插画时要保持两种分辨率与图标位置对齐。恢复旧布局需回退打包改动并重新构建、签名和公证。

按 [D-020](05-decision-log.md)，正式发布的 macOS 作业只从受保护的 `macos-signing` 环境取凭据。临时钥匙串用于签署应用和 DMG，Apple 接受公证后装订票据，再只读挂载验证最终应用和映像。任何一项失败都会阻止发布。手动选择 `verify_macos` 时执行同一套检查，只保留 Actions 产物。配置和恢复步骤见 [CONTRIBUTING.md](../CONTRIBUTING.md)。

## 11. 桌面客户端在线更新（U0、U1 待验收）

[决策 D-019](05-decision-log.md) 在现有 D-017 自动发版流程之后增加独立的推送步骤。官网仍可展示最新正式版，macOS 和 Windows 启动器仅接受签名频道已放行的固定版本。客户端在下载前和显示已验证文件前复核用户确认的目标。出包期间可以下载，出包结束后才能显示文件。生产环境仍由用户自行退出并安装。离线检查失败不影响已有功能。

macOS 仅由 `KartoApp` 链接 Sparkle 2.11.0。应用层把签名 appcast 和已确认的 DMG 交给框架，负责确认、退出和重启。[原生协调器](../frontend/Sources/KartoCore/OperationCoordinator.swift)通过 `updates/operations.lock` 串行化整个出包会话、安装与运行时切换。安装交接由独立的 `pending-install.json` 跨进程保护。确认重启身份前，旧版和第二实例均不能开始新的写操作。GU3 未签收，普通构建不启动框架更新器。[GU3 签名演练](09-client-online-update-spec.md#61-u3-隔离验证与回退)单独编译，仅使用回环 HTTPS 源、短期测试索引和本次成对生成的应用，默认数据根与正式版分离。

Swift 和 Rust 共用按用途划分的[公钥表](../frontend/Sources/KartoCore/Resources/update-keys.json)。未配置公钥时不发起更新请求。各端把偏好、最高修订号和验签缓存单独写入应用数据根下的 `updates/`。Windows 的[安装器](../windows/src-tauri/installer/karto.nsi)先在独立目录验证新程序，再切换登记和快捷方式。详见 [09 客户端在线更新规范](09-client-online-update-spec.md)。

[U4 托管运行时](09-client-online-update-spec.md#73-运行时实现与恢复)由 Rust 核心统一验证。Windows 原生端和 CLI 直接读取，macOS 通过随应用签名的 `karto-runtime` 校验，Swift 在平台协调器保护下写入活动指针。三个签名角色与客户端更新分开。校验器无联网和激活命令。按宿主隔离的 `runtimes/` 保存签名证明、内容归档、版本目录和临时工作区。出包记录保存在 `build-records/`，受管缓存位于 `build-seeds/runtime/`。切换不改动存档、密钥、已有产物或共享壳。生产运行时公钥未启用。

## 12. 客户端双语与跨端偏好

macOS、Windows 11 x64 与 iOS 共享壳均支持**简体中文（`zh-Hans`）**与**英语（`en`）**，支持运行时无重启切换，默认遵循系统语言（`zh*` 映射为简体中文，其余默认英语）。

- **共享配置真源**：macOS（[KartoLocalization.swift](../frontend/Sources/KartoCore/KartoLocalization.swift)）与 Windows（[i18n.rs](../windows/crates/karto-core/src/i18n.rs)）共用 `config/preferences.json` 的 `uiLanguage` 字段（规范值 `"system"` / `"zh-Hans"` / `"en"`，反序列化兼容 `en-US` / `zh-CN` 等 BCP-47 写法），iOS 共享壳（[ShellLocalization.swift](../ios-shell/App/ShellLocalization.swift)）持久化于 `UserDefaults`。
- **优先级与只读启动**：环境变量 `KARTO_LANG` 始终高于磁盘偏好与系统语言（便于开发与双语 CI 矩阵测试）；客户端启动阶段仅同步内存态语言，不写盘；仅在用户主动切换语言时校验并原子写回 `preferences.json`，配置文件解析失败时拒绝覆盖磁盘原文件以保护签名备份记录与导出偏好。
- **动态警告与进度重渲染**：游戏导入警告（`GameImportWarning`）与导出进度里程碑按语言无关的枚举键动态渲染，历史入库记录与进行中的导出任务在切换语言后立即同步更新文案。
