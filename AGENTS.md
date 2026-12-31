# Astrid agent instructions

Astrid is an independent Silo client for macOS 15.8 and later, distributed
directly. Keep its identity, implementation and releases independent of Silo.

Use Conventional Commits for AI-authored commits and pull request titles. Write
`type(scope): summary`, choosing the type and scope to match the change. For
example, `feat(playback): add subtitle support`.

Never commit or push to `main`. Work on a branch and open a pull request only
when explicitly requested, as described in [Pull requests](#pull-requests).

## Git operations

The primary agent owns Git working tree and branch management.

Before modifying files, run `git status -sb` to establish the current branch
and working tree state. Preserve existing changes and never assume the working
tree is clean.

Fetch `origin` when remote branch state is relevant, including before creating
a branch from `origin/main`, checking branch divergence, rebasing or preparing
changes for publication. Do not fetch routinely for read-only investigations
or delegated subtasks.

Work on the intended `<type>/<short-topic>` branch. Create new branches from
current `origin/main`. Preserve the current branch when continuing existing
work.

Do not switch branches or rebase when doing so could interfere with existing
changes. Report the conflict and request guidance when necessary.

Delegated workers may perform read-only Git inspection but must not
independently fetch, switch branches, create branches, merge, rebase, stash,
stage, commit, push or delete branches. The primary agent coordinates these
operations after delegated work has completed.

Never commit or push to `main`. Preserve all existing commit, pull request and
release authorisation requirements.

## Before editing

Understand the task, inspect the relevant code and consult the applicable
project documentation before making changes.

Read only the documentation and sections necessary for the current task. Do
not load every reference document by default.

- [README](README.md) for project orientation, setup and distribution.
- [Architecture](docs/ARCHITECTURE.md) for structural changes, component boundaries and architectural decisions.
- [Silo integration](docs/API-INTEGRATION.md) for server and API integration work.
- [Playback](docs/PLAYBACK.md) for playback, player presentation or media integration.
- [Testing](docs/TESTING.md) when adding, modifying or executing tests.
- [Contributing](CONTRIBUTING.md) when adding or replacing code, changing development conventions or performing contribution workflows.
- [UI guidelines](docs/UI-GUIDELINES.md) for browsing interface changes.
- [Performance](docs/PERFORMANCE.md) for changes to the bridge, lists, downloads, images or per-tick work, and for budgets.
- [Authentication audit](docs/AUTHENTICATION-AUDIT.md) for authentication and credential-handling changes.
- [Security audit](docs/SECURITY-AUDIT.md) for changes at a security boundary, and for open risks.

For large reference documents, locate relevant headings and read the
applicable sections rather than loading the entire document.

Delegated workers must follow project instructions and consult references
relevant to their assigned scope. Avoid redundant retrieval when sufficient
context has already been supplied.

Follow the most specific applicable instruction and document unresolved
conflicts.

## Reuse and duplication

Follow DRY. Search for an existing implementation before writing a new one,
and extend it instead of building a parallel one. Keep one source of truth
for each rule, value and piece of state, and never recreate Swift business
logic in React. Delete what you replace. Do not abstract code only because
it looks similar.

Read [Reuse and duplication](CONTRIBUTING.md#reuse-and-duplication) before
adding a component, utility, service, token or document. It lists the owner
of each kind of code and says when to consolidate.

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
  justification and approval. Avoid unnecessary dependencies.

## UI changes

These rules apply to every change a user can see, in React, SwiftUI or AppKit,
including small changes to existing screens.

- Before writing interface code, produce mockups, show them to the developer
  and wait for explicit approval. A request to build the feature is not
  approval of its design. Investigation and work with no visible effect can
  continue while you wait.
- Return for approval if the design has to change materially during
  implementation.
- Never present a mockup or generated image as a screenshot of working
  software. Mockups and screenshots do not replace functional checks.

Follow [UI changes](CONTRIBUTING.md#ui-changes) for what mockups must show.

## Interface translations

Astrid ships English only. Preserve named placeholders, locale-aware
formatting and the profile language bridge.

Follow the [interface text workflow](CONTRIBUTING.md#interface-translations)
and complete its required checks.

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

Follow [Persistence](docs/ARCHITECTURE.md#6-persistence) for where each kind
of local data is stored.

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
2. Use `Scripts/build-app.sh` for Debug builds under the shared lock.
   Report a blocker if the script is unavailable.
   For live development use `Scripts/start-dev.sh`. Never start Vite,
   xcodebuild or Astrid by hand alongside it.
   When a change needs a real Silo, use `Scripts/silo-server.sh` as described in
   [Local Silo server](docs/TESTING.md#local-silo-server).
3. For frontend changes, install dependencies with `(cd Frontend && npm ci)`
   when missing or when the lockfile changes. Follow the
   [frontend gate](CONTRIBUTING.md#checks-before-pushing) before committing or pushing.
   Commit regenerated `Frontend/dist/` with the source.
4. For Swift changes run the affected suites in the foreground with
   `Scripts/test.sh SuiteName[/test]`. Follow the testing guide for
   failure handling and the fallback pipeline.
5. Report changes, checks actually run, results and remaining limitations.

## Agent commands

From the repository root, run `Scripts/doctor.sh` to diagnose setup problems.
It can fetch the pinned Swift tools.

Before committing or pushing, run only the checks listed for the changed parts
in [Checks before pushing](CONTRIBUTING.md#checks-before-pushing). Do not run
the full `Scripts/check.sh` by default, as CI covers the rest. When you do need
it, run it in the foreground. It includes `Scripts/test.sh` and
`Scripts/check-staged.sh`, so do not start a second test run. See the
[check list](docs/TESTING.md#development-checks) for coverage and limitations.

After staging, run `Scripts/check-staged.sh` to check the actual index,
including partially staged files. A clean index gives no coverage of unstaged
changes.
Report failed and unavailable checks separately.

### Delegated execution

The primary agent coordinates shared build, test and development server
operations. Follow the [Git operations](#git-operations) policy for all
working tree and branch management.

Delegated workers must not start overlapping build or test processes.

Assign shared-resource validation to one agent at a time. Reuse completed
validation results where applicable, and rerun checks when subsequent
changes invalidate those results.

Parallelise only tasks that do not conflict through shared files, generated
assets, build locks or running processes.

## Swift formatting

Use the repository's pinned SwiftFormat wrapper, even when SwiftFormat
is not available on PATH.

Follow the [Swift formatting workflow](CONTRIBUTING.md#swift-formatting).
Review formatting changes and rerun lint after applying fixes.

Never substitute another formatter or count a version check as a lint
pass. Report blocked or unavailable checks.

## Before every AI-authored commit

Complete the applicable checks above and the following checks before committing.
Use the tool versions in [Contributing](CONTRIBUTING.md#local-development).

- For Swift or Swift tooling changes, run `Scripts/swiftformat.sh --lint`
  and `Scripts/swiftlint.sh lint --strict` from the repository root. Never expand the
  SwiftLint baseline to hide failures.
- For frontend changes, the frontend check above covers lint. After staging the
  intended files, run `Scripts/check-staged.sh` from the repository root. Fix
  formatting with `npm run format -- <affected files>` and rebuild after fixes.
- For interface text or localisation changes, run the raw string audit and
  the relevant language tests.

Review any fixes, stage only intended changes and rerun affected checks.
Inspect `git diff --cached` and run `git diff --cached --check`. If a required
check fails or cannot run, resolve it before committing or report the blocker
and leave the changes uncommitted.

## Pull requests

Follow the [Git operations](#git-operations) policy. Keep one concern per
branch and avoid unrelated cleanup.
Never create a pull request unless the developer explicitly asks for one. Once
work is committed and pushed, tell the developer the branch and commits are
ready and ask whether they want a pull request opened; do not leave a pushed
branch unmentioned. Use a Conventional Commit title in plain language; the
squash merge uses it as the commit message.

- Follow [Pull requests](CONTRIBUTING.md#pull-requests) and the
  [template](.github/pull_request_template.md), including the AI disclosure.
- For a visible change, describe it in the template's Visual changes section.
  Mockups, screenshots and recordings are optional in pull requests.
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

- Search with `rg` and read only relevant ranges of large files.
- Keep complete logs under `build/` or in a temporary file. Display a bounded
  excerpt by bytes when diagnosing a failure. Redirect output or enable
  `pipefail` when using `tee` to preserve the command's exit status.
- Run focused checks during iteration. Before committing or pushing, follow
  CONTRIBUTING's changed-area checks; do not repeat unchanged passing checks.
  The [frontend gate](Frontend/README.md#commands) includes the typecheck and
  build. Run it once for the final inputs.
- Batch related Swift suite names in one `Scripts/test.sh SuiteA SuiteB` run
  when their isolation permits. Its timeout applies to the whole batch.
  `--wait` waits for an active run **then starts the requested tests**; with no
  selectors it starts the full suite. Use `--status` to inspect, and read the
  recorded result rather than treating its exit code as a passing test.
- Delegate only substantial independent work.
- Avoid unnecessarily re-reading diffs or pull requests. Use `git status -sb`
  or `git diff --stat` for routine status checks.
- Do not initiate a separate exhaustive self-review unless asked. Inspect
  relevant diffs for targeted implementation verification, required pre-commit
  checks and review of delegated changes.
- When monitoring a PR, match its head SHA to the commit you pushed before
  reporting check results. Review comments created after that push. Check CI
  once after pushing and again after a fix. Report pending checks as pending.
  If asked to wait, use one foreground
  `gh pr checks --watch --interval 60 --fail-fast` rather than repeated agent
  polling. Save failed-job logs in full and inspect bounded excerpts.
- Address review feedback with new commits on the same branch; the squash
  merge collapses them.
- Do not reply to pull request review comments or post PR comments for routine
  updates unless the developer explicitly asks. Fix feedback in code, commit
  and push; no acknowledgement or summary comment is needed.
- If the branch falls behind, the primary agent should fetch and rebase onto
  `origin/main` when safe, following the Git operations policy. Use
  `git push --force-with-lease` when an authorised push requires it. Never
  force-push `main`.
- On a conflict in `Frontend/dist/`, resolve the source files first and rebuild
  the frontend. Do not hand-merge generated output. For conflicts in the Xcode
  project file or version settings, keep both sides' intent and report them.
- After the developer merges, the primary agent should run
  `git switch main && git pull --ff-only` and delete the merged local branch
  when safe and authorised.
