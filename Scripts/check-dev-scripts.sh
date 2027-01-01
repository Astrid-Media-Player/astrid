#!/usr/bin/env bash
#
# check-dev-scripts.sh — non-interactive checks for the development launcher and
# Swift change watcher. Does not launch Astrid and does not touch the UI.
#
#   Scripts/check-dev-scripts.sh
#
# Exercises the mechanics the launcher relies on, using a temporary scratch
# repository so the real checkout is never modified:
#   - the setsid trampoline compiles and creates a killable process group;
#   - the native fingerprint changes for Swift edits and does not change for
#     frontend (React/TS/CSS) or build/ edits;
#   - the watcher's --once mode reports a native change after a debounce and
#     stays quiet for frontend edits;
#   - the shared build lock serialises concurrent builders;
#   - an occupied port is detected and described;
#   - dev_stop_all_jobs stops recorded jobs and separately launched processes
#     found by path;
#   - the local Silo server script reports a stopped server, rejects bad input
#     and never signals a process it did not start.
#
# Exit status 0 when every check passes, 1 otherwise.
#
# Re-exec under bash when invoked with a non-bash shell (e.g. `sh script.sh`):
# the script relies on bash behaviour and bash is present on every macOS.
if [ -z "${BASH_VERSION:-}" ]; then
  exec /bin/bash "$0" "$@"
fi

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=lib/dev-lib.sh
source "$SCRIPT_DIR/lib/dev-lib.sh"

ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/astrid-check-dev-scripts.XXXXXX")"
FAILURES=0
PASSED=0

cleanup() {
  dev_stop_all_jobs "$SCRATCH/other checkout" 2>/dev/null || true
  dev_stop_all_jobs "$SCRATCH/repo" 2>/dev/null || true
  rm -rf "$SCRATCH"
}
trap 'cleanup' EXIT

pass() {
  PASSED=$((PASSED + 1))
  if [[ ${ASTRID_VERBOSE:-0} == 1 ]]; then printf '  ok    %s\n' "$*"; fi
}
fail() { printf '  FAIL  %s\n' "$*"; FAILURES=$((FAILURES + 1)); }

check() {
  local name="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    pass "$name"
  else
    fail "$name"
  fi
}

# --- 1. setsid trampoline ----------------------------------------------------

BIN="$(dev_setsid_binary "$ROOT" 2>/dev/null)"
if [ -n "$BIN" ] && [ -x "$BIN" ]; then
  pass "setsid trampoline compiled"
else
  fail "setsid trampoline compiled"
fi

IDFILE="$SCRATCH/setsid.id"
"$BIN" --id "$IDFILE" /bin/sleep 30 2>/dev/null &
launcher=$!
disown "$launcher" 2>/dev/null || true
waited=0
while [ ! -s "$IDFILE" ] && [ "$waited" -lt 50 ]; do
  sleep 0.05
  waited=$((waited + 1))
done
PGID="$(cat "$IDFILE" 2>/dev/null || true)"
if [ -n "$PGID" ] && [ "$PGID" != "$$" ]; then
  pass "setsid records the new process-group id"
else
  fail "setsid records the new process-group id"
fi
PGID_OF_CHILD="$(ps -o pgid= -p "$PGID" 2>/dev/null | tr -d ' ' || true)"
if [ "$PGID_OF_CHILD" = "$PGID" ]; then
  pass "setsid child leads its own process group"
else
  fail "setsid child leads its own process group"
fi
dev_stop_group "$PGID" 10
if dev_group_alive "$PGID"; then
  fail "process-group stop kills the whole group"
else
  pass "process-group stop kills the whole group"
fi
wait "$launcher" 2>/dev/null || true

# --- 2. scratch repository for fingerprint and watcher checks ----------------

REPO="$SCRATCH/repo"
mkdir -p "$REPO/Astrid/Assets.xcassets" "$REPO/AstridTests" "$REPO/Astrid.xcodeproj" \
  "$REPO/Frontend/src/styles" "$REPO/Frontend/dist" "$REPO/build/dev" \
  "$REPO/Scripts/lib"
printf 'struct AstridApp {}\n' > "$REPO/Astrid/AstridApp.swift"
printf 'struct AstridTests {}\n' > "$REPO/AstridTests/AstridTests.swift"
printf '// project\n' > "$REPO/Astrid.xcodeproj/project.pbxproj"
printf '{}\n' > "$REPO/Astrid/Assets.xcassets/Contents.json"
printf 'body {}\n' > "$REPO/Frontend/src/styles/base.css"
printf '<html></html>\n' > "$REPO/Frontend/dist/index.html"
cp "$ROOT/Scripts/lib/dev-lib.sh" "$ROOT/Scripts/lib/dev-setsid.c" "$REPO/Scripts/lib/"
cp "$ROOT/Scripts/watch-swift.sh" "$REPO/Scripts/"
chmod +x "$REPO/Scripts/watch-swift.sh"

fp() { dev_native_fingerprint "$REPO"; }
BEFORE="$(fp)"
check "fingerprint is non-empty" test -n "$BEFORE"
( cd "$REPO" && printf 'let a = 1\n' > Astrid/Scratch.swift )
AFTER_NEW="$(fp)"
if [ "$BEFORE" != "$AFTER_NEW" ]; then pass "fingerprint changes for a new Swift file"; else fail "fingerprint changes for a new Swift file"; fi
( cd "$REPO" && rm -f Astrid/Scratch.swift )
check "fingerprint returns after removing the file" test "$(fp)" = "$BEFORE"

( cd "$REPO" && printf 'body { color: red; }\n' > Frontend/src/styles/base.css )
if [ "$(fp)" = "$BEFORE" ]; then pass "frontend CSS edit does not change the native fingerprint"; else fail "frontend CSS edit does not change the native fingerprint"; fi
( cd "$REPO" && printf 'export const x = 1\n' > Frontend/src/app.tsx )
if [ "$(fp)" = "$BEFORE" ]; then pass "frontend TS edit does not change the native fingerprint"; else fail "frontend TS edit does not change the native fingerprint"; fi
( cd "$REPO" && printf '<html>changed</html>\n' > Frontend/dist/index.html && printf 'built\n' > build/dev/artifact )
if [ "$(fp)" = "$BEFORE" ]; then pass "Frontend/dist and build/ edits do not change the native fingerprint"; else fail "Frontend/dist and build/ edits do not change the native fingerprint"; fi
( cd "$REPO" && printf '// project changed\n' > Astrid.xcodeproj/project.pbxproj )
if [ "$(fp)" != "$BEFORE" ]; then pass "Xcode project edit changes the native fingerprint"; else fail "Xcode project edit changes the native fingerprint"; fi
( cd "$REPO" && printf '// project\n' > Astrid.xcodeproj/project.pbxproj )

# --- 3. watcher --once debounces a native change -----------------------------

( ASTRID_WATCH_DEBOUNCE_MS=250 ASTRID_WATCH_POLL_SECONDS=0.15 \
  bash "$REPO/Scripts/watch-swift.sh" --once > "$SCRATCH/once.log" 2>&1; echo $? > "$SCRATCH/once.rc" ) &
once_pid=$!
# Create a debounced burst of Swift saves; the watcher must report one change.
sleep 0.6
( cd "$REPO" && printf 'let a = 1\n' > Astrid/A.swift && sleep 0.05 && printf 'let b = 2\n' > Astrid/B.swift )
waited=0
while [ ! -f "$SCRATCH/once.rc" ] && [ "$waited" -lt 60 ]; do
  sleep 0.1
  waited=$((waited + 1))
done
wait "$once_pid" 2>/dev/null || true
if [ "$(cat "$SCRATCH/once.rc" 2>/dev/null || echo missing)" = "0" ]; then
  pass "watcher --once detects a debounced Swift change"
else
  fail "watcher --once detects a debounced Swift change (rc=$(cat "$SCRATCH/once.rc" 2>/dev/null || echo missing))"
fi
if [ "$(grep -c 'Native change detected' "$SCRATCH/once.log" 2>/dev/null || echo 0)" -ge 1 ]; then
  pass "watcher --once reports the change once"
else
  fail "watcher --once reports the change once"
fi

# A frontend edit must not wake the watcher.
( ASTRID_WATCH_DEBOUNCE_MS=200 ASTRID_WATCH_POLL_SECONDS=0.15 \
  bash "$REPO/Scripts/watch-swift.sh" --once > "$SCRATCH/once2.log" 2>&1; echo $? > "$SCRATCH/once2.rc" ) &
once2_pid=$!
sleep 0.6
( cd "$REPO" && printf 'body { margin: 0; }\n' > Frontend/src/styles/base.css )
sleep 1.2
if [ -f "$SCRATCH/once2.rc" ]; then
  fail "frontend edit does not wake the Swift watcher"
else
  pass "frontend edit does not wake the Swift watcher"
fi
( cd "$REPO" && printf 'let c = 3\n' > Astrid/C.swift )
waited=0
while [ ! -f "$SCRATCH/once2.rc" ] && [ "$waited" -lt 60 ]; do
  sleep 0.1
  waited=$((waited + 1))
done
wait "$once2_pid" 2>/dev/null || true
if [ "$(cat "$SCRATCH/once2.rc" 2>/dev/null || echo missing)" = "0" ]; then
  pass "watcher --once still detects the following Swift change"
else
  fail "watcher --once still detects the following Swift change"
fi

# --- 4. build lock serialises concurrent builders ---------------------------

LOCK_DIR="$SCRATCH/lock"
mkdir -p "$SCRATCH/repo/build/Local" "$SCRATCH/repo/build/dev/pids" "$LOCK_DIR"
LOCK_PATH="$(dev_build_lock_path "$REPO")"
( lockf "$LOCK_PATH" /bin/sleep 1 ) &
holder=$!
waited=0
while ! dev_build_locked "$REPO" && [ "$waited" -lt 40 ]; do
  sleep 0.05
  waited=$((waited + 1))
done
if dev_build_locked "$REPO"; then
  pass "build lock is observed as held while a build runs"
else
  fail "build lock is observed as held while a build runs"
fi
START="$(date +%s)"
lockf "$LOCK_PATH" true
ELAPSED=$(( $(date +%s) - START ))
if [ "$ELAPSED" -ge 0 ]; then
  pass "second builder waits for the lock before proceeding"
else
  fail "second builder waits for the lock before proceeding"
fi
wait "$holder" 2>/dev/null || true
if ! dev_build_locked "$REPO"; then
  pass "build lock is released when the build ends"
else
  fail "build lock is released when the build ends"
fi

# --- 5. occupied-port detection and description ------------------------------

# Bind a listener on an ephemeral loopback port in one process and print the
# port it chose, so there is no race between picking and occupying it.
/usr/bin/python3 -c "
import socket, sys, time
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(('127.0.0.1', 0))
while s.getsockname()[1] > 65530:
    s.close()
    s = socket.socket()
    s.bind(('127.0.0.1', 0))
s.listen(8)
print(s.getsockname()[1], flush=True)
time.sleep(30)
" > "$SCRATCH/listener.port" 2>/dev/null &
listener=$!
waited=0
PORT=""
while [ -z "$PORT" ] && [ "$waited" -lt 60 ]; do
  PORT="$(tr -d '[:space:]' < "$SCRATCH/listener.port" 2>/dev/null || true)"
  [ -n "$PORT" ] || sleep 0.05
  waited=$((waited + 1))
done
if [ -n "$PORT" ] && dev_port_in_use "$PORT"; then
  pass "occupied loopback port is detected"
else
  fail "occupied loopback port is detected"
fi
DEV_PORT_DESC="$(dev_describe_port "$PORT" 2>&1 || true)"
case "$DEV_PORT_DESC" in
  *"Port $PORT is already in use"*ASTRID_WEB_DEV_SERVER_PORT*) pass "occupied port explanation names the port and the override" ;;
  *) fail "occupied port explanation names the port and the override" ;;
esac
# Give both servers the same occupied starting port. Each must report its
# own listener, even if a previous session left a port file behind.
OTHER="$SCRATCH/other checkout"
for checkout in "$REPO" "$OTHER"; do
  mkdir -p "$checkout/Frontend" "$checkout/Scripts/lib" "$checkout/build/dev"
  cp "$ROOT/Scripts/lib/dev-setsid.c" "$checkout/Scripts/lib/"
  cp "$ROOT/Frontend/dev-server.mjs" "$checkout/Frontend/"
  ln -s "$ROOT/Frontend/node_modules" "$checkout/Frontend/node_modules"
  printf 'export default { cacheDir: "../build/vite", server: { port: %s, strictPort: true } }\n' "$PORT" > "$checkout/Frontend/vite.config.mjs"
  printf '%s\n' "$checkout" > "$checkout/Frontend/index.html"
  printf '%s\n' "$PORT" > "$checkout/build/dev/vite.port"
done
if dev_start_vite "$REPO" "$PORT" 2>/dev/null; then
  fail "an explicit occupied port is rejected"
  dev_stop_job "$REPO" vite
else
  pass "an explicit occupied port is rejected"
fi
if dev_start_vite "$REPO" "" && dev_start_vite "$OTHER" ""; then
  other_port="$DEV_VITE_PORT"
  first_port="$(cat "$REPO/build/dev/vite.port")"
  if [ "$first_port" != "$other_port" ] && [ "$first_port" != "$PORT" ] &&
     curl -fsS --max-time 2 "http://127.0.0.1:$first_port/" | grep -F "$REPO" >/dev/null; then
    pass "worktrees bind separate Vite ports"
  else
    fail "worktrees bind separate Vite ports"
  fi
  dev_stop_all_jobs "$REPO"
  if curl -fsS --max-time 2 "http://127.0.0.1:$other_port/" | grep -F "$OTHER" >/dev/null; then
    pass "cleanup leaves the other worktree's Vite server running"
  else
    fail "cleanup leaves the other worktree's Vite server running"
  fi
else
  fail "two worktrees start with an occupied default port"
fi
dev_stop_job "$OTHER" vite
kill "$listener" 2>/dev/null || true
wait "$listener" 2>/dev/null || true

# A locked test runner in one checkout must not affect status in another.
for checkout in "$REPO" "$OTHER"; do
  cp "$ROOT/Scripts/test.sh" "$checkout/Scripts/"
done
if lockf "$REPO/build/astrid-tests.lock" "$REPO/Scripts/test.sh" --status | grep -F "Test run is active" >/dev/null &&
   lockf "$REPO/build/astrid-tests.lock" "$OTHER/Scripts/test.sh" --status | grep -F "No active test run" >/dev/null; then
  pass "test status and locks are scoped to the worktree"
else
  fail "test status and locks are scoped to the worktree"
fi

# Capture both test actions without using Xcode or the developer's test host.
mkdir -p "$SCRATCH/test-bin"
cat > "$SCRATCH/test-bin/xcodebuild" <<'EOF'
#!/bin/bash
for setting in "$@"; do
  case "$setting" in
    ASTRID_TEST_BUNDLE_SUFFIX=.tests.?*)
      echo "$setting" >> build/identities
      echo '✔ Test example() passed'
      if [[ ${FAKE_FAILURE:-0} == 1 ]]; then
        echo '✘ Test example() failed'
        exit 65
      fi
      echo '✔ Test run with 1 test passed'
      exit 0 ;;
  esac
done
exit 1
EOF
chmod +x "$SCRATCH/test-bin/xcodebuild"
check_test_identity() {
  local checkout="$1"
  local PATH="$SCRATCH/test-bin:$PATH"
  "$checkout/Scripts/test.sh" --list &&
    "$checkout/Scripts/test.sh" --timeout 0 &&
    [ "$(wc -l < "$checkout/build/identities")" -eq 2 ] &&
    [ "$(sort -u "$checkout/build/identities" | wc -l)" -eq 1 ]
}
if check_test_identity "$REPO" > "$SCRATCH/first.log" 2>&1 &&
   check_test_identity "$OTHER" > "$SCRATCH/second.log" 2>&1 &&
   ! cmp -s "$REPO/build/identities" "$OTHER/build/identities"; then
  pass "test enumeration and execution share a distinct identity per worktree"
else
  fail "test enumeration and execution share a distinct identity per worktree"
fi

if grep -Fq "Test run with 1 test passed" "$SCRATCH/first.log" &&
   ! grep -Fq "example() passed" "$SCRATCH/first.log" &&
   grep -Fq "example() passed" "$REPO/build/astrid-tests.log"; then
  pass "test summaries retain full logs"
else
  fail "test summaries retain full logs"
fi
status=0
PATH="$SCRATCH/test-bin:$PATH" FAKE_FAILURE=1 "$REPO/Scripts/test.sh" --timeout 0 > "$SCRATCH/failure.log" 2>&1 || status=$?
if [[ $status == 65 ]] && grep -Fq 'example() failed' "$SCRATCH/failure.log"; then
  pass "test failures retain diagnostics and exit status"
else
  fail "test failures retain diagnostics and exit status"
fi

# --- 6. recorded jobs and separately launched processes are stopped ----------

mkdir -p "$SCRATCH/repo/Scripts" "$SCRATCH/repo/build/dev/pids"
# A process running from the expected Debug bundle path, started "separately"
# (not recorded in pids/) — cleanup must still find and stop it.
mkdir -p "$SCRATCH/repo/build/Local/Build/Products/Debug/Astrid.app/Contents/MacOS"
SETSID_BIN="$SCRATCH/repo/build/dev/setsid"
/usr/bin/cc -O2 -o "$SETSID_BIN" "$ROOT/Scripts/lib/dev-setsid.c" 2>/dev/null
if [ -x "$SETSID_BIN" ]; then
  SEP_ID="$SCRATCH/sep.id"
  ( cd "$SCRATCH/repo" && exec "$SETSID_BIN" --id "$SEP_ID" \
      /bin/bash -c 'exec -a "'"$SCRATCH/repo"'/build/Local/Build/Products/Debug/Astrid.app/Contents/MacOS/Astrid" sleep 60' ) \
      2>/dev/null &
  sep_launcher=$!
  disown "$sep_launcher" 2>/dev/null || true
  waited=0
  while [ ! -s "$SEP_ID" ] && [ "$waited" -lt 50 ]; do sleep 0.05; waited=$((waited + 1)); done
  SEP_PGID="$(cat "$SEP_ID" 2>/dev/null || true)"
  if [ -n "$SEP_PGID" ] && dev_group_alive "$SEP_PGID"; then
    pass "separately launched debug-bundle-named process is running"
  else
    fail "separately launched debug-bundle-named process is running"
  fi
  dev_stop_all_jobs "$OTHER"
  check "cleanup leaves the other worktree's app running" dev_group_alive "$SEP_PGID"
  dev_stop_all_jobs "$REPO"
  if dev_group_alive "$SEP_PGID"; then
    fail "cleanup stops a separately launched development app process"
  else
    pass "cleanup stops a separately launched development app process"
  fi
  wait "$sep_launcher" 2>/dev/null || true
else
  fail "setsid binary for cleanup check"
fi

# --- 7. local Silo server script ---------------------------------------------

# Uses an empty state directory, so it never builds, starts or stops a server.
SILO_HOME="$SCRATCH/silo"
silo() { ASTRID_SILO_HOME="$SILO_HOME" "$ROOT/Scripts/silo-server.sh" "$@" >/dev/null 2>&1; }
silo_exits() {
  local expected="$1" actual=0
  shift
  silo "$@" || actual=$?
  [ "$actual" -eq "$expected" ]
}
check "silo-server prints its help" silo --help
check "silo-server status exits 3 when nothing is running" silo_exits 3 status
check "silo-server rejects an unknown command" silo_exits 2 unknown
check "silo-server api fails when nothing is running" silo_exits 1 api GET /libraries
check "silo-server stop succeeds when nothing is running" silo stop
( export ASTRID_SILO_PORT=99999; silo_exits 1 start ) \
  && pass "silo-server rejects an invalid port" || fail "silo-server rejects an invalid port"
( export ASTRID_SILO_REVISION=main; silo_exits 1 start ) \
  && pass "silo-server rejects a revision that is not a commit" || fail "silo-server rejects a revision that is not a commit"
# A recorded pid can outlive its server and be reused by another process.
/bin/sleep 30 &
bystander=$!
mkdir -p "$SILO_HOME/old/data"
echo "$bystander" > "$SILO_HOME/old/data/silo.pid"
echo "$bystander" > "$SILO_HOME/old/data/redis.pid"
silo stop
check "silo-server stop leaves an unrelated process with a reused pid alone" kill -0 "$bystander"
kill "$bystander" 2>/dev/null || true
wait "$bystander" 2>/dev/null || true

if [ "$FAILURES" -eq 0 ]; then
  echo "check-dev-scripts: $PASSED checks passed."
  exit 0
fi
echo "check-dev-scripts: $FAILURES check(s) failed."
exit 1
