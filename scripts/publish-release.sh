#!/bin/bash
# Publishes a packaged release of pasteit on GitHub.
#
#   ./scripts/publish-release.sh              # create the release and upload the assets
#   ./scripts/publish-release.sh --check      # show what would be sent, send nothing
#
# Run package-release.sh first. The version comes from Resources/Info.plist and the
# release notes from RELEASE_NOTES.md at the root of the repository; the tag is
# expected to be pushed already.
#
# Needs a token for changediff/pasteit with Contents: read and write in
# ~/.pasteit-release-token. The file is deleted after a successful publish.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
API="https://api.github.com/repos/changediff/pasteit"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
TAG="v$VERSION"
TITLE="pasteit $VERSION"
OUT="$ROOT/build/release"
ASSETS=("pasteit-$VERSION-macos-universal.zip" "SHA256SUMS")
TOKEN_FILE="$HOME/.pasteit-release-token"

for asset in "${ASSETS[@]}"; do
  [ -f "$OUT/$asset" ] || { echo "missing $OUT/$asset, run scripts/package-release.sh first" >&2; exit 1; }
done
PAYLOAD="$(python3 -I - "$TAG" "$TITLE" "$ROOT/RELEASE_NOTES.md" <<'EOF'
import json, sys
tag, title, notes = sys.argv[1:4]
with open(notes, encoding="utf-8") as handle:
    body = handle.read()
print(json.dumps({"tag_name": tag, "name": title, "body": body, "draft": False, "prerelease": False}, ensure_ascii=False))
EOF
)"
if [ "${1:-}" = "--check" ]; then
  printf 'POST %s/releases\n' "$API"
  printf '%s\n' "$PAYLOAD" | cut -c1-260
  echo "…"
  echo "tag $TAG -> $(git -C "$ROOT" rev-parse --short "$TAG^{commit}") (local)"
  for asset in "${ASSETS[@]}"; do shasum -a 256 "$OUT/$asset"; done
  exit 0
fi
[ -f "$TOKEN_FILE" ] || { echo "no token at $TOKEN_FILE" >&2; exit 1; }

# The token goes to curl through a private file, not through the command line.
HEADERS="$(mktemp)"
trap 'rm -f "$HEADERS"' EXIT
chmod 600 "$HEADERS"
printf 'Authorization: Bearer %s\n' "$(tr -d ' \t\r\n' < "$TOKEN_FILE")" > "$HEADERS"
api() { curl -sS -m 180 -H "@$HEADERS" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" "$@"; }
field() { python3 -I -c "import json, sys; print(json.load(sys.stdin).get('$1', ''))"; }

# On a tag that does not exist GitHub would create it on the default branch, which does
# not carry this code, so the tag on GitHub has to be the local one.
REMOTE_TAG="$(api "$API/git/ref/tags/$TAG" | python3 -I -c 'import json, sys; print(json.load(sys.stdin).get("object", {}).get("sha", ""))')"
[ "$REMOTE_TAG" = "$(git -C "$ROOT" rev-parse "$TAG^{tag}")" ] || {
  echo "tag $TAG on GitHub is not the local one (or is not there); push it first" >&2
  exit 1
}

# A release for the tag may exist from an earlier attempt; its notes are then replaced
# and the assets added again.
RELEASE_ID="$(api "$API/releases/tags/$TAG" | field id)"
if [ -z "$RELEASE_ID" ]; then
  echo "creating the release"
  RESPONSE="$(api -X POST "$API/releases" -H "Content-Type: application/json" --data-binary "$PAYLOAD")"
else
  echo "the release already exists (id $RELEASE_ID)"
  RESPONSE="$(api -X PATCH "$API/releases/$RELEASE_ID" -H "Content-Type: application/json" --data-binary "$PAYLOAD")"
fi
RELEASE_ID="$(printf '%s' "$RESPONSE" | field id)"
if [ -z "$RELEASE_ID" ]; then
  echo "GitHub did not accept the release:" >&2
  printf '%s\n' "$RESPONSE" >&2
  exit 1
fi
UPLOAD_URL="$(printf '%s' "$RESPONSE" | python3 -I -c 'import json, sys; print(json.load(sys.stdin)["upload_url"].split("{")[0])')"
for asset in "${ASSETS[@]}"; do
  echo "uploading $asset"
  api -X POST "$UPLOAD_URL?name=$asset" -H "Content-Type: application/octet-stream" --data-binary "@$OUT/$asset" | field state | sed 's/^/  -> /'
done
rm -f "$TOKEN_FILE"
echo "published: $(printf '%s' "$RESPONSE" | field html_url)"
