#!/usr/bin/env bash
#
# test.sh — run the AstridTests suite deterministically, in the foreground.
#
# The run is a foreground pipeline: this script waits for xcodebuild to exit
# and reports its real exit status. It never backgrounds the run, never kills
# or restarts it because output is momentarily quiet, and refuses to start a
# second run while one is active.
#
# Usage:
#   Scripts/test.sh                     full AstridTests suite
#   Scripts/test.sh SuiteName           one suite (XCTest class or Swift Testing suite)
#   Scripts/test.sh Suite/test         one test, with or without "()"
#   Scripts/test.sh --list              list every test (no run)
#   Scripts/test.sh --status            inspect the active run and its log
#   Scripts/test.sh --wait              wait for an active run to finish
#
# Options:
#   --timeout SECONDS   execution timeout (default 1200; 0 disables)
#   --log PATH          complete log path (default build/astrid-tests.log)
#   --results PATH      result bundle path (default build/TestResults.xcresult)
#
# Exit status:
#   0    xcodebuild exited 0 — the run passed
#   N    xcodebuild exited N — the run failed
#   2    bad usage or unknown test selector; nothing was started
#   3    another test run is active; nothing was started
#   124  execution timeout — interrupted/incomplete, not passed
#   128+N  interrupted by a signal — incomplete, not passed
#
# State lives in build/astrid-tests.state; the lock in build/astrid-tests.lock.
# The complete output is written to the log; a filtered, line-buffered progress
# stream is printed as the run proceeds.
#
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
ROOT="$(pwd -P)"
# Xcode launches the app as the test host, and tests write preferences. Give
# each checkout its own stable Debug identity for test actions only, so runs do
# not share preferences with each other or with the development app.
checkout_id="$(printf '%s' "$ROOT" | /usr/bin/shasum -a 256 | cut -c1-16)" || exit 1
TEST_IDENTITY="ASTRID_TEST_BUNDLE_SUFFIX=.tests.$checkout_id"

PROJECT="Astrid.xcodeproj"
SCHEME="Astrid"
DESTINATION="platform=macOS,arch=arm64"
DERIVED_DATA="$ROOT/build/DerivedData"
LOG="$ROOT/build/astrid-tests.log"
RESULTS="$ROOT/build/TestResults.xcresult"
TIMEOUT=1200

mkdir -p "$ROOT/build" || exit 1
LOCK="$ROOT/build/astrid-tests.lock"
STATE="$ROOT/build/astrid-tests.state"
XCODEBUILD_PID=""
START=""
SELECTOR_DESC=""

MODE="run"
LIST_ONLY=0
WAIT_FOR_ACTIVE=0
SELECTORS=()

while [ $# -gt 0 ]; do
    case "$1" in
        --list)
            LIST_ONLY=1
            shift
            ;;
        --status)
            MODE="status"
            shift
            ;;
        --wait)
            WAIT_FOR_ACTIVE=1
            shift
            ;;
        --timeout)
            TIMEOUT="${2:-}"
            if ! [[ "$TIMEOUT" =~ ^[0-9]+$ ]]; then
                echo "error: --timeout expects seconds, got '${TIMEOUT}'" >&2
                exit 2
            fi
            shift 2
            ;;
        --log)
            LOG="${2:-}"
            shift 2
            ;;
        --results)
            RESULTS="${2:-}"
            shift 2
            ;;
        --)
            shift
            while [ $# -gt 0 ]; do SELECTORS+=("$1"); shift; done
            ;;
        -*)
            echo "error: unknown option: $1" >&2
            exit 2
            ;;
        *)
            SELECTORS+=("$1")
            shift
            ;;
    esac
done

if [ -z "$LOG" ]; then
    echo "error: --log needs a path" >&2
    exit 2
fi

# --- helpers ----------------------------------------------------------------

run_stamp() {
    date -u '+%Y-%m-%d %H:%M:%S UTC'
}

# flock(2) through an inherited file descriptor. macOS ships no flock(1);
# perl's flock uses the same kernel lock. Holding fd 9 for the life of the
# script means the kernel releases the lock if the script is killed hard.
lock_fd() {
    /usr/bin/perl -MFcntl=:flock -e \
        'open(my $fh, ">&=", 9) or exit 2; exit(flock($fh, LOCK_EX | LOCK_NB) ? 0 : 1)'
}

unlock_fd() {
    /usr/bin/perl -MFcntl=:flock -e \
        'open(my $fh, ">&=", 9) or exit 2; flock($fh, LOCK_UN)'
}

write_state() {
    local status="$1"
    {
        printf 'status=%s\n' "$status"
        printf 'started=%s\n' "$START"
        printf 'updated=%s\n' "$(run_stamp)"
        printf 'pid=%s\n' "$XCODEBUILD_PID"
        printf 'log=%s\n' "$LOG"
        printf 'results=%s\n' "$RESULTS"
        printf 'selector=%s\n' "$SELECTOR_DESC"
    } > "$STATE.tmp" && mv "$STATE.tmp" "$STATE"
}

state_value() {
    local key="$1"
    [ -f "$STATE" ] || return 0
    sed -n "s/^${key}=//p" "$STATE" | head -1
}

# Never infer ownership from a project name shared by other worktrees.
active_run_pid() {
    local pid
    pid="$(state_value pid)"
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        printf '%s\n' "$pid"
        return 0
    fi
    return 0
}

active_run_is_running() {
    # Probe from a child process so this shell never holds the lock itself.
    if /usr/bin/perl -MFcntl=:flock -e '
        open(my $fh, ">", $ARGV[0]) or exit 2;
        exit(flock($fh, LOCK_EX | LOCK_NB) ? 0 : 1)
    ' "$LOCK" 2>/dev/null; then
        return 1
    fi
    return 0
}

describe_active_run() {
    local pid started log
    pid="$(active_run_pid)"
    started="$(state_value started)"
    log="$(state_value log)"
    log="${log:-$LOG}"
    echo "Test run is active (pid ${pid:-unknown}${started:+, started $started})."
    echo "Log: $log"
    echo
    echo "Process:"
    if [ -n "$pid" ]; then
        ps -o pid,ppid,etime,state,command -p "$pid" 2>/dev/null || true
    fi
    echo
    if [ -f "$log" ]; then
        echo "Progress (last lines of the log):"
        tail -n 12 "$log" | cut -c1-200
        echo
        echo "Last log write: $(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$log" 2>/dev/null)"
    else
        echo "No log at $log."
    fi
}

# Enumerate the tests a selector would run, as "AstridTests/Class/method" lines.
# The enumeration must be requested from the test action; it prints the plan
# as indented lines beginning "AstridTests/".
enumerate_tests() {
    local selector="AstridTests"
    if [ $# -gt 0 ] && [ -n "$1" ]; then
        selector="$1"
    fi
    xcodebuild \
        "$TEST_IDENTITY" \
        -project "$PROJECT" \
        -scheme "$SCHEME" \
        -destination "$DESTINATION" \
        -derivedDataPath "$DERIVED_DATA" \
        test \
        -only-testing:"$selector" \
        -enumerate-tests \
        -test-enumeration-style flat \
        -test-enumeration-format text \
        CODE_SIGNING_ALLOWED=NO 2>/dev/null | awk '/^\tAstridTests\// { sub(/^\t/, ""); print }'
}

# A run whose script was killed (or whose terminal went away) leaves
# status=running with no live lock holder. Such a run is incomplete; say so.
finish_stale_state() {
    [ -f "$STATE" ] || return 0
    [ "$(state_value status)" = "running" ] || return 0
    if active_run_is_running; then
        return 0
    fi
    START="$(state_value started)"
    LOG="$(state_value log)"
    LOG="${LOG:-$LOG}"
    RESULTS="$(state_value results)"
    RESULTS="${RESULTS:-$RESULTS}"
    SELECTOR_DESC="$(state_value selector)"
    XCODEBUILD_PID=""
    write_state "incomplete"
}

# --- --status ----------------------------------------------------------------

if [ "$MODE" = "status" ]; then
    if active_run_is_running; then
        describe_active_run
        exit 0
    fi
    finish_stale_state
    if [ -f "$STATE" ]; then
        status="$(state_value status)"
        echo "No active test run. Last state: ${status:-unknown}"
        sed 's/^/  /' "$STATE"
        if [ -f "$LOG" ]; then
            echo "  log_last_write=$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$LOG" 2>/dev/null)"
        fi
        case "$status" in
            passed) ;;
            *) echo "  This run is not a pass: inspect the log before rerunning." ;;
        esac
        exit 0
    fi
    echo "No active test run and no recorded run."
    exit 0
fi

# --- --wait ----------------------------------------------------------------

if [ "$WAIT_FOR_ACTIVE" = 1 ] && active_run_is_running; then
    echo "Waiting for the active test run to finish..."
    while active_run_is_running; do
        sleep 2
    done
    if [ -f "$STATE" ]; then
        status="$(state_value status)"
        echo "Active run finished with status: ${status:-unknown}"
        if [ "$status" != "passed" ]; then
            echo "Not starting another run: inspect $LOG and fix the failure first." >&2
            exit 1
        fi
    fi
fi

# --- lock -------------------------------------------------------------------

# The lock: a second invocation is refused, never overlapped or queued.
exec 9>"$LOCK"
if ! lock_fd; then
    echo "error: another test run is already active; refusing to start a duplicate." >&2
    echo >&2
    describe_active_run >&2
    echo >&2
    echo "Inspect it with '$0 --status' or wait with '$0 --wait'." >&2
    exit 3
fi

release_and_exit() {
    local code="$1"
    unlock_fd 2>/dev/null || true
    exec 9>&- 2>/dev/null || true
    exit "$code"
}

# --- --list ----------------------------------------------------------------

if [ "$LIST_ONLY" = 1 ]; then
    rc=0
    enumerate_tests "" || rc=$?
    release_and_exit "$rc"
fi

# --- resolve selectors ------------------------------------------------------

ONLY_TESTING=()
if [ ${#SELECTORS[@]} -eq 0 ]; then
    SELECTOR_DESC="AstridTests"
    ONLY_TESTING+=("-only-testing:AstridTests")
else
    # Resolve per-test selectors against the real test names so one selector
    # works for both XCTest ("Class/test") and Swift Testing ("Class/test()").
    NEED_ENUM=0
    for selector in "${SELECTORS[@]}"; do
        case "$selector" in */*) NEED_ENUM=1 ;; esac
    done

    ALL_TESTS=""
    if [ "$NEED_ENUM" = 1 ]; then
        ALL_TESTS="$(enumerate_tests "")"
    fi

    for selector in "${SELECTORS[@]}"; do
        case "$selector" in
            */*)
                scoped="${selector%%/*}"
                method="${selector#*/}"
                # Match the method with or without its argument labels "(_:)"
                # and with or without Swift Testing's trailing "()".
                base="${method%()}"
                base="${base%%(*}"
                match="$(printf '%s\n' "$ALL_TESTS" | awk -v cls="$scoped" -v m="$base" '
                    {
                        line = $0
                        sub(/^AstridTests\//, "", line)
                        split(line, parts, "/")
                        if (parts[1] != cls) next
                        found = parts[2]
                        sub(/\(.*$/, "", found)
                        if (found == m) { print line; exit }
                    }')"
                if [ -z "$match" ]; then
                    echo "error: no test named '$selector' in AstridTests ('$0 --list' lists tests)." >&2
                    release_and_exit 2
                fi
                # -only-testing identifier: "Class/method" for XCTest,
                # "Class/method()" for Swift Testing. Add both spellings; Xcode
                # ignores the one that does not match a test.
                ONLY_TESTING+=("-only-testing:AstridTests/${scoped}/${base}" "-only-testing:AstridTests/${scoped}/${base}()")
                ;;
            *)
                ONLY_TESTING+=("-only-testing:AstridTests/${selector}")
                ;;
        esac
    done
    SELECTOR_DESC="${SELECTORS[*]}"
fi

# --- run --------------------------------------------------------------------

mkdir -p "$(dirname "$LOG")" "$(dirname "$RESULTS")"
rm -rf "$RESULTS"

START="$(run_stamp)"
: > "$LOG"
write_state "running"

echo "AstridTests: $SELECTOR_DESC"
echo "Started: $START"
echo "Full log: $LOG"
echo "Timeout: ${TIMEOUT}s"
echo

# xcodebuild runs in the foreground pipeline of this shell: tee keeps the
# complete output in the log, awk prints matching lines as they arrive, and
# pipefail (set above) makes the pipeline status xcodebuild's real exit status.
# The filter keeps progress and diagnoses; `error:` is only a build/compile
# error when it comes from a compiler (`file:line: error:`), not when a
# framework logs "Error Domain=..." into the test host's noise.
# fd 9 holds the run lock; close it in the pipeline subshell so xcodebuild,
# tee and awk — and anything they spawn — never keep the lock alive.
(
    exec 9>&-
    xcodebuild \
        "$TEST_IDENTITY" \
        -project "$PROJECT" \
        -scheme "$SCHEME" \
        -destination "$DESTINATION" \
        -derivedDataPath "$DERIVED_DATA" \
        -resultBundlePath "$RESULTS" \
        test \
        "${ONLY_TESTING[@]}" \
        -parallel-testing-enabled NO \
        CODE_SIGNING_ALLOWED=NO \
        2>&1 | tee "$LOG" | awk '
            /^[√✗✔✘◇]|Test Suite|TEST (SUCCEEDED|FAILED)|Executed [0-9]+ tests|Test Case|Test case |failed on|Failing tests|Testing started|Testing failed|Restarting after|selected tests|Test run|Suite .* (started|passed|failed)|\.swift:[0-9]+:[0-9]+: error:|: error: |error: (Build|Could not|No such|The following|Unable to find)|^BUILD (SUCCEEDED|FAILED)/ { print; fflush() }
        '
) &
PIPELINE_PID=$!

# Record the actual xcodebuild pid for --status and the timeout signal. The
# pipeline runs in a subshell, so walk the descendants of the subshell.
for ((attempt=0; attempt<50; attempt++)); do
    XCODEBUILD_PID="$(pgrep -P "$PIPELINE_PID" -f 'xcodebuild' 2>/dev/null | head -1 || true)"
    if [ -n "$XCODEBUILD_PID" ] || ! kill -0 "$PIPELINE_PID" 2>/dev/null; then break; fi
    sleep 0.02
done
write_state "running"

TIMER_PID=""
if [ "$TIMEOUT" -gt 0 ]; then
    # The timer runs in its own process group (`set -m`), so stopping it kills
    # the `sleep` child too. A surviving `sleep` holds this script's stdout
    # pipe open — `Scripts/test.sh | tail` would hang until the sleep ended.
    # fd 9 is closed so the timer never keeps the run lock alive.
    set -m
    (
        exec 9>&-
        sleep "$TIMEOUT"
        echo "TIMEOUT after ${TIMEOUT}s: interrupting the run; it is incomplete." >&2
        if [ -n "$XCODEBUILD_PID" ]; then
            kill -TERM "$XCODEBUILD_PID" 2>/dev/null || true
            sleep 5
            kill -KILL "$XCODEBUILD_PID" 2>/dev/null || true
        fi
    ) &
    TIMER_PID=$!
    set +m
fi

stop_timer() {
    [ -n "$TIMER_PID" ] || return 0
    # Negative pid targets the timer's process group (subshell + sleep).
    kill -TERM -- "-$TIMER_PID" 2>/dev/null || kill -TERM "$TIMER_PID" 2>/dev/null || true
    wait "$TIMER_PID" 2>/dev/null || true
    TIMER_PID=""
}

# Interrupting the script must stop the run and record it as incomplete. Ask
# xcodebuild to stop and let `wait` report its exit; do not orphan the run.
SIGNAL_RC=""
on_signal() {
    local sig="$1"
    SIGNAL_RC="$2"
    echo "Interrupted by SIG${sig}: stopping the run; it is incomplete." >&2
    if [ -n "$XCODEBUILD_PID" ]; then
        kill -TERM "$XCODEBUILD_PID" 2>/dev/null || true
    fi
}
trap 'on_signal INT 130' INT
trap 'on_signal TERM 143' TERM

# Wait for the pipeline — above all for xcodebuild — to exit.
wait "$PIPELINE_PID"
RC=$?

stop_timer

if [ -n "$SIGNAL_RC" ]; then
    write_state "interrupted"
    echo
    echo "Result: INTERRUPTED (signal, exit $SIGNAL_RC) — incomplete, not passed." >&2
    release_and_exit "$SIGNAL_RC"
fi

if [ "$RC" -eq 0 ]; then
    write_state "passed"
    echo
    echo "Result: PASSED (xcodebuild exit 0)."
    release_and_exit 0
fi

if [ "$RC" -ge 128 ]; then
    write_state "interrupted"
    echo
    echo "Result: INTERRUPTED/TIMED OUT (exit $RC) — incomplete, not passed." >&2
    release_and_exit 124
fi

write_state "failed"
echo
echo "Result: FAILED (xcodebuild exit $RC)." >&2
echo "Failing tests:" >&2
grep -nE 'failed on|✘ Test |TEST FAILED|Failing tests|\.swift:[0-9]+:[0-9]+: error:|^error: ' "$LOG" | tail -n 40 >&2 || true
release_and_exit "$RC"
