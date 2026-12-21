#!/usr/bin/env bash
#
# build-app.sh — run one Astrid Debug build with the shared build lock.
#
# Used by Scripts/start-dev.sh (startup) and useful on its own for a one-off native
# build in development. The lock (build/Local/.astrid-build.lock) guarantees
# that no two xcodebuild processes for Astrid run at the same time, whichever
# script starts them (Scripts/start-dev.sh, Scripts/watch-swift.sh, Scripts/run.sh,
# this script).
#
#   Scripts/build-app.sh [--log PATH]
#
# Progress goes to stderr (stdout stays quiet):
#   [dev] Building Astrid (Debug)…
#     … compiling Swift sources
#     … linking Astrid
#     … copying packaged web assets
#     … signing Astrid.app
#   [dev] Build succeeded in 12s.
#
#   [dev] error: build failed after 8s.
#     Astrid/…/File.swift:12:34: error: …
#     Full log: build/dev/build.log
#
# Exit status: xcodebuild's (0 = the app at
# build/Local/Build/Products/Debug/Astrid.app is fresh and launchable).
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
LOG="$(dev_state_dir "$ROOT")/build.log"
while [ $# -gt 0 ]; do
  case "$1" in
    --log) LOG="${2:-}"; shift 2 ;;
    -h|--help) sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "error: unknown option: $1" >&2; exit 2 ;;
  esac
done

mkdir -p "$(dirname "$LOG")" "$(dev_derived_data "$ROOT")"
START="$(date +%s)"
dev_log "Building Astrid (Debug)…"

rc=0
dev_build_app "$ROOT" "$LOG" || rc=$?
ELAPSED=$(( $(date +%s) - START ))

if [ "$rc" -eq 0 ]; then
  dev_log "Build succeeded in $(dev_format_duration "$ELAPSED")."
  exit 0
fi

dev_error "build failed after $(dev_format_duration "$ELAPSED")."
printf '  Full log: %s\n' "$LOG" >&2
exit "$rc"
