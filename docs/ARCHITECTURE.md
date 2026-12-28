# Astrid Architecture

## 1. Application layers

| Layer | Owner |
|---|---|
| Browsing UI, components, layout, styling, icons | React + TypeScript + CSS in `WKWebView` (`Frontend/`) |
| Application shell, windows, lifecycle, native player surface/chrome | SwiftUI / AppKit |
| Bridge | Swift (`Astrid/Web/`) + TypeScript (`Frontend/src/bridge/`) |
| Application logic, use cases, feature coordination | Swift |
| Networking, authentication | Swift (URLSession) |
| Persistence | Swift (SwiftData) |
| Playback | Native Swift only (AVFoundation / AetherEngine; see PLAYBACK.md) |
| Platform integration (Keychain, media controls, PiP) | Native Swift only |

## 2. The web layer

- React never talks to the network, never controls `AVPlayer`/AetherEngine and
  never keeps a competing playback state. Every read and mutation goes through
  the typed bridge; native is the source of truth.
- The player surface (the video layer) and player chrome are native, drawn
  above the web view (`InWindowPlayer` in `ContentView`'s `WebRootView`).
  React draws the browsing UI and overlays the resume/failure dialogs
  (`PlaybackOverlay`); native owns subtitle rendering.
- Presentation code must not directly implement API requests or database operations.
- No dev server, hot reload or localhost dependency at runtime: the frontend is
  built to static assets in `Frontend/dist/` (committed), packaged into
  `Resources/WebAssets` by the "Copy Web Assets" run-script phase, so the Xcode
  build stays hermetic — no Node or `node_modules` at build or runtime.
- Debug builds may opt in to the local Vite dev server (`ASTRID_WEB_DEV_SERVER`
  in `Astrid/Web/WebDevelopmentServer.swift`, `Scripts/start-dev.sh`); Release
  builds compile that path out and always load the packaged assets.
- The hosted frontend is the only browsing interface.

## 3. Bridge

The typed native ⇄ JavaScript bridge connects the React frontend to native
logic. The wire format lives in `Frontend/src/bridge/types.ts` and
`Astrid/Web/WebBridgeMessages.swift`, which are the single source of truth and
must stay in lockstep; the bridge protocol is:

- **JS → Swift**: one `WKScriptMessageHandler` named `astrid`; the body is a
  JSON envelope `{ id, command, payload }`. Swift validates the shape and every
  payload field before dispatch; unknown commands and invalid payloads return a
  typed error and are never forwarded to native internals. No dynamic method
  lookup.
- **Swift → JS**: one receive function `window.__astridReceive(message)`; the
  shim (installed at document start via `WKUserScript(.atDocumentStart)`)
  exposes `window.astridBridge = { send, on }`.
- **Responses**: `{ id, ok, result }` or `{ id, ok, error: { code, message, fields? } }`;
  error codes: `invalid_message`, `invalid_payload`, `unknown_command`,
  `not_implemented`, `invalid_url`, `internal_error`. `fields` names the form
  fields to correct. State payloads carry the same list as `errorFields`
  beside `errorMessage`. Swift reads both from Silo's problem locations or its
  own validation (`InputFailure`), and React only places the message.
- **Wire keys are camelCase** (an internal contract, independent of Silo's
  snake_case API). Swift `Decodable` domain models decode the server's
  snake_case documents; the bridge payloads are flat camelCase copies (for
  example `WebAccountSecurityState`), matching `Frontend/src/bridge/types.ts`.
  `AstridTests/Web/` locks the Swift side by round-trip; `Frontend/tests/`
  locks the TypeScript contract to the same shapes.
- **Cost**: a message is built and turned into text on the main actor. Use
  `WebJSON.encode` and `javaScriptText`, never a second `Codable` pass. Do not
  send an event for a value the page does not show. See the
  [performance budgets](PERFORMANCE.md#budgets).
- **Commands and events** are defined in the two bridge files above.
  Update both sides and their contract tests together.
- **Menu bar and Dock** commands (`AppCommand`) go through
  `WebSessionController.perform`, which drops one the current stage cannot
  answer, collapses the full player and emits `app.command`.
- **Lifecycle**: React sends `app.ready` when mounted and receives the initial
  `app.snapshot`.
- **Security**: `WKWebView` loads bundled assets only — no remote content, no
  arbitrary JavaScript access to native internals; JS message handlers are
  removed when the view goes away; navigation is restricted to the read-access
  directory; `index.html` carries a CSP meta tag (`connect-src 'none'`,
  `script-src 'self'`; `vite.config.ts` relaxes `script-src`/`connect-src` for
  HMR in dev only). External and admin links open in the default browser
  through `system.openExternal` / `system.openAdmin`.

Bridge behaviour with cross-cutting rules (each in its authoritative section):

- **Connection interruption** — API-INTEGRATION.md §11n.
- **Artwork refresh after an Images-tab change** — API-INTEGRATION.md §11o.
- **Artwork delivery (URL resolution, fetch, cache, diagnostics)** — API-INTEGRATION.md §11u.
- **Per-item metadata processing state** — API-INTEGRATION.md §11g.
- **Live library updates (`catalog.changed`)** — API-INTEGRATION.md §11g-1.
- **Continue Watching refresh after playback** — API-INTEGRATION.md §11q.

### Frontend conventions

Follow the [UI guidelines](UI-GUIDELINES.md) for design tokens, shared
components and icons.

## 4. Localisation

The interface language is the acting profile's Silo `ui.app_language`
(API-INTEGRATION.md §11p). `Features/Localization/` owns the resolution
(`AppLanguage`, following Silo's matching and precedence rules), the process
application and observation (`AppLanguageEnvironment`, `ActiveLanguage`), the
per-profile read/adopt model (`AppLanguageModel`) and native text and
formatting (`L10n`, `L10nFormat`). Native lookup uses the active bundle
localisation with English source text as fallback. React applies the tag from
`app.stateChanged` and `app.languageChanged` through `Frontend/src/i18n/`. See the
[interface text workflow](../CONTRIBUTING.md#interface-translations) for
writing messages and adding a language.

## 5. Networking

Use URLSession and Swift Concurrency. A central networking layer owns base URL
configuration (including proxy path prefixes), request construction,
authentication, response decoding, error handling, cancellation and timeouts.
Keep API-specific models separate from presentation models where that
distinction is useful. Page models share one `HomeClient` connection pool, which
keeps no cookies or responses between requests. Every Silo request is recorded by `SiloDiagnostics`
(API-INTEGRATION.md §11c).
**Help ▸ Copy Astrid Diagnostics** builds a fresh, read-only, allowlisted
diagnostic snapshot in `Astrid/Diagnostics/`; it reuses `SiloDiagnostics` for
failed API operations and never includes credentials, addresses, identifiers,
paths, titles, headers, bodies or raw messages.
Artwork and images use the shared `ArtworkImagePipeline`
(API-INTEGRATION.md §11u): URL resolution against the acting server origin
and reverse-proxy prefix, same-server-only credentials, redirect filtering,
per-server memory/disk caching, request deduplication, decoding and
diagnostics. Web artwork is fetched through the `astrid-artwork://` scheme
handler; native SwiftUI artwork uses `ArtworkImageView`. React never fetches
artwork directly.

## 6. Persistence

Use SwiftData. The local database provides application persistence and
caching — it never replaces Silo's database. Silo is authoritative for
server-owned media information and watch state; local data is reconciled with
server responses, and optimistic updates must support rollback or
reconciliation when server operations fail.

- **Development builds**: Debug has its own bundle ID, and so its own sandbox
  container. Anything stored outside the container must be scoped through
  `AppIdentity` so that only the released app touches the released app's data.
- Use stable server-provided identifiers and preserve the association between
  each entity and its originating server; never assume IDs are unique across
  servers.
- **Artwork and other re-creatable assets**: filesystem cache (the macOS Caches
  directory). Never store large artwork binaries in SwiftData.
- **Credentials**: macOS Keychain only. Never persist credentials in SwiftData
  or ordinary files.
- **Migrations**: explicit SwiftData schema versioning and migration plans; test
  against previous schema versions; never discard user data during migration.
- **Schema snapshots**: released schema versions in
  `Astrid/Persistence/AstridSchemas.swift` reference frozen model definitions
  in `AstridSchemaV8...` namespaces directly, not the live model typealiases.
  Changing a live model therefore cannot silently rewrite an already-released
  schema. To add a schema version: never edit a released schema or its model
  snapshots; add `AstridSchemaV<N+1>` with new snapshots for changed or added
  models, register its lightweight or custom stage in `AstridMigration`, point
  `AstridCurrentSchema` at the new schema, and update the live model typealiases.
  Extend the populated previous-schema migration tests and the locked schema
  fingerprint guard; test custom migration steps against previous schemas and
  reopen the migrated store.
- **Startup failure handling**: `AstridPersistence` opens the store through
  `AstridCurrentSchema` and `AstridMigration` and returns either the container
  or an `AstridPersistenceFailure`. A failed open records a `persistence` OSLog
  fault with the schema, store path and underlying SwiftData/Cocoa error,
  records the safe `persistenceUnavailable` diagnostic issue, and shows a
  controlled startup error screen with Copy Error Details and Try Again. It
  never deletes, resets or replaces the store and never falls back to an
  in-memory container.
- **Interrupted first launch**: a database file without any tables holds no
  data, so startup lets SwiftData finish creating it.
- **Startup preflight and recovery**: before SwiftData opens an existing
  store, `AstridPersistence` performs a read-only SQLite probe with a short
  busy timeout, checks readability and reads the CoreData model version
  identifier. A locked, unreadable, corrupt or newer-schema store becomes a
  recoverable error state before SwiftData's open/migration path runs. A lock
  taken after the advisory probe is still serialized by SQLite; the probe is
  not a substitute for SQLite's own locking. Read-only connections are
  allowed (no false lock failure). Recovery is non-destructive: keep the store
  files in place, quit other Astrid instances, check Application Support
  permissions, free disk space and disk locks, or install the newer compatible
  Astrid build. Copy Error Details or the `persistence` unified log before
  retrying; never delete or replace the store to "fix" startup.
- **Pre-migration backups and restore**: when an existing store has an older
  schema than `AstridCurrentSchema`, `AstridPersistence` creates a consistent
  SQLite online backup (including committed WAL content) in
  `Application Support/Astrid/Persistence Backups` before SwiftData migrates;
  the newest five backups are retained. New backups are SQLite-integrity and
  metadata validated before they are moved into place; retention validates the
  newest backup and each candidate before deletion, preserving older copies
  if validation fails. A backup failure blocks the migration with a
  recoverable error instead of risking data. Backups are self-contained
  single-file stores; restores validate first, copy through a temporary file,
  clean stale restore temporaries and refuse to overwrite an existing
  database. The failure screen offers **Restore Latest Backup** for an
  unavailable or failed-backup store when a valid backup exists:
  `AstridPersistenceRecovery` moves the current store and all SQLite
  companions into a timestamped `Recovery Quarantine` folder (never deletes
  them), restores the newest valid backup, and moves the original files back
  if restoration fails. Locked or newer-schema stores do not offer this
  action. Recovery can also be done manually by quitting Astrid, moving the
  damaged store and companions aside and placing a validated backup at the
  default store location.
- **Downgrades**: an older build cannot open a store created by a newer schema
  version. The older binary may reject it, and builds with this safeguard show
  an incompatible-store error instead of crashing. Do not downgrade against an
  existing store; restore the newer build or start from a backed-up store.
- **Runtime writes and ownership**: all SwiftData mutations run on the main
  actor. The session controller owns its session context and a
  `DownloadManager` owns a separate context created from the same container,
  so a download rollback cannot discard unrelated session preferences or
  saved-server changes and vice versa. Small preference stores create a
  short-lived context per operation through `AstridPersistence.makeContext`.
  All managed contexts disable implicit autosave; saves are explicit and
  checked, and failures are logged with their underlying error, recorded as
  `persistenceSaveFailure`/`persistenceUnavailable`, and rolled back rather
  than left dirty. Commands that can fail to persist surface an error to the
  caller; download state saves refresh in-memory rows from disk after rollback.
  Sync and explicit-create loops save each upsert/reconciliation step before
  awaiting the next server call, so pending logical mutations do not span
  transaction boundaries. Logically related mutations (download deletion
  tombstones plus priority rows, quality replacement record swap plus
  completion, subscription create/update/delete) share one save. Local media
  files are removed only after their tombstone is committed; a tombstone left
  by an interrupted deletion removes leftover local directories idempotently
  on the next sync. A tombstone stays until its files are confirmed gone, so
  a deletion made while the drive is away finishes when it returns. A
  superseded revision's files are removed only after the row stops describing
  them. Throttled progress reconciliation keeps the newer in-flight
  sample pending until its own acknowledgement, so a slow response cannot
  clear a later position.
- **Registry listings**: a listing speaks only for the rows that existed when
  it was requested. Rows created meanwhile are not absent, rows deleted
  meanwhile do not return, and an older revision never replaces a newer one. A
  listing that says more pages follow without a usable cursor fails instead of
  passing for complete, because absent rows are removed locally.
- **Moving the download folder**: `DownloadManager.isMovingStorage` stops
  transfers, syncs, creations and deletions while the library is copied, and
  the bridge refuses server switches and further moves. Copies are flushed to
  the drive before the originals are deleted. A profile opened during the move
  follows the files. A folder that cannot be listed fails the move rather than
  counting as empty. Stale security-scoped bookmarks are renewed on use.
- **Device identity**: Silo registers downloads against the device id. It is
  kept in a file and mirrored in `UserDefaults`; an unreadable file is never
  overwritten.
- **Credentials**: a token rotation that lands after a server switch is still
  stored, but only over the session it replaced. Forgetting a server removes
  its Keychain item before its row, so a refusal leaves a server that can be
  forgotten again.
- **Edited server addresses**: rows are scoped by server address, and an edit
  re-scopes them in the save that changes the server (`ServerAddressMove`). Add
  any new address-scoped model there. Download folders are found under earlier
  addresses when the library loads, so an unplugged drive catches up later.
- **Cache limits**: the artwork cache trims its oldest copies past 1 GB.
- **Durability, caches and interruption**: committed SwiftData rows survive
  abrupt termination through SQLite WAL; download repair reconciles partial and
  finalized files on the next launch, and interrupted transfers remain
  resumable. A quality replacement interrupted between its filesystem swap and
  database save restores the original download directory from its backup,
  discards the unverified replacement and marks the replacement failed, so
  files and rows agree again. If the original cannot be moved back yet, the row
  keeps its staging id and the next reload tries again. Replacement folders no
  row refers to are removed on load, except a backup that may be the only good
  copy. Media that cannot be read is left alone, not marked damaged. Interrupted directory migrations retain the old
  root until the preference save commits and clean staging on retry.
  Authoritative local state is the SwiftData store (saved servers,
  preferences, playback choices, download records/progress/subscriptions and
  replacement state) plus stored media/manifests. Artwork, thumbnails and
  temporary replacement staging are rebuildable caches; never treat cache loss
  as user data loss. `prepareForSleep`/`prepareForTermination` flush pending
  progress best-effort, while committed rows never depend on those hooks.
- **Audit guardrails**: `Scripts/check-persistence.sh --source` rejects
  `fatalError`, `preconditionFailure`, forced `try`/casts/unwraps and swallowed
  `try?` SwiftData fetch/save calls, implicit persistence autosave, and direct
  `ModelContext` creation in startup, persistence, download-manager and
  session-controller paths; production `ModelContainer`,
  `ModelConfiguration` and `ModelContext` creation stays centralised in
  `AstridPersistence`.
- **Regression gate**: `Scripts/check-persistence.sh` enforces centralised
  production container creation, absence of termination/forced operations in
  persistence paths, the persistence test suites, and packaged-app launch
  checks for fresh, current, historical, newer, corrupt, locked and unreadable
  stores plus pre-migration backup verification. `Scripts/check.sh` runs the
  source audit and native tests; CI and the release workflow run the packaged
  Release checks before creating release artefacts. Persistence gate tests
  additionally cover backup validation/retention/interrupted restore,
  non-destructive recovery, context isolation, genuine SQLite exhaustion on an
  isolated volume, and isolated-process SIGKILL at commit boundaries.

## 7. Synchronisation

Synchronisation is explicit and controlled; avoid unnecessary repeated
requests. Consider initial connection, library refresh, incremental updates
(only where the API documents them), watch progress, cache invalidation,
authentication expiry, network interruption and multiple server
configurations.

## 8. Playback

See [PLAYBACK.md](PLAYBACK.md) — authoritative for playback. Separation
requirements: networking, engine control and presentation are separate types;
the native layer presents playback (surface and chrome); the player's clock is
not the source clock — the plan's timeline fields decide seeking, progress
reporting and subtitle alignment.

## 9. Concurrency

Use Swift Concurrency and respect actor isolation. Keep UI-related state on the
main actor; avoid blocking the main thread; support task cancellation; avoid
unnecessary unstructured tasks; use `Sendable` correctly; introduce no data
races.

## 10. Dependency management

Prefer Apple frameworks. Third-party dependencies require justification and a
small surface. Do not introduce multiple persistence frameworks or overlapping
networking libraries.

### 10.1 AetherEngine (playback engine dependency)

**AetherEngine** (`https://github.com/Silo-Server/AetherEngine`, pinned to a
reviewed Silo revision, PLAYBACK.md §16.3) plays supported original files,
including Matroska/WebM, AVI, WMV, FLV, Ogg, the QuickTime family and
188-byte transport streams (PLAYBACK.md §16). LGPL-3.0 with the Apple DRM exception; the FFmpeg libraries
are bundled as dynamic frameworks by `FFmpegBuild`, and the engine's `LICENSE`
and third-party notices ship with the app.

- **Scope**: the native playback subsystem owns Aether, its presentation
  surface, audio and picture controls, caption cues and PiP integration.
  Aether uses AVPlayer internally for remote HLS. Astrid creates a separate
  AVFoundation adapter only for plans requiring a fallback (PLAYBACK.md §19).
  The router preserves volume, speed and the session event handler across
  transitions. Retire the standalone adapter once the remaining routes pass
  the same compatibility tests through Aether.
- `Package.resolved` is committed.
- The app sandbox must allow incoming connections
  (`ENABLE_INCOMING_NETWORK_CONNECTIONS`, `com.apple.security.network.server`):
  the engine serves its native route through a localhost loopback HLS server.

### 10.2 SwiftLibass

Astrid pins [SwiftLibass 1.5.0](https://github.com/mihai8804858/swift-libass/tree/59ebafb826f1909c018bc1df10e16af3dc3ea1b7)
for authored ASS and SSA. AVPlayer and the plain cue parser cannot reproduce
vector drawings, font attachments, karaoke or animation. Only
StyledSubtitleRenderer imports it. One actor owns each script's C allocations
and renders coverage masks into immutable Core Graphics images. Fonts stay in
the track's libass instance. Native code fetches the issued script and font
URLs through the authenticated subtitle transport. The bundled notices cover
SwiftLibass, libass and its font and shaping libraries.

### 10.3 Sparkle (application updates)

Astrid pins [Sparkle 2.11.0](https://github.com/sparkle-project/Sparkle) for
automatic updates from GitHub Releases. `Astrid/Platform/AppUpdates.swift` owns
one `SPUStandardUpdaterController`; Sparkle's standard user driver presents the
available version, release notes and Update Now/Later choice, download
progress, signature verification, installation and relaunch. Astrid adds no
custom update interface or download mechanism.

- **Released app only**: builds with any other bundle ID never start the updater.
- **Stable feed only**: `SUFeedURL` is the signed appcast on the
  workflow-managed `updates` branch, updated only from published non-prerelease
  GitHub Releases. The previous feed remains in place while a release builds or
  if its workflow fails. No beta feed or channels are configured.
- **Approval required**: `SUAllowsAutomaticUpdates` and
  `SUAutomaticallyUpdate` are `NO`, so updates are never downloaded or
  installed without the viewer choosing to do so.
- **Signed updates**: `SUVerifyUpdateBeforeExtraction`, `SURequireSignedFeed`
  and `SURequireFeedBundleIdentifier` validate the EdDSA-signed appcast and
  update archive. Release tags and EdDSA signing are performed by
  `.github/workflows/release.yml` (see [CONTRIBUTING](../CONTRIBUTING.md#releases)).
  Release builds are ad-hoc signed rather than Developer ID signed or
  notarised, so they do not require a paid Apple Developer account; the
  existing Gatekeeper open-anyway instructions still apply.
- **Settings**: the Settings Updates toggle writes Sparkle's own
  `automaticallyChecksForUpdates` preference, which also controls the launch
  check; Sparkle persists it, so no second preference store is kept.
- **Sandbox**: the app embeds Sparkle's framework and enables its Installer
  XPC service in `Astrid/Info.plist` with the mach-lookup entitlements in
  `Astrid/Astrid.entitlements`. Its outgoing network entitlement covers the
  update feed and archive downloads. Ad-hoc release builds disable the
  hardened runtime so Library Validation can load Sparkle without a Developer
  ID team.

## 11. Configuration

Keep environment-specific configuration outside production source code.
Development configuration must not contain production credentials. Signing
credentials and secrets must never be committed.

## 12. Architectural changes

Significant architectural changes are documented before implementation. Prefer
small, reversible decisions. Follow
[Reuse and duplication](../CONTRIBUTING.md#reuse-and-duplication) when deciding
whether to extend a component or add an abstraction.
