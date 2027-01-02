# Silo API integration

## 1. Scope

Use Silo’s published client APIs. Keep server details in native code.

## 2. Official sources

Start with [Silo Server](https://github.com/Silo-Server/silo-server),
its README, [development guide](https://github.com/Silo-Server/silo-server/blob/main/DEVELOPMENT.md)
and [documentation](https://github.com/Silo-Server/silo-server/tree/main/docs).
Check the current tree in case paths have moved.

## 3. Verification order

After reading the docs, inspect the [published contract](https://github.com/Silo-Server/silo-server/tree/main/contracts),
[v2 OpenAPI operations and schemas](https://github.com/Silo-Server/silo-server/blob/main/contracts/api/v2/openapi.json),
[fixtures and examples](https://github.com/Silo-Server/silo-server/tree/main/contracts/api/v2/fixtures),
then the relevant architecture and protocol documents. Consult source only
for remaining questions (§12–14).

## 4. Evidence

Record each operation’s name, method, path, authentication, headers, request
and response schemas, pagination and errors. Cite the upstream documentation,
OpenAPI operation and available fixtures. Flag missing evidence explicitly.

## 5. API versioning

Prefer the native v2 contract. Tolerate additive fields and handle unsupported
versions and operations explicitly.

The public [getSystemInfo](https://github.com/Silo-Server/silo-server/blob/878cd81c9c73fa17494292ac6c96f02f61e74619/contracts/api/v2/openapi.json)
operation uses `GET /api/v2/system/info` without credentials, a request body
or pagination. It returns `SystemInfo` as JSON with private, no-cache caching.
Documented errors (400, 406, 422 and 500) use `Problem`. The
[fixture](https://github.com/Silo-Server/silo-server/blob/878cd81c9c73fa17494292ac6c96f02f61e74619/contracts/api/v2/fixtures/get_system_info_ok.json)
uses `unavailable`. Connection checks use `api_major` alone. Neither
`server_version` nor `contract_digest` determines feature support.

Settings displays `server_version` as supplied. Copied diagnostics allow
[Silo releases](https://github.com/Silo-Server/silo-server/blob/878cd81c9c73fa17494292ac6c96f02f61e74619/docs/release-versioning.md),
including beta and RC builds, eight-digit hexadecimal revisions, the
`+dirty` suffix on either build type, and `unavailable`. Astrid reports its
own version and build separately and never requests administrator build info.

## 6. Capabilities

Use documented discovery operations where available. Distinguish disabled
features, permission restrictions, configuration limits and unsupported versions.

## 7. Authentication

Verify login, device registration, profile selection, token renewal, expiry
and logout against the contract. Account and household profile identities
are distinct. Store credentials in Keychain and never log passwords or tokens.

### Sign-in choices and saved servers

Verified against Silo Server [117e792](https://github.com/Silo-Server/silo-server/tree/117e792bf8784d50f7813f7403e4c92d9a92a422),
`docs/auth-api.md`, `docs/architecture/device-login.md` and
`contracts/api/v2/openapi.json`. Silo Apple's server list and TV login at
`6f32b3e` informed the active server indicator, removal confirmation and
device approval flow. Discovery yields candidates only. Astrid verifies an
entered address through its existing Silo connection probe.

The connection screen and the server manager list servers found on the local
network (`ServerDiscovery`), following Silo's
[server discovery](https://github.com/Silo-Server/silo-server/blob/f515befee314629ff5737aae5627a611014086c8/docs/architecture/server-discovery.md).
Astrid browses `_silo._tcp` only while a list is on screen, resolves each
advertisement to an address (IPv4 first, never a `.local` name) and keeps it if
`getServerIdentity` there matches the advertised `id`. It is labelled with the
name from `getBranding`. Anything on the network can advertise a server, so
picking one only fills in the address, with the usual plain HTTP warning.
Overlay network names such as Tailscale's are not probed.

A saved server's address can be edited. The new address must report the same
`getServerIdentity` value as the saved server. Tokens are never carried to it,
because the identity is self-asserted, so the person signs in again.

All paths below are relative to the saved base plus `/api/v2/auth`. These
operations are public, unpaginated and use JSON with the usual client and
device headers. POSTs set `Content-Type: application/json`. No account bearer
or profile headers are sent. Redirects are refused.

| Operation | Method and path | Request and response |
| --- | --- | --- |
| listAuthProviders | GET /providers | No body. Use `password_login` and OAuth entries with a native start path. Also require native support from `getOAuthHandshakeCapabilities` at GET /oauth/capabilities. |
| login | POST /login | LoginInputBody with username and password. Omit provider for server routing. Accept the same token pair and user as native OAuth completion. |
| getDeviceLoginCapability | GET /device/capability | No body. Require available DeviceLoginCapability with protocol 2 and no explicit refusal. |
| startDeviceLogin | POST /device/start | StartDeviceLoginInputBody with device name and platform. DeviceLoginStart supplies the verification address, codes, interval and lifetime. |
| pollDeviceLogin | POST /device/poll | PollDeviceLoginInputBody with the private device code. DeviceLoginPoll supplies status, delay, updated deadline and one-time tokens on approval. |
| cancelDeviceLogin | POST /device/cancel | CancelDeviceLoginInputBody with the private device code. DeviceLoginCancel returns status. Only call when cancellation is advertised. |

For device sign-in, display `verification_uri` for manual entry and open
`verification_uri_complete` in the browser. Check the same address and the
eight digits of `user_code` before opening. People compare this code, not
the legacy match words. A browser sign-in or a second visit to the link
does not start a new device request. Keep polling the issuing server.

A 401 on login asks the user to check their credentials. Only that answer sets
`errorField` to `password` in the sign-in payload. A server that cannot be
reached leaves it empty, so the screen keeps the password to send again. When a
session ends, the payload carries its username in `previousUsername` until the
app closes or the person signs out. Polls retry network
errors, 429 and server problems while the request remains live. A missing
request, expiry, denial, cancellation or consumed code ends the attempt.
Other failures return to sign-in. See the corresponding `*_ok.json` fixtures,
`login_invalid_credentials.json` and `poll_device_login_opened.json` in
`contracts/api/v2/fixtures`.

SwiftData records the active address and last profile. The Keychain stores
each address's token pair independently. First access migrates legacy session
files after a successful Keychain write. Switching retains the old session.
Forgetting removes local credentials and the remembered profile. A changed
origin requires fresh authentication even if the public deployment ID matches.

## 8. Media catalogue

Decode catalogue responses against official schemas and fixtures. Handle
optional fields and use documented pagination, sorting and filters.

### Episodic grouping names

Verified against the [Silo v2 OpenAPI contract][grouping-openapi] at
`995cc8ce60c3455ef08251ecbd137371673c3c68`, the
[catalogue guide][grouping-catalog] and the [season metadata guide][grouping-admin].

| Operation | Request and response |
| --- | --- |
| `listSeriesSeasons` | `GET /api/v2/catalog/series/{id}/seasons` returns an unpaginated `SeasonCollection`. It accepts `library_id` and `include_artwork=false` for name lookups. |
| `getSeriesSeason` | `GET /api/v2/catalog/series/{id}/seasons/{num}` returns one `Season`. It accepts `library_id` for navigation within a library. |
| `getCatalogItem` | `GET /api/v2/catalog/items/{id}` returns `CatalogItemDetail`. On a season item, `title` names the grouping and `is_specials` can identify Specials. On an episode item, `title` names the episode. |

These reads use bearer authentication, `X-Profile-Id` and `X-Profile-Token`
when a profile is PIN-locked. The OpenAPI operations list 400, 401, 403, 404,
406, 422, 429, 500 and 503 error responses. An unavailable name lookup leaves
the catalogue card or episode page usable with its fallback.

`Season` requires `content_id`, `season_number`, `title` and
`episode_count`. Its optional `is_specials` is a boolean. The
[list fixture][grouping-list-fixture] and [single season fixture][grouping-item-fixture]
both put `Season 1` in `title`. The
[episode fixture][grouping-episode-fixture] shows that `Episode.title` names
the episode. The admin guide documents editable season titles and custom
arrangements. The client reads their visible catalogue names through the
profile-scoped operations above.

`CatalogItem` supplies the card's own `title` and may include `series_id`,
`series_title`, `season_number` and `episode_number`. Search and Home,
including Continue Watching, use this card shape. Episode cards, episode
detail, `WatchDetail` and `DownloadManifest` have no parent grouping title
field. Astrid joins episode cards to the season listing by series ID and
season number. It reads the grouping for an episode detail by that same pair.
The Wrapped report's `season_title` describes the series for that highlight.
It carries no catalogue ID for joining the grouping, so the highlight uses
the fallback.

Swift uses a meaningful explicit title first, trimming surrounding whitespace
and control characters. Empty values and values with no letters, numbers or
symbols use a fallback. The fallback is localised **Specials** for a flagged
group or number zero, **Season {number}** for a positive number, and
**Episodes** on a grouping control when neither is known. An episode label
can read **Series 1 Episode 2**, or **Episode 2** when the grouping is unknown. Season
numbers, IDs, sorting, episode ranges and playback selection still follow the
catalogue and playback contracts.

The typed bridge sends `label` for grouping cards, `episodeLabel` for
episode detail, series resume, Home and search, and `episodeGroupLabel` for
Downloads and Wrapped. The native player uses the same resolver for its
header, episode selector and Playing Next. Group actions use generic wording
in their context menus. Home shares one lookup across included rows for each
series and library scope. Lookups run at most four at a time and share a
two-second budget for the layout or result page. Downloads keep online group
names for the active manager session and use the numeric fallback when offline
without those names. Metadata editing and download rules use the server's season
type and numbering. Compact episode codes identify numbered episode
coordinates in other catalogue and playback controls.

The regression tests exercise the official season response shape, explicit
season, series and custom names, Specials, unusable titles, and missing
grouping metadata. They check the native-to-web payload and episode selection
when the visible name differs from the grouping number.

Poster cards, collection editor tiles and collection previews are too narrow
for that wording. They show a short code, such as **S4 E2**, and give the full
label in a tooltip and to VoiceOver (`EpisodeGroupNaming.compactLabel`). The
season part appears when the group has no usable title, or when the first number
in its title is the group number. "Series 1" for group 2 and "The Final Season"
show only **E2**, so the code never contradicts the name. Group zero is **S0**.
Favourites, Watchlist, library rows and collection pages read group names the
same way as Home, within the same two-second budget.

[grouping-openapi]: https://github.com/Silo-Server/silo-server/blob/995cc8ce60c3455ef08251ecbd137371673c3c68/contracts/api/v2/openapi.json
[grouping-catalog]: https://github.com/Silo-Server/silo-server/blob/995cc8ce60c3455ef08251ecbd137371673c3c68/docs/catalog-api.md#library-scoped-version-lists
[grouping-admin]: https://github.com/Silo-Server/silo-server/blob/995cc8ce60c3455ef08251ecbd137371673c3c68/docs/admin-catalog-api.md#episode-order
[grouping-list-fixture]: https://github.com/Silo-Server/silo-server/blob/995cc8ce60c3455ef08251ecbd137371673c3c68/contracts/api/v2/fixtures/list_series_seasons_ok.json
[grouping-item-fixture]: https://github.com/Silo-Server/silo-server/blob/995cc8ce60c3455ef08251ecbd137371673c3c68/contracts/api/v2/fixtures/get_series_season_ok.json
[grouping-episode-fixture]: https://github.com/Silo-Server/silo-server/blob/995cc8ce60c3455ef08251ecbd137371673c3c68/contracts/api/v2/fixtures/list_season_episodes_ok.json

### Retained watch history

Silo Server [fb5683f](https://github.com/Silo-Server/silo-server/tree/fb5683fed5778c451aabc5714866ed70eba817e8)
documents retention in `docs/catalog-api.md` (History ordering),
`docs/architecture/missing-files.md` and `docs/progress-api.md`. These reads
use a bearer token, `X-Profile-Id` and the profile token when required.

- `listHistory` (`GET /api/v2/history`) returns a cursor-paged
  `HistoryCollection`. Keep the server's movie or series card and its
  `watch.media_item_id`, which can identify an episode. Follow the cursor
  through empty or overlapping windows. Reopening History starts a new read.
  The card has no reliable playable-file flag, so playback starts from the
  detail page. History never supplies cards to active listings or progress.
- `getCatalogItem` (`GET /api/v2/catalog/items/{id}`) returns a
  `CatalogItemDetail`. Empty movie or episode `versions` and episodes with
  no readable files cannot provide server playback. A local download has
  its own availability. Recheck access on open and drop cached details on
  refusal. Honour `missing_ids` from batches (§11v). Silo decides visibility
  during file grace, after a library disappears and after History changes.
  A progress row alone grants no access.

See the v2 OpenAPI schemas and `list_history_ok.json`. Tests use variations
of the published examples because the fixtures lack a removal sequence.

### Sidebar libraries

Home uses `listUserLibraries` (`GET /api/v2/user/libraries`) with the bearer
token, `X-Profile-Id` and, for locked profiles, `X-Profile-Token`. Navigation
omits `include_hidden`. The request has no body and returns an unpaginated
`items` array of `UserLibrary` records. An empty array is authoritative.
If the read fails, Home preserves the previous list for this profile and marks
the list unavailable so sidebar preferences survive the failure.

Scan monitoring separately uses `listLibraries` (`GET /api/v2/libraries`).
This acting-admin operation includes `last_scanned_at` and can return 403 for
regular profiles. See Silo revision `e95214f`, `docs/settings-api.md`,
`contracts/api/v2/openapi.json` and the `user_libraries.json` and
`list_libraries_permission_denied.json` fixtures.

## 9. Playback integration

See [Playback](PLAYBACK.md) for the protocol, timeline, engine routing and
recovery rules. Verify the recorded contract revision before making changes.

### Playback control and track changes

Verified against Silo c010f9d0, `docs/realtime-api.md`,
`docs/architecture/playback-protocol-v3.md` §§2.5, 3, 6.1 and 8,
`docs/subtitles-api.md` and the OpenAPI control ticket and socket operations.
Astrid mints an owner-bound ticket with `createPlaybackControlSocketTicket`
and offers `silo.playback-control.v2` then the one-use ticket subprotocol.
A matching `plan_invalidated` gets an immediate acknowledgement and a
`failure_recovery` replan excluding the withdrawn attempt key. Commands for
a superseded plan complete without disturbing playback. The player reloads
the active overlay when the server announces corrected timing for its file.

At Silo Server `44462fbe`, `docs/admin-api.md` documents pause, resume,
stop, terminate and message for administrators. Astrid receives these on
the owner's existing socket, independently of plan invalidation support.
See `docs/realtime-api.md` (owner-bound handshake) and playback protocol
v3 §2.5 (frame examples, no separate frame schema or fixture). The socket
uses a bearer and profile authenticated POST to
`/api/v2/playback/sessions/{session_id}/control/ws-ticket` with
`installation_id`, then `connectPlaybackControlSocket` upgrades GET
`/api/v2/playback/sessions/{session_id}/control/ws` using the returned
ticket. Neither operation is paginated. A 429 or 503 delays a retry,
and 410 ends ticket acquisition.

The restart check against Silo `f515befee314` used the bearer and profile
authenticated `GET /api/v2/playback/sessions/control/capabilities`
(`getPlaybackControlSocketCapabilities`, no body or pagination). Its
`PlaybackControlSocketCapabilitiesOutputBody` reported `available` and
`allowed` with protocol `silo.playback-control.v2`. This is a verification
step. Astrid still tries the ticket directly for compatibility. See
[Silo's handshake](https://github.com/Silo-Server/silo-server/blob/f515befee314629ff5737aae5627a611014086c8/docs/realtime-api.md#owner-bound-playback-control-handshake)
and [restart results](PLAYBACK.md#playback-control-after-an-api-restart).
Each reconnect mints a new ticket under the original profile and installation.
Retries back off to 30 seconds and honour a longer `Retry-After` up to 60
seconds. An upgrade 404 can race a stop, so mint again to distinguish a
terminal 410 from an unknown session (ticket 404).

The player returns a result for the same session and command ID.
`pause`, `unpause` and `play_pause` use local playback actions.
`display_message` takes plain text from `payload.message` and optional
`payload.title`. Restart and shutdown notices have local defaults.
`stop` and `terminate` close playback and show the top-level `reason`.
The server may already have revoked a terminated session before the
result arrives. The protocol lists `seek` and `set_volume` as known names
without documenting their payloads or offering admin operations for them.
Astrid rejects unsupported commands.

Audio track IDs use the effective file and source ordinal. An engine's display
name and internal stream ID never serve as the wire ID. The player advertises
per-codec HLS ceilings only when the server lists `codec_channel_ceilings_v1`.
Passthrough requires exact output layouts beyond our platform evidence.

At Silo Server `44462fbe`, `updateAudioPreference` targets a series. The
catalog resolves episode audio using the series ID. Astrid keeps explicit
episode choices in SwiftData per server, profile, episode and file instead.
A matching track at the saved ordinal supplies `audio_track_index` on start.
A new title selection wins. Without either, omit the field for Silo to resolve.
See `AudioPreferenceUpdate`, `PlaybackStartBody`, `get_audio_preference_ok.json`
and `internal/catalog/detail.go`.

## 10. Compatibility APIs

Astrid never uses documented compatability APIs that Silo supports such as Jellyfin or Emby.

## 11. Error handling

Follow Silo's documented error response formats.

Distinguish between:

- Authentication failures.
- Permission failures.
- Missing resources.
- Validation errors.
- Unsupported capabilities.
- Rate limiting.
- Server errors.
- Temporary dependency failures.
- Network failures.

Do not convert every failure into a generic authentication error.

Do not sign users out simply because the server is temporarily unavailable.

Retry only when appropriate for the operation and its documented semantics.

## 11a. Transport security

Silo servers are normally self-hosted and reached over the user's own network.
The stock setup (the compose file and every server listener) speaks plain HTTP
on the native API port, `8090`.

Astrid therefore treats plain HTTP as first class:

- Auto probes HTTPS on 443 first, then HTTP on 8090. A supplied port applies
  to both probes. Explicit schemes stay fixed. A certificate rejection stops
  automatic fallback except on local origins: private, loopback, link-local
  and `100.64.0.0/10` literals, `localhost`, single-label names, and `.local`,
  `.lan`, `.localdomain`, `.home.arpa` and `.internal` names. Silo can serve
  self-signed TLS and plain HTTP on the same LAN port. Astrid never accepts
  the untrusted certificate. Only public discovery requests use this sequence.
- An explicit HTTP choice is honoured without friction, with a short notice
  that the traffic is unencrypted.
- HTTPS is suggested for servers outside the local network.

Source: `docs/architecture/server-identity.md`, "Local network TLS", and
`docs/architecture/server-discovery.md` in the Silo Server repository (checked
2026-12-13).

Because macOS 14 and later refuse plain HTTP to IP addresses and `.local` names
under App Transport Security, Astrid declares `NSAllowsLocalNetworking` in
`Astrid/Info.plist`. That exception covers local resources only; public
addresses remain HTTPS-only.

TLS verification is never disabled. A server presenting an untrusted
certificate (for example Silo's self-signed "Silo local network" certificate)
may be reached over HTTP instead, or by trusting the certificate in the
Keychain. Silo's pinned local route (`local_route.spki_sha256`, learned only
over an already-trusted HTTPS address) is the documented path for a signed-in
client that needs encrypted local traffic; implementing it is separate work.

## 11b. Continue Watching removal

Hiding a card from Continue Watching is the documented `dismissHomeItem`
operation (`PUT /api/v2/home/dismissals/{surface}/{item_id}`), not any other
watch-state write. The operations are not interchangeable:

- `dismissHomeItem` with `surface: continue_watching` and the card's
  `progress_updated_at` in the body hides the card from the profile's Continue
  Watching row. It does not clear resume progress, remove watch history or
  mark an item unwatched. The dismissal holds until the item is played again.
  Dismissing an episode or series drops the whole show from Continue Watching
  and Next Up until any episode of it is played again.
- `undismissHomeItem` (`DELETE` on the same path) removes the dismissal. For a
  series, Silo then chooses the card from current watch state.
- `unmarkWatched` (`DELETE /api/v2/watched/{id}`), `removeHistoryEntries`,
  `syncProgress` and `addFavorite`/`removeFavorite` have different meanings
  and are not substitutes for hiding a card.

The `surface` path parameter is a fixed enum: `continue_watching` or
`next_up`. It is **not** the row's `id`. Silo names the built-in rows
`default-continue-watching` and `system-next-up` (or the profile's own
section id), and identifies the surface by `section_type`. A client must find
the row by `section_type`, take the card's `progress_updated_at` from that
row, and send the enum as the path parameter.

The surface and body are chosen from the card, not from the row it was shown
in. The combined Continue Watching row (the default `ui.next_up_mode:
combined`) holds both kinds of card:

- an in-progress card carries `progress_updated_at` → `surface:
  continue_watching` with `{"progress_updated_at": "<the card's exact
  value>"}`;
- a Next Up episode has no progress row, so it carries no
  `progress_updated_at`, only its parent `series_id` → `surface: next_up`
  with `{"series_id": "<series>"}`.

Sending `continue_watching` without a `progress_updated_at` is a `422
validation_failed` at `body.progress_updated_at` (`progress_updated_at is
required`). Sending a fabricated timestamp is accepted but never matches a
progress row, so the card returns on the next read. This mirrors the official
Silo Apple client's `HomeDismissal` (`silo-apple`,
`Screens/Home/HomeSectionsMutation.swift`).

The card's `id` is the card's own `content_id` (for example
`movie:heat-1995` or `episode:severance-s01e02`) and is sent as one
percent-encoded path segment. A per-card response is `204` with no body.
Refusals are `application/problem+json`: `400`/`422` validation (for example a
missing `progress_updated_at` at `body.progress_updated_at`), `401`
authentication, `403 permission_denied`, `404 not_found`, `409 conflict` and
`500 internal_error`. The problem's `type`/`code`, `detail` and `errors` are
kept and shown to the person, never replaced by a generic message.

After a `2xx`, Astrid refreshes the surface row from Silo (`getHomeSectionItems`
for the row's id). A read that was already in flight when the dismissal
succeeded has the dismissed card filtered out so a stale answer cannot
reintroduce it.

Source: `docs/architecture/api-contract.md`, `docs/catalog-api.md`,
`docs/architecture/dropped-shows.md` and the `dismissHomeItem` /
`undismissHomeItem` operations in `contracts/api/v2/openapi.json` in
https://github.com/Silo-Server/silo-server (inspected 2026-12-15).

### Selecting a different episode

Silo builds Continue Watching from positive resume positions, including
rewatches whose watched flag is already set. The Home row keeps one card per
series. Among eligible resume points for the same series, Silo prefers recent
progress and uses episode order to break a tie. A rewatch across seasons can
therefore change the card while the other episode's position is still saved.
Silo can also hide an older partial when a later episode has newer completed
progress. A combined row prefers an eligible resume point over Next Up for
the same series. Astrid displays the Home card Silo returns. Its separate
series-detail resolver ranks episode data and reads recent progress, so the
series Play button can disagree with Home: the recency lookup skips entries
with `completed: true` even when an episode has a rewatch position. Opening
an individual episode still uses its own saved position.

As of Silo revision `9d10e1ac0891cd29f9b48de99a504e7945edfad9`, the published
v2 contract has no write that selects the Continue Watching episode while
preserving every resume point. Neither `getHomeCapabilities` nor
`getProgressCapabilities` advertises episode selection.

- `listProgress` is a read. `syncProgress` uploads playback samples and
  applies timestamps and completion rules.
- `clearResumePosition` preserves watched state and history but zeros the
  selected item's saved position. `getProgressCapabilities` advertises that
  clear, rewatch recording via Mark Watched, and batch watched edits.
- `dismissHomeItem` and `undismissHomeItem` drop or restore the series as a
  whole. Silo still selects the card when the series returns.

A server-backed recovery needs a profile-scoped selection operation and a
capability that advertises it. Silo would need to apply the selection to Home
and the series play target, publish a profile change event, and validate that
the selected episode still has accessible saved progress. This lets clients
re-read both surfaces while retaining positions, watched flags and history.

Sources: [catalog API](https://github.com/Silo-Server/silo-server/blob/9d10e1ac0891cd29f9b48de99a504e7945edfad9/docs/catalog-api.md#continue-watching-row),
[OpenAPI](https://github.com/Silo-Server/silo-server/blob/9d10e1ac0891cd29f9b48de99a504e7945edfad9/contracts/api/v2/openapi.json),
[Home capability fixture](https://github.com/Silo-Server/silo-server/blob/9d10e1ac0891cd29f9b48de99a504e7945edfad9/contracts/api/v2/fixtures/get_home_capabilities_ok.json),
[progress capability fixture](https://github.com/Silo-Server/silo-server/blob/9d10e1ac0891cd29f9b48de99a504e7945edfad9/contracts/api/v2/fixtures/get_progress_capabilities_ok.json),
[Home selection](https://github.com/Silo-Server/silo-server/blob/9d10e1ac0891cd29f9b48de99a504e7945edfad9/internal/sections/fetcher.go#L1139)
and [superseded progress](https://github.com/Silo-Server/silo-server/blob/9d10e1ac0891cd29f9b48de99a504e7945edfad9/internal/catalog/continue_watching_progress.go#L364).

## 11c. API diagnostics

Every request Astrid makes to Silo — discovery (`SiloAPIClient`), sign-in and
sessions (`AuthenticationClient`), profiles (`ProfileClient`), the Home,
library, title, search, metadata, settings, admin and watch-state clients
(`HomeClient` and its extensions), playback (`PlaybackAPIClient`), media
(`PlaybackMediaLoader`), the bandwidth probe (`BandwidthProbeClient`) and
artwork delivery (`ArtworkImagePipeline`) — is recorded by `SiloDiagnostics`
(`Astrid/Networking/SiloDiagnostics.swift`).

Records retain the method, application operation, generated correlation IDs,
timestamp, duration, status, failure category, numeric error code and credential
presence flags. The bounded buffer and console share this metadata; the
structured `astrid.api-diagnostics.v1` report shape is retained internally.
Addresses, paths, queries, headers, profile IDs, bodies and server-supplied error
text are omitted. See [Authentication audit](AUTHENTICATION-AUDIT.md).

**Help ▸ Copy Astrid Diagnostics** produces a fresh, compact text report
(`Schema: 1`) generated in native Swift by `Astrid/Diagnostics/`. It covers the
Astrid and macOS environment, CPU architecture, connection and authentication
state, Silo API compatibility and sanitised server version, current playback
engine/state/method/codecs/hardware-decoding status, native bridge, web view and
persistence health, and recent deduplicated errors. Failed API operations reuse
these records: only allowlisted operation names, HTTP statuses, transport
categories and `URLError` codes are read. Other recent errors are recorded as
typed, allowlisted categories. The report has no fields for credentials, URLs,
hosts, account/profile/device/server/media identifiers, titles, filenames,
paths, headers, bodies, raw messages or arbitrary configuration. Limits are
8 error entries, 96-character field values, 60 lines and 4096 bytes. Collection
is read-only: it makes no network request and does not change playback.

Artwork records keep only the redacted original and resolved URLs, the acting
server origin/prefix, artwork kind and media id, cache outcome, dispatch and
completion flags, HTTP status, redirect targets, MIME type, byte count and a
safe error code; signatures, credentials, tokens and URL user info are always
replaced. The unified log omits the URLs, server and media id. See §11u.

## 11d. Downloads

Checked 2026-12-23 against Silo Server
[fd27a07](https://github.com/Silo-Server/silo-server/tree/fd27a07ba4c7dc27ff3f1f51f5950100934cb435):
`docs/downloads-api.md`, `docs/realtime-api.md` ("Access changes" and
`download` on `user_state`), the download operations and schemas in
`contracts/api/v2/openapi.json`, and the `download_capability`,
`download_create_single`, `download_manifest`, `download_subscription` and
`download_status_event` fixtures, which are mirrored in `AstridTests/DownloadsTests.swift`
and `AstridTests/DownloadsContractTests.swift`. Source was consulted only to
clarify capability computation (`internal/downloads/policy.go`).

Every download request sends the stable per-installation
`X-Silo-Device-Id` (`PlaybackDeviceIdentity`), `X-Profile-Id` and the profile
token when required, so all rows are managed device entries. React sends
identifiers and menu choices over the typed bridge; it never calls Silo.

### Operations

| Purpose | Operation |
| --- | --- |
| Capability | `getDownloadCapability` `GET /api/v2/capabilities/downloads` |
| Registry | `listDownloads` `GET /api/v2/downloads`; `createDownloads` `POST /api/v2/downloads` |
| Lifecycle | `reportDownloadStatus` `PATCH /api/v2/downloads/{id}`; `deleteDownload` `DELETE /api/v2/downloads/{id}`; `prepareDownloadAgain` `POST /api/v2/downloads/{id}/prepare`; explicit quality replacement via `createDownloads` with `expected_revision` + `expected_download_id` |
| Offline bundle | `getDownloadManifest` `GET /api/v2/downloads/{id}/manifest`; `getDownloadArtwork` and `getDownloadSubtitle` assets |
| Bytes | `downloadFile` `GET /api/v2/downloads/{id}/file` with HTTP Range resume |
| Series monitors | `listDownloadSubscriptions`, `getDownloadSubscription`, `createDownloadSubscription`, `updateDownloadSubscription`, `deleteDownloadSubscription`, `syncDownloadSubscription` |
| Offline progress | `syncProgress` `POST /api/v2/sync/progress` |

Creation is non-retryable. A single managed request sends `expected_revision: 0`
and device `caps`; series/season requests send `series: true`, a stable
`batch_id`, optional `season_number` (0 is Specials) and follow every bounded
page with `cursor`. An uncertain create is reconciled from the registry, never
replayed. Changing an existing download's quality sends a managed single-item
request with the positive revision and exact `expected_download_id`: Silo
replaces/revives that registry entry in place (same download id, new
revision/quality) without counting toward the period quota. Astrid offers only
the server's `quality_presets` filtered by the acting profile and the item's
catalog source resolution, excludes the currently downloaded quality, and
shows the current quality plus estimated sizes for alternatives.

### Download limits

Create, prepare and file requests can answer `429` with `Retry-After` (30
seconds for the concurrent cap, 3600 for the period quota). `DownloadRateLimit`
recognises the status and header alone, because a proxy may send plain text.
The refused operation is saved as a `DownloadWaitRecord` for its server and
profile and retried only once that time has passed, including after a relaunch
or wake. A refused batch keeps its `batch_id` and cursor, so accepted pages are
not sent again. The wait is removed before the request is retried, so a lost
response is reconciled from the registry and never replayed.

A refusal leaves partial bytes untouched. Resumes send `Range`, with `If-Range`
when the first response supplied a strong `ETag` or `Last-Modified`.

Astrid uses managed downloads only. It does not use direct-download links,
ephemeral registrations or `HEAD` probes.

### Who decides what

`DownloadPolicy` (`Astrid/Features/Downloads/`) is the only code that interprets
the capability for a profile and an item. `DownloadCapabilityModel` holds the
answer for one server, account and profile. `DownloadManager` holds the local
library and acts on those decisions. Silo authorises every create, file,
manifest and asset request again, and its refusal is final.

A missing member, an undocumented `state`, a failed read and an unread
capability all refuse. A failed re-read also withdraws an earlier yes.

| Silo says | Astrid's reason |
| --- | --- |
| `state` `disabled` or `not_configured`, or `enabled` not true | `serverDisabled` |
| `allowed` not true (includes demo mode), `download_allowed` false, or no `quality_presets` | `accountNotAllowed` |
| `state` `unsupported`, or `404`/`501` for the document | `unsupported` |
| Any other failure, or an undocumented `state` | `error` |
| Not read yet, or the item's facts are missing | `unknown` |
| No `bounded_creation` or `file_delivery`; for batches, no `season_download` | `operationUnavailable` |
| Not a movie, episode, season or series | `mediaNotSupported` |
| No file this profile can open | `noFile` |
| Every offered quality is above the profile's playback ceiling | `qualityUnavailable` |

### What can be requested

| Download | `createDownloads` names | Needs |
| --- | --- | --- |
| Movie | `content_id` | creation and delivery |
| Episode | series `content_id`, `episode_id` | creation and delivery |
| Season | series `content_id`, `series: true`, `season_number` (0 is Specials) | also `season_download` |
| Series | `content_id`, `series: true` | also `season_download` |

Offer only `quality_presets`, in order. `quality_options` supplies label limits,
which vary with the server's 4K setting and the account's quality ceiling.
Silo never upscales a source: a preset's `max_height` is only its tallest
possible output, so the eligibility payload also carries `qualityChoices` with
each server preset in order and whether it is available. Presets above the
profile's playback ceiling (`playbackCeiling`), above a single title's highest
readable source resolution (`sourceResolution`), or beyond `original` for a
batch without `bulk_quality` (`batchQuality`) stay in the eligibility payload
with their reason, are omitted from the download dialog, and are never sent.
The capability's quality list is likewise capped by the profile ceiling.
Batches are original only without `bulk_quality`, and accept a version only with
`batch_version`. There is no operation for an arbitrary selection of titles.
Series monitors need `series_monitoring`, both subscription flags, a mode from
`monitoring_modes`, and a quality only when `monitor_quality` allows it. The
title options menu presents the modes in a nested submenu that explains what
monitoring does; the hosted UI words movie and show actions with the profile's
library names from the Home payload and falls back to generic wording.

For [Silo's subscription contract](https://github.com/Silo-Server/silo-server/blob/878cd81c9c73fa17494292ac6c96f02f61e74619/docs/downloads-api.md#83-list-get-update-delete),
`GET /api/v2/downloads/subscriptions/{id}` returns one `DownloadSubscription`
without pagination (see the `download_subscription` fixture). Astrid reads it
before each PATCH or DELETE and sends its quoted `etag` in `If-Match`.
Silo can assign the first `latest_season` target during sync without changing
`updated_at`. Only that change with otherwise identical settings can advance
a pending edit or deletion. Other changes require another user action.
A sync keeps its starting validator across pages, including empty pages.
On sync conflict (409) or stale mutation (412), Astrid rereads the monitor
without replaying the request. Silo owns season selection and deduplication.

### Local library and transfers

`OfflineDownloadStore` keeps media, `manifest.json`, artwork and subtitle
assets under `Application Support/Astrid/Downloads/<profile-key>/<download-key>/`.
The root is resolved through `FileManager`'s application-support API (within
the app's sandbox container), never a hard-coded absolute path and never a
cache or user Downloads folder. The directory
keys are stable hashes so server ids cannot escape the folder or collide, while
the media file itself uses a Finder-friendly name derived from the manifest:
`Heat (1995).mkv` for movies and `Severance - S01E02 - Half Loop.mkv` for
episodes, with path separators and control characters removed. The app's
sandbox includes `com.apple.security.files.downloads.read-write` so this folder
is readable and writable. On first local load, directories from the earlier
earlier `~/Downloads/Astrid` default and hidden
`Application Support/Astrid/OfflineDownloads` layout are moved into the
new folder when present; a supposedly ready row whose media file is missing is
marked `.missing` so sync never automatically transfers it again. Files and
folders placed under the managed root that are not
recognised as a managed profile/download directory are ignored: they never
appear in the library, are excluded from reported storage usage, and are never
deleted by sync, reconciliation or download removal. SwiftData schema V8
records the download row, queued offline progress, mirrored series monitors,
the persisted queue priority table, the app-wide download storage preference
(its chosen path and security-scoped bookmark) and any explicit quality
replacement state.

`DownloadManager` reconciles the full registry (every page) on Home open,
foreground, reconnect, realtime reconnect and Downloads page open, and while a
row is `preparing`. For each row:

- A new `revision` removes the stale local copy and re-fetches it.
- `ready` rows fetch the manifest, cache artwork and subtitles, then stream
  `GET /downloads/{id}/file` into a partial file, resuming with `Range` from the
  bytes already held. `200` restarts, `206` verifies the range start.
- The expected byte count from the manifest is verified before the file is moved
  into place and reported `downloading` then `completed` with the row revision.
  A row is never marked playable until the media file is finalized and available.
- Transfers are limited to two concurrent FIFO slots, with the remaining queue
  persisted in SwiftData. Pausing cancels the active URLSession task while
  keeping partial bytes and the row `.paused`; sync never unpauses it. Resume
  continues with `Range` from the partial file. On reload, unfinished
  `.downloading` rows return to `.waiting`, partial byte counts are restored
  from disk, a finalized media file left by an interrupted run is recovered
  when its size matches the manifest. A playable file that disappeared becomes
  `.missing` (not `.failed`) and sync/reload/wake/restart preserve that state
  without scheduling a transfer or reporting interrupted progress; size or
  content mismatches become `.failed` as damaged. A missing file that reappears
  intact is restored to `.ready`, and rows persisted by older builds as failed
  missing files are reclassified as `.missing` on reconciliation. Integrity
  hashes are cached against file size/modification date so repeated reloads do
  not re-read unchanged media; reconciliation uses cheap existence/size checks
  and only runs on lifecycle events rather than a polling timer. Abandoned
  partial files are removed once a local copy is ready.
- `.missing` is distinct from an unavailable storage location: while a custom
  volume is detached, repair is skipped and playable records keep `.ready` /
  `isPlayable: true`; once the volume returns they reconcile normally. An
  explicit user action re-downloads missing media from the existing server
  download row (`downloads.retry` for the Downloads page, or the normal
  `downloads.create` action, which reuses the row when quality matches and
  replaces it otherwise). Normal sync never revives `.missing` records.
- Transfer speed is sampled at most every 0.2s and smoothed in native state;
  each downloading record exposes `bytesPerSecond` and
  `estimatedSecondsRemaining`. The library also exposes `availableDiskBytes`.
  Before transferring, the manager checks free space against the remaining
  bytes plus a bounded safety margin and fails with a disk-space explanation
  instead of starting a doomed transfer; ENOSPC write errors map to the same
  message. The library's active percent drives a subtle sidebar progress ring
  and the macOS Dock progress indicator when playback is not active. Clicking
  the sidebar ring opens a compact monitoring popover fed directly by the
  authoritative library snapshot: it shows active/queued/paused counts, media
  and episode titles, per-item status/progress/percentage and a View Downloads
  action. It reuses the server activity popover structure and dismisses on
  outside press, Escape or trigger toggle without introducing separate download
  state.
- `409 prepared_file_expired` calls `POST /downloads/{id}/prepare` and waits for
  `ready`; other `409`s re-read the registry. Transient transfer failures
  (network loss, `408`/`429`, `5xx` except `501`, incomplete or invalid ranges)
  retry briefly in place, then schedule automatic retries with exponential
  backoff from 5s to 60s; the pending retry is exposed as `retrying` and is
  cancelled by delete, revocation, a new revision or a manual retry. Existing
  partial files resume with `Range` on each attempt.
- A single movie or episode that already has a local row (ready, active,
  failed or awaiting removal) is refused by the native manager before creating
  another server row; the title UI replaces the action with its offline or
  progress state. A `.missing` row is the explicit exception: the normal
  download action is offered again, retries the existing server row when the
  chosen quality matches, and otherwise replaces the stale row before creating
  the new download. Batch season/series requests still let Silo keep existing
  rows and retry matching missing rows explicitly.
- `revoked` rows remove local files and confirm with `DELETE` when
  `revoked_removes_local` is true; otherwise the local copy stays playable.
  Unreachable deletes stay as local tombstones until the next sync. Rows that
  disappear from the registry keep playable files marked `orphaned`.
  On reconnect and wake, queued downloads resume after the complete listing.
  A page naming another device invalidates the listing. After a
  [movie merge](https://github.com/Silo-Server/silo-server/blob/878cd81c9c73fa17494292ac6c96f02f61e74619/docs/downloads-api.md#93-robustness-rules),
  Astrid updates an orphan’s content ID only when cached movie manifests share
  a provider ID in `stable_identity`, agree on all shared providers and identify
  one surviving content ID. Each copy keeps its own files and download ID.
- A realtime `download` event on `user_state` triggers a registry re-read.
- Progress from local playback is queued per item in `OfflineProgressRecord` and
  reconciled with `syncProgress` when the server is reachable; the latest local
  position is also the offline resume point. Each `ProgressSyncInputBody`
  carries up to 100 events for one server and profile. Match each
  `ProgressSyncBatchResult` entry by request index and media ID, then verify
  the stored row, queue time and sample still match. Success and the embedded
  404 `Catalog item not found.` both stop uploads for that event. Keep the
  local position in both cases. Leave transient and ambiguous results pending
  for a later trigger. Never force a rejected write.
  See Silo fb5683f, `docs/downloads-api.md` §7, `ProgressSyncFailure`,
  `BulkItemFailure` and `sync_progress_ok.json`. The mixed failure example
  uses the mapping in `internal/apiv2/progress.go`. Astrid does not use
  progress snapshot bootstrap or profile export/import.
- Each event keeps the `updated_at` of the moment it was watched. When a newer
  position replaces an unsent one that was further along, the row keeps both.
  Silo decides what counts as finished, so Astrid sends the further event first
  with its original time, then the newer position in a second batch, because
  `syncProgress` rejects a batch that names a title twice. A finish from
  another device that arrives late is handled by Silo from
  [#6615](https://github.com/Silo-Server/silo-server/pull/6615): it marks the
  title watched, keeps the newer resume point and never adds a history entry.
  Audiobooks and multipart titles still ignore a late finish.
- `downloads.pause` and `downloads.resume` drive the paused state;
  `downloads.pauseAll` / `downloads.resumeAll` pause or resume the whole
  queue while preserving the two-transfer concurrency cap, and
  `downloads.prioritize` moves a waiting row to the front. Queue priority is
  persisted in the V6 `DownloadQueuePriorityRecord` table so it survives
  relaunch; `downloads.library` entries carry a one-based `queuePosition` for
  waiting rows. `downloads.deleteAll` removes every local directory and
  queues or confirms the server deletions through the same tombstone path as
  a single delete. Deleting distinguishes removing the local file/download
  entry from the Silo library title itself in its confirmation copy, and the
  native manager only calls `DELETE /downloads/{id}` — never a library or
  media-item delete. The local store also enforces path containment before
  removing a download directory.
- Ordinary download progress notifications are throttled to at most twice a
  second and only notify on state/size changes; offline playback progress
  updates the managed SwiftData row in memory, persists/flushes at most twice
  a second, sends a final sample immediately on stop, and never clears a
  pending newer position when an older flush acknowledges. Connectivity
  return, foreground, wake and sync drain the queue. Playback progress is
  isolated by server URL and profile ID.
- Media integrity is verified against the manifest's expected byte count and,
  when the manifest carries a recognizable SHA-256 value (64 hex characters,
  optional `sha256:`/`sha-256:`/`sha256=` prefix), a streaming SHA-256 hash
  before finalization and on reload (cached against file size/modification
  date so unchanged media is not re-read on every refresh). Opaque scanner
  hash formats are not mistaken for SHA-256. Missing files are marked
  `.missing` and never auto-replayed; same-size-corrupt files are marked
  failed rather than played. Offline playback exposes the manifest's audio track list
  and preserves `selected_audio_track_index`; cached subtitles are only offered
  when their file exists and matches a supplied `file_size`, and a cached
  playable media file whose size changed after load is rejected.
- Sleep/wake and network changes are handled by a profile-scoped lifecycle
  observer: sleep persists and queues progress; wake brings pending automatic
  retries forward, repairs local rows, restarts queued transfers and refreshes
  both capability and registry; `NWPathMonitor` triggers a refresh only when
  the path transitions from unsatisfied to satisfied. App termination saves
  state before exit, leaving partial files for the next launch's recovery.
- Transfers and quality changes wait on a personal hotspot or in Low Data Mode
  (`NWPath.isExpensive`, `isConstrained`) and keep their partial files. Running
  ones stop when the network becomes limited. A Settings switch allows them.
- Notifications are off until the viewer turns them on in Settings, which is
  when macOS asks for permission. One is sent when the last running transfer
  ends while another app is in front. It counts downloads without naming them.
  Astrid sends it itself, and Silo's push registration is not used.
- `DownloadActivity` stops macOS napping Astrid while a transfer runs. A
  plugged-in Mac also stays awake until transfers finish. On battery it may
  still sleep, and the wake steps above pick them up.
- Each profile's download folder is excluded from Time Machine, since Silo
  still has the files. A folder the viewer chose is never marked itself.
- Download controls keep fixed icon/action footprints with reduced-motion CSS
  fallbacks, focus-visible outlines, aria-busy/progress labels, keyboard-
  reachable priority and global queue controls, and per-state accessibility
  text including queue positions. Partial seasons show `downloaded of total`
  in the season card and title badge; the download dialog shows an estimated
  storage line only when runtime and bitrate make it reliable. The dialog keeps
  its title/details header and action footer fixed, scrolls only the option
  list inside a bounded height, loads its poster through the native artwork
  scheme with a fallback if it fails, and replaces the old save-folder line
  with the available-sizes note.
- Download quality is driven by Silo's authoritative `quality_presets` and
  `quality_options` for the acting profile. Episode listings now retain each
  readable file's resolution, and batch (season/series) eligibility aggregates
  those facts: a preset above the least-capable episode's readable height is
  reported unavailable with `sourceResolution`, and an original whose lowest
  readable version in any episode exceeds the profile ceiling is withheld with
  `playbackCeiling`. Episodes with mixed 4K/1080p files therefore offer only
  the qualities every selected episode can reach instead of blindly offering
  4K; single episode detail pages continue to use their own versions, and
  Silo remains the final create-time authority. The download dialog omits
  unavailable presets entirely and shows “Showing all available download
  sizes.”
- Silo returns `429 rate_limited` with problem detail
  `concurrent download limit reached` or `download period limit reached`
  (verified in Silo's `QuantityLimiter`). Error mapping now inspects that
  detail and the operation: create/transfer operations get distinct actionable
  concurrency vs period-limit copy, while registry/subscription reads get a
  generic busy message instead of falsely claiming a download quota was hit.
  Duplicate in-flight create requests for the same target/quality are rejected
  before a second request is sent. Because Silo explicitly documents creation
  as non-retryable (no durable receipt), Astrid does not auto-replay a refused
  create; transfers keep their bounded transient retry and queue scheduling.
  Concurrent server preparation slots are separate from Astrid's local
  two-transfer cap and are not exposed in the capability document.
- Optional Silo capabilities evaluated: configurable download quality already
  follows the server's profile-scoped presets (and `monitor_quality` when
  creating/updating a monitor); automatic removal of watched episodes
  (`delete_watched`) and storage caps are real Silo subscription fields carried
  by the native bridge/model but stay at the safe default `false`/unlimited in
  the current monitor creation flow rather than adding a new settings surface.
  Smart Downloads has no dedicated Silo capability beyond series monitors, so
  no client-invented smart-download predicate was added.
- The Downloads page splits active transfers from completed local copies,
  groups episodes by series and season, shows per-record speed/size/ETA and
  state-specific controls, keeps bulk selection inside the expanded group, and
  falls back to a local-only banner with playable downloads when the server is
  unreachable. Completed downloads can be filtered by media type (movies or
  series); Silo's registry and manifests carry no library membership, so a
  library-name filter is not fabricated. The page shows one progress indicator
  per transfer, hides the aggregate bar when it would merely repeat a single
  transfer, shows local completion dates when available, uses a minimal empty
  state, and does not show storage-location or disk-space details. Settings ▸
  Downloads owns total storage, available disk space, the download folder,
  per-title/per-episode sizes, individual removal and remove-all.
- Settings ▸ Downloads changes the library folder with the native macOS folder
  picker (`downloads.chooseDirectory`). Choosing a folder with existing managed
  downloads offers to move them; `downloads.setDirectory` copies only
  recognized `profile-…/dl-…` directories to a staging area, verifies every
  file, moves them into place and only then saves the new security-scoped
  bookmark and preference, keeping the old folder authoritative on any failure.
  Selecting an overlapping folder or a destination with conflicting content
  fails without touching the source or preference; unrelated files in either
  folder are preserved. `downloadDirectory` and `migration` progress/errors
  arrive in `downloads.library`/`downloads.libraryChanged`, and settings shows
  progress while active transfers block a move. On relaunch the bookmark
  resolves the chosen folder and every record still derives its path from the
  same relative profile/download keys, so persisted references stay accurate.
- The default folder is `Application Support/Astrid/Downloads`; Settings offers
  **Reset to Default** for a custom folder. Resetting clears the persisted
  custom path/bookmark and migrates existing downloads into the default folder
  after confirmation, keeping metadata and file references intact. Existing
  managed downloads from the former `~/Downloads/Astrid` and hidden
  `Application Support/Astrid/OfflineDownloads` roots are moved into the
  default root on load when the target does not already hold them; unknown
  files are preserved and the legacy Downloads entitlement is retained only
  for that one-time read.
- A custom folder on an external volume is resolved through its security-scoped
  bookmark on launch, mount/unmount notifications and wake. If the folder is
  missing or unwritable, Astrid reports `storageAvailable: false` with
  `storageIssue` in `downloads.library`, leaves existing records and playback
  availability untouched instead of repairing them as damaged, skips new
  transfers, and recovers automatically when the volume returns. Folder
  changes are refused while the current folder is unavailable and has
  downloads so the app never loses track of files on a detached drive.
  Migration preflights destination capacity, cleans stale hidden staging
  folders from interrupted attempts, skips already-verified copies, verifies
  every file before switching the preference and only deletes the old copies
  after the new preference saves; failures (conflicting content, insufficient
  space, permissions) leave the old folder authoritative.
- Download settings provides **Show in Finder** for the current download
  folder (`downloads.revealDirectory`) using the supplied macOS Finder
  iconography, and all existing download/title reveal actions use the same
  Finder glyph. Unavailable storage disables reveal and shows the native
  storage issue.
- Explicit quality replacement is implemented natively (`downloads.qualityOptions`,
  `downloads.changeQuality`, `downloads.cancelQualityChange`). The original
  `OfflineDownloadRecord` and its media/manifest/artwork stay untouched while
  Silo replaces the server entry and Astrid downloads the new revision into a
  hidden `.astrid-replacements/staging-…` directory. Only after the new media
  passes byte-count/hash verification are the directories swapped, the record
  metadata/revision updated and the superseded files deleted. Any failure
  (server preparation failure, 409 conflict, transfer/hash failure, insufficient
  disk space) or user cancellation removes staging and keeps the original
  playable copy and its quality. Replacement state persists in its own SwiftData
  model; a failed/cancelled guard prevents later registry syncs from clobbering
  the original copy or starting another transfer, while still allowing an
  explicit retry. Progress is exposed on each library record as `replacement`
  and completion/failure/cancellation emits `downloads.qualityOutcome` for the
  global toast. Movies, individual episodes and uniform completed show/season
  groups are supported; groups apply the validated choice to each episode and
  cancel already-started replacements if a later one is refused. Settings and
  storage migration are blocked while a replacement is active.
- Playback prefers a valid local download on movie and episode pages (and on a
  series page when its next playable episode is downloaded, plus episode-list
  rows and the Downloads page). The primary action reads “Play Download” when
  it plays local media and “Play” for ordinary server playback; the title menu
  offers “Play from server” as the explicit alternative, without a duplicate
  “Play offline” entry. Download completion is shown by the download control's
  accent check mark and concise “Downloaded” tooltip with hover/focus feedback
  rather than a separate detail-page badge or “Available offline” text above
  Play. Downloaded episodes also offer “Play from server” in their ellipsis
  menu as the explicit source override, disabled while the server is
  unreachable; the choice is carried through `downloads.play` and resolved
  natively. “Show in Finder” replaces “Open in Finder”, and contextual menus no
  longer repeat playback actions already offered by the primary button.
- Playback source resolution is centralised natively in
  `PlaybackSourceResolver`: media identities from Continue Watching, the Dock,
  title Play and downloads resolve to a validated local copy first and fall
  back to Silo only when no local copy exists; an explicit server source
  overrides that default. Previous/next and automatic continuation resolve
  each target episode's source independently, so mixed downloaded/streamed
  seasons transition without changing the current source's playback workflow.
  Downloaded and streamed playback share the local `OfflineProgressRecord`:
  streamed progress mirrors into it, a pending local position is not lost when
  the server has no resume point, and an offline stop waits briefly for its
  final progress reconciliation before refreshing Continue Watching and watched
  state. While offline, episode navigation, the Next Up card, automatic next
  and cached continuation/prompt/skip/time settings use downloaded episode
  metadata without requiring the server; a missing target reports a notice
  without interrupting valid local playback.
- Offline readiness keeps downloaded media self-contained. Cached poster and
  backdrop files are threaded into downloaded playback requests and the native
  artwork pipeline reads trusted local file URLs without URLSession; raw
  artwork references from Silo or the web UI still reject the file scheme, and
  decoded server metadata refuses local-file artwork. Downloaded manifests keep
  their `selected_audio_track_index` in the offline plan/start request, and
  local episode listings expose cached overview, runtime and artwork for Next
  Up and episode navigation.
- Media identity lookup also consults the manifest's `episode_id` when an
  older local row has no `episode_id` on the SwiftData record. The offline
  interruption payload offers **Open Downloads** only when the media file
  still exists on available storage, not merely when a playable row is
  persisted.
- While the server is known unavailable, downloads issue no registry,
  subscription, transfer, capability or `syncProgress` requests: pending
  progress stays locally persisted and flushes when connectivity returns;
  foreground/wake hooks reload the local library only. The realtime events
  reconnect loop is paused during an outage and restarted on restoration, and
  offline launch skips server-only subtitle/language refresh work while still
  creating the local download manager.

### Offline playback

A completed download plays natively from its local file. `OfflinePlaybackBuilder`
constructs a playback plan from the stored manifest (local media URL, template
duration, cached subtitle sidecars); `OfflinePlaybackTransport` supplies no
server playback session, reads subtitle files from disk and queues progress
samples instead of calling the playback API. Selection of cached subtitles is
applied locally without a replan. Downloads stays available in the sidebar
during an outage, even when the profile normally hides it.

Offline subtitle behaviour follows the `OfflineManifest` v3 layout:

- External subtitles (`external:N` fetch refs) and stored/downloaded subtitles
  (`downloaded:N`) are listed in the manifest and cached beside the media by
  the normal download asset fetch. Embedded ASS/SSA/PGS tracks in prepared
  remux/transcode artifacts are listed as `embedded:N` sidecars and cached the
  same way. The offline inventory classifies each track from its fetch ref
  (external, embedded, downloaded) instead of treating every non-external
  manifest row as downloaded; cached files missing on disk or mismatching their
  manifest `file_size` are omitted, and a failed artwork/subtitle asset fetch
  no longer fails an otherwise usable media download.
- Embedded subtitle streams physically inside the downloaded file — including
  embedded plain-text timed text in prepared MP4s and embedded tracks in an
  original direct download — are not separately listed as `subtitles[]` entries.
  `OfflineSubtitleProbe` runs AetherEngine's local-file probe (no network) on
  the downloaded media and adds those tracks to the offline subtitle inventory
  as natively selectable embedded tracks; AVFoundation fallback selects the
  matching legible media option by language, forced disposition and title. If
  probing fails, only the manifest's cached sidecars are offered and playback
  continues normally.
- The last effective subtitle preferences from Silo (preferred and fallback languages, mode, forced
  subtitle setting, appearance/brightness and `player.subtitle_sync_ms`) are
  cached per server URL and profile after successful effective-settings reads,
  including the read after a Settings change. Offline playback reconstructs the sparse effective-settings document,
  includes the manifest's audio track selector/language for forced-caption
  matching, and applies the cached initial subtitle preference and appearance
  locally. With no cached preferences, playback starts with no auto-selected
  track; every available local track remains selectable.
- Offline playback refuses server-only subtitle operations before any request:
  **Browse Subtitles…** is hidden from the subtitle menu, the browser factory
  returns nil, and provider availability, search, retrieval and upload guards
  return without touching the network client. `OfflinePlaybackTransport` reads
  only local `file://` subtitle URLs and rejects any remote artifact URL. Manual
  subtitle selection and delay changes stay local (the persisted per-item delay
  still applies) and never try to write a series subtitle preference offline.
- A locally cached subtitle that fails to decode reports a subtitle notice
  without interrupting playback; an embedded track that the local engine cannot
  activate is ignored rather than failing the media load. ASS fonts bundled by
  Silo for styled server sidecars are not cached in the manifest, and embedded
  ASS/SSA/PGS played directly from an original file relies on the local engine
  rather than server-extracted styled sidecars. Per-item/series subtitle-track
  signatures and manual choices made offline are not persisted locally for the
  next session; the profile's cached language/mode/forced settings are.

The hosted UI reads the local library with `downloads.library` and listens to
`downloads.libraryChanged` to mark movies, episodes and series as available
offline and to offer a choice between streaming from the server and playing
the downloaded copy. `downloads.play` only accepts a playable local row, and plays its local copy by
default; an explicit `source: "server"` asks native Swift to stream the same
item through the ordinary server playback path (including the shared resume
prompt) while the server is reachable;
`downloads.reveal` reveals the verified local media file in Finder with
`NSWorkspace.shared.activateFileViewerSelecting`; `downloads.artwork` returns
cached local artwork as a base64 data URL. Only playable local files can be
revealed; server-side preparing rows stay labeled as on Silo rather than on
this Mac.

### Limitations and contract gaps

- The capability is per profile, not per title. When the profile's
  `max_playback_quality` and a single item's readable version resolutions are
  known, the eligibility payload marks choices above either limit with a
  `playbackCeiling` or `sourceResolution` reason (an original whose every
  readable version exceeds the ceiling is `qualityUnavailable`), and the
  download dialog omits those impossible choices, showing only available
  sizes and the note “Showing all available download sizes.” Episode rows,
  seasons and series do not carry per-episode source resolutions in the list
  response, so those targets depend on the profile ceiling and Silo's
  create-time check; batch selection is resolved per episode by Silo.
- The disk-space check is a preflight estimate using the manifest byte count
  plus a bounded margin, not a filesystem quota reservation; concurrent
  transfers can still race for the same free space. Transfers are foreground
  URLSession tasks and do not continue while Astrid is not running. ETA values
  are smoothed estimates from observed bytes and may fluctuate on variable
  networks. Integrity verification checks the manifest's expected byte count
  and only verifies content hashes when the manifest supplies a recognizable
  SHA-256; opaque scanner hash values cannot be verified locally, and a file
  changed on disk with the same size is caught on reload only when a SHA-256
  hash is available.
- Silo sends ordinary clients no event when an administrator changes
  server-wide download settings or capability. Astrid re-reads the capability
  on open, foreground, reconnect, socket reconnect, Downloads page open and
  events, and at most every 15 seconds while library sync is active; a change
  made elsewhere can still take up to that bounded interval to appear.
- Whole-series downloads have no capability flag of their own in the contract,
  so they follow `season_download` rather than inventing one.
- Background transfer is a foreground app `URLSession`; partial files survive
  quitting and resume on the next launch, but transfers do not continue while
  Astrid is not running.
- The contract exposes no server-side cross-device download visibility for
  users. Administrator download management is not part of this client.

## 11e. Collections

The Collections destination is backed entirely by Silo's documented v2 collections
contract (`docs/collections-api.md`, `docs/catalog-api.md` and the `Collection*` /
`PersonalCollection*` schemas in `contracts/api/v2/openapi.json`), inspected
2026-12-15 against https://github.com/Silo-Server/silo-server (main at
`b7ecd1dc43a84bf26204f539079a5cdfa07b678f`). Astrid reads and writes personal
collections for the acting profile; server (library) collections are listed and
browsed read-only.

The client lives in `Astrid/Features/Collections/` (`CollectionClient.swift`,
`CollectionModels` files, `CollectionsModel.swift`,
`CollectionEditorModel.swift`, `CollectionDraft.swift`), exposed through the
`collections.*` bridge commands (`WebSessionController+Collections.swift`,
`WebSessionController+CollectionEditor.swift`).

Operations called:

- `getCollectionCapabilities` (`GET /api/v2/collections/capabilities`) gates the
  page: `login_sharing`, `create_description`, `imports` / `import_sources`,
  `artwork`, `item_reorder`, display-filter presets, sort fields and
  `sync_schedule_editable`. A `404`/`501` or an unavailable state reads as a
  friendly "collections unavailable" page.
- `listCollections` (`GET /api/v2/collections`) lists the acting profile's own
  collections in its order followed by other profiles' shared collections,
  grouped by `creator_profile_id` ("Shared with me", labelled with the creator's
  name from the login's profile list).
- `createCollection` (manual or smart; `description` only when
  `create_description` is reported), `getCollection` (strong `ETag`),
  `updateCollection` and `deleteCollection` (both guarded by `If-Match` with the
  record's ETag; a `412 precondition_failed` surfaces as a conflict banner and
  re-reads the current record rather than overwriting).
- Items: `getCollectionItems` / the catalog `source=user_collection` list
  (`listCatalogItems`), `addCollectionItem` (`PUT .../items/{item_id}` at the
  end), `removeCollectionItem`, `getCollectionItemsOrder` (item-order ETag) and
  `reorderCollectionItems`. Manual titles save as they change; other fields wait
  for Save (`updateCollection` sends only the changed members, never
  `poster_source_url` — posters change through `uploadCollectionPoster` /
  `deleteCollectionImage`).
- Smart collections: `query_definition` (`groups` of `{field, op, value}` rules,
  `match`, `library_ids` as integers, `media_scope`, `sort`, `limit`); at least one complete
  rule is required before create/save; `previewCollection`
  (`POST /api/v2/collections/preview`) shows the first 24 matches of the unsaved
  rules.
- Display filter (`display_query_definition`: `watched` / `media` presets) and
  default sort (`sort_config`); `sort_config` clearing sends `{}`.
- Synced lists: `listCollectionTemplates`, `listMyMDBListLists`,
  `listTopMDBListLists`, `searchMDBListLists`, and the three imports
  (`importMDBListCollection`, `importTMDBCollection`, `importTMDBListCollection`)
  gated by `imports` / `import_sources`; `syncCollection` (`POST .../sync`) for
  "Sync now"; `sync_schedule` cadences (`daily`/`weekly`/`monthly`) only when
  `sync_schedule_editable` is true.
- Order and sharing from the list: `getCollectionOrder` /
  `reorderCollections` (profile order under `If-Match`), and the list card's
  share switch reads the record for its ETag then sends `is_shared` through
  `updateCollection`.
- Server collections: `listServerCollections` (grouped by library) and the
  library page's existing `getLibraryCollections` tab; a server collection's
  page lists its titles through `listCatalogItems` with
  `source=library_collection`. Silo [filters watched titles](https://github.com/Silo-Server/silo-server/blob/189807ced97a126e013d518b29c7524f2a819609/docs/catalog-api.md#server-collections-that-hide-watched-titles)
  per profile when configured by the administrator. Use the returned cards,
  counts and order unchanged, including short smart collections. Only Silo
  decides when a series is fully watched. After watch changes, discard the
  server collection pages and counts while retaining personal drafts.
  Astrid follows `page.next_cursor` on the catalog route even across empty
  pages. It does not call `getLibraryCollectionItems` or require a viewer flag.
- Episodes on a collection page and in its editor show `series_title` with the
  number and title underneath, by the `CatalogCard` rule. Library collections
  need a server with silo-server#5415 to name the series.
- Title page "Also in": `listCatalogItemCollections`
  (`GET /api/v2/catalog/items/{id}/collections`), with `preview_items` shown
  when one collection holds the title. Home rows of collections
  (`section_type: collection_posters`) already arrive in the Home layout's
  `collections` and open the collection's page.
- Title search for adding members uses the viewer-scoped catalog list
  (`listCatalogItems` with `q`); the personal item route is the access check.

Known contract notes: personal collection groups are removed (`groups: false`);
`group_id` is never sent. `poster_url` on a collection list read is a
short-lived presigned URL (a collage when `poster_is_collage` is true);
`getCollection`/`updateCollection` carry no `poster_url`. The ETag of a
response is captured from the HTTP `ETag` header (`SiloDiagnosticHTTPResponse`).
There is no documented personal-collection "Home rows" editor in the v2 API
for profiles; Astrid does not add or reorder a profile's Home rows. Server
(library) collection administration stays in Silo's admin (opened in the
external browser).

## 11f. Acting administrator and server activity

Silo's admin surface follows one client-side policy, defined once by its web
client as `isActingAdmin(user, profile)` (`web/src/lib/permissions.ts`, applied
through `web/src/hooks/useIsActingAdmin.ts`): admin powers belong to the
administrator account **on the household's primary profile only**. Every other
profile on an admin's account (a kid's profile, a secondary adult) is a
regular viewer. With no profile selected the account keeps admin powers, as
the server does while no profile on the account has a PIN or an access limit.

The server enforces the same rule with its `acting_admin` operation class
(`docs/architecture/api-contract.md`): an `acting_admin` route refuses a
non-primary declared profile with `403 permission_denied`, a PIN-locked
primary profile needs its `X-Profile-Token`, and a profile-less session keeps
admin powers only while the household has no PIN or access limit. The web
client uses the policy to gate the sidebar's Admin entry, the server activity
indicator (`Layout.tsx`, `ServerActivity.tsx`), the `/admin/*` routes
(`RequireAdmin`) and the admin bypass of `hasPermission` for
`metadata_curation`; the primary-profile-or-admin routes (`RequirePrimaryOrAdmin`)
gate account settings, signed-in sessions and profile management.

**Account access.** A role change makes Silo refuse the access token with
`token_refresh_required`; renewing the session also reads `getAccountMe`. A
changed permission or access group does not, so Astrid reads `getAccountMe` and
`listProfiles` after every renewal or reconnect and after an outage. Admin and metadata
actions follow the answer.

Astrid mirrors this policy in both presentations and in its bridge so no
admin option is shown where the server would refuse it, and nothing about
admin-only activity leaks:

- Swift: `SignedInAccount.isActingAdministrator(profile:)` (the admin role and
  the selected profile's `is_primary`).
- Bridge: `WebSessionController.isActingAdministrator` (admin role and the
  selected Home profile's `isPrimary`). `admin.activity` answers
  `available: false` without asking the server for anyone else; `system.openAdmin`
  refuses a caller who is not the acting administrator. The app-state snapshot's
  `profile` carries `isPrimary` so the frontend can apply the same policy.
- Events: for the acting administrator the events socket also carries `sessions`
  and `jobs` (`AdminRealtimeEvents`). They are cues, never state, because a
  session event need not carry its row and a job event has another shape than
  `AdminJob`. `admin.activityChanged` tells the activity button to read
  `admin.activity` again, with a two-minute timer in case an event is lost. A
  metadata refresh reads its job when the job ends, no sooner than `Retry-After`
  while it only progresses, and after a minute without an event. While either
  channel is down, or for an account without them, both poll as before.
- Frontend: `Frontend/src/utils/actingAdmin.ts` exports `isActingAdmin(account,
  profile)`; `HomeShell` gates the server activity button and the "Admin panel"
  account-menu item on it, `ServerActivityButton` hides itself and stops
  polling when the server answers `available: false`. The entire Settings
  Server section requires the admin role, a primary profile and server details
  from the bridge. Swift omits those details unless the settings model and
  primary profile match the current acting administrator.

The Server links open in the default browser via `system.openExternal`, using
the saved base URL including its reverse-proxy prefix. Silo's `SystemInfoLinks`
defines `openapi` as the document path `/api/v2/openapi.json` and `capabilities`
as a prefix for per-domain routes. For browsing those routes Astrid links to
Silo's bundled API viewer at `/api/v2/docs` (upstream `docs/architecture/api-contract.md`).

Server activity reads (`getAdminPlaybackSummary`, `listAdminPlaybackSessions`, `listAdminJobs`, all
`acting_admin`):

- `getAdminPlaybackSummary`: `GET /api/v2/admin/sessions/summary`, with
  `X-Profile-Id` (the primary profile) and `X-Profile-Token` when the primary
  profile is PIN-locked, and `limit=100` (the largest bounded sample). The
  response is `{count, items}`: `count` is every live playback observation on
  the server in the sample's snapshot, `items` the most recently started
  observations (at most `limit`), each `{user_id, media_title, media_type,
  series_title?, season_number?, episode_number?, is_paused}`. It is not
  paginated and the summary carries no session id, profile id, client or file
  fields. The endpoint's loader reads `playback_sessions_sync` plus live
  lifecycle rows, so its answer lags a start/stop by the server's
  synchronisation and cleanup delay. Every live session is listed — including
  the administrator's own playback and playback on other profiles of their
  account — matching Silo's web activity indicator, which lists every observed
  session.
- While the popover is open and the summary reports activity, Astrid also reads
  `GET /api/v2/admin/sessions?limit=100`. The detailed rows replace the sample
  and supply optional `media_item_id` for title navigation (the episode ID for
  episodes) and optional `poster_url` for the title's small poster thumbnail
  (an episode's series poster). The poster path is resolved against the acting
  server so the web view can load it, and the thumbnail shows a skeleton
  placeholder until the artwork arrives. Rows without `media_item_id` and
  summary fallback rows remain read-only and keep the play/pause glyph.
- `listAdminJobs`: `GET /api/v2/admin/jobs?limit=50`; the activity dialog lists
  the non-terminal (`terminal: false`) jobs with their kind and progress.
- All are refused with `403` to a non-acting-administrator; Astrid reads that
  as `available: false` (not an error) and stops polling.

Sources: `web/src/lib/permissions.ts`, `web/src/hooks/useIsActingAdmin.ts`,
`web/src/components/Layout.tsx`, `web/src/components/ServerActivity.tsx`,
`web/src/components/AppSidebar.tsx` and `web/src/api/v2/adminSessions.ts` in
https://github.com/Silo-Server/silo-server; `docs/architecture/api-contract.md`
("Admin powers follow the same household test") and the `getAdminPlaybackSummary`
/ `listAdminJobs` operations and `AdminPlaybackSummaryItem` / `AdminJob`
schemas in `contracts/api/v2/openapi.json` (inspected 2026-12-15). Contract
fixtures: `contracts/api/v2/fixtures/admin_playback_summary.json` (mirrored in
`AstridTests/AdminHeartbeatTests.swift`) and `admin_jobs.json`.

## 11g. Library management: scan and metadata refresh

Each library in the sidebar carries its own management menu (Plex's placement),
offered only to the acting administrator (`isActingAdmin`, §11f). It holds two
separate operations, never substituted for one another:

- **Scan Library Files** — `startLibraryScan`, `POST /api/v2/scan` with body
  `{ "library_id": "<id>" }`. `x-silo-class: acting_admin`, retry-safety
  `non_retryable`, answers `202 Accepted` with
  `{ "status": "accepted", "mode": "library"|"subtree"|"file", "library_id" }`.
  It runs a full library scan (all paths in the library) through the server's
  normal scan target resolution, queue/local dispatch, coalescing and
  cancellation path. It is asynchronous, and Silo exposes no HTTP scan job or
  status resource: scan state is carried by the realtime events socket's
  admin-only `scans` channel (`docs/realtime-api.md`, `docs/scan-api.md`).
  Astrid subscribes to that channel for the acting administrator
  (`Astrid/Features/LibraryAdmin/ScanRealtimeClient.swift`):
  `POST /api/v2/events/ws-ticket` (`createEventsSocketTicket`,
  `{ticket, expires_in, max_connection_seconds, protocol}`) → connect to
  `GET /api/v2/events/ws` offering `silo.events.v2` then
  `silo.ticket.<ticket>` → on the `hello` frame's `available_channels`
  containing `scans`, send `{type:"subscribe", request_id, channels:["scans"]}`
  → the `snapshot` frame lists the active `ScanRun`s and `event` frames
  (`scan.accepted`, `scan.started`, `scan.progress`, `scan.completed`,
  `scan.failed`, `scan.cancelled`) carry one `ScanRun`
  (`{id, library_id, status, error_message?, …}`). `scan.completed`,
  `scan.failed` and `scan.cancelled` clear the scan indicator for that library
  id the moment Silo finishes, fails or cancels its last queued or running scan,
  since a library can have several; a failed scan's
  reason (`error_message`) is reported; the subscription snapshot also restores
  active scans after a socket reconnect. The socket reconnects with backoff
  after a drop; it stops until the session changes when the server offers none
  of the requested channels, when the ticket mint answers 403 or when the
  realtime service is not configured (404/501).
  As a fallback while the socket is unavailable, `listLibraries`
  (`GET /api/v2/libraries`) carries `last_scanned_at`, "when a scan of the
  library last finished" (advanced when a full library scan completes); the
  model captures it before the scan and polls `listLibraries` once per scanning
  library until it advances, never while the socket delivers scan events,
  stopping after 30 minutes or repeated read
  failures so the indicator can never stay up indefinitely. A scan cannot be
  restored after a model reset without a live socket because Silo has no REST
  scan job; the subscription snapshot restores it on the next connect.
  `GET /api/v2/scan/capabilities` (`getScanCapabilities`, `acting_admin`, common
  `Capability` document) is read first: `state` is `available` when a scan
  queue or local ingester exists and `not_configured` otherwise; an older
  server without the document (404/501) still gets the request attempted and
  the server's answer decides. `POST /api/v2/scan/cancel` (`cancelLibraryScans`)
  exists but is not offered in the menu.
- **Refresh Missing Metadata** and **Refresh All Metadata** —
  `refreshLibraryMetadata`, `POST /api/v2/libraries/{id}/refresh-metadata` with
  body `{ "mode": "quick" }` or `{ "mode": "full" }`. `quick` refreshes only
  titles that were never refreshed, lack an overview or artwork, or failed last
  time. `full` refreshes every matched title and rescans titles without provider
  IDs. The names are the ones Silo uses. Neither is a filesystem scan. `x-silo-class: acting_admin`, retry-safety `coalescing`, answers
  `202 Accepted` with the canonical `AdminJob`, `Location:
  /api/v2/library-jobs/{job_id}` and `Retry-After: 5`. Monitoring uses
  `getLibraryJob` (`GET /api/v2/library-jobs/{job_id}`, `profile_scoped`/
  `acting_admin` gate, conditional): the client sends `If-None-Match` with the
  job's `ETag` (a `304` keeps waiting), respects `Retry-After` while the job is
  nonterminal, and treats `terminal` as the finish flag (`succeeded` with
  `refresh_result`, `failed` with `failure`, `canceled`; `canceling` is
  nonterminal). `POST /api/v2/library-jobs/{job_id}/cancel` (`cancelLibraryJob`,
  acting-admin) requests best-effort cancellation. A `409 conflict` means a
  refresh of that library is already queued or running (the per-library refresh
  lock) and is reported as "already in progress", not retried.
- **Restoring active work**: when the library-management state is first read
  (shell start, profile change, returning to the app), `listAdminJobs` filtered
  to `library_refresh` (`GET /api/v2/admin/jobs?kind=library_refresh&limit=50`)
  supplies the retained refresh jobs; each nonterminal job that names its
  library (`library_id` on the `AdminTaskJob` projection, plus `progress`,
  `state`, `terminal`, `library_id` in the request payload and `refresh_result`)
  is adopted and monitored through `getLibraryJob`. A poll that loses the
  server after repeated failures stops showing the indicator and sets the model
  to re-read the job list on the next state read. This is how the indicator
  reflects Silo's actual job information after a server restart or an app
  reconnect, rather than only what this window started.
- **Not** the Autoscan poll: `POST /api/v2/admin/autoscan/trigger`
  (`triggerAdminAutoscan`) is a process-local poll of enabled Autoscan sources,
  not a manual library scan, and is not used. `listAdminAutoscanScans`
  (`GET /api/v2/admin/autoscan/scans`) lists only `trigger = 'autoscan'` runs
  and is not a manual-scan status feed.

Both operations are acting-admin only (the admin role on the household's
primary profile, §11f). Astrid's `LibraryAdminModel` enforces the same policy
locally, never sends a request for a non-acting profile, prevents a duplicate
submission while one is in flight (and a `409` is mapped to "in progress"),
never retries the non-retryable scan automatically, and resets its polling
with the page caches on profile switch or sign-out. A `401` is reported as an
ended session and a `403` as an administrator permission refusal.

### Per-item metadata loading treatment (poster cards)

A poster card shows the loading treatment (faded/desaturated artwork,
decorative `pointer-events: none` rotating glyph; no rotation or transition
under `prefers-reduced-motion`) only when **Silo's own per-item data** says
that item's metadata is still being processed:

- **Signal**: `CatalogItem.status` ("Metadata match state of the item",
  required on every `CatalogItem` card; also on browse/collection/history
  cards). `pending` is the not-yet-processed state a newly discovered item
  carries while the matcher works on it; the item is matched (metadata merged
  and persisted together with `status = "matched"`), `unmatched` or
  `ambiguous`
  once processing reaches its outcome. Astrid decodes it on the card
  (`CatalogCard.status`, bridged as `CatalogCardPayload.status`) and the card
  treats `status == "pending"` as loading. **No blanket overlay is applied from
  library scan/refresh state**: an established `matched` (or `unmatched`/
  `ambiguous`/unknown) item is never treated as loading, only the items Silo
  reports as `pending` are, and each item's state is independent.
- **Session-level realtime connection (origin-independent)**: Astrid keeps one
  persistent events-socket connection per signed-in profile
  (`RealtimeEventsModel`, started as soon as the profile's Home becomes active
  and reset on profile change/sign-out — never started by a scan or refresh
  click). It subscribes to the `catalog` channel (offered to every
  authenticated profile), the acting profile's `user_state` channel
  (Continue Watching refresh after a playback stop, §11q), the `user_settings`
  channel (`user_settings.changed` names a changed key, never its value; an
  open player re-reads its skip intervals, PLAYBACK.md §17.7) and, when the acting
  administrator's connection offers it, the admin-only `scans` channel. Every
  `catalog.item.changed` on that
  channel is handled identically regardless of origin — a scan started in
  Astrid, Silo's scheduler, an external API call or any server-side process —
  and is forwarded through the bridge (native `WebBridgeEvents.catalogItemChanged`
  → frontend `catalog.itemChanged`).
- **Live completion**: a `metadata_updated` change for a `content_id` means
  Silo wrote that item's metadata, so the bridge forwards a `catalog.itemChanged`
  event and the item's per-item loading state clears at once (`ItemProcessing`
  store, keyed by content ID). The per-item state is central (the store plus
  each card's own payload `status`), so a virtualised or re-rendered card always
  reflects the current state; repeated events are idempotent (a set keyed by
  content id), and an event for one item never touches another.
- **Live listings**: every `catalog` event marks the pages it affects as stale,
  and the pages on show are read again in place. See §11g-1.
- **Disconnect/reconnect reconciliation**: the `catalog` channel sends no
  snapshot on reconnect, so each reconnect counts as a change to every library
  (§11g-1) and each card's fresh Silo `status` is the documented current state.
  `scan`-channel state (sidebar) is reconciled from the `scans` snapshot. No
  arbitrary timeout declares metadata processing complete: only Silo's per-item
  `status` leaving `pending` (on a listing re-read) or `catalog.item.changed`
  `metadata_updated` for that item clears it; scan events are never used as
  per-item metadata proof.
- **Limitations**: the `scans` channel is admin-only, so the sidebar's scan
  indicator falls back to the bounded `last_scanned_at` monitor for non-admin
  connections (which only subscribe to `catalog`). Silo has no separate
  per-item "metadata enrichment running" field beyond the match `status`: an
  item is treated as loading only while `status` is `pending`, never inferred
  from a scan being in flight. The library-level operation state (sidebar
  indicator, menu, toasts) is independent and unchanged; manual Scan Library
  Files / Refresh All Metadata keep working as before.

#### 11g-1. Live library updates

Checked 2026-12-26 against Silo Server `189807c`, by reading
`docs/realtime-api.md` ("Catalog item changes", "Access changes", "Close
codes") and by running that server and recording its events.

**Events.** A regular profile never receives `added`, `removed` or
`files_changed`. It learns of a scan's results only from the library events, so
Astrid reads all five (`CatalogChange`):

| Event | Names | Sent to |
| --- | --- | --- |
| `catalog.item.changed` `metadata_updated` | item, usually library | everyone |
| `catalog.item.changed` `added`, `removed`, `files_changed` | item and library | administrators |
| `catalog.library.changed`, `library.changed` | library | everyone, except `library_enabled` and `library_disabled`, which administrators receive |
| `library.item_added` | library | everyone |
| `metadata.updated` | item, usually library | everyone |

Matching gives a new title a new `content_id`, so one added file is announced as
an `added` item, its removal and a second `added` item.

**From event to screen.** `CatalogChangeCoalescer` delivers the first change
after 250 ms, then at most one every 2 seconds, and one every 10 seconds once a
scan has kept sending for three rounds. Each delivery
(`WebSessionController+CatalogSync.swift`) marks the affected cached pages as
stale and emits `catalog.changed` with the library ids. A screen showing one of
those libraries asks for its page with `refresh: true`. Native then reads the
page into a new model, as far down as the viewer has scrolled, and swaps it in
once it is complete. Pages that are not on show are read when they are opened.
A read that fails leaves the page as it was and is tried again at the next
change. A 401, 403 or 404 clears it, because the profile has lost access.

**Sidebar.** `catalog.activity` lists the libraries whose events are still
arriving, and the sidebar shows a spinner beside each for every profile. It
clears once a window passes without an event for that library: 2 seconds, or 10
during a long scan. Reconnects and later re-reads show no spinner. Regular
profiles receive no scan progress, so they see it only once changes arrive.

**Server caches.** Silo rebuilds its cached "Recently Added" rows at most once
every 30 seconds after a scan, and answers the read that starts a rebuild with
the old rows (`internal/sections/resolvedlistcache.go`). Home and library rows
are therefore read again 5, 35 and 40 seconds after events stop. The library
grid is not cached and is right the first time.

**Renewal.** Silo ends each socket after five minutes (`max_connection_seconds`).
Astrid opens a replacement 30 seconds before that, waits for `subscribed`, and
reads the old socket for 2 more seconds before closing it. No event is missed, so
the pages are not read again. Only what Silo sends no event for is: the account,
the household, the download and Live TV capabilities, and progress made on
another client. Silo drops events for a connection that falls behind without
saying so, so every sixth renewal, about half an hour, counts as a reconnect. If
the replacement fails, the old socket runs out and the rules below apply.

**Connection.** `4003` (lifetime),
`4001` and `access_changed` reconnect at once with a new ticket, but not twice
within 10 seconds. `4002` and a rejected ticket (401) wait 30 seconds. Other
closes back off from 1 to 30 seconds with jitter. A connection counts as live
only after `subscribed`. A ping every 20 seconds finds connections that died
without a close. Waking the Mac replaces the socket.
An `error` frame is ignored: Silo keeps the socket open when one channel's
snapshot fails, and closes it itself after a fatal fault.

**Locked profile.** Silo ends a profile's `X-Profile-Token` when that profile's
PIN changes. Any request can then answer `403 profile_verification_required`,
including the ticket for a reconnect. `SiloDiagnostics.send` reports it for every
client. Astrid drops only that profile's token, leaves its pages and opens its
PIN entry. A refusal of an older token is ignored. When Settings changes the
acting profile's own PIN, Astrid calls `verifyProfilePIN` with the new one, so
the viewer is not asked for it again.

**Without events.** A server that refuses or lacks the events service (403, 404
or 501, apart from a locked profile) is not asked again in this session. Astrid then checks for changes when
it becomes active and every five minutes while it is in front.

**Not covered.** Search results, person pages and the Collections page do not
follow catalog events. They are read again when opened. Catalog pages are kept
in memory only; nothing about them is stored in SwiftData.

Sources for the per-item state: `CatalogItem.status`, `CatalogItem` and
`catalog.item.changed` in `contracts/api/v2/openapi.json`;
`docs/realtime-api.md` ("Catalog item changes": `metadata_updated` to every
subscriber, `added`/`removed`/`files_changed` to administrators, 2 s-scale
batching) and `docs/admin-catalog-api.md` (`status` = metadata match state);
`internal/apiv2/catalog_types.go` (`Status` on section and listing cards),
`internal/api/handlers/sections.go` (`Status` copied from the item),
`internal/metadata/service.go` (`item.Status = "matched"` written with the
metadata merge/persist; `pending` set for a newly scanned skeleton),
`internal/notifications/item_changes.go`
(`CatalogItemChange {library_id, content_id, change}`) and
`web/src/components/realtimeCatalogInvalidation.ts` (coalesced invalidation
window) in https://github.com/Silo-Server/silo-server (inspected 2026-12-16,
main at `3f5ff7e`).

Sources: `docs/scan-api.md`, `docs/libraries-api.md` ("Accepted library work",
"Real-time monitoring"), `docs/admin-tasks-api.md` ("Retained jobs"),
`docs/realtime-api.md` (session-bound events socket, the `scans` channel,
`scan.*` events and close codes) and `docs/architecture/api-contract.md` in
https://github.com/Silo-Server/silo-server; the `startLibraryScan`,
`getScanCapabilities`, `refreshLibraryMetadata`, `getLibraryJob`,
`cancelLibraryJob`, `listAdminJobs`, `createEventsSocketTicket`,
`connectEventsSocket`, `EventsSocketTicket`, `CatalogItem`, `AdminJob`, `AdminTaskJob`,
`ScanStartInputBody`, `ScanStartOutputBody`, `LibraryRefresh`,
`LibraryRefreshJobResult`, `JobFailure`, `Capability` and `Library` schemas in
`contracts/api/v2/openapi.json`; and the server's `internal/apiv2/scan_controls.go`,
`internal/apiv2/libraries.go`, `internal/apiv2/admin_jobs.go`,
`internal/apiv2/admin_task_jobs.go`, `internal/events/scan_registry.go`,
`internal/scanqueue/service.go` and `internal/api/handlers/events_ws.go`
(inspected 2026-12-16, main at `3f5ff7e`).
Contract fixtures: `get_library_job_ok.json`,
`cancel_library_job_accepted.json` (mirrored in `AstridTests/LibraryAdminTests.swift`).

## 11h. Sidebar arrangement (pinning, order and hiding)

Choose **Edit Sidebar** (the pencil in the bottom corner of the sidebar) to pin items below Home,
reorder them, hide or restore them, or reset the layout. Choose **Done** to
save or **Cancel** to discard changes. Right-click a row to pin or hide it
immediately.
This arrangement is saved **locally on this Mac only** — `localStorage` key
`astrid.sidebar.layout.v1:<server>:<account>:<profile>` (`Frontend/src/utils/sidebarLayout.ts`)
— and makes no Silo requests.

Sign-out and profile switches retain custom layouts. Compact mode shares the
same per-profile record. The first signed-in profile after upgrading inherits
the old Mac-wide compact choice once. Other profiles start expanded. Resetting
the arrangement preserves compact mode. Expanding a default sidebar or
confirming profile deletion removes the corresponding entry. Opening or saving
a layout updates its last-use time. Astrid keeps at most 64 custom layouts
across all servers and accounts in this WebKit store, discarding corrupt and
empty entries and then the least recently used inactive layouts. Older entries
without a timestamp count as oldest until opened. No layout expires by age.

The inline editor uses the current Home profile and library snapshot.
Reconnecting invalidates Home, including a read already in flight. If the
library request alone failed, the next Home read retries it.

Silo's documented settings contract was checked for an equivalent capability
(`docs/settings-api.md`, `contracts/settings/v1/manifest.json`, the
`getSettingsContract` / `listSettingValues` / `getSettingValue` /
`updateSettingValue` / `deleteSettingValue` / `updateNavigationShortcut`
operations and `NavigationShortcutMutation` / `SettingValue` schemas in
`contracts/api/v2/openapi.json`). The contract defines three related navigation
definitions, and none of them can express Astrid's sidebar:

- `ui.sidebar_pins` — `platforms: ["web"]`, `allowed_scopes: ["profile"]`,
  schema `sidebar-pins.json`. "Sections and collections pinned into the
  sidebar, grouped by the library they belong to. Mirrors SidebarPins in
  `web/src/api/types.ts`." A legacy web-only map of library id → pinned
  sections/collections (`{type: section|collection, id, label}`), written by
  the web pin affordances themselves. It has no libraries, built-in pages,
  ordering or hidden state.
- `nav.shortcuts` — `allowed_scopes: ["profile"]`, schema
  `navigation-shortcuts.json`. "Profile-wide catalog of pinned libraries,
  sections, and collections that client-family menus may surface." Mutated one
  destination at a time with `updateNavigationShortcut`
  (`PUT /api/v2/settings/values/nav.shortcuts/item`, body `{item, present}`;
  whole-document `updateSettingValue`/`deleteSettingValue` refuse the key). A
  catalog of shortcut destinations for client menus, without a pinned group
  relative to a sidebar, ordering, hidden items or Astrid's fixed pages
  (For You, Collections, Watchlist, History, Downloads).
- `nav.primary_menu` — `allowed_scopes: ["profile_client", "profile_device"]`,
  schema `primary-menu.json`. "Ordered visible destinations for one client
  family." Its items are fixed built-ins (`home`, `movies`, `series`, `music`,
  `audiobooks`, `for_you`, `calendar`), libraries, sections and collections;
  it is a client-family (or per-device) primary-menu document, not a per-server
  per-profile sidebar arrangement with Astrid's destination set.

Astrid therefore keeps the sidebar arrangement local. The server remains the
source of truth for which destinations exist: when `home.layout` answers with a
complete list (page loaded and libraries read), the saved arrangement is
reconciled against it and entries for destinations the server no longer offers
are forgotten. `home.layout` carries `librariesLoaded` (additive member of
`home.state.v1`, from `HomeModel.librariesLoaded`) so a library read that did
not succeed is not mistaken for "the profile has no libraries" and cannot
prune the saved arrangement. This arrangement is frontend-only; if Silo later
documents a sidebar/shortcut contract that models Astrid's destinations,
re-evaluate it rather than adding an undocumented workaround.

Sources: `docs/settings-api.md` ("Atomic navigation shortcuts", "Explicit
values", "Settings semantics"), `contracts/settings/v1/manifest.json` and
`contracts/settings/v1/schemas/{sidebar-pins,navigation-shortcuts,primary-menu}.json`
in https://github.com/Silo-Server/silo-server (inspected 2026-12-16, main at
`5de016e`; the settings contract and docs are unchanged since `067d7a2`).

## 11i. Per-item metadata refresh ("Refresh Metadata")

Right-clicking a poster card, or opening a title's, season's or episode's `⋯`
menu, offers **Refresh Metadata**: a refresh of that one item only. It is
Silo's documented per-item operation, never the library-wide
`refreshLibraryMetadata` (`POST /api/v2/libraries/{id}/refresh-metadata`,
§11g) and never a filesystem scan.

- **Operation**: `refreshAdminItemMetadata`,
  `POST /api/v2/admin/items/{id}/refresh-metadata`, body
  `AdminItemMetadataRefreshInputBody` — `mode: "quick"` (the default; `quick`
  rescans the item's folder and refreshes its metadata; `complete` and `reset`
  exist but the card action sends `quick`) and an optional `library_id`
  ("Restrict the scan to a present file in this library. Omit for an item
  opened outside a library."). The card action omits `library_id`, letting the
  resolver choose across libraries (the documented default), so a title held in
  more than one library still refreshes.
- **Authorization**: `x-silo-class: permission_gated`, `x-silo-permission:
  metadata_curation`, `x-silo-retry-safety: non_retryable`. Administrators
  acting as the primary profile and delegated curators (accounts holding
  `metadata_curation`) may call it; a regular account gets
  `403 permission_denied`. This is the same gate as `updateAdminItemMetadata`
  (the Edit Metadata action), and Astrid uses the same client-side guard for
  both: the `metadata.capabilities` `canCurate` flag the card menus already
  read for "Edit Metadata…". The menu item is offered only when that flag is
  true; the server remains authoritative and a refusal is reported as "This
  account can't refresh metadata."
- **Accepted answer**: `202 Accepted`, body is the canonical `AdminTaskJob`
  (`kind: "item_refresh"`, `state: "queued"`, `terminal: false`), with
  `Location: /api/v2/admin/jobs/{job_id}` and `Retry-After: 5`. Acceptance is
  not completion: Astrid toasts "Refreshing the metadata for “X”…" on acceptance
  and only announces success when the job reaches a terminal successful state.
- **Monitoring**: `getAdminJob`, `GET /api/v2/admin/jobs/{id}` — a
  `profile_scoped` read; "Administrators acting through the account's primary
  profile may read all jobs; item refresh owners may read their own safe
  result." Astrid polls it with `Retry-After` (default 5 s, floor 1 s),
  sending `If-None-Match` when the server returns an `ETag` (a `304` keeps
  waiting), and stops on a terminal state: `succeeded` with `item_result`
  (`requested_content_id`, `refresh_content_id`, `detail_content_id`,
  `matched_files`, `new_files`, `artwork_cache_incomplete`), `failed` with
  `failure` (`title`, `detail`), or `canceled`. A `403`/`404` on the job read
  stops polling as "no longer available"; repeated transient failures stop
  after 6 reads so the indicator cannot stay up forever.
- **Already running / conflict**: Silo has no per-item refresh lock that
  coalesces a second request (each accepted request creates an `item_refresh`
  job); a `409 conflict` from `refreshAdminItemMetadata` reports that the
  item's scan scope cannot be resolved (for example "cannot determine scan
  scope because this item has no indexed files") and is reported with the
  server's own detail rather than as an unexpected failure. Astrid also
  prevents duplicate submissions itself: the menu item reads "Refreshing
  metadata…" and is disabled while the request or job is in flight for that
  item, and a repeated press joins the running refresh ("already running").
- **Reconciliation**: on `succeeded`, Astrid drops its cached pages for the
  requested item (and the job's answered `refresh_content_id` when a refresh
  moved the item's identity), emits `catalog.titleChanged` (which the visible
  screens already use to quietly re-read the affected item/title, and Home to
  re-read its rows) and `metadata.itemRefreshChanged` for the menu's busy
  state and the completion toast. No library-wide refresh or scan is started
  and no other item's state is touched.
- **Not used**: `refreshLibraryMetadata` is never called for this action, and
  no `already_running`/`409` lock is invented. No `library_id` is guessed from
  a card payload that does not carry one.

### Editing, locks and reset

Checked 2026-12-26 against Silo Server `189807c`, by reading
`docs/admin-catalog-api.md` ("Item metadata edits and refresh") and by running
the operations below on that server.

- **Modes.** The editor's Refresh tab sends `quick`, `complete` ("Rebuild from
  Files") or `reset` ("Reset to Provider") through the same
  `metadata.itemRefresh` job as the menus, so its outcome is reported even after
  the editor closes. The editor then reads the title again. Text that was typed
  and not saved stays, except after a reset.
- **Locks.** A refresh overwrites an edited field unless `locked_fields` names
  its lock. Saving therefore locks every field it changes, and the editor shows
  a lock on each field that has one. `MetadataEditField` owns the map. Silo
  replaces the whole list, so Astrid reads the current one just before it writes
  a change to it. Season and episode numbers, provider IDs and an episode's
  ratings cannot be locked.
- **Clearing.** `null` clears dates, air times and ratings. Silo ignores it on
  every other field, where Astrid sends an empty string, zero or an empty list.
  Silo accepts an empty title, so Astrid refuses one.
- **Fields by kind.** Silo answers `200` to an edit of a field the row does not
  store and drops the value. The editor offers a season or an episode only the
  fields the contract lists. The match status is not offered because the item
  detail does not return it.
- **Comparison.** A field counts as edited when its text differs from the text
  the editor first showed. Comparing values would send a TMDB rating of 7.952
  back as 8.0 on every save.
- **Reset.** It clears the item's locks and edits. A series reset leaves its
  seasons and episodes alone. A `422` with `reordered_series` means the series
  must be reset instead, and any other `422` means the server has no reset.
- **Delegated curators.** An account with `metadata_curation` may edit, refresh
  and reset, but Silo answers its read of `getAdminCatalogCapabilities` with
  `403`. Astrid then goes by the account's own permissions.
- **Moved titles.** A `complete` refresh can merge a title into another one. The
  open page and the editor follow the job's `detail_content_id`.

Implementation: `Astrid/Features/Metadata/ItemMetadataRefreshModel.swift`
(model), `MetadataEditClient.swift` (`startItemRefresh`, `adminJob`),
`Astrid/Web/WebSessionController+MetadataEdit.swift`
(`metadata.itemRefresh`, `metadata.itemRefreshChanged`),
`Frontend/src/features/metadata/useItemMetadataRefresh.ts` (hook, busy store,
toasts) and the menu items on `PosterCard`, `SeasonCard`, `EpisodeRow` and the
title's `⋯` menu.

Sources: `docs/admin-catalog-api.md` ("Item metadata edits and refresh"),
`docs/admin-tasks-api.md` ("Retained jobs"), `docs/architecture/api-contract.md`
(operation classes, `permission_gated`), `contracts/api/v2/openapi.json`
(`refreshAdminItemMetadata`, `getAdminJob`, `AdminItemMetadataRefreshInputBody`,
`AdminTaskJob`, `AdminTaskJobItemResult`, `JobFailure`),
`contracts/api/v2/fixtures/admin_item_refresh_queued.json` and `admin_job.json`
in https://github.com/Silo-Server/silo-server (inspected 2026-12-16, main at
`3f5ff7e`).

## 11j. Favourites listing

The Favourites page is backed by Silo's documented `listFavorites` operation
(`GET /api/v2/favorites`): "List the acting profile's favorites as catalog
cards, newest favorite first; items the viewer may not see are omitted." It
answers a `FavoriteCollection` — `items` of `CatalogItem` (each `content_id`,
`type`, `title`, artwork, `user_state`, …) plus a `PageInfo` with
`next_cursor` / `has_more` — and takes the same `limit`, `cursor` and
artwork-width query parameters as `listWatchlist` (`GET /api/v2/watchlist`),
whose `WatchlistCollection` is the identical shape. `BrowsePage` therefore
decodes both reads unchanged, and the same `BrowseGridModel` and grid view
serve the watchlist, favourites and history.

The listing is a separate concept from the watchlist: Astrid never reads or
infers favourite status from the watchlist API or membership, and the
toggle writes remain the documented `addFavorite` / `deleteFavorite`
(`PUT` / `DELETE /api/v2/favorites/{item_id}`) already used by the card menu
and the title page for movies, series, seasons and episodes. Favourite
status is read from the server's `user_state.is_favorite` on cards and
`viewer_state.is_favorite` on a title; a card in the favourites grid is
marked as a favourite so its context menu offers "Remove from Favourites".

A confirmed favourite write (from a card menu or the title page) drops the
cached favourites grid natively (`favoritesDidChange`) and the Frontend
re-reads the grid; the same change propagates the confirmed flag to every
other cached title page of that item, mirroring `propagateConfirmedWatchlist`.

Silo servers before silo-server#5415 (2026-11-28) send favourite and watchlist
episodes with only their own `title`: no `series_title`, `series_id` or
numbering. `HomeClient.completingEpisodes` reads those episodes with
`getCatalogItem`, six at a time, and takes only the series and numbering from
the answer. Those servers predate `items_batch`. Complete pages need no extra
read. The list waits at most three seconds for them. An episode whose series stays unknown shows its own title once, with its
number underneath when known.

Operations called: `listFavorites` (`GET /api/v2/favorites`), `getCatalogItem`
(only for an episode sent without its series), `addFavorite`
(`PUT /api/v2/favorites/{item_id}`) and `deleteFavorite`
(`DELETE /api/v2/favorites/{item_id}`).

Implementation: `Astrid/Networking/SiloAPIEntryPoint.swift` (`.favorites`),
`Astrid/Features/Browse/BrowsingModels.swift` (`BrowseKind.favorites`,
`BrowsingReading.favorites`, `HomeClient.favorites`),
`Astrid/Web/WebSessionController+Browsing.swift` / `+HomeActions.swift`
(`browse.grid` kind `favorites`, `favoritesDidChange`),
`Astrid/Web/WebSessionController+Payloads.swift` (`browseState`),
`Frontend/src/features/home/BrowseScreen.tsx` (`kind="favorites"`) and the
Favourites sidebar destination in `HomeShell.tsx`.

Sources: `contracts/api/v2/openapi.json` (`listFavorites`, `FavoriteCollection`,
`CatalogItem`, `PageInfo`, `listWatchlist`), `contracts/api/v2/fixtures/list_favorites_ok.json`
in https://github.com/Silo-Server/silo-server (inspected 2026-12-16).

## 11k. Account and profile settings (Settings sheet)

The Settings sheet separates the **Profile** (the household profile you are
watching as) from the **Account** (the login account shared by every household
profile). The sidebar lists Profile first, then Account (details, Sign-in) and
Server; no administrator-only option is recreated here — admin surfaces stay in
Silo's external administration page.

Sources inspected 2026-12-16 against https://github.com/Silo-Server/silo-server
(`docs/settings-api.md`, `docs/auth-api.md`, `docs/admin-users-api.md`,
`docs/architecture/api-contract.md`, `contracts/settings/v1/manifest.json`
revision 35 and `contracts/api/v2/openapi.json`).

#### Fallback subtitle language

[Silo's revision 40 settings contract](https://github.com/Silo-Server/silo-server/blob/2628a88e5be2b198996cc19484f41729e0104240/docs/settings-api.md#fallback-subtitle-language)
adds `playback.subtitle_fallback_language`. Astrid checks
`getSettingsContractCapabilities` (`GET /api/v2/settings/contract/capabilities`)
before exposing the setting or sending a request that names the key. The
existing unfiltered effective read works across manifest revisions.

In By Library, `resolveEffectiveSettings` (`POST /api/v2/settings/values/effective`)
returns the effective mode, preferred language and fallback, with the winning
scope. A fallback row at `profile_library` can name a language or store null
for None. Deleting that row restores inheritance. The setting value operations
use the acting profile headers and `scope=profile_library&library_id=<id>`.
The library subtitle reset uses `updateSettingValues`
(`PUT /api/v2/settings/values/batch`) to clear the subtitle keys together.
The audio override has its own setting.

The catalog detail and watch state may include
`effective_subtitle_fallback_language`. Playback uses the watch state's
resolved value for the title, including library and series overrides, and
chooses from the negotiated track inventory. See [Playback §2.5](PLAYBACK.md#25-subtitles).

### Profile group

- **Search scope** — `search.media_scope` in Silo’s settings manifest
  resolves at profile scope through `listEffectiveSettings`. The default
  `video` covers movies and series. `audiobook` restricts search to audiobooks.
  `all` omits `type` on catalog and facet requests and `media_scope` on
  people requests. The separate `video_with_episodes` chip requires the
  capability documented in `docs/catalog-api.md` under Search media scopes.
  Verified against Silo commit `c7bd80b2`, the v2 OpenAPI contract and the
  effective settings and search capabilities fixtures.

- **Player finish clock** — Silo's `contracts/settings/v1/manifest.json`
  defines `ui.time_format` at profile scope (`profile` → `default`).
  Playback uses the existing `listEffectiveSettings` read
  (`GET /api/v2/settings/values/effective`, `EffectiveSettingCollection`;
  fixture `list_effective_settings_ok.json`). `12h` and `24h` override the
  device hour cycle; `auto`, missing or unrecognised values follow macOS.
  Loading, syncing, changing or resetting the preference in Appearance also
  updates an active player.

- **Profile** — the acting profile's editable record (`listProfiles`,
  `updateProfile` PATCH `/api/v2/profiles/{id}`): display name, profile photo
  (preset picker, upload with crop, remove via `uploadProfileAvatar` /
  `deleteProfileAvatar`), child flag and PIN (set/change/remove; a child
  profile's PIN is managed by the primary profile). If the list does not hold
  the acting profile, nothing is editable.
- **Profile restrictions** — Silo accepts `is_child`, `max_content_rating`,
  `max_advisory_age` (1–21), `require_advisory_age`, `requests_allowed`,
  `library_restrictions_enabled`, `allowed_library_ids`, `max_playback_quality`
  and `excluded_tags` only from the household manager: the primary profile with
  its PIN proved. Restrictions in the profile picker's menu edits any profile
  that way. It reads `listProfiles` and `listUserLibraries` as the manager,
  with `include_hidden` when `supports_include_hidden` allows it. Settings lets
  the primary profile edit its own and shows any other profile its limits
  without controls. Members with a `*_supported` flag on `listProfiles` are
  offered only when it is true, because older servers refuse unknown members.
  The primary profile's libraries cannot be limited.
- **Preset profile photos** — [Silo’s image contract](https://github.com/Silo-Server/silo-server/blob/f4dd217/docs/images-api.md#profile-avatars)
  and [v2 OpenAPI](https://github.com/Silo-Server/silo-server/blob/f4dd217/contracts/api/v2/openapi.json)
  define two authenticated, unpaginated reads. `listProfiles` (GET
  `/api/v2/profiles`, `ProfileCollection`) supplies `avatar_url` and gates
  the picker with `farm_avatars_supported`. When true, `getAvatarCatalog`
  (GET `/api/v2/profiles/avatar-catalog`, `AvatarCatalog`, optional `locale`)
  supplies ordered presets. Prefer `image_url`, falling back to `url` when
  absent. A catalog 404 selects the original 40 IDs. Writes keep `preset:<id>`.
  The committed `list_profiles_ok.json` and `get_avatar_catalog_ok.json`
  fixtures still show legacy URLs. The signed example comes from `AvatarPreset`.

  `getPresetAvatar` (GET `/api/v2/profile-avatars/{id}.{revision}.png`)
  takes `exp` and `sig` without session headers. Resolve against the saved
  server including its proxy prefix. Cache a 200 PNG by server and revision
  path. A conditional `If-None-Match` read can reuse bytes on 304. On a
  404 (`no-store`), read the profile or catalog again and retry once with
  a changed URL. Uploaded images can still use direct storage as shown
  in `upload_profile_avatar_ok.json`.
- **Settings sections** — the profile-scoped settings from the settings
  contract (`getSettingsContract`, `getEffectiveSettings`,
  `updateSettingValue` / `deleteSettingValue` at `scope=profile`), grouped into
  Appearance, Playback, Audio, Subtitles, Player, Navigation, Content and
  Search, in that order. Related controls are ordered explicitly within each
  section (language and format, text and contrast, cards and artwork, quality
  and episodes, and so on); new manifest keys follow alphabetically. The
  audio sync offset lives under Audio beside the subtitle sync offset, and
  Dock progress and Silo Remote under Player. Values of kind `boolean`,
  `enum`, `enum_number` (integer-valued
  enum, e.g. skip intervals), `nullable_boolean` (a three-state select whose
  "Server default" clears the row, for `ui.card_overlays_enabled`,
  `ui.card_quick_actions_enabled`), `integer`, `number` (stepped, e.g.
  `player.playback_speed`) and `language_tag` are surfaced. Definitions whose
  `platforms` exclude macOS, deprecated definitions, and structured blobs the
  page cannot edit (theme vars, library page state, card overlay documents,
  primary menu/shortcuts, sidebar pins, hidden library list/order, metadata
  overrides, card presentation/quick actions, next-up mode, and the
  marker settings the player does not follow) stay hidden. `playback.intro_skip_mode`
  and `playback.auto_skip_recap` are shown.
  `requests.watchlist_auto_request` is shown under Content only when `getRequestStatus`
  (`GET /api/v2/requests/status`) reports both `requests_enabled` and
  `watchlist_requests` for this viewer. Watch Party is not implemented in
  Astrid, so `watch_party.guest_control_policy` stays hidden.
  After every write or reset Astrid reads `listEffectiveSettings` again and
  shows that value. If a profile change is still outranked by this Mac's
  `profile_device` row, Astrid deletes that row and reads once more. The
  profile value is stored first, so a failed delete loses nothing and the
  control reports that this Mac's setting may still apply. Settings that belong
  to one Mac, such as text scale, are written at `profile_device`. A `404` on
  delete means nothing was stored there.
- **Subtitle appearance** — dedicated Subtitles controls read the manifest and
  effective `playback.subtitle_appearance` and `playback.subtitle_brightness`
  objects independently. Sparse objects inherit manifest defaults. Edits use
  `updateSettingValue`. Appearance saves to the profile and clears any shadowing
  device row; brightness preserves the winning device or profile scope. Reset
  clears the corresponding rows and reads the resulting effective settings.
  These preferences style Astrid-drawn text, not AVPlayer's caption tracks.
- **Devices** — the acting profile's settings devices: `listDevices`
  (`GET /api/v2/devices`), `updateDevice` (`PATCH /api/v2/devices/{device_id}`,
  body `{custom_name}` or null to clear), `clearDeviceSettings`
  (`DELETE /api/v2/devices/{device_id}/settings`) and `forgetDevice`
  (`DELETE /api/v2/devices/{device_id}`). The current device is marked; the
  current device cannot be forgotten here. Settings reads and writes continue
  to send `X-Silo-Device-Id`, `X-Silo-Device-Name`, `X-Silo-Device-Platform`,
  `X-Silo-Client-Family: desktop` (`HomeClient.applyProfileHeaders`), so device
  overrides resolve against this Mac.
- **Sidebar** — Astrid's local sidebar arrangement (frontend-only, see §11h).

### Account group

- **Account** — `getAccountMe` (`GET /api/v2/account/me`, read-only details:
  username, email, role, download allowance, and the linked sign-in provider
  names when identities are linked) and the account password:
  `getAccountPasswordCapability` (`GET /api/v2/account/password/capability`),
  `getPasswordPolicy` (`GET /api/v2/auth/password-policy`), `changePassword`
  (`POST /api/v2/account/password`, body `{current_password, new_password,
  sign_out_other_sessions?}`) and `addAccountPassword`
  (`POST /api/v2/account/password/add`, body `{new_password}`). The Password
  card offers the change form only when the capability says `allowed` and
  `state` `available`, or the add form when `add_password` is true (an account
  with no password). `sign_out_other_sessions` is sent only when the capability
  reports `sign_out_other_sessions`. Password writes answer `204`; a refusal
  keeps the server's own explanation (`422` at `body.current_password`,
  `body.new_password`, `403 main_profile_required` /
  `profile_verification_required`, `409 conflict`, `429`, `503`).
- **Sign-in** — the linked sign-in identities `listAccountIdentities`
  (`GET /api/v2/account/identities`, `can_unlink`, `can_link`) and
  `deleteAccountIdentity` (`DELETE /api/v2/account/identities/{id}`; the unlink
  control appears only while `can_unlink` is true — the server refuses unlinking
  the last sign-in method), shown first in the section; the live login sessions
  `listSessions` (`GET /api/v2/auth/sessions`, `limit=50`, newest first, cursor
  page kept for "more"), `getLoginSessionCapabilities`
  (`GET /api/v2/auth/sessions/capabilities`, `revoke_other_sessions`) and
  `deleteSession` (`DELETE /api/v2/auth/sessions/{id}`, `204`), where ending a
  session revokes that session only and the current session has no sign-out
  control here (use Sign out); and the account's app keys
  `getAppKeySessionAccess` (`GET /api/v2/auth/keys/session`, `list` / `manage`),
  `listAppKeys` (`GET /api/v2/auth/keys`, shown only while `list` is true) and
  `revokeAppDeviceKey` (`DELETE /api/v2/auth/keys/devices/{id}`, shown while
  `manage` is true).
- **Server** — the existing connected-server details, `getBranding`
  (`GET /api/v2/theme/branding`), `getSystemInfo` and the "Admin panel" link
  (acting administrator only, opened in the external browser).

### Not migrated (no account/profile API or admin-only)

Silo's `connect-apps` (app-key *enrolment* flows: app codes, device sign-in
approval), `watch-providers`, `webhook-sync`, `history-import`, `notifications`
(SMTP/push/provider delivery), `your-data` export/import and the `profiles`
household page (create/edit/delete profiles, already handled by Astrid's
profile picker) are not recreated in this Settings sheet: those flows are
server/provider configuration or use operations outside the account and profile
setting surface implemented here, and administration remains in Silo's external
administration page.

Bridge wire shape (camelCase payloads): ARCHITECTURE.md §3 "Bridge".

Implementation: `Astrid/Features/Settings/SettingsAccount.swift`
(client + wire shapes), `AccountPreferences.swift` / `AccountPreferencesCompose.swift`
/ `AccountPreferencesModel.swift` (settings sections, `RequestsStatus`,
`UserLibrary`), `AccountPreferencesModel+Profile.swift` (profile writes),
`Astrid/Web/WebSessionController+Settings.swift` (`settings.*` commands),
`WebSessionController+ProfileRestrictions.swift` and
`Frontend/src/features/settings/SettingsAccountPanel.tsx`,
`SettingsProfileCard.tsx`, `SettingsProfileRestrictions.tsx`,
`SettingsOverlay.tsx`.

Contract fixtures mirrored by `AstridTests/SettingsAccountTests.swift`:
`login_session_list.json`, `login_session_capabilities.json`,
`list_account_identities_ok.json`, `get_account_password_capability_ok.json`,
`get_password_policy_ok.json`.

## 11l. Local theme music on title screens

Silo Server's local theme songs (`docs/catalog-api.md` §"Local theme songs",
`contracts/api/v2/openapi.json` `createThemeSongPlayback`,
`getThemeSongsCapability`, `ThemeSongSet`, `ThemePlayback`, `ThemeSongsCapability`,
`ThemePlaybackRequest`; fixtures `get_catalog_item_ok.json`,
`theme_songs_capability.json`, `theme_songs_playback.json`,
`theme_songs_playback_converted.json`) — inspected 2026-12-16, manifest
revision 35.

- **Discovery**: the v2 item detail carries `themes` (`owner_id`, `items[]` of
  `{id, title, duration_seconds, container}`); a season/episode inherits its
  series' set. Stations without theme audio answer a set with an empty `items`.
- **Capability**: `getThemeSongsCapability` (`GET /api/v2/catalog/themes/capabilities`)
  reports `state` (`available`, `disabled`, `not_configured`, `unsupported`),
  `allowed`, `delivery`, `transcode`, `cluster_routing`, `grant_lifetime_seconds`,
  `revision`. Theme music only plays while `state == available && allowed`.
- **Grant**: `createThemeSongPlayback` (`POST
  /api/v2/catalog/items/{id}/themes/{theme_id}/playback`, body
  `{accepted_formats: [{container, audio_codec}]}`) answers `{url, expires_at,
  delivery: original|converted, content_type}`. The app advertises the formats
  AVFoundation decodes (mp3, mp4/m4a aac/alac, aac, flac, wav); the server sends
  the original or converts to progressive AAC in an audio-only MP4 (`mp4`+`aac`).
  The `url` is a short-lived credential: never logged, persisted or shared.
- **Settings**: `ui.theme_music_enabled` and `ui.theme_music_loop` (both boolean,
  default `false`, profile and profile_device scopes, manifest revision 11; the
  manifest lists `platforms: ["web"]` as advisory UI metadata that the server
  never enforces, so Astrid offers both keys under Settings → Audio as it
  implements theme music). Theme music is opt-in.
- **Playback**: native `AVPlayer` (`TitleThemeMusicModel` /
  `AVPlayerThemeAudioTransport`): fades in on start and out on stop; original
  audio loops natively (byte ranges), a converted theme loops by requesting a
  fresh grant when it ends; a failed audio URL is retried once with a fresh
  grant (playback progress resets the budget); suspends while a title's detail
  is unresolved and resumes the same owner's position; stops on video playback
  (suppressing that page's owner until another is shown), sign-out or profile
  change.
- **Bridge**: `title.themeMusic` (frontend → native) reports the title screen's
  item, loading state and theme set; the frontend never plays audio itself.

Implementation: `Astrid/Features/Detail/ThemeSongClient.swift` (wire shapes,
client), `TitleThemeMusic.swift` (preferences, model, AVPlayer transport,
temporary `[ThemeMusic]` diagnostic log), `TitleDetail.swift` (`themes`),
`TitleRequestURL.swift`, `SiloAPIEntryPoint.swift`,
`Astrid/Web/WebSessionController+ThemeMusic.swift`,
`WebSessionController+Settings.swift` (capability in the settings state),
`WebSessionController+Browsing.swift` (stop on playback),
`Frontend/src/features/detail/TitleDetailScreen.tsx` (report),
`Frontend/src/features/settings/SettingsOverlay.tsx` (Theme music switches live
in Audio; note when the server cannot serve it), `Frontend/src/bridge/types.ts`.

Fixture-shaped tests: `AstridTests/ThemeMusicTests.swift`,
`Frontend/tests/titleThemeMusic.test.tsx`,
`Frontend/tests/settingsThemeMusic.test.tsx`.

## 11m. Subtitle browsing and upload

**Title screens.** The primary Play target supplies the file for the track
rows. Astrid reads `getWatchState` (`GET /api/v2/watch/{id}`, no body,
unpaginated `WatchDetail`) with the acting profile, bearer token and profile
token when required. See Silo 9fd07c5, `docs/catalog-api.md`, OpenAPI v2
`WatchFileVersion`, `WatchSubtitleTrack` and `get_watch_state_ok.json`.
A failed watch read leaves the title usable. A failed `listStoredSubtitles`
read still permits selection from the file's own tracks.

An explicit audio choice supplies `audio_track_index` to `startPlayback`.
None bypasses automatic selection for this start. Other subtitle choices
are matched to the effective file's negotiated inventory by source metadata
or stored subtitle ID (playback protocol v3 §8). Watch track indices are
never sent as combined subtitle ordinals. Search and upload reuse the
operations below and select the returned stored row for the next Play press
without creating a playback session or saving a series preference.

**Startup selection.** `getWatchState` supplies `effective_subtitle_mode`,
`effective_show_forced_subtitles`, `effective_subtitle_language` and optional `effective_subtitle_track_signature`
(`WatchSubtitleSignature`, `docs/catalog-api.md`, `contracts/api/v2/openapi.json`;
see `get_watch_state_ok.json` and the signature example in
`get_subtitle_preference_ok.json`). The item mode takes precedence over
`listEffectiveSettings`'s `playback.subtitle_mode` (manifest scopes: series,
library, device, profile, default). Missing fields fall back to the effective
`playback.subtitle_mode`, `playback.show_forced_subtitles` and
`playback.subtitle_language` values. An explicit empty language means None.
The v3 plan identifies the actual file and audio ordinal; the matching watch
version supplies its language. `contracts/playback/subtitle-selection-conformance.json`
defines matching, including forced captions in Off mode (PLAYBACK.md §2.5). A
`track_change` uses that file's identifiers and does not write preferences
(`docs/architecture/playback-protocol-v3.md`). After a manual track or Off
choice is confirmed, Astrid separately calls `updateSubtitlePreference`
(`PUT /api/v2/subtitle-prefs/{series_id}`, 204) for the acting profile.
A track saves Always, its combined index, language and signature. Off saves
`-1` and `off`. The forced-caption override is left unchanged. The choice
applies across the series. Startup, recovery and items without a series ID
do not write it. A failed save does not interrupt playback.

The player's native subtitles menu (`AstridPlayerMenu.swift`) offers **Browse
Subtitles…**, which opens `SubtitleBrowseDialog` over the picture, and a
per-item subtitle delay control (§ below). It lists the subtitle
*providers connected to Silo*; Astrid never holds provider credentials or talks
to a provider itself.

Operations called (`docs/subtitles-api.md`, `contracts/api/v2/openapi.json`,
inspected 2026-12-16):

- `getSubtitleProviderStatus` — `GET /api/v2/subtitles/providers/status`
  (`state`, `enabled`, `allowed`, `providers`). Used to tell the viewer when
  no provider is connected or the profile may not search. A `404`/`501` is an
  older server without the operations; the dialog still offers Search and
  shows the server's own refusal.
- `searchSubtitles` — `POST /api/v2/subtitles/search`, body
  `{media_file_id, languages}` → `{results, warnings}`. **The provider search
  is keyed on the playing media file, not on a title query**: the server
  derives title, year, season, episode, release info and file hash from the
  file itself — `filepath.Base(meta.FilePath)` becomes the provider's
  `file_name` query — so Astrid sends only the opaque `media_file_id` and the
  language. `languages` is required and providers search a single language
  (SubSource reads only `languages[0]`), so the dialog has **one required
  language**, starting on the preferred subtitle language Silo resolves for
  the playing item — `getWatchState`'s `effective_subtitle_language` (the
  profile, device, library and series scopes resolved by the server), falling
  back to the `playback.subtitle_language` effective setting, then English —
  never an "all languages" option. English is one choice that covers American
  and British variants: `en`, `en-US` and `en-GB` all open on and display as
  "English" (regional tags for languages Silo's option set distinguishes,
  such as `pt-BR`, keep their region). There is no pagination; the
  result list is delivered whole, has no `forced` field, and carries `id`,
  `provider`, `language`, `release_name`, `format`, `score`, `downloads`,
  `hearing_impaired`, optional `upload_date`. The dialog's visible search
  field is prefilled with the **file name** the server searches by
  (`getWatchState`'s `versions[].file_path`/`file_name`, last path component
  only — e.g. `Oblivion-2014.mp4` — for viewers the server shows names to; the
  clean title otherwise) and is editable; the
  dialog header names the media as the show hyphenated with its episode
  numbering (`Breaking Bad · S2E5`, the `WatchState.subtitleLine` form) or the
  film with its year — never the episode title alone. The results are
  revealed a page at a time as the list scrolls.
- `listStoredSubtitles` — `GET /api/v2/subtitles/{media_file_id}` supplies
  the stored rows during search and immediately before a provider download.
  Stored IDs and provider IDs are separate. Astrid matches a named release
  by file, provider, language, hearing-impaired flag and compatible format.
  It also remembers successful provider result IDs for the playing file in
  this session. Silo exposes no content hash for pre-download comparison.
- `downloadSubtitle` — `POST /api/v2/subtitles/download`, body
  `{media_file_id, provider, subtitle_id, language, release_name, score,
  hearing_impaired}` → `{subtitle}` (the stored row with its string `id`).
  `non_retryable`: sent once. A definite `4xx` refusal is reported and the
  result can be retried; a transport failure or `5xx` leaves the outcome
  unknown and the result is held rather than resent.
- `uploadSubtitle` — `POST /api/v2/subtitles/upload`, `multipart/form-data`
  with `file` (≤ 5 MiB; the filename's extension is the format: SRT, VTT,
  ASS, SSA or SUB), `media_file_id` and optional `language`,
  `language_override`, `release_name`, `hearing_impaired` → `{subtitle}` (the
  stored row, provider `upload`). `non_retryable`, same uncertainty rule as
  download. A local file is validated first (extension, size, readability,
  text encoding, at least one cue of its format) and then uploaded; the
  upload's transfer fraction is the `URLSession` measured
  `totalBytesSent / totalBytesExpectedToSend`, never an estimate.

**Activation uses the existing playback engine, not a new path.** The stored
row is a downloaded track of the file. The session sends one `track_change`
replan (protocol v3 §8) naming the newly stored subtitle at the next combined
ordinal (`max(combined_index) + 1`, identity
`file:{effective_media_file_id}:subtitle:{ordinal}`; the stored row id is
matched on `stored_subtitle_id` in the new inventory — decoded from the
contract's int64 JSON number (without a Double round-trip, so IDs above 2^53
keep their value) and accepted as a string too — or the
`downloaded_subtitle_id` query pin for older servers). The answer is adopted
with the existing rules: when it names the same transport (`keepsTransport`)
the plan is adopted in place — no reload, no seek, position and playback state
untouched — and `applySubtitleLocally` selects the track so the overlay
fetches the plan's artifact and renders the cues; otherwise the existing
replacement path loads the plan at the server's own timeline position with the
viewer's pause intent. A track the server marks `unplayable` is an activation
failure. Activation is only reported once the overlay's artifact fetch has
actually loaded at least one cue (`subtitleArtifactLoadState`, bounded wait):
a failed or empty fetch, a refusal or a timeout keeps the dialog open with the
reason — the failed row stays selectable to retry — and leaves playback alone.
Only then does the dialog close and the notice bar show a success notice
"Subtitle added: <language>" (a `success`-styled `PlaybackNotice`). The
stored subtitle also appears in the existing subtitle menu because the menu is
built from the adopted plan's inventory.

Implementation: `Astrid/Features/Playback/Subtitles/`
(`SubtitleBrowseClient.swift`, `SubtitleMediaIdentity.swift`,
`SubtitleBrowseModel.swift`, `SubtitleBrowseDialog.swift`,
`PlayerSession+SubtitleBrowse.swift`), `AstridPlayerMenu.swift` (the menu
entry), `PlayerModel.swift` (`openMenu`/`subtitleBrowser`),
`InWindowPlayer.swift` (the dialog), `PlaybackPlan.swift` /
`PlaybackContractDecoder.swift` (`stored_subtitle_id`), `WatchState.swift`
(`file_name`/`file_path` for the fallback title only), `AstridPlayerMenu.swift`
(delay control). Tests:
`AstridTests/SubtitleBrowseTests.swift` (contract fixtures
`subtitles_search_partial.json`, `subtitle_download.json`,
`subtitle_upload.json`).

**Session safety and reliability.** Every subtitle operation captures the
playing media file, the playback session id and the attempt id before its
first request, and re-checks them after every await: a download, upload or
replan answer that arrives after the media or session changed is discarded
(`PlayerSession+SubtitleBrowse`). The dialog's search results carry a token
bound to that same origin, so a stale search answer can never be shown after a
newer search, a closed dialog or a changed media. One retrieval (download or
upload) runs at a time; a second is refused, and a replan answer is only
adopted when it belongs to the current session's plan. Each provider call,
replan and upload is bounded by a timeout so a stalled provider or server
cannot leave a spinner up indefinitely (a timed-out download/upload is an
uncertain outcome, held rather than resent). The dialog is not dismissed by
the scrim, Escape or its close control while a subtitle is being retrieved or
uploaded; closing the player dismisses the dialog, cancels the waits and
releases the upload's URLSession. Stateless resources only: downloaded and
uploaded subtitle bytes are fetched through the plan's session-scoped artifact
URL by the existing engine path, the plan holds them for as long as it plays,
and no temporary file is written, so nothing leaks.

**Ranking, duplicates and query memory.** The dialog ranks Silo's results with
`SubtitleResultRanking`: results whose release name carries the playing
file's technical tokens (resolution, source, codec, edition) are marked as an
exact release match and floated above approximate ones; the server's `score`
order is otherwise kept. Two results with the same normalised release name,
language, format and hearing-impaired flag are marked as duplicates (never
dropped); results without a release name are never compared. `search` results
have no `forced` field (the contract carries only `hearing_impaired`), so SDH
is shown and forced is not claimed. The search field and language are
remembered per server + profile + media file id (`SubtitleBrowseMemory`) so
reopening for the same title keeps them, while another title starts from its
own title. File names and release tokens never leave the Mac: Silo's search
takes only `media_file_id` and `languages`.

**Subtitle delay.** For overlay-rendered subtitles (sidecar, converted,
downloaded and uploaded text, and embedded PGS) the subtitle
menu offers a ±0.5 s delay stepper; the offset shifts the cue lookup only and
never changes the delivered document. Native AVPlayer-rendered tracks (HLS
renditions, embedded text) are not retimed and the menu says so rather than
offering a control that would do nothing. The stepper adds to the effective
`player.subtitle_sync_ms` (−10000…10000 ms, device over profile, default 0).
Astrid saves only the additional adjustment in SwiftData per server URL,
profile and item (one episode or movie). Reset removes that entry.
Silo's settings manifest limits the personal offset to profile and
profile-device scopes. Its file-level `setSubtitleTiming` correction affects
other viewers too, so the player does not write it (Silo `4e54a417`,
`contracts/settings/v1/manifest.json`, `docs/subtitles-api.md`).
Silo already applies stored track
timing to served bytes (`docs/subtitles-api.md`); never apply it twice.

The same device-aware `listEffectiveSettings` response at every start carries
`playback.subtitle_appearance` and `playback.subtitle_brightness` (§11k).
Sparse documents use the published defaults independently. The manifest's
`subtitle.matches_device` is `client_local`, not a server preference.

**Local files.** A dropped or picked file is validated before any request:
extension (SRT/VTT/ASS/SSA/SUB), 5 MiB limit, readability, regular file, text
encoding (UTF-8 with or without BOM, UTF-16 with BOM, legacy single-byte; a
leading BOM is stripped before cue validation), and at least one cue its format
can carry (a MicroDVD cue needs its text too). Security-scoped access is held
only while the file is read. A file that was moved, deleted or is unreadable
says so. One file per drop/pick is explicit: a multi-file drop adds the first
and says so.

**Presentation.** The subtitle overlay bounds a very long cue to a legible
excerpt with an ellipsis. The cue overlay sits above the picture and the
player chrome, under the modal dialogs, in both the full player and the
floating mini player.

Known contract gaps: no `forced` flag on search results; no title/filename
query parameter; no pagination; no upload status endpoint; the upload's
`language` is left for the server to detect (the dialog offers no per-file
language choice).

**Added elsewhere.** `subtitle_ready` on the playback socket adds the new track
to the subtitle menu without selecting it. A track that does not take the next
free ordinal, or an event without one, asks for a new plan with a `track_change`
replan that keeps the current selection.

## 11n. Connection interruption

The native `ConnectionAvailabilityMonitor` confirms an outage before the
session publishes `app.stateChanged` and `connection.interrupted`. The app
snapshot also carries the interruption for a newly loaded web view.

- **Browsing.** A single **Connection lost** notice floats over the lower
  trailing corner of the current stage. Server destinations carry a gray
  prohibition badge. Those destinations, search and catalog actions are disabled.
  The mounted page keeps its content, history and scroll position. Home,
  Back, Settings and Downloads remain accessible. Downloads uses local files
  even if the last capability response still says the server is available.
- **Checks.** **Check connection** sends `connection.retry` and joins the
  monitor's automatic probe. Automatic retries back off from 1 to 15 seconds
  while active. Failed checks update the banner in place.
- **Restoration.** A successful native check clears the snapshot interruption
  and emits `connection.restored`. Catalog invalidation refreshes mounted
  listings quietly, and pages whose read failed or never finished during
  the outage are read again. Native code restarts realtime events, refreshes download
  capabilities and flushes queued progress.
- **Player.** The native surface stays mounted. Stream recovery runs only
  when needed, as described in [Playback §6.1a](PLAYBACK.md#61a-connection-interruption-presentation-and-re-acquisition).
- **Launch while unreachable:** availability checks start alongside restoration
  of saved credentials. The banner offers automatic and manual
  retry. A pending or failed profile read resumes when the server returns.
  Only a successful list can offer profile creation. If the read fails before
  the interruption arrives, an unlocked remembered profile can open Home. PIN checks always require the server.
- **Profile photos:** `profile.photo` accepts a household profile ID. Native
  code resolves the server-provided URL through the shared artwork pipeline
  (`ArtworkImagePipeline`) and returns a PNG thumbnail or null for the
  initials fallback. Following Silo’s `docs/images-api.md`, the private cache
  uses the exact URL for revisioned uploads and rechecks unversioned paths
  through a fresh pipeline fetch. A confirmed household refresh or edit
  retires obsolete photos. Signing out clears this server’s thumbnails.

## 11o. Artwork refresh after an Images-tab change

When the metadata editor's Images tab applies or uploads a poster, backdrop,
logo or still and the server confirms it (`metadata.imagesApply` /
`metadata.imagesUpload`), `WebSessionController.artworkDidChange` bumps the
item's artwork revision (`WebArtworkRevisions`), reads the item's freshly
signed artwork URL with the documented `getCatalogItem` read at the cards'
sizes, and emits `catalog.artworkChanged` with that one item's fresh URL(s).

- URLs the server serves itself (root-relative `/api/v2/artwork/...` or on the
  acting server's origin) also carry an `astridArtworkRevision=<n>` query token
  — the artwork route reads only `exp`/`sig` — so an unchanged URL still
  reloads. Off-server presigned/CDN URLs (S3 `X-Amz-*` signatures) are never
  modified: an added query parameter would break the signature.
- Nothing else is re-read — no `catalog.titleChanged`, no listing refresh. The
  frontend applies the item-scoped update in `ArtworkUpdates` (keyed by content
  id); every mounted representation of the item re-renders through
  `<ArtworkImage>`, which keeps the previous frame painted until the new image
  loads and re-keys on the revision because Silo artwork is
  `Cache-Control: immutable`. A failed apply emits nothing and leaves the
  revision untouched. Profile switch/sign-out resets the revisions.

## 11p. Application language (`ui.app_language`)

The interface language is the acting profile's **`ui.app_language`** setting in
Silo's settings contract. Astrid adds no competing language preference and
stores nothing of its own except the resolved tag written to the process
language list, so a relaunch opens in the same language while the server
answers (and while offline).

### The contract

- `ui.app_language` is a nullable `language_tag`, allowed at the `profile` and
  `profile_device` scopes and resolved `profile_device` → `profile` →
  `default` (default `null`). An effective read therefore needs
  `X-Silo-Device-Id`, which `HomeClient` sends on every profile request.
- `null` means **match device**: follow the device's language list.
- The value is an **open tag** the server canonicalizes on write (`pt_br` is
  stored as `pt-BR`). The manifest's `app_languages` option set is an advisory
  floor; a client's picker lists the languages it ships plus a stored value it
  does not ship.
- It is separate from `playback.audio_language`, `playback.subtitle_language`
  and `catalog.metadata_language` (spoken / subtitle / metadata languages),
  which Astrid surfaces as their own settings and leaves untouched.
- The setting is read with `getSettingsEffective`
  (`GET /api/v2/settings/values/effective`), the same read the Settings page
  uses; a Settings write (`updateSettingValue` / `deleteSettingValue`) answers
  the normalized value, which Astrid adopts at once without a second read.

Source: `docs/settings-api.md` ("App language"), `contracts/settings/v1/manifest.json`
(`ui.app_language`, `app_languages`) and `docs/architecture/i18n.md` in
https://github.com/Silo-Server/silo-translations / silo-server (inspected
2026-12-16).

### Resolution (Silo's documented client rules)

The interface language is resolved with the same precedence every Silo client
uses (`docs/architecture/i18n.md`, "Choosing the language at runtime"):

1. the profile's effective `ui.app_language`, when it names a language this
   build ships (`AppLanguage.match`):
   - exact tag (case-insensitive, `_` folded to `-`);
   - a regional tag matches its own shipped variant (`pt-PT`), else the
     language (`es-MX` → `es`; `pt` → `pt-BR`, the language's default region);
   - Chinese matches by script: `zh`, `zh-CN`, `zh-SG` → `zh-Hans`; `zh-TW`,
     `zh-HK`, `zh-Hant` → `zh-Hant`; a script the build does not ship under
     Chinese does not fall through to the other one;
   - Norwegian sent as `no` → `nb`; Nynorsk (`nn`) has no shipped variant and
     falls through;
   - pseudo-locales (`en-XA`, `ar-XB`) and private-use tags (`x-…`) never
     select a real language;
2. when the profile has no stored value ("Match device"), the device's
   language list (`AppleLanguages`), matched only against languages this build
   ships;
3. otherwise English.

A stored tag that matches nothing this build ships falls back to **English**,
not the device list: `ui.app_language` is an open tag shared by every client
and its `app_languages` option set lists every language Silo's clients ship,
so a value stored from another client (or Silo's web admin) can name a
language Astrid does not translate; the profile asked for that language, so
Astrid shows English until it ships it. This is a deliberate deviation from
Silo's general "fall through to the next candidate" rule for a stored value
(see `i18n.md`, "Choosing the language at runtime"). The Settings row
explains the fallback. Astrid currently ships only English. The Settings app-language picker lists Silo's full `app_languages`
option set but disables (does not offer) the languages Astrid does not ship,
so the choice can only be one Astrid can display; media-language settings
(`playback.audio_language`, `playback.subtitle_language`,
`catalog.metadata_language`) keep the full option set.

### How the language is applied

- **Native (SwiftUI / AppKit)**: `AppLanguageEnvironment` writes the resolved
  tag to `AppleLanguages` so `String(localized:)`, SwiftUI literals, date and
  number formatting and the `WKWebView`'s `navigator.language` follow. The
  device's own list is kept separately (`AstridSystemLanguages`) so "Match
  device" still means the system language after a relaunch. Native code that must
  switch without a relaunch (the player chrome, dialogs, models) looks up
  through `L10n` using the active language and the English source message.
  `ContentView` and the native
  player observe the environment so they redraw on a change.
- **Hosted frontend (React)**: the resolved tag is sent additively on
  `app.stateChanged`'s snapshot (`language`) and on a change as
  `app.languageChanged`; React applies it to its catalog and re-renders
  (`useLocale`), so the open screen updates without a relaunch. Settings
  manifest text comes from the payload. Swift uses `title_key` and
  `title_args` to personalise built-in section names. Dynamic media titles,
  library names and provider names retain their original wording.
- **Formatting**: dates, times and counts follow the active language
  (`L10nFormat` natively, `formatDate`/`formatCount`/`formatInstant` in the
  frontend). The native formatting locale is the device locale when it speaks
  the active language, else the active language with the device's region.
- **Requests**: `SiloClientIdentity.apply` sends `Accept-Language` with the
  language on screen, as Silo's architecture describes (a hint for
  request-scoped text; profile-bound text uses `ui.app_language`).

### When it refreshes

The preference is re-read with the profile's effective settings:

- when the profile's Home becomes active (`makeHome` → `refreshAppLanguage`),
  before its first screen settles;
- from full Settings reads — `preferences.state`, `preferences.sync`, the
  `ui.app_language` write/reset (the server's normalized value is adopted);
- when the connection is restored after an interruption;
- when Astrid returns to the foreground (`NSApplication.didBecomeActiveNotification`)
  with a profile active — a change made in Silo's web admin or on another
  device takes effect then;
- on sign-out the device language list decides again.

### Interface text

Astrid uses English source text for native and hosted messages. The
[interface text workflow](../CONTRIBUTING.md#interface-translations)
describes how to add a locale to both layers. A stored unsupported tag
remains intact when the interface falls back to English.

## 11q. Continue Watching refresh after playback

A playback stop writes the profile's watch state, and continuing is a
server-side consequence of those writes: the stop's final progress sample
completes or advances the item (Silo's own thresholds — 90 % watched marks an
item watched and clears its resume point; below 5 % of the runtime discards
the resume point — the client does not replicate), so Continue Watching and
Next Up change server-side. Astrid follows Silo Web's playback-surface refresh
and its two documented triggers, and never duplicates the progress rules:

- **The stop settled (this session).** The player's exit (`PlaybackStage.stop`)
  ends the playback session with `PlayerSession.finish(onStopSettled:)`: the
  final progress sample is sent on the documented
  `DELETE /api/v2/playback/{session_id}` (body `{installation_id, stop_id,
  final_sample}`; one retry replays the same `stop_id`, §2.6 of PLAYBACK.md),
  and the settled callback runs once that request has answered or failed (or
  after a bounded 5 s wait, so an unreachable server cannot hold the refresh
  back forever). The native session then invalidates its playback-derived page
  caches (Home, library/browse/section/for-you/collection grids, title models
  refresh their watch state in place) and emits the bridge event
  `playback.stopped` (`WebPlaybackStoppedPayload`, schema
  `playback.stopped.v1`, carrying the stopped item's `itemID`/`seriesID`
  when known). The hosted frontend re-reads Home quietly (`home.layout`) and
  its visible screen, keeping the current route, scroll position and screen
  state untouched — the page the viewer returned to is never remounted and
  never shown stale progress (the previous read happened while the stop was
  still in flight).
- **A stop landed from any client (Silo's realtime `user_state` channel).**
  Silo publishes `user_state.changed` on the profile's `user_state` channel
  when a playback stop's writes produce watch state; the event carries
  `playback_stopped: true` (and the movie/episode `content_id` and episode
  `series_id`). Astrid's session events socket (`RealtimeEventsModel`,
  `docs/realtime-api.md` §"Playback stop events") now also subscribes to
  `user_state` (offered to every authenticated profile bound to a profile, as
  `watch:read`; a connection that does not offer it just does not request it).
  The bridge forwards a `change: "progress"` event with `playback_stopped:
  true` as `playback.progressChanged` (`WebPlaybackProgressChangedPayload`,
  `playback.progressChanged.v1`), which runs the same quiet re-read; ordinary
  progress heartbeats/progress sync omit the flag and are left to the
  frontend's own cadence. The server documents this event as best effort; a
  socket reconnect re-reads the listings (§11g-1).
- **A title was marked watched or unwatched on any client.** Silo sends
  `user_state.changed` with `change: "watched"` once per title, so marking 40
  titles sends 40 events. Astrid gathers them for half a second, then drops the
  same caches and emits one `catalog.titleChanged`. This keeps server
  collections that hide watched titles current. Astrid's own marks are echoed
  here too and cause one extra quiet re-read.

The same refresh runs the window event `astrid:playback-surface-changed`, so
browse, section-browser, library, search, collections, person and title screens
re-read their own command state quietly alongside Home.

Sources: `docs/realtime-api.md` ("Playback stop events", channel table
`watch:read` → `user_state`), `internal/api/handlers/playback.go`
(`persistStopAndHistory`, `persistProgress`), `internal/api/handlers/user_state_events.go`
(`userStateEventPayload`), `internal/userstore/threshold.go`
(`ProgressThresholds`/`ResolveProgressState`) and
`web/src/playback/WatchPlaybackChrome.tsx` / `web/src/player/hooks/usePlaybackSession.ts`
(`onSessionStopped`) of https://github.com/Silo-Server/silo-server (inspected
2026-12-16, main at `ae2ac8e`).

Implementation: `Astrid/Features/Playback/Presentation/PlayerSession+Progress.swift`
(`finish(onStopSettled:)`), `PlaybackStage.swift` (`onSessionStopped`),
`Astrid/Features/LibraryAdmin/ScanRealtimeFrame.swift` /
`ScanRealtimeClient.swift` / `RealtimeEventsModel.swift` (`user_state`
channel, `UserStateChangedEvent`), `Astrid/Web/WebSessionController+PlaybackStop.swift`,
`Astrid/Web/WebBridgeEvents.swift` / `WebFeatureDetailPayloads.swift` and
`Frontend/src/hooks/usePlaybackSurfaceRefresh.ts`.

## 11r. Release calendar

Astrid uses `getCalendar` (GET `/api/v2/calendar`) through the authenticated
Home client with Bearer authorization, JSON Accept, X-Profile-Id and, for
locked profiles, X-Profile-Token. There is no body or pagination. The query
uses inclusive local YYYY-MM-DD bounds (`start`, `end`, at most 31 days),
the Mac's IANA `timezone`, `filter` (following, trending or everything) and
optional `library_id`. Each Gregorian month fits in one request. The Calendar
response groups items under `events[].date`. Preserve those groups even when
`air_at` falls on another UTC day. Silo chooses the movie home release date,
watch state and badges. The standard authenticated read handles HTTP errors
including 401/403 and validation problems (422 for an invalid window, missing
profile or unknown zone). The screen offers a manual retry.

Evidence at Silo-Server/silo-server 569a261a (2026-12-17):
`docs/catalog-api.md` (Calendar movie dates), `docs/architecture/api-contract.md`,
`contracts/api/v2/openapi.json` (getCalendar, Calendar, CalendarDay,
CalendarEvent), and `contracts/api/v2/fixtures/get_calendar_{ok,profile_header_required,window_too_long}.json`.
The preset choices and movie or series links follow `web/src/pages/Calendar.tsx`
and `web/src/components/calendar/CalendarEventCard.tsx`. Astrid saves the
preset and poster/text choice locally on this Mac.

## 11s. Genre and year navigation and library filtering

Genres on a title detail screen open the title's library filtered by that
genre. Release years do the same on title pages, poster captions and the
featured title on Home, through `YearLink`. Only films and series link: Silo
documents an episode's year as its air-date year, and TV libraries list series
by their own year. A year is plain text when it is missing, 0, outside
1000 to 9999, or the profile has no library of that type. On the title grid it
would open, a year narrows the filters and order already in use. The destination library is chosen from the title's media type and the
page it was opened from: the originating library when it holds that media type
(for example a film opened from Films → Films), otherwise the profile's first
library of the matching type (`movies` libraries for a film, `tvShows` for a
series). The Library tab owns the same filter state as manual selection there:
a route-level list of `LibraryFilterPayload` criteria. The `library.browse` bridge command sends the criteria to native,
and `library.filters` reads the choices for the picker.

Operations used (both documented v2 reads, with Bearer authorization,
`X-Profile-Id` and `X-Profile-Token` when the profile is PIN-locked):

- `listCatalogItems` — `GET /api/v2/catalog?library_id=…&type=movie|series` plus
  the active filter query parameters, `sort` (`title`, `added_at`, `progress` or
  `plays`, with a leading `-` for descending; GET has no separate `order`
  parameter), `seek` for a window
  jump, and `limit`/`cursor`/`poster_width`. A
  `genre` parameter is Silo's implicit `{field: "genre", op: "contains"}` rule
  (array containment against the item's genres), so filtering happens on the
  server before paging and counting — never over the loaded page. `type` is
  `movie` for a film library and `series` for a TV library. The response is a
  `CatalogBrowseCollection` (`items`, `total`, `total_exact`,
  `page.next_cursor`); native models cache one paged list per source and filter
  set, keeping the separate cursors and preserving them when a title is opened
  and Back returns to the filtered library.
- A year is sent as `year_min` and `year_max` with the same value. The letters
  query takes only rules, so there it is `{field: "year", op: "is", value: 2019}`
  with a number. `getCatalogFilters` lists no years, so the Filters
  panel offers a year only while one is applied.
- Sort values: on a list sorted by progress or plays, each card's
  `sort_metrics` carries `progress_ratio` (0 to 1) or `play_count`. The poster
  shows it in place of the season count or year, in libraries and in
  collections whose saved sort applies. Show the server's value unchanged and
  never derive it from episode counts. A `progress_ratio` of 0 is a started
  show with no finished episode. Finished and untouched titles have none and
  sort last, and older servers may omit it; those cards keep their usual
  subtitle. The smart collection rule `in_progress` is narrower: it needs an
  episode part way through, so a show between episodes does not match even with
  a ratio above 0. See Silo's
  [catalog API](https://github.com/Silo-Server/silo-server/blob/2e56f6df4f84dc3ae25ef10fd17612e4acc4e96a/docs/catalog-api.md).
- `getCatalogFilters` — `GET /api/v2/catalog/filters?source=query&library_id=…&type=movie|series`.
  Its `genres`, `content_ratings` and `technical` lists feed the library's
  filter pickers. The lists are cached natively per library until
  catalog pages are invalidated (profile change, sign out, metadata change or
  playback state refresh).

The filter UI is a `FilterToolbar`: Genre has its own button, the other
criteria share the Filters panel, and removable active-filter chips sit below
with a `Clear all` action; filtered empty results offer `Clear filters`
while loading skeletons and failure retries follow the existing library states.
The bridge validates `filters` as an array of `{kind, value}` objects with
known kinds (`genre`, `year`, `content_rating`, `resolution`, `audio_language`,
`subtitle_language`; all but `genre` and `year` are sent as `groups` rules), non-empty
values (four digits for `year`) and one criterion per kind;
unknown criteria are a typed `invalid_payload` error rather than an
undocumented request. The `WebCatalogGridState` failure is surfaced by the grid
so a failed filtered read offers a retry instead of looking like an empty
library.

Other Silo clients informed the interaction: Silo web renders title genres as
links to `/library/{id}?tab=library&genre=…` and parses legacy `genre` params
into its catalog query definition (`web/src/pages/ItemDetail/DetailHero.tsx`,
`AudiobookContent.tsx`, `MangaContent.tsx`, `web/src/pages/libraryPageSearchParams.ts`,
`web/src/components/catalog/ActiveFilterBadges.tsx`); Silo Apple's browse
filtering lowers genres into structured catalog rules with removable chips and
clear-filters empty states (`iosApp/iosApp/Screens/Browse/Filtering/CatalogFilterState.swift`,
`CatalogQueryBuilder.swift`, `Screens/Browse/BrowseView.swift`). Astrid keeps
its own Mac presentation and reuses the same filter state for genre navigation
and the library picker.

Sources inspected 2026-12-20 against https://github.com/Silo-Server/silo-server
(main at snapshot cloned for this change): `docs/catalog-api.md` ("Filter
values", "Facet typeahead"), `contracts/api/v2/openapi.json` (`listCatalogItems`,
`getCatalogFilters`, `CatalogFilters`, `CatalogBrowseCollection`,
`CatalogFacetValue`), `contracts/api/v2/fixtures/get_catalog_filters_ok.json`,
and server `internal/apiv2/catalog_items.go` / `internal/catalog/catalog_parser.go`
(the `genre` query parameter becomes a `genre contains` rule).

Implementation: `Frontend/src/features/library/filters.ts`,
`Frontend/src/features/library/LibraryFilterBar.tsx`,
`Frontend/src/features/home/LibraryScreen.tsx`, `Frontend/src/features/home/HomeShell.tsx`,
`Frontend/src/features/detail/TitleDetailScreen.tsx`,
`Astrid/Features/Home/LibraryTabs.swift`,
`Astrid/Web/WebSessionController+LibraryTabs.swift`,
`Astrid/Web/WebLibraryTabsPayloads.swift` and `Astrid/Networking/SiloAPIEntryPoint.swift`.
Tests: `Frontend/tests/libraryFilters.test.tsx`,
`AstridTests/LibraryTabsTests.swift`.

### Alphabet navigation

The Library tab also offers a compact vertical `#`, A–Z index on the right of
the title grid. It is only shown while the library is ordered by title
(`Title A–Z` or `Title Z–A`); the library's other orders (`Recently Added`,
`Progress` and `Plays`, all descending) hide it. The default remains Silo's default
for a query-source library browse: title ascending. `GET /api/v2/catalog`
takes one `sort` parameter (the field, with a leading `-` for descending),
while the letters query body carries `order` (`asc`/`desc`). Every
`library.browse` request sends the explicit `sort` value and the same order is
sent to the letter index, so ascending and descending positions stay aligned.

- **Index**: `queryCatalogLetters` — `POST /api/v2/catalog/letters` with a JSON
  body carrying `library_id`, `type` (`movie`/`series`), `match: "all"`,
  the active filters as rule `groups` (a genre filter is
  `{field: "genre", op: "contains", value: …}`) and `order` (`asc`/`desc`).
  It answers `{ total, letters: [{letter, count, position}], runs:
  [{letter, position}] }`. `letters` gives the selectable letters and counts;
  `runs` maps a list position to its letter while scrolling, because a
  database collation can split a letter's titles into several runs. Silo
  files titles by their sort-title first character, folds accented Latin
  initials to their base letter, and files digits/symbols/other scripts under
  `#`, so sort titles and leading articles follow the server's conventions.
- **Gating**: `getCatalogSearchCapabilities.letter_index` must be true
  (`getCatalogSearchCapabilities` is read once per profile and cached until
  the page caches are cleared). A server answering `404`, `405` or `501` for
  the letters route, or not advertising the flag, returns `available: false`
  and the rail is hidden; the library grid stays fully usable.
- **Jumping**: selecting a letter seeks the same filtered, sorted library
  query (never a `name_prefix` filter) with the documented
  `listCatalogItems` `seek` parameter at a window starting 24 titles before
  the letter's `position`. A title already in the loaded window is a DOM
  scroll with no request. The native `LibraryCatalogModel` holds a contiguous
  window `[windowStart, windowStart + items.count)` of the complete result;
  `library.earlier` seeks the page above the window so scrolling up returns to
  titles before the jump, and the existing `library.browse` continuation pages
  below it. The full library is never loaded to compute or reveal letters.
- **Presentation**: the rail occupies its own trailing grid column beside the
  title grid (so it never overlaps cards or the scrollbar), is sticky while
  the library scrolls and sized from the available viewport height. It
  supports click, pointer drag across letters (previewing the letter and
  committing one jump on release), roving keyboard focus with arrows,
  Home/End and type-to-letter, `aria-current` for the top visible letter (or
  the pinned jumped-to letter until the viewer scrolls), dimmed/disabled
  `aria-disabled` entries with no titles, and live status announcements.
  Scroll tracking is `requestAnimationFrame`-throttled and only updates state
  when the visible letter changes.

Other Silo clients informed the behaviour: Silo web's `LetterBar`,
`letterIndex.ts` and `LibraryBrowse.tsx` (`useCatalogLetters`, `seek` windows,
runs and top-row letter tracking) and Silo Apple's `BrowseLetterIndex`,
`BrowseViewModel`, `CatalogPositionPager` and `APIv2CatalogLetters`
(`queryCatalogLetters`, alphabet rail, letter jumps); Astrid keeps its own
Mac presentation, sticky side rail and windowed pager.

Sources inspected 2026-12-20 against https://github.com/Silo-Server/silo-server
(main at snapshot cloned for this change): `docs/catalog-api.md` ("Letter
index", "Catalog query windows", "Facet typeahead"),
`contracts/api/v2/openapi.json` (`queryCatalogLetters`, `CatalogLetters`,
`CatalogLetter`, `CatalogLetterRun`, `CatalogLettersQuery`,
`listCatalogItems` `seek`/`sort`/`order`, `getCatalogSearchCapabilities`
`letter_index`), `web/src/components/catalog/LetterBar.tsx`,
`web/src/components/catalog/letterIndex.ts`,
`web/src/components/catalog/letterBarLayout.ts` and
`web/src/pages/LibraryBrowse.tsx`; and Silo Apple
`iosApp/iosApp/Screens/Browse/BrowseLetterIndex.swift`,
`BrowseViewModel.swift`, `CatalogPositionPager.swift` and
`Networking/APIv2/APIv2CatalogModels.swift`.

Implementation: `Frontend/src/features/library/alphabet.ts`,
`Frontend/src/features/library/LibraryAlphabetRail.tsx`,
`Frontend/src/features/library/filters.ts`,
`Frontend/src/features/library/LibraryFilterBar.tsx`,
`Frontend/src/features/home/LibraryScreen.tsx`,
`Frontend/src/features/home/HomeShell.tsx`,
`Frontend/src/components/common/PageContinuation.tsx`,
`Astrid/Features/Home/LibraryCatalogFilters.swift`,
`Astrid/Features/Home/LibraryCatalogModel.swift`,
`Astrid/Features/Home/LibraryTabs.swift`,
`Astrid/Web/WebSessionController+LibraryTabs.swift`,
`Astrid/Web/WebLibraryTabsPayloads.swift`, `Astrid/Web/WebBridgeMessages.swift`
and `Astrid/Networking/SiloAPIEntryPoint.swift`.
Tests: `Frontend/tests/libraryAlphabet.test.tsx`,
`Frontend/tests/libraryFilters.test.tsx`, `Frontend/tests/commandState.test.tsx`,
`AstridTests/LibraryAlphabetTests.swift`, `AstridTests/LibraryTabsTests.swift`.

### Letter filter in text search

Search results can be narrowed to titles filed under one initial. Astrid sends
`name_prefix` beside `q` on `listCatalogItems`: a lowercase letter, or `#`
(`%23` on the wire) for every initial outside A to Z. Silo matches it against
the sort title and keeps the original matches and their ranking, so Astrid
never filters loaded cards itself.

- **Gating**: no capability reports this. Before
  [Silo Server #2065](https://github.com/Silo-Server/silo-server/pull/2065) a
  server accepted `name_prefix` with `q` and ignored it. After the first search
  with results, `search.letters` repeats it once with `limit=1` and a prefix no
  title has. No results means the server applies the prefix; any result means it
  does not, and the filter stays hidden. The genre is left out of that request,
  because older servers did apply the prefix beside a rule. The answer is kept
  for the session, and a failed check is made again after a later search.
- **Scope**: the letter applies to titles, so people and Live TV channels are
  left out while it is set. A new query or scope clears it. Opening a title and
  coming back keeps it.
- **Limits**: a Meilisearch search ranks at most 1,000 titles and the letter
  narrows that window. The result count shows only when `total_exact` is true.
- **Cursors**: a cursor belongs to one query, scope, genre and letter. On
  `invalid_cursor`, `SearchModel` searches again from the first page, keeps the
  titles on show and passes over pages that add none.

Sources inspected 2026-12-27 at Silo Server `f515befee314`:
`docs/catalog-api.md` ("Catalog query windows", "Letter index") and
`contracts/api/v2/openapi.json` (`listCatalogItems`,
`CatalogSearchCapabilities`).

Implementation: `Astrid/Features/Search/SearchModel.swift`,
`Astrid/Features/Search/SearchClient.swift`,
`Astrid/Web/WebSessionController+Search.swift` and
`Frontend/src/features/search/SearchScreen.tsx`. Tests:
`AstridTests/SearchTests.swift`, `Frontend/tests/searchLetters.test.tsx`.

## 11t. Default library tab

Libraries can open on **Recommended**, **Library** or **Collections**. This is a
client-side Mac preference (not a Silo server setting), stored in `UserDefaults`
under a key scoped to the saved server, authenticated account and acting profile
(`DefaultLibraryTabStore`, `Astrid/Features/Home/DefaultLibraryTab.swift`), like
the sidebar arrangement and remembered profile. Existing users keep
Recommended. The preference is exposed to the interface in the app-state
snapshot (`defaultLibraryTab` and `collectionsAvailable`) and in the Settings
Navigation group through `preferences.set` / `preferences.reset`
(`astrid.defaultLibraryTab`, kind `segmented`); changing it does not reload
Home, a library or any other page. Returning to a library through its saved
route keeps the manually chosen tab, filters, sort and scroll position, and
explicit destinations such as a title's genre link keep their explicit
`tab: "library"` destination.

Collections availability was investigated against the current Silo server
rather than assumed. Silo's public v2 contract has no per-library Collections
flag or server-wide Collections switch:

- `getCollectionCapabilities` (`GET /api/v2/collections/capabilities`) is the
  only collections capability document. It is account/profile scoped and
  carries the common `state` (`available`, `disabled`, `not_configured`,
  `unsupported`) and `allowed`; the common capability adapter forces `allowed`
  false when the state is not `available`. Astrid's
  `CollectionCapabilities.isAvailable` therefore requires both
  `state == "available"` and `allowed == true` (the Collections page already
  used this document to show its unavailable state).
- `listUserLibraries` (`GET /api/v2/user/libraries`) returns only enabled,
  accessible libraries and has no collections capability member;
  `getLibraryCapabilities` is administrator-only and covers library management
  features (`realtime_monitoring`, `trickplay`, `ignore_unmatched`, `box_sets`,
  `episode_ordering`), not collections.
- `getLibraryCollections` (`GET /api/v2/library/{id}/collections`) is always
  registered for the viewer and requires only an enabled library in the
  profile's access scope; it returns curated server collections plus opted-in
  personal collections. Personal collection writes are gated by the collection
  capability fields, and profile library restrictions/title limits apply to
  the libraries and cards returned. There is no server configuration or
  feature flag that disables the library Collections tab itself.
- Silo web's `LibraryPage`/`LibraryHeader` always renders Recommended, Library
  and Collections tabs and accepts an explicit `tab` query parameter; the
  default is Recommended.

Astrid therefore keeps the library page's existing three manual tabs, offers
Collections as the default destination only while the acting profile's
`getCollectionCapabilities` document reports `available` and allowed, and
centralises entry resolution in
`Frontend/src/features/library/defaultLibraryTab.ts`
(`resolveLibraryEntryTab` / `resolveDefaultLibraryTab`). When a stored
Collections preference is unavailable (including after a server capability
change or a different server), entering a library falls back to the Library
tab. The selected preference itself is retained so it becomes effective again
if the server later offers Collections. The native controller reads the
capability once per profile (sharing the in-flight read, resetting with the
page caches), exposes availability on the snapshot, and updates it whenever
the `collections.capabilities` command answers. Only the active library tab's
content requests run: Recommended reads `listLibrarySections` only when
displayed, the title grid reads the catalog only when displayed, and
Collections reads `getLibraryCollections` only when displayed.

Sources inspected 2026-12-20 against
https://github.com/Silo-Server/silo-server (main at
`117e792bf8784d50f7813f7403e4c92d9a92a422`): `docs/collections-api.md`,
`docs/catalog-api.md`, `docs/libraries-api.md`,
`docs/architecture/api-contract.md` ("Discovery and capability detection"),
`contracts/api/v2/openapi.json` (`getCollectionCapabilities`,
`getLibraryCollections`, `listUserLibraries`, `UserLibrary`,
`CollectionCapabilities`, `LibraryCapabilities`), server
`internal/apiv2/personal_collections.go`,
`internal/apiv2/capability_response.go`, `internal/apiv2/library_views.go`,
`internal/api/handlers/library_views_service.go`,
`internal/api/handlers/collections_service.go`,
`internal/catalog/access_filter.go`, `internal/userstore/collection_pages.go`
and `web/src/pages/LibraryPage.tsx` / `web/src/components/LibraryHeader.tsx`.

Implementation: `Astrid/Features/Home/DefaultLibraryTab.swift`,
`Astrid/Web/WebSessionController+DefaultLibraryTab.swift`,
`Astrid/Web/WebPreferenceItem+Local.swift`, `Astrid/Web/WebAppState.swift`,
`Astrid/Web/WebSessionController+Settings.swift`,
`Astrid/Web/WebSessionController+SettingsGroups.swift`,
`Astrid/Web/WebSessionController+Collections.swift`,
`Astrid/Web/WebSessionController+Lifecycle.swift`,
`Frontend/src/features/library/defaultLibraryTab.ts`,
`Frontend/src/features/home/HomeShell.tsx`,
`Frontend/src/features/home/LibraryScreen.tsx`,
`Frontend/src/features/settings/SettingsOverlay.tsx`,
`Frontend/src/features/settings/settingsText.ts` and
`Frontend/src/bridge/types.ts`.
Tests: `AstridTests/DefaultLibraryTabTests.swift`,
`AstridTests/Web/WebBridgeContractTests.swift`,
`Frontend/tests/defaultLibraryTab.test.tsx`.

## 11u. Artwork delivery (images and portraits)

Silo publishes artwork as a URI reference (`docs/images-api.md`,
`contracts/api/v2/openapi.json` `poster_url`, `backdrop_url`, `logo_url`,
`still_url`, `photo_url`, `avatar_url`, `icon_url`, collection/library poster
URLs): either a direct object-storage URL (S3-compatible presigned
`X-Amz-*`, public, or Cloudflare token delivery) or a root-relative signed
server route (`/api/v2/artwork/...?exp=…&sig=…`), plus profile avatar paths
(`/profile-avatars/...`), plugin content/assets
(`/api/v2/plugin-content/...`), and `data:image/...` previews from the local
artwork picker. Silo's web frontend is served from the server origin, so a
root-relative path resolves there naturally. Astrid's `WKWebView` runs from
`file://`, where the same path resolved to `file:///api/v2/...` and never
reached the server; the absence of artwork requests in diagnostics was also an
instrumentation gap because `WKWebView` loaded images outside `URLSession`.

### Resolution and transport rules

- `ArtworkURLResolver` is the single rule for every native model, web payload
  and SwiftUI view. Absolute URLs keep their exact scheme, host, path and query
  byte-for-byte; root-relative paths join the acting server's base URL
  including a reverse-proxy path prefix (`https://example.com/silo` +
  `/api/v2/artwork/...`), without doubling an already-prefixed path. Relative
  references fail before dispatch when there is no valid server origin or the
  scheme is not `http`/`https`. No server address, storage host or artwork path
  is hardcoded.
- `ArtworkImagePipeline` fetches, decodes (ImageIO: WebP, PNG, JPEG, GIF;
  SVG accepted as a vector image), deduplicates concurrent requests, caches
  per server in memory and under
  `Caches/Astrid/Artwork/<server-identity>/`, and records diagnostics. Only
  successful decoded images are cached; failures are never cached.
- Silo credentials (`Authorization`, `X-Profile-Id`, `X-Profile-Token`) and
  client identity are attached only when the target matches the acting server
  origin **and** its path prefix, and no earlier redirect left that server. Direct
  object-storage and provider URLs never receive them. URLSession's automatic redirect following is disabled per
  task; the pipeline's single redirect loop evaluates every 3xx through
  `ArtworkRedirectPolicy`, rebuilds the next request so credentials attach
  only on the acting server, never downgrades HTTPS to HTTP and refuses
  non-http(s) targets. The existing `NSAllowsLocalNetworking` ATS exception is unchanged;
  plain HTTP remains limited to local-network servers and ATS failures are
  reported as transport diagnostics.
- The web host registers the private `astrid-artwork://` `WKURLSchemeHandler`
  backed by the pipeline. Bridge payloads still carry ordinary resolved
  http(s) URLs; `Frontend/src/utils/artworkSource.ts` wraps them only when the
  native bridge is present, and the CSP allows `astrid-artwork:`. Cover art
  keeps lazy loading and the previous-frame transition in `ArtworkImage`; the
  native player's backdrops, playing-next stills and PiP fallback use
  `ArtworkImageView` with structured task cancellation instead of `AsyncImage`.
- Every image-bearing bridge field (catalog cards, collections, title detail
  logo/poster/backdrop, season posters, episode stills, cast/person/search
  photos, profile avatars, preset avatars, plugin icons, metadata images,
  match candidates, calendar posters, admin stream posters and library
  collection cards) resolves against the acting server. Metadata preview
  `data:image/...` values pass through unchanged.

### Diagnostics

An artwork record is a `SiloDiagnosticRecord` with `artwork:
SiloDiagnosticArtwork?` (ordinary API records omit it, keeping the
`astrid.api-diagnostics.v1` shape): kind, media id, original and resolved URL
(redacted), active server origin/prefix, cache outcome (`memory_hit`,
`disk_hit`, `miss`), dispatch/completion flags, redirects, MIME type, byte
count and safe error code (`invalid_url`, `http_404`, `decoding_failed`,
`cancelled`, ATS transport code, …). `SiloRedactor.redactedURL` strips URL
user info and fragments and replaces sensitive query values (`sig`,
`X-Amz-*`, `X-Goog-*`, `verify`, tokens, keys, credentials) with
`<redacted>`; non-sensitive parameters such as `exp` or `size` remain.

Implementation: `Astrid/Artwork/` (`ArtworkURLResolver.swift`,
`ArtworkImagePipeline*.swift`, `ArtworkImageData.swift`,
`ArtworkImageScheme.swift`, `ArtworkImageView.swift`,
`ArtworkDiagnostics.swift`, `ArtworkPipelineSupport.swift`),
`Astrid/Web/WebArtworkSchemeHandler.swift`,
`Astrid/Web/WebSessionController+TitlePayloads.swift`,
`Frontend/src/utils/artworkSource.ts`. Tests:
`AstridTests/ArtworkURLResolverTests.swift`,
`AstridTests/ArtworkImagePipelineTests.swift`,
`AstridTests/ArtworkNetworkBehaviorTests.swift`,
`AstridTests/Web/WebArtworkPayloadTests.swift`,
`Frontend/tests/artworkSource.test.ts`.

## 11v. Catalog item batches

`getCatalogItemsBatch` (`POST /api/v2/catalog/items/batch`) returns up to 100
unique catalog cards per request, in request order, with each card's viewer
`user_state` (`played`, `is_favorite`, `in_watchlist`, `not_interested` and
series/season counts), ratings and `play_content_id` for series and seasons.
Accessible items come back in `items`; absent or inaccessible ids come back in
`missing_ids` without failing the request.

Source: `docs/catalog-api.md` ("Batch catalog card fetch"),
`contracts/api/v2/openapi.json` (`getCatalogItemsBatch`,
`CatalogItemsBatchBody`, `CatalogItemsBatchResult`) and `CatalogItem` in
https://github.com/Silo-Server/silo-server (inspected 2026-12-21).
`getCatalogSearchCapabilities` advertises `items_batch` when the operation is
served. Astrid gates batching on that flag and keeps the single-item reads for
older servers whose capabilities document omits it.

The client (`Astrid/Features/Home/CatalogItemsBatch.swift`) uses the ordinary
`catalog:read` profile request headers (bearer plus profile headers, never an
administrator credential), removes duplicate ids in first-occurrence order,
splits larger loads into bodies of at most 100 ids and concatenates the chunks
in request order. A chunk's `missing_ids` leaves accessible cards in place, and
a failed chunk keeps the successful chunks while falling back only for the
failed chunk's ids.
`CatalogCard` decodes `play_content_id` and `not_interested` alongside the
existing viewer flags and rating overlay members.

The title page uses the batch read to load every episode's favourite and
watchlist flags in one request per 100 episodes instead of two single-item
`getFavoriteMembership` / `getWatchlistMembership` requests per episode. A
capability read failure or older server keeps the existing per-episode path.
Tests: `AstridTests/CatalogItemsBatchTests.swift`.

## 11w. Content tab settings

The Settings Content tab's four profile-scope preferences are applied by
Astrid rather than left as server-only writes:

- **Metadata language** (`catalog.metadata_language`) — Silo resolves localized
  titles, descriptions and artwork on every profile read from this setting, so
  Astrid needs no parallel language store. Writing or resetting it drops the
  cached localized pages (`invalidateLocalizedContent`) and emits
  `catalog.localizationChanged`, which re-reads the visible screen (Home,
  library, search, title, person, collection view and editor, section and
  calendar). The
  picker also offers `x-silo-original` ("Original language") from manifest
  revision 3, which Silo resolves per item's original language.
- **Show advisory age** (`catalog.show_advisory_age`) — movie and series detail
  pages carry the server's `advisory_age` and `advisory_source`; the optional
  badge (with the source attribution and tooltip) is drawn only while the
  profile enables the setting. It never affects playback or profile limits.
- **Blur unwatched episode images** (`catalog.hide_unwatched_episode_images`)
  and **Hide unwatched episode descriptions**
  (`catalog.hide_unwatched_episode_overviews`) — Silo leaves episode payloads
  untouched for shared caching, so the client applies both rules. An episode is
  unwatched while it is neither played nor in progress (missing watch state
  counts as unwatched; a card or collection item whose server progress says
  `in_progress` counts as started even with a zero or absent position). Episode
  stills are blurred on poster/landscape cards
  (including Continue Watching and Next Up), season rows, episode detail
  artwork and the player's Next Up card; descriptions are hidden on season
  rows, episode detail (behind the same reveal affordance as Silo Web), search
  matching and the playing-next card. Series and season artwork and overviews
  are untouched.

Image provenance (`poster_is_episode_still`, `backdrop_is_episode_still` and
`still_is_episode_still`) is decoded end to end and selects the provenance of
the URL actually displayed (for example a backdrop falling back to a poster).
Absent provenance is protected conservatively; only `false` stays visible.
`preferences.appearance` carries the three boolean presentation settings to the
hosted frontend and changes refresh it live; the active native player adopts
the spoiler switches too.

Sources: `contracts/settings/v1/manifest.json` (revision 38),
`docs/settings-api.md`, `docs/catalog-api.md` ("Episode spoiler protection",
"Advisory age", "Description translation") and `docs/architecture/i18n.md` in
https://github.com/Silo-Server/silo-server (inspected 2026-12-22).
Implementation: `Astrid/Features/Shared/EpisodeSpoilers.swift`,
`Astrid/Web/WebSessionController+ContentSettings.swift`,
`Astrid/Web/WebSessionController+Settings.swift`,
`Astrid/Features/Playback/Presentation/PlayingNext.swift`,
`Astrid/Features/Playback/Presentation/PlayerPlayingNextCard.swift`,
`Frontend/src/episodeSpoilers.ts`,
`Frontend/src/advisoryAge.ts`,
`Frontend/src/components/media/PosterCard.tsx`,
`Frontend/src/features/detail/TitleDetailScreen.tsx`,
`Frontend/src/features/home/HomeScreen.tsx`. Tests:
`AstridTests/EpisodeSpoilerTests.swift`,
`AstridTests/ContentTabSettingsTests.swift`,
`AstridTests/Web/WebSessionControllerContentSettingsTests.swift`,
`Frontend/tests/episodeSpoilers.test.ts`,
`Frontend/tests/posterCard.test.tsx`, `Frontend/tests/episodeRow.test.tsx`.

## 11x. Live TV

Inspected at Silo Server `c682ea51cdcbeabd898f21dab9c6c77377c385af`:
`docs/tv-api.md`, the `TV*` schemas in `contracts/api/v2/openapi.json` and the
`tv_*.json` fixtures. Playback of a channel is in PLAYBACK.md §20.

| Operation | Used for |
|---|---|
| `GET /tv/capabilities` | Availability, live support, HEVC, stall reports, Home rows |
| `GET /tv/on-now`, `GET /tv/guide` | The Live TV page, Home rows, the player's channel list |
| `GET /tv/programs/{id}` | Programme details |
| `GET /tv/collections`, `GET /tv/groups` | The channel picker and the customise sheet |
| `PUT` and `DELETE /tv/favorites/{id}` | Favourite channels |
| `PUT` and `DELETE /tv/hidden-collections/{id}` | Collections hidden from the profile |
| `GET` and `PUT /tv/home-rows` | On Now rows on Home, saved with `If-Match` |
| `POST /tv/channels/{id}/tune` | What a scheduled channel has on air |
| `/tv/channels/{id}/session`, `/tv/sessions/{id}` | Live sessions |

- **Availability.** The sidebar, Home rows and channel search show Live TV only
  while the capability says `state: available` and `allowed: true`. `allowed`
  alone can be true on a server that has it turned off. The capability is read
  again with its ETag on every `tv.guide_changed`, whatever its revision, and on
  a wake, a reconnect, a return to Astrid and each visit. The `tv` subscription
  lasts as long as the profile's session, since a first channel can arrive with
  no Live TV on screen. A change during a read is followed by another read.
- **Losing access.** An open Live TV page stays and says why when the server has
  it turned off, not set up, closed to the profile or not at all (`404` or
  `501`). The sidebar keeps the viewer's place for it, so it comes back where it
  was. A failed read never hides it.
- **Lists.** Pages use `offset`. They join only while `lineup_revision` is the
  same. When it moves, everything on show is read again and replaced at once.
  A guide window is at most six hours. A page the server cuts short in time is
  completed from where it stopped.
- **Search.** Astrid's own search asks `on-now` with `q` beside the catalogue,
  so it finds channels by name, number and what is on now or soon. It is left
  out where there is no Live TV and when the search is kept to films, series,
  episodes or a genre. A failed channel search never hides catalogue results.
- **Time.** Instants cross the bridge as epoch milliseconds with the server's
  clock offset. The guide shows this Mac's time zone until the viewer picks
  one, because the server's default `UTC` says nothing about where they are.
- **Settings.** `tv.timezone`, `tv.on_screen_logos` and
  `tv.live_buffer_seconds` are in Settings → Live TV. The buffer is offered only
  when the capability carries `live_buffer_default_seconds`. `tv.last_channel` is
  written for the device after a channel plays. Resume at live in the same
  section belongs to Astrid and is never sent to the server (PLAYBACK.md §20).
- **Events.** The `tv` channel of the events socket refreshes the lists on a
  lineup, guide or collection change. `tv.session_ended` reaches the player.
  The lists also refresh when a programme ends, so a missed event is not lost.
- **Unknown values.** Unknown members, statuses and refusal codes never fail a
  decode. A guide cell of an unknown status reads as nothing scheduled.

Direct delivery and startup were checked at Silo Server `878cd81c9c73fa17494292ac6c96f02f61e74619`
against [the native TV contract](https://github.com/Silo-Server/silo-server/blob/878cd81c9c73fa17494292ac6c96f02f61e74619/docs/tv-api.md#the-stream-as-it-came),
the v2 OpenAPI TV operations and `tv_live_session_direct.json`.
The following profile-authenticated operations have no pagination.

- `getTVCapabilities` advertises optional `live_direct`. Only then may
  `startTVLiveSession` send `client_capabilities.direct` in its JSON body.
  A 422 `validation_failed` or 404 on the stream triggers one new attempt
  without direct delivery and a capability refresh before the next channel.
- When `getTVCapabilities` returns `live_quick_start: true`, a starting
  session uses `GET /api/v2/tv/sessions/{session_id}?wait_seconds=10`.
  The optional query in `getTVLiveSession` holds the request until readiness,
  termination or timeout. Astrid gives it 15 seconds. A failed wait, including
  422 `validation_failed`, falls back to an immediate ordinary read and then
  one-second polls for that session. The heartbeat runs independently.
  This capability also permits `client_capabilities.quick_start`, which
  Astrid omits pending Mac playback verification (PLAYBACK.md §20).
- `getTVLiveSession` and `heartbeatTVLiveSession` return the same session
  shape as start. For `delivery: "direct"`, GET the signed `stream_url`
  without credentials or Range. It is an open MPEG-TS response. A 503 can
  carry `Retry-After`, and 410 ends the grant. Both `stream_url` and the HLS
  `master_url` are redacted and confined to the server's `/api/v2/tv/live/`.
- `stopTVLiveSession` deletes a direct session with `?release=true`. Retry
  the ordinary DELETE if an older server refuses the query with 422.

## 11y. Silo Wrapped

Inspected at Silo Server `f515befee314629ff5737aae5627a611014086c8`:
`docs/history-api.md`, the `Wrapped*` schemas in `contracts/api/v2/openapi.json`
and the `*_wrapped_*.json` fixtures. All three operations take the bearer
token, `X-Profile-Id` and the profile token when the profile is locked.

| Operation | Used for |
|---|---|
| `GET /history/wrapped/capabilities` | Whether History offers the recap, and whether invitations work |
| `GET /history/wrapped` | One year's report, for `year` and the Mac's IANA `tz` |
| `POST /history/wrapped/invitation` | Claiming or dismissing the seasonal prompt |

- **Availability.** A present on the History page opens the recap all year, and
  in season it also sits in the toolbar. Both appear only for
  `state: available` with `allowed: true`. An older server's `404`, an
  unsupported store and a refused session all hide them.
- **Report.** Never cached, and never filled in from local history. An answer
  that arrives after the profile or server changed is dropped. A highlight the
  server omits has no scene, so it never reads as zero. The story says when time
  is estimated and what the totals leave out. `first_watched_at` decides whether
  an earlier year can be opened. Titles carry no catalogue id, so they do not
  link to their pages.
- **Invitation.** Offered only with `invitations: true`, from 17 December through
  16 January in the Mac's time zone. January invites to the year before. The
  prompt hangs a gift tag on the toolbar present. Astrid claims it once the page
  is clear of dialogs, menus and the player, because Silo awards one prompt per
  profile and year. The write is never retried, and a lost answer counts as
  hidden. A prompt already won is kept in memory until the viewer answers it.
  Opening the recap first sends `dismiss`.
- **Not included.** Server Wrapped for administrators, and sharing or export.

## 12. Source inspection

Use public server source only to clarify the published contract. Never depend
on internal routes, the server database, web scraping, frontend internals,
binary decompilation or reverse engineering.

## 13. Native client reference

[Silo Apple](https://github.com/Silo-Server/silo-apple) is secondary evidence
for Apple integration. The published server contract takes precedence.
Keep Astrid’s interface Mac-specific.

## 14. Missing capabilities

After checking the sources above, record the missing capability, its effect
on users and a proposed documented API addition. Avoid undocumented workarounds.

## 15. Contract changes

Record the upstream SHA or contract revision where practical. Update models,
fixtures and tests together. Review compatibility, authentication and playback.

## 15a. Personal actions, requests and shuffle

These go through the `personal.*` bridge commands
(`WebSessionController+PersonalState.swift`). `personal.support` reads the
capability documents first, and an action the server does not offer is not shown.

| Feature | Operations |
|---|---|
| Star rating | `getRatingsCapability`, `setRating`, `deleteRating` (1 to 10, shown as half stars) |
| Not Interested | `getNotInterestedCapability`, `markNotInterested`, `unmarkNotInterested`; films and series only |
| Remove from History | `removeHistoryEntries` with `item` or `show`. Never repeated on a lost answer, since a second removal could take a newer viewing |
| Audio and subtitles by library | `listLibraryPlaybackPreferences`, `updateLibraryPlaybackPreference`; null inherits |
| Media requests | `getRequestStatus`, `searchRequestMedia`, `listMyRequests`, `createRequest`, `cancelRequest` |
| Notifications | `getNotificationCapabilities`, `listNotifications`, `markNotificationsRead` up to the page's `read_cutoff` |
| Box set on a film's page | `getCatalogItemBoxSet` |
| Shuffle | `getShuffleCapability`, `createShuffle`, `advanceShuffle` |
| Edit Home | `getProfileSectionSettings`, `listProfileSectionOverrides`, `replaceProfileSectionOverrides`, `resetProfileSectionOverrides`, `listSectionRecipes` |

`getRatingsCapability` also names the rating sources the administrator shows.
Collection sorts by any other are not offered, because Silo ignores them.

Edit Home keeps nothing on the Mac. A save reads the page again, applies only
what the viewer changed and names only those rows in `listed_ids`, so Silo keeps
every other override. It needs `scoped_override_replace` from
`getProfileSectionFlags`. Silo sends no event for a Home change, so other clients
show it when they next read Home. Rows that need titles, rules or collections
picked first cannot be added in Astrid, and On Now rows are not editable there.

Sign-in offers a provider choice when `listAuthProviders` has more than one that
takes a password, and `requestPasswordReset` when `getPasswordResetCapability`
allows it. Silo does not say whether the account exists, and neither does Astrid.

`user_state` events for favourites, the watchlist, history, dismissed Home cards
and Not Interested, and `user_settings` events for any setting, refresh what is
on screen after half a second without a repeat.

## 16. Verification

Cover successful responses, documented errors and unsupported behaviour
with contract tests. See [Testing](TESTING.md).

## 17. Appearance settings

Astrid reads the acting profile's effective values and the server's
`GET /api/v2/settings/overlay-config` defaults. See the upstream settings
manifest, `docs/settings-api.md`, `docs/architecture/card-overlays.md` and
the card-presentation and card-overlays schemas. A successful appearance
write or reset prompts the browsing UI to read the resolved settings again.

- Text size, weight, contrast and poster size write a device override. The
  poster-size object always sends the required retired caption value
  `title_metadata`. Title art stays in Appearance → Saved by Silo and follows the
  profile-first rule. Switching from All devices to This Mac saves the device
  value before removing the profile override.
- Date and clock formats, interface language, badge visibility, counts on
  unstarted shows, quick-action visibility and action selection are profile
  choices. The watch-status corner remains independent of badge visibility.
- Hidden controls are the deprecated `ui.theme`, `ui.custom_theme_vars`,
  `ui.custom_css` and caption choice, plus the web-only editor for
  `ui.card_overlays`. Astrid reads that document without editing it. Its
  poster renderer uses text badges for available catalog fields. Uploaded
  marks, advanced styling and badges without corresponding card data are
  not fully reproduced.

## 11z. Changes to several titles

`bulk.apply` makes one change to every selected title
(`Astrid/Features/Home/BulkTitleEdit.swift`).

| Change | Operation | Offered when |
|---|---|---|
| Watched, unwatched | `patchWatched` (`PATCH /api/v2/watched`) | `batch_watched` in `getProgressCapabilities` |
| Favourites | `patchFavorites` (`PATCH /api/v2/favorites`) | `batch_favorites` in `getPersonalListCapability` |
| Watchlist | `patchWatchlist` (`PATCH /api/v2/watchlist`) | `batch_watchlist` in `getPersonalListCapability` |
| Add to or remove from a collection | `patchCollectionItems` (`PATCH /api/v2/collections/{id}/items`) | `items_batch` in `getCollectionCapabilities`, on the profile's own manual collections |
| Remove from History | `removeHistoryEntries` with several `targets` | Always, on History |
| Refresh Metadata | `refreshAdminItemMetadata`, once per title | The account may edit metadata |

Source: `contracts/api/v2/openapi.json` in
https://github.com/Silo-Server/silo-server (inspected 2026-12-28). Silo has no
operation that edits metadata fields of several titles, so Astrid offers none.

- PATCH requests send titles in groups of 100, the documented cap of the first three
  operations. A collection accepts 500 but uses the same groups.
- A `PATCH` applies to its whole group or to none of it. One title that is gone
  or hidden refuses the group with `404`, and an unsuitable one with `422`.
  Astrid halves a refused group to find the title, for at most 40 extra
  requests.
- An outage or an ended session stops the remaining groups.
- For PATCH, the answer lists every title as changed or failed, with the first reason. The
  page deselects the changed ones and keeps the rest selected.
- A refresh takes up to 25 titles, because Astrid follows each job to its end.

Tests: `AstridTests/BulkTitleEditTests.swift`,
`Frontend/tests/titleSelection.test.tsx` and
`Frontend/tests/downloadSelection.test.tsx`.

### Batch History removal

Verified against [Silo 99a7e16](https://github.com/Silo-Server/silo-server/tree/99a7e168d6c2af4f7847b566bf4492939e7f22bb),
`docs/progress-api.md`, `docs/architecture/api-contract.md` and the v2 OpenAPI
operation `removeHistoryEntries`. The fixture `remove_history_entries_not_found.json`
covers a missing target. There is no mixed-success response body.

Astrid sends the confirmed selection once to `POST /api/v2/history/remove`
with account authentication, `X-Profile-Id` and, for locked profiles,
`X-Profile-Token`. Each `HistoryRemoveInputBody.targets` entry names a
`content_id` and uses `item`. Silo expands a series or season to its episodes.
Only the separate whole-show action widens a season or episode to `show`.

A `204` can silently skip inaccessible or missing targets. A `404` means none
were accessible, though older servers can also refuse a mixed batch. Neither
response identifies individual outcomes. Astrid invalidates the acting
profile's progress views and reloads History before reporting the batch result.
A lost response also triggers a read. Repeating the write would choose a new
cutoff and could hide a later viewing.
