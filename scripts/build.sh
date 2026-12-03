#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(uname -s)" == Darwin ]] || { echo 'This build requires macOS.' >&2; exit 1; }
ARCH="${ARCH:-arm64}"
[[ "$ARCH" == arm64 || "$ARCH" == x86_64 ]] || { echo 'Invalid architecture.' >&2; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
APP="$PWD/dist/SnapBatch.app"
DMG="$PWD/dist/SnapBatch-${VERSION}-${ARCH}.dmg"
rm -rf "$APP" "$DMG" "$PWD/dist/dmg-stage" "$PWD/dist/AppIcon.iconset"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$PWD/dist/AppIcon.iconset"
swift build -c release --arch "$ARCH" --product SnapBatch
BIN_DIR="$(swift build -c release --arch "$ARCH" --show-bin-path)"
install -m 755 "$BIN_DIR/SnapBatch" "$APP/Contents/MacOS/SnapBatch"
cp Resources/Info.plist "$APP/Contents/Info.plist"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Resources/AppIcon.png --out "dist/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" Resources/AppIcon.png --out "dist/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns dist/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
plutil -lint "$APP/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict --verbose=2 "$APP"
lipo -verify_arch "$ARCH" "$APP/Contents/MacOS/SnapBatch"
mkdir -p dist/dmg-stage
cp -R "$APP" dist/dmg-stage/
ln -s /Applications dist/dmg-stage/Applications
hdiutil create -volname SnapBatch -srcfolder dist/dmg-stage -ov -format UDZO "$DMG"
hdiutil verify "$DMG"
(cd dist && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
rm -rf dist/dmg-stage dist/AppIcon.iconset
printf '\nCreated %s\n' "$DMG"
