# 09 · Karto 桌面客户端在线更新

> 2027-01-01 · [D-019](05-decision-log.md) 的 [U0、U1](03-implementation-plan.md) 已接入代码，生产签名根和频道未启用，GU0、GU1 待验收。[U2](architecture.md) 已接入，Windows 原地安装未放行，GU2 待验收。U3 已接入隔离演练，GU3 待验。U4 已接入隔离验证，生产关闭，GU4 待验。

**发布安装包与向客户端推送更新分开进行。** 官网跟随正式 Release。已安装的 Karto 只展示对应平台、安装方式和频道已放行的版本。用户确认后，整个安装过程只使用那一份文件。

## 1. 首次升级与范围

按 [D-023](05-decision-log.md)，以**首个正式发布版本**为在线更新验收基线。从官网或 Releases 全新安装基线版本，再验证向后续版本的更新。记录两版的版本号、构建号和安装包摘要。若基线客户端尚未启用更新检查，单独记录手动安装结果，客户端检查与验签下载仍待验收。

无需先安装或迁移基线之前的版本。历史目录迁移及其中断恢复不再是发布门槛，安装器仍须保护已有数据并在遇到目录冲突时安全处理。

| 当前安装方式 | 首期体验 | 开放原地升级的条件 |
|---|---|---|
| macOS 14+，Apple Silicon | 在应用内校验 DMG，交给用户拖入「应用程序」 | 当前应用已内置 Sparkle 及可信公钥，来源和目标均正式签名、公证且通过 GU3 |
| Windows 11 x64，NSIS | 程序与数据分目录安装，支持检查与校验下载 | 安装身份、目录和签名满足 GU0、GU2 |
| Windows 11 x64，MSI | 引导下载同类型安装包 | 完成 WiX 升级、提权、取消及恢复的独立验收 |
| 开发构建、无法识别安装方式或运行于只读卷 | 只展示版本信息和官方入口 | 不覆盖开发目录，不猜测安装器类型。Windows on Arm 按 D-008 禁用安装 |

首期仅启用 `stable`。预览频道、自定义镜像和差分包留待后续评估。引擎和兼容目录在 U4 独立交付。启动器更新不重打包、不替换已经导出的游戏或 iOS 共享壳，不移动用户的源文件、游戏库、存档、密钥或备份。首次 Android 出包仍遵守 D-004。

## 2. 从发版到推送

沿用 [D-017](05-decision-log.md) 的 [版本规划](../tools/release_version.py)、[自动发版](../.github/workflows/release.yml) 和 [官网部署](../.github/workflows/pages.yml)。`draft: true` 用于演练。官网构建时可通过 GitHub 的 [latest](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases) 查找正式版，客户端只用固定版本 URL 下载。

```mermaid
flowchart TD
    Plan["D-017 规划版本，运行五项门禁"] --> Build["构建并完成系统签名或标明未签名"]
    Build --> Files["对最终文件生成更新签名、版本清单及校验材料"]
    Files --> Release["GitHub Releases 按版本保存产物"]
    Release --> Site["正式版刷新官网链接"]
    Release --> Check["核验线上文件并按安装方式演练升级"]
    Check -->|通过并放行| Feed["发布签名频道索引"]
    Check -->|未通过| Hold["原频道保持不变"]
    Feed --> Choose["客户端验签、筛选并展示唯一目标"]
    Choose -->|用户确认| Apply["复核频道与目标，交给对应安装流程"]
    Stop["暂停、撤回或发布公告"] --> Feed
```

### 2.1 每个版本只生成一套可追溯的文件

1. 版本规划绑定源提交、标签、完整版本和构建号。复用现有更新说明生成逻辑，优先用 CHANGELOG 的版本段，缺失时按提交生成。双语摘要缺少某种语言时显示现有原文。
2. 先签嵌套组件，再签应用，最后封装并完成安装包系统签名。macOS 完成公证、装订票据和验证。Windows 接收最终 EXE、MSI，按 [D-021](05-decision-log.md) 记录实际文件名和独立验证的系统签名状态。历史版本沿用当时的下载地址。
3. **文件内容固定后**，对 Windows 产物生成绑定完整版本的 Tauri 签名，对 DMG 生成手动下载用的 Ed25519 签名。启用 Sparkle 时，为同一 DMG 额外生成 Sparkle EdDSA 签名和单版本签名 appcast。此后任何重签、重封装或装订都会使之前的更新证据失效，必须重新生成并复验。
4. 从每个最终文件计算字节数和 SHA-256，生成 `update-manifest.json` 与独立的 `.sig`。再生成 SPDX 和 `SHA256SUMS.txt`。显式收集安装包、清单、签名和 appcast，补齐[现有 SBOM 文件筛选](../tools/generate_release_sbom.py)缺少的类型。校验和覆盖 SBOM 与公开附件，不包含自身。清单不反向引用汇总文件。
5. 发布后从版本 URL 回读实际文件，独立验证版本、摘要、签名和系统签名状态。已生成清单的标签禁止用现有的 `--clobber` 覆盖附件。重跑须比对已发布内容，字节发生变化时使用新版本。任何必需更新签名缺失都不得进入频道。

### 2.2 放行、暂停与撤回

- **放行**由维护者在受保护的推送任务中选择已发布标签、平台和安装器。任务校验源提交、发布文件和对应升级演练记录。草稿、预发布、尚未验收的安装器不能进入稳定频道。可先开放 NSIS，同时让 macOS 继续提供已验证的旧目标。
- **发布索引**时串行化频道写入，基于最新修订号只改选中的目标，签名后一次发布完整快照。索引存放在持久、版本化的发布记录中。[Pages 构建脚本](../tools/build_site.py) 携带最后一次批准的签名索引。放行前还须核对修订号。官网重建、重跑旧任务或发布新版都不能自行改变推送目标。部署失败保留上一有效快照并告警。
- **暂停**将对应目标置为 `paused`，阻止新下载及尚未交给安装器的操作。**撤回**还要把文件摘要加入签名撤回列表 `revokedSha256`，删除命中的待装缓存。两种操作都递增修订号。恢复推送必须发布更高修订号的有效快照。已交给安装器的事务等待结果，已安装的版本通过后续修复版升级，不强制降级。
- **定向公告**随频道签名，含 `id`、平台、受影响版本范围、有效期和本地化纯文本。适用于更新器故障和手动修复提示。公告无法执行命令，也不负责阻断安装。已关闭自动检查或离线的客户端在下次成功检查时才看到变更。

## 3. 协议与版本规则

### 3.1 区分版本、构建和推送顺序

| 字段 | 唯一来源 | 比较规则 |
|---|---|---|
| `releaseVersion` | [release_version.py](../tools/release_version.py) 从标签得到的完整 SemVer，不带前缀 `v` | 遵循 [SemVer](https://semver.org/lang/zh-CN/)，只接受高于当前版本的候选。构建元数据不影响优先级 |
| `buildNumber` | 发布任务串行分配并持久记录的正整数 | 每次新构建严格递增，重发相同字节沿用原值。客户端同时要求目标构建号更高，拒绝同版本换包 |
| `channel` | 用户选择与签名索引中的频道 | 默认 `stable`，排除全部预发布。将来显式选择 `beta` 后，允许更高预发布及同一数字版本的正式版或更高正式版 |
| `revision` | 每个频道独立递增的签名索引修订号 | 发布、暂停、撤回、续期均递增。不得用它判断产品版本 |

旧版打包会把 `0.9.0-beta.1`、`0.9.0-beta.2`、`0.9.0-rc.1` 与 `0.9.0` 的数字部分归为 `0.9.0`。[macOS 打包](../tools/package_macos_app.py)和 [Windows 打包](../tools/package_windows_app.py) 现保留完整版本，共用这四个版本的顺序测试，另测 `beta.2 < beta.10`。切回稳定频道后等待更高正式版。

- macOS 将完整版本写入 `KartoReleaseVersion`，数字版写入 `CFBundleShortVersionString`。按十进制从右向左各取两位作为末两段，将构建号映射到 [CFBundleVersion](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleversion) 与 [sparkle:version](https://sparkle-project.org/documentation/publishing/) 的同一数值，例如 `10001 → 1.0.1`。从高于历史内部版本的有效编号开始，超限时终止构建。
- Windows 保留完整 SemVer 作为 Tauri `package_info().version`、更新签名及清单版本，构建号单独随包写入。[MSI ProductVersion](https://learn.microsoft.com/en-us/windows/win32/msi/productversion) 只比较前三段数字，首期仅分发稳定版 MSI。验证同一 UpgradeCode 下的严格递增映射之前，不开放 MSI 预览和自动升级。

### 3.2 频道索引决定能否推送

客户端读取拟建的 `https://wufulin.github.io/Karto/updates/v1/stable.json`。文件封装为 `{keyId, payload, signature}`，后两项分别为原始 UTF-8 JSON 字节及对应 Ed25519 签名的 Base64。只在内置频道公钥中查找 `keyId`，验签后才解析载荷，不重新序列化。下面两段是协议示例，数字、版本和占位符仅说明格式，不能作为发布数据。

```json
{
  "schemaVersion": 1,
  "channel": "stable",
  "revision": 42,
  "issuedAt": "2027-01-01T00:00:00Z",
  "expiresAt": "2027-01-08T00:00:00Z",
  "targets": {
    "windows-x64-nsis": {
      "state": "active",
      "manifestUrl": "https://github.com/wufulin/Karto/releases/download/v0.9.0/update-manifest.json",
      "manifestSha256": "<清单原始字节的 SHA-256>"
    },
    "macos-arm64-dmg": { "state": "paused" }
  },
  "revokedSha256": [],
  "notices": []
}
```

- 按频道保存已验证的最高修订号及载荷摘要。同号同内容允许重试，同号不同内容、旧修订、已过期、时间异常、未知协议或签名失败均停止本次更新。不以旧缓存或 `latest` 替代。索引到期前由推送任务续签原决定，续签失败只影响更新能力。缓存与 ETag 仅省流量，不能延长有效期。
- 每个平台和安装器单独查找目标。缺失或暂停时不提供安装。按索引提供的 URL 获取清单和同路径追加 `.sig` 的签名文件（含 `keyId` 与对清单原始字节的 Base64 编码签名），核对原始文件摘要及清单签名。只读取同名产物，禁止 NSIS 与 MSI 互换。撤回列表优先于任何可用目标。
- 频道与版本清单的分工参考 [TUF 元数据版本、有效期与快照绑定](https://theupdateframework.github.io/specification/latest/)。交给安装器前必须在线重新验证索引。撤回在客户端收到新修订后生效，受 CDN 缓存和索引有效期限制。已交给用户的手动下载文件无法远程收回。

### 3.3 版本清单固定安装文件

```json
{
  "schemaVersion": 1,
  "releaseVersion": "0.9.0",
  "buildNumber": 10001,
  "sourceCommit": "<完整 Git SHA>",
  "notes": { "zh-Hans": ["改善出包进度显示"], "en": ["Improved build progress display"] },
  "artifacts": {
    "windows-x64-nsis": {
      "platform": "windows-x64",
      "installerType": "nsis",
      "minOs": "10.0.22000",
      "url": "https://github.com/wufulin/Karto/releases/download/v0.9.0/Karto-0.9.0-windows-x64-setup.exe",
      "size": 12345678,
      "sha256": "<该 EXE 的 SHA-256>",
      "systemSignature": "unsigned",
      "signature": { "kind": "tauri", "keyId": "win-1", "value": "<绑定 0.9.0 的签名>" }
    }
  }
}
```

同一清单内所有文件共享版本、构建号和源提交。每个文件拥有独立的 URL、字节数、摘要、系统签名状态和更新签名。DMG 的 `signature` 始终保留手动下载签名，支持原地更新时另附 `sparkle` 对象，包含固定版本的 `appcastUrl`、`appcastSha256`、`keyId` 和 `edSignature`，确保 U1 客户端仍能完成过渡。若增加 ZIP，须新增独立条目。系统签名和公证状态取自实际验证结果，不能从文件名猜测。

**用户确认的是固定的安装目标。** 原生层保存频道、清单摘要、版本、构建号、平台、安装器、URL、长度、摘要和签名。下载前与交给安装器前重新确认该频道仍指向原目标。仅公告或续期变化可继续。目标变化、切换频道、撤回或签名异常时取消原确认。网络失败保留已验证的暂存文件，恢复后重新验证。

例如用户确认 A 后发布 B，若频道仍指向 A 就安装 A。若频道已切到 B，客户端停止安装 A，展示 B 等待确认。安装框架不得重新选择最新版本。

### 3.4 信任与密钥

- 频道、版本清单、手动下载产物、Tauri 与 Sparkle 按角色使用独立签名密钥。系统证书和用户 Android 签名密钥不参与这些角色。构建器通过成熟签名工具生成签名，Python 只编排，不手写密码算法。Swift 用 CryptoKit，Rust 引入经许可证审计的验签库。自研部分遵守 D-012 的 MIT 和净室边界，不复制 S2Arm 或其他受限源码。新增依赖时同步 [第三方清单](../THIRD_PARTY_LICENSES.md) 和 [NOTICE](../NOTICE)。
- 私钥仅供受保护的签名任务使用，按角色隔离权限，保留离线加密恢复副本。PR 校验使用测试密钥。公钥按角色和 `keyId` 内置，CI 核对 Swift、Rust 与 Python 品牌配置的一致性。轮换时先用旧钥签发同时信任新旧钥的过渡版，验证覆盖后切换签名，再淘汰旧钥。平台密钥按各框架的迁移规则单独演练。若信任链中断，暂停相关频道并引导从官方入口手动安装可信恢复版。
- 只允许 HTTPS，按用途限定 Pages 路径、Karto Release 路径和 GitHub 资产下载主机。每次重定向重新校验，限制响应大小、跳转次数和超时。签名失败不展示未验证的文字和链接。将来接入镜像也执行相同条件。

## 4. 客户端共同行为

### 4.1 检查、确认与失败恢复

- 遵守[零遥测约定](../SECURITY.md)。自动检查默认开启，启动后延迟 4 秒异步执行，24 小时内最多尝试一次。只请求静态文件，按本机条件筛选，不上传设备标识、游戏、TitleID、密钥、路径、存档或安装结果。关闭后不后台联网。断网不影响已有的本地功能。
- macOS「Karto → 检查更新…」和 Windows 顶栏「检查更新」按钮可随时手动检查，忽略节流和跳过记录。后台检查无更新或失败时保持安静。启动时按安装失败、定向公告、可用更新、升级亮点的次序最多展示一张非阻断卡片，其余信息留在更新详情中。遵循[现有交互规范](02-ui-ux-design-spec.md)。
- 显示当前和目标版本、更新要点、实际验证的更新签名与系统签名状态。用户可下载、稍后提醒或跳过该频道的这个版本。仅显示实测进度和速度，长度已知才显示百分比。下载和安装都由用户决定，不强制升级，不在关机时静默安装。
- 偏好单独保存在数据根下的 `updates/preferences.json`，字段可缺省，包括 `autoCheck`、`channel`、`skippedVersion` 和 `seenNoticeIDs`。检查时间、已验证的修订号和待安装记录分开原子持久化。旧版缺少文件时沿用默认值，不回写整份通用偏好，不触碰 Android 密钥备份状态。损坏时保留现场并提供修复入口，不能把损坏的修订记录当首次安装。
- 超时可「重试」或「打开官方发布页」。空间不足时展示实测差额并提供「释放空间」。文件校验失败时删除本次下载并提示「重新下载」。系统签名由正式退回未签名、发布者不匹配、系统版本过低时禁止交给安装器，解释原因并提供官方入口。

### 4.2 安装和出包共用一个互斥规则

[Windows 队列](../windows/src-tauri/src/runner.rs) 在创建工作线程之后才写入 `active_pid`，各子进程结束时还会清零。只看 PID 会漏掉启动前和两项任务之间的时间。macOS 在 [ExportSessionStore](../frontend/Sources/KartoModel/ExportSessionStore.swift) 接入相同规则。

| 操作 | 进入条件和释放时机 |
|---|---|
| 出包 | 原生层先原子占用会话再接受入队，覆盖计划、启动、全部子任务和收尾。取消须等子进程退出。创建失败、异常和正常结束都释放 |
| 检查和下载 | 可与出包并行。下载只写独立暂存区，完成后显示「出包完成后可安装」 |
| 安装或切换运行时 | 原子取得同一互斥权，阻止新队列、重复确认及第二实例抢占。再次验证频道、文件和本机条件。忙时让用户稍后重试，不中止作业 |

应用内用单一协调器，跨进程使用系统锁。安装器接手期间保持排他，直至完成或明确取消。Windows 用安装器钩子与进程间互斥量完成交接。先写入待安装记录，再启动安装器。即使旧进程先退出，新实例也须等安装事务确认结束后再允许出包。测试父进程提前退出、接手超时和崩溃恢复，无法保证交接时保留手动路径。用户自行运行的旧版安装包不受新协调器控制，如需迁移，先完成出包并退出旧版。

正式交接前原子写入 `updates/pending-install.json`，记录事务 ID、来源与目标版本、构建号、安装类型、摘要及开始时间。安装器启动失败或用户取消时标明结果并释放占用。下次启动先判断安装事务是否还在进行，再核对当前安装身份、版本、构建号及启动自检。匹配才显示成功并清理记录。仍为旧版或结果不明时保留诊断，提供「查看详情」「重试」「手动修复」，不循环重装。若应用本身已无法启动，用户可从官网重新安装已验证的修复版。没有启动记录的手动下载不推断安装成功。

## 5. Windows 11 x64

### 5.1 U0 安装目录隔离与历史目录保护

[当前配置](../windows/src-tauri/tauri.conf.json) 同时生成 NSIS 和 MSI。[Tauri NSIS 模板](https://github.com/tauri-apps/tauri/blob/tauri-v2.13.0/crates/tauri-bundler/src/bundle/windows/nsis/installer.nsi#L639-L649) 的 `currentUser` 默认位置与 [Karto 数据根](../windows/crates/karto-core/src/paths.rs) 都可能是 `%LOCALAPPDATA%\Karto`。模板还会恢复历史安装位置或采用命令行目录。此处已知风险是程序和数据混放，不能据此认定旧卸载器必然递归删除数据。

1. 锁定 Tauri 打包器版本，基于 [NSIS 模板与钩子](https://v2.tauri.app/reference/config/#nsisconfig) 实现，配置没有 `nsis.installDir` 字段。先识别安装范围、注册表卸载项、运行文件路径和 MSI 产品身份，再决定流程。在旧版卸载、写文件和静默更新之前均须生效。仅在复制前运行的钩子不足以改变更早的卸载分支。
2. 新装及历史默认路径冲突时改用 `%LOCALAPPDATA%\Programs\Karto`。保留无冲突的自定义目录。对注册表、`/D=`、交互选择以及 `KARTO_DATA_DIR` 解析后的真实路径检查相等、父子重叠和目录联接。身份不明、冲突无法消除或多种安装共存时停止自动迁移，提示选择独立目录或修复对应安装。
3. 旧目录与数据重叠时，跳过会先卸载旧程序的路径。记录迁移阶段，先在新目录安装并验证新程序，再切换卸载登记和快捷方式。确认新程序能启动后，只清理有旧安装清单和文件身份佐证的程序文件。保留未知文件、用户数据及其父目录，禁止递归清空。证据不足时保留旧文件。
4. 失败时按迁移记录恢复原入口和登记，重试可从已验证阶段继续。安装器异常退出后再次运行也须能恢复。卸载、重装和重复升级均须原地保留用户数据。

### 5.2 U1 校验下载，U2 只开放已验收的 NSIS

[karto-core](../windows/crates/karto-core/src) 负责选择目标、版本规则和状态转换。[Tauri 原生层](../windows/src-tauri/src) 负责联网、验签、持锁、安装和恢复。[离线界面](../windows/ui) 只收展示数据与进度事件，只能提交检查、确认已有目标 ID、取消等有限请求。禁止前端指定 URL、路径、命令和密钥。保持 CSP 和零外网规则，不授予 [`updater:default`](https://v2.tauri.app/plugin/updater/#default-permission) 或 `process:default` 权限。

- U1 对同类型 EXE 或 MSI 校验长度、摘要及独立更新签名，展示实际 Authenticode 状态，交给用户手动安装。U2 要求正式系统签名与预期发布者相符，且已完成目录隔离。安装类型由原生层结合安装登记和本机包类型确认。MSI 继续使用 U1，直至 WiX 单独验收。
- 固定支持 [`restore_update`](https://docs.rs/tauri-plugin-updater/latest/tauri_plugin_updater/struct.Updater.html#method.restore_update) 的插件和配套 CLI。用 [`tauri signer sign --app-version`](https://v2.tauri.app/reference/cli/#signer-sign) 绑定完整版本。Rust 将已验清单投影为插件所需的单目标元数据，将 `windows-x64-nsis` 映射为显式目标 `windows-x86_64-nsis`。只提供确认过的版本、URL 和签名，拒绝还原失败或返回不同目标。禁止重新请求浮动的 `tauri-latest.json`。
- 插件下载并验签后，Rust 对同一份字节核对长度、SHA-256 和系统签名，再交给 `install`。暂存后重试要重新验证。使用 NSIS 自身的启动结果、互斥状态和下次启动自检判断结果，不依赖 Inno Setup 的 `installer.log`，不强杀占用文件的进程。

## 6. macOS Apple Silicon

沿用 [SwiftPM 四层依赖](../frontend/Package.swift)。`KartoCore` 解析协议、比较版本和验签，`KartoModel` 的 `@MainActor` 状态对象协调交互与出包，`KartoLauncher` 绘制更新卡片，`KartoApp` 负责菜单、Sparkle、关闭窗口和重启。Sparkle 仅由应用层引入，遵守现有文件行数与许可证门禁。

**U1 手动安装。** 下载固定 DMG，先校验文件签名、长度和摘要，展示系统签名与公证结果。通过后可在 Finder 中显示文件，由用户退出应用并拖入「应用程序」。保留系统隔离与安全提示。旧 ad-hoc 版本过渡到首个已签名、公证且内置 Sparkle 的版本也走此路径。

**U3 原地升级。** 锁定经审计且支持下列配置的 Sparkle 2 版本（至少 2.11）和分发包摘要，按[集成指南](https://sparkle-project.org/documentation/) 核对框架嵌入路径、嵌套服务签名、公证与票据。启动器位于可写安装位置且来源与目标的 Developer ID、团队和 Bundle ID 匹配时，才进入以下流程。

1. 关闭框架自动检查、自动下载与系统画像上报，由 Karto 统一调度。按 [Sparkle 配置](https://sparkle-project.org/documentation/customization/) 开启 `SUVerifyUpdateBeforeExtraction`、`SURequireSignedFeed` 和 `SURequireFeedBundleIdentifier`，将 `SUSignedFeedFailureExpirationInterval` 设为 `0`。此策略限制框架内的换钥，Sparkle 换钥通过手动安装可信过渡版完成。
2. 用 [`SPUUpdaterDelegate`](https://sparkle-project.org/documentation/api-reference/Protocols/SPUUpdaterDelegate.html) 指向已确认版本的单条签名 appcast。只允许同一最终 DMG，禁用差分包、安装脚本和其他候选。`shouldProceedWithUpdate` 核对 Bundle ID、构建版本、URL、长度、摘要字段和 EdDSA 签名与清单一致。发布任务证明摘要与签名取自同一文件，Sparkle 在解包前对实物验签。元数据核对不能替代实物验签。
3. 由 `SPUUserDriver` 统一确认和进度，在允许安装前重新核对频道并取得互斥权，关闭可关闭的 Sheet，保存状态，再允许框架退出和重启。用户取消、窗口阻止退出、运行于 DMG 或安装位置不可写时明确说明处理办法。锁定版本若无法证明目标绑定、撤回拦截或安全退出，继续使用 U1，不自行编写替换脚本。

### 6.1 U3 隔离验证与回退

**生产状态。** 按 D-023 以首个正式发布版本为起点。没有可信 Sparkle 公钥、签名目标或可写的正式安装位置时只走 U1。普通构建不会创建 `SPUUpdater`。正式签名演练仅允许在 `main` 通过受保护的 `macos-signing` 作业执行。一次性测试根只写入暂存的应用副本。默认构建、生产公钥、推送索引和历史迁移保护保持不变。

**签名演练。** 在 [Release 工作流](../.github/workflows/release.yml) 手动同时选中 `verify_macos` 和 `verify_gu3`。五项门禁通过后以 `-Xswiftc -DKARTO_GU3` 构建 arm64 客户端。[演练工具](../tools/gu3_rehearsal.py) 对同一次构建生成测试版本 A（0.0.1）和 B（0.0.2），构建号递增。两个 DMG 分别签名、公证、装订并只读回挂，复核版本、测试根、嵌套签名及团队。仅对最终 B 生成双签名、单项 appcast、签名清单和三个递增的频道快照。频道、清单、DMG 和 Sparkle 分别使用临时密钥，不读生产更新私钥。

仅上传保留三天的 `karto-macos-gu3`。核对 `pair.json` 中的提交、两份摘要、构建号、公证编号及公钥。签名作业离线重放 Swift 客户端协议，另一个无签名凭据的 GitHub 托管 Mac 作业在不同临时目录分别启动两版、模拟进程中断并重启，检查合成偏好、存档和导出文件。启动检查不执行应用替换，不能证明框架能接手安装。

**独立实机复验。** 只在一次性 Apple Silicon 系统中进行，确认无现有安装、无日常用户数据、未继承 `KARTO_DATA_DIR`。演练版默认数据目录为 `Karto-GU3`。将产物中仅 `site/` 作为 `https://localhost:18443/` 的只读静态根，限回环访问，使用该测试系统已信任且匹配 localhost 的 TLS 证书，不关闭信任校验。索引有效期 72 小时，过期需重新演练，禁止续用旧版本密钥或混用不同批次。

1. 分别对两份 DMG 执行 `python3 -B tools/package_macos_app.py verify --require-notarized --dmg <文件>`。从只读卷确认不可原地安装，再手动将 `baseline/` 中的 A 装到「应用程序」。写入合成数据并记录摘要，建立独立系统快照。
2. 从「检查更新」确认 B、下载并准备安装。分支复验 Sheet 阻止、取消后退出、断网、异常重定向、同版本文件替换、确认前后进程提前结束。分别将 `withdrawals/paused.json`、`withdrawals/revoked.json` 原子替换到测试站点 `stable.json`，验证不能继续交接，撤回后缓存被删除。每次恢复到更低修订前还原完整测试系统快照。
3. 成功路径由用户确认安装并重启。核对正式位置、B 的版本和构建、团队、启动自检、合成数据摘要和待装记录清理。补测卸载重装与中断恢复。失败时关闭测试源，保留脱敏记录并销毁一次性系统，继续 U1。

**依赖与出包。** [SwiftPM](../frontend/Package.swift) 锁定 [Sparkle 2.11.0 官方分发包](https://github.com/sparkle-project/Sparkle/blob/2.11.0/Package.swift) 及 SHA-256，SBOM 和 NOTICE 随包记录。将框架保留符号链接和执行权限复制到 `Contents/Frameworks`，运行路径为 `@executable_path/../Frameworks`。Developer ID 签名由内到外覆盖 Autoupdate、Updater、两个 XPC 服务、框架和应用，启用 Hardened Runtime 和时间戳。对最终 DMG 公证、装订、验证票据并只读挂载，核对同一团队、应用标识和两层 Gatekeeper 结果。重新签名或装订必须重做后续签名及回读。

**独立签名。** 在已有四组测试根之外，`sparkle` 只允许一个独立的 Ed25519 公钥。打包时将它写入 `SUPublicEDKey`。清单工具从独立签名环境读取 `SPARKLE_KEY_ID` 与 `SPARKLE_KEY_B64`（Base64 编码的 PEM），用 OpenSSL 签同一最终 DMG 及固定版本的单项 `appcast.xml`。手动签名仍保留。频道工具复验 DMG 签名与 appcast 摘要。当前发布工作流没有接入该密钥。运行 `swift build --package-path frontend` 后，用 `python3 -B -m unittest discover -s tools/tests -p test_sparkle.py -v` 通过官方 `sign_update` 回验临时样本。

**交接与恢复。** U1 验证后用户可显式准备安装。演练时 Sparkle 另行获取同一 DMG，禁止后台检查、自动下载、画像、安装包更新和解包前换钥。仅接受签名验证成功的单项 feed，校验 enclosure 的 `kartoBundleID`、`kartoSHA256`、签名、URL 与长度。用户确认重启时再验缓存、签名源、appcast 和频道。可关闭的只读面板先关闭，编辑、签名、存档操作或其他 Sheet 未结束时停止交接。准备就绪后取消使用 [SPUUserDriver 的 skip](https://sparkle-project.org/documentation/api-reference/Protocols/SPUUserDriver.html)，避免 dismiss 保留退出安装。

出包、安装和运行时切换共用 `OperationCoordinator(paths: paths).acquire(.runtimeSwitch)` 所在的系统锁。调用方在复核和切换前取得租约，完成或回退后用 `defer { lease.release() }` 释放。宿主退出后，仍有待安装记录时拒绝新会话。正常取消归档诊断。再次启动须通过应用身份、版本、构建号、路径和游戏库检查，匹配才清理待安装记录。旧版、未知结果和损坏记录保留现场，先重试检查，再从官方入口手动修复，不因超时或崩溃自动重装或解锁。

**仍待 GU3。** 在独立测试源和正式签名 A、B 上复验新装、手动过渡、卸载重装、数据保留、撤回、进程提前退出、安装器接手、退出取消与重启。须实测框架自身下载的重定向和中断行为，尤其是准备就绪后宿主意外退出时是否仍会安装。无法证明安全交接时继续 U1。恢复推送前重新审核签名根和目标，故障时暂停或撤回并手动安装已验证修复版。

## 7. U4 独立交付引擎、构建资源和兼容目录

[引擎导出工具](../tools/engine.py) 的 `tree --out DIR --zip FILE` 可生成不含 Git 的引擎树。它含脚本及原生工具，例如 `dm/tools/nx_extract_bin/nx_extract`，但不含主仓的 `tools/dex_template/classes.dex` 和 `ios-shell/build_shell.sh`。仅下载该归档无法保证安装版能出包。U4 的验收起点是仅安装了 Karto 和对应必需工具链的机器。

### 7.1 一次选择一套兼容的资源

| 对象 | 身份和内容 |
|---|---|
| 引擎 | 使用工具已有的 `engineId = 完整 pin + "-" + stampKey 前 12 位`。保留 `.engine-id`、`.upstream-ref`、`.engine-files`，清单另存完整 `stampKey` 和归档 SHA-256 |
| 构建资源 | 按宿主和目标列出构建脚本、DEX 模板、iOS 共享壳工程及必要的原生工具。核对来源、许可、架构、执行权限和平台签名要求。缺少证据的可执行文件不分发。Xcode、NDK 等外部工具链单独探测和提示 |
| 兼容目录 | [profiles_index.json](../design/profiles_index.json) 与 [verified_games.json](../design/verified_games.json) 作为同一快照发布，记录 `catalogVersion` 和适用的引擎身份。沿用 [GE4 的分级](08-karto-engine-spec.md)，Profile 数量不等于实测可玩数量 |

同一 `c3396c3a2edb…` 提交，无热修时 `stampKey` 前缀为 `bfee052031c3`，带两项 E4 补丁时为 `f309e1e4d0d6`。仅用提交号会把两套引擎识别为同一版本。DEX 模板等主仓资源变化时，即使引擎不变，也要提升 `runtimeVersion`。

单独发布运行时与目录的签名索引，沿用第 3 节的固定目标、有效期、修订号和撤回规则，使用独立签名角色。无需重发同版本启动器。索引声明 `runtimeVersion`、`minLauncherVersion`、支持的协议版本、宿主与目标、`engineId`、`catalogVersion`、构建缓存格式及每个归档的 URL、长度、摘要和签名。按组件比较版本，只激活完整且兼容的组合。仅目录变化时可复用已验证的引擎和资源。启动器过旧时提示先升级，保留原有可用组合。

### 7.2 解析、切换与回退

1. **区分开发与安装环境。** 仅显式开发模式读取仓库、`engine/.git` 和补丁记录。安装版通过统一的运行时描述取得已验路径，禁止从当前目录猜测仓库或要求运行 Git。改造 macOS 的 [引擎状态](../frontend/Sources/KartoModel/EngineStatusStore.swift)、[工具探测](../frontend/Sources/KartoCore/ToolchainProbe.swift)、[出包](../frontend/Sources/KartoCore/ExportPipelineRunner.swift) 和 [iOS 共享壳](../frontend/Sources/KartoCore/IOSShellInstall.swift)，以及 Windows 的 [引擎检查](../windows/crates/karto-core/src/engine_layout.rs)、[工具探测](../windows/crates/karto-core/src/toolchain.rs) 和 [构建计划](../windows/crates/karto-core/src/windows_engines.rs)。
2. **验证后再切换。** 在 Karto 数据根下按版本暂存，先验签和校验归档，再限制解包路径、链接、文件数及展开体积。核验文件清单、权限、脚本依赖和目录格式，运行最小工具自检。写入独立版本目录，取得第 4 节互斥权后复核频道并原子切换活动指针。每个出包会话固定一份快照，可写工作区与只读资源分离。
3. **同时刷新显示与构建。** 将 Swift 的 [CompatibilityCatalog](../frontend/Sources/KartoCore/CompatibilityCatalog.swift) 与 Rust 的 [内嵌目录和缓存](../windows/crates/karto-core/src/compat.rs) 改为按快照加载和失效。首页、游戏库、详情、出包页和 CLI 使用同一修订。内嵌目录作为首次离线展示基线，不把不匹配的实测标记套到另一引擎。
4. **失败恢复。** 保留上一套验证可用的组合。下载、校验或预检失败不改变活动指针。切换中断或启动健康检查失败时恢复仍兼容且未撤回的上一套，同时刷新目录。首次安装若缺少可用运行时，仅阻止依赖它的出包，给出下载或修复入口。离线时继续使用本地可用组合。
5. **保留用户产物。** 新出包记录启动器版本、`engineId`、运行时及缓存格式。仅在已知确有变化时轻提示「重新出包可使用新版引擎」，不扫描大文件、不自动重打包。`build-seeds` 只在引擎、目标、输入及格式兼容时复用。已有游戏、共享壳和存档保持原样。

### 7.3 运行时实现与恢复

**配置与发布。** [本地候选工具](../tools/runtime_release.py)调用 `tools/engine.py tree`，把有序补丁名和规范化内容摘要写入引擎包。启动器版本由原生宿主提供，协议和缓存格式当前均为 1。每个宿主使用独立的 `updates/v1/runtime-<host>.json`。签名载荷包含第 7.1 节的完整目标。三个 ZIP 分别为 `engine`、`resources` 和 `catalog`，只允许固定仓库下按组件版本与 SHA-256 命名的文件。客户端必须同时具备[三个独立公钥组](../frontend/Sources/KartoCore/Resources/runtime-keys.json)，默认均空。生成候选不上传，不更新 Pages，不改变引擎 pin。

| 角色 | 签名字节 | 适用范围 |
|---|---|---|
| `runtimeChannel` | 索引载荷原始字节 | 每宿主独立修订，最长 7 天，含累计撤回摘要 |
| `runtimeArchive` | 引擎或资源 ZIP 原始字节 | macOS arm64 对应 Mac、Android、iOS，Windows x64 对应 Windows、Android |
| `catalogArchive` | 目录 ZIP 原始字节 | 两份目录和 `runtime.json` 绑定的引擎身份、完整补丁摘要与目录版本 |

签名任务通过角色大写名加 `_KEY_ID`、`_KEY_B64` 读取对应标识和密钥，由受保护环境提供。正式放行前分别完成密钥托管、轮换与发布审核。macOS 发布机另须给出 `--audit` JSON，以每个工具在引擎内的路径为键，记录 `sha256`、`source`、`license`、`team`、`notarization`。校验架构、团队签名和 Gatekeeper，证据不足停止。Windows 包排除这三个 macOS 工具，保留 .NET 源码及工程。命令示例仅生成本地候选，输出目录必须尚不存在。

```sh
python3 -B tools/runtime_release.py --host windows-x64 --runtime 1.0.1 --catalog 1.0.0 --launcher 1.0.0 --revision 2 --out candidate
```

**激活与回退。** 在 macOS「运行时」菜单或 Windows 原生桥接的运行时入口确认一个具体目标。完整目标摘要随确认保存，下载前和持有平台排他权后各复核一次。先按长度、摘要和签名校验，再限制解包范围、大小、文件数量、类型和大小写别名。按引擎清单、DEX 与 Java 源摘要、目录和逐平台证据交叉检查，执行宿主预检。相同版本不能换内容。仅目录更新可重用已验归档，DEX 变化要提升运行时版本。引擎身份变化会使目录绑定变化，也须重发目录。

`runtimes/<host>/observed.json` 保存最高已见签名修订，短时写锁只保护该记录，不能授权切换。平台安装协调器保护 `active.json` 的原子替换，保留当前、上一套和历史最高目标。下载或预检失败后重试同一入口。暂停用更高修订的 `--state paused`，撤回用 `--state revoked --revoked <sha256>`，续发须包含所有已撤回摘要。已验证的本地组合可离线使用，已知撤回的文件不能再激活或用于新会话。当前组合失效时尝试上一套，验证后才恢复指针。也可主动回退一次。没有可用版本时保留内嵌目录供浏览，通过「检查或修复」重新取得资源。

**出包与缓存。** 整个队列只解出一份独立可写副本，结束后删除。执行期间其他实例不能切换或安装。运行时、完整引擎身份、缓存格式、平台、游戏与输入文件的路径、长度和修改时间共同决定种子位置。无法确认输入或种子结构时重新构建。Windows x64 在数据根的 `x64-runtime` 下按完整补丁摘要、运行时版本和缓存格式保留图形缓存。下次出包时只清理记录旧工作区路径的 CMake 构建目录。不读取游戏大文件做更新比较。仅有旧版出包记录且引擎确有变化时提示。Windows `karto-core-cli runtime`、`compat`、`compat-summary`、`probe`、`plan-export` 使用相同解析器。仅显式的 `KARTO_REPO_ROOT` 绝对路径或 CLI 仓库参数进入开发模式。

复现命令和验收边界见 [GU4 验证记录](reviews/u4-runtime.md)。

## 8. 实施顺序与验收

下表列出每个阶段开放给用户前必须取得的证据。U0～U3 已接入，仍待验收。数据保护测试使用合成数据，协议测试使用隔离测试密钥。正式发布文件须另验生产签名和公证状态。留存源提交、发布标签、文件摘要、升级前后版本、环境与失败恢复记录，避免在报告中收集用户文件或密钥。

| 阶段 | 验收条件 |
|---|---|
| **U0 / GU0** 发布基线与目录隔离 | D-017 正式发布和草稿演练均不自动推送。核对最终签名字节、SBOM、校验和、密钥轮换及重试。双端通过预发布顺序、构建号边界和同版本换包测试。在 Windows 11 x64 上用真实安装器全新安装基线版本，写入合成数据后卸载、重装并启动。覆盖默认路径、自选目录、目录联接、MSI 共存与安装过程中断电后的恢复。卸载后和重装后分别核对游戏库、存档、密钥、配置及未知文件 |
| **U1 / GU1** 双端稳定版 | 双端使用基线客户端从隔离测试源检查后续版本，确认目标、验签下载并手动安装。重启后核对版本、构建号和用户数据，再次检查时不应重复推荐已安装的版本。覆盖过期、重放、篡改、签名降级、密钥轮换、断网、取消、空间不足、跳过、公告、关闭后台请求和偏好兼容。模拟官网重部署、确认 A 后发布 B、改推 B、暂停和撤回，逐一核对实际交付文件 |
| **U2 / GU2** Windows NSIS | Win11 x64 实机完成已签名 NSIS 的 A → B → 再启动核验。验证入队与安装同时发生、子任务间隙、第二实例、交接中断、文件占用、取消和旧版再次启动。确认离线 UI 不能自行安装，未知类型、MSI、Windows on Arm 均不进入 NSIS 自动流程 |
| **U3 / GU3** macOS Sparkle | Apple Silicon 实机先手动过渡，再从正式安装的 A 原地升到 B。验证签名、公证、票据、错误 appcast、同版本不同文件、撤回、只读卷、Sheet 未关闭、退出取消及重启。验证失败时仅保留手动路径 |
| **U4 / GU4** 托管运行时 | 在无源码仓库、无 Git 依赖的安装环境中，Mac 验证 macOS、Android 和 iOS 共享壳，Win11 验证 x64 和 Android 出包。覆盖同 pin 不同补丁、仅变更 DEX、目录单独更新、失效缓存、版本不兼容、损坏归档、切换中断、回退和离线再次出包 |

每阶段执行[工程五项门禁](../AGENTS.md)，分别记录自动化结果和各平台实机结论。升级后复核用户数据与 Android 备份门禁，失败只暂停受影响的目标。MSI 原地升级、预览频道和镜像分别立项验收。

## 9. U0、U1 实施与恢复手册

### 9.1 构建和放行

- [发布任务](../.github/workflows/release.yml)将工作流运行序号和尝试次数映射为 `10000 + run_number × 100 + run_attempt`。同次最多 99 次尝试，构建号上限 99999999。续传使用同一批文件。旧任务重建不能替换已发布附件，重新构建须使用新版本及新工作流运行。不要重置工作流序号。顶端提交含 `[skip release]` 时暂缓发版，含 `[skip pages]` 时该次主线推送不部署官网。
- [内置公钥表](../frontend/Sources/KartoCore/Resources/update-keys.json)默认四组均为空。此时客户端只提供官方入口，不访问频道。发布流程只生成常规安装包、SBOM 和校验和。首次启用须独立授权，先核验各角色指纹并同步登记四组公钥。channel、manifest、dmg 的值为原始 Ed25519 公钥的 Base64，tauri 为 CLI 生成的公钥文件内容。每组允许按 keyId 并存多个公钥，禁止登记测试根。
- 在受保护的 `update-signing` 环境启用 `KARTO_UPDATE_SIGNING=enabled`，配置 `MANIFEST_KEY_ID`、`DMG_KEY_ID`、`TAURI_KEY_ID` 及对应密文 `MANIFEST_KEY_B64`、`DMG_KEY_B64`（Base64 编码的 PEM）、`TAURI_SIGNING_PRIVATE_KEY`、`TAURI_SIGNING_PRIVATE_KEY_PASSWORD`。使用 OpenSSL 3 和 Tauri CLI 2.13.1。[清单工具](../tools/update_release.py)核对最终元数据和密钥，签名后才生成 SBOM 与校验和。回读附件须逐字节一致。正式发布与草稿均无频道私钥。
- 放行操作与发版隔离。[离线工具](../tools/update_channel.py)读取独立环境的 `CHANNEL_KEY_ID`、`CHANNEL_KEY_B64`，运行 `python3 -B tools/update_channel.py previous.json changes.json candidate.json`。前一份文件须为已签快照，首次使用空对象。变更提供 `baseRevision` 和按安装器划分的 `targets`。启用项提供 `state=active`、`tag`、回读的 `manifest` 路径及同目录文件、`sourceCommit`、`draft`、`prerelease`、`verifiedSha256` 和 `acceptance` 验收记录引用。工具验证清单签名和附件摘要，发布状态与实测记录需由放行人独立核对。输出是有效期七天的候选快照，命令不发布。获批后仅将最新签名快照存为 `updates/v1/stable.json`，由 Pages 原样携带。生产审批、串行写入和续期尚未演练。
- 发现异常时对相应目标签发更高修订的 `paused` 或 `revoked` 决定，撤回时提供 `sha256`。保留其余目标，不回退已核验的修订号。签名根失效时通过官方安装包恢复。

### 9.2 客户端与安装目录

- macOS 从应用内 `Contents/Resources/Karto_KartoCore.bundle` 加载更新公钥，与兼容目录共用资源定位逻辑。在有图形会话的 Mac 上运行 `KARTO_TEST_PACKAGED_LAUNCH=1 python3 -B -m unittest discover -s tools/tests -p test_package_macos_app.py -v`，用临时构建目录打包并将构建产物移出原路径，再启动隔离数据目录的应用并核对主窗口初始化。此项使用临时签名，正式签名和公证仍须另验。
- [NSIS](../windows/src-tauri/installer/karto.nsi) 调用[迁移脚本](../windows/src-tauri/installer/migration.ps1)。新装默认根为 `%LOCALAPPDATA%\Programs\Karto`，遇到误写的 `Programs{{product_name}}` 默认根会在下次默认安装时更正。安装器仅在自己的 Windows PowerShell 子进程使用系统自带模块，避免继承 PowerShell 7 的不兼容模块。关闭旧进程后在独立根的全新子目录复制文件、逐一核对摘要，并用 `--karto-install-check` 探测 WebView2。只有这一步成功才切换当前用户卸载登记和原有 Karto 快捷方式。切换中断时重跑安装器，先按 `KartoMigration` 恢复旧入口。复制中断的子目录保留。
- 升级时把已登记的旧版目录和清单写入 `KartoRetired`，只有新入口成功提交后才清理。切换成功后若旧文件被占用，安装仍返回成功，安装详情提示待清理。再次安装或卸载会先续做清理，仍被占用时停止，保留记录。仅删除独立的旧版 `app-<GUID>` 目录内名称和摘要都匹配的程序文件，目录为空才移除。缺少登记清单的历史残留、未知或改过的文件、链接与用户数据均保留。卸载当前版也按登记清单核对，仅尝试移除已清空的受管版本子目录，保留安装根。多重安装、目录联接、身份不明时需先修复相应安装。MSI 沿用同类型手动安装。
- [Swift](../frontend/Sources/KartoCore/StableUpdate.swift) 和 [Rust](../windows/crates/karto-core/src/update.rs) 限制索引和清单各 1 MiB、单个安装包 256 MiB。客户端只把验签文件显示在 Finder 或资源管理器，不执行文件，不推断安装成功。断网后重试会复核缓存和固定目标。macOS 还核对团队与公证并写入隔离属性。Windows 按本机签名和实际 Authenticode 状态阻断降级或发布者变化。
- [共用测试样本](../tools/tests/update-v1.json)只有临时公钥、签名和模拟内容。运行 Python、Swift、Rust 测试及 `pwsh -NoProfile -File tools/tests/test_update_migration.ps1` 可复现离线检查、目标变化、撤回与模拟登记恢复。Windows 11 全新安装、卸载重装和数据保留，双端从基线版本到后续版本的更新、系统验签及受保护发布演练均须单独留证。离屏渲染和模拟数据不替代这些验收。
