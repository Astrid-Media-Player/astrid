# Authentication audit

This audit covers Astrid’s server connection, authentication, session
lifecycle, multi-server isolation, PIN/profile authentication, credential
storage, transport handling and diagnostic logging. It was checked against
Silo Server at
[`117e792`](https://github.com/Silo-Server/silo-server/tree/117e792bf8784d50f7813f7403e4c92d9a92a422),
the published v2 OpenAPI document and its committed auth fixtures. Silo
Apple’s server list and TV login at `6f32b3e` were used as a secondary UX
reference.

## 1. Authority and reviewed sources

The authoritative sources for the Silo contract were:

- `docs/auth-api.md`: login sessions, password login, profile PINs, device
  sign-in, refresh, logout, provider logout and OAuth flows.
- `docs/architecture/device-login.md`: user-code format, verification links,
  lifetimes, polling, cancellation, approval and terminal states.
- `docs/architecture/server-identity.md` and `server-discovery.md`: deployment
  identity and local-network TLS behaviour.
- `contracts/api/v2/openapi.json` and fixtures including
  `login_ok.json`, `login_invalid_credentials.json`,
  `list_auth_providers_ok.json`, `get_oauth_handshake_capabilities_ok.json`,
  `get_device_login_capability_ok.json`, `start_device_login_ok.json`,
  `poll_device_login_ok.json`, `poll_device_login_opened.json`,
  `verify_profile_pin_ok.json` and `verify_profile_pin_wrong.json`.

Astrid’s authentication path was reviewed through:

- `AuthenticationClient`, `InteractiveLogin`, `SignInFlow`, `SignInModel`,
  `OAuthRequest`, `OAuthRedirect`, `OAuthCapabilities`, `SignInProvider`,
  `SignedInAccount`, `SessionCoordinator`, `SignInLog`, `CredentialStore` and
  `SystemBrowser`.
- `ServerAddress`, `ServerAddressFormatter`, `ServerConnector`,
  `ServerConnectionModel`, `ServerConnectionError` and `ServerManager`.
- `WebBridge`, `WebSessionController` and its command handlers, lifecycle,
  observation and payload extensions.
- `SiloAPIClient`, `SiloDiagnostics`, `SiloDiagnosticExchange`,
  `SiloDiagnosticsRedactor`, `HomeClient`, `ProfileClient`, `PlaybackAPIClient`
  and `PlaybackLog`.
- `ProfilePickerModel`, `AccountProfile` and `RememberedProfileStore`.

## 2. Contract check

The following behaviour is implemented from the published contract rather than
assumed:

| Flow | Operations and behaviour verified |
| --- | --- |
| Password | `POST /api/v2/auth/login` with username and password; no provider field; 401 marks both fields without saying which was wrong; rate limiting and validation failures remain server decisions. Password visibility is toggled locally and the field is masked again on submission. Passwords are never persisted or logged. |
| SSO | `listAuthProviders` filters to OAuth providers with a documented numeric native start path; `getOAuthHandshakeCapabilities` must report available and native; browser opens the saved server’s `/api/v2/auth/oauth/{install_id}/native/start` with PKCE S256 and `app_state`; `completeOAuthLogin` sends the verifier only to the saved base. |
| Callback validation | The callback must be the private-use path `/auth/callback`, with no host or fragment, unique query names, matching `state`, matching saved-origin `iss`, matching saved `server_id`, and exactly one of `code` or `error`. |
| Device code | `getDeviceLoginCapability`, `startDeviceLogin`, `pollDeviceLogin` and, when advertised, `cancelDeviceLogin`. Protocol 2 and available state are required. The private device code stays in Swift; only the manual verification address, activation link, grouped user code and opened flag reach the interface. Links must agree except for the eight-digit code. |
| Device polling | Polling is single-flight, waits at least the server interval, honours `poll_after` and `Retry-After` on 429, follows `expires_at` without exceeding the request lifetime, stops on approved/denied/expired/cancelled/consumed/missing states, and sends cancellation when supported. |
| Session | Access and refresh tokens are stored per server address in macOS Keychain. Refresh is single-flight and replaces both stored tokens. Only a refresh 401 ends the session; network failures and 503 retain tokens and back off. A 401 `token_refresh_required`/`session_expired`/`authentication_required` response refreshes once, retries once, and re-reads `getCurrentUser` to update role/permissions. |
| Sign-out | Local authority and stored credentials are cleared before remote logout; `getProviderLogout` is called before `logout`; only an http(s) URL without user info is opened. |
| Profile PIN | `verifyProfilePIN` is non-retryable. Only a valid, unexpired, non-empty token unlocks a profile; malformed expiry data is rejected; stale or cancelled PIN attempts cannot change picker state. |
| Multiple servers | Saved servers, active selection, remembered profiles, Keychain credentials and session coordinators are scoped by server address/origin. Switching and forgetting detach the old session, avoid late responses overwriting the active server, and preserve unrelated sessions. |
| Transport | Public discovery tries HTTPS first then the stock HTTP listener; explicit schemes stay fixed. Untrusted certificates are never accepted. Automatic fallback after a trust failure is limited to local origins matching Silo’s own rule. Redirects are refused. |

## 3. Findings

### Critical

No unresolved Critical finding was confirmed.

### High

1. **Credentials were stored in plaintext container files.** Session tokens
   and the account snapshot lived in `Application Support/Astrid/Sessions`.
   They now use macOS Keychain under the per-server address key. Legacy files
   are migrated only after the Keychain write succeeds and are removed after
   the copy is safe.
2. **Changed server identity could receive saved credentials.** Restoring a
   session at a saved address now verifies the deployment identity before
   sending its refresh token. Moving a deployment to a different origin
   retires the old origin’s credentials and remembered profile and requires a
   fresh sign-in.
3. **Refresh, 401 retry and sign-out could race.** Concurrent readers now
   share one rotation, late 401s retry once with the committed token, a 401
   can trigger one forced refresh for its own bearer, and sign-out cancels
   refreshes and detaches the session before network work. A late response
   from a previous server cannot update the active session.
4. **OAuth callback/session substitution checks were incomplete.** The
   callback checks are strict; the pending attempt is registered before the
   browser opens; duplicate callbacks cannot redeem twice; unsolicited
   callbacks are ignored instead of retained; and pending redirects are not
   carried across screens.
5. **Revoked sessions and account changes could leave stale local state.**
   Session revocation now clears the remembered profile and page caches, and
   role/permission changes update the account through a fresh account read
   after the required refresh.

### Medium

1. **Expired or malformed PIN proofs could remain usable.** Profile PIN
   proofs now carry their expiry and are rejected when expired, empty,
   invalid or malformed. Concurrent/cancelled PIN checks use attempt
   identity checks so stale results cannot unlock or modify state.
2. **Corrupt credential state could trap the user in an unrecoverable
   restore loop.** Corrupt Keychain items count as no session so sign-in can replace
   them; corrupt legacy session files are discarded; failed Keychain migration
   retains the legacy copy. Remembered-profile records are cleared on
   revocation as well as sign-out.
3. **Diagnostics and logs exposed more than needed.** API diagnostics now keep
   only generated IDs, operation names, timing, status, failure class,
   transport kind/code and credential-presence flags. URLs, paths, query
   strings, headers, bodies, profile IDs, server text and account identifiers
   are omitted from reports and console output. Authentication and playback
   logs use fixed events or non-identifying values.
4. **Device-code details diverged from Silo’s UX/contract.** The user code is
   shown in 4+4 groups, activation links are strictly checked against the
   manual verification address, terminal poll states are handled, and a 429
   delay is honoured.
5. **OAuth capability and provider checks were too permissive.** Native
   sign-in now requires `available == true` and the documented numeric native
   start path, and is hidden when the handshake capability is unavailable.
6. **Server address collisions and deployment merging could preserve the
   wrong credentials.** Colliding paths/deployments are rejected, identity
   changes at an address are rejected or force fresh authentication, and
   save failures roll back.
7. **Provider logout and server URLs accepted unsafe components.** URLs with
   user info, queries or fragments are rejected where an address is required;
   provider logout only opens http(s) URLs with a host and no user info.
8. **HTTP fallback was wrong for HTTPS-first servers and overly narrow for
   local ones.** Auto now tries HTTPS first and falls back to HTTP; local
   origin detection includes private, loopback, link-local, CGNAT,
   single-label and local-domain names while public certificate rejection
   never downgrades.

### Low

1. **A user code was displayed in wire form with a hyphen.** It is now
   displayed in Silo’s four-plus-four space-separated form.
2. **The user-facing transport warning did not explain an automatic HTTP
   fallback.** It now says HTTPS is tried first and names the fallback as
   unencrypted.

## 4. Remediation summary

- Kept one central auth/session path: `SignInModel` owns sign-in state,
  `SessionCoordinator` owns tokens/refresh/sign-out and `WebSessionController`
  owns server/profile state.
- Added server-supported password, device-code and SSO handling, server
  management, active-server switching and removal through the typed bridge.
- Made saved-server selection, switching and forgetting persistent in
  SwiftData, with credentials isolated in Keychain.
- Added strict URL/callback validation, redirect refusal, no cookie/credential
  URL storage on auth sessions, and TLS validation without exceptions.
- Rebuilt the Add Server and Sign In interfaces with existing Astrid branding
  and the Silo mark; removed the plug/socket icon.
- Updated API diagnostics and playback/auth logging to metadata-only/redacted
  forms and kept the `astrid.api-diagnostics.v1` report shape.

## 5. Automated coverage

The final suite has **1,495 Swift tests** and **637 frontend tests** passing.
Relevant added or strengthened tests include:

- `SessionCoordinatorTests`: concurrent rotation, late-401 retry, malformed
  rotation, forced/refresh rules, revoked refresh, sign-out order, provider
  logout URL validation and server/origin isolation.
- `SignInModelTests`, `SignInFlowTests`, `OAuthRedirectTests`,
  `SignInProviderTests`: password completion, callback
  uniqueness/state/issuer/server checks, duplicate redemption, changed
  deployment, cancelled/expired attempts and server offer filtering.
- `DeviceLoginTests`: activation-link agreement, user-code display, pending to
  approved flow, opened signal, 429 backoff and cancellation.
- `FileCredentialStoreTests`: legacy-only reading, migration success/failure,
  per-server granularity, token rotation preservation and corrupt-file
  recovery.
- `AccountProfileTests` and existing profile-picker tests: PIN proof expiry,
  malformed proof decoding, cancellation/stale-attempt isolation and manager
  PIN behavior.
- `ServerAddressFormatterTests`, `ServerConnectorTests`,
  `ServerConnectionModelTests`: HTTPS-first ordering, explicit schemes,
  local-origin fallback, certificate rejection on public hosts, deployment
  collisions, switching/forgetting persistence and address retirement.
- `ContinueWatchingDismissalWireTests`, `WebFeaturePayloadTests` and
  `WebSessionControllerProfileHomeTests`: diagnostics
  metadata/redaction and bridge field contracts.
- `SignInNoteTests`: notices match the now-supported password/SSO/device
  choices.
- New frontend tests for server links and session transitions, plus the
  connection-interruption management entry point.

## 6. Live integration

A disposable loopback-only Silo Server built from `117e792` (Postgres and
Redis on random loopback ports) was used for a live `LocalSiloTests` run.
The test passed and verified:

- public discovery through `ServerConnector` with the local self-signed HTTPS
  probe rejected and the HTTP listener accepted (certificate validation stayed
  intact);
- auth provider, OAuth capability and device capability decoding;
- password login;
- device-code start, pending poll, approval through a real session and
  approved poll returning a token pair;
- refresh token rotation, `getCurrentUser` after refresh, provider-logout
  read, logout and 401 revocation of the rotated refresh token;
- diagnostics report not containing the synthetic password, tokens, device
  secret, server address or username.

Browser SSO against a configured identity provider was not live-tested because
no IdP is configured in this environment; its protocol and callback checks
are covered by contract fixtures and deterministic tests.

## 7. Remaining limitations and unverified areas

- Real interactive Keychain migration from an existing app bundle was not
  exercised end-to-end. Keychain storage, failure handling and legacy
  migration are covered through unit tests and the credential-store
  abstraction.
- Manual visual inspection of the connection, sign-in and server-management
  screens, including the password visibility control and device-code card,
  was not performed. Automated UI tests are not part of this repository.
- Cold-start SSO callback delivery depends on macOS delivering the private-use
  URL to the running app; a callback arriving before the window observes it
  is not replayed. The attempt times out cleanly and can be retried.
- When a saved session cannot be verified at launch because the server is
  unreachable, credentials are retained and the sign-in screen offers retry;
  the remembered-profile offline Home is only entered after the server can
  verify the session.
- Silo’s pinned local-network TLS route remains separate work; Astrid keeps
  certificate validation intact and falls back to plain HTTP only for local
  discovery.
- Device cancellation is best-effort if the app exits immediately after
  cancellation; the server still expires the request.
