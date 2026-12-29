#!/bin/bash
# Creates the local code-signing identity pasteit is signed with. Run it once:
#
#   ./scripts/create-signing-identity.sh                # trusts the certificate for the
#                                                      # whole system; sudo asks for a password
#   ./scripts/create-signing-identity.sh --user-trust  # trusts it for this user only;
#                                                      # macOS shows its own password dialog
#
# An ad-hoc signature is different after every build, so macOS forgets pasteit's
# Accessibility permission each time and direct paste stops working. A self-signed
# certificate keeps the identity stable across builds.
#
# The certificate lives in its own keychain under .signing/, with a random password
# stored next to it: builds then need no keychain prompt, and nothing is added to the
# login keychain. The keychain stays off the search list; build-app.sh puts it on for
# the moment it signs. codesign uses a self-signed certificate only once it is trusted
# for code signing — the one step that needs a password, which is why it is here.
#
# To undo: `security remove-trusted-cert -d .signing/certificate.pem` (without -d after
# --user-trust), then delete .signing/. The next build falls back to an ad-hoc signature.
#
# Works with the openssl that comes with macOS. Set OPENSSL to use another one.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$ROOT/.signing"
NAME="pasteit Local Signing"
KEYCHAIN="$DIR/pasteit-signing.keychain-db"
TRUST_SCOPE="-d"
case "${1:-}" in
  "") ;;
  --user-trust) TRUST_SCOPE="" ;;
  *) echo "usage: $0 [--user-trust]" >&2; exit 2 ;;
esac

# macOS's `security import` reads the traditional PKCS#12 encryption, which is what
# `pkcs12 -legacy` asks OpenSSL 3 and later for. The openssl that comes with macOS is
# LibreSSL: it has no such option because the traditional encryption is all it has.
OPENSSL_BIN="${OPENSSL:-$(command -v openssl || true)}"
if [ -z "$OPENSSL_BIN" ] || [ ! -x "$OPENSSL_BIN" ]; then
  echo "openssl is needed to create the certificate: install it, or set OPENSSL=/path/to/openssl." >&2
  exit 1
fi
PKCS12_OPTIONS=""
case "$("$OPENSSL_BIN" pkcs12 -help 2>&1 || true)" in
  *-legacy*) PKCS12_OPTIONS="-legacy" ;;
esac

is_trusted() {
  security unlock-keychain -p "$(cat "$DIR/password")" "$KEYCHAIN" 2>/dev/null &&
    security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null | grep -q "$NAME"
}

if [ -f "$KEYCHAIN" ]; then
  if ! is_trusted; then
    echo "The identity in $KEYCHAIN exists but is not trusted for code signing, so codesign" >&2
    echo "cannot use it: the step that asks for a password did not complete. Delete $DIR and" >&2
    echo "run this script again." >&2
    exit 1
  fi
  echo "signing identity already exists: $KEYCHAIN"
  exit 0
fi

umask 077
mkdir -p "$DIR"
PASSWORD="$("$OPENSSL_BIN" rand -hex 24)"
printf '%s' "$PASSWORD" > "$DIR/password"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
"$OPENSSL_BIN" req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$NAME" \
  -addext "basicConstraints=critical,CA:false" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning" \
  -keyout "$WORK/key.pem" -out "$DIR/certificate.pem"
# macOS's `security import` reads the traditional PKCS#12 encryption.
# shellcheck disable=SC2086
"$OPENSSL_BIN" pkcs12 -export $PKCS12_OPTIONS -inkey "$WORK/key.pem" -in "$DIR/certificate.pem" \
  -out "$WORK/identity.p12" -passout "pass:$PASSWORD"

# `create-keychain` puts the new keychain in the search list; take it back out so that
# only the build script looks at it. The paths are handed back without the quotes the
# tool prints them with.
SEARCH_LIST=()
while IFS= read -r entry; do
  entry="${entry//\"/}"
  entry="${entry#"${entry%%[! ]*}"}"
  if [ -n "$entry" ]; then SEARCH_LIST+=("$entry"); fi
done < <(security list-keychains -d user)

security create-keychain -p "$PASSWORD" "$KEYCHAIN"
security set-keychain-settings "$KEYCHAIN"  # never lock on idle or sleep
security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASSWORD" -T /usr/bin/codesign -T /usr/bin/security
# Let Apple's signing tool use the key without a prompt.
security set-key-partition-list -S apple-tool:,apple: -s -k "$PASSWORD" "$KEYCHAIN"
security list-keychains -d user -s ${SEARCH_LIST[@]+"${SEARCH_LIST[@]}"}

# Without this the identity shows as CSSMERR_TP_NOT_TRUSTED and codesign reports that it
# cannot be found, however it is named.
if [ -n "$TRUST_SCOPE" ]; then
  sudo security add-trusted-cert "$TRUST_SCOPE" -r trustRoot -p codeSign -k "$KEYCHAIN" "$DIR/certificate.pem"
else
  security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$DIR/certificate.pem"
fi

security find-identity -v -p codesigning "$KEYCHAIN"
security lock-keychain "$KEYCHAIN"
echo "✓ created $KEYCHAIN"
