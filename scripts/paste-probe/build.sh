#!/bin/bash
# Builds the paste probe target at build/PasteProbe.app:
#
#   ./scripts/paste-probe/build.sh
#   open -n build/PasteProbe.app --args --log /tmp/paste-probe.log --copy probe --life 30
#
# It has to be an app bundle and be launched through `open`: that is what reliably
# brings it to the front, and ClipDeck's --paste-probe mode only pastes into it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP="$ROOT/build/PasteProbe.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -o "$APP/Contents/MacOS/PasteProbe" "$ROOT/scripts/paste-probe/main.swift"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>PasteProbe</string>
	<key>CFBundleIdentifier</key>
	<string>local.clipdeck.paste-probe</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>PasteProbe</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP" 2>/dev/null
echo "✓ built $APP"
