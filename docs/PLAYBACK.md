# Astrid Playback Subsystem

## 1. Scope and verification

Astrid uses AetherEngine for supported originals and Silo HLS. See §19 for
standalone AVFoundation exceptions and the compatibility matrix. Astrid owns
session negotiation, source time, progress, recovery and native presentation.

Outstanding checks:

- **Control socket verification.** The player negotiates plan_invalidated_v1.
  Silo revision c010f9d0 documents the command but has no active sender.
  Tests exercise the command with a scripted replacement.
- **Verification.** The §9.4 manual matrix has not been recorded in full.

Baseline references follow. Recheck the current contract before implementation.

| Source of truth | Revision inspected |
|---|---|
| Silo Server repository | `3f5ff7ea5a837324740c497a584a43917c589e34` |
| Playback API (`docs/playback-api.md`) | same commit |
| Playback protocol v3 (`docs/architecture/playback-protocol-v3.md`) | same commit, marked **normative** |
| Playback v3 JSON Schemas (`docs/design/schemas/playback-v3/v3/`) | same commit |
| Golden fixtures (`internal/playback/testdata/protocol_v3/`) | same commit |
| `contracts/api/v2/openapi.json` | same commit |
| Silo Apple client (secondary reference only) | `b61cacc6f51487a72a4eb4c01368b57bfb429df5` |

Playback protocol v3 states: *"This document, the JSON Schemas … and the golden
fixtures … are the contract. Where this document and a client implementation
disagree, the client is wrong."* Astrid treats it that way.

## 2. Silo playback contract

Everything below is traceable to one of the documents listed in §1. Where a wire
detail is a testing concern, the local fixture lives in `AstridTests/Fixtures/Playback/`.

### 2.1 Operations

All under `/api/v2`, all requiring an account credential, mutations also
requiring `X-Profile-Id`. Confirmed present in `openapi.json`:

| Operation ID | Method and path | Purpose |
|---|---|---|
| `getPlaybackCapabilities` | `GET /playback/capabilities` | Feature detection, `installation_id`, `deliveries` |
| `startPlayback` | `POST /playback/start` | Ask for a plan. **201 for every decision**, including refusal |
| `replanPlayback` | `POST /playback/{session_id}/replan` | Failure recovery, seek reanchor, track/quality/output change |
| `updatePlaybackProgress` | `POST /playback/{session_id}/progress` | Sequenced heartbeat |
| `stopPlayback` | `DELETE /playback/{session_id}` | End the session |
| `reportPlaybackRouteEvent` | `POST /playback/route-events` | Diagnostics. Never control |
| `getPlaybackMedia` | `GET/HEAD /stream/{session_id}` | Original bytes, range-capable |
| `getPlaybackManifest` | `GET/HEAD /playback/transcode/{session_id}/master.m3u8` | HLS |
| `getPlaybackSegment` | `GET /playback/transcode/{session_id}/segment/{name}` | HLS segments |
| `getPlaybackSubtitle` | `GET/HEAD /stream/{session_id}/subtitles/{track}` | Subtitle sidecar |
| `getPlaybackSubtitleFonts` | `GET /stream/{session_id}/subtitles/{track}/fonts` | ASS font bundle |
| `getPlaybackBandwidthProbe` | `GET /playback/bandwidth-probe` | Random bytes, rate measurement |
| `reportPlaybackBandwidthProbe` | `POST /playback/bandwidth-probe/results` | Report a measurement |
| `getPlaybackConnection` | `GET /playback/connection` | Server's view of this link |
| `resetPlaybackLearnedLimit` | `DELETE /playback/connection/learned-limit` | Clear a learned cap |
| `createPlaybackControlSocketTicket` | `POST /playback/sessions/{session_id}/control/ws-ticket` | Single-use control socket ticket |
| `connectPlaybackControlSocket` | `GET /playback/sessions/{session_id}/control/ws` | Server → client commands |

Playback also needs `GET /api/v2/watch/{id}` (`getWatchState`), which is where a
`file_id`, the media versions, marker ranges and artwork come from. It is the
existing browse→play hand-off and not part of this subsystem's ownership.

Before preparing a stream, Astrid checks `getPlaybackCapabilities` for
permission, a nonempty `installation_id` and protocol 3. When present, `state`
must be `available`. A `not_configured` response takes precedence over the
empty protocol list so viewers see the server configuration problem.

### 2.2 The five rules that shape the design

1. **The server owns the decision.** The client reports what it can do; the
   server returns a `playback_plan` and the client executes it. The client never
   picks a bitrate rung, container, or transcode recipe.
2. **A terminal refusal is a `201` with a body.** HTTP error statuses describe
   the *request*. `outcome: "adaptation_unavailable"` with a `terminal.reason`
   describes the *media*. Client code paths must keep these separate.
3. **The player clock is not the source clock.** `timeline` carries four
   distinct numbers (§2.4). Conflating them is described upstream as the most
   common v2 client bug and silently corrupts resume, seeking and subtitles.
4. **Progress reports are the only heartbeat.** Media requests count as activity
   only when the API server sees them. Every 10 s is the documented cadence,
   against a 45 s idle window.
5. **Replan is the only way a plan changes.** Route events are diagnostics; a
   `429` on one means drop it, never retry it.

### 2.3 Capability evidence

`client_capabilities.video_evidence` / `audio_evidence` declare *how* the client
knows what it knows: `exact`, `platform_attested`, or `declared`.

On `exact` and `platform_attested`, a codec named in `codecs_video` without a
matching `video_decode[]` entry is treated as **not eligible for direct play** —
a flat claim without backing detail earns nothing and the plan carries
`evidence_insufficient_for_direct`. An omitted bound inside an entry means
*unconstrained*, not *unknown*.

Astrid will therefore declare `platform_attested`: VideoToolbox is a
platform-backed decoder stack that can be enumerated per codec but does not
expose profile/level enumeration. Astrid **must** populate `video_decode[]` for
every codec it advertises, and must not overstate bounds.

### 2.4 The timeline model

| Field | Meaning |
|---|---|
| `source_start_seconds` | Where in the media this plan begins |
| `stream_origin_seconds` | Source position that byte zero of the transport corresponds to |
| `player_start_seconds` | Where to seek the player after load |
| `timeline_offset_seconds` | Add to a player position to get a source position |
| `can_seek_anywhere` | Whether the runtime is known and fully seekable |
| `seek_restoration` | `player_position` (client seeks) or `source_position` |

Three shapes:

- **Direct / transcoded:** `stream_origin == 0`, `timeline_offset == 0`,
  `player_start == requested`, `seek_restoration == player_position`.
- **Copy remux over HLS:** starts at a keyframe before the requested position.
  `stream_origin == timeline_offset == resolved origin`,
  `player_start == requested − origin`, `seek_window_end_seconds` **absent**
  (open window), `can_seek_anywhere == false`, `seek_restoration == source_position`.
  Every seek goes back through the server as `seek_reanchor`.
- **Progressive remux:** same shape, forward-only, no byte ranges.

`source.duration_seconds` is the full runtime: not `total − source_start`, not
adjusted by the offset, absent when unknown, and **never** replaced by the
engine's reported duration (on an HLS copy the engine reports what has been
produced so far, so a scrubber built on it grows while the user watches).

### 2.5 Subtitles

Subtitles occupy one dense **combined ordinal space**: external sidecars
`0…E-1`, embedded streams `E…E+M-1`, downloaded `E+M…E+M+D-1`.

A track with no deliverable representation keeps its ordinal and is published
with `delivery: "burn_in_only"` and no URL. Omitting it would leave a hole and
misaddress every later track. A track nothing can render also keeps its ordinal
with `unplayable: true`.

`playback_plan.subtitle.inventory` is authoritative. Astrid selects by echoing
`track_id` or `combined_index` and **never** derives an ordinal by counting
tracks. Inventory URLs are published even when `mode` is `off`, so the subtitle
menu can be built without asking for a plan.

On the first playable plan, Astrid applies the item's effective subtitle
preferences (API-INTEGRATION.md §11m). The watch document has no authoritative
playback track IDs. Compare the chosen inventory entry with the plan's
selection and send one `track_change` from the resume point only if needed.
Later replans do not reapply preferences over a manual Off.

- **Off** allows only forced captions matching the playing audio when enabled.
- **Auto** honours a saved track signature, otherwise prefers full subtitles
  for foreign audio. For matching audio or no language match, only matching
  forced captions are considered.
- **Always on** prefers the saved track or full dialogue in the requested
  language. Servers without the fallback contract retain Astrid's earlier
  selection when the requested language has no match.
- The effective fallback from watch state is tried after the preferred language
  and its regional variants. Full fallback subtitles can replace a forced-only
  preferred match. Auto suppresses full fallback subtitles when the selected
  audio already uses that language. Unplayable entries are skipped.

Selection is checked against Silo's `contracts/playback/subtitle-selection-conformance.json`
(revision `2628a88e5be2b198996cc19484f41729e0104240`).

`mode` is `off`, `render`, `convert` (server converts to WebVTT), or `burn_in`
(forces a transcode). A `render` decision carries exactly one of `artifact`,
`embedded`, or `hls_rendition`. Artifacts are **never** carried over from a
previous plan — take the current plan literally.

PGS is delivered as lossless binary `.sup`; ASS as `.ass`; text as `.vtt`
(never mix the suffix up — a mismatched suffix is a `415`).

### 2.6 Progress and stop

Progress body: `{installation_id, sequence, position, is_paused}`.
`position` is a **source** position (player position + `timeline_offset_seconds`).
`sequence` is a client-allocated positive 64-bit integer, monotonic per session;
the server applies compare-and-set so a higher sequence wins even if the
position moves backwards.

| Result | Meaning |
|---|---|
| `200 applied` | Committed |
| `200 stale_sample` | A higher sequence landed; adopt `accepted` |
| `200 replayed` | Identical resend; safe |
| `409 progress_conflict` | Sequence reused with a different payload — a client bug |
| `403` / `404` / `410` / `503` | Ownership, unknown, ended, store outage |

Stop body: `{installation_id, stop_id}` plus an optional final sample.
`stop_id` is a canonical UUID minted once and reused across retries; every later
DELETE replays the stored receipt. A session that expired or was ended
server-side is stopped under a server-minted `stop_id`, so a client stop replays.

On a normal macOS quit, `MainWindowDelegate` asks `PlaybackTermination` to
stop the active player and gives pending stops up to two seconds to finish,
including a stop already sent when the window closed. An idle quit is immediate.
The [Silo Apple delegate](https://github.com/Silo-Server/silo-apple/blob/904d45cd212e4a384a92fc410e68f078c467342e/iosApp/iosApp/macOS/SiloMacAppDelegate.swift)
uses this grace period for plan summaries. Astrid waits for the session DELETE.
A crash or force quit can bypass AppKit entirely. Silo then applies its
[session expiry rules](https://github.com/Silo-Server/silo-server/blob/e95214f838adb262ba8144377322fdf8d5a4e58b/docs/architecture/playback-lifecycle.md)
using the last activity and progress it received.

#### Split movies and episodes

A movie on two discs or an episode in several files is one title whose parts
each play on their own clock. When Silo advertises `multipart_item_timeline_v1`,
Astrid lists it in `client_features` and Silo opens the right part and saves one
position for the whole title. `MultipartVideo.swift` picks the file a start names:

| Start | `file_id` | `start_position` |
|---|---|---|
| Resume | first part | omitted, so Silo picks the part |
| Start over | first part | `0` |
| Next part | that part | `0` |
| Pause timeout, retry or unsent offline position | the part the position is inside | that position |

- Progress and stop samples stay positions in the playing file. Silo adds up the
  parts, and only the last one marks the title watched.
- `user_data` positions are on the whole title. Never send one as a
  `start_position`, or compare it with one part's length.
- The end of a part starts the next one without a Next Up card or countdown,
  even when automatic play of the next episode is off.
- Silo keeps the position of a rewatch, so Play on a watched split episode
  offers it.
- A streamed part does not move the local position of a downloaded copy. A
  download holds one file, and `syncProgress` cannot say which part it was, so
  finishing any part offline can still mark the title watched.

An older server gets the same requests as before and saves nothing for a part.
See [multipart video](https://github.com/Silo-Server/silo-server/blob/1f2c626d9edb25cefe5679489db9f19ebe69c590/docs/progress-api.md#multipart-video).

### 2.7 Replan

`operation` is one of `failure_recovery`, `seek_failure_recovery`,
`seek_reanchor`, `track_change`, `quality_change`, `output_change`.

- Failure recovery sends back every tried `plan_attempt_key` in
  `attempted_plan_keys` (max 16) and `attempt_count` (1–8). That is the loop
  guard; a device that fails everything reaches a terminal instead of cycling.
- Intent operations (`track_change`, `quality_change`, `output_change`) keep the
  previous route eligible — being handed back a plan you already tried is
  correct there and must not be treated as a loop.
- `quality_change` requires a non-empty `quality_preference`.
- Replans take a 15 s lease keyed on `replan_request_id`, so retry-on-timeout is
  safe with the same id. Superseded HLS transports are rejected per URL (§2.8).
- `/watch/{id}` artwork is optional and used for Now Playing; missing artwork
  falls back to the catalog detail's.

### 2.8 Session liveness and recovery semantics

| Situation | Server answer | Astrid behaviour |
|---|---|---|
| Idle / expired / server restart | `404` | Start a new attempt at the saved position if still watching, except for progress while control is reconnecting |
| Progress during control reconnection | `404` | Keep the heartbeat running. A stopped attempt can answer progress with 404 before ticket minting reports a terminal 410 |
| Control ticket after restart | `503 dependency_unavailable` | Retry with backoff on the same play. A control-only copy can accept progress and commands while replan still answers 404 |
| Start source file missing or storage offline | `404` from `startPlayback` | Show that the title's media file is unavailable right now and offer Retry; do not treat the session as gone or the file as deleted |
| Administrator ended it | `410 playback_session_ended` | Leave playback; **never** restart at the same position |
| Paused too long (attempt listed `paused_timeout_v1`) | `410 playback_session_paused_timeout` | Close the player and offer Resume or Close. Resume starts a new attempt at the paused source position. |
| Server withdrew the plan | `plan_invalidated` control command | Ack, recover, complete before `deadline_ms`; no answer = session stopped |
| A route that played and then lost the network | not a failure | Reconnect with backoff; **not** `failure_recovery` |
| Media `404`/`410` from a proxy or `st`-only request | always `410` | Confirm with a replan or progress post before leaving |

When Silo ends a paused session with `410 playback_session_paused_timeout`,
Astrid closes the player and shows the restrained "Playback paused" dialog
("Ready to continue watching?" with Resume). Resume starts a new attempt with a
fresh `playback_attempt_id` and an explicit `start_position` at the paused
source position, using the current profile scope: access tokens may have
refreshed during the pause. A failed resume dismisses the prompt and reports
the failure once; the timeout prompt is not shown again.

HLS transports are bound to a generation marker (`silo_transport`). A request
against a superseded transport answers `404 playback_transport_superseded`
before the replan's response reaches the client — that is terminal for *that
URL*, not for the session.

### 2.9 Media authentication

Astrid uses the plan's own media URLs, which carry a signed playback token (`st`,
or a node token in the path) and authorise themselves. AVPlayer opens them
directly and every request it derives — manifest, segments, byte ranges —
inherits that authority.

Astrid does **not** negotiate `header_authenticated_media_v1` and does not send
`parallel_range_origin_v1` (§3.3). Consequences the client owns:

- **Token lifetime.** The signed reference lives 24 h and is bound to the login
  session that started playback; stopping the session, signing out or disabling
  the account ends it. A media request that fails authorisation is resolved by
  confirming with a replan or a progress post and acting on that answer, never
  by assuming the session ended (§2.8).
- **No credential in logs.** These URLs are credentials: never logged,
  persisted or included in diagnostics beyond the event keys the contract
  allows (§8.3).
- **A playlist cannot widen scope.** The token authenticates only the session it
  names, so a rewritten URI that points elsewhere simply fails.

### 2.10 Direct Connections on macOS

**Keep regular transport on macOS 15.8.** Silo's [new default](https://github.com/Silo-Server/silo-server/commit/b2053c6489c9c4c9ea8455206b7581ce62ddc664)
enables the server setting for installations without a saved value. A saved
`false` still wins. Neither setting changes Astrid's playback requests.
Direct play of an original file and Direct Connections are independent.
The latter carries media over a confirmed UDP path using QUIC and HTTP/3.

[Silo Direct v0.1.1](https://github.com/Silo-Server/silo-direct/blob/v0.1.1/Package.swift)
requires macOS 26. Its [build script](https://github.com/Silo-Server/silo-direct/blob/v0.1.1/scripts/build-apple.sh)
targets 26 for both arm64 and x86_64. A Swift availability check alone cannot
make that binary a dependency of Astrid's 15.8 target. Request a compatible
upstream build before adopting the package. Keep the deployment target and
AetherEngine unchanged. URLSession's HTTP/3 support alone cannot perform
peer discovery, signaling and route confirmation.

A second blocker is media authentication. The [bundle's playback rules](https://github.com/Silo-Server/silo-direct/blob/v0.1.1/contract/v1.md)
reject Direct plans with signed `st` or `token` query parameters.
`PlaybackCapabilityProbe` excludes `header_authenticated_media_v1` (§2.9).
Before enabling Direct, verify header authentication across originals, HLS,
subtitles and regular fallback, including token refresh and redirects. The
bundle requires `authorized_media_origins_v1` on regular starts as well.
Keep the start's feature list unchanged across replans.

Astrid omits `media_transport` on start and replan, which selects `regular`.
`PlaybackContractDecoder` reads the returned field, but the player has no
Direct engine to open a route. The synthetic offline plan in `OfflinePlayback`
also uses `.direct` for local files. Keep offline playback outside any network
routing decision.

#### Conditions for adoption

Follow the [Direct Connections client contract](https://github.com/Silo-Server/silo-server/blob/189807ced97a126e013d518b29c7524f2a819609/docs/direct-connections-api.md#client-contract)
and [v2 OpenAPI](https://github.com/Silo-Server/silo-server/blob/189807ced97a126e013d518b29c7524f2a819609/contracts/api/v2/openapi.json).
Start with Automatic mode. Keep control requests on the saved server address.

1. **Discover.** Read `GET /api/v2/capabilities/direct-connections`
   (`getDirectConnectionsCapability`, 200 `DirectConnectionsCapability`) with
   the signed-in profile after login, profile changes, foregrounding and
   capability invalidation. Revalidate by ETag. Require system-trusted HTTPS,
   `state: available`, `allowed: true`, an exact supported `protocol_revision`
   (currently the string `"1"`) and an available `api` host. API keys and
   View as user sessions cannot enroll. Stay regular on older servers, unknown
   states or revisions, a disabled setting, a stopped engine or a closed
   replica gate. Respect `Retry-After` on 503 without delaying regular playback.
2. **Enroll.** Use the login session, profile and `X-Silo-Device-Id` for
   `POST /api/v2/direct-connections/enrollment` (`enrollDirectConnectionDevice`).
   Send `DirectConnectionEnrollmentRequest` with a separate Keychain-backed
   node key per server and account and `connection_path: automatic`. Pass the
   200 `DirectConnectionEnrollment` ticket to the engine and renew halfway
   to `expires_at`. Re-enroll on signaling `401 invalid_token`, replace the key
   on `409 direct_node_key_conflict`, and surface `409 direct_device_limit`.
   In `SessionCoordinator`, cancel renewal and withdraw with DELETE on the
   same path (`withdrawDirectConnectionDevice`, idempotent 204) before
   closing the engine and discarding credentials. If offline, finish local
   sign-out and let the ten-minute lease expire.
3. **Verify the route.** Match addresses by `server_id`. Peer endpoints,
   node keys and the label `api` cannot identify a deployment. Use system
   trust for `coordination_url`, preserving the saved path prefix for relative
   coordination URLs. The engine uses only `Silo-Signaling-Ticket` for
   registration, netmap and WebSocket signaling. Authenticate the Direct
   media connection with the advertised SPKI SHA-256 `tls_pin`.
4. **Negotiate.** Use the enrolled device ID on every start and replan.
   Set `media_transport: direct` on `startPlayback` and
   `replanPlayback` only for eligible remote playback with a live enrollment,
   running engine and no active local route. Downloads always stay regular.
   Follow the returned plan even when it differs from the request. A proxy
   or an unconfirmed path can yield `regular`. For paired bandwidth probes,
   request each transport in the query and return its own
   `Silo-Connection-Receipt` as `connection_receipt`.
5. **Open the returned plan.** The [bundle contract](https://github.com/Silo-Server/silo-direct/blob/v0.1.1/contract/v1.md)
   needs the original plan JSON and current media authorization. Use the
   returned loopback URLs for gateway playback without attaching credentials
   or logging URLs. Only saved-base media goes through Direct, including
   manifests, segments, progressive streams, subtitles and fonts. Strip the
   reverse proxy prefix once at the gateway boundary. Keep API requests,
   including header refresh, on the regular stack.
6. **Recover.** On a lost path or Direct media HTTP 421, replan the current
   session with `failure_recovery`, the failed plan ID and explicit
   `media_transport: regular`. Preserve position and track choices. Open the
   replacement only if the failed plan is still current. Retire the old
   route after its reads drain. Avoid lowering the bandwidth estimate or
   blacklisting the recipe for a path failure.

#### Verification for [#40](https://github.com/Astrid-Media-Player/astrid/issues/40)

- At Silo Server `189807ce`, a temporary Go test called
  [readSettings](https://github.com/Silo-Server/silo-server/blob/189807ced97a126e013d518b29c7524f2a819609/internal/directconn/settings.go)
  with an in-memory settings store. An empty store enabled Direct. Explicit
  `false` disabled it and explicit `true` enabled it. Of the three published
  [capability fixtures](https://github.com/Silo-Server/silo-server/tree/189807ced97a126e013d518b29c7524f2a819609/contracts/api/v2/fixtures)
  (`available`, `api_key`, `disabled`), only `available` passed the document
  checks in step 1.
- Five Silo Direct v0.1.1 tests passed. The [plan tests](https://github.com/Silo-Server/silo-direct/blob/v0.1.1/internal/plan/plan_test.go)
  confirmed signed-query rejection and regular pass-through. The
  [conformance tests](https://github.com/Silo-Server/silo-direct/blob/v0.1.1/internal/conformance/conformance_test.go)
  simulated path loss, a late replan and fallback during open. The reference
  client requested regular recovery and reopened the media on path loss.
- Astrid still needs a sandboxed playback test with a compatible bundle.
  Verify blocked UDP, multiple API replicas, path loss during playback and
  seek, renewal and sign-out. Check that regular fallback resumes at the
  correct position with the selected tracks and a single progress stream.

## 3. Native playback engines

### 3.1 Routing

`PlaybackEngineRouter` selects the adapter for Silo’s plan (§7.3).
React sends typed intents and the native player handles media.

### 3.2 What AVPlayer does and does not do

Confident:

- HLS with fMP4 and MPEG-TS segments, `EXT-X-MEDIA` subtitle renditions, and
  `EXT-X-DEFINE` variable substitution on modern macOS.
- MP4/MOV/M4V, including HEVC, HDR10, Dolby Vision where the display supports it.
- Hardware decode through VideoToolbox; AirPlay; PiP; Now Playing; remote
  command centre; `AVPlayerItemVideoOutput` for frame-accurate work.

Not confident, and therefore **must be measured before declaring capability**:

- Matroska (no native demuxer) and MPEG-TS as a *standalone file* (no native
  demuxer outside HLS).
- Some audio codecs in container (DTS, TrueHD depend on the container and OS
  version).
- Opus/Vorbis/VP9 outside HLS.
- ASS/SSA styling and font attachment rendering (AVFoundation renders WebVTT
  cues, not ASS scripts).

Because of the evidence-tier rule in §2.3, an overstatement here does not
degrade gracefully: it makes the planner hand out a direct-play route that
fails, and Astrid then burns a recovery step. **Astrid's declared capability set
must be generated from a measured inventory, not from a wish list.**

### 3.3 `Authorization` on AVPlayer's own requests

`header_authenticated_media_v1` requires `Authorization` on the manifest *and
every derived request*. AVPlayer fetches media itself and has no header hook;
the only mechanism is an `AVAssetResourceLoaderDelegate` on a custom-scheme
asset. The delegate receives every request with the header attached, and the
bytes it answers are correct — but on real H.264/AAC media a custom-scheme
asset does not play:

| Variant (real H.264/AAC file, one server) | Result |
|---|---|
| Control, plain `http://` | **played** |
| Custom scheme, default options | `-11828 Cannot Open` |
| Custom scheme + `AVURLAssetPreferPreciseDurationAndTimingKey` | `-11828 Cannot Open` |
| Custom scheme whose name mimics `https` | `-11828 Cannot Open` |
| Custom scheme serving an HLS manifest | `-1002` |

A synthetic fMP4 HLS ladder passed through the delegate (which is why an early
spike looked successful), but real media fails regardless of how the loader
answers. The Apple client does not use a resource loader for this either.

**Decision.** Astrid does not negotiate `header_authenticated_media_v1` (or
`parallel_range_origin_v1`). The engine opens the plan's signed `st` URLs
directly — the only path proven to play (§2.9). `PlaybackMediaLoader` stays in
the tree, unused: it implements the loader-based mode and its URL scoping stays
correct should a custom demuxer ever need it.

## 4. Architecture

The native subsystem lives in `Astrid/Features/Playback/`.

### 4.1 Responsibilities

| Component | Owns | Must not |
|---|---|---|
| `PlaybackAPIClient` | Requests, decoding, status→typed error mapping, idempotency ids | Know about AVPlayer, SwiftUI, or any view state |
| `PlaybackContractDecoder` | `DecisionResponseV3` / plan / inventory parsing, fixture-tested | Perform I/O |
| `PlaybackCapabilityProbe` | The measured client capability document | Guess a codec |
| `PlaybackEngine` | Load a plan, seek, play/pause, expose time/state/failures, track selection | Talk to the network directly; know APIs |
| `PlaybackCoordinator` | The current attempt, its owner and plan, engine loads and the recovery policy | Render, or own view layout |
| `PlaybackProgressReporter` | Sequence allocation, 10 s cadence, pause transitions, stop flush | Decide when to end a session |
| `PlayerSession` | One viewing: replans, recovery, tracks, reports and letting go of the server session | Pick a route |
| `PlayerModel` | @Observable presentation state, intents (`play`, `pause`, `seek(to:)`, `selectAudio`) | Contain recovery policy or networking |
| `PlaybackStage` | The in-window player surface (hidden/full/mini) and `PlayerSession` | Know about the React frontend |
| `NowPlayingController` / `PIPCoordinator` | macOS integration | Know about Silo |

`PlayerSession` and `PlayerModel` are `@MainActor`, and the coordinator runs on
its caller. Engine facts arrive as `Sendable` values. SwiftUI owns rendering and layout only — it never
holds an `AVPlayer`.

### 4.2 Dependency injection

`PlaybackCoordinator` depends on protocol-typed collaborators
(`PlaybackTransport`, `PlaybackEngine`, `Clock`, `NowPlaying`), so the whole
lifecycle can be driven in tests against a scripted fake engine and the golden
fixtures.

## 5. Lifecycle

```text
idle
 └─ user opens playback (item id + optional file id + start policy)
    ├─ GET /watch/{id}                → resolve file_id, versions, artwork, markers
    ├─ GET /playback/capabilities     → cached per installation_id; features decide negotiation
    ├─ probe connection/bandwidth     → optional; server-side reading preferred
    ├─ POST /playback/start           → 201 decision
    │    ├─ playable   → load plan into engine
    │    ├─ terminal   → present reason; offer retry only if terminal.retryable
    │    └─ 404 not_found → media file unavailable; show notice and offer Retry
    ├─ engine ready                   → seek to player_start, play
    ├─ first frame                    → route event first_frame (with first_frame_ms)
    ├─ every 10 s (playing or paused)  → progress {sequence, position, is_paused}
    │    ├─ applied / replayed / stale_sample → continue
    │    ├─ progress 404 → session gone; new attempt at saved position (if viewer still watching)
    │    ├─ 410 ended / paused_timeout → leave playback
    │    └─ 5xx / network → keep playing, back off, retry
    ├─ user action
    │    ├─ seek in window             → engine seek locally
    │    ├─ seek outside window        → seek_reanchor replan at target
    │    ├─ audio track change         → track_change replan
    │    ├─ subtitle (sidecar/native)  → track_change replan; apply in place when same stream
    │    ├─ quality rung               → quality_change replan
    │    └─ display moved              → output_change replan
    ├─ route failure (before first frame, or a repeated progressive drop)
    │    └─ failure_recovery replan with attempted_plan_keys + attempt_count
    ├─ connection lost after playing    → reconnect cycle (§6), never failure_recovery
    ├─ plan_invalidated command         → ack → failure_recovery → result
    └─ user stops / window closes / end of media
         ├─ final progress sample
         └─ DELETE /playback/{session_id}  with a stable stop_id (retried verbatim)
```

Ownership while requests are on their way:

- **The newest Play wins.** `PlaybackClaim` drops an older title that finishes
  resolving late. The next episode never takes over from a title the viewer
  has just chosen.
- **A start is never aborted.** Its answer is the only thing that names the
  session Silo created. If the player closed or moved on meanwhile, that
  session is stopped and never played.
- **One replan is in flight.** One intent of each operation can wait: recovery
  first, then a seek, then the rest. Audio and subtitle choices travel
  together. An answer or refusal for a replaced plan is ignored.
- **Play and pause are read when a load is ready**, so a pause pressed while
  media loads is kept.
- **`releaseSession` is the only way out**: summary, final sample, local
  progress and one stop. A fresh attempt releases the old session before it
  starts, unless Silo said the session is gone. It then reads the installation
  again and keeps the position, audio and subtitle that were on.

End of media: report the final sample, stop the session, then (outside this
subsystem) let the shell offer Next Up. Autoplay-next performs a **new start**
with a fresh `playback_attempt_id` — never a replan.

The profile’s Next Up lead time controls when the video shrinks beside the
episode details. Seeking back before the window restores the picture. As in
[Silo Web](https://github.com/Silo-Server/silo-server/blob/44462fbe4cdb1f5ce60cf3b9299204d5d4343f6b/web/src/player/components/PlayingNextScreen.tsx),
the autoplay countdown starts only after playback ends, including when the
lead time is zero. Settings → Playback → Accessibility lets the viewer keep
the ten-second default, allow 30 seconds or wait for Play Now. This Mac-local
choice leaves the profile’s Next Up and Still Watching rules in effect.
The queue takes priority. For a direct start
without a queued successor, the next playable episode in the current
or following season can continue automatically. An unrelated in-progress item never can.

### Still watching

Settings → Playback → On this Mac exposes Silo’s client-local `player.passout_threshold`.
The [settings manifest](https://github.com/Silo-Server/silo-server/blob/e95214f838adb262ba8144377322fdf8d5a4e58b/contracts/settings/v1/manifest.json)
defines 0–20 episodes, default 3. Zero disables the check. Astrid stores the
threshold in the Mac’s player preferences and keeps the count in memory.

As in [Silo’s web player](https://github.com/Silo-Server/silo-server/blob/e95214f838adb262ba8144377322fdf8d5a4e58b/web/src/player/stillWatching.ts),
the first three automatic starts are allowed at the default. Before a fourth,
Playing Next waits for Play Now without a countdown. The current episode
finishes and reports its final sample as usual. A viewer start, play, pause or
seek clears the count. The check only applies to an eligible automatic continuation.

## 6. Failure classification and recovery

The single most important policy in the subsystem. It decides whether a fault is
a *route* problem, a *connection* problem, or the *end of the session*.

```text
fault observed
├─ HTTP 410 (progress/replan/media)     → session ended  → leave, notice from status
├─ HTTP 404 (progress/replan)           → session gone   → new attempt at position (if watching)
├─ HTTP 404 (start)                      → media unavailable → notice and Retry (storage may be offline)
├─ network error / 5xx / 408 / 429      → connection     → reconnect cycle, back off 1s→15s, ~2 min
├─ 404 playback_transport_superseded    → stale URL      → wait for the in-flight replan's answer
├─ engine failed before first frame     → route failure  → failure_recovery
├─ progressive stream dropped twice at
│  the same point after reopen          → route failure  → failure_recovery ("progressive_drop_repeated")
├─ seek outside the window              → not a failure  → seek_reanchor
└─ two stalls ≥1 s in 2 min, or one ≥6s → bandwidth      → quality_change with auto + lower estimate
```

Only `startPlayback` reads its `404` as unavailable media; a `404` from progress,
replan or stop is a gone session and restarts at the saved position when the
viewer is still watching.

Notes:

- A reconnect uses a no-op `track_change` (or `seek_reanchor` for a progressive
  remux) at the saved position, which keeps the current route eligible.
- Stall-driven downshift sends `floor(delivered × 7 / 10)` of the delivered
  bitrate as `bandwidth_estimate_kbps` on an Auto `quality_change`. It adds
  `bandwidth_estimate_source: "observed_rebuffer"` and `observed_throughput_kbps`
  only when the client measured the plan's media throughput and it is below the
  delivered bitrate; without that evidence the estimate goes with no source,
  so the server plans under it but records no learned limit. The estimate is
  kept for the attempt and repeated (without a source) on later replans until
  Restore quality, a quality change or a new start. A quality the viewer
  picked is never lowered silently: the prompt offers the next rung by name,
  for this playback only. A plan with `quality_reduction_unavailable` is left
  alone.
- A download has no server to ask for another route. A failure stops the player
  and says what is wrong with the file. Retry reopens it where it stopped.

### 6.1 Buffering quality classification (`PlaybackStallAccounting`)

The contract's client half (`docs/design/2026-10-17-buffering-quality.md`).
What counts as a network stall is a correctness rule: startup latency, a seek,
a renderer wait or an outage reported as rebuffering invents a slow link the
server remembers for the device and connection.

- **Startup grace** (10 s) runs from the plan's first wait or first run,
  whichever comes first; a replacement adopted before any plan of the attempt
  has played keeps the attempt's grace. A stall beginning in the grace counts
  from its end.
- **Counted stall**: a network wait (buffer at or below the playhead) lasting
  ≥ 1 s when playback resumes. A wait that begins with more than 1 s buffered
  ahead is a **renderer wait**; it becomes a stall only when the buffer falls
  to 1 s, counted from that moment (AetherEngine's software route has a 5 s
  ample threshold and stays a renderer wait until it ends). A wait after a
  seek is the seek's until playback runs; a pause, an outage/reconnect, end
  of media and a reload never count.
- **Seek and track changes**: after playback has started, allow 2 s for a
  skip or an in-place audio or subtitle switch to settle. For new waits,
  count only the time beyond that grace. Aether's return to the playing
  phase ends a wait even if its transport state stayed playing throughout.
- **Trigger**: 2 counted stalls ending within 120 s, or one stall reaching
  6 s (while in progress or within the window after it ends). Before any plan
  of the attempt has played, a trigger (and a start wait that first-frame ends)
  also requires measured throughput below the delivered bitrate; once the
  attempt has played, no evidence is needed to lower, and the evidence only
  decides whether the lowering carries `observed_rebuffer`. A stopped clock
  sends no ticks, so `watchStall` judges a wait in progress on its own timer.
- **Holding back**: an open prompt, the re-offer wait, an answered title or a
  replan in flight suppresses a trigger without using it up. An unanswered
  prompt clears the history and may return 120 s after it first appeared. A
  lowering whose plan never arrives is watched again after 60 s.
- **Summary** (`plan_summary`): `played_ms`, `stall_count`, `stall_total_ms`,
  `stall_longest_ms`, `buffering_mode` (the profile's), `buffering_action`
  (`none`/`lowered`/`accepted`/`kept`/`timed_out`/`ignored`), `stall_basis: "playing"`, `delivered_kbps`, and
  `throughput_kbps` measured from the plan's media bytes over receiving time
  (≥ 1 s receiving, 100..1,000,000 kbps) where the engine can measure it
  (AetherEngine `LiveTelemetry.demuxerBytesFetched`; AVFoundation access logs
  are not per-request and are omitted). `headroom_kbps` and `clean_played_ms`
  (a clean window of ≥ 2 minutes, ≥ 8 one-second reads of ≥ 256 KiB, 40 %
  of their rate) are the evidence that clears a first-strike limit. The summary
  is sent once per adopted plan when it stops being the playing plan and before
  a fresh start. A refused replan leaves the plan playing, so its summary
  waits. A connection read or fresh start waits at most 1 s for summaries and
  stops in flight.

### 6.1a Connection-interruption presentation and re-acquisition

The banner belongs to the browsing interface (API-INTEGRATION.md §11n).
It never hides the native player or changes its presentation.

- **A valid stream** keeps its plan and timeline. A missed progress heartbeat
  while playing or paused leaves the engine alone. A missed heartbeat during
  buffering or rebuffering starts the existing reconnect cycle, once the
  playback clock has stopped. A verified
  restoration accelerates a waiting cycle without restarting a valid stream.
- **An outage message** stays over the picture while the monitor reports the
  server down. The player also watches its clock, and starts the reconnect
  cycle two seconds after loaded video runs out. Engine stall events are not
  enough: Aether reports a stall when its reader loses the link, while loaded
  video still plays, and nothing further when that video runs out.
- **A display move** that cannot reach the server keeps the current stream
  unless playback is already waiting for media.
- **A download** keeps playing from disk. Offline progress queues locally
  until the native availability monitor confirms recovery.
- **A stream the outage terminated** runs its ordinary reconnect cycle
  (§6). If the cycle outlasts its ~2 min budget the session ends in
  `failConnectionLost`: the model holds the last confirmed source position,
  the media identity, `wantsToPlay` (the pause state) and the selected
  tracks, and marks the session for re-acquisition. It does not replay the
  invalid stream. When the connection returns the session controller calls
  `PlayerSession.reestablishAfterReconnection()`, which runs a fresh attempt
  at the last confirmed source position through the documented `start`
  path (new `playback_attempt_id`, `start_position_seconds` at the confirmed
  position, the same file/profile/negotiation) and adopts the plan at that
  position. If the new attempt also loses the connection, the player
  offers **Retry** and remains eligible for the next verified restoration.
  Both paths fall back to the saved timeline position after the old plan
  has been cleared.

### 6.2 Connection speed (`connection_speed_v1`)

- `GET /playback/connection` is read on start/replan (device + profile scoped):
  `learned_limit`, `probe`, `playback_sample`, `auto_budget_kbps`,
  `retest_after`. Server history is never reset silently.
- Automatic **quick test** runs only when the server holds no current reading
  that proves the link (target reached or settled, within
  `bandwidth_probe_max_age_seconds`) and any first-strike `retest_after` has
  passed; `bandwidth_probe_automatic: false` turns it off. The test runs before
  the start, never during playback: 500 ms windows from the first byte, window
  0 (ramp) ignored, stop at the first window after 0 reaching
  `bandwidth_probe_target_kbps` (reported as the target with
  `lower_bound: true`) or 3 s after the first byte, settled over the final
  1 s. The report goes to `POST /playback/bandwidth-probe/results` (204; 429
  respects `Retry-After`); the reading is sent on start as
  `bandwidth_estimate_kbps` with `bandwidth_estimate_source: "probe"`.
- `plan.bandwidth_limit` or a buffering adaptation shows a notice;
  **Restore quality** sends a `quality_change` replan with
  `quality_preference: "auto"`, no estimate, and `learned_limit: "clear"`
  (the documented reset; `DELETE /playback/connection/learned-limit` exists
  too).

## 7. Codec, container, subtitle and protocol compatibility strategy

### 7.1 Declared capabilities are measured

`PlaybackCapabilityProbe` produces the capability document from a **measured**
inventory (`DecodeCapabilities.measure()`), validated by the manual matrix
(§9.4). It is the single decoder inventory in the app, mirroring the silo-apple
principle that decoder support is stated once.

Rules:

- `platform_attested` evidence, with `video_decode[]` populated for every codec
  listed. Hardware entries carry no profile bound, because VideoToolbox cannot
  enumerate profiles; the protocol reads an omitted bound as *unconstrained*
  (§3). The H.264 hardware entry states the verified H.264 level 5.2 envelope
  (UHD 4K60, 8-bit, 120 Mbps) its tested bounds fit; the other hardware entries
  remain bounded by their dimensions, frame rate and bit depth.

  **The decode entries are load-bearing, and were missing at first.** At a
  strict tier the planner grants nothing from the flat codec lists: it walks
  `video_decode[]` and requires an entry whose bounds admit the source
  (`videoEligibleV3`). Without one, every plan was adapted with the
  `evidence_insufficient_for_direct` degradation — surfaced to the viewer as
  "video support unconfirmed, the server converts it to be safe" — so every
  title transcoded even when the Mac could have direct-played it.

  VideoToolbox cannot be asked about a stream it has no header for, and the
  capability document is sent before any media arrives, so the entries state a
  **tested envelope** rather than a per-source probe: H.264 UHD 4K60 8-bit at
  level 5.2 (3840×2160 is 32,400 macroblocks and 1,944,000 MB/s, inside the
  level's 36,864 and 2,073,600 ceilings), HEVC UHD 4K60 8- and 10-bit, ProRes
  UHD 4K30, hardware AV1 UHD 4K60 where reported, and a cautious 1080p30 bound
  for any other codec VideoToolbox reports. The Aether software H.264 High 10
  entry states level 4.0, which fits its 1080p30 10 Mbps envelope. A codec
  VideoToolbox does not report gets no entry at all, so nothing is claimed for
  it. Silo Server #6529 plans automatic and manual H.264 encodes inside these
  decoder bounds (width, height, frame rate, bitrate and level), shrinking the
  picture further and rounding odd sources to even dimensions when the limits
  bind.
- Containers are listed only where the bundled playback stack was verified to
  open them — codec-specific routing for `m2ts`, `mts`; AetherEngine's
  FFmpeg demuxer for `mkv`, `matroska`, `webm`, `avi`, `wmv`, `flv`, `ogg`,
  `mp4`, `mov`, `m4v`, `ts`, `mpegts` (§16.4). HLS is its own delivery.
- Video codecs are enumerated at runtime with
  `VTIsHardwareDecodeSupported`, so the inventory is true on any Mac rather than
  a hardware guess. Measured on the development machine: H.264, HEVC and
  Apple ProRes decode; AV1 and VP9 do not.
- Each delivery lists its own codecs. On servers advertising
  `explicit_codec_lists_v1`, Astrid sends that flag in every delivery's
  `features`, making those lists authoritative: an empty video or audio list
  means that route supports no codec of that type instead of inheriting the
  device-wide list. Older servers are not sent the flag and keep the legacy
  fallback.
- Validate the static audio inventory against media samples (§9.4).
- Subtitles support `sidecar_text` and `embedded_bitmap` on all routes.
  Astrid advertises ASS styling and font attachments with preserve fidelity.
  It omits original sidecar SRT and optional HLS subtitle
  renditions so the player can apply the same timing controls on all routes.

**HDR presentation.** Native HDR10 and HLG require AVFoundation HDR playback
eligibility, a hardware HEVC Main 10 decode entry and headroom on the display
the player is on. Eligibility covers every attached display, so an SDR monitor
beside an HDR one needs its own headroom checked. Headroom alone does not
establish either format. The output snapshot is refreshed when the player
changes display or the display changes, and accompanies the device
capabilities.

Silo v3 §3 also allows local presentation on `original_http`. With a measured
output, Aether available, hardware 10-bit HEVC and Matroska or MP4-family
versions, Astrid claims local dynamic range management on `original_http` for
HEVC. On servers advertising `codec_managed_dynamic_range_v1` it sends
`client_managed_dynamic_range_hevc_v1`; older servers receive the generic
`client_managed_dynamic_range_v1` only when every version is a verified HEVC
one. Only a codec with a verified local presenter path earns a claim; decode
entries alone do not, so AV1, VP9 and H.264 are not claimed. Aether uses its
media playlist path for AVFoundation tone mapping of PQ and HLG. On servers advertising
`dv8_base_layer_compatibility_ids_v1`, Astrid also offers the Profile 8 base
layer route for IDs 1 and 4. The returned plan must identify a proven
single-layer HDR10 or HLG base before Astrid strips Dolby Vision metadata.
Unknown ranges and unsupported profiles enter route recovery before display.

**AV1 Dolby Vision Profile 10 is not claimed.** Silo accepts a separate
`client_dv10_base_layer_fallback_v1` claim on `original_http`
([silo-server #4477](https://github.com/Silo-Server/silo-server/pull/4477)).
The HEVC claims above do not cover these files, so Silo will not send Astrid
the original as its base layer. Astrid withholds the claim because AV1 HDR
presentation has not been verified on a Mac that qualifies: an HDR output, with
either hardware AV1 (M3 or later) or a file within the dav1d limits. Before
adding it:

- Verify 10.1 (HDR10) and 10.4 (HLG) on that hardware. Also verify 10.2 (SDR),
  which Silo grants on any output. The Profile 8 compatibility ID list does not
  narrow this claim, so Astrid cannot opt out of 10.2.
- Accept `decision_reason: client_dv10_base_layer` in `LocalHDRPlayback` only
  for a proven, single-layer AV1 Profile 10 source, and load it with Aether's
  base-layer handling. Profile 10.0 has no compatible base layer.
- Report `dv10_base_layer_decoder_unavailable`,
  `dv10_base_layer_output_mismatch` or `dv10_base_layer_metadata_mismatch`
  when the route fails.
- Do not substitute `client_managed_dynamic_range_av1_v1`. Silo would then also
  send Profile 10.0 originals to Macs with hardware AV1.

No server feature check is needed. Older servers ignore the unknown claim.

None of these claims applies to HLS or progressive remuxes. When stereo downmix
is enabled and every candidate routes to Aether, Astrid can accept the original
surround track and apply Aether's two-channel mix on the Mac. This keeps
HEVC eligible for direct play on SDR displays. The session captures this
choice at start. If the engine cannot apply the mix to multichannel audio,
the player requests another route. Server-packaged routes, mixed container
selections and Macs without Aether retain the two-channel delivery limit.

### 7.2 Direct play versus transcoding

Astrid expresses this entirely through the negotiated deliveries, and lets the
server plan:

| Delivery class | Astrid setting | Rationale |
|---|---|---|
| `original_http` | enabled, `supported_on_device` from the container/codec table | Zero server CPU; best quality. The preferred route |
| `progressive` | **disabled** | One forward-only chunked response, which AVPlayer refuses: see below |
| `hls` | enabled; `hls_transport_marker_v1` in delivery features | Omit `hls_variable_substitution_v1` (§19, Literal HLS playlists) and, pending verification, `hls_copy_mpegts_v1` |

**`progressive` is disabled on evidence.** The server streams a progressive
remux as a single chunked response with no range support; AVFoundation answers
that shape with "Operation Stopped" (`-12939`) before the first frame,
whatever the container. Proven with one file served both ways: the same
fragmented MP4 plays over ranged HTTP and over HLS, and fails when served as one
chunked response. Declaring the class supported made the planner prefer it for a
container it could copy, so an MKV whose video and audio were only repackaged
failed to load at all. The class is still described — a class the client omits
is one the planner will not route to, and an absent class says nothing about
why — but with `enabled: false`, so the planner chooses HLS for a remux.

`server_transcode_hls` is not requested directly — it is the planner's answer
when direct play and copy remux cannot serve. The "quality" menu is the plan's
`available_qualities` rendered verbatim. The session's preference decides the
mark: Auto is selected whenever the preference is `auto` (or its alias
`original`), whatever `active_quality` names; a pinned preference selects the
`available_qualities` entry `active_quality` names when the menu contains it.
The Quality row names the selected preset (for example `1080p High`), while a
`Playing at …` line under it shows the dimensions and bitrate of the plan's
`effective_recipe` (for example `1920×804 · 10 Mbps`), so a server encode held
within decoder limits is not misread as the preset's nominal values. Menu rows
show each rung's nominal bitrate in the same notation. A fresh attempt repeats
an omitted `quality_preference` so the profile's saved quality stays in force,
while a viewer choice makes the preference explicit; a choice or Restore made
while a fresh start is in flight is applied as a `quality_change` once its plan
is adopted. The legacy `original` alias counts as Auto in buffering-quality
handling too.

Astrid's *own* preferences (a user "prefer direct play / never transcode" switch)
are expressed as `deliveries.*.enabled = false` and a `quality_preference`, never
by post-processing a plan.

### 7.3 Streaming protocol handling per delivery

| Delivery | Engine path | Seek |
|---|---|---|
| `original_http` (M2TS/MTS) | Aether for AAC/AC-3/E-AC-3, otherwise AVFoundation | `player_position`; range-capable |
| `original_http` (MP4/MOV/TS/MKV/WebM/AVI/WMV/FLV/Ogg) | `AetherPlaybackEngine` | as the contract allows (§16) |
| `server_remux_hls` / `server_transcode_hls` | Aether native remote HLS or AVFoundation for legacy renditions | `player_position` when the window is complete; otherwise `seek_reanchor` |

Any URL from a plan is replayed **byte-for-byte**; Astrid never composes a
media URL, never drops a query parameter, never carries a parameter across
route families, and never uses `progressive` (§7.2).

### 7.4 Subtitle rendering

Astrid requests preserve fidelity. It uses Silo's UTF-8 text conversion
instead of opting into original SRT bytes. Legacy responses with a Unicode
BOM or a detectable code page are decoded locally. The timeline keeps all
active cues and groups them by vertical position. Text sidecars also work on
HLS, where system-rendered renditions would bypass delay control. Fetching
whole tracks can take longer on a cold server cache.

SwiftLibass handles original ASS/SSA, including font attachments, authored
positioning, drawing and animation. The player samples its source clock for
animated frames. The plain dialogue parser remains a fallback for scripts
the renderer cannot open. Embedded DVD and DVB tracks still need Silo burn-in.

For embedded PGS, Astrid fetches the complete SUP through the same authenticated
artifact route as text. `PGSTimeline` indexes display sets off the main actor,
retaining compressed objects and palette snapshots. It limits the document to
128 MiB, 50,000 display sets and 8,294,400 pixels per composition. Only the
current screen is expanded to Core Graphics images. The full and mini players
place them in the aspect-fit picture using the authored plane. The same source
clock, profile sync and per-item delay drive text and PGS. A server `burn_in`
decision suppresses the overlay. No new dependency is required.

The WebVTT renderer is Astrid's own SwiftUI overlay, not `AVPlayerItemLegibleOutput` alone: authored cue settings (`line`,
`align`, position) must be honoured, and the appearance must follow the system
caption preferences. This is a modest, self-contained piece of UI code, and it
keeps subtitle presentation independent of the delivery class.

Subtitle sidecar URL semantics differ from media URLs: they carry `file_id` and
one identity pin, never `seek`, and are fetched with absolute source timestamps.

## 8. Error handling, performance and security

### 8.1 Error handling

- Status + problem `type` drive branching from the transport; `detail` only
  ever goes to the log, never to a user-facing decision.
- Terminals may contain diagnostic text. Astrid uses localised wording
  and offers Retry **only** when `retryable` is true, with a *fresh*
  `playback_attempt_id`.
- New attempts on rejectable conditions: `stream_limit_reached`,
  `transcode_limit_reached`, `session_expired`, `replacement_required` are all
  retryable only with a fresh attempt id; the same id replays the stored terminal.
- Route events are fire-and-forget: never retried on 5xx or 429; retried only
  on connection errors, with the same `event_id`.

### 8.2 Performance

- One `AVPlayer`, reused across replans where the engine can keep playing; the
  superseded URL is dropped only once the replan's answer is in.
- HLS prefer the copy remux path (server CPU only packages) over transcoding.
- Progress cadence 10 s is enough to hold the session inside the 45 s window; do
  not exceed it, and never report a sample when position is unchanged *and* the
  pause state is unchanged **unless** it is needed as a heartbeat — the session
  keeps alive on any applied sample, so a still sample does count; only skip
  reporting while the window is in the background *and* the media is paused and
  the paused window is already covered.
- `playback.state` is sent to the page when something the page shows changes,
  never for the playhead or the buffer level alone. Those move several times a
  second and would keep the page's process awake behind the video.
- Memory: no full-file buffering; the original stream is read with ranges by
  AVPlayer; the subtitle sidecar is the only whole document held.
- The bandwidth probe reads **at most** `min(target × duration, 5 MB)` and
  closes the connection once it has timed enough; the server does not count
  unread bytes.

### 8.3 Security

- Signed media URLs are credentials and are never logged, persisted or shared;
  the plan is held in memory only (§2.9).
- Plain HTTP local servers are acceptable per API-INTEGRATION §11a; HTTPS is
  suggested for remote servers. TLS validation is never disabled.
- Route events carry no media contents and no tokens.

## 8a. Diagnosing playback from the log

Playback uses the `com.astrid.playback` subsystem. The `lifecycle` category
records preparation, delivery, timeline and refusal events. The `api` category
records HTTP status and credential presence. The `engine` and `recovery`
categories record state transitions and replanning. Filter the lifecycle with

```sh
log stream --subsystem com.astrid.playback --level debug
```

Or collect a run after the fact:

```sh
log show --last 5m --subsystem com.astrid.playback --info --debug
```

Playback diagnostics omit signed media URLs, server addresses, session IDs,
header values and raw server failure text.

## 9. Testing strategy

### 9.1 Contract and capability tests

Use the golden fixtures in `AstridTests/Fixtures/Playback/` and their schemas
in `AstridTests/Fixtures/PlaybackSchemas/`. Record revisions in `PROVENANCE.txt`.
Test decoding, request encoding, typed errors, URL scoping and preservation
of signed queries. Verify that capabilities match measured engine support
and withdraw unsupported claims when the engine or output changes.

### 9.2 Coordinator tests

Drive the coordinator with a scripted engine and transport. Cover start,
refusal, resume, replan idempotency, superseded responses, track selection,
progress sequencing, stop and teardown. Check that stale events cannot
mutate the active session.

### 9.3 Recovery and timing

`Clock` is injected, so backoff (1 s → 15 s), the ~2 min reconnect budget, and
the 10 s heartbeat are deterministic.

### Playback control after an API restart

Verified on macOS 27.3 with Silo Server `f515befee314` and a generated
direct-play MP4. A temporary native test harness buffered the full response
before handing it to Aether. Restarting only the API left Redis and Postgres
running. The server log showed a fresh ticket and no new media request or
playback start. The same session kept playing. Administrator pause and resume
each produced a progress POST. Message and stop reached the player.

An upload, a timing edit and a marker edit delivered `subtitle_ready`,
`subtitle_timing_changed` and `markers_updated`. A timing change reloads the
subtitle on show, a new subtitle joins the menu, and new markers replace the
skip controls of that file.

Without Redis, ticket minting repeatedly returned 503 while progress succeeded.
Admin stop returned 404 for the missing session. Stopping through the owner's
DELETE during backoff produced two progress 404s, then a ticket 410. The player
closed without starting another attempt.

### 9.4 Manual media matrix

Use the [local Silo server](TESTING.md#local-silo-server) or another dedicated
test server and record the observed results here.

| Dimension | Values |
|---|---|
| Container | MP4, MOV, MKV, MPEG-TS |
| Video | H.264 8-bit, HEVC 8-bit, HEVC 10-bit HDR10, AV1, Dolby Vision |
| Audio | AAC stereo, E-AC-3 5.1, TrueHD Atmos, FLAC |
| Subtitles | external SRT, embedded mov_text, embedded ASS, embedded PGS, HLS rendition, sidecar-only |
| Network | LAN direct, LAN throttled (Network Link Conditioner), remote HTTPS, connection drop mid-play, server restart mid-play, server-side stop by admin |
| Display | SDR, HDR, display change mid-play (output_change) |
| Playback | resume, start-over, seek before/after window, PiP, fullscreen, AirPlay, Now Playing |

Each row records: negotiated delivery, `decision_reason`, warnings, first-frame
time, any stalls, and the final `terminal` (if any).

## 10. Server constraints

- Resolve the file ID and `source_is_direct` through `GET /watch/{id}`.
- A proxy can return `410` for both expiry and an administrative stop.
  Confirm the reason with a replan or progress post (§2.8).
- Replans and control sockets require session affinity across replicas.
- For direct transport, use the plan’s limits. `GET /playback/connection`
  describes the regular connection.

## 12. In-window player

The player surface and chrome are native: `ContentView`'s `WebRootView`
overlays `InWindowPlayer` above the `WKWebView`. React renders the playback
snapshot it is sent and sends typed playback commands over the bridge
([Architecture](ARCHITECTURE.md#2-the-web-layer)).

`PlaybackStage` owns one live session and its presentation surface.
Starting a different title replaces that session. Full mode fills the
window and hides the sidebar. Going back restores browsing and moves the
picture into a mini player at the bottom right without restarting the stream.
Click the picture to expand it. System Picture in Picture uses the active
engine’s output (§15.4).

## 15. Startup and recovery

### 15.1 Startup and buffering are independent progressions

`AVFoundationEngine.load(_:mediaURL:)` hands the item to `AVPlayer` and returns
immediately. It does **not** poll `item.status` and does not wait for
`.readyToPlay` before `play()` may be called. The item's status, loaded ranges
and transport state are observed with KVO and published as
`PlaybackEngineEvent`s:

| Event | Meaning |
|---|---|
| `.preparing` | Item installed; container parsing, track probing and the first range requests are under way |
| `.ready` | `status == .readyToPlay`: duration and tracks known, decoding can begin |
| `.firstFrame` | A frame has reached the screen |
| `.playing` / `.paused` | `timeControlStatus` says playback is running / paused |
| `.buffering(reason:)` | Waiting for media **before** the first frame (startup wait) |
| `.rebuffering(reason:)` | Waiting for media **after** playback began (a stall) |
| `.stalled` | `AVPlayerItem.playbackStalledNotification` |
| `.bufferLevel(aheadSeconds:isEmpty:)` | Buffered media ahead of the playhead, from `loadedTimeRanges` |
| `.seeking` / `.seeked` | A local seek began / landed |

AVPlayer starts fetching on installation. Once ready it applies a nonzero
resume seek, then aims for two seconds of buffered media or the remaining
duration. After three seconds it delegates preroll to AVPlayer's normal
stall prevention, since some routes publish ranges only after play is
requested. Aether opens at the requested position and gets up to two seconds
to fill its queues before its own preroll takes over.

A frame and forward clock movement confirm startup. After five seconds with
at least two seconds buffered and no confirmed start, Astrid nudges playback
once. At twelve buffered seconds of waiting, or ninety seconds without a
confirmed start, it invokes bounded route recovery. Pausing suspends this check.

`PlayerModel.Stage` distinguishes `.connecting`, `.preparing`, `.buffering`,
`.ready`, `.playing`, `.paused`, `.seeking`, `.rebuffering`, `.reconnecting`,
`.recovering`, `.ended` and `.failed`. The play/pause button follows the viewer's
intent (`wantsToPlay`). The player keeps one loading presentation across
stage changes until a frame and clock movement confirm playback.

### 15.2 Recovery is executed, not just classified

`PlaybackCoordinator` remains the record of the attempt (plan, phase, loop
guard). `PlayerSession` performs the policy's decisions:

- **Engine fault** → `handleEngineFault`: `.recoverRoute` excludes the plan and
  sends `failure_recovery` with `failure.classification` and the loop guard;
  `.reconnect` starts the reconnect cycle; `.gaveUp` fails with a retry.
- **Reconnect cycle** (`PlayerSession+Recovery.swift`): 1 s doubling to 15 s,
  ~2 min budget, one no-op `track_change` (or `seek_reanchor` for a progressive
  remux) at the saved position per attempt. A `410` leaves, a `404` starts a new
  attempt at the saved position, a network/5xx answer retries. A plan the cycle
  adopted keeps the attempt's failed keys and recovery count.
- **Replan failures** → `handleReplanFailure`: the same policy decides between
  reconnect (no route exclusion), new attempt, recovery, reanchor or leaving.
- **Progress outcomes** → `handleProgressFailure`: `410` leaves with the pause
  timeout / administrator notice, `404` starts a new attempt, a lost heartbeat
  while media is flowing only retries on the next beat.
- **Terminals** → `handleTerminal`: retryable `session_expired` /
  `replacement_required` start a fresh attempt; a subtitle-caused refusal is
  retried once with subtitles off; other persistent failures show a localised
  message and the retry action only when `retryable`.
- **Replans are serialised** (`requestReplan`/`drainReplans`): one in flight at
  a time, the newest intent queued, so the server never sees a `failed_plan_id`
  that is not the session's current plan. A replan answer that names the same
  transport (`PlaybackPlan.keepsTransport`) is applied in place — no reload.
- **Starts** retry a transport failure with the identical body and attempt id
  (`PlaybackTransportError.isTransientForStart`). A retryable
  `transcode_start_failed` decision ends that attempt. Astrid tries fresh
  IDs after 2, 5, 10 and 20 seconds, preserving the original resume choice.

### 15.3 Route facts, capabilities and diagnostics

`PlaybackPlan.playbackMode` reads the delivery class as direct, remux,
transcode or unknown; the decoder also reads `effective_play_method`-style
fields and `adaptation_reasons` when a server sends them, and `PlaybackLog`
logs delivery, method, output protocol/container, source and output resolution,
codecs, timeline numbers and degradations. `first_frame` (with `first_frame_ms`)
and `plan_summary` route events are sent only when the server advertises
`playback_route_diagnostics` / `playback_plan_summary_v1`. `first_frame_ms`
runs from the viewer's press and goes only with the start it asked for. An
automatic start, a recovery or a later plan leaves it out.

Capabilities: `PlaybackOutputProbe` claims HDR10/HLG only from
`AVPlayer.eligibleForHDRPlayback` ∩ the display's EDR headroom ∩ 10-bit HEVC
decode, and sends
`output.display` only with a real panel measurement. `DecodeCapabilities`
includes UHD 4K60 H.264 (level 5.2) and HEVC bounds (10-bit HEVC), ProRes 4K30
and hardware AV1 4K60 where VideoToolbox reports it, and the DTS/TrueHD/PCM
audio codecs. `original_http` claims `client_selected_audio_track_v1`.
Aether-only software decode entries, DTS, TrueHD and Vorbis are withheld when
a candidate version uses AVFoundation. HLS declares hardware H.264 and HEVC
with AAC, AC-3, E-AC-3 and MP3.
On supporting servers HLS limits these to 8, 6, 8 and 2 channels respectively.
The explicit stereo setting still takes precedence. Audio evidence remains
platform-attested. Astrid makes no bitstream passthrough claim.

### 15.4 Subtitles, audio, PiP and display sleep

- **Sidecar / converted subtitles** are fetched with the account credential
  through `PlaybackTransport.fetchSubtitle(artifactURL:)` (URL scoped to
  `/api/v2/stream/{session}/subtitles/...` on the server origin), parsed by
  `SubtitleDocument` into `SubtitleCue`s and drawn by `SubtitleOverlay` using source
  time. A replan naming the same artifact does not re-download it.
  The overlay uses the effective subtitle sync offset, appearance and brightness
  read at playback startup without having to open Settings
  (§11k of API-INTEGRATION.md). Brightness follows the effective recipe's
  dynamic range, falling back to the source range and then SDR. It scales
  subtitle colours independently of text and background opacity.
- The control socket invalidates the cached overlay on a matching
  `subtitle_timing_changed` event, including corrections behind the same URL.
- **HLS-rendition** subtitles and **native embedded** text are selected in
  AVPlayer's legible group and use system styling. Burned-in captions are part
  of the picture. Subtitles off is always explicit.
- A direct audio pick sends the file-scoped ordinal to Silo. The accepted
  plan selects the engine track without reopening the same original file.
  Packaged streams keep the transport identity check and enumerate audio
  from the effective version, even when it differs from the requested one.
- **Picture in Picture**: `PictureInPictureController` wraps
  `AVPictureInPictureController(playerLayer:)`; `PlayerControls` offers the
  toggle when possible.
- **Display sleep** is prevented via `ProcessInfo.beginActivity` while playing
  and released on pause, end, failure and stop.
- **Display changes** (`NSWindow.didChangeScreenNotification`) re-measure the
  output and send an `output_change` replan; the player layer's scale follows the
  new screen. The replan is sent only when the server advertises
  `output_change_v1` and only when the measured output differs from the one
  the session last negotiated, so a burst of notifications (entering or leaving
  full screen re-homes the window within the same display) never repeats it. A
  refused `output_change` replan (a validation refusal, for instance) is
  ignored — the playing plan stays — except for a session the server ended
  (`410`), which still leaves; the display refresh never ends playback with
  "Playback was stopped on the server." See `DisplayChangeReplanTests`.
- **Full-screen playback bug and its fixes** (found against a live Silo
  server):
  - The start now probes the display the player will be on
    (`PlaybackStarter.prepare` measures `NSScreen.main`), so the output the
    start negotiates equals what a screen-change notification re-measures on
    the same display; entering full screen is then not an output change and
    sends nothing. Before, the start probed with `screen: nil`, sent no
    output, and the first full-screen notification always looked like an
    output change.
  - `HDRDetails.encoded()` sends every required `HDRCapabilitiesV3` member
    (`hdr10_plus`, `dolby_vision_profiles`) in `hdr_details`, `output` and
    `display.hdr_types`. Omitting them made any replan carrying a measured
    output fail the server's validation with `422 validation_failed`, which
    the recovery policy mapped to "leave" ("Playback was stopped on the
    server.", a paused final sample and a `DELETE`).
  - A re-signed stream URL is not a new transport: `PlaybackPlan.keepsTransport`
    compares media addresses by path (and an HLS URL's `silo_transport`
    marker), as the web client's `keepsOriginalStream` does. The server signs a
    fresh `st` credential into every answered plan, so the previous whole-URL
    comparison reloaded the player on every replan (a subtitle switch, a
    display refresh, an `output_change`).
  - `PlayerSession.stopID` is minted lowercase: the server's `stop_id` must be
    a canonical UUID, and Swift's uppercase `uuidString` was refused with
    `422`, leaving every stopped session to expire server-side instead of
    finalizing.
  - `WebVTTParser` accepts SubRip's comma timestamp (`subrip_sidecar_v1` gives
    the overlay the original `.srt` bytes).
  - `PlaybackFullScreenIntegrationTests` (enabled with
    `ASTRID_TEST_SILO_BASE_URL`, skipped otherwise) drives the real
    `PlaybackStarter`, `PlaybackAPIClient` and `PlayerSession` against a live
    Silo server and asserts, around a display change, the server's live
    session row (`/api/v2/admin/sessions`: present, not paused, position
    advancing, carrying the subtitle, no finalized history entry until the
    viewer's own stop), the overlay's rendered cue for the engine's position,
    and playback continuity (one engine load, no pause, no leave).
- **Waiting surface**: `getWatchState` already publishes the title's
  `backdrop_url` / `poster_url` (`WatchState.playerBackdropURL`, with
  root-relative signed routes resolved against the server). `PlaybackRequest`
  carries it to the player; through preparation and startup the full player shows
  it full-bleed, dimmed and softened, behind one status card (`PlayerLoadingBackdrop`,
  `PlayerStatusCard`). After 250 ms the card shows the media title, episode
  context when available, and Astrid’s 28 pt `LoadingSpinner`. Changes in engine
  stage leave the title and spinner in place. Artwork that misses the initial
  delay leaves the warm background in place. Streamed episode transitions
  begin fetching the next backdrop during negotiation.
  Once the clock advances with a frame ready, the backdrop and card fade out
  together over 200 ms, or 120 ms under Reduce Motion, which also skips the
  rotation. Replacing
  a plan resets readiness for the engine but keeps the player surface visible
  for the rest of this title. The engine may clear its frame on a route change.

## 16. Direct play with AetherEngine

### 16.1 What the server actually decides on

From `silo-server` `internal/playback/candidate_video_v3.go` (`videoCandidates`)
and `adaptation_reasons_v3.go` (`originalBlockersV3`): the original-file
(Direct Play) candidate exists only when

```go
containsFoldV3(request.Capabilities.Containers, source.Container)
    && deliveryAvailableV3(request, DeliveryClassOriginalHTTPV3)
```

and the finished plan is then checked by `deliverySupportsPlanV3`, which also
requires the container to be in `client_playback_context.deliveries.original_http.containers`
(non-empty lists are authoritative). The scanner stores `source.container` as
the tokens `mkv`, `mp4`, `avi`, `ts`, `m2ts`, `flv`, `ogg`, `wmv`. When the
top-level list lacks `mkv`, `originalBlockersV3` adds the reason
`container_unsupported` and only the copy-remux candidates remain — exactly the
decision observed. Nothing else about the file (video evidence, audio, HDR)
blocked Direct Play: the H.264 and E-AC-3 streams are copyable.

### 16.2 What AVFoundation can and cannot open (measured)

Measured on macOS 27.2 (arm64) with real files served from disk and over ranged
HTTP (`AVURLAsset`, `AVPlayerItem`, `AVPlayerItemVideoOutput`):

| Container | AVFoundation | AetherEngine |
| --- | --- | --- |
| MP4, MOV, M4V | plays (H.264 + E-AC-3 5.1 rendered) | plays |
| MPEG-TS `.ts`, `.m2ts` | plays (H.264 + E-AC-3 5.1 rendered) | plays |
| MKV / Matroska (H.264 + E-AC-3 5.1; real 955 MB file) | `-11828 Cannot Open` (format `-12847`) | plays, loopback route, audio `streamCopy` |
| WebM | `-11828 Cannot Open` | plays, software route |
| AVI, FLV, WMV | `-11828` / `-11829 Cannot Open` | plays, software route |

`AVURLAsset.audiovisualContentTypes` contains no Matroska content type and
`isPlayableExtendedMIMEType("video/x-matroska")` is false, so there is no native
macOS demuxer to enable. The codecs themselves are fine: the same H.264 +
E-AC-3 5.1 streams decoded and rendered from MP4 and TS. The limitation is the
container demuxer only.

### 16.3 Why AetherEngine

The official Silo Apple client plays its original-file route through
AetherEngine (`ApplePlaybackV3Capabilities` / `AppleDecodeCapabilities`), which
demuxes with FFmpeg and decodes with VideoToolbox, presenting through AVPlayer
on its loopback route and an `AVSampleBufferDisplayLayer` on its software route.
Astrid now bundles the same engine (pinned to revision
`f2fa0c5f21e86a3834ff59460e339274e70177c4`, matching Silo Apple's pin and
including the [refused local address](#refused-local-addresses) fix and direct
Live TV decoding improvements, LGPL
3.0 with the Apple DRM exception, dynamic FFmpeg frameworks from FFmpegBuild).

**Routing.** `PlaybackEngineRouter` fronts two engines:

- `AetherPlaybackEngine` plays supported originals including MP4/M4V/MOV
  and TS. AAC stereo shaping and hardware playback were exercised on generated
  MP4, MOV and TS files, including a separate HEVC HDR MP4 with 7.1 AAC.
  Initial language preference comes from the selected version. After load,
  reconcile the exact audio ordinal against Aether’s absolute stream IDs.
- Silo HLS uses Aether's native remote route with the issued URL, headers
  and player start time. The coordinator owns source offsets and reanchors.
  Original-file shaping, prewarming and local tone mapping stay off this route.
  HLS plans with subtitle renditions use the standalone AVFoundation adapter
  for media selection. Changes to that requirement invalidate transport reuse.
- M2TS/MTS with AAC, AC-3 or E-AC-3 use Aether. The pinned demuxer
  recognised standard AAC (PMT 0x0f) but missed private data AAC (0x06).
  Missing audio on this route triggers failure recovery before autoplay.
  Other M2TS combinations retain AVFoundation pending compatibility tests.

A replan that moves between the engines (e.g. original → HLS with selectable
subtitle renditions, or the reverse) unloads one and loads the other. The presentation
layer swaps `AVPlayerLayer` for `AetherPlayerSurface` on `onSurfaceChange`.
Picture in Picture on the Aether path is rebuilt per route from
`nativePlayerLayer` (loopback) or `softwarePiPSource` (software), mirroring
`pictureInPictureActive` back into the engine.
On servers with `embedded_subtitles_v1`, Aether selects supported Matroska
text and bitmap or MP4-family mov_text tracks by absolute FFmpeg stream ID.
Astrid renders cues against source PTS with the saved delay. A confirmed
identity failure requests `subtitle_embedded_failed` recovery (§8). Available
native WebVTT renditions follow system PiP. ASS styling, attachments and
server sidecars continue through the existing overlay.

If AetherEngine fails to open a file, request a `failure_recovery` replan
that excludes the failed plan’s key. Silo decides whether another route is available.

### 16.4 Capability reporting

`DecodeCapabilities` (`PLAYBACK.md §7.1`) now declares:

- **Containers**: the top-level `client_capabilities.containers` and
  `deliveries.original_http.containers` carry the same verified list (§7.1).
- **Video decode entries**: VideoToolbox hardware entries for the codecs the
  Mac reports (H.264 8-bit 4K60, HEVC 8/10-bit 4K60, ProRes, hardware AV1)
  plus bounded AetherEngine software entries extending the official Apple
  client's attestation (`h264` high 10, `av1` / dav1d main 8/10-bit, `vp9`
  profile 0, `mpeg2video` main, `vc1` advanced), each with `hardware: false`
  and a decoder name. `codecs_video_hardware` remains VideoToolbox's answer;
  `codecs_video` is the union. For MPEG-4 Part 2, Astrid also advertises
  libavcodec Simple Profile and Advanced Simple Profile up to 720×576,
  30 fps, 8-bit and 4 Mbps. Both were tested with Xvid-tagged AVI and
  stereo MP3. Software entries require an available Aether engine and
  every candidate version to use it.
- **`software_video_decode_v1`** is now negotiated when the server advertises
  it (it was previously withheld because the stack had no software decoders).
- **Audio** vocabulary adds `vorbis` alongside AAC/AC-3/E-AC-3/ALAC/MP3/Opus/
  FLAC/DTS/TrueHD/PCM, matching the decoders behind both engines.

### 16.5 Verification

- AetherEngine played generated H.264 + E-AC-3 5.1 MKV, WebM, AVI, FLV, WMV,
  TS, M2TS, MP4, MOV and the real 955 MB reference MKV, from file and over
  ranged HTTP, reporting a first frame and advancing the clock.
- AVFoundation was confirmed to play MP4/MOV/TS/M2TS and to refuse MKV/WebM/AVI/
  FLV/WMV.
- The server planner's `containsFoldV3(request.Capabilities.Containers,
  source.Container)` gate was read from source; with `mkv` in both the
  capability list and the `original_http` delivery list, the direct candidate
  is eligible and `container_unsupported` is no longer emitted.
- Unit tests (`PlaybackCapabilityProbeTests`, `PlaybackEngineRouterTests`)
  lock the verified list, the software entries, feature negotiation and the
  container/delivery routing rule.

### 16.6 Findings from the first live playback of the MKV

The first run against a real Silo server confirmed the planning side and
surfaced two runtime defects, both fixed:

- **Genuine Direct Play.** `POST /api/v2/playback/start` returned
  `outcome: playable`, `delivery: original_http`,
  `decision_reason: validated_original_playback`,
  `stream.protocol: http_progressive`, `stream.container: mkv` (H.264 1920x960
  + E-AC-3 5.1 copied, `route: direct`). No refinement to a remux or transcode
  was needed. AetherEngine demuxed the MKV, copied the E-AC-3 stream
  (including Atmos JOC), and dispatched H.264 to the native loopback route.
- **Sandbox bind failure.** AetherEngine's loopback HLS server could not bind a
  localhost listener inside the sandbox (`HLSLocalServer: bind() failed
  (errno=1)`), because only outgoing connections were entitled. The app target
  now also sets `ENABLE_INCOMING_NETWORK_CONNECTIONS = YES`
  (`com.apple.security.network.server`) — the entitlement the engine's loopback
  server needs. Direct/loopback playback cannot work without it.
- **Replan request shape.** Silo decodes a replan body into non-pointer,
  non-`omitempty` Go fields, so `quality_preference`, `position_seconds`,
  `metered` and `selected_tracks` must be present on **every** replan, even
  when no preference or track change is meant. Astrid previously omitted them
  when nil and the server answered `422 validation_failed` ("expected required
  property … to be present"), which made every recovery replan fail. The
  encoder now always sends them (`"auto"`, the position, `false`, and the
  plan's current track identities — or `{}` when there are none); an
  audio-only `track_change` still names the showing subtitle so the server
  does not read the omission as "subtitles off".

## 17. Player controls and behaviour

### 17.1 Auto-hiding controls (`PlayerControlsVisibility`)

- Pointer movement over the player reveals the header and controls (with
  dedupe so a title-bar shift does not count as a move); during playback the
  controls fade out over 120 ms after 500 ms of inactivity over the picture
  by default. Extended allows eight seconds. They stay for as long as the
  pointer is over a control. Always Visible disables automatic hiding.
  A dark gradient behind the bottom bar and
  the 12% picture tint fade with them. The video keeps playing.
- The controls stay while paused, ended or failed, while a player dialog or its menus are open,
  and during a scrub or volume drag. Clicking a control or the video calls
  `reveal()` so the quiet period restarts. The pointer hides with the controls
  (`NSCursor.setHiddenUntilMouseMoves(true)`).
- The controls never hide while VoiceOver or Switch Control is on, because
  neither moves the pointer to bring them back. The seek and volume tracks
  answer VoiceOver's increment and decrement with the skip intervals and 10%
  volume steps.
- Tab reveals the controls for at least five seconds. They stay visible
  while a header button, transport control or notice action has keyboard focus.
  The mini player uses the same timing preference and keeps controls visible
  for Keyboard Navigation, VoiceOver and Switch Control. At the end of an episode it
  offers Play Now and Dismiss without taking Return away from browsing.
- Player dialogs take keyboard focus when they open. The arrow keys move
  through their rows, Return or Space chooses and Escape closes. The Playback
  menu opens them with ⇧⌘S and ⇧⌘P.
- Return takes the offered skip button, and plays the next item from Playing
  Next.
- Press `F` or use the full-screen button to toggle full screen.

The full player's timeline shows elapsed time on the left and remaining time
on the right, with **Finishes at** directly below the remaining time when
the runtime is known and time remains. The estimate is
local wall time plus remaining source seconds divided by playback speed.
It follows the drag preview and keeps advancing while paused. Only this
wall clock uses Silo's profile `ui.time_format` (API-INTEGRATION.md §11k).
The seek and volume tracks show a pointing hand when interactive. Play,
pause and stop use filled Phosphor glyphs.

### 17.7 Primary transport controls

The full player's primary controls are one horizontally centred group, in the
order **Previous episode · Skip Back · Play/Pause · Skip Forward · Next
episode · Stop**.
The now-playing block stays at the left and retry, volume, episodes, subtitles
and settings at the right; the row wraps to a second line when the window is too
narrow, keeping the transport centred.

- **Previous / Next** navigate between episodes of the current season only.
  They read the authoritative ordering from `listSeasonEpisodes` (episode
  number ascending, skipping rows without a readable file, matching folded
  multi-episode rows by their episode range). Previous disables on the first
  episode of the season, Next on the last, and both disable for standalone
  media or when the current item has no series/season identity. Episode
  transitions start a fresh playback attempt for the target episode through
  `PlaybackStarter`, ending the current session through the normal final
  progress sample and `DELETE`, updating player metadata, artwork and system
  Now Playing, and allowing only one transition at a time.
- **Skip Back / Skip Forward** (`PlayerSkipButton`) and the left and right
  arrow keys seek by the profile's effective `player.video_skip_back_seconds`
  and `player.video_skip_forward_seconds` from `getSettingsEffective`. The
  contract defaults, 10 and 30 seconds, apply when the server sends no usable
  value. The glyph, tooltip and accessibility label show the configured
  interval, and seeks clamp to the media. An unknown runtime does not prevent a
  skip. Both disable until there is a plan, and on a live channel without a
  rewind window; Skip Forward also disables at the live edge. TV channels use
  the same intervals.
- **Episodes** (`EpisodeSwitcherModel`, `EpisodeSwitcherPanel`) appears beside
  the volume control when an episode plays. Its panel lists the series' seasons
  (`listSeriesSeasons`) and episodes (`listSeasonEpisodes`) over the picture,
  opened on the one playing. Playback goes on while the viewer browses. A
  choice uses the same transition as Previous and Next, so the episode resumes
  from its saved position and only one session runs. The queue then follows
  the chosen episode, including in another season.
  Nothing is read until the panel opens. Each season is kept for the rest of
  the playback and refreshed on the next opening. Without the server, the
  panel lists downloads, or keeps the list it has and marks what is not
  downloaded. An episode without a readable file cannot be chosen.
  Up and Down move between episodes, Left and Right change season, Return
  plays, and Escape or a click on the picture closes the panel. Other keys,
  such as Space, still reach the player.
- **Interval changes** apply to an open player at once
  (`PlaybackStage+SkipIntervals`). One made in Astrid comes from its write. One
  made on another client arrives as `user_settings.changed`, which names the
  key only, so Astrid reads the effective settings again. It also does so after
  an events reconnect and when a channel is opened. A failed read keeps the
  last known values.
- **Play/Pause** follows the viewer's intent (`wantsToPlay`) as before.
- **Stop** ends the session through the normal stop lifecycle and returns to
  browsing; playback is never left running in the background.
- **Playback menu** (`AppMenus`) offers the same actions from the menu bar, and
  works while the mini player is up. Its ⌘-arrow shortcuts apply only to the
  full player with no dialog open, because they also move the caret in a text
  field.
- **Media keys, headphones and Now Playing** (`PlayerMediaCommands`) get play,
  pause, seek and speed for every title. An episode with a neighbour in its
  season adds previous and next. Anything else adds the skip intervals, as Now
  Playing has room for one pair.

The old Share/Cast route picker was removed from the player chrome; the shared
AirPlay eligibility rule remains for native playback integration.

Settings shows the current quality, audio track and speed in expandable
rows, with one inline choice list open at a time. The Quality row's value is
the selected preset (`Auto` or the rung's display name), the `Playing at …`
line names the actual width × height and bitrate from `effective_recipe`, and
the expanded rows show each rung's nominal bitrate. This keeps the selected
preset distinct from an encode the server fitted to decoder limits or an odd
source's even output. Auto stays marked when the preference is `auto`, even if
`active_quality` names the delivered rung.
Subtitles keeps track details and disabled reasons in a scrollable list,
with delay controls and Browse Subtitles outside it. Escape or a backdrop
click closes the compact dialogs.

### 17.2 Volume and mute (`PlayerVolumeStore`, `PlayerVolumeControl`)

- A Phosphor speaker button (`SpeakerX` when muted or silent) and a horizontal
  slider. `M` mutes, `↑`/`↓` step by 10 %; a nonzero volume unmutes.
- Settings → Audio → On this Mac shares the player's 0–100% slider. It shows zero while
  muted and writes to the same local store when no session is open.
- The level is the player's own gain under the system volume: it is applied
  immediately to whichever engine is active — `AetherEngine.volume` (0…1,
  remembered by the engine as `desiredVolume`) or `AVPlayer.volume`/`isMuted`
  — and re-applied when the route changes.
- Volume and mute are saved in `UserDefaults` (`player.volume`,
  `player.muted`), default 1.0/unmuted on first launch, and restored in
  `PlayerSession.begin` before the first plan starts.

### 17.3 Buffering has no toast

After playback starts, buffering and slow seeks share the same 28 pt spinner
over the picture. It appears after 500 ms without a card or status text.
The episode picker handles its own selection while open. Confirmed outages
and terminal failures suppress loading indicators and use the existing notices.
These presentation delays do not affect stall accounting or recovery budgets.

### 17.4 Bandwidth decisions

Root causes found in Astrid's measurement, with the official client's rules
adopted:

- **Quick probe timing** (`BandwidthProbeMeter`, `BandwidthProbeClient`): the
  probe is now timed inside URLSession's delegate queue with a monotonic clock
  (the official `BandwidthProbeMeter` arithmetic), not after a hop to the main
  actor; the earlier main-thread timing distorted windows and could store a
  low settled reading, which the server then applied to every Auto start that
  omitted an estimate (80 % of it, e.g. 6.75 Mbps → 5.4 Mbps → an unnecessary
  1080p H.264 transcode with reason `quality_bandwidth_limit`).
- **Connection readings**: a settled reading proves the link (as the official
  client and contract say; it is not filtered by reaching `target`);
  `PlaybackConnectionProbe.resolve` sends the fresh probe result, or else the
  highest current reading (probe or playback sample within their lifetime),
  as the start estimate, as the official client does.
- **Plan throughput** (`UpstreamReadMeter`, `InterfaceReceiveCounter`): the
  Aether path now uses the official client's `UpstreamReadMeter` rules (each
  tick charged at least the previous interval; gaps over 3 s excluded; ticks
  another reader may have shared excluded; clean window reset with the
  accounting) and the device's receive count as `linkThroughputKbps`.
- **Slow-link evidence**: `PlaybackStallAccounting.reviewTrigger` requires the
  link rate (when known) to be below the delivered bitrate before an
  `observed_rebuffer` lowering carries `observed_throughput_kbps` and records
  a learned limit; a reader paced at the media bitrate with a fast link lowers
  Auto without recording a limit.

### 17.5 Seeking

- `AVFoundationEngine.performSeek` seeks with tolerant bounds (landing on the
  nearest keyframe/segment rather than decoding from the previous GOP to an
  exact frame), reports the actual landed time, clamps inside `[0, duration −
  0.05]`, and resumes playback if the viewer wanted it and the player stopped.
- `AetherPlaybackEngine` consumes `seekEvents` (`.began` → `.seeking`,
  `.landed` → `.position` + `.seeked`, `.superseded`/stale late `.landed`
  ignored, `.stalled`/`.rejected` handled) instead of emitting a landing for
  the awaited call unconditionally.
- `PlayerSession` changes the scrubber and timestamp to the requested target
  at once for both local seeks and `seek_reanchor`, filters pre-seek ticks by
  the official midpoint rule (`origin`/`target`, 5 s timeout, cleared by a
  landed event, a passed tick, a new plan or playback resuming), and no longer
  gates ticks or the play button on a seek that never emitted `.seeked`.
  `.seeking` is no longer a `showsActivity` wait, so the play/pause button
  stays usable during a seek. A newer seek supersedes an older one in the
  engine and the replan queue; paused seeks stay paused, playing seeks resume.
- Skip buttons and arrow keys pass the engine a tolerance of a quarter of the
  distance, up to two seconds, so a skip in a long GOP needs less decoding.
  The landing event reports the real position. Scrubbing, remote seeks and
  skips to the start or end stay exact. Aether's software route ignores the
  tolerance. Two loopback runs on a ten-second GOP cut the median seek from
  135 and 143 ms to 102 and 99 ms.

### 17.6 Resume prompt

When Play is pressed on a title, the shell reads `getWatchState` first. If the
server's `user_data` holds a meaningful saved position — past the 30-second
start grace and not within 5 seconds of the known end (`PlaybackResumePoint`,
the official Apple client's rule) — an alert asks **"Continue Watching?"**
("You stopped at 1:02:03.") with **"Resume from 1:02:03"**,
**"Start from Beginning"**, and **"Cancel"**. Resume sends the saved position
as `start_position`; Start from Beginning sends `0` (the contract's "start
over"); Cancel starts nothing. A title with no meaningful saved point omits
`start_position`, leaving the server's own saved resume point in force. The
[Split titles](#split-movies-and-episodes) also omit it on Resume. The
watch state read for the prompt is reused for the start request
(`PlaybackStarter.prepare(..., watch:startPosition:)`).

### Versions, marks, chapters and shuffle

- **Version.** Play opens the edition last watched, else the first in
  `playback_variants`. Within it, the first file at or under the preferred
  quality wins, else the closest above it (`VersionSelection.swift`). Silo's
  order is never re-ranked. The title page's Version menu picks one file. That
  start sends `allow_alternate_versions: false` when the server advertises
  `fixed_media_file_v1`.
- **Intros and recaps** follow `playback.intro_skip_mode` and
  `playback.auto_skip_recap` (`MarkerSkipping.swift`). A stretch is skipped
  without asking once, with an undo. Credits are offered only when something
  follows them; otherwise Playing Next covers them. Split titles have no skip
  buttons, because a mark's times belong to one part.
- **Chapters** are listed in the player's settings menu.
- **Shuffle.** Silo picks each item. The player holds the current pick and the
  next, and `advanceShuffle` is called when an item ends or Play Now is pressed.
- **Uncertain starts** are replayed with the same attempt ID for up to a minute,
  waiting 0.5 to 5 seconds, or as long as the server's `Retry-After` asks.

## 18. Series, season and episode playback (`PlaybackResolver`)

Play behaviour follows the official Silo Apple client's rules
(`Screens/Detail/DetailPlayLabel.swift`, `DetailResumeState.swift`,
`Models.swift` `preferredResumeEpisode()`/`preferredResumeSeason()`/
`sortedForDisplay()`, `PlayerViewModel.resolveNextUpEpisode`), keeping Astrid's
own UI. One shared, presentation-independent resolver
(`Features/Playback/Domain/PlaybackResolver.swift`) is the only place that
decides what Play does; the series page, each season card and every episode
thumbnail call it and never keep their own selection logic.

### 18.1 Inputs and rule

The resolver takes the selected item (film, series, season or episode), the
episodes with their own state, the season rollups, the series-level watched
flag and the viewer's intent. For each episode it uses the server's
`user_data`:

- `played` records a previous completion. Silo clears the position on
  completion and can save a new position during a rewatch while keeping
  `played` true. With a watched series or season rollup, only played episodes
  qualify for resume. This excludes stale first-viewing progress.
- `position_seconds`/`duration_seconds` — a saved resume point only when past
  the 30-second start grace and not within 5 seconds of the end
  (`PlaybackResumePoint`); `is_in_progress` is not trusted on its own.
- `progress_updated_at`/`updated_at`, read from the documented
  `GET /api/v2/progress?status=in_progress` (`listProgress`), ranks several
  incomplete episodes; without timestamps canonical order decides.
- `is_specials` (and season number 0) — the Specials bucket.
- `episode_number_end` — a multi-episode row spans its later episodes and a
  separate row for a folded episode is merged into it.

Canonical order is Specials first, then numbered seasons ascending, then
episode number, then id (the official `sortedForDisplay`/episode sort).

| State | Target | Start | Label |
|---|---|---|---|
| Watched series or season without an active rewatch, or explicit Start Over | first regular episode (episode 1) | `0` | `Play from episode 1` |
| No playback history | first regular episode | `0` | `Play from episode 1` |
| A first viewing or rewatch has a resume point | the most recently active incomplete episode (season Play: within that season only) | saved resume position | `Resume` |
| Previous episode(s) completed, an unwatched episode remains | first unwatched episode in canonical order | `0` | `Continue S1 E4` (or `Play from episode 1` when nothing was completed yet) |
| Explicitly chosen episode (thumbnail, episode page) | that episode, never redirected | saved position if available, else `0` | episode's own `Resume S1 E2` / `Play S1 E2` |

The resume dialog shows the title and saved position (`m:ss` or `h:mm:ss`)
above **Start over** and **Resume**. Only the displayed timestamp drops
fractional seconds. Fresh watch progress takes precedence over the episode
list, including when a completion has cleared the position. Start Over and
automatic advancement send `0`. Resume uses the saved position, leaving
placement of a split title to Silo as described in §17.

### 18.2 Queue and automatic continuation

Watch history determines the starting point. Once playback begins, the queue
follows episode order across seasons, including previously watched episodes.
An episode needs at least one accessible file that Silo has not marked
unreadable. Playback stops after the final episode without wrapping.
Finishing a regular episode never continues into
Specials; the last Special continues into S1E1. A queue is part of the start
request (`PlaybackRequest.queue`); an explicit play replaces it, so an explicit
selection is never overridden by an older continuation.

### 18.3 Surfaces and refresh

- **Series page** — the primary Play button draws `PlaybackResolution.label`
  (`Play from episode 1`, `Resume`, `Continue S1 E4`, …) from the page model's
  series-wide episode and rollup state. For a resume target, the current
  episode card puts the primary action beside the episode details link and
  shows progress from the same native selection for streamed playback.
  When Play Download is the primary action, the card hides progress because
  the downloads library payload does not carry the locally saved position.
- **Season cards** — each card has its own Play control resolved for that season
  only (`playResolution(forSeason:)`), so it never resumes an episode from
  another season. The season's server `play_content_id` is decoded but the
  richer episode state drives the decision.
- **Episode rows** — every thumbnail carries an always-available, accessible
  Play button (`episode-play-<season>-<episode>`) whose action comes from
  `playResolution(forEpisode:)`; the episode's own state decides resume versus
  start-from-the-beginning. Watched thumbnails are dimmed with a check, and a
  watched episode shows no partial progress bar.
- **Marking watched** — `markWatched` on a series or season sets the watched
  flag locally and re-reads the page. Marking a series or season watched
  clears first-viewing positions and preserves active rewatches.
- **After playback** — `PlaybackStage` bumps `stateRevision` when an item ends,
  the player stops or it enters the mini (PiP) card; the open title page re-reads
  its playback state, so the Play label and progress follow what happened.

Covered by `PlaybackResolverTests`, `PlaybackResolverSeasonTests`,
`PlaybackResolverQueueTests` and `TitleDetailPlaybackTests` for the ten manual
scenarios (watched series, new series, partial first episode, completed then
next, several incomplete, all completed, season vs other season, explicit
completed episode, explicit other episode, specials/unusual ordering).

### Aether capability verification

The bundled software route played generated SD 720×576 25 fps VP8/Opus,
MPEG-2/MP2 and WMV2/WMAV2 samples. VP8 and WMV2 are bounded to SD 8-bit
at 3 Mbps. Original-file software claims require a usable Aether engine.
Route events omit unknown decoder and output details. Bridging or copying
audio into AVPlayer does not establish the physical output mode.

### Original-file startup and seeking

The loading backdrop remains until a frame and forward clock movement confirm startup. Aether's paused software route can start once it has a frame. The
native route targets two seconds of preroll with a bounded wait. A small
MP4-family opening read uses only the plan's resolved URL and headers, with
a 256 KiB head budget and cancellation after 350 ms. No extra session is
created for a future episode. The loopback window is 15 segments with a
512 MiB history budget and a 1 GiB free-space reserve. Signed URLs can change
between starts, so cache retention across stops remains disabled. A stalled
seek can still land, but a newer seek invalidates that late result.

Aether `7.82.0-silo.1` adds opt-in startup calls. Astrid leaves these off:

| API | Decision |
|---|---|
| `LoadOptions.sourceIdentity` | Unset. Silo publishes a file ID and size but no revision or content hash, and the scanner keeps the ID when the file at a path is replaced. A same-size replacement would reuse the old seek index. Nothing is cached, so sign-out has no index to discard. |
| `LoadOptions.trailingIndexPrefetchBytes` | Unset. In a loopback test with 80 ms response latency and a 316 KB index, 3 MiB saved one request and about 25 ms on an unlimited link. On a shared 20 Mbit/s link it raised the median first frame from 0.99 s to 2.15 s; 512 KiB took 1.06 s. |
| `AetherEngine.preconnect(to:)` | Not called. A plan can name a proxy node, so the media origin is unknown until the plan arrives, and the contract documents no cheap endpoint for the unauthenticated requests. |
| `AetherEngine.readAheadLimitSeconds` | Unset. Astrid has no signal for when to apply a temporary limit, and a permanent one barely helps. See [Read-ahead limit](#read-ahead-limit). |

#### Read-ahead limit

`readAheadLimitSeconds` stops an original on Aether's native route from
reading further ahead, so another stream on the connection can use the
bandwidth. Astrid leaves it `nil` ([#49](https://github.com/Astrid-Media-Player/astrid/issues/49)).
Its 15-segment window already stops reading about 60 seconds ahead.

Two viewers shared a throttled loopback link on macOS, using the pinned engine,
Astrid's buffer options and a synthetic 5.7 Mbit/s H.264 Matroska file. The
table shows how long the second viewer took to start moving:

| Link and first viewer | No limit | Limit set at the join | Limit set early |
|---|---|---|---|
| 12 Mbit/s, still filling (median of 3) | 6.57 s | 3.69 s | 6.08 s |
| 20 Mbit/s, almost full (1 run) | 4.13 s | 4.13 s | Not run |
| 20 Mbit/s, full (1 run) | 1.89 s | 1.89 s | 2.16 s |

The limit was 20 seconds at 12 Mbit/s and 30 seconds at 20 Mbit/s. In the
almost full case, the first viewer's stream kept receiving data for about four
seconds after the limit was set.

Seeking both ways, pausing, resuming and returning to `nil` worked with a
20-second limit. The limit leaves less media buffered: a seek from 0:22 to 1:20
took about 320 ms instead of 87 ms, because the target was no longer buffered.
With `heldSourceConnection`, the connection stayed open without pulling data
and then resumed. Astrid does not set that option.

A temporary limit needs to know that another stream is starting:

- Astrid plays one title at a time. Limiting playback to speed up a download
  would favour the less urgent transfer.
- Silo's `session.started` event is on the admin-only `sessions` channel.
- `remote_devices_v1` lists a profile's playing devices, but Astrid does not
  take part in Silo's device groups.

Reconsider a temporary limit if Astrid joins device groups or Silo tells
viewers about competing streams. Set it when the other stream starts to load
and restore `nil` afterwards, because the setting persists across loads. Silo
HLS and Aether's software route ignore it. Physical networks, 4K files and HDR
were not measured.

### Refused local addresses

Aether's native route serves an original to AVPlayer from a local server. A
system URL filter, such as a content blocker's, can refuse one segment's
address by mistake (`NSURLErrorDomain` `-1008`) and refuses it again on every
retry. The pinned engine reloads the item at a new local address, keeping its
source, cache and position
([AetherEngine #43](https://github.com/Silo-Server/AetherEngine/pull/43)).
Astrid needs no code for this and the Silo session does not change.

Staged on macOS arm64 with a generated H.264 Matroska file. The local server
dropped one segment's connections, and a patched engine treated the resulting
`-1005` as a refusal:

| Case | Result |
|---|---|
| Segment refused during playback | Longest freeze 0.58 s. `7.82.0-silo.1` was still frozen after 28 s. |
| Resume at 30 s, first segment refused | Started at 30 s |
| Seek to a refused segment, playing or paused | Landed on the target. The paused player stayed paused. |
| Another title loaded during the reloads | New title played from its own start |
| Every address refused | Five reloads per position, 20 in all as the last media played out, then a stall |
| Dropped connections not marked as a refusal | Existing stall recovery only |
| Media playlist unavailable at startup | Engine error, so Astrid's route recovery applies |

A real URL filter on a Mac and playback in Astrid were not tested. The new
recovery does not cover live streams.

### Local playback settings

Aether playback offers a 6 dB dialogue boost and audio delay in 100 ms
steps up to two seconds either way. Both are scoped to the viewing session.
Shaping can rebuild the local audio pipeline. Repeated delay changes are
coalesced. Picture fitting is opt-in and uses distinct cached frames to
detect black bars. Aether fits the detected area without cropping it and
clears the fit on unload or a replacement load. Stats show measured decoder,
audio pipeline and frame rate when available.


## 19. Aether adoption and upstream compatibility

The goal is one Aether integration. AVPlayer remains part of Aether's native
rendering and remote HLS implementation. Astrid owns Silo planning, timelines,
progress, recovery, the macOS interface and system controls.

### Compatibility matrix

| Route | Expected result | Verification |
|---|---|---|
| Original MP4/MOV, 188-byte TS, Matroska | Aether native or software route as appropriate | Check resume, first frame, audio, seek and stop |
| HLS remux with fMP4 or transcode with TS | Aether remote HLS, unchanged URL and headers | Check session query, initial offset, advancing clock, local seek and a Silo reanchor |
| MTS/M2TS with AAC, AC-3 or E-AC-3 | Aether with playable audio | Test 192-byte packets and confirm audio after seeking |
| Private-data AAC without an audio decoder | Reject a silent original and request server recovery | Check failure before autoplay and a playable replacement |
| Other or unknown MTS/M2TS audio | Standalone AVFoundation fallback | Verify track selection and sound before migrating each codec |
| HLS with selectable subtitle renditions | Standalone AVFoundation fallback | Verify off, switch, forced tracks and audio changes with exact rendition identity |
| Live TV session | Aether remote HLS with `isLive` and a rewind window | Check H.264 and HEVC, rewind, go to live, captions, and recovery after a source drop |
| Aether unavailable | Native-compatible plans only | Verify capability withdrawal, native startup and PiP |
| Direct to HLS and back | Same session, one player active | Verify speed, mute, progress sequence, subtitle delay, recovery and stop |

For a release, exercise supported macOS versions, hardware and software
decoding, HDR and SDR outputs, a cold origin, network interruption, paused
resume, mini-player and system PiP. Compare time to first motion, CPU,
memory and energy on the same Mac and source. Generated local media verifies
the transport mechanics. Live authorisation, server reanchors, system PiP
and visual quality require a separate manual pass.

### Literal HLS playlists

Astrid does not send `hls_variable_substitution_v1`, so Silo keeps every segment
URL literal and puts the signed token in the playlist's path. AVPlayer resolves
`EXT-X-DEFINE`. Aether's own playlist parser does not, and Aether uses it to
rebuild a finite MPEG-TS stream on its software path after AVPlayer refuses the
media. With the feature on, that rebuild requested `{$silo_query}`, got a 401
and ended playback.

Checked on macOS 27.3 with Aether `1900f33bc7d5` and Silo Server `2e56f6df4f84`,
using five-minute H.264 and HEVC clips and a script that sent its own start
requests:

- Encoded HLS and keyframe-copy remux played and seeked, also with a 900-byte
  request query, which each segment URL repeated literally.
- Every media and subtitle playlist of a master with WebVTT renditions was
  literal, and its first and last segments answered 200.
- With AVPlayer's segments corrupted by a proxy, the software rebuild failed
  with the feature on and played with it off.

A separate transcode node was not tested. A node older than Silo
[#6056](https://github.com/Silo-Server/silo-server/pull/6056) can still
substitute without the feature, so update nodes together with the API server.
Before sending the feature again, check that Aether's `HLSPlaylistParser`
resolves variables.

### Updating dependencies

Run `node Scripts/check-aether.mjs` before a release or when reviewing an
upstream change. Pass a local silo-apple checkout as the first argument
for an offline comparison. The command reports drift without changing pins.
Review Aether's changelog, package traits, FFmpeg build and licence notices
alongside the official Apple client's load options. Pin reviewed revisions
in the project and lockfile, build, run the Swift suite and exercise the
matrix above. Keep existing fallbacks for any unresolved regressions.
For reproducible engine issues, prepare an upstream report with a synthetic
sample, revisions, platform and expected and observed behaviour. Remove
server URLs, user data and credentials before sharing.

### Reproducing the M2TS audio exception

Confirmed on macOS arm64 with Aether `7.82.0-silo.1` and FFmpegBuild 4.1.4.
Create a synthetic clip in an empty temporary directory using FFmpeg with
libx264. Its audio track is silent, so judge audio loss by the track inventory.

```sh
ffmpeg -f lavfi -i testsrc2=size=720x576:rate=25 -f lavfi -i anullsrc \
  -t 8 -c:v libx264 -g 25 -c:a aac -ac 2 -mpegts_m2ts_mode 1 private.m2ts
ffprobe -v error -select_streams a -show_entries stream=codec_name,codec_tag private.m2ts
```

Check for AAC with tag `0x0006`. A local Aether load of the original test
sample reported video and zero audio tracks. The clock advanced normally.
Compare a 192-byte transport carrying AAC tagged `0x000f`, or repeat the
command with AC-3 or E-AC-3. Each control yielded one audio track and
continued playing after a seek. Keep this case separate from a file with no
audio track. Recheck the tag and audio inventory when the muxer changes.

### Phone control of the current title

Astrid implements a single-controller subset of SiloControl v2. See the
[receiver protocol, §6](https://github.com/Silo-Server/silo-roku/blob/c18b4ead71871991e8cb30f9b3bc5d1bf9453f65/docs/silocontrol.md#6-protocol),
[Apple framing and transport](https://github.com/Silo-Server/silo-apple/blob/5856f438efb98ce387884bc6404198d7efd22b84/iosApp/iosApp/Control/SiloControlSession.swift)
and [Android message types](https://github.com/Silo-Server/silo-android/blob/192eccc840f421ef118d838740fa5b1081f597b6/shared/src/commonMain/kotlin/org/siloserver/silo/cast/SiloCastMessage.kt).

The Mac advertises `_silocast._tcp` during playback when enabled in
Settings → Player. SwiftData stores the Mac-wide opt-in, which defaults to off. Its Bonjour record includes
a per-listener ID, the reversible base64url server address and playback
availability. The listener accepts local-link TLS connections only. Anyone
with the public protocol key can speak this protocol. Matching server IDs
filters incompatible clients but cannot prove identity. Before sharing title
metadata or accepting controls, require approval for this socket on the Mac.
Disconnect or timeout clears permission and leaves discovery available.
Ending playback or disabling the setting also stops discovery.

The receiver limits incoming JSON to 64 KiB per frame. It publishes source
time every half second and forwards supported commands to PlayerModel.
No login, session token, artwork URL or profile proof is sent. The active Mac
profile owns all progress and remembered settings. Offers to launch content
receive a handoff cancellation. New titles require a separate temporary
identity lifecycle under the [server handoff contract](https://github.com/Silo-Server/silo-server/blob/44462fbe4cdb1f5ce60cf3b9299204d5d4343f6b/docs/architecture/device-login.md#remote-playback-handoff).
This feature adds no server operations and leaves administrator commands alone.

For device verification, use both mobile platforms. Confirm discovery is off
by default, deny a request, re-enable and approve, check pause and seek across
a reanchor, then disconnect and change episodes. Confirm old controllers lose
access and the Mac profile still owns resume progress.

### Dock controls

The full player no longer draws an AVKit route picker in its chrome; system
AirPlay remains native `AVPlayer`/Aether functionality for an eligible player,
and Astrid keeps the existing Silo plan, credentials and session lifecycle.
Receiver support for authenticated URLs, codecs and subtitles needs
verification with the actual device.

Settings → Player → Show progress in the Dock defaults to on and is
saved on this Mac. Turning it off restores the normal icon immediately
and leaves the Dock menu available. The progress bar uses source position
and duration, including during pause. It
restores the normal icon when playback ends or duration is unknown. With
the app running and a profile selected, the Dock offers Search and Favourites.
Opening either collapses full playback to the mini player. When idle, the
first playable Continue Watching card uses the normal resume flow.

## 20. Live TV channels

See [the TV contract and revisions](API-INTEGRATION.md#11x-live-tv).
`ChannelPlayback` keeps one channel
on the stage and changes the picture beneath it, so a mini player stays mini
from one programme or channel to the next.

### Scheduled channels

`ChannelTuner` asks `tune` what is on and asks again just after the slot ends,
after a wake, and when the lineup changes. The answer starts an ordinary Silo
playback with these differences:

- `origin: "tv"` and `progress_persistence: "client"`.
- The start position is worked out as the request is sent, since the channel
  moves on while the other reads are answered.
- Speed stays at 1. Watch history, resume, up next, remembered audio and
  download progress are left alone.
- A programme that comes on behind a pause waits for Play.

`Broadcast` chooses the version, and `ChannelClock` keeps the channel's position
in it:

- The saved quality picks among the single-file versions of the same edition
  within 5 seconds of the tuned file's length. The tuned file plays when none
  fits. The server may still play another version this Mac can play.
- Every version ends with the slot. One of another length starts further in or
  further back, and live and the seek limit move with it, also after a replan. A
  shorter version that is not due yet starts at 0 and stays that far ahead. When
  it ends, the player waits for the slot to end.
- When a chosen version answers `404`, the tuned file is started. A `503` is
  tried again no sooner than its `Retry-After`. A final refusal says why, and
  the channel goes on with the next programme.
- No capability tells an older server from a newer one. An older server swaps in
  a version of another length without moving the position. Astrid then starts the
  tuned file with `allow_alternate_versions: false` and does so until the player
  closes. After a replan on such a server the picture can be behind or ahead of
  live, and Go to live corrects it.

### Live sessions

`LiveSessionController` owns tuner and playlist channels.

- Each press has a new `attempt_id`. The same one is sent again only when a
  start got no answer. A playlist stays alive while its replacement starts.
  Leaving a direct channel releases its source slot immediately.
- A final refusal is shown once with what the viewer can do. A source that is
  not answering is tried again no sooner than `Retry-After`, and gives up after
  ten minutes.
- Playlist HEVC is requested only when the server offers `live_hevc` and this Mac
  decodes Main and Main 10 in hardware. HDR also needs a display that shows it.
  A channel whose HEVC does not decode is asked for again without it.
- Rewind covers `timeshift_window_seconds`. A paused session that ends rests
  until the viewer presses Play.
- A window of 0 means the server turned timeshifting off, or the profile is a
  child's or has a maturity limit. The channel then cannot be paused or rewound
  from the player, the mini player, the Dock, the media keys or a phone. Each
  heartbeat can shorten the window, so this also takes effect while a channel
  plays. Scheduled channels are not affected: Silo applies the setting to live
  channels only.
- Stopping, closing the window and quitting all delete the session.

### Waiting for a live picture

When Silo offers `live_quick_start`, Astrid waits for a starting session to
change state instead of polling once a second. Switching channels or closing
the player cancels the wait. A session end event reads the reason immediately.

Keep `client_capabilities.quick_start` out of the start request. In a local
HTTP/1.0 simulation on macOS 27.3 with Aether `f2fa0c5f21e8`, ordinary H.264/AAC
HLS showed a picture about 0.7 seconds after loading the master. With 0.33-second
parts against a 0.5-second target, AVPlayer showed no picture in ten seconds.
It requested `_HLS_msn` without `_HLS_part` and reported HTTP/2 and playlist
continuity errors. This check did not isolate the cause or test a real Silo
origin. Before opting in, verify short parts, withdrawn hints, blocking reloads,
epoch changes and startup buffering against Silo on supported Mac routes.

### Direct MPEG-TS

On servers with `live_direct`, Astrid offers progressive H.264 and HEVC within
the Mac's decode limits, the supported AAC, AC-3, E-AC-3 and MP2 audio codecs,
and only the HDR formats the display can show. Video over AirPlay stays on HLS.
The server chooses delivery. A direct stream uses a forward-only Aether reader
with no range or probe request. The software path keeps the initial burst,
selects the first audio track and reads captions from the stream. Aether owns
VideoToolbox eligibility and libavcodec fallback as the format changes.
If decoding ends the load, Astrid tries the same stream once with hardware
decoding disabled before asking for HLS.

Go to live and EOF both open a new reader and timeline. Three ends in a minute
or an undecodable picture trigger a replacement without direct delivery until
the next channel pick. Temporary refusals respect `Retry-After`. A changed
source requires fresh negotiation. A revoked grant stops playback.

### Resuming a paused channel

Play picks a paused channel up where it was paused. With Settings → Live TV →
On this Mac → Resume at live (off by default), Play goes to live instead, on
scheduled and live channels and from every control. A place the viewer seeks
to during the pause is kept. A change applies from the next Play.

### On-screen logo

`PlayerScreenLogo` draws a scheduled channel's `on_screen_logo` over the picture,
in the player and the mini player.

- The server decides the corner, size, opacity and times. Times count from the
  start of the file. `avoid_credits` uses the markers in the watch document.
- It hides while controls cover the picture and stays under subtitles.
- `tv.on_screen_logos` turns it off for the viewer. If that cannot be read, no
  logo is drawn and it is read again with the next programme.
- Silo sends no on-screen logo for live channels.

### When the connection stops

- A tune, start or heartbeat without an answer asks the connection monitor to
  check the server. The player then shows the same notice as for any title.
- A scheduled programme follows [§6.1a](#61a-connection-interruption-presentation-and-re-acquisition).
  A live stream plays what it has loaded, then reads its session again with
  growing waits.
- Once the server is back the channel is tuned at once. A programme that ended
  meanwhile gives way to the one on now. A live session Silo ended for want of
  a heartbeat (45 seconds) is replaced by a new one at live.
- Live TV pages, Home rows and search keep what they show. A failed read never
  counts as Live TV being turned off. Open lists read again when the connection
  returns or the Mac wakes.

### Limits

Live streams have no quality or audio track choice.
