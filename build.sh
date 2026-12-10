#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/Neptune.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Neptune "$APP/Contents/MacOS/Neptune"
cp Resources/Info.plist "$APP/Contents/Info.plist"

if [ ! -f Resources/AppIcon.icns ]; then
  TMP="$(mktemp -d)"
  swift scripts/make_icon.swift "$TMP/icon.png"
  SET="$TMP/AppIcon.iconset"
  mkdir -p "$SET"
  for S in 16 32 128 256 512; do
    sips -z "$S" "$S" "$TMP/icon.png" --out "$SET/icon_${S}x${S}.png" >/dev/null
    D=$((S * 2))
    sips -z "$D" "$D" "$TMP/icon.png" --out "$SET/icon_${S}x${S}@2x.png" >/dev/null
  done
  iconutil -c icns "$SET" -o Resources/AppIcon.icns
  rm -rf "$TMP"
fi
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

IDENTITY="${NEPTUNE_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ] && [ -f .sign-identity ]; then
  IDENTITY="$(tr -d '[:space:]' < .sign-identity)"
fi
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')"
fi
if [ -z "$IDENTITY" ]; then
  echo "warning: no Apple Development identity found, signing ad-hoc; macOS will ask for permissions again after every build" >&2
  IDENTITY="-"
fi
codesign --force --sign "$IDENTITY" "$APP"

DMG="build/Neptune.dmg"
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname Neptune -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"

echo "$PWD/$APP"
echo "$PWD/$DMG"
