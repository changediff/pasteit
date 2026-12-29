#!/bin/bash
# E2E: one scenario of the direct paste flow, against the paste probe from
# scripts/paste-probe/, with a verdict.
#
#   ./scripts/e2e/paste-probe.sh paste                   # clean paste
#   ./scripts/e2e/paste-probe.sh paste-shortcut          # panel opened by the real ⇧⌘V
#   ./scripts/e2e/paste-probe.sh paste-dismiss           # panel closed like Esc
#   ./scripts/e2e/paste-probe.sh paste-dismiss-shortcut
#   ./scripts/e2e/paste-probe.sh copy-shortcut           # the same with copy-only selected,
#                                                        # which needs no Accessibility access
#
# What has to hold at the end:
#   paste…      the probe's log shows a ⌘V and the text arriving
#   …-dismiss   it shows no ⌘V, and keyboard focus back with the probe
#   copy…       the clipboard holds the entry
#   …-shortcut  and pasteit's log shows that the panel was opened
#
# Needs pasteit to have Accessibility access (except for the copy variants), an unlocked
# screen, and the paste probe built: ./scripts/paste-probe/build.sh. Another tool
# answering ⇧⌘V makes the "conflict" cases of HANDOFF.md section 7.
#
# pasteit starts first: it records only what is copied after it starts, so the probe's
# copy is then the newest entry. Just before the paste, something pasteit must not
# record goes onto the clipboard; a copy-only paste is what puts the entry back.
set -euo pipefail
. "$(dirname "$0")/common.sh"

VARIANT="${1:-paste}"
case "$VARIANT" in
  paste | paste-shortcut | paste-dismiss | paste-dismiss-shortcut) ;;
  copy | copy-shortcut | copy-dismiss | copy-dismiss-shortcut) ;;
  *) echo "usage: $0 [paste|copy][-shortcut][-dismiss]" >&2; exit 2 ;;
esac

e2e_begin "probe-$VARIANT"
PROBE="$E2E_ROOT/build/PasteProbe.app"
[ -d "$PROBE" ] || { echo "no probe at $PROBE: run ./scripts/paste-probe/build.sh first" >&2; exit 1; }
case "$VARIANT" in copy*) e2e_pref pasteDestination -string clipboard ;; esac
ARGS=(--paste-probe)
case "$VARIANT" in *-shortcut) ARGS+=(--paste-probe-shortcut) ;; esac
case "$VARIANT" in *-dismiss*) ARGS+=(--paste-probe-dismiss) ;; esac

e2e_launch "${ARGS[@]}"
sleep 1
# `open` is what brings the probe to the front reliably; pasteit pastes only there.
open -n "$PROBE" --args --log "$E2E_WORK/probe.log" --copy "probe $VARIANT" --life 14
sleep 2.5
PB_MODE=junk PB_TEXT="overwritten, $VARIANT" osascript -l JavaScript "$E2E_HELPER/pasteboard.js" >/dev/null
sleep 7
NOW="$(pbpaste 2>/dev/null || true)"

echo "--- probe log:"
cat "$E2E_WORK/probe.log" || true
echo "--- pasteit log:"
e2e_print_log
echo "--- clipboard now: ${NOW:-<nothing readable as text>}"
echo "--- history: $(sqlite3 "$E2E_WORK/data/clipboard.sqlite" 'select count(*) from items' 2>/dev/null || echo 'no database') item(s)"
pkill -f "$PROBE/Contents/MacOS/PasteProbe" 2>/dev/null || true
e2e_quit

# The verdict. The raw logs are what is checked; what was printed above is trimmed.
PROBE_LOG="$E2E_WORK/probe.log"
PASTEIT_LOG="$E2E_WORK/log.txt"
problems=()
case "$VARIANT" in
*dismiss*)
  grep -q "⌘V" "$PROBE_LOG" && problems+=("a ⌘V reached the probe although the panel was only closed")
  focus="$(grep 'keyboard focus' "$PROBE_LOG" | tail -1 | sed -E 's/^.*s  //')"
  [ "$focus" = "got keyboard focus" ] || problems+=("keyboard focus did not return to the probe (last: ${focus:-nothing})")
  ;;
copy*)
  [ "$NOW" = "probe $VARIANT" ] || problems+=("the clipboard does not hold the entry: ${NOW:-<nothing>}")
  ;;
*)
  grep -q "⌘V down" "$PROBE_LOG" || problems+=("no ⌘V reached the probe")
  grep -q "pasted [0-9]* characters" "$PROBE_LOG" || problems+=("no text arrived in the probe")
  ;;
esac
case "$VARIANT" in
*-shortcut) grep -q "Panel shown" "$PASTEIT_LOG" || problems+=("the shortcut did not open the panel") ;;
esac
if [ "${#problems[@]}" -gt 0 ]; then
  for each in "${problems[@]}"; do echo "✗ $each"; done
  echo "RESULT: FAIL ($VARIANT)"
  exit 1
fi
echo "RESULT: PASS ($VARIANT)"
