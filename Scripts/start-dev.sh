#!/usr/bin/env bash
#
# start-dev.sh — start the complete Astrid development environment with one command.
#
# Starts Vite (HMR for React, TypeScript and CSS), builds Astrid in Debug,
# launches it against the dev server, and watches Swift sources and native
# project configuration so native edits rebuild, stop the running instance and
# relaunch the new build automatically.
#
#   Scripts/start-dev.sh                 Vite + build + launch + Swift watch
#   Scripts/start-dev.sh --no-launch     Vite + build + Swift watch, do not launch
#   Scripts/start-dev.sh --help
#
# Works from any current directory: the repository root is derived from the
# script's own location.
#
# Frontend edits (Frontend/src, CSS, TypeScript) are hot-reloaded by Vite in
# the running window and never trigger a native rebuild. Swift edits (and
# native project configuration) are debounced, built and relaunched; a failed
# build leaves the running app alone and prints the compiler errors.
#
# Stop everything with Ctrl+C (or by closing the terminal): the app, Vite
# (including its esbuild service), the Swift watcher and any in-flight build
# are stopped. SIGTERM and a normal shell/terminal exit are handled the same.
#
# Environment:
#   ASTRID_WEB_DEV_SERVER_PORT   require a specific port (same as --port N)
#                                otherwise Vite tries 5173 and then the next free port
#   ASTRID_DEV_BUILD_TIMEOUT     seconds to wait for the initial build (default 0 = no limit)
#
# Non-interactive check mode (used by the development checks, not by people):
#   ASTRID_DEV_SELFTEST_READY    file to touch once Vite, Astrid and the
#                                watcher are up
#   ASTRID_DEV_SELFTEST_SECONDS  exit successfully after this many seconds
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
PORT="${ASTRID_WEB_DEV_SERVER_PORT:-}"
STATE_DIR="$(dev_state_dir "$ROOT")"
APP="$(dev_app_path "$ROOT")"

LAUNCH=1
while [ $# -gt 0 ]; do
  case "$1" in
    --no-launch) LAUNCH=0; shift ;;
    --port)
      if [ -z "${2:-}" ]; then dev_error "--port requires a port number"; exit 2; fi
      PORT="$2"; shift 2 ;;
    -h|--help)
      sed -n '2,37p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      exit 2
      ;;
  esac
done

if [ -n "$PORT" ] && { ! [[ "$PORT" =~ ^[1-9][0-9]{0,4}$ ]] || [ "$PORT" -gt 65535 ]; }; then
  dev_error "invalid dev-server port: $PORT"
  exit 2
fi

mkdir -p "$STATE_DIR" "$(dev_pids_dir "$ROOT")"

# --- cleanup -----------------------------------------------------------------

CLEANED=0
CLEANING=0

# Stops everything this environment started and anything left from a previous
# run of this checkout: the app, the watcher, any build, Vite and esbuild.
# Called on normal exit, on every startup error, and from the signal handlers.
cleanup() {
  if [ "$CLEANED" -eq 1 ] || [ "$CLEANING" -eq 1 ]; then
    return 0
  fi
  CLEANING=1
  trap '' INT TERM HUP
  dev_stop_all_jobs "$ROOT"
  CLEANED=1
  CLEANING=0
  return 0
}

STOP=0
STOP_SIGNAL=""
on_signal() {
  STOP=1
  STOP_SIGNAL="$1"
  # The main wait is a `wait` on the watcher/sleep jobs, which a trapped
  # signal interrupts immediately; cleanup runs in the EXIT trap below.
}
trap 'cleanup' EXIT
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM
trap 'on_signal HUP' HUP

fail() {
  dev_error "$@"
  cleanup
  exit 1
}

# --- startup -----------------------------------------------------------------

# Stop leftovers from an interrupted previous run first, so port and app are
# ours (and one instance only).
dev_stop_all_jobs "$ROOT"

dev_log "Repository: $ROOT"
dev_log "State:      $STATE_DIR"

# Fail early (before a long build) when the dev-server port is taken.
if [ -n "$PORT" ] && dev_port_in_use "$PORT"; then
  dev_error "cannot start the Vite dev server."
  dev_describe_port "$PORT"
  exit 1
fi

# 1. Native build (with the shared build lock), then check the result.
if ! dev_build_app "$ROOT" "$STATE_DIR/build.log"; then
  fail "the initial Debug build failed. Fix the errors above (full log: $STATE_DIR/build.log) and run Scripts/start-dev.sh again."
fi
if [ ! -d "$APP" ]; then
  fail "the build finished but $APP is missing."
fi
# An ad-hoc signature makes macOS ask for Keychain access on every build; the
# project signs with the Apple Development identity instead (see Scripts/run.sh).
SIGNATURE_INFO="$(codesign -dv "$APP" 2>&1 || true)"
case "$SIGNATURE_INFO" in
  *Signature=adhoc*)
    dev_error "warning: $APP is signed ad-hoc, so macOS Keychain access will prompt."
    dev_error "         Check 'Signing & Capabilities' for the Astrid target (see CONTRIBUTING.md)."
    ;;
esac

# 2. Vite dev server on loopback only (HMR for the WKWebView).
dev_start_vite "$ROOT" "$PORT" || fail "could not start the Vite dev server; nothing was left running."
PORT="$DEV_VITE_PORT"
dev_log "Vite dev server ready on http://127.0.0.1:$PORT/ (HMR on; pid $DEV_VITE_PGID)."

# 3. Astrid, pointed at the dev server (one instance only).
if [ "$LAUNCH" -eq 1 ]; then
  dev_stop_app "$ROOT"
  dev_launch_app "$ROOT" "$PORT" || fail "could not launch Astrid; nothing was left running."
  dev_log "Launched Astrid (Debug, pid $DEV_APP_PGID) with ASTRID_WEB_DEV_SERVER=1 (port $PORT)."
fi

# 4. Swift/native change watcher. It runs as its own recorded job so cleanup
#    reaches it; a change rebuilds, stops the running instance and relaunches.
if [ "$LAUNCH" -eq 1 ]; then
  WATCHER_PGID="$(dev_start_job "$ROOT" watcher "$ROOT" "$STATE_DIR/watcher.log" \
    /usr/bin/env ASTRID_WEB_DEV_SERVER_PORT="$PORT" \
    /bin/bash "$ROOT/Scripts/watch-swift.sh" --port "$PORT")" \
    || fail "could not start the Swift watcher."
else
  WATCHER_PGID="$(dev_start_job "$ROOT" watcher "$ROOT" "$STATE_DIR/watcher.log" \
    /usr/bin/env ASTRID_WEB_DEV_SERVER_PORT="$PORT" \
    /bin/bash "$ROOT/Scripts/watch-swift.sh" --port "$PORT" --no-launch)" \
    || fail "could not start the Swift watcher."
fi
# dev_start_job records the job's real process-group id under "watcher";
# the watcher records its own id too when run on its own.
printf '%s\n' "$WATCHER_PGID" > "$(dev_pid_file "$ROOT" watcher)"
dev_log "Watching Swift sources and native project configuration."

cat >&2 <<EOF

[dev] Development environment is running.
[dev]   Frontend (React/TS/CSS): hot-reloads in the window via Vite — edit and watch.
[dev]   Swift/native: saving rebuilds and relaunches Astrid automatically.
[dev]   Press Ctrl+C to stop Astrid, Vite, the watcher and any build.
[dev]   Logs: $STATE_DIR/build.log, $STATE_DIR/vite.log, $STATE_DIR/app.log, $STATE_DIR/watcher.log
EOF

# Non-interactive checks: signal readiness and optionally exit after a while.
if [ -n "${ASTRID_DEV_SELFTEST_READY:-}" ]; then
  : > "$ASTRID_DEV_SELFTEST_READY"
fi

# --- wait --------------------------------------------------------------------
#
# The launcher stays in the foreground for the life of the environment. It
# waits on the watcher job: if the watcher or Vite dies unexpectedly, or the
# user stops either, the whole environment is shut down cleanly. Signals
# interrupt the wait and fall through to cleanup.

WAIT_LIMIT="${ASTRID_DEV_SELFTEST_SECONDS:-0}"
self_start="$(date +%s)"

while [ "$STOP" -eq 0 ]; do
  # Exit when Vite dies on its own (not a signal to us).
  if ! dev_group_alive "$DEV_VITE_PGID"; then
    if [ "$STOP" -eq 0 ]; then
      dev_error "the Vite dev server stopped unexpectedly."
      [ -s "$STATE_DIR/vite.log" ] && tail -n 20 "$STATE_DIR/vite.log" >&2
      cleanup
      exit 1
    fi
    break
  fi
  # Exit when the watcher dies on its own.
  WATCHER_PID="$(dev_read_pid "$ROOT" watcher)"
  if [ -n "$WATCHER_PID" ] && ! dev_group_alive "$WATCHER_PID"; then
    if [ "$STOP" -eq 0 ]; then
      dev_error "the Swift watcher stopped unexpectedly."
      [ -s "$STATE_DIR/watcher.log" ] && tail -n 20 "$STATE_DIR/watcher.log" >&2
      cleanup
      exit 1
    fi
    break
  fi
  # If the app is launched and exits by itself (e.g. closed from the app), keep
  # Vite and the watcher for frontend work; nothing to do here.
  if [ "$WAIT_LIMIT" -gt 0 ]; then
    now="$(date +%s)"
    if [ $(( now - self_start )) -ge "$WAIT_LIMIT" ]; then
      break
    fi
  fi
  sleep 0.3 &
  SLEEP_PID=$!
  wait "$SLEEP_PID" 2>/dev/null
  kill "$SLEEP_PID" 2>/dev/null || true
  wait "$SLEEP_PID" 2>/dev/null || true
  SLEEP_PID=""
done

if [ "$STOP" -eq 1 ]; then
  dev_log "Stopping (SIG$STOP_SIGNAL) — shutting down Astrid, Vite, the watcher and any build…"
fi
cleanup
dev_log "Stopped."
exit 0
