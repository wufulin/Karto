<h1 align="center"><img src="windows/src-tauri/icons/128x128.png" width="46" align="absmiddle" alt=""> Karto</h1>

<p align="center">
  <a href="README.md">简体中文</a> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.en.md">English</a> · <a href="README.ja.md">日本語</a> · <strong>Español</strong> · <a href="README.fr.md">Français</a>
</p>

<p align="center">
  <strong>Otra pantalla. Mismo juego.</strong><br>
  Convierte tus juegos de Switch 1 o Switch 2 en aplicaciones y lleva tus partidas a otro dispositivo.
</p>

<p align="center">
  <a href="https://github.com/wufulin/Karto/releases/latest/download/Karto-macos-arm64.dmg" title="Descargar la última versión de Karto · macOS (.dmg)"><img src="docs/images/download-macos.svg" width="137" alt="Descargar la última versión de Karto · macOS (.dmg)"></a>&nbsp;&nbsp;<a href="https://github.com/wufulin/Karto/releases/latest/download/Karto-windows-x64-setup.exe" title="Descargar la última versión de Karto · Windows (.exe)"><img src="docs/images/download-windows.svg" width="148" alt="Descargar la última versión de Karto · Windows (.exe)"></a><br>
  <sub><a href="#instalación-y-requisitos">Primeros pasos</a> &nbsp;·&nbsp; <a href="https://github.com/wufulin/Karto/releases">Todas las versiones</a></sub>
</p>

<p align="center">
  <sub>Usa juegos que hayas extraído legalmente de tu consola. Las aplicaciones son de uso personal. No las compartas.<br>
  Karto es independiente de Nintendo y de los demás fabricantes de consolas.</sub>
</p>

<p align="center">
  <a href="docs/screenshots/welcome-en.jpg"><img src="docs/screenshots/welcome-en.jpg" width="960" alt="Pantalla inicial de Karto con opciones para elegir archivos o una carpeta"></a>
</p>

## Instalación y requisitos

| Equipo | Instalación | Destinos |
| --- | --- | --- |
| macOS 14+<br>Apple Silicon | Abre el `.dmg` y arrastra Karto a Aplicaciones. | Mac, Android, iPhone y iPad |
| Windows 11 x64<br>[WebView2](https://developer.microsoft.com/en-us/microsoft-edge/webview2/) | Ejecuta el `.exe` o descarga el `.msi` desde la [página de la versión](https://github.com/wufulin/Karto/releases/latest). | Windows y Android |

Ya puedes organizar tu biblioteca. **Para compilar juegos** necesitas [Git](https://git-scm.com/downloads/), [Python 3.12 o posterior](https://www.python.org/downloads/) y el [código fuente de la misma versión](https://github.com/wufulin/Karto/releases/latest). El motor se descarga por separado. Los juegos para Mac compilados con el motor predeterminado actual requieren **macOS 26.6 o posterior**.

<details>
<summary><strong>Prepara el motor y las herramientas en Mac</strong></summary>

Descarga **Source code (zip)**. Descomprime el archivo y conserva la carpeta. Cierra Karto y abre Terminal en la carpeta que contiene `tools` y `patches`. Necesitas conexión a Internet para descargar el motor.

Ejecuta el primer comando y espera a que aparezca `engine: ready` o `up to date`. Después, ejecuta el segundo comando para abrir Karto.

```bash
python3 -B tools/engine.py sync
open --env "KARTO_REPO_ROOT=$PWD" /Applications/Karto.app
```

- **Para Mac, iPhone y iPad**, instala la versión completa de [Xcode](https://developer.apple.com/download/all/) con Metal Toolchain. Usa Xcode 27.2 en macOS 26.6 o posterior y abre Xcode una vez para terminar la configuración. Algunos juegos requieren esa versión exacta del compilador de Metal.
- **Si solo vas a compilar para Android**, puedes omitir la instalación completa de Xcode. Sigue las indicaciones para instalar el NDK, CMake 3.22 o posterior y Platform-Tools del SDK de Android.
- Karto también comprueba las dependencias de Python y el SDK de .NET 10. Sigue las indicaciones para instalar los componentes que falten.

Para las siguientes compilaciones, abre Karto con el segundo comando desde la misma carpeta. Si Karto no encuentra el repositorio, comprueba que la carpeta actual contenga `tools/engine.py`.

</details>

<details>
<summary><strong>Prepara el motor y las herramientas en Windows</strong></summary>

Descarga **Source code (zip)**. Descomprime el archivo y conserva la carpeta. Cierra Karto y abre PowerShell en la carpeta que contiene `tools` y `patches`. Necesitas conexión a Internet para descargar el motor.

En PowerShell, ejecuta `python -B tools/engine.py sync`. Espera a que aparezca `engine: ready` o `up to date` y prepara las herramientas para la plataforma de destino.

- **Para Android** necesitas OpenSSL (incluido en [Git para Windows](https://git-scm.com/downloads/win)), el [SDK de .NET 10](https://dotnet.microsoft.com/download/dotnet/10.0) y, del [SDK de Android](https://developer.android.com/studio/projects/install-ndk), el NDK, CMake 3.22 o posterior, Ninja y Platform-Tools.
- **Para Windows** necesitas una GPU y un controlador compatibles con Vulkan 1.3, `vulkaninfo`, llvm-mingw (UCRT x64), dynarmic, CMake, Ninja y `glslc`. La primera vez que procesa los archivos originales del juego, el motor predeterminado también utiliza las herramientas de compilación de Android. Puedes dejar el teléfono desconectado.

Ejecuta estas comprobaciones e instala las dependencias de Python y las herramientas que falten. Si solo vas a compilar para Android, basta con la primera comprobación.

```powershell
python -B engine/scripts/build_android_from_nsp.py --check
python -B engine/scripts/build_windows_x64_from_nsp.py --check
```

Cada vez que vayas a compilar, abre Karto desde esta carpeta con los siguientes comandos. Sustituye la ruta de ejemplo por la que figura en el campo **Destino** de las propiedades del acceso directo a Karto.

```powershell
$env:KARTO_REPO_ROOT = (Get-Location).Path
& "$env:LOCALAPPDATA\Karto\karto-win.exe"
```

</details>

## Compila tu primer juego

1. Arrastra a Karto el juego en formato NSP, XCI, NSZ, XCZ o NUP, o la carpeta descomprimida. En Mac, revisa el título y la portada y pulsa **Save**. Conserva los originales.
2. Para Switch 1, importa `prod.keys` cuando se te solicite. Omite este paso para los archivos NUP y las carpetas descomprimidas de Switch 2.
3. Selecciona el juego. Para jugar en el ordenador, abre **Export…** y marca solo **This Mac** o **Windows 11 x64**.
4. Pulsa **Start Export** e instala las herramientas que falten. En Windows, pulsa también **Continue Export**. Al terminar la compilación, pulsa **Play**.

<p align="center">
  <a href="docs/screenshots/review-en.jpg"><img src="docs/screenshots/review-en.jpg" width="32%" alt="Confirma el título y la portada y pulsa Save"></a>
  <a href="docs/screenshots/home-en.jpg"><img src="docs/screenshots/home-en.jpg" width="32%" alt="Elige un juego en la biblioteca de ejemplo y pulsa Export"></a>
  <a href="docs/screenshots/export-en.jpg"><img src="docs/screenshots/export-en.jpg" width="32%" alt="Marca solo This Mac y pulsa Start Export"></a><br>
  <sub>Biblioteca de ejemplo en macOS con datos de prueba e ilustraciones de Karto. Pulsa una imagen para ampliarla.</sub>
</p>

«Verified Playable» indica que se ha probado el juego en esa plataforma. «Profile Indexed» solo indica que existe una configuración.

## Juega en otro dispositivo

<details>
<summary><strong>Instala el juego en Android 10 o posterior</strong> · Mac o Windows</summary>

Si ya tienes la versión para ordenador, elige **… → Export…** para seleccionar otro dispositivo.

Necesitas un teléfono ARM64 con Android 10 o posterior y compatibilidad con Vulkan 1.1 y OpenGL ES 3.0.

1. Selecciona **Android Standalone APK** en Mac o **Android APK** en Windows. Conecta el teléfono por USB, activa la depuración USB, autoriza el equipo en el teléfono y selecciona **Install to Phone**.
2. Haz clic en **Start Export**. Para el primer APK, debes generar o importar una clave de firma y confirmar que has guardado una copia de seguridad. Usa la misma clave para las actualizaciones.
3. Confirma la instalación en el teléfono. Para compilar sin conectar el teléfono, elige **Export Files Only**. Si Karto genera también un archivo `.romfs`, consérvalo junto al APK.

Antes de desinstalar el juego, exporta la partida desde el menú de pausa y guarda una copia de seguridad en tu equipo.

</details>

<details>
<summary><strong>Instala el juego en iPhone o iPad</strong> · iOS o iPadOS 26 o posterior y un Mac</summary>

Si ya tienes la versión para ordenador, elige **… → Export…** para seleccionar otro dispositivo.

El dispositivo debe tener iOS o iPadOS 26 o posterior. En el Mac necesitas Xcode con el SDK de iOS 26 o posterior, XcodeGen y un certificado de firma de Apple Development.

1. Inicia sesión en **Xcode → Settings → Accounts** y configura la firma. Conecta el dispositivo, confirma que confías en el Mac y activa **Ajustes → Privacidad y seguridad → Modo de desarrollador** en el dispositivo.
2. En Karto, selecciona **iPhone / iPad → Install to Device**. Elige el dispositivo y el equipo de firma en **Signing Team**. Haz clic en **Start Export**.
3. Abre Karto en el dispositivo y selecciona un juego. Todos los juegos se abren desde la misma aplicación.

</details>

<details>
<summary><strong>Transfiere tu partida de Mac a Windows</strong> · Copia en .zip</summary>

Para pasar de un Mac a un PC con Windows, guarda la partida y sal del juego antes de empezar.

1. En el Mac, selecciona el juego y elige **… → Save Center → Back Up To…** para crear una copia. Pasa al PC el archivo `.zip` resultante.
2. En Windows, selecciona el mismo juego y elige **… → Save Center → Import External .zip**. Revisa el juego y los archivos en la vista previa y confirma la restauración.

<p align="center">
  <a href="docs/screenshots/saves-en.jpg"><img src="docs/screenshots/saves-en.jpg" width="540" alt="Pulsa Back Up To en Mac Saves"></a>
</p>

Karto guarda automáticamente una copia de la partida antes de sobrescribirla. Para volver al estado anterior, abre **Save Center** y elige en el historial la copia que se creó antes de la restauración.

</details>

---

<p align="center">
  <sub>Karto es un proyecto de código abierto sin fines comerciales. No incluye juegos, firmware ni claves.<br>
  <a href="https://github.com/wufulin/Karto/issues/new/choose">Informar de un problema</a> · <a href="SECURITY.md">Avisar en privado de un fallo de seguridad</a> · <a href="CONTRIBUTING.md">Contribuir</a> · <a href="LICENSE">MIT</a> · <a href="NOTICE">Créditos</a> · <a href="THIRD_PARTY_LICENSES.md">Licencias de terceros</a></sub>
</p>
