# Testing Astrid

Use Swift Testing in `AstridTests/` for native logic and integration tests,
Vitest in `Frontend/tests/` for frontend logic and XCTest only for non-UI
performance measurement. Keep tests deterministic and isolated. Clean up
temporary files and avoid shared mutable state or real user data.

## Development checks

Run these from the repository root. The developer script checks and the
formatter regression tests exercise different scripts. Run both when
changing SwiftFormat tooling on macOS. See
[Checks before pushing](../CONTRIBUTING.md#checks-before-pushing) for which
ones a change needs.

| Check | Command | Environment |
| --- | --- | --- |
| Full local suite | `Scripts/check.sh` or `Scripts/check.sh --all` | Full [development setup](../CONTRIBUTING.md#local-development) |
| Swift tools, interface text and native tests | `Scripts/check.sh --swift` | macOS with Xcode and Node.js |
| Frontend checks and asset comparison | `Scripts/check.sh --frontend` | Node.js from [`.nvmrc`](../.nvmrc) with frontend dependencies |
| Workflow and shell checks | `Scripts/check-ci.sh` | actionlint and ShellCheck |
| Staged whitespace and formatting | `Scripts/check-staged.sh` | Git, SwiftFormat or Biome as applicable |
| Staged checks and error handling regression tests | `Scripts/test-checks.sh` | Git, SwiftFormat and installed frontend dependencies |
| Swift source formatting | `Scripts/swiftformat.sh --lint` | macOS or Linux |
| Formatter regression tests | `Scripts/check-swiftformat.sh` | macOS or Linux |
| SwiftLint baseline | `Scripts/swiftlint.sh lint --strict` | macOS with SwiftLint 0.65.1 |
| Launcher, lock and watcher | `Scripts/check-dev-scripts.sh` | macOS with Xcode, Node.js and installed frontend dependencies |
| Native tests | `Scripts/test.sh` | macOS with Xcode, foreground only |
| Interface text audit | `node Scripts/lib/audit-raw-strings.mjs` | Node.js from [`.nvmrc`](../.nvmrc) |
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
- If a live server is essential, use the [local Silo server](#local-silo-server).
  Never depend on production. Report unavailable features explicitly.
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
  downgrade selection, explicit fresh starts, launch locking, interruption
  before and after the replacement rename, and rollback conflicts; `PersistenceStorageExhaustionTests`
  fills a small isolated disk image to exercise genuine SQLite ENOSPC rollback
  and backup failure/retry; `PersistenceProcessTerminationTests` uses SIGKILL
  on an isolated child transaction process to verify rollback before commit
  and atomic durability after commit; `DownloadLibraryConsistencyTests` covers
  sync races, failed saves, detached drives and interrupted quality changes.
  Update the previous-schema fixtures whenever a new schema version is added.
  `Scripts/check-persistence.sh` is the mandatory gate: source audit, test
  suites and isolated packaged-app launch checks. `--tests` batches the selected
  suites in one test host with a shared timeout. CI runs the persistence
  suites with all other tests in one unsigned Debug build. This lets child
  processes run outside the App Sandbox. The launch checks use an isolated
  copy of that same Debug app. The release workflow repeats the launch checks
  on the signed Release build before packaging.
- Use Instruments for manual launch, artwork and playback profiling. Compare the
  results with the [performance budgets](PERFORMANCE.md#budgets).

## Local Silo server

`Scripts/silo-server.sh` runs a disposable Silo for checks that need a real
server, such as live events, scans, metadata refreshes and playback. Automated
tests must not depend on it.

```sh
brew install go postgresql@18 pgvector redis vips pkgconf ffmpeg
Scripts/silo-server.sh start    # prints the URL, accounts and password
Scripts/silo-server.sh api POST /scan '{"library_id":"1"}'
Scripts/silo-server.sh api --as viewer GET /catalog
Scripts/silo-server.sh stop
```

The first start needs a network connection and compiles Silo, which can take
over ten minutes on a busy Mac. An interrupted build picks up from Go's cache.
Later starts take seconds and keep their data. `start` is safe to repeat and
returns once the libraries are scanned. Agents should run the first start in
the background.

- Sign in to Astrid with the printed URL, `http://127.0.0.1:18090` by default,
  as `admin` or as the regular user `viewer`. `status` prints them again.
- The Movies and Shows libraries hold generated clips in H.264 and HEVC, some
  with several audio and subtitle tracks. Every audio track is silent, so check
  the selected track in the player rather than by ear. Add files to the printed
  media folder to test others, and keep generated ones silent too.
- `api` sends one `/api/v2` request and exits nonzero on an HTTP error.
- Live TV starts turned off. Turn it on with `PATCH /admin/tv/settings`, then
  add scheduled channels in the admin panel. Tuner and playlist channels also
  need a source, such as the synthetic one in Silo's own repository.
- `reset` deletes the accounts, libraries and watch history. The next start
  creates them again.
- All checkouts share one server and its data. Check `status` before you stop or
  reset it, in case another session is using it.
- Silo listens on every network interface and has no setting to change that.
  Stop it when you finish.

The script pins a Silo commit in `PINNED_REVISION`. Bump it when Astrid needs
newer server behaviour, or set `ASTRID_SILO_REVISION` to try one. Each commit
has its own build and data under `~/.cache/astrid/silo`. Delete the folders of
commits you no longer use while the server is stopped.

## Manual interface checks

Do not add UI test targets, drive the app or web view, simulate interaction
or automate screenshots. Check user-visible behaviour manually as needed.

For main window resizing, drag each edge and a corner inward with the sidebar expanded. Verify that the content stops at 900 × 640 points, can grow again, and keeps the same minimum after closing and reopening the window.

Move and resize the window, quit with ⌘Q and reopen Astrid. It should return to the same place. Repeat after closing the window, after quitting in full screen, and after unplugging the display it was on.

For keyboard use, put the pointer aside and press Tab from a fresh window. The first stop is **Skip to page**. Open a title from a card, go back and check that the same card has focus. Press ⌃↩ on a card for its menu, open and close Settings and a confirmation, and check that focus returns each time. During playback open Subtitles with ⇧⌘S, choose a track with the arrow keys and Return, and close the menu with Escape. Repeat with Keyboard Navigation on in System Settings and check that every player button shows a ring.

For VoiceOver, repeat the same journey with ⌘F5. Listen for the page name after opening a page, watched state and progress on cards, the explanation after a setting, the options of a dropdown inside a dialog, and results and errors as they appear. In the player check the scrubber and volume with ⌃⌥↑ and ⌃⌥↓, that an open menu hides what is behind it, and that Playing Next and connection notices are read out. Collapse to the mini player and check that its controls can be reached. Run Accessibility Inspector's audit on Home, a title, Settings and the player.

At 900 × 640, try 100%, 125%, 150% and 200% zoom with the sidebar collapsed. Repeat at a larger size and in full screen with Large and Extra Large text and Strong Text. Check long titles, mixed scripts, search focus under sticky headers and player labels. Switch profiles and verify that the previous profile’s text preferences clear.

Use these checks for browsing and playback accessibility.

- Focus and hover a clipped library name, poster title and episode link. Check that only clipped names show a tooltip, that the pointer can move onto it, and that Escape dismisses it without navigating away. In the Live TV guide, arrow past unavailable programmes and a fully unavailable row. Tab should still leave the guide.
- With VoiceOver, compare two movies with the same title and different years. Check the episode link opens the episode and the poster opens the series. Disconnect the test server and listen for the connection and Downloads announcements. Check a playable download and one pending removal, then reconnect.
- In Settings → Playback → Accessibility, follow the appearance and subtitle links. Search shortcuts by action and key. Try a profile with low-contrast badge colours and check the warning and High Contrast preview. Switching contrast should preserve the saved colours.
- With Normal timing and Keyboard Navigation enabled, move the pointer off the controls and Tab from the transport to Lower quality or Keep quality. Wait more than five seconds. The focused action should stay visible. Move focus back to the picture and check that the controls hide again.
- Try Normal, Extended and Always Visible with video playing. Leave focus on a toolbar button past eight seconds, then move focus away. Repeat with Switch Control. Check a paused video, a menu and a scrub. Try each Next Up choice at the end of an episode, including Play Now and Dismiss. Repeat in the mini player with Keyboard Navigation enabled. Switch to manual continuation during a countdown and check that playback waits for Play Now. Verify that disabling Next Up and reaching Still Watching both prevent automatic starts.
- Compare SDH, Forced, unavailable and burn-in tracks with the same language. Verify the selected track by ear or by caption content. With commentary hidden, check audio description, Show All Audio Tracks and the selected commentary track during direct play, remux and transcode.
- Check the playhead, buffered range, timestamps and subtitles on bright, dark and busy SDR and HDR footage. With Reduce Motion on, check sidebar navigation, poster hover, dialog buttons and native transport presses for unwanted movement.

Turn on Increase Contrast and Reduce Transparency in System Settings while Astrid is open. Text and lines should brighten in the pages and the player, and the background behind Settings and dialogs should turn solid. Turn them off again and check that both return.

With no saved server, open the connection screen on the same network as a Silo server. Allow local network access, pick the server under **On your network** and check that its address is filled in. The [local Silo server](#local-silo-server) does not advertise itself. Deny access and check that the screen says where to allow it.

Connect and sign in using only the keyboard, starting from a fresh launch without clicking. The address field should accept typing at once. Check Return, Tab, Shift+Tab and Escape on both screens, with keyboard navigation off and on in System Settings. Enter a wrong password and check that typing replaces it. Stop the server, submit again and check that the password is kept.

Turn on download notifications in Settings, start a download, switch to another app and wait for it to finish. Click the notification, which should open Downloads. Repeat with Low Data Mode on and check that the download waits.

Toggle a switch in Settings in both directions, including a quick reversal. Check that the thumb slides smoothly as the track changes colour. With macOS Reduce Motion enabled, both should change immediately.

For connection loss, scroll a library, then stop the test server. Verify
one **Connection lost** banner, disabled catalog actions and a working
sidebar. Try **Check connection** twice while the server is down. Restart
it and verify the same page and scroll position. Repeat with the network
disconnected and reconnect briefly before disconnecting again.

Repeat during buffered playback and while paused. Check that the player
stays visible, a stalled stream recovers at its saved position, and a
download plays from Downloads through the outage. Verify queued progress
syncs when the connection returns.

## 10. Playback testing

Use a scripted engine, controlled media, stub transport and injected clock.
Cover plan handling, startup, seek, pause, resume, track changes, progress
coalescing, interruption, recovery, unsupported media and teardown.
Verify real playback manually against [Playback](PLAYBACK.md) §§9.4 and 19.

## 14. Running tests locally

Run the Swift tests with `Scripts/test.sh`. It runs `xcodebuild test` in the
foreground, waits for the process to exit and reports the real exit status; it
writes the complete output to `build/astrid-tests.log` and prints a line-buffered
progress stream as the run proceeds:

```sh
Scripts/test.sh                        # the full AstridTests suite
Scripts/test.sh SuiteName              # one suite (XCTest class or Swift Testing suite)
Scripts/test.sh SuiteA SuiteB           # multiple suites in one run
Scripts/test.sh SuiteName/test         # one test, with or without "()"
Scripts/test.sh --list                 # list every test without running anything
Scripts/test.sh --status               # inspect the active run and its log
Scripts/test.sh --wait                 # wait for an active run to finish
```

Run the script directly without backgrounding or buffering its output.
You can run native tests in different worktrees at the same time. The runner
derives a stable bundle ID suffix from the physical checkout path for both the
Debug test host and test bundle, so runs do not share preferences with each
other or with the development app. Each worktree has its own log, state and
lock. A second run in the same worktree exits 3. Check `--status` and the log
during quiet periods.
The test host runs without a window, Dock icon or menu bar.
Never restart a quiet run. Only exit 0 counts as a pass. A timeout or
interruption leaves the run incomplete.

Read the failing assertion in the log, fix the cause and rerun the affected
suite. If the failure came from a full run, repeat that run once afterwards.
Report checks run, results,
skipped checks and limitations.

Direct Xcode runs and the fallback pipeline below use Astrid’s usual identity.
Run those in isolation. Use `Scripts/test.sh` for concurrent worktrees.

```sh
set -o pipefail
mkdir -p build

xcodebuild \
  -project Astrid.xcodeproj \
  -scheme Astrid \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/DerivedData \
  test \
  -only-testing:AstridTests \
  CODE_SIGNING_ALLOWED=NO \
  2>&1 | tee build/astrid-tests.log | grep --line-buffered -E '(error:|Test Case|Test Suite|TEST (SUCCEEDED|FAILED)|Executed [0-9]+ tests|failed on)'
```

Keep `pipefail` enabled so build failures propagate. See the
[CI workflow](../.github/workflows/ci.yml) for test build settings and
[frontend checks](../Frontend/README.md#commands) for Vitest and TypeScript.
