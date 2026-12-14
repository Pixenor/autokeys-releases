#!/bin/bash
# Builds Pixenor Automate for macOS (runs on a Mac, used by .github/workflows/mac.yml).
#   mac/build.sh <version> <arm64|x64> <out-dir>
# Input: mac/builds/<version>/app.asar.zip (the same app as on Windows), mac/helper/akhelper.swift,
# mac/icon.png. Output: <out-dir>/Pixenor-Automate-<version>-mac-<arch>.dmg (to install) and .zip
# (for the in-app updater).
set -euo pipefail
VER="$1"; ARCH="$2"; OUT="$3"
ELECTRON=45.6.2
NAME="Pixenor Automate"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
mkdir -p "$OUT"

# 1) The native helper, for this processor.
TARGET=$([ "$ARCH" = arm64 ] && echo arm64-apple-macos12 || echo x86_64-apple-macos12)
swiftc -O -target "$TARGET" "$HERE/helper/akhelper.swift" -o "$WORK/akhelper"

# 2) App icon (.icns) from the 512 px PNG.
mkdir -p "$WORK/icon.iconset"
for s in 16 32 64 128 256 512; do
  sips -z $s $s "$HERE/icon.png" --out "$WORK/icon.iconset/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2)); [ $d -le 512 ] && sips -z $d $d "$HERE/icon.png" --out "$WORK/icon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$WORK/icon.iconset" -o "$WORK/icon.icns"

# 3) Electron + our app.asar.
unzip -q -o "$HERE/builds/$VER/app.asar.zip" -d "$WORK/asar"
mkdir -p "$WORK/empty" && echo '{"name":"pixenor-autokeys","version":"'"$VER"'"}' > "$WORK/empty/package.json"
npx -y @electron/packager@18 "$WORK/empty" "$NAME" --platform=darwin --arch="$ARCH" --electron-version=$ELECTRON \
  --prebuilt-asar="$WORK/asar/app.asar" --icon="$WORK/icon.icns" --app-bundle-id=com.pixenor.automate \
  --app-version="$VER" --build-version="$VER" --app-category-type=public.app-category.productivity \
  --extend-info="$HERE/Info.extra.plist" --out="$WORK/out" --overwrite
APP="$WORK/out/$NAME-darwin-$ARCH/$NAME.app"
cp "$WORK/akhelper" "$APP/Contents/MacOS/akhelper"
chmod 755 "$APP/Contents/MacOS/akhelper"

# 4) Ad-hoc signature (no Apple Developer ID): Apple Silicon needs every program signed.
codesign --force --sign - "$APP/Contents/MacOS/akhelper"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

# 5) The .dmg (drag to Applications) and the .zip for updates.
mkdir -p "$WORK/dmg"
ditto "$APP" "$WORK/dmg/$NAME.app"
ln -s /Applications "$WORK/dmg/Applications"
cp "$HERE/Open me first.txt" "$WORK/dmg/" 2>/dev/null || true
hdiutil create -volname "$NAME" -srcfolder "$WORK/dmg" -ov -format UDZO "$OUT/Pixenor-Automate-$VER-mac-$ARCH.dmg" >/dev/null
ditto -c -k --keepParent "$APP" "$OUT/Pixenor-Automate-$VER-mac-$ARCH.zip"
ditto "$APP" "$OUT/app-$ARCH/$NAME.app"
ls -la "$OUT"
