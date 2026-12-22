# Astrid Sourcery review guidance

These rules add to the guidance Sourcery already reads from `AGENTS.md` and its
linked guides. Apply each rule only to changed files matching its path patterns.
Checks already enforced by SwiftFormat, SwiftLint, Biome, CI and the check
scripts are not repeated here.

## 1. Sanitise and privacy-test new logged or exported fields

Path patterns: `Astrid/**/*.swift`

Flag any new or changed logged or exported diagnostic field, message or report
line unless it is validated through an existing allowlist or redactor and
covered by a privacy test. Do not interpolate free-form server text, URLs or
query values, headers, tokens, account/profile/media/file/server IDs, titles,
paths or raw error descriptions into logs or diagnostics. Log fixed messages or
allowlisted codes, counts, statuses and booleans. Reuse
`SiloRedactor`/`SiloDiagnosticContext` and `AstridDiagnosticsSanitizer` rather
than redacting by hand. When adding a field or log value that can contain
dynamic data, add a sensitive value to `AstridDiagnosticsPrivacyTests` and the
relevant formatter test, and omit unknown or malformed values rather than
repairing them.

## 2. Tear down playback resources and reject stale callbacks

Path patterns: `Astrid/Features/Playback/**/*.swift`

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

## 3. Do not let an in-flight read overwrite confirmed local state

Path patterns: `Astrid/Features/**/*Model*.swift`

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

## 4. Treat cancellation as cancellation, not failure or fallback

Path patterns:
- `Astrid/Features/**/*.swift`
- `Astrid/Networking/**/*.swift`
- `Astrid/Web/**/*.swift`
- `Astrid/Artwork/**/*.swift`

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

## 5. Rebuild fresh-attempt and display negotiation state from current facts

Path patterns:
- `Astrid/Features/Playback/Presentation/PlayerSession*.swift`
- `Astrid/Features/Playback/Presentation/PlaybackStarter.swift`
- `Astrid/Features/Playback/Domain/PlaybackCapabilityProbe.swift`
- `Astrid/Features/Playback/Domain/PlaybackPlan.swift`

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

## 6. Carry new fields through every layer of the Swift and web bridge

Path patterns:
- `Astrid/Features/**/*.swift`
- `Astrid/Networking/**/*.swift`
- `Astrid/Web/**/*.swift`
- `Frontend/src/bridge/**/*.ts`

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

## 7. Keep async tests synchronised by explicit signals, not scheduling luck

Path patterns: `AstridTests/**/*.swift`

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

## 8. Pin locale and timezone, then assert literal test results

Path patterns:
- `AstridTests/**/*.swift`
- `Frontend/tests/**/*.test.ts`
- `Frontend/tests/**/*.test.tsx`

Flag assertions that depend on the machine's locale or timezone, and flag
expected text built with the same production formatter under test because a
formatter bug would pass. Pin the locale and timezone in the test, then assert
the literal expected result. Pass pinned locale and timezone values explicitly
to formatters that take them; for global language or locale state, set it in
test setup and restore it afterwards. Tests that parse calendar keys such as
`YYYY-MM-DD` must name the timezone, assert literal dates, and cover
daylight-saving boundaries where relevant. Apply the same rule to frontend
tests for `formatDate`, `formatInstant`, `formatCount` and `t`.
