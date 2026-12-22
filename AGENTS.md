# Astrid agent instructions

Astrid is an independent Silo client for macOS 15.8 and later, distributed
directly. Keep its identity, implementation and releases independent of Silo.

Use Conventional Commits for AI-authored commits and pull request titles. Write
`type(scope): summary`, choosing the type and scope to match the change. For
example, `feat(playback): add subtitle support`.

Never commit or push to `main`. Work on a branch and open a pull request, as
described in [Pull requests](#pull-requests).

Before starting work, run `git status -sb` to check the current branch and
working tree. Never assume you are on the right branch: fetch `origin`, switch
to the intended branch or create one from the latest `origin/main`, and pull or
rebase if the branch is behind.

## Before editing

Read this file, [README](README.md) and [Architecture](docs/ARCHITECTURE.md)
in order. Then read the applicable guides below and inspect the current code.
Follow the most specific applicable instruction and document unresolved conflicts.

- [Silo integration](docs/API-INTEGRATION.md) for any server work.
- [Playback](docs/PLAYBACK.md) for playback, player presentation or media integration.
- [Testing](docs/TESTING.md) when adding or modifying tests.
- [Contributing](CONTRIBUTING.md) when changing development conventions.
- [UI guidelines](docs/UI-GUIDELINES.md) for browsing interface changes.

## Versioning

Follow [Semantic Versioning](https://semver.org/) and Astrid’s
[release guide](CONTRIBUTING.md#manual-build-and-release). Astrid does not
publish releases during development. Do not bump the app target’s version
automatically on every code change. Check the current `MARKETING_VERSION` and
the changes since the last version bump, then suggest whether it should be
bumped and wait for the developer to confirm before changing the version.
Recommend a bump proactively when enough accumulated shipped changes warrant
it, for example after a large number of useful commits; do not count CI,
documentation, tests, linting, formatting, tooling, or other non-shipped
changes toward that recommendation.

Be conservative when suggesting or applying a version bump. Do not be
overzealous or jump to a larger bump than the changes warrant. Consider the
actual shipped changes, explain why the proposed version fits, and ask the
developer whether they are okay with the bump before changing
`MARKETING_VERSION` or `CURRENT_PROJECT_VERSION`.

Use the current `MARKETING_VERSION` as the starting point and suggest the
smallest bump that accurately reflects the change:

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

## Silo

Before implementing a Silo change, inspect the current
[Silo Server repository](https://github.com/Silo-Server/silo-server).
Read its README and relevant docs, published contract, OpenAPI v2 operations
and schemas, committed fixtures and examples, then architecture and protocol
docs. Only then consult implementation source to clarify gaps. Silo Apple
is a secondary reference. Follow the evidence and gap rules in the integration
guide. Never infer support from the web app, use undocumented routes, access
the server database or duplicate backend business rules.

## Platform boundaries

- Target macOS only. No UIKit, Catalyst, mobile navigation, cross-platform
  shell, Electron or embedded Silo web app. Use AppKit for Mac integration,
  including menus, keyboard shortcuts, window management and accessibility.
- SwiftUI owns the shell and native player. Astrid’s React, TypeScript and CSS
  browsing interface runs in WKWebView with bundled assets. Only Debug may
  use the loopback dev server. Open the Silo admin panel in the default browser.
- Keep business rules, networking and persistence out of views. React uses
  only the typed bridge. No direct network calls, dynamic method lookup or
  player control. Swift owns URLSession, state, credentials and playback.
- Use SwiftData for persistence. A second persistence framework requires
  justification and approval. Avoid unnecessary dependencies and abstractions.

## Interface translations

Astrid ships English only. Use English source text in `L10n.string` and
`t`, including tooltips and accessibility labels. Preserve named placeholders,
locale-aware formatting and the profile language bridge. Follow the
[interface text workflow](CONTRIBUTING.md#interface-translations) and run
`node Scripts/lib/audit-raw-strings.mjs` before building. Rebuild and include
`Frontend/dist/` for frontend changes.

## Playback

Follow Silo’s negotiated plan and session lifecycle for direct play, remux
and transcoding. Preserve track selection, progress, resume, interruption
handling, full screen, Picture in Picture and system controls.

Use AetherEngine as the primary playback integration for originals and Silo
HLS. Aim for one integration once the compatibility matrix in PLAYBACK.md §19
passes. Keep each standalone AVFoundation exception narrow and tested.
Prefer upstream fixes over a private engine fork. Check Silo Apple package
pins with `node Scripts/check-aether.mjs` when reviewing playback dependencies.
Keep Silo negotiation, session lifecycle, progress and native UI in Astrid.

## Security

Credentials go in macOS Keychain (never plaintext, never committed secrets,
never log tokens); HTTPS for remote connections; plain HTTP is acceptable for a
self-hosted Silo server on the local network (a deliberate exception — suggest
HTTPS outside it, do not block HTTP). Do not disable TLS validation. The
`NSAllowsLocalNetworking` ATS exception in `Astrid/Info.plist` covers local
resources only — never replace it with `NSAllowsArbitraryLoads` (see
API-INTEGRATION.md §11a). Validate server URLs, handle token expiry per the
contract, treat all responses as untrusted.

Use SwiftData for local persistence (cached metadata, server configuration,
library information, watch progress, application state; Silo stays
authoritative); FileManager + the Caches directory for artwork and other
re-creatable assets; Keychain for credentials. Details: ARCHITECTURE.md §6.

## Testing

Use Swift Testing for unit and integration tests. Astrid has no automated UI
tests — do not add UI test targets or automate interface interaction; verify
user-visible changes manually where necessary. Tests must be isolated and
deterministic, must not require a live production server, and use fixtures
based on official Silo contract examples. See [TESTING.md](docs/TESTING.md).

## Implementation and checks

Keep changes focused. Preserve unrelated work. Use descriptive names,
strong types, explicit error handling, structured concurrency and actor
isolation. Keep views small. Avoid unnecessary singletons. Never suppress
compiler warnings. Justify any force unwrap or unchecked concurrency annotation.

1. Add or update tests for changed behaviour.
2. Use `Scripts/build-app.sh` for Debug builds under the shared lock. Use
   the manual build in CONTRIBUTING.md only if the script is unavailable.
   For live development use `Scripts/start-dev.sh`. Never start Vite,
   xcodebuild or Astrid by hand alongside it.
3. For frontend changes run `npm run typecheck`, `npm test` and `npm run build`
   in `Frontend/`. Commit regenerated `Frontend/dist/` with the source.
4. Run `Scripts/test.sh` in the foreground. Follow the testing guide for
   failure handling and the fallback pipeline. Check script changes with
   `Scripts/check-dev-scripts.sh`.
5. Report changes, checks actually run, results and remaining limitations.

## Agent commands

From the repository root, run `Scripts/doctor.sh` to diagnose setup problems.
It can fetch the pinned Swift tools. For the full local suite run
`Scripts/check.sh` in the foreground. It includes `Scripts/test.sh`, so
do not start a second test run. Use `Scripts/check.sh --swift` or
`Scripts/check.sh --frontend` for targeted feedback. See the
[check list](docs/TESTING.md#development-checks) for coverage and limitations.

Run `Scripts/check-ci.sh` for shell or workflow edits. For changes to the
check scripts, also run `Scripts/test-checks.sh`. After staging, run
`Scripts/check-staged.sh` to check the actual index, including partially
staged files. A clean index gives no coverage of unstaged changes.
Report failed and unavailable checks separately.

## Swift formatting

From the repository root, use the wrapper even if `command -v swiftformat`
returns nothing. Non-interactive shells can omit Homebrew from PATH.

1. Run `Scripts/swiftformat.sh --version` to verify or fetch SwiftFormat 0.64.8.
2. Run `Scripts/swiftformat.sh --lint` to check both source trees without edits.
3. For violations, run `Scripts/swiftformat.sh format` followed by the affected
   repository-relative Swift paths. Omitting paths formats both source trees.
   Review the diff and rerun the full lint command.

Bootstrap on macOS or Linux (arm64 or x86_64) needs Bash, curl, unzip and
sha256sum or shasum. For blocked downloads or execution, follow the
[offline instructions](CONTRIBUTING.md#swift-formatting). Report the failing
command and error. Never substitute another formatter or count a version
check as a lint pass. Use the [development checks](docs/TESTING.md#development-checks)
to distinguish portable checks from those requiring macOS.

## Before every AI-authored commit

Complete the applicable checks above and the following checks before committing.
Use the tool versions in [Contributing](CONTRIBUTING.md#local-development).

- For Swift or Swift tooling changes, run `Scripts/swiftformat.sh --lint`
  and `Scripts/swiftlint.sh lint --strict` from the repository root. Never expand the
  SwiftLint baseline to hide failures.
- For frontend changes, run `npm run lint` in `Frontend/`. After staging the
  intended files, run `Scripts/check-staged.sh` from the repository root. Fix formatting with
  `npm run format -- <affected files>` and rebuild the frontend after fixes.
- For interface text or localisation changes, run the raw string audit and
  the relevant language tests. Both full suites cover those tests.

Review any fixes, stage only intended changes and rerun affected checks.
Inspect `git diff --cached` and run `git diff --cached --check`. If a required
check fails or cannot run, resolve it before committing or report the blocker
and leave the changes uncommitted.

## Pull requests

Never commit or push to `main`. Work on a branch named `<type>/<short-topic>`
from current `main`, with one concern per branch and no unrelated cleanup.
Never create a pull request unless the developer explicitly asks for one. Once
work is committed and pushed, tell the developer the branch and commits are
ready and ask whether they want a pull request opened; do not leave a pushed
branch unmentioned. Use a Conventional Commit title in plain language; the
squash merge uses it as the commit message.

- Follow [Pull requests](CONTRIBUTING.md#pull-requests) and the
  [template](.github/pull_request_template.md), including the AI disclosure.
- Add appropriate labels to every pull request you open or update, using the
  repository's labels where they apply (for example `playback`, `ui/ux`,
  `silo`, `accessibility` or `documentation`).
- Lead with the outcome. Open the Problem section with a short, plain summary
  of what goes wrong and what the change does. Do not restate the diff, list
  tests, or describe how you got there.
- Report the commands run and their results. Name checks that were skipped,
  failed or unavailable. Never claim a check passed on a target it did not run on.
- The developer reviews and merges. Do not approve, merge, enable auto-merge or
  delete the remote branch unless asked.
- Before creating or updating a PR title or body, run a final readability
  pass: lead with the outcome, use concrete plain language, and cut anything
  the diff already shows.

### Keeping token use low

- Do not re-read your own diff or PR after opening it. Use `git status -sb` or
  `git diff --stat`. Read the full diff only when asked to review.
- Do not start a self-review pass unless asked.
- When babysitting a PR, poll only checks and review comments created after the
  last push. Check CI once after pushing and again after a fix. Use
  `gh pr checks`, then `gh run view <run-id> --log-failed | tail -n 80`. Never
  dump full logs.
- Address review feedback with new commits on the same branch; the squash
  merge collapses them.
- Do not reply to pull request review comments or post PR comments for routine
  updates unless the developer explicitly asks. Fix feedback in code, commit
  and push; no acknowledgement or summary comment is needed.
- If the branch falls behind, run `git fetch origin && git rebase origin/main`
  and push with `git push --force-with-lease`. Never force-push `main`.
- On a conflict in `Frontend/dist/`, resolve the source files first and rebuild
  the frontend. Do not hand-merge generated output. For conflicts in the Xcode
  project file or version settings, keep both sides' intent and report them.
- After the developer merges, run `git switch main && git pull --ff-only` and
  delete the local branch.
