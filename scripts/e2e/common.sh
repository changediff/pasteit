# Shared by the end-to-end scripts in this folder: a pasteit instance with data and
# preferences of its own, a log of what it says, and the cleanup afterwards.
#
#   APP=/Applications/pasteit.app   bundle to launch (default: build/pasteit.app)
#   KEEP=1                         leave the run's files and preferences in place
#
# The scripts are run with bash and expect the screen to be unlocked: a locked one has
# loginwindow holding secure input, and no application can be brought to the front.

e2e_begin() {  # <run-name>
  E2E_NAME="$1"
  E2E_WORK="${TMPDIR:-/tmp}/pasteit-e2e/$1"
  E2E_SUITE="com.pasteit.e2e.$1"
  E2E_HELPER="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  E2E_ROOT="$(cd "$E2E_HELPER/../.." && pwd)"
  E2E_APP="${APP:-$E2E_ROOT/build/pasteit.app}"
  if [ ! -d "$E2E_APP" ]; then
    echo "no bundle at $E2E_APP: run ./scripts/build-app.sh first, or set APP" >&2
    exit 1
  fi
  rm -rf "$E2E_WORK"
  mkdir -p "$E2E_WORK"
  defaults delete "$E2E_SUITE" >/dev/null 2>&1 || true
  /usr/bin/log stream --level debug --style compact --predicate 'subsystem == "com.pasteit.mac"' > "$E2E_WORK/log.txt" 2>&1 &
  E2E_LOG_PID=$!
  trap e2e_end EXIT
  sleep 1
  local pid
  pid="$(ioreg -n Root -d1 | sed -nE 's/.*kCGSSessionSecureInputPID"=([0-9]+).*/\1/p' | head -1)"
  if [ -n "$pid" ]; then
    echo "screen locked: $(ps -p "$pid" -o comm= | sed 's|.*/||') holds secure input"
  fi
}

# Preferences of the run, not the user's.
e2e_defaults() { defaults "$@" >/dev/null; }
e2e_pref() { e2e_defaults write "$E2E_SUITE" "$@"; }

# Starts the instance. Anything given is appended to the isolating arguments.
e2e_launch() { open -n "$E2E_APP" --args --data-dir "$E2E_WORK/data" --defaults-suite "$E2E_SUITE" "$@"; }

e2e_running() { pgrep -f "MacOS/pasteit --data-dir $E2E_WORK/data" >/dev/null; }

# Only a running instance is told to quit: asking an app that is not running would
# launch it, without the arguments that keep it away from the user's real data. The
# request is not waited for beyond a few seconds: macOS may first want to ask whether
# this terminal may automate pasteit, and nobody may be at the screen; a modal alert
# ignores it anyway. Whatever is left gets TERM.
e2e_quit() {
  local request
  if e2e_running; then
    osascript -e "tell application \"$E2E_APP\" to quit" >/dev/null 2>&1 &
    request=$!
    for _ in 1 2 3 4 5; do
      e2e_running || break
      sleep 1
    done
    kill "$request" 2>/dev/null || true
    wait "$request" 2>/dev/null || true
  fi
  if e2e_running; then
    pkill -TERM -f "MacOS/pasteit --data-dir $E2E_WORK/data" || true
    sleep 1
  fi
  echo "pasteit running: $(pgrep -f 'Contents/MacOS/pasteit --data-dir' | wc -l | tr -d ' ')"
}

e2e_print_log() {  # what pasteit said, without the log's own prefix
  sed -E 's/^.*\[com.pasteit.mac[^]]*\] //' "$E2E_WORK/log.txt" | grep -v -E "^(Filtering|Timestamp)" | cut -c1-190 | head -40 || true
}

e2e_end() {
  { kill "${E2E_LOG_PID:-0}" 2>/dev/null && wait "${E2E_LOG_PID:-0}" 2>/dev/null; } 2>/dev/null || true
  [ "${KEEP:-}" = 1 ] && return 0
  # `defaults delete` leaves an empty property list behind; the file goes too.
  defaults delete "$E2E_SUITE" >/dev/null 2>&1 || true
  rm -f "$HOME/Library/Preferences/$E2E_SUITE.plist"
  echo "real preferences present: $(ls "$HOME/Library/Preferences/" | grep -c '^com\.pasteit\.mac\.plist$')"
}
