<h1 align="center"><img src="windows/src-tauri/icons/128x128.png" width="46" align="absmiddle" alt=""> Karto</h1>

<p align="center">
  <strong>简体中文</strong> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.en.md">English</a> · <a href="README.ja.md">日本語</a> · <a href="README.es.md">Español</a> · <a href="README.fr.md">Français</a>
</p>

<p align="center">
  <strong>换个屏幕，接着玩。</strong><br>
  把自己的 Switch 1 或 Switch 2 游戏打包成应用，在电脑和手机之间迁移存档。
</p>

<p align="center">
  <a href="https://github.com/wufulin/Karto/releases/latest/download/Karto-macos-arm64.dmg" title="下载最新版 Karto · macOS (.dmg)"><img src="docs/images/download-macos.svg" width="137" alt="下载最新版 Karto · macOS (.dmg)"></a>&nbsp;&nbsp;<a href="https://github.com/wufulin/Karto/releases/latest/download/Karto-windows-x64-setup.exe" title="下载最新版 Karto · Windows (.exe)"><img src="docs/images/download-windows.svg" width="148" alt="下载最新版 Karto · Windows (.exe)"></a><br>
  <sub><a href="#安装与准备">使用指南</a> &nbsp;·&nbsp; <a href="https://github.com/wufulin/Karto/releases">全部版本</a></sub>
</p>

<p align="center">
  <sub>请使用从自己主机合法提取的游戏。游戏包仅限自用，禁止分享。<br>
  Karto 与 Nintendo 及其他主机厂商无关联。</sub>
</p>

<p align="center">
  <a href="docs/screenshots/welcome-zh.jpg"><img src="docs/screenshots/welcome-zh.jpg" width="960" alt="Karto 首次启动，可选择游戏文件或文件夹"></a>
</p>

## 安装与准备

| 电脑要求 | 安装方式 | 可打包到 |
| --- | --- | --- |
| macOS 14+<br>Apple Silicon | 打开 `.dmg`，将 Karto 拖入「应用程序」 | Mac、Android、iPhone、iPad |
| Windows 11 x64<br>[WebView2](https://developer.microsoft.com/en-us/microsoft-edge/webview2/) | 运行 `.exe`，或从[发行页](https://github.com/wufulin/Karto/releases/latest)下载 `.msi` | Windows、Android |

整理游戏库只需启动器。**打包游戏**还需 [Git](https://git-scm.com/downloads/)、[Python 3.12+](https://www.python.org/downloads/)、[同版本源码](https://github.com/wufulin/Karto/releases/latest) 和单独下载的引擎。当前通用引擎生成的 Mac 游戏需 **macOS 26.6+** 才能运行。

<details>
<summary><strong>在 Mac 上准备引擎和工具</strong></summary>

下载并解压 **Source code (zip)**，保留源码目录。退出 Karto，在包含 `tools` 和 `patches` 的目录打开终端。同步引擎需要联网。

逐行执行。第一行下载引擎，看到 `engine: ready` 或 `up to date` 后再启动 Karto。

```bash
python3 -B tools/engine.py sync
open --env "KARTO_REPO_ROOT=$PWD" /Applications/Karto.app
```

- **Mac、iPhone 和 iPad** 需要完整版 [Xcode](https://developer.apple.com/download/all/) 和 Metal Toolchain。建议在 macOS 26.6+ 上安装 Xcode 27.2，并打开一次完成初始化。部分游戏会严格校验这版 Metal 编译器。
- **只打包到 Android** 时可跳过完整版 Xcode。按预检提示安装 Android SDK 中的 NDK、CMake 3.22+ 和 Platform-Tools。
- 预检会检查 Python 依赖、.NET 10 SDK 等组件。缺少时可按提示安装。

以后打包时，在这个目录执行第二行启动 Karto。若提示找不到仓库，请确认当前目录里有 `tools/engine.py`。

</details>

<details>
<summary><strong>在 Windows 上准备引擎和工具</strong></summary>

下载并解压 **Source code (zip)**，保留源码目录。退出 Karto，在包含 `tools` 和 `patches` 的目录打开 PowerShell。同步引擎需要联网。

在 PowerShell 中运行 `python -B tools/engine.py sync`。看到 `engine: ready` 或 `up to date` 后，再按目标平台准备工具。

- **Android** 需要 [Git for Windows](https://git-scm.com/downloads/win) 附带的 OpenSSL、[.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0) 和 [Android SDK](https://developer.android.com/studio/projects/install-ndk) 中的 NDK、CMake 3.22+、Ninja 与 Platform-Tools。
- **Windows** 需要支持 Vulkan 1.3 的显卡和驱动、`vulkaninfo`、llvm-mingw（UCRT x64）、dynarmic、CMake、Ninja 和 `glslc`。通用引擎首次处理原始游戏文件时还会调用 Android 构建工具，无需连接手机。

运行以下命令检查 Python 依赖和构建工具。只打包 Android 时运行第一行即可。Windows 版会列出缺项，需要自行安装。

```powershell
python -B engine/scripts/build_android_from_nsp.py --check
python -B engine/scripts/build_windows_x64_from_nsp.py --check
```

每次打包前，在这个目录运行以下两行启动 Karto。将示例路径换成 Karto 快捷方式「属性 → 目标」中的实际路径。

```powershell
$env:KARTO_REPO_ROOT = (Get-Location).Path
& "$env:LOCALAPPDATA\Karto\karto-win.exe"
```

</details>

## 打包第一款游戏

1. 拖入 NSP、XCI、NSZ、XCZ、NUP 文件或已解包目录。Mac 上核对后点「保存」。保留原文件。
2. Switch 1 游戏按提示导入 `prod.keys`。Switch 2 的 NUP 和已解包目录可跳过。
3. 选中游戏，点「出包…」。在电脑上玩时，只勾选「这台 Mac」或「这台 Windows 11 x64」。
4. 点「开始出包」，按预检提示补齐组件。Windows 上再点「继续出包」。完成后点「开始游戏」。

<p align="center">
  <a href="docs/screenshots/review-zh.jpg"><img src="docs/screenshots/review-zh.jpg" width="32%" alt="核对名称和封面后点「保存」"></a>
  <a href="docs/screenshots/home-zh.jpg"><img src="docs/screenshots/home-zh.jpg" width="32%" alt="在示例游戏库中选择游戏并点击「出包…」"></a>
  <a href="docs/screenshots/export-zh.jpg"><img src="docs/screenshots/export-zh.jpg" width="32%" alt="只选「这台 Mac」后开始出包"></a><br>
  <sub>macOS 示例游戏库 · 内置插画与示例数据，点击图片放大</sub>
</p>

「已实测可玩」表示该平台有真机记录。「Profile 已收录」只表示有配置。

## 手机安装与存档迁移

<details>
<summary><strong>安装到 Android 10+</strong> · Mac 或 Windows</summary>

已有电脑版时，从「… → 出包…」选择目标设备。

手机需支持 ARM64、Vulkan 1.1 和 OpenGL ES 3.0。

1. 勾选「Android 独立 APK」。用 USB 连接手机，开启 USB 调试并在手机上授权这台电脑，选择「安装到手机」。
2. 点「开始出包」。首次打包必须生成或导入签名密钥并确认备份。以后更新同一款游戏要沿用这把密钥。
3. 按手机提示确认安装。暂时不连接手机时，可选「只导出文件」。如果同时生成了 `.romfs`，请和 APK 一起保留。

卸载前，请先在游戏暂停菜单导出存档并备份到电脑。

</details>

<details>
<summary><strong>安装到 iPhone 或 iPad</strong> · iOS 或 iPadOS 26+，需要 Mac</summary>

已有电脑版时，从「… → 出包…」选择目标设备。

设备需运行 iOS 或 iPadOS 26 及以上版本。Mac 需要包含 iOS 26 或更高版本 SDK 的 Xcode、XcodeGen 和 Apple Development 签名证书。

1. 在 Xcode 的 Settings → Accounts 登录 Apple 账户并配置签名。连接设备，信任这台 Mac，开启「设置 → 隐私与安全性 → 开发者模式」。
2. 在 Karto 勾选「iPhone / iPad」，点「安装到 iPhone/iPad」，选择设备和「签名团队」，再点「开始出包」。
3. 安装好后，在设备上打开 Karto 选择游戏。多款游戏共用一个应用。

</details>

<details>
<summary><strong>把存档从 Mac 迁到 Windows</strong> · 使用 .zip 备份</summary>

从 Mac 换到 Windows 电脑时，先保存进度并退出游戏。

1. 在 Mac 选中游戏，打开「… → 存档中心 → 备份到…」，把生成的 `.zip` 复制到 Windows 电脑。
2. 在 Windows 选中同一款游戏，打开「… → 存档中心 → 导入外部 .zip」，核对预览中的游戏和文件，再确认恢复。

<p align="center">
  <a href="docs/screenshots/saves-zh.jpg"><img src="docs/screenshots/saves-zh.jpg" width="540" alt="在「这台 Mac 存档」下点「备份到…」"></a>
</p>

覆盖前，Karto 会自动备份已有存档。需要回退时，在「存档中心」的历史快照里选择恢复前的备份。

</details>

---

<p align="center">
  <sub>Karto 是非商业开源项目，不提供游戏、固件或密钥。<br>
  <a href="https://github.com/wufulin/Karto/issues/new/choose">反馈问题</a> · <a href="SECURITY.md">私下报告安全问题</a> · <a href="CONTRIBUTING.md">参与开发</a> · <a href="LICENSE">MIT</a> · <a href="NOTICE">致谢</a> · <a href="THIRD_PARTY_LICENSES.md">第三方许可</a></sub>
</p>
