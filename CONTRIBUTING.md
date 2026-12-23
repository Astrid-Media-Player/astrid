# Contributing to Astrid

Read the [architecture guide](docs/ARCHITECTURE.md) before making changes.
Coding agents should also read [AGENTS.md](AGENTS.md).
Keep changes focused and accessible by keyboard. Explain the reason for the
change, checks run and any limitations in the pull request. Update guides
when behaviour or setup changes.

Prefer Apple frameworks. Justify new dependencies against maintenance,
licensing, security, performance, size and macOS 15.8 compatibility.
Keep secrets, signing material and personal media out of Git. Telemetry
and analytics require explicit approval. Respect Silo’s branding and licences.

## Local development

Run commands from the repository root. For the full suite use macOS,
Xcode 27 or later, Node.js 22 with npm, Git, actionlint and ShellCheck.
On a Mac with Homebrew, install the two shell and workflow checkers with
`brew install actionlint shellcheck`. CI uses actionlint 1.7.12.

```sh
(cd Frontend && npm ci)
Scripts/doctor.sh
Scripts/check.sh
```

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
- For [live editing](README.md#development), let `Scripts/start-dev.sh` own Vite,
  Xcode builds and the app. Never start another copy alongside it. Use
  `--no-launch` to skip launching or `ASTRID_WATCH_DEBOUNCE_MS` to adjust
  the delay before rebuilding (default 600 ms).
- Run `Scripts/check-dev-scripts.sh` after changing the development scripts.

If port 5173 is busy, run `ASTRID_WEB_DEV_SERVER_PORT=5174 Scripts/start-dev.sh`.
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
version examples in this guide and `AGENTS.md`. CI keys its archive cache
by operating system, architecture and wrapper contents. Test with an empty
cache and no matching formatter on PATH, then repeat with the warm cache.
Run both [formatter checks](docs/TESTING.md#development-checks) and review
any newly reported violations before changing formatting rules.

## Frontend

Follow the [UI guidelines](docs/UI-GUIDELINES.md). For changes to interface
strings, complete the interface text checks below before building. Run the
[frontend checks](Frontend/README.md#commands) and commit the rebuilt
`Frontend/dist/` alongside the source. Xcode packages it into `Resources/WebAssets`.

## Interface translations

Astrid ships English only. Write the English message at its point of use,
including tooltips and accessibility labels. Use `L10n.string("Cancel")` in
Swift and `t("Cancel")` in React. Keep values out of the source text so that
a translation can reorder them. For example, use `t("Track {number}", { number })`
or `L10n.string("Track {number}", arguments: ["number": String(number)])`.
Use the locale-aware formatters for dates, times and counts. Keep server
identifiers separate from the wording shown to users.

Run `node Scripts/lib/audit-raw-strings.mjs` from the repository root before
building. Review the affected screens for raw copy the audit might miss.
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

## Pull requests

Before starting work, check the current branch with `git status -sb` and fetch
`origin`; switch to the intended branch or create one from the latest
`origin/main`, pulling or rebasing if it is behind. Don't commit to `main`.
Branch from current `main` with a Conventional Commit type as the prefix, such
as `feat/subtitle-timing`, and keep each branch to one concern. Run
`Scripts/check.sh` before pushing. If the branch falls behind,
rebase on `origin/main` and push with `--force-with-lease`. When
`Frontend/dist/` conflicts, resolve the source and rebuild rather than merging
generated files.

Once a branch is pushed, tell the developer it is ready and ask whether they
want a pull request opened.

Give the pull request a Conventional Commit title and fill in the
[template](.github/pull_request_template.md). Say what is broken and what the
change does in plain language, without restating the diff. Summarise the checks
you ran and name any that were skipped or failed. Add `Closes #NNN` for each
issue it resolves. Pull requests are squash merged, so the title becomes the
commit message. Delete the branch afterwards.

## AI disclosure

Disclose AI use in every pull request with the template's fields, or write
"No AI used":

- **Harness:** where the agent ran.
- **Tool(s):** agents, subagents and command-line tools.
- **Model(s):** models and reasoning level.
- **Involvement:** what the AI did and what you directed.
- **Adversarial review:** reviews that ran, what they found and what changed, or "None".

## Manual build and release

Use raw `xcodebuild` for Debug only if the build script is unavailable.
Stop the development launcher first.

```sh
xcodebuild -project Astrid.xcodeproj -scheme Astrid -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath build/DerivedData build
```

For direct distribution, rebuild the frontend and use `-configuration Release`
with `-derivedDataPath build/DerivedData-Release`. Release loads bundled assets only.
The `.github/workflows/release.yml` workflow builds an ad-hoc signed release,
packages it and publishes the Sparkle update feed.

Before packaging any release, run `Scripts/check-persistence.sh --tests` and,
against the packaged Release app, `Scripts/check-persistence.sh --app
build/DerivedData-Release/Build/Products/Release/Astrid.app`. The release
workflow runs both after building and before creating the DMG; a failure blocks
packaging. The checks isolate the app in a temporary home and never touch the
developer's Astrid container. Schema evolution, downgrade limitations and
non-destructive recovery guidance live in
[Architecture](docs/ARCHITECTURE.md#6-persistence).

### Required GitHub secrets for releases

The release workflow runs when a stable (non-prerelease, non-draft) GitHub
Release is published or edited, and can be rerun manually with an existing
stable tag. It validates the `vX.Y.Z` tag against `MARKETING_VERSION`, requires
an advancing `CURRENT_PROJECT_VERSION`, and requires this repository secret:

| Secret | Contents |
| --- | --- |
| `SPARKLE_EDDSA_PRIVATE_KEY` | The Sparkle EdDSA private key file exported by `generate_keys -x` (base64 of the 32-byte seed). Keep it out of Git. |

### One-time Sparkle setup

1. Resolve packages once so Sparkle's tools are available under
   `build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/`.
2. Run `generate_keys` and keep the private key safe. Export it with
   `generate_keys -x <private-key-file>` and store the file's contents as the
   `SPARKLE_EDDSA_PRIVATE_KEY` secret.
3. Commit the public key printed by `generate_keys` as `SUPublicEDKey` in
   `Astrid/Info.plist`. The release workflow refuses to run if `SUPublicEDKey`
   does not match the private key secret.

The app is sandboxed, so it enables Sparkle's `Installer` XPC service
(`SUEnableInstallerLauncherService` plus the `-spks`/`-spki` mach-lookup
entitlement exceptions in `Astrid/Astrid.entitlements`). It already has the
outgoing network entitlement, so Sparkle's Downloader XPC service is not used.
`SUVerifyUpdateBeforeExtraction`, `SURequireSignedFeed` and
`SURequireFeedBundleIdentifier` are enabled.

Astrid does not require a paid Apple Developer account to publish updates.
Sparkle validates updates with the free EdDSA signing key above and accepts
ad-hoc signed apps. Release builds are therefore ad-hoc signed and not
notarised, just like existing builds, so the Gatekeeper instructions in the
README still apply. The release workflow disables the hardened runtime and
injected test entitlements for ad-hoc builds so Sparkle can load without a
Developer ID. If a Developer ID becomes available later, signing and
notarisation can be added to the workflow independently of the update feed.

When a stable release is published, the workflow uploads `Astrid-<version>.dmg`
and a signed `appcast.xml` containing the release's current body as embedded
markdown release notes. After both assets are uploaded, it updates
`appcast.xml` on the workflow-managed `updates` branch. The app's `SUFeedURL`
points at `https://raw.githubusercontent.com/Astrid-Media-Player/astrid/updates/appcast.xml`;
the previous feed stays valid while a release builds or if the workflow fails,
and prereleases never replace it. Editing release notes triggers the workflow
again (or use **Run workflow** with the release tag) to regenerate the signed
appcast. `SUAllowsAutomaticUpdates` and `SUAutomaticallyUpdate` are `NO`:
Sparkle asks before downloading or installing an update, and never installs one
silently.

Astrid does not publish releases during development. Do not bump the app
target’s version automatically on every code change. Check the current version
and the changes since the last bump, then suggest whether a bump is warranted
and wait for the developer to confirm. Be conservative: consider the actual
shipped changes, do not jump to a larger bump than they warrant, explain why
the proposed version fits, and ask the developer whether they are okay with
the bump before applying it. Recommend a bump proactively when
enough accumulated shipped changes warrant it, for example after a large
number of useful commits; do not count CI, documentation, tests, linting,
formatting, tooling, or other non-shipped changes toward that recommendation.
Use [semantic versioning](https://semver.org/) and the current version as the
base. When updating the version, increment `CURRENT_PROJECT_VERSION` at the
same time so the build number stays in sync, even if the change is not built
or distributed, and for rebuilds of the same version. Match the Xcode
marketing version to the tag. Create an annotated tag such as `v0.1.0` for
every commit that bumps the version, even when no build or distribution is
made while releases remain unpublished; for a squashed pull request, tag the
merged commit on `main`. Before 1.0, minor releases may include breaking
changes.
