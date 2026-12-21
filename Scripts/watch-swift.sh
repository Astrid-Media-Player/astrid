#!/usr/bin/env bash
#
# watch-swift.sh — watch Swift sources and native project configuration, and
# rebuild/relaunch Astrid when they change.
#
# Started by Scripts/start-dev.sh as its own job; can also run on its own while a
# Vite dev server is running:
#
#   Scripts/watch-swift.sh              watch and rebuild/relaunch (default)
#   Scripts/watch-swift.sh --no-launch  watch and rebuild, but do not launch
#   Scripts/watch-swift.sh --once       wait for one native change, then exit
#                                     (non-interactive check helper)
#
# Behaviour
# ---------
# - Only native inputs trigger a rebuild: Swift files under Astrid/ and
#   AstridTests/, the asset catalogs, Info.plist / entitlements / strings, the
#   Xcode project (Astrid.xcodeproj) and SwiftPM manifests — never Frontend/
#   (Vite HMR handles React, TypeScript and CSS) and never build/ or per-user
#   Xcode state.
# - Changes are debounced: a burst of saves produces one build.
# - Never more than one xcodebuild at a time: the build lock
#   (build/Local/.astrid-build.lock) serialises this watcher, Scripts/start-dev.sh
#   and Scripts/run.sh. A change saved while another build runs is built once
#   that build finishes.
# - A failed build leaves the running Astrid untouched: the last successful
#   app keeps running and the compiler errors are printed in the terminal.
# - After a successful build the running development instance is stopped and
#   the newly built app is launched with the dev-server environment.
# - Ctrl+C / SIGTERM stop the watcher and an in-flight build; Scripts/start-dev.sh
#   stops the app and Vite with it.
#
# Environment:
#   ASTRID_WEB_DEV_SERVER_PORT   dev-server port passed to the app (default 5173)
#   ASTRID_WATCH_DEBOUNCE_MS     quiet period after the last change (default 600)
#   ASTRID_WATCH_POLL_SECONDS    seconds between fingerprint checks (default 0.3)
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

# Hidden mode, dispatched before option parsing: this process is the build
# job started by run_native_build. It holds the build lock (inside
# dev_build_app), runs one quiet Debug build into the log and records its exit
# status in build/dev/build.status for the watcher to read.
if [ "${1:-}" = "--build-job" ]; then
  trap - INT TERM HUP EXIT
  ROOT="${2:-}"
  shift 2 2>/dev/null || shift $#
  ROOT="$(cd "$ROOT" && pwd)"
  JOB_STATE="$(dev_state_dir "$ROOT")"
  rc=0
  dev_build_app --quiet "$ROOT" "$JOB_STATE/build.log" || rc=$?
  printf '%s\n' "$rc" > "$JOB_STATE/build.status.$$"
  mv -f "$JOB_STATE/build.status.$$" "$JOB_STATE/build.status"
  exit "$rc"
fi

ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PORT="${ASTRID_WEB_DEV_SERVER_PORT:-5173}"
DEBOUNCE_MS="${ASTRID_WATCH_DEBOUNCE_MS:-600}"
POLL_SECONDS="${ASTRID_WATCH_POLL_SECONDS:-0.3}"
LAUNCH=1
ONCE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --no-launch) LAUNCH=0; shift ;;
    --once) ONCE=1; shift ;;
    --port) PORT="${2:-5173}"; shift 2 ;;
    --root) ROOT="$(cd "${2:-}" && pwd)"; shift 2 ;;
    -h|--help)
      sed -n '2,34p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      exit 2
      ;;
  esac
done

STATE_DIR="$(dev_state_dir "$ROOT")"
LOG="$STATE_DIR/build.log"
mkdir -p "$STATE_DIR" "$(dev_pids_dir "$ROOT")"

# A standalone watcher records its own process-group id (it is then started as
# its own job); Scripts/start-dev.sh records it when it starts the watcher.
OWN_RECORD=0
if [ "$ONCE" -eq 0 ] && [ -z "${ASTRID_WATCH_PGID:-}" ]; then
  printf '%s\n' "$$" > "$(dev_pid_file "$ROOT" watcher)"
  OWN_RECORD=1
fi

# --- signals -----------------------------------------------------------------

STOP=0
INTERRUPTED=""
SLEEP_PID=""
BUILD_PGID=""
on_signal() {
  STOP=1
  INTERRUPTED="$1"
  if [ -n "$SLEEP_PID" ]; then
    kill "$SLEEP_PID" 2>/dev/null || true
  fi
  # Stop an in-flight build job right away; the loop then sees STOP.
  if [ -n "$BUILD_PGID" ]; then
    dev_stop_recorded_id "$BUILD_PGID" 20
  fi
}
trap 'on_signal INT' INT
trap 'on_signal TERM' TERM
trap 'on_signal HUP' HUP

cleanup_watcher() {
  if [ -n "$SLEEP_PID" ]; then
    kill "$SLEEP_PID" 2>/dev/null || true
  fi
  if [ -n "$BUILD_PGID" ]; then
    dev_stop_recorded_id "$BUILD_PGID" 20
    rm -f "$(dev_pid_file "$ROOT" build)"
    BUILD_PGID=""
  fi
  if [ "$OWN_RECORD" -eq 1 ]; then
    rm -f "$(dev_pid_file "$ROOT" watcher)"
  fi
}
trap 'cleanup_watcher' EXIT

# --- wait helpers ------------------------------------------------------------

now_ms() {
  printf '%s\n' "$(( $(date +%s) * 1000 ))"
}

# Interruptible sleep for $1 seconds (default POLL_SECONDS). Returns 1 when a
# signal asked the watcher to stop.
poll_sleep() {
  local seconds="${1:-$POLL_SECONDS}"
  sleep "$seconds" &
  SLEEP_PID=$!
  wait "$SLEEP_PID" 2>/dev/null
  kill "$SLEEP_PID" 2>/dev/null || true
  wait "$SLEEP_PID" 2>/dev/null || true
  SLEEP_PID=""
  [ "$STOP" -eq 1 ] && return 1
  return 0
}

# --- one build, then relaunch ------------------------------------------------

# Starts the build job and waits for it, streaming readable progress to the
# terminal from its log. Returns the build's exit status (130 when stopped).
run_native_build() {
  local started ended elapsed rc setsid_bin pidfile idfile
  local lines line total scratch
  local seen_swift=0 seen_link=0 seen_sign=0 seen_assets=0

  started="$(date +%s)"
  dev_log "Swift/native change detected — rebuilding Astrid (Debug)…"

  setsid_bin="$(dev_setsid_binary "$ROOT")" || return 1
  pidfile="$(dev_pid_file "$ROOT" build)"
  idfile="$pidfile.new"
  rm -f "$STATE_DIR/build.status" "$STATE_DIR/build.status.$$"
  : > "$LOG"

  lockf "$(dev_state_lock_path "$ROOT")" \
    /usr/bin/perl -MPOSIX -e '
      my ($setsid, $idfile, $script, $root) = @ARGV;
      open(STDIN, "<", "/dev/null") or die "stdin: $!\n";
      my $pid = fork();
      die "fork: $!\n" unless defined $pid;
      if ($pid == 0) {
        open(STDOUT, ">>", "/dev/null");
        exec($setsid, "--id", $idfile, "/bin/bash", $script, "--build-job", $root);
        POSIX::_exit(127);
      }
      my $waited = 0;
      while (!-s $idfile && $waited < 100) { select(undef, undef, undef, 0.02); $waited++; }
      if (!-s $idfile) { kill("KILL", $pid); waitpid($pid, 0); exit 1; }
      exit 0;
    ' \
    "$setsid_bin" "$idfile" "$SCRIPT_DIR/watch-swift.sh" "$ROOT" < /dev/null
  local start_rc=$?
  if [ "$start_rc" -ne 0 ] || [ ! -s "$idfile" ]; then
    rm -f "$idfile"
    dev_error "could not start the build job."
    return 1
  fi
  BUILD_PGID="$(cat "$idfile" 2>/dev/null || true)"
  rm -f "$idfile"
  printf '%s\n' "$BUILD_PGID" > "$pidfile.$$.tmp" && mv -f "$pidfile.$$.tmp" "$pidfile"

  # Follow the log while the build job runs: print new lines that describe
  # progress or problems (progress phases once each; errors and warnings as
  # they appear). New lines go through a scratch file and a normal `while
  # read` loop so the loop variables stay in this shell and no process
  # substitution is needed (the script also runs under `/bin/sh`).
  lines=0
  scratch="$LOG.newlines.$$"
  : > "$scratch"
  while dev_group_alive "$BUILD_PGID"; do
    if [ "$STOP" -eq 1 ]; then
      dev_stop_recorded_id "$BUILD_PGID" 20
      break
    fi
    total="$(/usr/bin/wc -l < "$LOG" 2>/dev/null | tr -d ' ' || echo 0)"
    if [ "${total:-0}" -gt "$lines" ]; then
      /usr/bin/awk -v from="$((lines + 1))" 'NR >= from' "$LOG" > "$scratch" 2>/dev/null
      while IFS= read -r line; do
        case "$line" in
          SwiftCompile\ *)
            if [ "$seen_swift" -eq 0 ]; then printf '  … compiling Swift sources\n' >&2; seen_swift=1; fi ;;
          Ld\ *)
            if [ "$seen_link" -eq 0 ]; then printf '  … linking Astrid\n' >&2; seen_link=1; fi ;;
          "PhaseScriptExecution Copy Web Assets"*)
            if [ "$seen_assets" -eq 0 ]; then printf '  … copying packaged web assets\n' >&2; seen_assets=1; fi ;;
          CodeSign\ *)
            if [ "$seen_sign" -eq 0 ]; then printf '  … signing Astrid.app\n' >&2; seen_sign=1; fi ;;
          Validate\ *|'') ;;
          *': error:'*|'error: '*) printf '%s\n' "$line" >&2 ;;
        esac
      done < "$scratch"
      lines="$total"
    fi
    sleep 0.1
  done

  # Drain the final lines in case the last write landed just before exit.
  total="$(/usr/bin/wc -l < "$LOG" 2>/dev/null | tr -d ' ' || echo 0)"
  if [ "${total:-0}" -gt "$lines" ]; then
    /usr/bin/awk -v from="$((lines + 1))" 'NR >= from' "$LOG" > "$scratch" 2>/dev/null
    while IFS= read -r line; do
      case "$line" in
        SwiftCompile\ *)
          if [ "$seen_swift" -eq 0 ]; then printf '  … compiling Swift sources\n' >&2; seen_swift=1; fi ;;
        Ld\ *)
          if [ "$seen_link" -eq 0 ]; then printf '  … linking Astrid\n' >&2; seen_link=1; fi ;;
        "PhaseScriptExecution Copy Web Assets"*)
          if [ "$seen_assets" -eq 0 ]; then printf '  … copying packaged web assets\n' >&2; seen_assets=1; fi ;;
        CodeSign\ *)
          if [ "$seen_sign" -eq 0 ]; then printf '  … signing Astrid.app\n' >&2; seen_sign=1; fi ;;
        Validate\ *|'') ;;
        *': error:'*|'error: '*) printf '%s\n' "$line" >&2 ;;
      esac
    done < "$scratch"
  fi
  rm -f "$scratch"

  rc=1
  if [ -f "$STATE_DIR/build.status" ]; then
    rc="$(cat "$STATE_DIR/build.status" 2>/dev/null || echo 1)"
    rm -f "$STATE_DIR/build.status"
  fi
  rm -f "$pidfile"
  BUILD_PGID=""
  ended="$(date +%s)"
  elapsed=$((ended - started))

  if [ "$STOP" -eq 1 ]; then
    dev_error "build interrupted."
    return 130
  fi

  if [ "$rc" -ne 0 ]; then
    dev_error "build failed after $(dev_format_duration "$elapsed")."
    printf '  Full log: %s\n' "$LOG" >&2
    if [ "$LAUNCH" -eq 1 ] && dev_app_running "$ROOT"; then
      dev_log "keeping the running Astrid instance — fix the errors and save again."
    fi
    return "$rc"
  fi

  dev_log "Build succeeded in $(dev_format_duration "$elapsed")."
  if [ "$LAUNCH" -eq 1 ]; then
    dev_stop_app "$ROOT"
    if dev_launch_app "$ROOT" "$PORT"; then
      dev_log "Relaunched Astrid (pid $DEV_APP_PGID)."
    else
      dev_error "the build succeeded but Astrid could not be launched."
      return 1
    fi
  else
    dev_log "Built $(dev_app_path "$ROOT") (not launched: --no-launch)."
  fi
  return 0
}

# --- change detection --------------------------------------------------------

FINGERPRINT="$(dev_native_fingerprint "$ROOT" || true)"
if [ -z "$FINGERPRINT" ]; then
  dev_error "could not compute the native source fingerprint for $ROOT."
  exit 1
fi

# Waits until the native files have been quiet for DEBOUNCE_MS, folding new
# changes into the fingerprint so a burst of saves settles before one build.
# Returns 1 when a signal asked the watcher to stop.
wait_for_quiet() {
  local deadline=$(( $(now_ms) + DEBOUNCE_MS ))
  local current
  while :; do
    if [ "$STOP" -eq 1 ]; then
      return 1
    fi
    current="$(dev_native_fingerprint "$ROOT" || true)"
    if [ -n "$current" ] && [ "$current" != "$FINGERPRINT" ]; then
      FINGERPRINT="$current"
      deadline=$(( $(now_ms) + DEBOUNCE_MS ))
    fi
    if [ "$(now_ms)" -ge "$deadline" ]; then
      return 0
    fi
    if ! poll_sleep 0.05; then
      return 1
    fi
  done
}

if [ "$ONCE" -eq 1 ]; then
  # --once: wait for one native change, let the saves settle, then exit 0.
  dev_log "watching native sources (once)…"
  while [ "$STOP" -eq 0 ]; do
    if ! poll_sleep; then
      break
    fi
    current="$(dev_native_fingerprint "$ROOT" || true)"
    [ -z "$current" ] && continue
    [ "$current" = "$FINGERPRINT" ] && continue
    FINGERPRINT="$current"
    if ! wait_for_quiet; then
      break
    fi
    dev_log "Native change detected (once)."
    exit 0
  done
  exit 1
fi

dev_log "Watching Swift sources and native project configuration (Ctrl+C stops everything)."

while [ "$STOP" -eq 0 ]; do
  if ! poll_sleep; then
    break
  fi
  current="$(dev_native_fingerprint "$ROOT" || true)"
  if [ -z "$current" ] || [ "$current" = "$FINGERPRINT" ]; then
    continue
  fi
  dev_log "Native source change detected — waiting for saves to settle…"
  if ! wait_for_quiet; then
    break
  fi
  if [ "$STOP" -eq 1 ]; then
    break
  fi

  # If another build (Scripts/start-dev.sh or Scripts/run.sh) holds the build lock,
  # wait for it; it started after our change was saved, so it covers it.
  if dev_build_locked "$ROOT"; then
    dev_log "another build is running — waiting for it to finish…"
    while dev_build_locked "$ROOT" && [ "$STOP" -eq 0 ]; do
      poll_sleep 0.2 || break
    done
    if [ "$STOP" -eq 1 ]; then
      break
    fi
    FINGERPRINT="$(dev_native_fingerprint "$ROOT" || true)"
    dev_log "the other build covered the pending change."
    continue
  fi

  # The state the build is for. After it finishes, the on-disk state becomes
  # the new baseline: a save that landed while the build ran is built on the
  # next pass, while timestamps the build itself touched do not loop. A failed
  # build adopts the on-disk state too, so the next save (a fix or a revert)
  # retries; nothing rebuilds by itself.
  FINGERPRINT="$current"
  run_native_build
  if [ "$STOP" -eq 1 ]; then
    break
  fi
  after="$(dev_native_fingerprint "$ROOT" || true)"
  if [ -n "$after" ]; then
    FINGERPRINT="$after"
  fi
done

if [ -n "$INTERRUPTED" ]; then
  dev_log "watcher stopping (SIG$INTERRUPTED)."
else
  dev_log "watcher stopping."
fi
exit 0
