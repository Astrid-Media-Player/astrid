# Testing Astrid

Use Swift Testing in `AstridTests/` for native logic and integration tests,
Vitest in `Frontend/tests/` for frontend logic and XCTest only for non-UI
performance measurement. Keep tests deterministic and isolated. Clean up
temporary files and avoid shared mutable state or real user data.

## Development checks

Run these from the repository root. The developer script checks and the
formatter regression tests exercise different scripts. Run both when
changing SwiftFormat tooling on macOS.

| Check | Command | Environment |
| --- | --- | --- |
| Full local suite | `Scripts/check.sh` or `Scripts/check.sh --all` | Full [development setup](../CONTRIBUTING.md#local-development) |
| Swift tools, interface text and native tests | `Scripts/check.sh --swift` | macOS with Xcode and Node.js |
| Frontend checks and asset comparison | `Scripts/check.sh --frontend` | Node.js 22 with frontend dependencies |
| Workflow and shell checks | `Scripts/check-ci.sh` | actionlint and ShellCheck |
| Staged whitespace and formatting | `Scripts/check-staged.sh` | Git, SwiftFormat or Biome as applicable |
| Staged checks and error handling regression tests | `Scripts/test-checks.sh` | Git, SwiftFormat and installed frontend dependencies |
| Swift source formatting | `Scripts/swiftformat.sh --lint` | macOS or Linux |
| Formatter regression tests | `Scripts/check-swiftformat.sh` | macOS or Linux |
| SwiftLint baseline | `Scripts/swiftlint.sh lint --strict` | macOS with SwiftLint 0.65.1 |
| Launcher, lock and watcher | `Scripts/check-dev-scripts.sh` | macOS with Xcode |
| Native tests | `Scripts/test.sh` | macOS with Xcode, foreground only |
| Interface text audit | `node Scripts/lib/audit-raw-strings.mjs` | Node.js 22 as used in CI |
| Persistence source audit | `Scripts/check-persistence.sh --source` | Python 3 |
| Persistence regression suites | `Scripts/check-persistence.sh --tests` | macOS with Xcode, foreground only |
| Packaged persistence checks | `Scripts/check-persistence.sh --app PATH` | macOS with a packaged `Astrid.app` |

The full suite combines both targeted modes with workflow, shell, launcher,
regression and staged checks. It does not install npm dependencies or
regenerate the committed bundle. The staged check reads changed files from
the index into a temporary directory and uses the staged formatting
configurations. Review `git diff --cached` separately before committing.

For frontend changes, follow the [frontend commands](../Frontend/README.md#commands)
from `Frontend/`. If a platform prerequisite is missing, run the independent
checks you can and report exactly which checks remain unverified.

The formatter regression script creates a disposable source tree, checks
that lint identifies a violation without editing the file, applies the fix,
and verifies generated files stay untouched. It also simulates an outdated
executable with no network. A successful run exits zero. The real source
tree still needs its own lint pass.

## Coverage

- Test state transitions, cancellations, failures and recovery through
  injected dependencies. Check bridge payloads in Swift and TypeScript.
- Use a stub transport and [official Silo fixtures](https://github.com/Silo-Server/silo-server/tree/main/contracts/api/v2/fixtures).
  Record provenance in `AstridTests/Fixtures/SOURCE.txt`. Cover required,
  optional, missing, unknown, nullable and malformed fields, pagination,
  authentication failures and documented errors. Update fixtures with contracts.
- If a live server is essential, use a dedicated test instance, account and
  media. Never depend on production. Report unavailable features explicitly.
- Test SwiftData relationships, updates, deletion, server isolation and cache
  invalidation in memory. Verify migrations and reopening with controlled
  on-disk stores from previous schemas. `SchemaMigrationGuardTests` locks the
  released schema fingerprints and migration-plan coverage;
  `PersistenceMigrationTests` checks every previous schema with populated
  fixtures, and `PersistenceStartupTests` covers fresh, current, newer, corrupt,
  locked and unreadable stores plus failed-migration companion-file recovery.
  `PersistenceBackupTests` covers pre-migration online backups, WAL capture,
  backup validation, retention pruning, non-overwriting restore, interrupted
  restore cleanup and backup-failure blocking; `PersistencePreflightTests`
  covers read-only connection false positives; `PersistenceRuntimeFailureTests`
  injects save failures to verify rollback, tombstone ordering, error reporting
  and committed data visibility across a fresh container;
  `PersistenceIsolationTests` verifies separate context ownership and
  cross-owner rollback isolation; `PersistenceRecoveryTests` covers validated
  quarantine recovery and failure preservation; `PersistenceStorageExhaustionTests`
  fills a small isolated disk image to exercise genuine SQLite ENOSPC rollback
  and backup failure/retry; `PersistenceProcessTerminationTests` uses SIGKILL
  on an isolated child transaction process to verify rollback before commit
  and atomic durability after commit.
  Tests that spawn helper processes or disk images are disabled when the test
  host runs under the App Sandbox, as the ad-hoc signed CI test host does;
  `Scripts/check-persistence.sh --tests` runs them outside the sandbox through
  `Scripts/test.sh`, and CI invokes that gate as well.
  Update the previous-schema fixtures whenever a new schema version is added.
  `Scripts/check-persistence.sh` is the mandatory gate: source audit, test
  suites and isolated packaged-app launch checks. CI and the release workflow
  run it, and release packaging must not proceed when it fails.
- Use Instruments for manual launch, artwork and playback profiling.

## Manual interface checks

Do not add UI test targets, drive the app or web view, simulate interaction
or automate screenshots. Check user-visible behaviour manually as needed.

For main window resizing, drag each edge and a corner inward with the sidebar expanded. Verify that the content stops at 900 × 640 points, can grow again, and keeps the same minimum after closing and reopening the window.

Toggle a switch in Settings in both directions, including a quick reversal. Check that the thumb slides smoothly as the track changes colour. With macOS Reduce Motion enabled, both should change immediately.

## 10. Playback testing

Use a scripted engine, controlled media, stub transport and injected clock.
Cover plan handling, startup, seek, pause, resume, track changes, progress
coalescing, interruption, recovery, unsupported media and teardown.
Verify real playback manually against [Playback](PLAYBACK.md) §§9.4 and 19.

## 14. Running tests locally

Run the Swift tests with `Scripts/test.sh`. It runs `xcodebuild test` in the
foreground, waits for the process to exit and reports the real exit status; it
writes the complete output to `/tmp/astrid-tests.log` and prints a line-buffered
progress stream as the run proceeds:

```sh
Scripts/test.sh                        # the full AstridTests suite
Scripts/test.sh SuiteName              # one suite (XCTest class or Swift Testing suite)
Scripts/test.sh SuiteName/test         # one test, with or without "()"
Scripts/test.sh --list                 # list every test without running anything
Scripts/test.sh --status               # inspect the active run and its log
Scripts/test.sh --wait                 # wait for an active run to finish
```

Run the script directly without backgrounding or buffering its output.
A second run exits 3. Check `--status` and the log during quiet periods.
Never restart a quiet run. Only exit 0 counts as a pass. A timeout or
interruption leaves the run incomplete.

Read the failing assertion in the log, fix the cause and rerun the affected
suite before running the full suite once. Report checks run, results,
skipped checks and limitations.

The same pipeline without the script (for example in CI-like environments):

```sh
set -o pipefail

xcodebuild \
  -project Astrid.xcodeproj \
  -scheme Astrid \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/DerivedData \
  test \
  -only-testing:AstridTests \
  CODE_SIGNING_ALLOWED=NO \
  2>&1 | tee /tmp/astrid-tests.log | grep --line-buffered -E '(error:|Test Case|Test Suite|TEST (SUCCEEDED|FAILED)|Executed [0-9]+ tests|failed on)'
```

Keep `pipefail` enabled so build failures propagate. See the
[CI workflow](../.github/workflows/ci.yml) for ad-hoc signing and
[frontend checks](../Frontend/README.md#commands) for Vitest and TypeScript.
