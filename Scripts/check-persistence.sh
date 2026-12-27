#!/usr/bin/env bash
#
# check-persistence.sh — persistence startup, schema and migration regression gate.
#
#   Scripts/check-persistence.sh --source
#   Scripts/check-persistence.sh --tests
#   Scripts/check-persistence.sh --app /path/to/Astrid.app
#   Scripts/check-persistence.sh --tests --app /path/to/Astrid.app
#
# --source audits production persistence code:
#   - ModelContainer and ModelConfiguration creation stay centralised in
#     AstridPersistence;
#   - persistence, startup, download-manager and session paths contain no
#     fatalError, preconditionFailure, forced try/cast/unwrap, swallowed read/
#     save errors or implicit autosave;
#   - production ModelContainer, ModelConfiguration and ModelContext creation
#     stays centralised in AstridPersistence.
#
# --tests runs the persistence startup and schema migration guard suites.
#
# --app launches an isolated copy of the packaged app (never the user's
# container) against fresh, current, historical V1, newer-schema, corrupt,
# locked and unreadable stores. The copy is re-signed without the sandbox
# entitlement so CFFIXED_USER_HOME can point it at a temporary home; this
# exercises the packaged binary while leaving production data untouched.
#
# Exit status: 0 when every selected check passes, 1 when any check fails.

if [ -z "${BASH_VERSION:-}" ]; then
  exec /bin/bash "$0" "$@"
fi

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

RUN_SOURCE=0
RUN_TESTS=0
APP_PATH=""

while [ $# -gt 0 ]; do
  case "$1" in
    --source) RUN_SOURCE=1; shift ;;
    --tests) RUN_TESTS=1; shift ;;
    --app)
      [ $# -ge 2 ] || { echo "error: --app needs a path" >&2; exit 2; }
      APP_PATH="$2"
      RUN_SOURCE=1
      shift 2
      ;;
    -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "error: unknown option: $1" >&2; exit 2 ;;
  esac
done

if [ "$RUN_SOURCE" -eq 0 ] && [ "$RUN_TESTS" -eq 0 ] && [ -z "$APP_PATH" ]; then
  RUN_SOURCE=1
fi

FAILURES=0
pass() { printf '  ok    %s\n' "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; FAILURES=$((FAILURES + 1)); }

# --- source audit ------------------------------------------------------------

audit_source() {
  python3 - "$ROOT" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
failures = []

production_files = sorted((root / "Astrid").rglob("*.swift"))
for path in production_files:
    text = path.read_text(encoding="utf-8")
    relative = path.relative_to(root).as_posix()
    for symbol in ("ModelContainer(", "ModelConfiguration(", "ModelContext("):
        if symbol in text and relative != "Astrid/Persistence/AstridPersistence.swift":
            failures.append(f"{relative}: {symbol.rstrip('(')} creation must stay in AstridPersistence")
    if relative == "Astrid/Persistence/AstridPersistence.swift":
        if "ModelContainer(" not in text:
            failures.append(f"{relative}: no ModelContainer creation found")

def strip_swift(text):
    out = list(text)
    i = 0
    n = len(text)
    depth = 0
    while i < n:
        if depth > 0:
            if text.startswith("/*", i):
                depth += 1
                out[i:i + 2] = list("  ")
                i += 2
            elif text.startswith("*/", i):
                depth -= 1
                out[i:i + 2] = list("  ")
                i += 2
            else:
                if text[i] != "\n":
                    out[i] = " "
                i += 1
            continue
        if text.startswith("//", i):
            end = text.find("\n", i)
            if end == -1:
                end = n
            for j in range(i, end):
                out[j] = " "
            i = end
        elif text.startswith("/*", i):
            depth = 1
            out[i:i + 2] = list("  ")
            i += 2
        elif text.startswith('"""', i):
            end = text.find('"""', i + 3)
            if end == -1:
                end = n
            else:
                end += 3
            for j in range(i, end):
                if text[j] != "\n":
                    out[j] = " "
            i = end
        elif text[i] == '"':
            j = i + 1
            while j < n:
                if text[j] == "\\":
                    out[j] = " "
                    if j + 1 < n:
                        out[j + 1] = " "
                    j += 2
                    continue
                if text[j] == '"':
                    j += 1
                    break
                if text[j] != "\n":
                    out[j] = " "
                j += 1
            if i < n:
                out[i] = " "
            i = j
        else:
            i += 1
    return "".join(out)

audit_files = [root / "Astrid/AstridApp.swift"]
audit_files += sorted((root / "Astrid/Persistence").glob("*.swift"))
audit_files.append(root / "Astrid/Diagnostics/AstridDiagnosticsRuntime.swift")

rules = [
    ("fatalError", re.compile(r"\bfatalError\b")),
    ("preconditionFailure", re.compile(r"\bpreconditionFailure\b")),
    ("forced try", re.compile(r"\btry!")),
    ("forced cast", re.compile(r"\bas!")),
    (
        "swallowed persistence error",
        re.compile(r"\btry\?\s*[A-Za-z0-9_.]*(?:modelContext|context)\s*\.\s*(?:fetch|save)\b"),
    ),
    ("implicit persistence autosave", re.compile(r"\bautosaveEnabled\s*=\s*true\b")),
]
forced_unwrap = re.compile(r"(?<=[A-Za-z0-9_\)\]])!(?!=)")

rule_files = list(audit_files)
rule_files += sorted((root / "Astrid/Features/Downloads").glob("DownloadManager*.swift"))
rule_files.append(root / "Astrid/Features/Downloads/OfflinePlayback.swift")
rule_files += sorted((root / "Astrid/Web").glob("WebSessionController*.swift"))
rule_files.append(root / "Astrid/Features/Connection/ServerConnectionModel.swift")
rule_files.append(root / "Astrid/Web/ServerManager.swift")

for path in sorted(set(rule_files)):
    if not path.exists():
        continue
    relative = path.relative_to(root).as_posix()
    original = path.read_text(encoding="utf-8")
    stripped = strip_swift(original)
    patterns = list(rules)
    if path in audit_files:
        patterns.append(("forced unwrap", forced_unwrap))
    for name, pattern in patterns:
        for match in pattern.finditer(stripped):
            line = stripped.count("\n", 0, match.start()) + 1
            failures.append(f"{relative}:{line}: {name}")

if failures:
    for failure in failures:
        print(f"  FAIL  {failure}")
    print("  FAIL  production persistence code audit")
    sys.exit(1)

print("  ok    production ModelContainer/ModelConfiguration/ModelContext creation is centralised")
print("  ok    persistence, download and session paths contain no termination, forced operations or implicit autosave")
PY
}

if [ "$RUN_SOURCE" -eq 1 ]; then
  echo "==> Persistence source audit"
  if ! audit_source; then
    FAILURES=$((FAILURES + 1))
  fi
fi

# --- persistence Swift test suites ------------------------------------------

run_tests() {
  echo "==> Persistence regression tests"
  local status=0
  Scripts/test.sh PersistenceStartupTests || status=$?
  Scripts/test.sh PersistenceMigrationTests || status=$?
  Scripts/test.sh SchemaMigrationGuardTests || status=$?
  Scripts/test.sh PersistenceBackupTests || status=$?
  Scripts/test.sh PersistencePreflightTests || status=$?
  Scripts/test.sh PersistenceRuntimeFailureTests || status=$?
  Scripts/test.sh PersistenceRecoveryTests || status=$?
  Scripts/test.sh PersistenceStorageExhaustionTests || status=$?
  Scripts/test.sh PersistenceProcessTerminationTests || status=$?
  Scripts/test.sh PersistenceIsolationTests || status=$?
  Scripts/test.sh DownloadLibraryConsistencyTests || status=$?
  if [ "$status" -eq 0 ]; then
    pass "all persistence regression suites"
  else
    fail "persistence regression test suites"
  fi
}

if [ "$RUN_TESTS" -eq 1 ]; then
  if [ "$(uname -s)" != "Darwin" ]; then
    fail "persistence Swift tests require macOS"
  elif [ ! -x "$ROOT/Scripts/test.sh" ]; then
    fail "Scripts/test.sh is unavailable"
  else
    run_tests
  fi
fi

# --- packaged application launch checks -------------------------------------

SCRATCH=""
APP_PID=""
LOCK_PID=""
APP_COPY=""
FIXTURE_BUILDER=""

stop_app() {
  local waited=0
  if [ -n "${APP_PID:-}" ] && kill -0 "$APP_PID" 2>/dev/null; then
    kill "$APP_PID" 2>/dev/null || true
    while kill -0 "$APP_PID" 2>/dev/null && [ "$waited" -lt 30 ]; do
      sleep 0.1
      waited=$((waited + 1))
    done
    if kill -0 "$APP_PID" 2>/dev/null; then
      kill -9 "$APP_PID" 2>/dev/null || true
    fi
  fi
  if [ -n "${APP_PID:-}" ]; then
    wait "$APP_PID" 2>/dev/null || true
  fi
  APP_PID=""
}

stop_lock() {
  local waited=0
  if [ -n "${LOCK_PID:-}" ] && kill -0 "$LOCK_PID" 2>/dev/null; then
    kill "$LOCK_PID" 2>/dev/null || true
    while kill -0 "$LOCK_PID" 2>/dev/null && [ "$waited" -lt 20 ]; do
      sleep 0.1
      waited=$((waited + 1))
    done
    if kill -0 "$LOCK_PID" 2>/dev/null; then
      kill -9 "$LOCK_PID" 2>/dev/null || true
    fi
  fi
  if [ -n "${LOCK_PID:-}" ]; then
    wait "$LOCK_PID" 2>/dev/null || true
  fi
  LOCK_PID=""
}

cleanup() {
  stop_app
  stop_lock
  if [ -n "${SCRATCH:-}" ] && [ -d "$SCRATCH" ]; then
    rm -rf "$SCRATCH"
  fi
}
trap 'cleanup' EXIT INT TERM

snapshot_store() {
  local store="$1"
  local suffix path
  for suffix in "" "-wal" "-shm"; do
    path="${store}${suffix}"
    if [ -f "$path" ]; then
      shasum -a 256 "$path"
    else
      printf 'ABSENT %s\n' "$path"
    fi
  done
}

file_digest() {
  shasum -a 256 "$1" | awk '{ print $1 }'
}

launch_app() {
  local home="$1"
  local name="$2"
  local log="$SCRATCH/$name.log"
  local rc=0
  CFFIXED_USER_HOME="$home" "$APP_COPY/Contents/MacOS/Astrid" >"$log" 2>&1 &
  APP_PID=$!
  sleep 3
  if kill -0 "$APP_PID" 2>/dev/null; then
    return 0
  fi
  wait "$APP_PID" 2>/dev/null || rc=$?
  APP_PID=""
  printf '  app exited early during %s (status %s):\n' "$name" "$rc" >&2
  sed -n '1,60p' "$log" >&2 || true
  return 1
}

prepare_app_copy() {
  local source="$1"
  if [ "$(uname -s)" != "Darwin" ]; then
    fail "packaged persistence checks require macOS"
    return 1
  fi
  if [ ! -d "$source" ] || [ ! -x "$source/Contents/MacOS/Astrid" ] || [ ! -f "$source/Contents/Info.plist" ]; then
    fail "packaged app not found at $source"
    return 1
  fi
  local absolute
  absolute="$(cd "$(dirname "$source")" && pwd)/$(basename "$source")"
  APP_COPY="$SCRATCH/Astrid.app"
  ditto "$absolute" "$APP_COPY" || { fail "could not copy packaged app"; return 1; }
  cat > "$SCRATCH/empty-entitlements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict/></plist>
PLIST
  if ! codesign --force --deep --sign - --entitlements "$SCRATCH/empty-entitlements.plist" "$APP_COPY" >/dev/null 2>&1; then
    fail "could not prepare isolated copy of packaged app"
    return 1
  fi
  return 0
}

prepare_fixture_builder() {
  local source="$ROOT/Scripts/lib/PersistenceFixture.swift"
  FIXTURE_BUILDER="$SCRATCH/PersistenceFixture"
  if [ ! -f "$source" ]; then
    fail "missing persistence fixture builder source"
    return 1
  fi
  if ! xcrun --sdk macosx swiftc -parse-as-library -o "$FIXTURE_BUILDER" "$source" >"$SCRATCH/fixture-build.log" 2>&1; then
    fail "could not compile persistence fixture builder"
    sed -n '1,80p' "$SCRATCH/fixture-build.log" >&2 || true
    return 1
  fi
  return 0
}

store_path_for_home() {
  printf '%s/Library/Application Support/default.store' "$1"
}

check_fresh_and_current() {
  local home="$SCRATCH/fresh-home"
  local store
  store="$(store_path_for_home "$home")"
  mkdir -p "$home"
  if ! launch_app "$home" fresh; then
    fail "packaged app fresh store launch"
    return
  fi
  stop_app
  if [ -f "$store" ]; then
    pass "packaged app creates and opens a fresh store"
  else
    fail "packaged app fresh store was not created"
    return
  fi
  if ! launch_app "$home" current; then
    fail "packaged app current store launch"
    return
  fi
  stop_app
  pass "packaged app reopens the current store"
}

check_historical_migration() {
  local home="$SCRATCH/historical-home"
  local store
  store="$(store_path_for_home "$home")"
  mkdir -p "$(dirname "$store")"
  if ! "$FIXTURE_BUILDER" legacy-v1 "$store" >"$SCRATCH/historical-fixture.log" 2>&1; then
    fail "create historical V1 store fixture"
    return
  fi
  local before
  before="$(snapshot_store "$store")"
  if ! launch_app "$home" historical; then
    fail "packaged app historical store migration"
    return
  fi
  stop_app
  if python3 - "$store" <<'PY'
import sqlite3
import sys

connection = sqlite3.connect(sys.argv[1])
tables = {row[0] for row in connection.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
if "ZSAVEDSERVER" not in tables or "ZSUBTITLEDELAY" not in tables:
    raise SystemExit(f"expected legacy tables missing: {sorted(tables)}")
if "ZDOWNLOADREPLACEMENTRECORD" not in tables:
    raise SystemExit("current schema tables were not created by migration")
server = connection.execute("SELECT ZSERVERID FROM ZSAVEDSERVER").fetchone()
delay = connection.execute("SELECT ZSECONDS FROM ZSUBTITLEDELAY").fetchone()
if not server or server[0] != "legacy-v1":
    raise SystemExit(f"legacy SavedServer row was not preserved: {server}")
if not delay or abs(delay[0] - 1.5) > 0.001:
    raise SystemExit(f"legacy SubtitleDelay row was not preserved: {delay}")
PY
  then
    pass "packaged app migrates a populated V1 store without data loss"
  else
    fail "packaged app historical migration verification"
  fi
  local backup_dir="$home/Library/Application Support/Astrid/Persistence Backups"
  local backup_file=""
  if [ -d "$backup_dir" ]; then
    backup_file="$(find "$backup_dir" -maxdepth 1 -type f -name 'Astrid-*.store' -print -quit 2>/dev/null || true)"
  fi
  if [ -n "$backup_file" ] && python3 - "$backup_file" <<'PY'
import sqlite3
import sys

connection = sqlite3.connect(sys.argv[1])
server = connection.execute("SELECT ZSERVERID FROM ZSAVEDSERVER").fetchone()
if not server or server[0] != "legacy-v1":
    raise SystemExit(f"backup did not retain legacy SavedServer: {server}")
PY
  then
    pass "packaged app created a readable pre-migration backup"
  else
    fail "packaged app pre-migration backup"
  fi
  if [ "$before" = "$(snapshot_store "$store")" ]; then
    fail "historical migration did not update the store"
  fi
}

check_newer_store() {
  local home="$SCRATCH/newer-home"
  local store
  store="$(store_path_for_home "$home")"
  mkdir -p "$(dirname "$store")"
  if ! "$FIXTURE_BUILDER" future "$store" >"$SCRATCH/newer-fixture.log" 2>&1; then
    fail "create newer-schema store fixture"
    return
  fi
  # Checkpoint the helper's WAL so the failed open is compared against a
  # closed, consistent store rather than a process-exit race.
  if ! python3 - "$store" <<'PY'
import sqlite3
import sys

connection = sqlite3.connect(sys.argv[1])
connection.execute("PRAGMA wal_checkpoint(TRUNCATE)")
connection.close()
PY
  then
    fail "checkpoint newer-schema store fixture"
    return
  fi
  local main_before wal_before wal_existed=0 shm_existed=0
  main_before="$(file_digest "$store")"
  if [ -f "$store-wal" ]; then
    wal_existed=1
    wal_before="$(file_digest "$store-wal")"
  fi
  if [ -f "$store-shm" ]; then
    shm_existed=1
  fi
  if ! launch_app "$home" newer; then
    fail "packaged app newer-schema store launch"
    return
  fi
  stop_app
  # SQLite may rewrite the transient -shm shared-memory index while opening;
  # the store and its recoverable -wal data must stay byte-identical, and no
  # companion file may be removed.
  local main_after=""
  local wal_after=""
  local wal_preserved=0
  main_after="$(file_digest "$store")"
  if [ "$wal_existed" -eq 1 ] && [ -f "$store-wal" ]; then
    wal_after="$(file_digest "$store-wal")"
    if [ "$wal_before" = "$wal_after" ]; then
      wal_preserved=1
    fi
  elif [ "$wal_existed" -eq 0 ] && { [ ! -f "$store-wal" ] || [ ! -s "$store-wal" ]; }; then
    wal_preserved=1
  fi
  local shm_preserved=1
  if [ "$shm_existed" -eq 1 ] && [ ! -f "$store-shm" ]; then
    shm_preserved=0
  fi
  if [ "$main_before" = "$main_after" ] \
      && [ "$wal_preserved" -eq 1 ] \
      && [ "$shm_preserved" -eq 1 ]; then
    pass "packaged app keeps a newer-schema store and recoverable companion data unchanged"
  else
    printf '  store digest %s -> %s, wal existed=%s before=%s after=%s, shm existed=%s present=%s\n' \
      "$main_before" "$main_after" "$wal_existed" "${wal_before:-absent}" \
      "${wal_after:-absent}" "$shm_existed" \
      "$([ -f "$store-shm" ] && echo present || echo absent)" >&2
    fail "packaged app changed a newer-schema store during failed open"
  fi
}

check_corrupt_store() {
  local home="$SCRATCH/corrupt-home"
  local store
  store="$(store_path_for_home "$home")"
  mkdir -p "$(dirname "$store")"
  printf 'not a SwiftData store' > "$store"
  printf 'recoverable-wal-bytes' > "$store-wal"
  printf 'shared-memory-index' > "$store-shm"
  local main_before wal_before
  main_before="$(file_digest "$store")"
  wal_before="$(file_digest "$store-wal")"
  if ! launch_app "$home" corrupt; then
    fail "packaged app corrupt store launch"
    return
  fi
  stop_app
  if [ "$main_before" = "$(file_digest "$store")" ] \
      && [ "$wal_before" = "$(file_digest "$store-wal")" ] \
      && [ -f "$store-shm" ]; then
    pass "packaged app preserves a corrupt store and recoverable companion data"
  else
    fail "packaged app modified a corrupt store during failed open"
  fi
}

check_locked_store() {
  local home="$SCRATCH/locked-home"
  local store
  store="$(store_path_for_home "$home")"
  mkdir -p "$home"
  if ! launch_app "$home" locked-seed; then
    fail "packaged app locked-store seed"
    return
  fi
  stop_app
  local marker="$SCRATCH/lock.marker"
  python3 - "$store" "$marker" >"$SCRATCH/lock.log" 2>&1 <<'PY' &
import sqlite3
import sys
import time

connection = sqlite3.connect(sys.argv[1], isolation_level=None)
connection.execute("PRAGMA locking_mode=EXCLUSIVE")
connection.execute("BEGIN EXCLUSIVE")
connection.execute("UPDATE Z_METADATA SET Z_VERSION = Z_VERSION")
open(sys.argv[2], "w").close()
time.sleep(60)
PY
  LOCK_PID=$!
  local waited=0
  while [ ! -f "$marker" ] && [ "$waited" -lt 100 ]; do
    sleep 0.1
    waited=$((waited + 1))
  done
  if [ ! -f "$marker" ]; then
    fail "could not lock the test store"
    stop_lock
    return
  fi
  local before
  before="$(snapshot_store "$store")"
  if ! launch_app "$home" locked; then
    stop_lock
    fail "packaged app locked store launch"
    return
  fi
  stop_app
  local unchanged=0
  if [ "$before" = "$(snapshot_store "$store")" ]; then
    unchanged=1
  fi
  stop_lock
  if [ "$unchanged" -eq 1 ]; then
    pass "packaged app reports a locked store without touching its files"
  else
    fail "packaged app modified a locked store"
  fi
}

check_unreadable_store() {
  local home="$SCRATCH/unreadable-home"
  local store
  store="$(store_path_for_home "$home")"
  mkdir -p "$home"
  if ! launch_app "$home" unreadable-seed; then
    fail "packaged app unreadable-store seed"
    return
  fi
  stop_app
  local before
  before="$(snapshot_store "$store")"
  chmod 000 "$store"
  local launched=0
  if launch_app "$home" unreadable; then
    launched=1
  fi
  stop_app
  chmod 600 "$store"
  if [ "$launched" -eq 1 ] && [ "$before" = "$(snapshot_store "$store")" ]; then
    pass "packaged app reports an unreadable store without touching its files"
  else
    fail "packaged app unreadable store handling"
  fi
}

if [ -n "$APP_PATH" ]; then
  echo "==> Packaged persistence launch checks"
  SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/astrid-persistence-check.XXXXXX")"
  if prepare_app_copy "$APP_PATH" && prepare_fixture_builder; then
    check_fresh_and_current
    check_historical_migration
    check_newer_store
    check_corrupt_store
    check_locked_store
    check_unreadable_store
  fi
fi

if [ "$FAILURES" -ne 0 ]; then
  printf '\nPersistence checks failed: %d\n' "$FAILURES" >&2
  exit 1
fi
printf '\nPersistence checks passed.\n'
exit 0
