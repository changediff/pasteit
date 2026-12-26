#!/bin/bash
# Builds ClipDeck with SwiftPM and assembles an app bundle at build/ClipDeck.app.
#
#   ./scripts/build-app.sh              # release build
#   CONFIG=debug ./scripts/build-app.sh # debug build
#
# The bundle is signed with the local identity from create-signing-identity.sh when
# there is one, and ad-hoc otherwise.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${CONFIG:-release}"
APP="$ROOT/build/ClipDeck.app"
ICON="$ROOT/Resources/AppIcon.icns"
SIGNING="$ROOT/.signing"

echo "▶ swift build ($CONFIG)"
swift build -c "$CONFIG" --package-path "$ROOT" --product ClipDeck
BIN_DIR="$(swift build -c "$CONFIG" --package-path "$ROOT" --show-bin-path)"
BIN="$BIN_DIR/ClipDeck"
if [ ! -x "$BIN" ]; then
  echo "executable not found at $BIN" >&2
  exit 1
fi

if [ ! -f "$ICON" ]; then
  echo "▶ generating app icon"
  swift "$ROOT/scripts/make-icon.swift" "$ICON"
fi

echo "▶ assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ClipDeck"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
for lproj in "$ROOT"/Resources/*.lproj; do
  cp -R "$lproj" "$APP/Contents/Resources/"
done
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▶ code signing"
if [ -f "$SIGNING/clipdeck-signing.keychain-db" ] && [ -f "$SIGNING/password" ]; then
  # A fixed local identity: macOS keeps ClipDeck's Accessibility permission across
  # builds. See create-signing-identity.sh.
  security unlock-keychain -p "$(cat "$SIGNING/password")" "$SIGNING/clipdeck-signing.keychain-db"
  codesign --force --sign "ClipDeck Local Signing" --keychain "$SIGNING/clipdeck-signing.keychain-db" "$APP"
else
  # Ad-hoc: a different identity after every build, so Accessibility access has to be
  # granted again each time.
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

echo "✓ built $APP"
