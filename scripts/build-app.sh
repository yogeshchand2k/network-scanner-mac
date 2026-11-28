#!/usr/bin/env bash
# Builds "Network Scanner.app" (release) into ./build with an ad-hoc signature only
# (no certificate, Developer ID or notarization).
#   ./scripts/build-app.sh                   # native architecture
#   ARCHS=universal ./scripts/build-app.sh   # arm64 + x86_64
#   ./scripts/build-app.sh --dmg             # also create build/NetworkScanner-<version>.dmg
#   ./scripts/build-app.sh --install         # also copy to /Applications and launch
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Network Scanner"
EXECUTABLE="NetworkScanner"
OUT="$ROOT/build"
APP="$OUT/$APP_NAME.app"
PLIST="$ROOT/Resources/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"

cd "$ROOT"

if [[ ! -f "$ROOT/Resources/AppIcon.icns" ]]; then
  swift "$ROOT/scripts/icon/make-icon.swift" "$ROOT/Resources"
fi

if [[ "${ARCHS:-native}" == "universal" ]]; then
  swift build -c release --arch arm64 --arch x86_64
  BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/$EXECUTABLE"
else
  swift build -c release
  BIN="$(swift build -c release --show-bin-path)/$EXECUTABLE"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXECUTABLE"
cp "$PLIST" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Ad-hoc signature only ("-" means no identity / no certificate).
codesign --force --deep --sign - "$APP"
codesign --verify --strict "$APP"
echo "Built: $APP (v$VERSION, ad-hoc signed)"

for arg in "$@"; do
  case "$arg" in
    --dmg)
      DMG="$OUT/NetworkScanner-$VERSION.dmg"
      STAGE="$(mktemp -d)"
      cp -R "$APP" "$STAGE/"
      ln -s /Applications "$STAGE/Applications"
      rm -f "$DMG"
      hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
      rm -rf "$STAGE"
      echo "Disk image: $DMG"
      ;;
    --install)
      rm -rf "/Applications/$APP_NAME.app"
      cp -R "$APP" /Applications/
      open "/Applications/$APP_NAME.app"
      echo "Installed and launched /Applications/$APP_NAME.app"
      ;;
  esac
done
