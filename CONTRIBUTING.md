# Contributing to Karto / 开发与贡献指南

感谢你关注 **Karto**！本文档说明如何搭建本地开发环境、同步引擎补丁队列、运行全部五项验证门禁，以及项目必须遵守的架构、许可证与合规红线。

> 动手修改前，请先阅读 [docs/05-decision-log.md](docs/05-decision-log.md) 与 [docs/00-master-architecture.md](docs/00-master-architecture.md)。若改动与既有决策冲突，必须先追加新决策条目。

---

## 一、环境要求

- **通用工具**：Git、Python `3.12+`（全仓工具链零第三方 Python 依赖）
- **macOS 启动器（macOS / Android / iOS）**：Apple Silicon Mac、macOS 14+、Xcode / Swift `6.0+`
- **Windows 11 x64 启动器（Windows `.exe` / 免 JDK Android APK）**：Windows 11 x64（按 [D-008](docs/05-decision-log.md) 不支持 Windows on Arm）、Rust (`cargo`) + MSVC Build Tools、Git for Windows（提供 `openssl.exe`）、WebView2 运行时

---

## 二、快速本地构建与运行

### 1. 同步锁版本自研引擎（`wufulin/karto-engine`）

```bash
python3 -B tools/engine.py sync
python3 -B tools/engine.py check
```

### 2. macOS 启动器（SwiftPM 四层结构）

```bash
swift test --package-path frontend
swift run --package-path frontend KartoApp
```

### 3. Windows 11 x64 启动器（Tauri 2 + Rust）

```powershell
# 一键运行仓库门禁、宿主探针、Rust 核心测试并构建 karto-win.exe
powershell -ExecutionPolicy Bypass -File tools\windows_verify.ps1

# 或单独运行跨平台 Rust 核心层单元测试（Linux / macOS / Windows 均可运行）
cargo test --manifest-path windows/Cargo.toml -p karto-core -p karto-core-cli
```

### 4. 设计 Token 同步

macOS（Swift）与 Windows（Rust / CSS）共用 [design/tokens.json](design/tokens.json)。修改 Token 后必须重新生成并校验零漂移：

```bash
python3 -B tools/gen_tokens.py
python3 -B tools/gen_tokens.py --check
```

---

## 三、提交前必过：五项验证门禁

任何 PR 或发布前，以下命令必须**全部通过**（与 [.github/workflows/ci.yml](.github/workflows/ci.yml) 和 [.github/workflows/release.yml](.github/workflows/release.yml) 保持一致）：

```bash
# 1. 仓库卫生、品牌/数据隔离、Swift/Rust 行数、Token 零漂移、文档断链与 Python 语法
python3 -B tools/ci_check.py

# 2. 锁定 karto-engine 提交与可选热修队列干净应用校验
python3 -B tools/engine.py check

# 3. 工具链与打包单元测试（16 KB 对齐、包名派生、免 JDK APK、iOS 共享壳、跨端存档金样）
python3 -B -m unittest discover -s tools/tests -v

# 4. macOS SwiftPM 四层单元测试（在 macOS 上运行）
swift test --package-path frontend

# 5. Windows 跨平台 Rust 核心层与 CLI 单元测试
cargo test --manifest-path windows/Cargo.toml -p karto-core -p karto-core-cli
```

---

## 四、工程红线与合规边界

### 1. 纯开源非商业与合规底线（D-014）

- **严禁提交**游戏文件（`.nsp` / `.nsz` / `.xci` / `.romfs` 等）、派生二进制（`.apk` / `.ipa` / `.exe`）、密钥（`prod.keys` / `title.keys`）、存档或签名私钥（`.p12` / `.keystore` / `.jks`）。
- **严禁在文档、代码、Issue 或 PR 中**提供、链接或指导如何获取游戏文件、主机固件、密钥或密钥提取工具。
- **对外口径**：不在 `README.md`、`README.en.md` 或对外展示中使用第一方商业游戏名、截图或帧率作为卖点；单作特调仅保留在技术文档中如实记录，不对外宣传。

### 2. 许可证边界（D-012）

- 本仓库全部自研源码统一使用 **MIT** 许可；**禁止引入 GPL、AGPL、无许可证仓库代码，以及 S2Arm 衍生代码或 Apache-2.0 源码文件**（`tools/ci_check.py` 与测试会自动拦截）。
- 新引入任何兼容的第三方开源组件，必须同步更新 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) 与 [NOTICE](NOTICE)。

### 3. 引擎与上游协作（D-016）

- 四端通用引擎维护在独立 MIT 仓库 [`wufulin/karto-engine`](https://github.com/wufulin/karto-engine)，本仓通过 `.upstream-ref` 锁定提交（`patches/` 仅作临时热修槽）。通用修复仍优先回馈上游 `droidplay-core` / `nxnative`，不在本仓库重复造轮子。

### 4. 代码架构与数据隔离

- **品牌与路径真源**：所有包名、Bundle ID、数据根目录统一从 `frontend/Sources/KartoCore/BrandConfig.swift`、`windows/crates/karto-core/src/brand.rs` 和 `tools/brand_config.py` 读取（反向域名 `app.karto`），严禁触碰其他项目的数据目录或旧品牌标识。
- **SwiftPM 四层单向依赖**：`KartoCore`（仅 Foundation）→ `KartoModel`（`@MainActor`，不 import SwiftUI/AppKit）→ `KartoLauncher` → `KartoApp`，禁止反向依赖。
- **单文件行数上限**：`frontend/Sources` 下单个 `.swift` 文件与 `windows/` 下单个 `.rs` 文件均不得超过 **800 行**。

---

## 五、版本规范与自动化发布流水线（`.github/workflows/release.yml`）

按决策 [D-017](docs/05-decision-log.md)，合并 PR 到 `main` 后会自动根据 Conventional Commits 规则计算语义化版本号（`vMAJOR.MINOR.PATCH`），通过全部五项门禁与双端打包后自动打 tag、正式发布 GitHub Release 并刷新官网下载链接：

### 1. 版本号自动递增规则（[tools/release_version.py](tools/release_version.py)）

| 提交类型 / 标记 | 版本号变更 | 示例（基于 `v0.8.0`） |
|---|---|---|
| `fix:`、`perf:`、`revert:`、GitHub `Revert "..."` | **小版本号 PATCH +1** | `v0.8.0` → `v0.8.1` |
| `feat:` | **中间版本号 MINOR +1**（PATCH 归零） | `v0.8.0` → `v0.9.0` |
| 任意类型带 `!:`（如 `feat!:`）或正文含 `BREAKING CHANGE:` | **大版本号 MAJOR +1**（`0.x` 亦直接进 `1.0.0`） | `v0.8.0` → `v1.0.0` |
| 纯 `docs:`、`chore:`、`ci:`、`build:`、`test:`、`style:`、`refactor:` | **不触发发版**（`plan-release` 直接跳过构建） | 保持 `v0.8.0` |

- **多提交取最高级**：同一批待发提交中同时含 `fix:` 和 `feat:` 时按 `MINOR` 升级；任意提交含 `!:` 或 `BREAKING CHANGE:` 时按 `MAJOR` 升级。
- **暂缓发版逃生口**：若希望将多个 PR 合并成一个版本再发，可在中间 PR 的顶端提交说明中加入 `[skip release]`；这些提交会保留至下一次可发布合入时一并打包。
- **版本号真源**：Git tag 是发布版本号唯一真源，构建时自动写入 macOS `Info.plist` 与 Windows Tauri 覆盖配置。
- **本地预览下一版本**：
  ```bash
  python3 -B tools/release_version.py plan --format text
  ```

### 2. 发布流水线执行阶段

1. **版本规划（`plan-release`）**：扫描自上一个可达稳定标签 `vX.Y.Z` 到 `HEAD` 的提交；无须发版时直接结束。
2. **强制先跑完全部五项门禁**，任一失败立即中止构建，不产生残缺标签。
3. **构建桌面端安装包**（仅启动器本体，不含引擎或游戏派生内容）：
   - macOS (`macos-15`)：生成 `Karto-<version>-macos-arm64*.dmg`。在浮空岛背景上，将左侧 `Karto.app` 拖到右侧的 `Applications` 替身即可安装。三份许可文件随应用保存在 `Karto.app/Contents/Resources/LICENSES/`。在 macOS 执行 `python3 -B -m unittest discover -s tools/tests -p test_package_macos_app.py -v` 可验证压缩映像的布局和背景引用，无需打开 Finder。
   - Windows (`windows-latest`)：使用 Tauri 2 构建 NSIS 安装包（`Karto-<version>-windows-x64-setup.exe`）与 WiX 安装包（`Karto-<version>-windows-x64.msi`），随包内置许可证声明。
4. **代码签名与公证**：
   - **macOS 签名与公证**（本地与 CI 共用 `tools/package_macos_app.py`，按 [D-020](docs/05-decision-log.md) 在 Settings → Environments 创建 `macos-signing`，部署规则只允许分支 `main`，以下凭据使用环境 Secrets）：
     - `MACOS_CERT_P12_BASE64`：含私钥的 Developer ID Application `.p12` 的 Base64 编码
     - `MACOS_CERT_PASSWORD`：`.p12` 非空导入密码
     - `MACOS_SIGN_IDENTITY`（可选，默认自动匹配导入的 Developer ID Application）：签名身份（如 `Developer ID Application: Name (TEAMID)`）
     - 公证凭据（二选一）：
       - **推荐（App Store Connect API Key）**：`APPLE_API_KEY_P8_BASE64`、`APPLE_API_KEY_ID`、`APPLE_API_ISSUER_ID`
       - **或 Apple ID**：`APPLE_ID`、`APPLE_TEAM_ID`、`APPLE_APP_PASSWORD`
     - 若运行器缺少 G2 中间证书，将 [Apple Developer ID - G2](https://www.apple.com/certificateauthority/) 的 DER 文件以 Base64 存入环境变量 `MACOS_DEVELOPER_ID_G2_BASE64`。导入前核对 SHA-256，证书轮换时同步核验并更新工作流中的摘要。
     - 在 `main` 运行 `gh workflow run release.yml --ref main -f verify_macos=true`。此模式忽略其他版本输入，跑五项门禁，仅上传 `karto-macos-release`。下载后用 `python3 -B tools/package_macos_app.py verify --dmg <路径> --require-notarized` 复核。演练不创建标签、草稿或正式 Release，不刷新官网。
     - [GU3 双版本签名演练](docs/09-client-online-update-spec.md#61-u3-隔离验证与回退)使用 `gh workflow run release.yml --ref main -f verify_macos=true -f verify_gu3=true`。只保存三天的 `karto-macos-gu3` 测试材料，禁止在日常系统安装。单选 `verify_gu3` 会在规划阶段失败。
     - 正式仓库缺少签名或公证凭据、验签失败时停止发布。恢复上次可用的整套凭据后先演练，再从 `main` 重试发布。撤销签名权限时移除环境 Secrets，保留分支限制。无凭据的派生仓库仍可构建 `-unsigned` 包。
   - **本机 macOS 签名与公证**：
     ```bash
     # 1. 检查本机 Developer ID Application 证书与公证凭据状态
     python3 -B tools/package_macos_app.py doctor

     # 2. 一次性保存 notarytool 钥匙串配置（推荐 App Store Connect API Key）
     xcrun notarytool store-credentials karto-notary \
       --key ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8 \
       --key-id <KEY_ID> \
       --issuer <ISSUER_UUID>

     # 3. 本地构建、Developer ID 签名、Apple 公证、Staple 装订并过 Gatekeeper 校验
     python3 -B tools/package_macos_app.py build \
       --version v0.8.0 \
       --notary-profile karto-notary \
       --require-notarize
     ```
   - **Windows 11 x64 安装包**（[D-021](docs/05-decision-log.md)）：
     - 无需配置签名服务。CI 与本机共用 [打包工具](tools/package_windows_app.py)，产物为 `Karto-<version>-windows-x64-setup.exe` 和 `Karto-<version>-windows-x64.msi`。签名状态另存于 `dist/meta/windows.json`。
     - 在 Windows x64 上运行 `powershell -File tools\package_windows_release.ps1 -Version 0.9.0`。本机可显式指定 `-Thumbprint`、`-PfxPath` 或 `-SignCommand`。共享主机优先用证书存储区，勿在自定义命令中写入密码。
     - 如需启用 CI 签名，须同时配置 `WINDOWS_CERT_PFX_BASE64` 和 `WINDOWS_CERT_PASSWORD`。仅配置一项或验签失败会中止构建。停用时同时移除两项，文件名不变。
5. **打标、SBOM、正式发布与刷新官网**：
   - 自动扫描构建产物，拦截任何违禁资产并确认许可证文件随包附带；
   - [核对安装包](tools/stage_release_installers.py)与构建元数据。稳定版保留带版本号的三个文件，另以 `Karto-macos-arm64.dmg` 和 `Karto-windows-x64-setup.exe` 发布相同的 DMG 与 EXE，供各语言 README 直接下载。预发布版只保留带版本号的文件；
   - 运行 `tools/generate_release_sbom.py` 生成 SPDX 2.3 JSON SBOM，再生成 `SHA256SUMS.txt`。两份清单均覆盖固定名称的副本；
   - 推送 annotated tag `vX.Y.Z`、渲染 Release Notes（若 `CHANGELOG.md` 已有对应版本段落则直接采用，否则按 Conventional Commits 自动生成分类变更清单）并正式发布为 GitHub Release；
   - 稳定版发布后自动触发 `.github/workflows/pages.yml` 更新官网下载链接。
6. **手动覆盖方式**：正式仓库的签名环境不接受直接推送的标签。请在 GitHub Actions 选择 `main` 手动运行 `Karto Release` 并指定 `bump`（`auto` / `patch` / `minor` / `major`）、自定义 `tag` 或 `draft: true`（仅草稿演练，不刷新官网）。
