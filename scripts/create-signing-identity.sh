#!/bin/bash
# Creates the local code-signing identity ClipDeck is signed with. Run it once:
#
#   ./scripts/create-signing-identity.sh
#
# An ad-hoc signature is different after every build, so macOS forgets ClipDeck's
# Accessibility permission each time and direct paste stops working. A self-signed
# certificate keeps the identity stable across builds.
#
# The certificate lives in its own keychain under .signing/, with a random password
# stored next to it: builds then need no keychain prompt, and nothing is added to the
# login keychain or to the keychain search list. Delete .signing/ to undo — the next
# build falls back to an ad-hoc signature.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$ROOT/.signing"
NAME="ClipDeck Local Signing"
KEYCHAIN="$DIR/clipdeck-signing.keychain-db"

if [ -f "$KEYCHAIN" ]; then
  echo "signing identity already exists: $KEYCHAIN"
  exit 0
fi
case "$(openssl version 2>/dev/null)" in
  "") echo "openssl is needed to create the certificate (brew install openssl)" >&2; exit 1 ;;
esac

umask 077
mkdir -p "$DIR"
PASSWORD="$(openssl rand -hex 24)"
printf '%s' "$PASSWORD" > "$DIR/password"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$NAME" \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem"
# macOS's `security import` reads the traditional PKCS#12 encryption.
openssl pkcs12 -export -legacy -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -out "$WORK/identity.p12" -passout "pass:$PASSWORD"

# `create-keychain` puts the new keychain in the search list; take it back out so only
# the build script looks at it.
SEARCH_LIST="$(security list-keychains -d user | tr -d ' \t')"

security create-keychain -p "$PASSWORD" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN"  # never lock on idle or sleep
security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASSWORD" -T /usr/bin/codesign -T /usr/bin/security
# Let Apple's signing tool use the key without a prompt.
security set-key-partition-list -S apple-tool:,apple: -s -k "$PASSWORD" "$KEYCHAIN"

if security list-keychains -d user | tr -d ' \t' | grep -qx "$KEYCHAIN"; then
  RESTORED="$(security list-keychains -d user | tr -d ' \t' | grep -vx "$KEYCHAIN" | sed 's/.*/"&"/' | tr '\n' ' ')"
  # shellcheck disable=SC2086
  security list-keychains -d user -s $RESTORED
fi

security find-identity -v -p codesigning "$KEYCHAIN"
echo "✓ created $KEYCHAIN"
