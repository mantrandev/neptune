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

codesign --force --sign "${NEPTUNE_SIGN_IDENTITY:--}" "$APP"
echo "$PWD/$APP"
