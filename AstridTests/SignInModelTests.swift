//
//  SignInModelTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// The screen's state machine: what it waits for, what ends an attempt, and
/// where the tokens go.
@MainActor
struct SignInModelTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let serverID = "45bff33f"

    /// The state the attempt sent, read from the URL the browser was handed:
    /// the same value the server echoes back.
    private func sentState(in opened: URL?) -> String? {
        guard let opened, let components = URLComponents(url: opened, resolvingAgainstBaseURL: false) else {
            return nil
        }
        return components.queryItems?.first { $0.name == "app_state" }?.value
    }

    private struct Harness {
        let model: SignInModel
        let store: StubCredentialStore
        let opened: OpenedURLs
    }

    private func makeModel(client: StubAuthenticator = StubAuthenticator()) -> Harness {
        let store = StubCredentialStore()
        let opened = OpenedURLs()
        let flow = SignInFlow(client: client, openBrowser: { await opened.record($0) })
        return Harness(
            model: SignInModel(flow: flow, baseURL: base, serverID: serverID, store: store),
            store: store,
            opened: opened
        )
    }

    @Test
    func aChosenProviderAndAResetRequestUseTheDocumentedCalls() async throws {
        let host = "signin-\(UUID().uuidString.lowercased()).test"
        SiloStubRegistry.shared.register(host, [
            .json(200, #"{"state":"available","allowed":true}"#), .noContent, SiloStubResponse(status: 401)
        ])
        defer { SiloStubRegistry.shared.remove(host: host) }
        let base = try #require(URL(string: "http://\(host):8090"))
        let client = AuthenticationClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        #expect(await client.offersPasswordReset(baseURL: base))
        try await client.requestPasswordReset(login: "laura", baseURL: base)
        _ = try? await client.passwordLogin("laura", password: "secret", provider: "ldap", baseURL: base)
        let sent = SiloStubRegistry.shared.captured(host: host)
        #expect(sent.map(\.url.path) == [
            "/api/v2/capabilities/password-reset", "/api/v2/password-resets", "/api/v2/auth/login"
        ])
        #expect(sent[1].bodyJSON as? [String: String] == ["login": "laura"])
        #expect(sent[2].bodyJSON?["provider"] as? String == "ldap")
    }

    @Test
    func passwordSignInRestoresOnlyOnTheOriginalServer() async throws {
        let harness = makeModel()
        await harness.model.loadOffer()
        harness.model.passwordLogin(username: " laura ", password: " secret ")
        let deadline = ContinuousClock.now + .seconds(2)
        while harness.model.stage == .waiting, ContinuousClock.now < deadline { await Task.yield() }
        #expect(harness.model.signedInAccount?.username == "laura")
        let flow = SignInFlow(client: StubAuthenticator(), openBrowser: { _ in })
        let restored = SignInModel(flow: flow, baseURL: base, serverID: serverID, store: harness.store)
        await restored.loadOffer()
        #expect(restored.signedInAccount?.username == "laura")
        let other = try #require(URL(string: "https://other.test"))
        let separate = SignInModel(flow: flow, baseURL: other, serverID: "another", store: harness.store)
        await separate.loadOffer()
        #expect(separate.stage == .ready)
    }

    @Test
    func aChangedDeploymentCannotRestoreStoredCredentials() async throws {
        let harness = makeModel()
        let account = SignedInAccount(id: "test", username: "test", email: "", role: .user,
                                      permissions: [], downloadAllowed: false, passwordChangeRequired: false)
        let stored = StoredCredentials(accessToken: "original", refreshToken: "original-refresh", account: account)
        let key = CredentialKey.forServer(at: base)
        try harness.store.save(stored, for: key)
        harness.model.deploymentIdentity = { _ in "different" }
        await harness.model.loadOffer()
        #expect(harness.model.stage == .ready)
        #expect(harness.model.offer == nil)
        #expect(harness.model.errorMessage != nil)
        #expect(harness.store.saved[key]?.refreshToken == stored.refreshToken)
    }

    @Test
    func repeatedCallbacksRedeemOnlyOnce() async throws {
        let client = StubAuthenticator()
        let harness = makeModel(client: client)
        await harness.model.loadOffer()
        await harness.model.begin(provider: StubAuthenticator.ssoProvider)
        let state = try #require(sentState(in: await harness.opened.single))
        let url = callback("code=once&state=\(state)&server=\(serverID)&iss=http%3A%2F%2F10.10.0.2%3A8090")
        let first = Task { await harness.model.opened(url) }
        await harness.model.opened(url)
        await first.value
        #expect(client.redeemed.count == 1)
        #expect(harness.model.signedInAccount != nil)
    }

    @Test
    func deviceLoginRequiresAnAvailableProtocolAndAnApprovedTokenPair() throws {
        let decoder = JSONDecoder()
        let capability = try decoder.decode(DeviceCapability.self, from: Data(
            #"{"state":"available","protocol_versions":[2],"cancel":true}"#.utf8))
        #expect(capability.available)
        #expect(!DeviceCapability(state: "disabled", allowed: nil, cancel: true, versions: [2]).available)
        for status in ["expired", "denied", "canceled", "consumed", "approved"] {
            let result = DevicePoll(status: status, tokens: nil, delay: 5, expiry: nil, opened: false)
            #expect(throws: DeviceFailure.self) { try result.session() }
        }
        let session = StubbedSession.session
        let result = DevicePoll(status: "approved", tokens: session, delay: 5, expiry: nil, opened: false)
        #expect(try result.session() == session)
    }

    private func callback(_ query: String) -> URL {
        URL(string: "\(OAuthRedirect.scheme):/auth/callback?\(query)")!
    }

    @Test
    func aServerWithProvidersBecomesReady() async {
        let harness = makeModel()
        await harness.model.loadOffer()

        #expect(harness.model.stage == .ready)
        #expect(harness.model.offer?.providers.map(\.id) == ["plugin-3"])
        #expect(harness.model.errorMessage == nil)
    }

    @Test
    func beginningWaitsForTheBrowser() async {
        let harness = makeModel()
        await harness.model.loadOffer()
        await harness.model.begin(provider: StubAuthenticator.ssoProvider)
        #expect(harness.model.stage == .waiting)
    }

    /// A redirect that is not this attempt's leaves the attempt alone: the
    /// system may deliver another app's callback, and that is not an answer.
    @Test
    func anUnrelatedRedirectKeepsWaiting() async {
        let harness = makeModel()
        await harness.model.loadOffer()
        await harness.model.begin(provider: StubAuthenticator.ssoProvider)

        await harness.model.opened(callback("code=x&state=someone-else&server=\(serverID)&iss=http%3A%2F%2F10.10.0.2%3A8090"))

        #expect(harness.model.stage == .waiting)
        #expect(harness.model.errorMessage == nil)
    }

    @Test
    func aServerReportedFailureEndsTheAttemptWithItsReason() async throws {
        let harness = makeModel()
        await harness.model.loadOffer()
        await harness.model.begin(provider: StubAuthenticator.ssoProvider)

        let state = try #require(sentState(in: await harness.opened.single))
        await harness.model.opened(callback("error=not_permitted&state=\(state)&server=\(serverID)&iss=http%3A%2F%2F10.10.0.2%3A8090"))

        #expect(harness.model.stage == .ready)
        #expect(harness.model.errorMessage?.contains("did not permit") == true)
    }

    @Test
    func aTrustedRedirectSignsInAndKeepsTheTokensInTheStoreOnly() async throws {
        let harness = makeModel()
        await harness.model.loadOffer()
        await harness.model.begin(provider: StubAuthenticator.ssoProvider)

        let state = try #require(sentState(in: await harness.opened.single))
        await harness.model.opened(callback("code=one-time&state=\(state)&server=\(serverID)&iss=http%3A%2F%2F10.10.0.2%3A8090"))

        guard case .signedIn(let session) = harness.model.stage else {
            Issue.record("Expected a signed-in stage, got \(harness.model.stage)")
            return
        }
        #expect(session.account.username == "laura")
        #expect(session.provider.id == "plugin-3")
        let stored = harness.store.saved["http://10.10.0.2:8090"]
        #expect(stored?.accessToken == "acc")
        #expect(stored?.refreshToken == "ref")
        // The account travels with the tokens so a later launch knows whose
        // session it restored; the tokens never leave the Keychain item.
        #expect(stored?.account?.username == "laura")
    }

    @Test
    func unsolicitedRedirectIsIgnored() async {
        let harness = makeModel()
        await harness.model.opened(callback("code=x&state=S1"))
        #expect(harness.model.stage == .loading)
        #expect(harness.model.signedInAccount == nil)
    }

    /// A saved session the server has revoked (401 on refresh) is discarded on
    /// restore, and the model goes on to offer the server's sign-in choices
    /// instead of reporting a signed-in account it no longer has.
    @Test
    func aRevokedSavedSessionIsDiscardedAndTheSignInChoicesLoad() async {
        let revoked = SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/session_expired",
            title: "Session expired", status: 401, detail: "Session has been revoked.", instance: ""
        ))
        let harness = makeModel(client: StubAuthenticator(refreshError: revoked))
        let serverKey = CredentialKey.forServer(at: base)
        try? harness.store.save(
            StoredCredentials(
                accessToken: "old-access", refreshToken: "old-refresh",
                account: SignedInAccount(
                    id: "a2", username: "laura", email: "", role: .user, permissions: [],
                    downloadAllowed: true, passwordChangeRequired: false
                )
            ),
            for: serverKey
        )

        await harness.model.loadOffer()

        #expect(harness.model.signedInAccount == nil)
        #expect(harness.model.stage == .ready)
        #expect(harness.store.saved[serverKey] == nil, "the refused tokens are forgotten")
        #expect(harness.model.offer?.providers.map(\.id) == ["plugin-3"])
        #expect(harness.model.previousUsername == "laura")
    }

    @Test
    func onlyRefusedCredentialsPointAtThePassword() async throws {
        let refused = SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/invalid_credentials",
            title: "Invalid credentials", status: 401, detail: "", instance: ""
        ))
        let unreachable = SiloAPIError.network(URLError(.cannotConnectToHost))
        for (error, field) in [(refused, [InputField.username, .password]), (unreachable, nil)] {
            let model = makeModel(client: StubAuthenticator(loginError: error)).model
            await model.loadOffer()
            model.passwordLogin(username: "laura", password: "wrong")
            #expect(model.stage == .waiting)
            for _ in 0..<100 where model.stage == .waiting { await Task.yield() }
            #expect(model.stage == .ready)
            #expect(model.errorMessage != nil)
            #expect(model.inputFailure?.fields == (field ?? []))
        }
    }

    @Test
    func cancellingReturnsToTheChoices() async {
        let harness = makeModel()
        await harness.model.loadOffer()
        await harness.model.begin(provider: StubAuthenticator.ssoProvider)
        harness.model.cancel()
        #expect(harness.model.stage == .ready)
    }
}

/// A store that keeps tokens in memory, standing in for the Keychain.
final class StubCredentialStore: CredentialStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: StoredCredentials] = [:]

    var saved: [String: StoredCredentials] { lock.withLock { items } }

    func credentials(for serverKey: String) throws -> StoredCredentials? {
        lock.withLock { items[serverKey] }
    }

    func save(_ credentials: StoredCredentials, for serverKey: String) throws {
        lock.withLock { items[serverKey] = credentials }
    }

    func remove(for serverKey: String) throws {
        lock.withLock { _ = items.removeValue(forKey: serverKey) }
    }
}
