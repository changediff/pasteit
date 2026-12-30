#!/bin/bash
# Builds pasteit with SwiftPM and assembles an app bundle at build/pasteit.app.
#
#   ./scripts/build-app.sh                 # release build for this Mac's architecture
#   ./scripts/build-app.sh --universal     # release build for Intel and Apple Silicon
#   CONFIG=debug ./scripts/build-app.sh    # debug build
#
# The bundle is signed with the local identity from create-signing-identity.sh when
# there is one, and ad-hoc otherwise.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${CONFIG:-release}"
APP="$ROOT/build/pasteit.app"
ICON="$ROOT/Resources/AppIcon.icns"
SIGNING="$ROOT/.signing"
KEYCHAIN="$SIGNING/pasteit-signing.keychain-db"
IDENTITY="pasteit Local Signing"

case "${1:-}" in
  "") ARCHS=("$(uname -m)") ;;
  --universal) ARCHS=(x86_64 arm64) ;;
  *) echo "usage: $0 [--universal]" >&2; exit 2 ;;
esac

# One architecture per swift build. Given two at once, SwiftPM switches to xcbuild,
# which only Xcode has; so the slices are built separately and merged with lipo.
BINS=()
for arch in "${ARCHS[@]}"; do
  echo "▶ swift build ($CONFIG, $arch)"
  swift build -c "$CONFIG" --package-path "$ROOT" --product PasteIt --arch "$arch"
  BIN_DIR="$(swift build -c "$CONFIG" --package-path "$ROOT" --product PasteIt --arch "$arch" --show-bin-path)"
  BIN="$BIN_DIR/PasteIt"
  if [ ! -x "$BIN" ]; then
    echo "executable not found at $BIN" >&2
    exit 1
  fi
  BINS+=("$BIN")
done

if [ ! -f "$ICON" ]; then
  echo "▶ generating app icon"
  swift "$ROOT/scripts/make-icon.swift" "$ICON"
fi

echo "▶ assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# The executable takes the product's name inside the bundle (CFBundleExecutable).
if [ "${#BINS[@]}" -eq 1 ]; then
  cp "${BINS[0]}" "$APP/Contents/MacOS/pasteit"
else
  lipo -create -output "$APP/Contents/MacOS/pasteit" "${BINS[@]}"
fi
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
for lproj in "$ROOT"/Resources/*.lproj; do
  cp -R "$lproj" "$APP/Contents/Resources/"
done
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "▶ code signing"
if [ -f "$KEYCHAIN" ] && [ -f "$SIGNING/password" ]; then
  # A fixed local identity: macOS keeps pasteit's Accessibility permission across
  # builds. See create-signing-identity.sh.
  security unlock-keychain -p "$(cat "$SIGNING/password")" "$KEYCHAIN"
  case "$(security find-identity -v -p codesigning "$KEYCHAIN")" in
    *"$IDENTITY"*) ;;
    *)
      echo "The signing identity is not trusted for code signing, so codesign cannot use it." >&2
      echo "Delete $SIGNING and run ./scripts/create-signing-identity.sh again." >&2
      exit 1
      ;;
  esac
  # codesign looks for identities only in the keychains on the search list, so the
  # signing keychain joins it for this one command and leaves again, whatever happens.
  # The paths are handed back without the quotes the tool prints them with.
  SEARCH_LIST=()
  while IFS= read -r entry; do
    entry="${entry//\"/}"
    entry="${entry#"${entry%%[! ]*}"}"
    if [ -n "$entry" ]; then SEARCH_LIST+=("$entry"); fi
  done < <(security list-keychains -d user)
  restore_search_list() { security list-keychains -d user -s ${SEARCH_LIST[@]+"${SEARCH_LIST[@]}"} >/dev/null; }
  trap restore_search_list EXIT
  security list-keychains -d user -s "$KEYCHAIN" ${SEARCH_LIST[@]+"${SEARCH_LIST[@]}"}
  codesign --force --sign "$IDENTITY" --keychain "$KEYCHAIN" "$APP"
  restore_search_list
  trap - EXIT
  security lock-keychain "$KEYCHAIN"
else
  # Ad-hoc: a different identity after every build, so Accessibility access has to be
  # granted again each time.
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

echo "✓ built $APP"
