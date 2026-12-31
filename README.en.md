<h1 align="center"><img src="windows/src-tauri/icons/128x128.png" width="46" align="absmiddle" alt=""> Karto</h1>

<p align="center">
  <a href="README.md">简体中文</a> · <a href="README.zh-TW.md">繁體中文</a> · <strong>English</strong> · <a href="README.ja.md">日本語</a> · <a href="README.es.md">Español</a> · <a href="README.fr.md">Français</a>
</p>

<p align="center">
  <strong>New screen. Same game.</strong><br>
  Build apps from your own Switch 1 or Switch 2 games and move saves between devices.
</p>

<p align="center">
  <a href="https://github.com/wufulin/Karto/releases/latest/download/Karto-macos-arm64.dmg" title="Download the latest Karto release · macOS (.dmg)"><img src="docs/images/download-macos.svg" width="137" alt="Download the latest Karto release · macOS (.dmg)"></a>&nbsp;&nbsp;<a href="https://github.com/wufulin/Karto/releases/latest/download/Karto-windows-x64-setup.exe" title="Download the latest Karto release · Windows (.exe)"><img src="docs/images/download-windows.svg" width="148" alt="Download the latest Karto release · Windows (.exe)"></a><br>
  <sub><a href="#install-karto">Get started</a> &nbsp;·&nbsp; <a href="https://github.com/wufulin/Karto/releases">All releases</a></sub>
</p>

<p align="center">
  <sub>Use games you legally extracted from your own console. Builds are for personal use only. Do not share them.<br>
  Karto is independent of Nintendo and all other console makers.</sub>
</p>

<p align="center">
  <a href="docs/screenshots/welcome-en.jpg"><img src="docs/screenshots/welcome-en.jpg" width="960" alt="Karto at first launch with buttons to choose files or a folder"></a>
</p>

## Install Karto

| Computer | Installation | Build for |
| --- | --- | --- |
| macOS 14+<br>Apple Silicon | Open the `.dmg` and drag Karto to Applications. | Mac, Android, iPhone, iPad |
| Windows 11 x64<br>[WebView2](https://developer.microsoft.com/en-us/microsoft-edge/webview2/) | Run the `.exe` or get the `.msi` from [Releases](https://github.com/wufulin/Karto/releases/latest). | Windows, Android |

You can organize your library right away. **To build games**, install [Git](https://git-scm.com/downloads/) and [Python 3.12+](https://www.python.org/downloads/) and get the [matching source code](https://github.com/wufulin/Karto/releases/latest). The engine downloads separately. Mac games built with the current default engine require **macOS 26.6+**.

<details>
<summary><strong>Set up the engine and tools on Mac</strong></summary>

Download **Source code (zip)** and keep the extracted folder. Quit Karto. Open Terminal in the folder that contains `tools` and `patches`. Downloading the engine requires internet access.

Run the first command and wait for `engine: ready` or `up to date`. Then run the second command to launch Karto.

```bash
python3 -B tools/engine.py sync
open --env "KARTO_REPO_ROOT=$PWD" /Applications/Karto.app
```

- **For Mac, iPhone, and iPad**, install the full version of [Xcode](https://developer.apple.com/download/all/) with the Metal Toolchain. Use Xcode 27.2 on macOS 26.6+ and open Xcode once to finish setup. Some games require this exact Metal compiler version.
- **For Android only**, you can skip full Xcode. Follow the prompts to install the NDK, CMake 3.22+, and Platform-Tools in the Android SDK.
- Karto also checks for Python dependencies and the .NET 10 SDK. Follow the prompts to install missing components.

For later builds, launch Karto with the second command from the same folder. If Karto cannot find the repository, check that your working directory contains `tools/engine.py`.

</details>

<details>
<summary><strong>Set up the engine and tools on Windows</strong></summary>

Download **Source code (zip)** and keep the extracted folder. Quit Karto. Open PowerShell in the folder that contains `tools` and `patches`. Downloading the engine requires internet access.

In PowerShell, run `python -B tools/engine.py sync`. Wait for `engine: ready` or `up to date`, then prepare the tools for your target.

- **Android** needs OpenSSL (included with [Git for Windows](https://git-scm.com/downloads/win)), the [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0), and the NDK, CMake 3.22+, Ninja, and Platform-Tools from the [Android SDK](https://developer.android.com/studio/projects/install-ndk).
- **Windows** needs a GPU and driver supporting Vulkan 1.3, `vulkaninfo`, llvm-mingw (UCRT x64), dynarmic, CMake, Ninja, and `glslc`. The default engine also uses the Android build tools when processing original game files for the first time. You can leave your phone disconnected.

Run these checks and install any missing Python dependencies and build tools. For Android only, run just the first check.

```powershell
python -B engine/scripts/build_android_from_nsp.py --check
python -B engine/scripts/build_windows_x64_from_nsp.py --check
```

For each build session, start Karto from this folder with the following commands. Replace the example path with the **Target** shown in your Karto shortcut's properties.

```powershell
$env:KARTO_REPO_ROOT = (Get-Location).Path
& "$env:LOCALAPPDATA\Karto\karto-win.exe"
```

</details>

## Build your first game

1. Drag a game file or an unpacked folder into Karto. It accepts NSP, XCI, NSZ, XCZ, and NUP. On Mac, review the title and cover, then click **Save**. Keep the original files.
2. For Switch 1, import `prod.keys` when prompted. Skip this step for Switch 2 NUP files and unpacked folders.
3. Select a game. Under **Export…**, choose only **This Mac** or **Windows 11 x64** to play on your computer.
4. Click **Start Export** and install any missing tools. On Windows, click **Continue Export**. When the build finishes, click **Play**.

<p align="center">
  <a href="docs/screenshots/review-en.jpg"><img src="docs/screenshots/review-en.jpg" width="32%" alt="Check the title and cover, then click Save"></a>
  <a href="docs/screenshots/home-en.jpg"><img src="docs/screenshots/home-en.jpg" width="32%" alt="Choose a game in the sample library and click Export"></a>
  <a href="docs/screenshots/export-en.jpg"><img src="docs/screenshots/export-en.jpg" width="32%" alt="Select only This Mac and click Start Export"></a><br>
  <sub>Sample library on macOS with demo data and built-in artwork. Click an image to enlarge.</sub>
</p>

“Verified Playable” means someone tested the game on that platform. “Profile Indexed” means only that a configuration exists.

## Play on another device

<details>
<summary><strong>Install on Android 10+</strong> · Mac or Windows</summary>

If you already have a desktop build, choose **… → Export…** to select another device.

Use an ARM64 phone running Android 10 or later with Vulkan 1.1 and OpenGL ES 3.0 support.

1. Select **Android Standalone APK** on Mac or **Android APK** on Windows. Connect the phone over USB, enable USB debugging, authorize the computer on your phone, and select **Install to Phone**.
2. Click **Start Export**. For your first APK, generate or import a signing key and confirm your backup. Keep using the same key for updates.
3. Confirm installation on the phone. To build without a connected phone, choose **Export Files Only**. If Karto also produces a `.romfs` file, keep it with the APK.

Before uninstalling, export your save from the in-game pause menu and back it up on your computer.

</details>

<details>
<summary><strong>Install on iPhone or iPad</strong> · iOS or iPadOS 26+ and a Mac</summary>

If you already have a desktop build, choose **… → Export…** to select another device.

Use iOS or iPadOS 26 or later. Your Mac needs Xcode with the iOS 26 SDK or later, XcodeGen, and an Apple Development signing certificate.

1. Sign in under **Xcode → Settings → Accounts** and configure signing. Connect the device, trust the Mac, and enable **Settings → Privacy & Security → Developer Mode** on the device.
2. In Karto, select **iPhone / iPad → Install to Device**. Choose the device and **Signing Team**, then click **Start Export**.
3. Open Karto on your device and select a game. Multiple games share one app.

</details>

<details>
<summary><strong>Move saves from Mac to Windows</strong> · .zip backup</summary>

To move from a Mac to a Windows PC, save your progress and exit the game first.

1. On Mac, select the game and choose **… → Save Center → Back Up To…** to create a backup. Copy the `.zip` to the PC.
2. On Windows, select the same game and choose **… → Save Center → Import External .zip**. Check the game and files in the preview, then confirm the restore.

<p align="center">
  <a href="docs/screenshots/saves-en.jpg"><img src="docs/screenshots/saves-en.jpg" width="540" alt="Click Back Up To under Mac Saves"></a>
</p>

Karto automatically backs up the existing save before overwriting it. To roll back, open **Save Center** and select the pre-restore backup from the snapshot history.

</details>

---

<p align="center">
  <sub>Karto is a non-commercial open-source project. It includes no games, firmware or keys.<br>
  <a href="https://github.com/wufulin/Karto/issues/new/choose">Report an issue</a> · <a href="SECURITY.md">Report a security issue privately</a> · <a href="CONTRIBUTING.md">Contribute</a> · <a href="LICENSE">MIT</a> · <a href="NOTICE">Credits</a> · <a href="THIRD_PARTY_LICENSES.md">Third-party licenses</a></sub>
</p>
