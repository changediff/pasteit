#!/bin/bash
# Gives a Mac that has only the Command Line Tools and a swift.org toolchain the
# Xcode-shaped developer directory that xcrun, SwiftPM and the compiler look for.
# With it in DEVELOPER_DIR, `swift build`, `swift test` and the compiler in a package
# work as on a machine with Xcode. Xcode projects do not; neither does XCTest.
#
#   ./scripts/dev-shim/setup.sh                    # /opt/pasteit-dev (needs sudo)
#   sudo ./scripts/dev-shim/setup.sh
#   ./scripts/dev-shim/setup.sh ~/Developer        # anywhere else, no sudo
#
# Afterwards put the printed line in ~/.zshenv. See HANDOFF.md for the rest of the
# setup: this needs the Command Line Tools, and a toolchain from swift.org that runs on
# the macOS version at hand — the newest one does not necessarily.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CLT=/Library/Developer/CommandLineTools
TOOLCHAINS=/Library/Developer/Toolchains
INSTALL="${1:-/opt/pasteit-dev}"
APP="$INSTALL/XcodeShim.app"
DEV="$APP/Contents/Developer"
PLATFORM="$DEV/Platforms/MacOSX.platform"
SDK="$CLT/SDKs/MacOSX.sdk"

if [ ! -x "$CLT/usr/bin/clang" ] || [ ! -d "$SDK" ]; then
  echo "The Command Line Tools are not installed: xcode-select --install" >&2
  exit 1
fi

runs_here() { "$1/usr/bin/swift-package" --version >/dev/null 2>&1; }
# The newest toolchain whose SwiftPM runs on this macOS. A toolchain built for a newer
# system starts its binaries with a dyld error, so asking it for its version tells.
TOOLCHAIN="${TOOLCHAIN:-}"
if [ -z "$TOOLCHAIN" ]; then
  for candidate in $(ls -d "$TOOLCHAINS"/swift-[0-9]*-RELEASE.xctoolchain 2>/dev/null | sort -rV); do
    if runs_here "$candidate" 2>/dev/null; then
      TOOLCHAIN="$(basename "$candidate")"
      break
    fi
    echo "skipping $(basename "$candidate"): its SwiftPM does not run on $(sw_vers -productVersion)" >&2
  done
fi
[ -d "$TOOLCHAINS/$TOOLCHAIN" ] || { echo "No usable toolchain in $TOOLCHAINS: set TOOLCHAIN=<name>, or install one from swift.org" >&2; exit 1; }

plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$2" 2>/dev/null || echo "${3:-unknown}"; }
sdk_setting() { plist "SupportedTargets:macosx:$1" "$SDK/SDKSettings.plist" "${2:-}"; }
SDK_VERSION="$(plist Version "$SDK/SDKSettings.plist")"
# A list prints one item per line between "Array {" and "}".
TARGETS="$(sdk_setting ValidDeploymentTargets | sed -n '/^Array {/,/^}/p' | sed '1d;$d' | tr -d ' \t' | tr '\n' ' ' | sed 's/ $//')"
CLT_BUILD="$(pkgutil --pkg-info com.apple.pkg.CLTools_Executables 2>/dev/null | awk '$1 == "version:" {print $2}' | cut -d. -f1-5)"
CLT_VERSION="$(echo "$CLT_BUILD" | cut -d. -f1-3)"
[ -n "$CLT_VERSION" ] || { CLT_VERSION=15.0; CLT_BUILD=15.0.0.1; }

link() { ln -sfn "$2" "$1"; }
mkdir -p "$APP/Contents" "$DEV/Applications" "$DEV/usr/bin" "$DEV/Toolchains" \
  "$PLATFORM/Developer/SDKs" "$PLATFORM/Developer/Library" "$PLATFORM/Developer/usr"
link "$DEV/Library" "$CLT/Library"
link "$DEV/usr/lib" "$CLT/usr/lib"
link "$DEV/usr/libexec" "$CLT/usr/libexec"
link "$DEV/usr/share" "$CLT/usr/share"
link "$PLATFORM/Developer/Library/Frameworks" "$CLT/Library/Frameworks"
link "$PLATFORM/Developer/Library/PrivateFrameworks" "$CLT/Library/PrivateFrameworks"
link "$PLATFORM/Developer/usr/lib" "$CLT/usr/lib"
for each in "$CLT"/SDKs/*.sdk; do link "$PLATFORM/Developer/SDKs/$(basename "$each")" "$each"; done
link "$DEV/Toolchains/XcodeDefault.xctoolchain" "$TOOLCHAINS/$TOOLCHAIN"
# The two tools this folder carries itself replace the Command Line Tools' ones.
for each in "$CLT"/usr/bin/*; do
  case "$(basename "$each")" in ld | xcodebuild) continue ;; esac
  link "$DEV/usr/bin/$(basename "$each")" "$each"
done
install -m 755 "$HERE/xcodebuild" "$HERE/ld" "$DEV/usr/bin/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>com.apple.dt.Xcode</string>
	<key>CFBundleName</key>
	<string>XcodeShim</string>
	<key>CFBundleShortVersionString</key>
	<string>${CLT_VERSION}</string>
	<key>CFBundleVersion</key>
	<string>${CLT_BUILD}</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
</dict>
</plist>
PLIST
sed -e "s/@SDK_VERSION@/$SDK_VERSION/g" -e "s/@TARGETS@/$TARGETS/g" -e "s/@MINIMUM@/$(sdk_setting MinimumDeploymentTarget 10.13)/g" \
  "$HERE/MacOSX.platform-Info.plist" > "$PLATFORM/Info.plist"

echo "✓ $APP"
echo "  Command Line Tools $CLT_VERSION (SDK $SDK_VERSION), toolchain $TOOLCHAIN"
echo "Put this in ~/.zshenv:"
echo "  export DEVELOPER_DIR=$DEV"
