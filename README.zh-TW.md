<h1 align="center"><img src="windows/src-tauri/icons/128x128.png" width="46" align="absmiddle" alt=""> Karto</h1>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>繁體中文</strong> · <a href="README.en.md">English</a> · <a href="README.ja.md">日本語</a> · <a href="README.es.md">Español</a> · <a href="README.fr.md">Français</a>
</p>

<p align="center">
  <strong>換個螢幕，接著玩。</strong><br>
  把自己的 Switch 1 或 Switch 2 遊戲打包成應用程式，在電腦與手機之間轉移存檔。
</p>

<p align="center">
  <a href="https://github.com/wufulin/Karto/releases/latest/download/Karto-macos-arm64.dmg" title="下載最新版 Karto · macOS (.dmg)"><img src="docs/images/download-macos.svg" width="137" alt="下載最新版 Karto · macOS (.dmg)"></a>&nbsp;&nbsp;<a href="https://github.com/wufulin/Karto/releases/latest/download/Karto-windows-x64-setup.exe" title="下載最新版 Karto · Windows (.exe)"><img src="docs/images/download-windows.svg" width="148" alt="下載最新版 Karto · Windows (.exe)"></a><br>
  <sub><a href="#安裝與準備">使用指南</a> &nbsp;·&nbsp; <a href="https://github.com/wufulin/Karto/releases">所有版本</a></sub>
</p>

<p align="center">
  <sub>請自備從個人主機合法擷取的遊戲。打包的遊戲僅限自用，請勿分享。<br>
  Karto 與 Nintendo 及其他主機廠商無關。</sub>
</p>

<p align="center">
  <a href="docs/screenshots/welcome-zh.jpg"><img src="docs/screenshots/welcome-zh.jpg" width="960" alt="首次啟動 Karto 時，可選取遊戲檔案或資料夾"></a>
</p>

## 安裝與準備

| 電腦需求 | 安裝方式 | 可打包的平台 |
| --- | --- | --- |
| macOS 14+<br>Apple Silicon | 開啟 `.dmg`，將 Karto 拖到「應用程式」 | Mac、Android、iPhone、iPad |
| Windows 11 x64<br>[WebView2](https://developer.microsoft.com/en-us/microsoft-edge/webview2/) | 執行 `.exe`，或到[發行頁面](https://github.com/wufulin/Karto/releases/latest)下載 `.msi` | Windows、Android |

安裝後即可整理遊戲庫。**第一次打包**還需要 [Git](https://git-scm.com/downloads/)、[Python 3.12+](https://www.python.org/downloads/) 和[相同版本的原始碼](https://github.com/wufulin/Karto/releases/latest)。啟動器未附引擎。用目前的通用引擎打包的 Mac 遊戲需要 **macOS 26.6 以上版本** 才能執行。

<details>
<summary><strong>在 Mac 上準備引擎與工具</strong></summary>

下載並解壓縮 **Source code (zip)**，保留原始碼資料夾。結束 Karto，在包含 `tools` 與 `patches` 的資料夾開啟終端機。同步引擎時需要連上網路。

執行第一行指令下載引擎。看到 `engine: ready` 或 `up to date` 後，再執行第二行啟動 Karto。

```bash
python3 -B tools/engine.py sync
open --env "KARTO_REPO_ROOT=$PWD" /Applications/Karto.app
```

- **打包到 Mac、iPhone 或 iPad** 需要完整版 [Xcode](https://developer.apple.com/download/all/) 與 Metal Toolchain。建議在 macOS 26.6 以上版本安裝 Xcode 27.2，並開啟一次以完成初始設定。部分遊戲需要這個版本的 Metal 編譯器。
- **只打包到 Android** 時可略過完整版 Xcode。依照預先檢查的提示，安裝 Android SDK 中的 NDK、CMake 3.22 以上版本和 Platform-Tools。
- Karto 也會檢查所需的 Python 套件和 .NET 10 SDK。若缺少元件，請依提示安裝。

日後打包時，在同一個資料夾執行第二行指令啟動 Karto。若出現找不到原始碼儲存庫的提示，請確認目前的資料夾中有 `tools/engine.py`。

</details>

<details>
<summary><strong>在 Windows 上準備引擎與工具</strong></summary>

下載並解壓縮 **Source code (zip)**，保留原始碼資料夾。結束 Karto，在包含 `tools` 與 `patches` 的資料夾開啟 PowerShell。同步引擎時需要連上網路。

在 PowerShell 中執行 `python -B tools/engine.py sync`。看到 `engine: ready` 或 `up to date` 後，再依目標平台準備工具。

- **Android** 需要 [Git for Windows](https://git-scm.com/downloads/win) 隨附的 OpenSSL、[.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0)，以及 [Android SDK](https://developer.android.com/studio/projects/install-ndk) 中的 NDK、CMake 3.22 以上版本、Ninja 和 Platform-Tools。
- **Windows** 需要支援 Vulkan 1.3 的顯示卡與驅動程式、`vulkaninfo`、llvm-mingw（UCRT x64）、dynarmic、CMake、Ninja 和 `glslc`。通用引擎第一次處理原始遊戲檔案時也會用到 Android 建置工具，無須連接手機。

執行以下指令，檢查所需的 Python 套件與建置工具。若只打包到 Android，執行第一行即可。請自行安裝檢查結果中列出的缺少項目。

```powershell
python -B engine/scripts/build_android_from_nsp.py --check
python -B engine/scripts/build_windows_x64_from_nsp.py --check
```

每次打包前，請在這個資料夾執行以下兩行指令啟動 Karto。將範例路徑換成 Karto 捷徑「內容 → 目標」中的實際路徑。

```powershell
$env:KARTO_REPO_ROOT = (Get-Location).Path
& "$env:LOCALAPPDATA\Karto\karto-win.exe"
```

</details>

## 打包第一款遊戲

1. 拖入 NSP、XCI、NSZ、XCZ、NUP 檔案或已解包的資料夾。Mac 上確認後按「保存」。請保留原始檔案。
2. Switch 1 遊戲依提示匯入 `prod.keys`。Switch 2 的 NUP 和已解包的資料夾可略過此步驟。
3. 選取遊戲，按「出包…」。在電腦上玩時，只勾選「这台 Mac」或「这台 Windows 11 x64」。
4. 按「开始出包」，依提示安裝缺少的元件。在 Windows 上再按「继续出包」。完成後按「开始游戏」。

<p align="center">
  <a href="docs/screenshots/review-zh.jpg"><img src="docs/screenshots/review-zh.jpg" width="32%" alt="確認名稱與封面後按「保存」"></a>
  <a href="docs/screenshots/home-zh.jpg"><img src="docs/screenshots/home-zh.jpg" width="32%" alt="在範例遊戲庫中選取遊戲並按「出包…」"></a>
  <a href="docs/screenshots/export-zh.jpg"><img src="docs/screenshots/export-zh.jpg" width="32%" alt="只選「这台 Mac」後開始打包"></a><br>
  <sub>macOS 範例遊戲庫 · 使用內建插畫與範例資料，按一下圖片即可放大</sub>
</p>

「已实测可玩」表示該平台有實機測試紀錄。「Profile 已收录」只表示已有設定檔。

## 安裝到手機與轉移存檔

<details>
<summary><strong>安裝到 Android 10 以上版本</strong> · Mac 或 Windows</summary>

已有電腦版時，從「… → 出包…」選擇目標裝置。

手機須支援 ARM64、Vulkan 1.1 和 OpenGL ES 3.0。

1. 勾選「Android 独立 APK」。使用 USB 連接手機，開啟 USB 偵錯，並在手機上授權這台電腦，再回到 Karto 選擇「安装到手机」。
2. 按一下「开始出包」。第一次打包必須產生或匯入簽署金鑰，並確認已完成備份。日後更新同一款遊戲時，請沿用這把金鑰。
3. 在手機上確認安裝。暫時不連接手機時，可選擇「只导出文件」。如果同時產生了 `.romfs` 檔案，請與 APK 一起保留。

解除安裝前，請先從遊戲的暫停選單匯出存檔，並備份到電腦。

</details>

<details>
<summary><strong>安裝到 iPhone 或 iPad</strong> · iOS 或 iPadOS 26 以上版本，需使用 Mac</summary>

已有電腦版時，從「… → 出包…」選擇目標裝置。

裝置須使用 iOS 或 iPadOS 26 以上版本。Mac 需要安裝包含 iOS 26 或更新版本 SDK 的 Xcode、XcodeGen，並備妥 Apple Development 簽署憑證。

1. 在 **Xcode → Settings → Accounts** 登入 Apple 帳號並設定簽署。連接裝置，選擇信任這台 Mac，再到裝置的「設定 → 隱私權與安全性 → 開發者模式」開啟開發者模式。
2. 在 Karto 勾選「iPhone / iPad」，按一下「安装到 iPhone/iPad」，選擇裝置和「签名团队」，再按一下「开始出包」。
3. 安裝完成後，在裝置上開啟 Karto 並選擇遊戲。多款遊戲共用一個應用程式。

</details>

<details>
<summary><strong>將存檔從 Mac 轉移到 Windows</strong> · 使用 .zip 備份</summary>

從 Mac 換到 Windows 電腦時，請先儲存進度並離開遊戲。

1. 在 Mac 選取遊戲，開啟「… → 存档中心 → 备份到…」，將產生的 `.zip` 複製到 Windows 電腦。
2. 在 Windows 選取同一款遊戲，開啟「… → 存档中心 → 导入外部 .zip」，確認預覽中的遊戲與檔案無誤後再還原。

<p align="center">
  <a href="docs/screenshots/saves-zh.jpg"><img src="docs/screenshots/saves-zh.jpg" width="540" alt="在「这台 Mac 存档」下按「备份到…」"></a>
</p>

覆寫前，Karto 會自動備份現有存檔。若要復原，請在「存档中心」的快照記錄中選擇還原前的備份。

</details>

---

<p align="center">
  <sub>Karto 是非商業的開放原始碼專案，不提供遊戲、韌體或金鑰。<br>
  <a href="https://github.com/wufulin/Karto/issues/new/choose">回報問題</a> · <a href="SECURITY.md">私下回報安全性問題</a> · <a href="CONTRIBUTING.md">參與開發</a> · <a href="LICENSE">MIT</a> · <a href="NOTICE">致謝</a> · <a href="THIRD_PARTY_LICENSES.md">第三方授權</a></sub>
</p>
