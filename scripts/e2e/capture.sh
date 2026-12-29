#!/bin/bash
# E2E: start the signed app with data and preferences of its own, copy five kinds of
# content, and see that each one lands in the history database.
#
#   ./scripts/e2e/capture.sh                        # build/pasteit.app
#   APP=/Applications/pasteit.app ./scripts/e2e/capture.sh
#   ./scripts/e2e/capture.sh --secure-input-skips   # with the secure input rule on
#
# The rule that keeps text out of the history while secure input is on is right while a
# password field has the keyboard, and a locked screen is the same thing to it. The run
# therefore turns the rule off in its own preferences unless asked not to; with the rule
# on, a locked screen shows text skipped and files and colours still recorded.
set -euo pipefail
. "$(dirname "$0")/common.sh"

e2e_begin capture
[ "${1:-}" = "--secure-input-skips" ] || e2e_pref skipTextInSecureInput -bool false
# Copy-only, so that the alert about missing Accessibility access is not in the way.
e2e_pref pasteDestination -string clipboard
e2e_launch
sleep 2.5
e2e_running || { echo "FAIL: pasteit is not running"; exit 1; }

MARK="$(date +%H%M%S)"
echo "pasteit e2e file content" > "$E2E_WORK/file.txt"
put() {  # <kind> <content…>: something new on the pasteboard, then time to record it
  local mode="$1"
  shift
  case "$mode" in
    text | link) printf '%s' "$*" | pbcopy ;;
    rtf | file | color) PB_MODE="$mode" PB_TEXT="$*" PB_PATH="$*" osascript -l JavaScript "$E2E_HELPER/pasteboard.js" >/dev/null ;;
  esac
  sleep 1.2
}
put text "pasteit e2e plain text $MARK"
put link "https://example.com/e2e/$MARK?q=1"
put rtf "pasteit e2e rich text $MARK"
put file "$E2E_WORK/file.txt"
put color
sleep 1.5

echo "--- items in the database, newest first:"
sqlite3 "$E2E_WORK/data/clipboard.sqlite" \
  "select id, kind, substr(replace(text, char(10), ' '), 1, 44), coalesce(source_name, '-') from items order by id desc;"
echo "--- pasteit log:"
e2e_print_log
e2e_quit
