//
//  SessionCoordinatorTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// Refresh and sign-out, held to the contract's sharp distinction
/// (`auth-api.md`, "When the server cannot check a session"): only a 401 on
/// refresh ends a session, and a refresh always replaces the refresh token.
@MainActor
struct SessionCoordinatorTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let key = "http://10.10.0.2:8090"

    private func makeCoordinator(
        client: SessionStub,
        store: StubCredentialStore = StubCredentialStore(),
        expiresIn: Int = 3600
    ) -> (SessionCoordinator, StubCredentialStore) {
        let coordinator = SessionCoordinator(
            client: client,
            store: store,
            serverKey: key,
            baseURL: base,
            tokens: RefreshedTokens(accessToken: "old-access", refreshToken: "old-refresh", expiresIn: expiresIn),
            account: nil
        )
        return (coordinator, store)
    }

    @Test
    func concurrentReadersShareTheCommittedRotation() async {
        let client = SessionStub()
        let (session, store) = makeCoordinator(client: client, expiresIn: 0)
        let readers = (0..<16).map { _ in Task { await session.accessToken() } }
        for reader in readers {
            #expect(await reader.value == "new-access")
            #expect(store.saved[key]?.refreshToken == "new-refresh")
        }
        #expect(client.refreshedWith == ["old-refresh"])
    }

    @Test
    func malformedRotationDoesNotReplaceStoredTokensOrLoop() async {
        let pair = RefreshedTokens(accessToken: "", refreshToken: "", expiresIn: .min)
        let client = SessionStub(refreshResult: .success(pair))
        let (session, store) = makeCoordinator(client: client, expiresIn: 0)
        _ = await session.accessToken()
        _ = await session.accessToken()
        #expect(client.refreshedWith == ["old-refresh"])
        #expect(store.saved.isEmpty)
    }

    @Test
    func providerLogoutRejectsNonWebDestinations() throws {
        for address in ["file:///tmp/example", "https://user@example.test", "custom:action"] {
            let data = try JSONEncoder().encode(["end_session_url": address])
            #expect(try JSONDecoder().decode(ProviderLogout.self, from: data).endSessionURL == nil)
        }
    }

    @Test
    func rejectedBearerCanOnlyRotateItsOwnSession() async throws {
        let client = SessionStub()
        let prefix = try #require(URL(string: "https://example.test/Household"))
        let session = SessionCoordinator(client: client, store: StubCredentialStore(), serverKey: prefix.absoluteString,
                                         baseURL: prefix, tokens: .init(accessToken: "held", refreshToken: "renew", expiresIn: 3600),
                                         account: nil)
        var request = URLRequest(url: prefix.appendingPathComponent("api/v2/profiles"))
        request.setValue("Bearer other", forHTTPHeaderField: "Authorization")
        #expect(await SessionCoordinator.replacement(for: request) == nil)
        request.setValue("Bearer held", forHTTPHeaderField: "Authorization")
        request.url = URL(string: "https://example.test/Other/api/v2/profiles")
        #expect(await SessionCoordinator.replacement(for: request) == nil)
        request.url = prefix.appendingPathComponent("api/v2/profiles")
        #expect(await SessionCoordinator.replacement(for: request) == "new-access")
        // A late request carrying the just-rotated token retries with the
        // committed replacement instead of failing with 401.
        #expect(await SessionCoordinator.replacement(for: request) == "new-access")
        session.detach()
        #expect(client.refreshedWith == ["renew"])
        #expect(await SessionCoordinator.replacement(for: request) == nil)
    }

    @Test
    func concurrentRejectedRequestsShareOneRotation() async throws {
        let client = SessionStub()
        let base = try #require(URL(string: "https://concurrent.example.test"))
        let session = SessionCoordinator(
            client: client, store: StubCredentialStore(), serverKey: base.absoluteString,
            baseURL: base, tokens: .init(accessToken: "held-concurrent", refreshToken: "renew-concurrent", expiresIn: 3600),
            account: nil)
        var request = URLRequest(url: base.appendingPathComponent("api/v2/home"))
        request.setValue("Bearer held-concurrent", forHTTPHeaderField: "Authorization")
        let first = Task { await SessionCoordinator.replacement(for: request) }
        let second = Task { await SessionCoordinator.replacement(for: request) }
        #expect(await first.value == "new-access")
        #expect(await second.value == "new-access")
        #expect(client.refreshedWith == ["renew-concurrent"])
        session.detach()
    }

    // MARK: - Account

    private static func account(_ permissions: String) -> SiloStubResponse {
        .json(200, #"{"id":"a1","username":"laura","role":"user","permissions":[\#(permissions)],"download_allowed":true}"#)
    }

    @Test
    func aPermissionChangeIsAdoptedWithoutRenewingTheSession() async throws {
        let host = "account-\(UUID().uuidString.lowercased()).test"
        let base = try #require(URL(string: "http://\(host):8090"))
        SiloStubRegistry.shared.register(host, [Self.account(#""metadata_curation""#), Self.account("")])
        defer { SiloStubRegistry.shared.remove(host: host) }
        let store = StubCredentialStore()
        let session = SessionCoordinator(
            client: AuthenticationClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics()),
            store: store, serverKey: base.absoluteString, baseURL: base,
            tokens: .init(accessToken: "held", refreshToken: "renew", expiresIn: 3600),
            account: SignedInAccount(
                id: "a1", username: "laura", email: "", role: .user, permissions: [],
                downloadAllowed: true, passwordChangeRequired: false))
        defer { session.detach() }
        var changes: [Bool] = []
        session.onAccountChanged = { changes.append($0.canCurateMetadata) }

        await session.refreshAccount()
        #expect(store.saved[base.absoluteString]?.account?.canCurateMetadata == true)
        await session.refreshAccount()

        #expect(changes == [true, false])
        #expect(store.saved[base.absoluteString]?.refreshToken == "renew")
        let paths = SiloStubRegistry.shared.captured(host: host).map(\.url.path)
        #expect(paths == ["/api/v2/account/me", "/api/v2/account/me"])
    }

    // MARK: - Refresh

    @Test
    func aRefreshReplacesBothTokensInMemoryAndInTheStore() async {
        let client = SessionStub(refreshResult: .success(
            RefreshedTokens(accessToken: "new-access", refreshToken: "new-refresh", expiresIn: 3600)
        ))
        let (coordinator, store) = makeCoordinator(client: client, expiresIn: 0)

        let token = await coordinator.accessToken()

        #expect(token == "new-access")
        #expect(await client.refreshedWith == ["old-refresh"])
        // The server rotates the refresh token: the old one must not survive.
        #expect(store.saved[key]?.accessToken == "new-access")
        #expect(store.saved[key]?.refreshToken == "new-refresh")
    }

    @Test
    func aFreshTokenIsUsedWithoutRefreshing() async {
        let client = SessionStub()
        let (coordinator, _) = makeCoordinator(client: client, expiresIn: 3600)

        #expect(await coordinator.accessToken() == "old-access")
        #expect(await client.refreshedWith.isEmpty)
    }

    /// The one answer that ends a session: the server judged the refresh token
    /// and refused it.
    @Test
    func aRefusedRefreshEndsTheSessionAndForgetsTheTokens() async {
        let client = SessionStub(refreshResult: .failure(.problem(Self.problem(401, "session_expired"))))
        let store = StubCredentialStore()
        try? store.save(StoredCredentials(accessToken: "a", refreshToken: "r", account: nil), for: key)
        let (coordinator, _) = makeCoordinator(client: client, store: store, expiresIn: 0)

        _ = await coordinator.accessToken()

        #expect(coordinator.state == .ended)
        #expect(await coordinator.accessToken() == nil)
        #expect(store.saved[key] == nil)
    }

    /// `AuthenticationClient.refreshSession` throws the transport error, so a
    /// revoked session arrives as `SiloAPIError.problem(problem)`, not as the
    /// typed `SignInError`. That 401 must end the session exactly like the
    /// typed form, or the app keeps a dead token and never reaches sign-in.
    @Test
    func aRevokedRefreshThroughTheTransportErrorEndsTheSession() async {
        let client = SessionStub(refreshFailure: .problem(Self.problem(401, "session_expired")))
        let store = StubCredentialStore()
        try? store.save(StoredCredentials(accessToken: "a", refreshToken: "r", account: nil), for: key)
        let (coordinator, _) = makeCoordinator(client: client, store: store, expiresIn: 0)

        _ = await coordinator.accessToken()

        #expect(coordinator.state == .ended)
        #expect(store.saved[key] == nil)
        #expect(await coordinator.accessToken() == nil)
    }

    /// A 503 means the server did not judge the credential. Signing out there
    /// would drop a session that is still valid.
    @Test
    func aServerThatCannotCheckTheSessionKeepsTheTokens() async {
        let client = SessionStub(refreshResult: .failure(.problem(Self.problem(503, "dependency_unavailable"))))
        let store = StubCredentialStore()
        try? store.save(StoredCredentials(accessToken: "a", refreshToken: "r", account: nil), for: key)
        let (coordinator, _) = makeCoordinator(client: client, store: store, expiresIn: 0)

        _ = await coordinator.accessToken()

        #expect(coordinator.state == SessionCoordinator.State.active)
        #expect(store.saved[key] != nil)
        #expect(await coordinator.accessToken() == nil)
    }

    @Test
    func aNetworkFailureWhileRefreshingKeepsTheTokens() async {
        let client = SessionStub(refreshResult: .failure(.transport(.network(URLError(.cannotConnectToHost)))))
        let store = StubCredentialStore()
        try? store.save(StoredCredentials(accessToken: "a", refreshToken: "r", account: nil), for: key)
        let (coordinator, _) = makeCoordinator(client: client, store: store, expiresIn: 0)

        _ = await coordinator.accessToken()

        #expect(coordinator.state == SessionCoordinator.State.active)
        #expect(store.saved[key] != nil)
    }

    /// Leaving a server while its refresh is in flight: Silo has already retired
    /// the old token, so dropping the answer would sign the person out there.
    @Test
    func aRotationThatLandsAfterDetachingIsStoredForTheNextVisit() async throws {
        let client = SessionStub()
        let store = StubCredentialStore()
        try store.save(StoredCredentials(accessToken: "old-access", refreshToken: "old-refresh"), for: key)
        let (coordinator, _) = makeCoordinator(client: client, store: store, expiresIn: 0)
        client.duringRefresh = { _ = await coordinator.detach() }

        #expect(await coordinator.accessToken() == nil)
        #expect(store.saved[key]?.refreshToken == "new-refresh")
    }

    @Test(arguments: [nil, "newer-sign-in"])
    func aLateRotationNeverRestoresAReplacedSession(current: String?) async throws {
        let client = SessionStub()
        let store = StubCredentialStore()
        try store.save(StoredCredentials(accessToken: "old-access", refreshToken: "old-refresh"), for: key)
        let (coordinator, _) = makeCoordinator(client: client, store: store, expiresIn: 0)
        client.duringRefresh = { [key] in
            _ = await coordinator.detach()
            try? store.remove(for: key)
            if let current {
                try? store.save(StoredCredentials(accessToken: "a", refreshToken: current), for: key)
            }
        }

        _ = await coordinator.accessToken()
        #expect(store.saved[key]?.refreshToken == current)
    }

    // MARK: - Sign-out

    /// The contract's order: read the provider's end-session URL *before*
    /// logout, then hand it back for the browser.
    @Test
    func signOutAsksForProviderLogoutFirstThenLogsOutAndForgetsTokens() async {
        let client = SessionStub(endSessionURL: URL(string: "https://id.example.test/logout"))
        let store = StubCredentialStore()
        try? store.save(StoredCredentials(accessToken: "a", refreshToken: "r", account: nil), for: key)
        let (coordinator, _) = makeCoordinator(client: client, store: store)

        let endSession = await coordinator.signOut()

        #expect(await client.steps == ["provider-logout", "logout"])
        #expect(await client.bearerTokens == ["old-access", "old-access"])
        #expect(endSession == URL(string: "https://id.example.test/logout"))
        #expect(coordinator.state == .ended)
        #expect(store.saved[key] == nil)
    }

    @Test
    func aProviderWithoutAnEndSessionPageOpensNothing() async {
        let (coordinator, _) = makeCoordinator(client: SessionStub())

        let endSession = await coordinator.signOut()

        #expect(endSession == nil)
        #expect(coordinator.state == .ended)
    }

    /// Holding tokens after a sign-out is worse than a server-side session
    /// that will expire on its own.
    @Test
    func aFailedLogoutStillSignsOutLocally() async {
        let client = SessionStub(logoutResult: .failure(.transport(.network(URLError(.cannotConnectToHost)))))
        let store = StubCredentialStore()
        try? store.save(StoredCredentials(accessToken: "a", refreshToken: "r", account: nil), for: key)
        let (coordinator, _) = makeCoordinator(client: client, store: store)

        _ = await coordinator.signOut()

        #expect(coordinator.state == .ended)
        #expect(store.saved[key] == nil)
    }

    @Test(arguments: ["getHomeLayout", "getCurrentUser"])
    func aRejectedRequestReplaysAtMostOnceWithOnlyTheBearerChanged(operation: String) async throws {
        let body = try SiloContractFixture.authenticationRequired.data()
        let refusal = SiloStubResponse.problem(401, try #require(String(bytes: body, encoding: .utf8)))
        let host = SiloStubHost([refusal, refusal])
        let session = SiloStubProtocol.session()
        let client = SessionStub()
        let coordinator = SessionCoordinator(
            client: client, store: StubCredentialStore(), serverKey: host.baseURL.absoluteString,
            baseURL: host.baseURL, tokens: .init(accessToken: "held", refreshToken: "renew", expiresIn: 3600),
            account: nil)
        defer {
            coordinator.detach()
            session.invalidateAndCancel()
            host.tearDown()
        }
        let path = operation == "getCurrentUser" ? "api/v2/account/me" : "api/v2/home/layout"
        var request = URLRequest(url: host.baseURL.appending(path: path))
        request.setValue("Bearer held", forHTTPHeaderField: "Authorization")
        request.setValue("p-owner", forHTTPHeaderField: "X-Profile-Id")
        let diagnostics = SiloDiagnostics()
        let reply = try await diagnostics.send(
            request, session: session, context: .init(baseURL: host.baseURL, profileID: "p-owner", hasAccessToken: true),
            operationName: operation)
        #expect(reply.status == 401)
        _ = diagnostics.completeHTTPFailure(reply)
        let canReplay = operation != "getCurrentUser"
        #expect(client.refreshedWith == (canReplay ? ["renew"] : []))
        let requests = host.captured
        let expected = canReplay ? ["Bearer held", "Bearer new-access"] : ["Bearer held"]
        #expect(requests.compactMap { $0.header("Authorization") } == expected)
        #expect(requests.count == expected.count)
        for sent in requests {
            #expect(sent.url == request.url)
            #expect(sent.method == "GET")
            #expect(sent.header("X-Profile-Id") == "p-owner")
        }
    }

    private static func problem(_ status: Int, _ code: String) -> SiloProblem {
        SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/\(code)",
            title: code,
            status: status,
            detail: "",
            instance: ""
        )
    }
}

/// A stand-in for the server's session operations.
final class SessionStub: Authenticating, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedRefreshTokens: [String] = []
    private var recordedSteps: [String] = []
    private var recordedBearer: [String] = []

    /// Runs while the refresh is in flight.
    var duringRefresh: (@Sendable () async -> Void)?
    private let refreshResult: Result<RefreshedTokens, SignInError>
    /// What the real client throws: `SiloAPIError.problem(problem)` on a 401.
    private let refreshFailure: SiloAPIError?
    private let logoutResult: Result<Void, SignInError>
    private let endSessionURL: URL?

    init(
        refreshResult: Result<RefreshedTokens, SignInError> = .success(
            RefreshedTokens(accessToken: "new-access", refreshToken: "new-refresh", expiresIn: 3600)
        ),
        refreshFailure: SiloAPIError? = nil,
        logoutResult: Result<Void, SignInError> = .success(()),
        endSessionURL: URL? = nil
    ) {
        self.refreshResult = refreshResult
        self.refreshFailure = refreshFailure
        self.logoutResult = logoutResult
        self.endSessionURL = endSessionURL
    }

    var refreshedWith: [String] { lock.withLock { recordedRefreshTokens } }
    var steps: [String] { lock.withLock { recordedSteps } }
    var bearerTokens: [String] { lock.withLock { recordedBearer } }

    func authProviders(baseURL: URL) async throws -> SignInProviderList {
        SignInProviderList(providers: [], passwordLogin: false)
    }

    func oauthCapabilities(baseURL: URL) async throws -> OAuthCapabilities {
        OAuthCapabilities(native: true, state: .available)
    }

    func completeOAuthLogin(code: String, codeVerifier: String, baseURL: URL) async throws -> AuthSession {
        throw SignInError.nothingToOffer
    }

    func refreshSession(refreshToken: String, baseURL: URL) async throws -> RefreshedTokens {
        lock.withLock { recordedRefreshTokens.append(refreshToken) }
        await duringRefresh?()
        if let refreshFailure { throw refreshFailure }
        return try refreshResult.get()
    }

    func providerLogout(accessToken: String, baseURL: URL) async throws -> ProviderLogout {
        lock.withLock {
            recordedSteps.append("provider-logout")
            recordedBearer.append(accessToken)
        }
        return ProviderLogout(endSessionURL: endSessionURL)
    }

    func logout(accessToken: String, baseURL: URL) async throws {
        lock.withLock {
            recordedSteps.append("logout")
            recordedBearer.append(accessToken)
        }
        try logoutResult.get()
    }
}
