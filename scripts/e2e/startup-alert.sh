#!/bin/bash
# E2E: with direct paste selected and no Accessibility access, pasteit must say so when
# it starts, instead of failing silently at the first paste.
#
#   ./scripts/e2e/startup-alert.sh
#   APP=/Applications/pasteit.app ./scripts/e2e/startup-alert.sh
#
# Direct paste is the default, so nothing is set. The alert is recognised by the windows
# the instance has: the status item, the panel it keeps off screen until needed, and one
# more on screen. Nothing is clicked — the first button opens System Settings.
set -euo pipefail
. "$(dirname "$0")/common.sh"

windows() { WIN_PATTERN=pasteit osascript -l JavaScript "$E2E_HELPER/windows.js" | cut -c1-120; }

e2e_begin startup-alert
e2e_launch
sleep 3
e2e_running || { echo "FAIL: pasteit is not running"; exit 1; }
echo "--- windows:"
windows
echo "--- pasteit in the privacy database (auth_value 0 = not allowed):"
if sudo -n true 2>/dev/null; then
  sudo sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" \
    "select service, client, auth_value from access where client like '%pasteit%';" || true
else
  echo "(reading it needs sudo; skipped)"
fi
echo "--- pasteit log:"
e2e_print_log
e2e_quit
