# Sourcery review rules

These are dashboard rules for Sourcery code review, ordered by the harm a missed
problem would cause. Each rule covers one topic and is kept under 3,000
characters. Every path pattern matches files in this repository.

When entering these in Sourcery's dashboard, paste only the path patterns and
rule text. The evidence is reference material for this document.

Formatting, lint, the generated frontend bundle and workflow checks are already
enforced by SwiftFormat, SwiftLint, Biome, CI and the check scripts, so they are
not repeated here. Guidance Sourcery already reads from `AGENTS.md` and its
linked guides is also left out, including Keychain-only credentials, never
logging signed media URLs or tokens, playback timeline semantics, main-actor
isolation, and official fixture use with provenance recording.

## 1. Sanitise and privacy-test new logged or exported fields

**Path patterns**

- `Astrid/**/*.swift`

**Rule**

Flag any new or changed logged or exported diagnostic field, message or report
line unless it is validated through an existing allowlist or redactor and
covered by a privacy test. Do not interpolate free-form server text, URLs or
query values, headers, tokens, account/profile/media/file/server IDs, titles,
paths or raw error descriptions into logs or diagnostics. Log fixed messages or
allowlisted codes, counts, statuses and booleans. Reuse
`SiloRedactor`/`SiloDiagnosticContext` and
`AstridDiagnosticsSanitizer` rather than redacting by hand. When adding a field
or log value that can contain dynamic data, add a sensitive value to
`AstridDiagnosticsPrivacyTests` and the relevant formatter test, and omit
unknown or malformed values rather than repairing them.

**Evidence**

- [AstridDiagnosticsPrivacyTests.swift:18](../AstridTests/AstridDiagnosticsPrivacyTests.swift#L18) injects tokens, URLs, identifiers, paths and raw errors into every snapshot source and asserts none reach the report.
- [AstridDiagnosticsSanitizer.swift:24](../Astrid/Diagnostics/AstridDiagnosticsSanitizer.swift#L24) treats completeness as secondary to privacy and drops values outside allowlists; [SiloDiagnosticsRedactor.swift:22](../Astrid/Networking/SiloDiagnosticsRedactor.swift#L22) defines the sensitive header, body and query names.
- [PlaybackLog.swift:10](../Astrid/Features/Playback/PlaybackLog.swift#L10) and [AstridDiagnosticsPrivacyTests.swift:108](../AstridTests/AstridDiagnosticsPrivacyTests.swift#L108) show logs and exported diagnostics must omit addresses, session IDs and free-form failure details.
- Direct loggers also exist outside `*Log.swift`, for example in [ServerConnector.swift:41](../Astrid/Features/Connection/ServerConnector.swift#L41) and [PlaybackMediaLoader.swift:45](../Astrid/Features/Playback/Engine/PlaybackMediaLoader.swift#L45).

## 2. Tear down playback resources and reject stale callbacks

**Path patterns**

- `Astrid/Features/Playback/**/*.swift`

**Rule**

Every resource owned by a playback session must be cancelled or released on
every exit path: finish, leave, failure, stop, window close and starting another
title. Flag any new unstructured task or loop, observer, control socket, display
sleep assertion, Picture in Picture controller, Now Playing update, subtitle or
PGS fetch, engine load or temporary file that is not cleaned up in
`PlayerSession.finish` and `PlaybackStage.stop` as appropriate. Also flag async
callbacks and resumed continuations that can mutate state after the session
finished or after a newer plan/session replaced the old one. Use `finished` for
session teardown, and when a newer plan or session can replace the old one
without finishing the session, also compare the captured plan/session ID or a
generation counter; `Task.isCancelled` alone is not enough. Add a teardown or
stale-callback regression test whenever a new task or resource is introduced.

**Evidence**

- Existing teardown lives in [PlayerSession+Progress.swift:326](../Astrid/Features/Playback/Presentation/PlayerSession+Progress.swift#L326) and [PlaybackStage.swift:346](../Astrid/Features/Playback/Presentation/PlaybackStage.swift#L346); quit waits for pending stops in [PlaybackTermination.swift:27](../Astrid/Features/Playback/Presentation/PlaybackTermination.swift#L27).
- Stale-work guards already exist for reconnect generations, subtitle fetch IDs and plan identity; see [PlayerSession.swift:86](../Astrid/Features/Playback/Presentation/PlayerSession.swift#L86), [PlayerSession.swift:139](../Astrid/Features/Playback/Presentation/PlayerSession.swift#L139) and [PlayerSession+Control.swift:18](../Astrid/Features/Playback/Presentation/PlayerSession+Control.swift#L18).
- Teardown expectations are locked by [WebSessionControllerPlaybackStopTests.swift:233](../AstridTests/Web/WebSessionControllerPlaybackStopTests.swift#L233) and [PlaybackTerminationTests.swift:15](../AstridTests/PlaybackTerminationTests.swift#L15).

## 3. Do not let an in-flight read overwrite confirmed local state

**Path patterns**

- `Astrid/Features/**/*Model*.swift`

**Rule**

When an async read can overlap a confirmed local action, the read's answer must
not replace values that action changed while the read was suspended. Flag any
dictionary, array or row state assigned directly from an awaited read when a
favourite, watchlist, watched, dismissed, metadata or edit action could have
changed it in the meantime. Track local mutations per field with a revision or
dirty marker, or reject the read with a layout/read generation; do not trust a
current-vs-read-start value comparison alone because two confirmed edits can
return a flag to its original value (ABA) and still be overwritten by the read.
Preserve any field changed since the read began even if it returned to its
original value. Flag refreshes that rely only on server state to restore a card,
row or flag removed by a confirmed action. Add held-read regression tests for a
single action and for an ABA sequence.

**Evidence**

- PR [#22](https://github.com/Astrid-Media-Player/astrid/pull/22) found batch reads reverting newly confirmed episode favourite and watchlist actions.
- The current snapshot comparison in [TitleDetailModel+Episodes.swift:235](../Astrid/Features/Detail/TitleDetailModel+Episodes.swift#L235) does not catch ABA edits; the dismissal epoch and stale filter are in [HomeModel+Dismissal.swift:81](../Astrid/Features/Home/HomeModel+Dismissal.swift#L81).
- Held-read regression coverage is in [TitleDetailBatchEpisodeTests.swift:240](../AstridTests/TitleDetailBatchEpisodeTests.swift#L240).

## 4. Treat cancellation as cancellation, not failure or fallback

**Path patterns**

- `Astrid/Features/**/*.swift`
- `Astrid/Networking/**/*.swift`
- `Astrid/Web/**/*.swift`
- `Astrid/Artwork/**/*.swift`

**Rule**

Flag any `catch`, `try?` or `if let` path that turns `CancellationError`,
`URLError.cancelled` or `Task.isCancelled` into a failure result, error log,
cached capability value or fallback request. Also flag cancelled work that can
still mutate model or UI state, write a cache or start another request after
cancellation; return early instead. Check `Task.isCancelled` at the points where
the work would commit state, update a cache or start a follow-up request. When
sharing an in-flight child task, track waiters and cancel the shared task only
when the last waiter cancels; one caller's cancellation must not abort work
another caller still awaits. Use `withTaskCancellationHandler` to detach a waiter
and cancel the child only when no waiters remain. Use
`isCatalogBatchCancellation` only to classify an error as cancellation. Flag a
handler that cancels a shared task while other waiters remain, and flag a
cancelled load that caches "unsupported" or continues with per-item requests.

**Evidence**

- PR [#22](https://github.com/Astrid-Media-Player/astrid/pull/22) found cancellation cached as an unsupported capability and a cancelled batch falling back to more requests.
- Cancellation classification is in [CatalogItemsBatch.swift:107](../Astrid/Features/Home/CatalogItemsBatch.swift#L107). The wrappers in [TitleDetailModel+Episodes.swift:143](../Astrid/Features/Detail/TitleDetailModel+Episodes.swift#L143) and [TitleDetailModel+Episodes.swift:182](../Astrid/Features/Detail/TitleDetailModel+Episodes.swift#L182) show `withTaskCancellationHandler` but currently cancel unconditionally; new shared work must add the waiter check this rule requires. Load propagation is in [TitleDetailModel+Episodes.swift:72](../Astrid/Features/Detail/TitleDetailModel+Episodes.swift#L72).
- The cancellation regression is in [TitleDetailBatchEpisodeTests.swift:178](../AstridTests/TitleDetailBatchEpisodeTests.swift#L178).

## 5. Rebuild fresh-attempt and display negotiation state from current facts

**Path patterns**

- `Astrid/Features/Playback/Presentation/PlayerSession*.swift`
- `Astrid/Features/Playback/Presentation/PlaybackStarter.swift`
- `Astrid/Features/Playback/Domain/PlaybackCapabilityProbe.swift`
- `Astrid/Features/Playback/Domain/PlaybackPlan.swift`

**Rule**

On a new attempt with a fresh `playback_attempt_id`, including a fresh attempt
started after reconnect or re-acquisition, and on a display-change replan,
rebuild server-dependent negotiation and output fields from current server
capabilities and the latest measured display facts. Flag fields that replay old
opt-in feature flags, per-delivery codec lists, HDR claims or an old output
context. Normal reconnect and other replans repeat attempt-sticky fields
unchanged; do not flag that reuse. A transport retry that reuses the same
`playback_attempt_id` must replay the exact original start body unchanged; flag
a retry that recomputes fields or changes the attempt ID. Preserve the
difference between an omitted quality preference and explicit Auto; normalize
the legacy `original` value through `PlaybackQualityPreference` instead of
treating it as pinned. If the viewer chooses quality while a fresh start has no
plan yet, retain the latest choice and apply it once the plan is adopted instead
of dropping it.

**Evidence**

- PR [#20](https://github.com/Astrid-Media-Player/astrid/pull/20) found stale HDR claims after a display change and server-only flags echoed as client features.
- PR [#21](https://github.com/Astrid-Media-Player/astrid/pull/21) found a fresh attempt overriding the profile's quality, a lost quality choice made while starting, and the legacy `original` alias treated as pinned.
- The fixes and patterns are in [PlayerSession+Attempts.swift:132](../Astrid/Features/Playback/Presentation/PlayerSession+Attempts.swift#L132), [PlayerSession+Recovery.swift:48](../Astrid/Features/Playback/Presentation/PlayerSession+Recovery.swift#L48), [PlayerSession+Intents.swift:241](../Astrid/Features/Playback/Presentation/PlayerSession+Intents.swift#L241), [PlaybackCapabilityProbe.swift:99](../Astrid/Features/Playback/Domain/PlaybackCapabilityProbe.swift#L99) and [PlaybackPlan.swift:325](../Astrid/Features/Playback/Domain/PlaybackPlan.swift#L325).
- Same-ID start retries must reuse the identical body and attempt ID, as documented in [PLAYBACK.md:884](PLAYBACK.md#L884).
- Coverage is in [PlaybackRouteCapabilityTests.swift:152](../AstridTests/PlaybackRouteCapabilityTests.swift#L152) and [PlaybackQualitySessionTests.swift:57](../AstridTests/PlaybackQualitySessionTests.swift#L57).

## 6. Carry new fields through every layer of the Swift and web bridge

**Path patterns**

- `Astrid/Features/**/*.swift`
- `Astrid/Networking/**/*.swift`
- `Astrid/Web/**/*.swift`
- `Frontend/src/bridge/**/*.ts`

**Rule**

Flag any field the web UI needs to display or act on that is decoded from Silo,
added to a native model or added to a `Web*` payload but not carried end to end
to the frontend. Ignore fields used only inside native code, logs or
diagnostics. When the web UI needs the field, add it to the Swift payload with
its camelCase wire key, copy it in every mapper such as `WebFeatureMapper`, add
the matching field to `Frontend/src/bridge/types.ts` and the component consumer,
and lock both sides with a Swift encode/round-trip test and a frontend contract
or type test. Optional nil fields should stay omitted, not become explicit
nulls. Flag a payload field present in one source-of-truth file and missing from
the other, and flag a mapper that drops a field the web UI needs.

**Evidence**

- PR [#22](https://github.com/Astrid-Media-Player/astrid/pull/22) found `play_content_id` decoded into `CatalogCard` but dropped by `WebCatalogCard` and `WebFeatureMapper.card`.
- The shared contract is in [WebFeaturePayloads.swift:273](../Astrid/Web/WebFeaturePayloads.swift#L273), [WebFeatureMapper.swift:27](../Astrid/Web/WebFeatureMapper.swift#L27) and [types.ts:790](../Frontend/src/bridge/types.ts#L790).
- Contract coverage is in [WebFeaturePayloadTests.swift:102](../AstridTests/Web/WebFeaturePayloadTests.swift#L102) and [TitleDetailBatchEpisodeTests.swift:290](../AstridTests/TitleDetailBatchEpisodeTests.swift#L290). The shape-lock tests in [bridge.types.test.ts:18](../Frontend/tests/bridge.types.test.ts#L18) do not yet cover `CatalogCardPayload` or `playContentID`; frontend coverage for new fields still needs adding.

## 7. Keep async tests synchronised by explicit signals, not scheduling luck

**Path patterns**

- `AstridTests/**/*.swift`

**Rule**

Do not use `Task.yield()`, fixed sleeps, poll counts or child-task scheduling
order to prove that two async operations joined or ran in a particular sequence.
Gate stubs with explicit continuations or signals, wait for a concrete state
change with a bounded timeout, and record a test failure if the timeout expires.
Never leave an unbounded continuation wait that can hang when the expected call
arrives early or never arrives. Compare concurrent results order-independently
while preserving multiplicity, for example sort deterministic identifiers before
comparing. Use a set only when uniqueness is guaranteed or duplicate entries are
irrelevant; otherwise assert call counts or duplicate requests explicitly so
repeated work cannot pass. When fixing a flaky test, add an assertion on the
explicit join signal or released gate so the ordering is checked.

**Evidence**

- PR [#27](https://github.com/Astrid-Media-Player/astrid/pull/27) found an unbounded dismissal wait that could hang and a `Task.yield()` ordering assumption that made a repeated-dismissal test flaky.
- PR [#22](https://github.com/Astrid-Media-Player/astrid/pull/22) found a fallback test asserting an alternating order for child-task calls.
- Gate and join patterns are in [ContinueWatchingDismissalSupport.swift:77](../AstridTests/ContinueWatchingDismissalSupport.swift#L77) and [ContinueWatchingDismissalModelTests.swift:274](../AstridTests/ContinueWatchingDismissalModelTests.swift#L274).

## 8. Pin locale and timezone, then assert literal test results

**Path patterns**

- `AstridTests/**/*.swift`
- `Frontend/tests/**/*.test.ts`
- `Frontend/tests/**/*.test.tsx`

**Rule**

Flag assertions that depend on the machine's locale or timezone, and flag
expected text built with the same production formatter under test because a
formatter bug would pass. Pin the locale and timezone in the test, then assert
the literal expected result. Pass pinned locale and timezone values explicitly
to formatters that take them; for global language or locale state, set it in
test setup and restore it afterwards. Tests that parse calendar keys such as
`YYYY-MM-DD` must name the timezone, assert literal dates, and cover
daylight-saving boundaries where relevant. Apply the same rule to frontend
tests for `formatDate`, `formatInstant`, `formatCount` and `t`.

**Evidence**

- PR [#21](https://github.com/Astrid-Media-Player/astrid/pull/21) found a bitrate test that failed under a Spanish locale because it hard-coded `1.5 Mbps`.
- [PlayerControlsTests.swift:58](../AstridTests/PlayerControlsTests.swift#L58) pins `en_US` and GMT, then asserts literal `00:05` and `12:15 AM`; [ReleaseCalendarTests.swift:8](../AstridTests/ReleaseCalendarTests.swift#L8) pins `America/New_York` and asserts literal request dates.
