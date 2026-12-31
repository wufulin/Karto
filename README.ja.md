<h1 align="center"><img src="windows/src-tauri/icons/128x128.png" width="46" align="absmiddle" alt=""> Karto</h1>

<p align="center">
  <a href="README.md">简体中文</a> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.en.md">English</a> · <strong>日本語</strong> · <a href="README.es.md">Español</a> · <a href="README.fr.md">Français</a>
</p>

<p align="center">
  <strong>画面を変えて、続きを遊ぼう。</strong><br>
  お持ちの Switch 1 や Switch 2 のゲームをアプリにして、別の端末へセーブデータを移せます。
</p>

<p align="center">
  <a href="https://github.com/wufulin/Karto/releases/latest/download/Karto-macos-arm64.dmg" title="Karto の最新版をダウンロード · macOS (.dmg)"><img src="docs/images/download-macos.svg" width="137" alt="Karto の最新版をダウンロード · macOS (.dmg)"></a>&nbsp;&nbsp;<a href="https://github.com/wufulin/Karto/releases/latest/download/Karto-windows-x64-setup.exe" title="Karto の最新版をダウンロード · Windows (.exe)"><img src="docs/images/download-windows.svg" width="148" alt="Karto の最新版をダウンロード · Windows (.exe)"></a><br>
  <sub><a href="#インストールと準備">使い方</a> &nbsp;·&nbsp; <a href="https://github.com/wufulin/Karto/releases">リリース一覧</a></sub>
</p>

<p align="center">
  <sub>ご自身の本体から適法に抽出したゲームをお使いください。作成したアプリは個人利用に限り、再配布は禁止です。<br>
  Karto は任天堂を含むゲーム機メーカー各社とは関係ありません。</sub>
</p>

<p align="center">
  <a href="docs/screenshots/welcome-en.jpg"><img src="docs/screenshots/welcome-en.jpg" width="960" alt="初回起動時の画面でゲームファイルやフォルダを選択"></a>
</p>

## インストールと準備

| 動作環境 | インストール方法 | ビルド先 |
| --- | --- | --- |
| macOS 14+<br>Apple Silicon | `.dmg` を開き、Karto を「アプリケーション」にドラッグします。 | Mac、Android、iPhone、iPad |
| Windows 11 x64<br>[WebView2](https://developer.microsoft.com/en-us/microsoft-edge/webview2/) | `.exe` を実行します。`.msi` は[リリースページ](https://github.com/wufulin/Karto/releases/latest)から入手できます。 | Windows、Android |

インストール後すぐにゲームを整理できます。ビルドには [Git](https://git-scm.com/downloads/)、[Python 3.12 以降](https://www.python.org/downloads/)、[同じバージョンのソースコード](https://github.com/wufulin/Karto/releases/latest) が必要です。エンジンは別途ダウンロードします。現在の標準エンジンで作成した Mac 用ゲームは **macOS 26.6 以降** で動作します。

<details>
<summary><strong>Mac でエンジンとツールを準備する</strong></summary>

**Source code (zip)** をダウンロードし、展開したフォルダを残しておきます。Karto を終了し、`tools` と `patches` が入ったフォルダで ターミナル を開きます。エンジンの取得にはインターネット接続が必要です。

最初のコマンドでエンジンをダウンロードします。`engine: ready` または `up to date` と表示されたら、次のコマンドで Karto を起動します。

```bash
python3 -B tools/engine.py sync
open --env "KARTO_REPO_ROOT=$PWD" /Applications/Karto.app
```

- **Mac、iPhone、iPad 向け**には、フルバージョンの [Xcode](https://developer.apple.com/download/all/) と Metal Toolchain が必要です。macOS 26.6 以降に Xcode 27.2 をインストールし、一度起動して初期設定を済ませてください。一部のゲームはこのバージョンの Metal コンパイラを必要とします。
- **Android 向けのみ**なら、フルバージョンの Xcode は不要です。事前チェックの案内に従い、Android SDK の NDK、CMake 3.22 以降、Platform-Tools をインストールします。
- 事前チェックでは Python の依存パッケージや .NET 10 SDK も確認します。不足しているものは案内に従ってインストールしてください。

次回からは同じフォルダで 2 行目のコマンドを実行して Karto を起動します。リポジトリが見つからない場合は、現在のフォルダに `tools/engine.py` があるか確認してください。

</details>

<details>
<summary><strong>Windows でエンジンとツールを準備する</strong></summary>

**Source code (zip)** をダウンロードし、展開したフォルダを残しておきます。Karto を終了し、`tools` と `patches` が入ったフォルダで PowerShell を開きます。エンジンの取得にはインターネット接続が必要です。

PowerShell で `python -B tools/engine.py sync` を実行します。`engine: ready` または `up to date` と表示されたら、対象の端末に合わせてツールを準備します。

- **Android 向け**には、[Git for Windows](https://git-scm.com/downloads/win) に付属する OpenSSL、[.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0)、[Android SDK](https://developer.android.com/studio/projects/install-ndk) の NDK、CMake 3.22 以降、Ninja、Platform-Tools が必要です。
- **Windows 向け**には、Vulkan 1.3 対応の GPU とドライバー、`vulkaninfo`、llvm-mingw（UCRT x64）、dynarmic、CMake、Ninja、`glslc` が必要です。標準エンジンは元のゲームファイルを初めて処理するときに Android のビルドツールも使います。スマホを接続する必要はありません。

次のコマンドで Python の依存パッケージとビルドツールを確認し、不足しているものを手動でインストールします。Android 向けのみなら 1 行目だけを実行します。

```powershell
python -B engine/scripts/build_android_from_nsp.py --check
python -B engine/scripts/build_windows_x64_from_nsp.py --check
```

ビルドするときは毎回このフォルダで次の 2 行を実行して Karto を起動します。パスは Karto のショートカットの「プロパティ」→「リンク先」に表示されるものに置き換えてください。

```powershell
$env:KARTO_REPO_ROOT = (Get-Location).Path
& "$env:LOCALAPPDATA\Karto\karto-win.exe"
```

</details>

## 最初のゲームをアプリにする

1. ゲームファイル（NSP、XCI、NSZ、XCZ、NUP）か展開済みフォルダをドラッグします。Mac ではタイトルとカバーを確認し、**Save** をクリックします。元のファイルは残してください。
2. Switch 1 のゲームでは、画面の案内に従って `prod.keys` を読み込みます。Switch 2 の NUP ファイルや展開済みフォルダでは不要です。
3. ゲームを選び、**Export…** をクリックします。パソコンで遊ぶ場合は **This Mac** または **Windows 11 x64** だけにチェックを入れます。
4. **Start Export** をクリックし、足りないツールをインストールします。Windows では続けて **Continue Export** をクリックします。ビルドが終わったら **Play** をクリックします。

<p align="center">
  <a href="docs/screenshots/review-en.jpg"><img src="docs/screenshots/review-en.jpg" width="32%" alt="タイトルとカバーを確認して Save をクリック"></a>
  <a href="docs/screenshots/home-en.jpg"><img src="docs/screenshots/home-en.jpg" width="32%" alt="サンプルのライブラリでゲームを選んで Export をクリック"></a>
  <a href="docs/screenshots/export-en.jpg"><img src="docs/screenshots/export-en.jpg" width="32%" alt="This Mac だけを選んでビルドを開始"></a><br>
  <sub>macOS 版のライブラリの例です。内蔵のイラストとサンプルデータを使っています。画像をクリックすると拡大できます。</sub>
</p>

「Verified Playable」は対象の実機で動作確認済みです。「Profile Indexed」は設定ファイルが登録されていることだけを示します。

## 別の端末で遊ぶ

<details>
<summary><strong>Android 10 以降にインストール</strong> · Mac または Windows</summary>

パソコン版を作成済みの場合は、**… → Export…** で別の端末を選びます。

ARM64、Vulkan 1.1、OpenGL ES 3.0 に対応した端末が必要です。

1. Mac では **Android Standalone APK**、Windows では **Android APK** を選びます。スマホを USB で接続し、USB デバッグを有効にして、スマホ側でパソコンの接続を許可します。Karto で **Install to Phone** を選びます。
2. **Start Export** をクリックします。初回は署名鍵を作成またはインポートし、バックアップを取ったことを確認します。今後、同じゲームを更新するときもこの鍵を使います。
3. スマホの画面でインストールを許可します。スマホを接続せずに作成するには **Export Files Only** を選びます。`.romfs` ファイルも作成された場合は APK と一緒に保管してください。

アンインストールする前に、ゲームのポーズメニューからセーブデータを書き出し、パソコンにバックアップしてください。

</details>

<details>
<summary><strong>iPhone または iPad にインストール</strong> · iOS または iPadOS 26 以降と Mac が必要</summary>

パソコン版を作成済みの場合は、**… → Export…** で別の端末を選びます。

iOS または iPadOS 26 以降の端末を用意します。Mac には iOS 26 以降の SDK を含む Xcode、XcodeGen、Apple Development 署名証明書が必要です。

1. **Xcode → Settings → Accounts** で Apple Account にサインインし、署名を設定します。端末を接続して Mac を信頼し、端末の「設定」→「プライバシーとセキュリティ」→「デベロッパモード」を有効にします。
2. Karto で **iPhone / iPad → Install to Device** を選びます。端末と **Signing Team** を選んで **Start Export** をクリックします。
3. インストールが終わったら、端末で Karto を開いてゲームを選びます。複数のゲームを 1 つのアプリから起動できます。

</details>

<details>
<summary><strong>Mac から Windows にセーブデータを移す</strong> · .zip 形式のバックアップ</summary>

Mac から Windows パソコンに移す場合は、まずゲームをセーブして終了します。

1. Mac でゲームを選び、**… → Save Center → Back Up To…** を開きます。作成した `.zip` を Windows パソコンにコピーします。
2. Windows で同じゲームを選び、**… → Save Center → Import External .zip** を開きます。プレビューでゲームとファイルを確認してから復元します。

<p align="center">
  <a href="docs/screenshots/saves-en.jpg"><img src="docs/screenshots/saves-en.jpg" width="540" alt="Mac Saves の Back Up To からバックアップを保存"></a>
</p>

Karto は上書きする前に既存のセーブデータを自動でバックアップします。元に戻すには、**Save Center** のスナップショット履歴で復元前のバックアップを選んでください。

</details>

---

<p align="center">
  <sub>Karto は非営利のオープンソースプロジェクトです。ゲーム、ファームウェア、鍵は含まれません。<br>
  <a href="https://github.com/wufulin/Karto/issues/new/choose">不具合を報告</a> · <a href="SECURITY.md">セキュリティの問題を非公開で報告</a> · <a href="CONTRIBUTING.md">開発に参加</a> · <a href="LICENSE">MIT</a> · <a href="NOTICE">謝辞</a> · <a href="THIRD_PARTY_LICENSES.md">サードパーティライセンス</a></sub>
</p>
