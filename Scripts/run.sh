#!/usr/bin/env bash
#
# Build Astrid with the project's Apple Development identity and launch it.
#
# Why this exists
# ---------------
# Building with `CODE_SIGN_IDENTITY=-` produces an ad-hoc signature. macOS then
# treats every build as a different program for Keychain purposes, so reading
# the login session's item (`lewislarsen.Astrid.session`) asks for permission
# again and again, and an Entered-once "Always Allow" can never stick.
#
# Signing with the Apple Development identity the project already configures
# (Team BP5Z5ZGTG5) gives the app one stable identity, so the same item is read
# without a prompt. The item itself does not change security: it is still
# encrypted, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, and never synced.
#
# The build runs under the shared development build lock
# (build/Local/.astrid-build.lock), so it never overlaps a build started by
# Scripts/start-dev.sh or the Swift watcher.
#
# Usage: Scripts/run.sh [--no-launch]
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

cd "$SCRIPT_DIR/.." || exit 1
ROOT="$PWD"

if [ "${1:-}" != "--no-launch" ] && [ $# -gt 0 ]; then
  echo "error: unknown option: $1 (usage: Scripts/run.sh [--no-launch])" >&2
  exit 2
fi

STATE_DIR="$(dev_state_dir "$ROOT")"
mkdir -p "$STATE_DIR" "$(dev_pids_dir "$ROOT")"

# One instance only: a second copy of the same bundle makes macOS choose
# between two claimants when a sign-in redirect comes back. Stop any
# development instance the launcher may own first, too.
dev_stop_app "$ROOT"

if ! dev_build_app "$ROOT" "$STATE_DIR/build.log"; then
  dev_error "the build failed (full log: $STATE_DIR/build.log)."
  exit 1
fi

APP="$(dev_app_path "$ROOT")"

# Say plainly which identity the built app carries: an ad-hoc build would
# re-introduce the Keychain prompt this script exists to avoid.
SIGNATURE_INFO="$(codesign -dv "$APP" 2>&1 || true)"
case "$SIGNATURE_INFO" in
  *Signature=adhoc*)
    echo "error: the app was signed ad-hoc, so Keychain access will prompt." >&2
    echo "       Check 'Signing & Capabilities' for the Astrid target." >&2
    exit 1
    ;;
esac

if [ "${1:-}" = "--no-launch" ]; then
  exit 0
fi

open -n "$APP"
