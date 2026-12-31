<h1 align="center"><img src="windows/src-tauri/icons/128x128.png" width="46" align="absmiddle" alt=""> Karto</h1>

<p align="center">
  <a href="README.md">简体中文</a> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.en.md">English</a> · <a href="README.ja.md">日本語</a> · <a href="README.es.md">Español</a> · <strong>Français</strong>
</p>

<p align="center">
  <strong>Autre écran. Même jeu.</strong><br>
  Transformez vos jeux Switch 1 ou Switch 2 en applications et transférez vos sauvegardes entre appareils.
</p>

<p align="center">
  <a href="https://github.com/wufulin/Karto/releases/latest/download/Karto-macos-arm64.dmg" title="Télécharger la dernière version de Karto · macOS (.dmg)"><img src="docs/images/download-macos.svg" width="137" alt="Télécharger la dernière version de Karto · macOS (.dmg)"></a>&nbsp;&nbsp;<a href="https://github.com/wufulin/Karto/releases/latest/download/Karto-windows-x64-setup.exe" title="Télécharger la dernière version de Karto · Windows (.exe)"><img src="docs/images/download-windows.svg" width="148" alt="Télécharger la dernière version de Karto · Windows (.exe)"></a><br>
  <sub><a href="#installation-et-prérequis">Premiers pas</a> &nbsp;·&nbsp; <a href="https://github.com/wufulin/Karto/releases">Toutes les versions</a></sub>
</p>

<p align="center">
  <sub>Utilisez des jeux extraits légalement de votre console. Les applications sont réservées à votre usage personnel. Ne les partagez pas.<br>
  Karto est indépendant de Nintendo et des autres fabricants de consoles.</sub>
</p>

<p align="center">
  <a href="docs/screenshots/welcome-en.jpg"><img src="docs/screenshots/welcome-en.jpg" width="960" alt="Au premier lancement, choisissez des fichiers ou un dossier"></a>
</p>

## Installation et prérequis

| Ordinateur | Installation | Appareils cibles |
| --- | --- | --- |
| macOS 14+<br>Apple Silicon | Ouvrez le `.dmg` et faites glisser Karto dans Applications. | Mac, Android, iPhone et iPad |
| Windows 11 x64<br>[WebView2](https://developer.microsoft.com/en-us/microsoft-edge/webview2/) | Lancez le `.exe` ou téléchargez le `.msi` sur la [page de la version](https://github.com/wufulin/Karto/releases/latest). | Windows et Android |

Vous pouvez déjà organiser votre bibliothèque. **Pour compiler des jeux**, installez [Git](https://git-scm.com/downloads/) et [Python 3.12 ou ultérieur](https://www.python.org/downloads/), puis téléchargez le [code source de la même version](https://github.com/wufulin/Karto/releases/latest). Le moteur se télécharge séparément. Les jeux Mac compilés avec le moteur par défaut actuel nécessitent **macOS 26.6 ou ultérieur**.

<details>
<summary><strong>Préparer le moteur et les outils sur Mac</strong></summary>

Téléchargez **Source code (zip)**. Décompressez l’archive et conservez le dossier. Quittez Karto et ouvrez le Terminal dans le dossier qui contient `tools` et `patches`. Le téléchargement du moteur nécessite une connexion Internet.

Exécutez la première commande. Attendez que le terminal affiche `engine: ready` ou `up to date`, puis exécutez la seconde pour lancer Karto.

```bash
python3 -B tools/engine.py sync
open --env "KARTO_REPO_ROOT=$PWD" /Applications/Karto.app
```

- **Pour Mac, iPhone et iPad**, installez la version complète de [Xcode](https://developer.apple.com/download/all/) avec la chaîne d’outils Metal (Metal Toolchain). Utilisez Xcode 27.2 sous macOS 26.6 ou une version ultérieure et ouvrez Xcode une première fois pour terminer la configuration. Certains jeux exigent cette version précise du compilateur Metal.
- **Pour Android uniquement**, vous pouvez vous passer de la version complète de Xcode. Suivez les instructions de Karto pour installer le NDK, CMake 3.22 ou une version ultérieure et les Platform-Tools du SDK Android.
- Karto vérifie également la présence des dépendances Python et du SDK .NET 10. Suivez les instructions pour installer les composants manquants.

Pour les compilations suivantes, relancez Karto depuis le même dossier avec la seconde commande. Si Karto ne trouve pas le dépôt, vérifiez que le dossier courant contient bien `tools/engine.py`.

</details>

<details>
<summary><strong>Préparer le moteur et les outils sous Windows</strong></summary>

Téléchargez **Source code (zip)**. Décompressez l’archive et conservez le dossier. Quittez Karto et ouvrez PowerShell dans le dossier qui contient `tools` et `patches`. Le téléchargement du moteur nécessite une connexion Internet.

Dans PowerShell, exécutez `python -B tools/engine.py sync`. Attendez de voir `engine: ready` ou `up to date`, puis installez les outils nécessaires à la plateforme visée.

- **Pour Android**, installez OpenSSL (fourni avec [Git pour Windows](https://git-scm.com/downloads/win)), le [SDK .NET 10](https://dotnet.microsoft.com/download/dotnet/10.0) ainsi que le NDK, CMake 3.22 ou une version ultérieure, Ninja et les Platform-Tools du [SDK Android](https://developer.android.com/studio/projects/install-ndk).
- **Pour Windows**, il vous faut une carte graphique et un pilote compatibles avec Vulkan 1.3, ainsi que `vulkaninfo`, llvm-mingw (UCRT x64), dynarmic, CMake, Ninja et `glslc`. Lors du premier traitement des fichiers d’origine d’un jeu, le moteur par défaut utilise aussi les outils de compilation Android. Vous pouvez laisser votre téléphone débranché.

Lancez les vérifications ci-dessous, puis installez les dépendances Python et les outils de compilation manquants. Si vous ciblez uniquement Android, la première commande suffit.

```powershell
python -B engine/scripts/build_android_from_nsp.py --check
python -B engine/scripts/build_windows_x64_from_nsp.py --check
```

Avant chaque session de compilation, lancez Karto depuis ce dossier avec les deux commandes suivantes. Remplacez le chemin de l’exemple par celui du champ **Cible** dans les propriétés du raccourci Karto.

```powershell
$env:KARTO_REPO_ROOT = (Get-Location).Path
& "$env:LOCALAPPDATA\Karto\karto-win.exe"
```

</details>

## Compiler votre premier jeu

1. Glissez dans Karto le fichier du jeu (NSP, XCI, NSZ, XCZ ou NUP) ou le dossier décompressé. Sur Mac, vérifiez le titre et la jaquette, puis cliquez sur **Save**. Conservez les originaux.
2. Pour un jeu Switch 1, importez `prod.keys` à la demande de Karto. Ignorez cette étape pour les fichiers NUP et les dossiers décompressés de Switch 2.
3. Sélectionnez le jeu. Pour jouer sur ordinateur, ouvrez **Export…** et cochez uniquement **This Mac** ou **Windows 11 x64**.
4. Cliquez sur **Start Export** et installez les outils manquants. Sous Windows, cliquez ensuite sur **Continue Export**. Une fois la compilation terminée, cliquez sur **Play**.

<p align="center">
  <a href="docs/screenshots/review-en.jpg"><img src="docs/screenshots/review-en.jpg" width="32%" alt="Vérifiez le titre et la jaquette, puis cliquez sur Save"></a>
  <a href="docs/screenshots/home-en.jpg"><img src="docs/screenshots/home-en.jpg" width="32%" alt="Choisissez un jeu dans la bibliothèque d’exemple et cliquez sur Export"></a>
  <a href="docs/screenshots/export-en.jpg"><img src="docs/screenshots/export-en.jpg" width="32%" alt="Cochez uniquement This Mac puis cliquez sur Start Export"></a><br>
  <sub>Bibliothèque d’exemple sur macOS avec des données fictives et les illustrations de Karto. Cliquez sur une image pour l’agrandir.</sub>
</p>

« Verified Playable » indique un test sur l’appareil cible. « Profile Indexed » indique uniquement qu’une configuration existe.

## Jouer sur un autre appareil

<details>
<summary><strong>Installer sur Android 10 ou ultérieur</strong> · Mac ou Windows</summary>

Si le jeu est déjà compilé pour votre ordinateur, choisissez **… → Export…** pour sélectionner un autre appareil.

Utilisez un téléphone ARM64 sous Android 10 ou une version ultérieure, compatible avec Vulkan 1.1 et OpenGL ES 3.0.

1. Sur Mac, cochez **Android Standalone APK**. Sous Windows, cochez **Android APK**. Branchez le téléphone en USB, activez le débogage USB et autorisez l’ordinateur sur votre téléphone. Dans Karto, choisissez **Install to Phone**.
2. Cliquez sur **Start Export**. Pour votre premier APK, créez ou importez une clé de signature, puis confirmez que vous en avez sauvegardé une copie. Conservez cette même clé pour les mises à jour.
3. Confirmez l’installation sur le téléphone. Pour créer l’APK sans brancher le téléphone, choisissez **Export Files Only**. Si Karto génère aussi un fichier `.romfs`, conservez-le avec l’APK.

Avant de désinstaller le jeu, exportez votre sauvegarde depuis le menu de pause du jeu et copiez-la sur votre ordinateur.

</details>

<details>
<summary><strong>Installer sur iPhone ou iPad</strong> · iOS ou iPadOS 26 ou ultérieur et un Mac</summary>

Si le jeu est déjà compilé pour votre ordinateur, choisissez **… → Export…** pour sélectionner un autre appareil.

L’appareil doit être équipé d’iOS ou d’iPadOS 26 ou d’une version ultérieure. Sur votre Mac, installez Xcode avec le SDK iOS 26 ou une version ultérieure, XcodeGen et un certificat de signature Apple Development.

1. Connectez-vous à votre compte Apple dans **Xcode → Settings → Accounts** et configurez la signature. Branchez l’appareil et confirmez que vous faites confiance au Mac. Sur l’appareil, activez le mode développeur dans **Settings → Privacy & Security → Developer Mode**.
2. Dans Karto, choisissez **iPhone / iPad → Install to Device**. Sélectionnez l’appareil et votre équipe de signature (**Signing Team**), puis cliquez sur **Start Export**.
3. Ouvrez Karto sur l’appareil et choisissez un jeu. Une seule application regroupe vos jeux.

</details>

<details>
<summary><strong>Transférer une sauvegarde de Mac vers Windows</strong> · Archive .zip</summary>

Pour passer d’un Mac à un PC Windows, enregistrez votre progression et quittez le jeu.

1. Sur le Mac, sélectionnez le jeu et choisissez **… → Save Center → Back Up To…** pour créer une copie. Transférez le fichier `.zip` obtenu sur le PC.
2. Sous Windows, sélectionnez le même jeu et choisissez **… → Save Center → Import External .zip**. Vérifiez le jeu et les fichiers dans l’aperçu, puis confirmez la restauration.

<p align="center">
  <a href="docs/screenshots/saves-en.jpg"><img src="docs/screenshots/saves-en.jpg" width="540" alt="Cliquez sur Back Up To dans Mac Saves"></a>
</p>

Avant d’écraser une sauvegarde, Karto en fait automatiquement une copie. Pour revenir en arrière, ouvrez **Save Center** et sélectionnez dans l’historique la copie créée juste avant la restauration.

</details>

---

<p align="center">
  <sub>Karto est un projet open source à but non commercial. Il ne fournit ni jeux, ni micrologiciels, ni clés.<br>
  <a href="https://github.com/wufulin/Karto/issues/new/choose">Signaler un problème</a> · <a href="SECURITY.md">Signaler une faille en privé</a> · <a href="CONTRIBUTING.md">Contribuer</a> · <a href="LICENSE">MIT</a> · <a href="NOTICE">Crédits</a> · <a href="THIRD_PARTY_LICENSES.md">Licences tierces</a></sub>
</p>
