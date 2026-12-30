#!/bin/bash
# Builds the universal app and puts the release archive and its checksum into
# build/release/.
#
#   ./scripts/package-release.sh              # version from Resources/Info.plist
#   VERSION=1.0.1 ./scripts/package-release.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/pasteit.app"
OUT="$ROOT/build/release"
VERSION="${VERSION:-$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ROOT/Resources/Info.plist")}"
ARCHIVE="$OUT/pasteit-$VERSION-macos-universal.zip"

"$ROOT/scripts/build-app.sh" --universal
lipo "$APP/Contents/MacOS/pasteit" -verify_arch x86_64 arm64

mkdir -p "$OUT"
rm -f "$ARCHIVE" "$OUT/SHA256SUMS"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ARCHIVE"
(cd "$OUT" && shasum -a 256 "$(basename "$ARCHIVE")" > SHA256SUMS && cat SHA256SUMS)
echo "✓ packaged $ARCHIVE"
