# Contributing to Astrid

Consult the [architecture guide](docs/ARCHITECTURE.md) when making structural
changes or working across component boundaries. Coding agents must follow
[AGENTS.md](AGENTS.md) and consult the references relevant to their task.
Keep changes focused and accessible by keyboard. Explain the reason for the
change, checks run and any limitations in the pull request. Update guides
when behaviour or setup changes.

Prefer Apple frameworks. Justify new dependencies against maintenance,
licensing, security, performance, size and macOS 15.8 compatibility.
Keep secrets, signing material and personal media out of Git. Telemetry
and analytics require explicit approval. Respect Silo’s branding and licences.

## Reuse and duplication

Astrid follows DRY (Don't Repeat Yourself): each rule, value or behaviour has
one owner, and other code uses that owner. This section is the canonical
guidance for code, styling, tests and documentation.

### Before adding code

1. Search for an existing component, hook, utility, service, model or token
   that does the job. Search by behaviour as well as by name.
2. Use it as it is, or extend it when the new case is the same concept. Do not
   build a second system for substantially the same purpose.
3. Add something new only when nothing fits, and put it with its owner below.

| Kind | Owner |
|---|---|
| Business rules, server state and application state | Swift, in the [layer that owns it](docs/ARCHITECTURE.md#1-application-layers) |
| Silo requests, errors and diagnostics | `Astrid/Networking/` |
| Bridge messages and payload types | The two files in the [bridge contract](docs/ARCHITECTURE.md#3-bridge) |
| React components, hooks and helpers | `Frontend/src/components/`, `hooks/` and `utils/` |
| Shared native views and styles | `Astrid/Features/Shared/` |
| Colours, type, spacing and radii | `Frontend/src/styles/tokens.css` |
| Choice of control, container and icon | [UI guidelines](docs/UI-GUIDELINES.md) |
| Test stubs, doubles and fixtures | The `*Support.swift` and `*TestDoubles.swift` files and `Fixtures/` in `AstridTests/` |

Name a constant or configuration value once, beside the code that owns it.
Derive state from its source instead of storing a second copy that needs
syncing.

### Across Swift and React

Swift evaluates business rules and sends the result over the bridge. React
formats and displays it. If a screen needs a new decision, add a field to the
payload instead of recreating the rule in TypeScript.

Some values have to exist in both languages. Bridge payloads are declared on
both sides, and `AstridTokens.swift` mirrors `tokens.css` for native views.
Change both sides together. For any new mirror, name the source in a comment
and explain in the pull request why one copy will not do.

### When to consolidate

Consolidate code when the copies express the same rule and must change
together. Leave similar code separate when it serves different concepts or
is likely to change for different reasons. DRY is about duplicated knowledge,
not matching lines.

Do not add an abstraction for a single caller or a hypothetical future one.
If sharing code needs mode flags or extra layers that make callers harder to
follow, keep the copies. Splitting a large view or injecting a dependency for
tests is still fine with one caller.

When you replace an implementation, move its callers and delete the old code,
styles and tests in the same change. Consolidate duplicates your change
touches. Report unrelated ones instead of widening the pull request.

### Documentation

Keep each rule in one document and link to it from the others. A summary may
state the rule in a sentence, but the detail stays with its owner. Fix
links when you rename a heading.

## Local development

Run commands from the repository root. For the full suite use macOS,
Xcode 27 or later, the Node.js LTS version pinned in [`.nvmrc`](.nvmrc) with
npm, Git, actionlint and ShellCheck. With nvm, run `nvm install` from the repo
root to install and activate the pinned version.
On a Mac with Homebrew, install the two shell and workflow checkers with
`brew install actionlint shellcheck`. CI uses actionlint 1.7.12.

For a full environment check, install frontend dependencies and run
`Scripts/check.sh`. For ordinary changes, select [only the applicable
checks](#checks-before-pushing). Run `Scripts/doctor.sh` for setup problems.

The doctor checks tool discovery, Xcode, frontend dependencies and write
permissions, and can fetch both pinned Swift tools. It diagnoses the full
Mac environment, so Linux users should expect a nonzero result. See the
[development checks](docs/TESTING.md#development-checks) for portable commands.
The full suite runs native tests in the foreground and preserves the first
failure status while reporting other independent results.

Run `Scripts/swiftlint.sh --version` to verify SwiftLint 0.65.1 and
`Scripts/swiftlint.sh lint --strict` to check the baseline. On macOS the
wrapper can download and verify `portable_swiftlint.zip` using the same
[bootstrap prerequisites](#swift-formatting) as SwiftFormat. For offline
use, put that archive in
`${XDG_CACHE_HOME:-$HOME/.cache}/astrid/swiftlint/0.65.1/` or provide the
exact version on PATH. Update the release version and digest together in
`Scripts/swiftlint.sh` when upgrading. The SwiftLint baseline records
existing violations so new ones fail CI.
Remove resolved entries and avoid adding new exceptions.
Keep the checkout on a direct path, as SwiftLint can miss baseline matches
through symlinks.

- `Scripts/run.sh` builds and launches the signed Debug app with bundled assets.
  Use an Apple Development signature for sign-in to avoid repeated Keychain prompts.
- `Scripts/build-app.sh` builds Debug into `build/Local` under the shared build lock.
- For live editing, let `Scripts/start-dev.sh` own Vite,
  Xcode builds and the app. Use one launcher per worktree. Use
  `--no-launch` to skip launching or `ASTRID_WATCH_DEBOUNCE_MS` to adjust
  the delay before rebuilding (default 600 ms).
- `Scripts/silo-server.sh start` runs a [local Silo server](docs/TESTING.md#local-silo-server)
  to sign in to and test against.
  Use fixtures for routine tests.
- The launcher manages `Frontend/dev-server.mjs` and `Scripts/watch-swift.sh`.
  Their process, lock and session helpers in `Scripts/lib/dev-lib.sh` and
  `dev-setsid.c` are internal. Do not start duplicate watchers or servers.

T3 worktree creation skips dependency installation. Dev and Check call
`Scripts/ensure-frontend.sh` to install missing tools or refresh dependencies
when the lockfile is newer than npm's installed lockfile. For manual setup
or lockfile changes that preserve timestamps,
run `(cd Frontend && npm ci)` before starting live development.
Each launcher tries loopback port 5173 and uses the next available port if busy.
It prints the URL and passes the bound port to Astrid on launch and rebuild.
Use `Scripts/start-dev.sh --port 5174` or set `ASTRID_WEB_DEV_SERVER_PORT` to
require a particular port. An occupied override fails before the build.

[Native tests](docs/TESTING.md#14-running-tests-locally) can run concurrently
in different worktrees through `Scripts/test.sh`.

Debug builds use the bundle ID `lewislarsen.Astrid.debug`, so their database,
preferences, downloads and Keychain sessions are separate from the released
app's. Development builds from different worktrees still share that data with
each other. macOS sends the browser sign-in redirect to one app only, usually
the copy in `/Applications`, which discards a redirect it did not start. Use
password or device sign-in in a Debug build while the released app is installed.

Check `build/dev/` for build, Vite, watcher and app logs. A failed rebuild
leaves the previous app running. Fix the error and save again.

## Swift formatting

Use the same commands locally and in CI. No global installation is required.

```sh
Scripts/swiftformat.sh --version    # verify or fetch SwiftFormat 0.64.8
Scripts/swiftformat.sh --lint       # check without edits
Scripts/swiftformat.sh format       # apply fixes, then review the diff
```

Both operations default to `Astrid` and `AstridTests`, keeping dependencies
and build products out of scope. Append repository-relative paths under
either tree to narrow the operation. The root `.swiftformat` excludes
`*.generated.swift` and targets Swift 6.2 syntax in the project's Swift 5
language mode. Checks ignore the formatter's file cache.

The Bash script accepts an exact version on PATH. Otherwise it fetches a
[release archive](https://github.com/nicklockwood/SwiftFormat/releases/tag/0.64.8)
with curl and verifies SHA-256 with sha256sum or shasum before extracting
with unzip. This works without Homebrew, SwiftPM, Xcode or administrator
access. Automatic downloads cover macOS (universal) and Linux x86_64 and
arm64. Linux support is for formatting only.

For offline use, put the matching executable on PATH or copy the archive
named in the download message to
`${XDG_CACHE_HOME:-$HOME/.cache}/astrid/swiftformat/0.64.8/`.
The script verifies cached archives on every run. Set `XDG_CACHE_HOME`
to an absolute writable directory that permits execution if the default
cache is restricted. For a checksum failure, remove the affected archive
and retry from a trusted connection. Run `Scripts/check-swiftformat.sh`
to test lint failures, fixes and exclusions on disposable files.

### Troubleshooting SwiftFormat

- **Shell cannot find SwiftFormat.** Run `Scripts/swiftformat.sh --version`
  in the failing shell. A missing Homebrew directory on PATH is fine.
  If the wrapper itself cannot start, check the working directory and
  executable permissions with `pwd` and `ls -l Scripts/swiftformat.sh`.
- **Cache is read-only or blocks execution.** Choose a writable location
  that allows executables. For example, if the checkout permits execution,
  run `XDG_CACHE_HOME="$PWD/build/tool-cache" Scripts/swiftformat.sh --lint`.
  Use the same cache location for subsequent commands.
- **Lint reports a file.** For example, to fix only the app entry point,
  run `Scripts/swiftformat.sh format Astrid/AstridApp.swift`. Inspect
  `git diff -- Astrid/AstridApp.swift` and rerun the full lint check.

### Updating the formatter

Update the version and all three release archive digests together in
`Scripts/swiftformat.sh`. Check the upstream release digests and update the
version examples in this guide. CI keys its archive cache
by operating system, architecture and wrapper contents. Test with an empty
cache and no matching formatter on PATH, then repeat with the warm cache.
Follow the [Swift tooling gates](#checks-before-pushing) and review
any newly reported violations before changing formatting rules.

## Frontend

Follow the [UI guidelines](docs/UI-GUIDELINES.md). For changes to interface
strings, complete the interface text checks below before building. Run the
[frontend checks](Frontend/README.md#commands) and commit the rebuilt
`Frontend/dist/` alongside the source. Xcode packages it into `Resources/WebAssets`.

## UI changes

Every change a user can see needs approved mockups before implementation.
This covers layout, styling, visible text, motion, the native player, windows
and menus.

### Mockups

Show the mockups to the developer and get explicit approval before writing
interface code.

- Start from the current screen. Use Astrid's real components, tokens,
  typography, spacing and icons from the [UI guidelines](docs/UI-GUIDELINES.md),
  and follow macOS conventions. Do not present a generic concept.
- Use realistic content and the exact proposed text. For a change to an
  existing screen, show the current and proposed versions together.
- Show each state the change affects: default, hover, keyboard focus, selected,
  disabled, loading, empty and error.
- Show the minimum and a large window size, and full screen, wherever the
  change looks different in them. The minimum size is in
  [Manual interface checks](docs/TESTING.md#manual-interface-checks).
- Show light and dark appearances for anything that follows the system
  appearance, such as menus and alerts. Astrid's own screens are always dark.
  Include Increase Contrast and Reduce Transparency when the change affects
  them.
- Describe motion with key frames or a short prototype, including its Reduce
  Motion version.
- Label every image "Mockup". Say which states you left out and why.

Scale the mockups to the change. A spacing fix may need one image of the
affected area, but it still needs approval.

### Visual changes in pull requests

Briefly describe what users will see and explain any differences from the
approved mockups. Mockups, screenshots and recordings are optional. If you
include them, label mockups clearly and capture the running app manually.

The repository is public. Capture from the
[local Silo server](docs/TESTING.md#local-silo-server) with test accounts and
media that can be shared. Check that no personal server address, account name,
token or personal media is visible.

Upload images and recordings as GitHub attachments by dragging them into the
pull request description. Do not commit them to the branch, or link to local
files, private pages or links that expire. Give each image alt text.

## Interface translations

Astrid ships English only. Write the English message at its point of use,
including tooltips and accessibility labels. Use `L10n.string("Cancel")` in
Swift and `t("Cancel")` in React. Keep values out of the source text so that
a translation can reorder them. For example, use `t("Track {number}", { number })`
or `L10n.string("Track {number}", arguments: ["number": String(number)])`.
Use the locale-aware formatters for dates, times and counts: `L10nFormat` in
Swift, and `formatDate`, `formatInstant` and `formatCount` in React. Keep server
identifiers separate from the wording shown to users.

Before building, audit changed surfaces with `node Scripts/lib/audit-raw-strings.mjs`.
Use `--native` for Swift only, `--frontend` for React only, or omit the flag
for both. Skip surfaces already covered by the selected gate. Review affected
screens for raw copy the audit might miss.
There are no catalogs to generate or external translation repositories to
check out. Rebuild and include `Frontend/dist/` with frontend changes.

To add a language, bundle a native localisation using the English messages
as lookup keys and call `registerLocale` with the same tag and a flat map of
English messages to translations before React mounts. Add the tag to
`AppLanguage.shippedLanguages`. Preserve named
placeholders. Test missing messages, language switching and the Settings
picker on both sides before shipping. See [Silo integration](docs/API-INTEGRATION.md) §11p
for profile language resolution.

## Tests and CI

Run `Scripts/test.sh` in the foreground. See [Testing](docs/TESTING.md)
for filters, failure handling and the fallback command. The
[CI workflow](.github/workflows/ci.yml) defines signing flags, SwiftLint,
native tests and frontend checks, including the committed bundle comparison.
CI runs on pull requests and on pushes to `main`.
The macOS job is skipped on a pull request when every changed file is on the
workflow's allowlist of files that job does not use. Frontend-only
`Frontend/tests/**/*.test.ts` and `*.test.tsx` changes also skip macOS:
the Linux job still runs the full frontend tests, typecheck, build and bundle
comparison. Helpers, fixtures, configuration, generated assets and unknown
paths require macOS, as do mixed changes that include native inputs. GitHub
counts the skipped job as a passed check.

Linux skips npm installation and dependent checks on PRs limited to
independent backend Swift files, native tests outside Web and Fixtures,
and documentation on the allowlist. Native text checks still run. Bridge
code, shared assets, fixtures, unknown inputs and failed classification
retain frontend verification. Main and manual runs keep full coverage.
Update `Scripts/lib/ci_changes.py` and `Scripts/test_ci_changes.py` when
either stack's inputs change.

## Pull requests

Follow [Git operations](AGENTS.md#git-operations). Keep one concern per branch.
After an authorised push, identify the branch and commits and ask about a PR
unless already requested. Open one only on explicit request. Use a plain
Conventional Commit title and appropriate repository labels. Lead the Problem
section with what goes wrong and what changes for users. Report commands,
results and skipped or unavailable checks accurately. Cut repetition before
creating or updating the PR. Leave attribution footers out.

Complete the [template](.github/pull_request_template.md), including
[AI disclosure](#ai-disclosure) and [visual changes](#visual-changes-in-pull-requests)
when applicable. Add `Closes #NNN` for each issue resolved. The title becomes
the squash commit message.

### Review and merge

Check CI once after pushing and after fixes. Match the head SHA and read new
reviews. Report pending results as pending. When asked to monitor, use the
host's PR watcher or one foreground `gh pr checks --watch --interval 60 --fail-fast`.
Keep full failure logs and inspect bounded excerpts.

Address feedback with new commits on the same branch. Do not post comments,
approve, merge, enable auto-merge or delete remote branches unless asked.
If behind, fetch and rebase onto `origin/main` when safe. Use
`git push --force-with-lease` only for an authorised rewrite of the topic branch.
Resolve source conflicts before rebuilding `Frontend/dist/`. Never hand-merge
generated assets. Preserve both sides' intent in project and version conflicts
and report them. After merge, when safe and authorised, run
`git switch main && git pull --ff-only` and delete the merged local branch.

### Checks before pushing

Use the union of matching rows for the entire change, including new files.
During iteration run the smallest affected tests. Before commit or push,
complete the gates once for the final inputs. Reuse a pass only if the
relevant sources, configuration, dependencies and environment are unchanged.
Rerun failed or invalidated checks. A narrower run cannot replace a wider one.
Run from the root with [pinned tools](#local-development).

| Changed area | Required local checks |
| --- | --- |
| Documentation, instructions or images only | Review content, links and any command examples. No build, install or suite. |
| Swift | `Scripts/swiftformat.sh --lint`, `Scripts/swiftlint.sh lint --strict` and `Scripts/test.sh SuiteA SuiteB` for affected suites |
| Persistence or migrations | Swift plus `Scripts/check-persistence.sh --source --tests`. Only run suites outside its batch separately. CI and release also run `--app PATH` on their packaged builds. |
| Xcode project, packages or app-wide Swift | `Scripts/check.sh --swift` covers both Swift linters, native text and persistence audits and all native tests. |
| Frontend code, tests, assets, configuration or shared inputs such as the accent colour and imported fixtures | `Scripts/check.sh --frontend` to compare, **or** `Scripts/check-frontend.sh --update-dist` to regenerate. Both include lint, text audit, formatting, tests, typecheck, build and icon check. Commit regenerated dist with source. |
| Bridge messages | Swift and frontend rows. Include `WebBridgeContractTests` in the native batch. |
| Interface text or localisation | [Text audit](#interface-translations) before building and affected language tests. Reuse coverage from frontend or broad Swift gates. |
| Playback dependency review | `node Scripts/check-aether.mjs` against Silo Apple (network or local checkout argument), plus the project gate for package changes |
| Workflows or shell scripts | `Scripts/check-ci.sh` for actionlint, Bash syntax and ShellCheck |
| Check scripts, dispatch, lazy frontend setup or shared check helpers | `Scripts/check-ci.sh` and `Scripts/test-checks.sh`. Exercise changed success and failure paths. |
| Swift tooling | Both Swift linters. For the SwiftFormat wrapper, shared bootstrap or `.swiftformat` also run `Scripts/check-swiftformat.sh` and `Scripts/check-dev-scripts.sh`. |
| Development launcher, build/run scripts, watcher, test runner, local Silo or their helpers | `Scripts/check-ci.sh` and `Scripts/check-dev-scripts.sh` on macOS. CI omits the latter. |
| CI path selection or release automation | `python3 -B Scripts/test_ci_changes.py` or `python3 -B Scripts/test_release.py` respectively. Reserve `Scripts/release.py prepare` and `publish` for authorised releases. |
| Agent commands or automation configuration | Validate syntax and exercise changed triggers in isolation. Apply script rows for changes to the scripts themselves. |
| Most areas or uncertain impact | `Scripts/check.sh` combines broad Swift and frontend comparison with shell, workflow, development, formatter, check regression and index checks. Add uncovered rows only. |

After staging, run `Scripts/check-staged.sh` on the final index, even for docs.
It includes the cached whitespace check and validates applicable formatting
against staged content. A prior full check counts only for that same index.
Review the staged diff separately. Never infer worktree coverage from an empty index.

- Install with `(cd Frontend && npm ci)` only for consumers of frontend
  dependencies when missing or the lockfile changes. Native checks including
  `--swift` never need npm. Frontend text scans, formatting, development and check
  regressions need the install. See [frontend commands](Frontend/README.md#commands) for
  focused iteration. Format affected files, review and rebuild after fixes.
- Use the [SwiftFormat wrapper](#swift-formatting), review fixes and rerun lint.
  Never substitute a version probe or expand the SwiftLint baseline to pass.
- Run [native tests](docs/TESTING.md#14-running-tests-locally) in the foreground.
  Batch compatible suites under one timeout. Never overlap a runner with a
  gate that starts it. A full native pass covers the persistence and bridge
  suites. The full local gate shares one text audit across both stacks.
- Use [development tools](#local-development) only for setup issues, requested
  builds, live work or manual verification. Use the [local server](docs/TESTING.md#local-silo-server)
  only when fixtures cannot answer the question.

## AI disclosure

Disclose AI use in every pull request with the template's fields, or write
"No AI used":

- **Harness:** where the agent ran.
- **Tool(s):** agents, subagents and command-line tools.
- **Model(s):** models and reasoning level.
- **Involvement:** what the AI did and what you directed.
- **Adversarial review:** reviews that ran, what they found and what changed, or "None".

## Versioning

Follow [Semantic Versioning](https://semver.org/). Do not bump the app
version automatically. Review the current `MARKETING_VERSION` and shipped
changes since the last bump. Recommend the smallest appropriate bump when
accumulated changes warrant it, explain why, and wait for developer approval
before changing `MARKETING_VERSION` or `CURRENT_PROJECT_VERSION`.
Do not count CI, documentation, tests, linting, formatting, tooling or other
non-shipped changes towards that recommendation.

- **Patch** for backwards-compatible fixes, including very small fixes.
- **Minor** for new backwards-compatible features, such as a release calendar,
  or deprecating a public interface. While on `0.x`, also use a minor bump for
  breaking changes and call them out explicitly.
- **Major** from `1.0` onward for breaking changes to public interfaces or
  compatibility guarantees. Treat `1.0.0` as a deliberate stability milestone.

Reset lower components to zero when bumping a minor or major version.
Keep Debug and Release in sync on the Astrid app target. Increment
`CURRENT_PROJECT_VERSION` whenever `MARKETING_VERSION` changes, even if the
change is not built or distributed, and for rebuilds of the same version.
Leave test targets alone. A version bump does not authorise publishing a
release. Whenever a commit bumps the app version, create an annotated tag
matching the version, such as `v0.3.0`, even if no build or distribution is
made; for a squashed pull request, tag the merged commit on `main`.

## Releases

Releases are built, signed and packaged automatically by GitHub Actions.

GitHub locks release assets on publication. After pushing the annotated tag
and approving the notes, create a **draft** and run the Release workflow from
`main`. Substitute the approved tag and notes file below.

```sh
gh release create vX.Y.Z --verify-tag --draft --title vX.Y.Z --notes-file notes.md
gh workflow run release.yml --ref main -f tag=vX.Y.Z
```

Dispatching the workflow authorises publication. It builds the tagged commit,
uploads the DMG and signed appcast to the draft, verifies both files, publishes
the release and then updates the stable feed. Do not click Publish release
or omit `--draft`. Creating or editing a draft does not start the workflow.

If a run fails before publication, inspect the draft and fix the failure before
dispatching again. A rerun replaces the two generated draft assets. Once public,
assets are immutable. A missing binary needs a new version, build and tag.
If only the feed update failed, recover the signed appcast from the published
release after verifying the DMG and checking that the feed has not advanced.
