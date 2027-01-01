# Astrid agent instructions

Astrid is an independent, directly distributed Silo client for macOS 15.8+.
Keep its identity, implementation and releases independent.

## Git operations

- Run `git status -sb` before editing. Preserve existing work and the current
  topic branch. Fetch origin before checking divergence, rebasing, preparing
  publication or creating `<type>/<short-topic>` from current `origin/main`.
  Skip routine fetches for local inspection. Stop for guidance if switching
  or rebasing could disturb work. Never commit or push to main.
- Work directly unless the user explicitly authorises delegation for this task.
  Give workers independent scopes and relevant context. Only the primary agent
  mutates Git or coordinates shared builds, tests and servers. Avoid overlapping
  jobs and reuse validated results.
- Respect commit and push authorisation. Use `type(scope): summary` for commits
  and PR titles. Open PRs only on explicit request. Follow
  [PR and review rules](CONTRIBUTING.md#pull-requests) for publication.
- For shipped changes, review the current version and cumulative shipped diff,
  then recommend the smallest [version bump](CONTRIBUTING.md#versioning) due.
  No automatic version or build changes. Follow the tag rules for approved
  bumps. Publishing requires separate authorisation.

## Context by task

Inspect relevant code before editing. Search by symbol or behaviour with
`rg`, locate headings and read only applicable sections. Reuse prior findings.
Combine matching rows. Skip unrelated guides, setup and skills.

| Task | Read before work |
| --- | --- |
| Orientation, setup or distribution | [README](README.md) or [local tools](CONTRIBUTING.md#local-development) |
| Adding or replacing code, styles, tests or docs | [Reuse and ownership](CONTRIBUTING.md#reuse-and-duplication). Extend existing owners and delete replaced code. |
| Structural, bridge or storage changes | [Architecture](docs/ARCHITECTURE.md), especially §§3 and 6 for bridge and persistence |
| Bridge, lists, images, downloads or per-tick work | [Performance budgets](docs/PERFORMANCE.md) |
| Silo integration | [API guide](docs/API-INTEGRATION.md) §§1–4, relevant operations and §§12–14. Verify current upstream evidence in that order before implementation. Silo Apple is secondary. Never infer support from the web app, use undocumented routes, access server databases or duplicate server rules. |
| Authentication or security boundaries | [Authentication](docs/AUTHENTICATION-AUDIT.md) for credentials and auth, [security](docs/SECURITY-AUDIT.md) for boundary risks |
| Playback, media or player presentation | [Playback](docs/PLAYBACK.md). Preserve negotiated plans, sessions, tracks, progress, resume, interruptions, full screen, PiP and system controls. Use AetherEngine as primary for originals and Silo HLS. Prefer upstream fixes. Keep AVFoundation exceptions narrow and tested pending §19. Astrid owns negotiation, lifecycle, progress and native UI. |
| Any visible change, including native | [UI changes](CONTRIBUTING.md#ui-changes) and, for browsing, [UI guidelines](docs/UI-GUIDELINES.md). Show mockups and wait for explicit design approval before interface code, again for material changes. Label mockups honestly and verify manually. |
| Copy or localisation | [Interface translations](CONTRIBUTING.md#interface-translations). English only. Preserve placeholders, locale formatting and profile language bridge. |
| Writing or running tests | Relevant [testing](docs/TESTING.md) sections, including failure handling for native runs |

## Boundaries

- macOS only. AppKit owns Mac integration and accessibility, SwiftUI the
  shell and player. Bundle Astrid's React/TypeScript/CSS in WKWebView.
  Debug alone may use loopback. Open Silo admin in the default browser.
  No embedded Silo app, Electron, UIKit, Catalyst or mobile shell.
- React uses only the typed bridge. No direct networking, dynamic dispatch
  by method name or player control. Swift owns business logic, URLSession,
  state, credentials, playback and SwiftData outside views. Another persistence
  framework requires justification and approval. Avoid unnecessary dependencies.
- Keychain only for credentials. Never log tokens or commit secrets. Validate
  URLs and responses and handle expiry per contract. Require remote HTTPS,
  allow self-hosted LAN HTTP and preserve TLS validation and local-only ATS.
  Never enable `NSAllowsArbitraryLoads`.
- Keep changes focused, views small, names descriptive and types explicit. Use structured
  concurrency, actor isolation and explicit errors. Avoid unnecessary singletons.
  Justify force unwraps and unchecked concurrency. Never suppress warnings.
- Add isolated, deterministic regression tests for behaviour changes. Use Swift Testing
  for native logic and official contract fixtures, never production. No UI
  automation or UI test targets.

## Verification and handoff

- Select the [changed-area checks](CONTRIBUTING.md#checks-before-pushing)
  for implementation. Docs and images alone need only content, link and
  staged checks. Run affected suites in the foreground and complete applicable
  gates before committing or pushing. Use [local development](CONTRIBUTING.md#local-development)
  for builds and servers. Debug builds require `Scripts/build-app.sh` under
  the shared lock. Report a missing wrapper. Never launch Vite, Xcode builds
  or Astrid manually alongside `Scripts/start-dev.sh`.
- After staging intended files, run `Scripts/check-staged.sh` and inspect
  `git diff --cached`. The script includes `git diff --cached --check`.
  Fix, review, restage and rerun affected checks. Leave changes uncommitted
  if a required check fails or is unavailable.
- Use short plans for multi-step work. Report significant progress and blockers.
  Prefer status or diff stats for routine inspection. Review relevant diffs,
  avoid a separate exhaustive review unless asked. Keep verbose logs under
  build/ or in temporary files and inspect bounded excerpts. Preserve exit
  codes through pipelines. Summarise changes, checks, failures, unavailable
  checks and remaining limitations once.
