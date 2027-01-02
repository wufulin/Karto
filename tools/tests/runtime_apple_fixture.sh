#!/bin/bash
# Opt-in Apple packaging test. All build products go to a disposable directory.
# Requires an arm64 Mac, Xcode 26.6+ with Metal, XcodeGen, Python 3.12+ and fontTools.
set -euo pipefail
cd "$(dirname "$0")/../.."
PY=$(command -v python3)
FONT_PY=${FONT_PY:-$PY}
"$FONT_PY" -c 'import fontTools'
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
python3 -B tools/engine.py tree --out "$root/engine"
mkdir -p "$root"/{bin,home,code,tables,font,romfs}
git archive HEAD ios-shell frontend/Sources/KartoLauncher/Resources/Brand/KartoDockIcon.png | tar -xf - -C "$root"
for tool in clang clang++ ar make find sed awk getconf sh bash dsymutil cmp mkdir ln touch cat ranlib strip sort lipo arch uname basename head tail wc grep python3 ld swiftc xcrun xattr otool codesign plutil cp rm du cut xargs ls chmod which date dirname sips xcodegen xcodebuild env; do
    ln -s "$(command -v "$tool")" "$root/bin/$tool"
done
cd "$root"
export HOME="$root/home" PATH="$root/bin" KARTO_DATA_DIR="$root/data"
unset KARTO_REPO_ROOT PYTHONPATH
if command -v git || [[ -e engine/.git ]]; then exit 1; fi
# Real universal host and launcher. Only the inputs are synthetic. Never launch the app.
make -s -C engine/dm/host -j4 PYTHON="$PY" dmhost
printf fixture > code/main.patched.bin
printf '# test\n' > code/main.fixups.tsv
printf fixture > romfs/fixture.txt
printf fixture > font/nintendo_ext.ttf
"$PY" -I -B engine/dm/mac/pack_app.py "$root/Fixture.app" --host engine/dm/host/dmhost \
    --patched code --romfs romfs --msl '' --tables tables --font font \
    --title-id 0100000000000001 --name Fixture --bundle-id app.karto.fixture --sign -
codesign --verify --deep --strict --verbose=2 Fixture.app
lipo Fixture.app/Contents/MacOS/dmhost -verify_arch arm64

# A loadable arm64 test library exercises embedding without an installed app or device.
name=DmGame0100000000000001
fw="$root/$name.framework"
mkdir "$fw"
printf 'int fixture(void){return 0;}\n' | xcrun --sdk iphoneos clang -target arm64-apple-ios26.0 \
    -dynamiclib -install_name "@rpath/$name.framework/$name" -x c - -o "$fw/$name"
printf '{"title_id":"0100000000000001","loader":"FH"}' > "$fw/game.manifest.json"
"$PY" -I -B - "$fw" "$name" <<'PY'
from pathlib import Path
import plistlib
import sys
info = dict(CFBundleIdentifier="app.karto.fixture.framework", CFBundlePackageType="FMWK",
            CFBundleExecutable=sys.argv[2], CFBundleVersion="1", CFBundleShortVersionString="1.0")
(Path(sys.argv[1]) / "Info.plist").write_bytes(plistlib.dumps(info))
PY
export DM_PYTHON="$PY" FONT_PY DM_SHELL_PROJECT_DIR="$root/project" DM_TEAM_ID=0000000000
export KARTO_ENGINE_DIR="$root/engine" DM_BUNDLE_ID=app.karto.shell
export KARTO_SHELL_ICON="$root/frontend/Sources/KartoLauncher/Resources/Brand/KartoDockIcon.png"
unset DM_ENTITLEMENTS STD_FONT
/bin/bash ios-shell/build_shell.sh "$fw"
app="$root/project/DerivedData/Build/Products/Release-iphoneos/Karto.app"
lipo "$app/Karto" -verify_arch arm64
lipo "$app/Frameworks/$name.framework/$name" -verify_arch arm64
cmp "$fw/game.manifest.json" "$app/Frameworks/$name.framework/game.manifest.json"
echo "PASS: Git-free arm64 ad-hoc Mac package and unsigned iOS shell with a synthetic framework"
