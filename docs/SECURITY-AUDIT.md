# Security audit

Audited 27 December 2026 at Astrid 0.8.0 (`76bd3e0d`), against Silo Server
[`f515bef`](https://github.com/Silo-Server/silo-server/tree/f515befee314629ff5737aae5627a611014086c8)'s
v2 OpenAPI document and playback protocol. Sign-in was audited separately in
[Authentication audit](AUTHENTICATION-AUDIT.md) and rechecked here.

The audit read the code at each boundary, reproduced suspected flaws and fixed
the ones that were real. It was not a penetration test, and it does not show
that no other flaw exists. [Not verified](#not-verified) lists what it could
not cover.

## Summary

| ID | Finding | Severity | State |
| --- | --- | --- | --- |
| AST-01 | Three clients sent private data on to a redirect's target | Medium | Fixed |
| AST-02 | An out-of-range JSON number crashed the app | Medium | Fixed |
| AST-09 | Any local process could load code into the released app | Medium | Fixed in the workflow, unreleased |
| AST-03 | Response bodies and image sizes had no limit | Low | Fixed |
| AST-04 | A playback plan could name a local file or another protocol | Low | Fixed |
| AST-05 | Artwork credentials could leave the server's path prefix | Low | Fixed |
| AST-06 | The unified log named servers, titles and artwork | Low | Fixed |
| AST-07 | Household photos stayed on disk after sign-out | Low | Fixed |
| AST-08 | Anyone on the network could repeat the phone remote prompt | Low | Fixed |
| AST-10 | A crafted subtitle line froze the player | Low | Fixed |
| AST-11 | Development packages had known vulnerabilities | Low | Fixed |
| AST-13 | Forgetting a server left its session active there | Low | Fixed |
| AST-14 | A verified PIN outlasted a profile switch | Low | Fixed |
| AST-12 | The release job ran actions from movable tags | Informational | Fixed |

No Critical or High finding was confirmed. The [open risks](#open-risks)
include one rated Medium: releases have no Developer ID signature.

## Confirmed and fixed

### AST-01: private data followed redirects (Medium)

- **Code**: `SubtitleBrowseClient` (upload), `WebSocketScanRealtimeClient`,
  `BandwidthProbeClient`. Every other client already refused redirects.
- **Evidence**: with two loopback servers, a 307 made `URLSession` send the
  `X-Profile-Token` PIN proof, the request body and the one-use events ticket
  to a different origin. It removed only `Authorization`.
- **Exploitability**: needs the Silo server, or a proxy in front of it, to
  answer one of these routes with a redirect.
- **Impact**: another host receives the PIN proof, a subtitle file or an events
  ticket.
- **Fix**: `URLSession.boundedData`, which every API request now uses, refuses
  redirects. The events socket's session refuses them too. The speed test
  follows its redirect because the contract documents a 307 to a proxy, but
  drops the account, profile and device headers when the origin changes and
  never moves from HTTPS to HTTP.

### AST-02: out-of-range numbers crashed the app (Medium)

- **Code**: `PlaybackContractDecoder.integer`, the player clock, resume times,
  skip labels, progress writes, offline runtimes, settings options and the
  bridge's integer fields.
- **Evidence**: `Int(_: Double)` stops the process for `1e300`, and the decoder
  also accepted the string `"nan"`. Both are valid JSON values.
- **Exploitability**: needs a hostile or faulty server, or someone altering
  plain HTTP traffic.
- **Impact**: the app quits. A bad value in a saved manifest could quit it again.
- **Fix**: contract integers that fit no `Int` are treated as missing, the
  bridge rejects them, and values for display saturate.

### AST-09: the released app accepted injected code (Medium)

- **Code**: `.github/workflows/release.yml` built with
  `ENABLE_HARDENED_RUNTIME=NO`.
- **Evidence**: a build with the workflow's exact settings and a test bundle
  identifier loaded a library through `DYLD_INSERT_LIBRARIES`. The library ran
  inside Astrid's sandbox container.
- **Exploitability**: needs malware already running as the same user.
- **Impact**: that code acts as Astrid, so it can reach Astrid's container and
  Keychain sessions without the prompts another app would meet. Keychain access
  was inferred from the shared code identity, not demonstrated.
- **Fix**: the workflow turns the hardened runtime on and adds
  `disable-library-validation`, which an ad-hoc app needs to load Sparkle. The
  same injection then failed and the app still started. The workflow now fails
  if the runtime flag is missing or `get-task-allow` is present. Copies already
  released stay exposed until people update.

### AST-03: response size (Low)

- **Code**: `SiloDiagnostics.send`, `ArtworkImagePipeline`, `PlaybackControl`.
- **Evidence**: bodies were buffered in full. The 32 MiB artwork limit was
  checked only afterwards, and nothing checked an image's declared dimensions.
- **Exploitability**: a hostile server, or an image host that a metadata
  provider names.
- **Impact**: memory exhaustion.
- **Fix**: bodies stop at 64 MiB, artwork at 32 MiB and subtitle files at
  128 MiB. Images over 100 megapixels are refused before decoding.

### AST-04: media addresses (Low)

- **Code**: `PlaybackContractDecoder`, `TitleThemeMusicModel.resolve`,
  `PlaybackAPIClient.resolveProbeURL`.
- **Evidence**: an absolute plan URL reached the engine with any scheme.
  AetherEngine opens `file:` URLs and passes unknown schemes to FFmpeg.
- **Exploitability**: needs a hostile server. The sandbox limits the files.
- **Impact**: the server chooses a local file for FFmpeg to parse, or a
  protocol outside App Transport Security. No way to send the content back was
  found.
- **Fix**: server-supplied media, theme and speed test URLs must be HTTP or
  HTTPS. Downloads still play local files, which never use this decoder.

### AST-05: artwork credentials (Low)

- **Code**: `ArtworkURLResolver.isSameServer`, `ArtworkImagePipeline`.
- **Evidence**: for a server at `/silo`, the address `/silo/../other` counted
  as the server and received the bearer token. An image host could also
  redirect back to a Silo route, and the token was attached to that request.
- **Exploitability**: needs a hostile artwork address, and a second app on the
  same origin for the first case.
- **Impact**: the token reaches that app, or an image host triggers a signed-in
  `GET` of its choice without seeing the answer.
- **Fix**: dot segments, escaped or not, are outside the prefix. Once a request
  has visited another host, the rest of its redirects carry no credentials.

### AST-06: log privacy (Low)

- **Code**: `ThemeMusicLog`, `SiloDiagnostics.log`.
- **Evidence**: both wrote server hosts, title identifiers or artwork paths as
  `public`. Other administrators and a sysdiagnose can read these entries.
  Signatures and tokens were already redacted. Help ▸ Copy Astrid Diagnostics
  was not affected.
- **Fix**: theme music lines are private and debug-level. Artwork log lines
  keep the outcome and drop every address and identifier.

### AST-07: photos kept after sign-out (Low)

- **Code**: `ArtworkImagePipeline`, `WebSessionController.signOut`,
  `ServerManager`.
- **Evidence**: sign-out cleared the profile photo cache but not the shared
  artwork cache, which can hold the same photos.
- **Impact**: someone with access to the Mac account can still see them.
- **Fix**: signing out, a revoked session and forgetting a server remove that
  server's cached artwork from memory and disk.

### AST-08: repeated remote prompts (Low)

- **Code**: `PhoneRemote`.
- **Evidence**: with Silo Remote on, a denied device could reconnect at once
  and raise the prompt again, without limit.
- **Impact**: a viewer may allow it to stop the prompts. An approved device can
  only see and control the current title.
- **Fix**: an unapproved request blocks new ones for 30 seconds.

### AST-10: subtitle parsing time (Low)

- **Code**: `SubtitleDocument.cues`.
- **Evidence**: removing `{...}` blocks with regular expressions took 0.8 s for
  4,000 open braces on one line and 9 s for 16,000. Fallback ASS parsing runs on
  the main actor.
- **Exploitability**: needs a crafted subtitle, which can come from a
  third-party subtitle provider, that the styled renderer rejects.
- **Impact**: the app freezes.
- **Fix**: one linear pass with the same results.

### AST-11: development packages (Low)

- **Evidence**: `npm audit` reported 3 critical, 2 high and 3 moderate
  advisories in Vite, Vitest, jsdom and packages they install. The shipped
  packages had none.
- **Exploitability**: affects a developer's Mac or CI, not the app. The
  development server listens on loopback only.
- **Fix**: Vite 6.4.6, Vitest 4.1.12 and jsdom 28.1. `npm audit` reports 0.

### AST-13: forgotten servers (Low)

- **Code**: `ServerRegistry.forget`, `ForgottenSession`.
- **Evidence**: forgetting deleted the tokens from this Mac only, so the server
  kept the session until it expired.
- **Fix**: Astrid also signs out at the server, after checking that the same
  deployment still answers. Forgetting never waits for this. If the server
  cannot be reached or Astrid quits first, the session stays until it expires.
  The sign-in provider's own logout page is not opened.

### AST-14: remembered PIN proofs (Low)

- **Code**: `ProfilePickerModel.switchProfile`.
- **Evidence**: after switching away from a PIN-protected profile, anyone could
  reopen it without the PIN. The primary profile's proof also still allowed
  household changes.
- **Fix**: switching profile drops every PIN proof.

### AST-12: release actions (Informational)

The release job holds the update signing key, so its two actions are now pinned
to commits.

## Reviewed with no finding

- **Sign-in and sessions**: PKCE, callback checks, single-flight refresh,
  revocation, server switching and late results.
- **TLS**: no client overrides certificate checks. AetherEngine can install a
  trust override, and Astrid never sets it.
- **Web view**: `script-src 'self'` and `connect-src 'none'`, navigation limited
  to the bundle, no HTML injection in React, and no development server or
  inspector in Release. The bridge has a fixed command list and rejects unknown
  fields.
- **Downloads**: folder names are hashes and media names drop separators and
  control characters. Folder moves stop at symbolic links. Transfers refuse
  redirects and check ranges.
- **PGS and ASS rendering**: sizes, runs and pixel totals are bounded.
- **Updates**: the feed and the archive both need an EdDSA signature, checked
  before extraction.
- **Secrets**: a pattern search of the tree and all history found no private
  key, GitHub token or AWS key.

## Open risks

| Risk | Severity | Note |
| --- | --- | --- |
| Releases are ad-hoc signed and not notarised | Medium | People must bypass Gatekeeper, and macOS cannot tie a copy to its author. Needs an Apple Developer ID, which would also allow removing `disable-library-validation`. |
| Plain HTTP is allowed for local names and IP addresses | Low | Documented and shown when connecting. Anyone on the network path can read the session. |
| Silo Remote's TLS key is public | Low | The Silo protocol fixes it, so it gives no privacy from a device on the network. The feature is off by default and each connection needs approval. |
| Persistence errors log file paths and error details publicly | Informational | Kept for diagnosing data loss. |
| Downloads are not encrypted and outlast sign-out | Informational | Protected by the sandbox and FileVault only. |
| The Downloads folder entitlement exists only for a migration | Informational | Remove it when the old location is no longer supported. |
| Sparkle 2.11.1 hardens delta updates | Informational | Needs a stolen signing key to exploit. Released 23 December 2026, so not adopted yet. |

## Not verified

- FFmpeg, dav1d, libass and AetherEngine parse untrusted media in Astrid's
  process. Their pins were reviewed and an OSV lookup of the libass font stack
  found one old HarfBuzz fuzzing report whose reachability is unknown. They were
  not fuzzed.
- Browser sign-in against a real identity provider.
- A real phone using Silo Remote, and the prompt delay across real connections.
- Installing an update from a released build to a hardened one through Sparkle,
  and playback in a hardened ad-hoc build. Debug builds already enable the
  hardened runtime.
- Keychain prompts across updates of an ad-hoc signed app.
- The Silo server itself.

## Checks run

- `Scripts/test.sh`: full suite. `AstridTests/SecurityRegressionTests.swift`
  covers AST-01 to AST-08, AST-10 and AST-13. `AccountProfileTests` covers AST-14. With the fixes for AST-01, 04, 05, 06 and
  07 removed, their tests failed.
- AST-06 has no test for the theme music lines, and AST-09, 11 and 12 are
  configuration checked by the workflow, `npm audit` and `actionlint`.
- `Scripts/build-app.sh`, and a Release build with the new workflow settings.
- `Scripts/check-persistence.sh --app` on that Release build.
- `Scripts/check-frontend.sh`, `npm audit` and `npm audit signatures`.
- SwiftLint, SwiftFormat and `Scripts/check-ci.sh`.
- A live run against a local Silo: password sign-in, profiles, catalogue, speed
  test, events socket, 14 artwork files and logout.
