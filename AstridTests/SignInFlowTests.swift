//
//  SignInFlowTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// The sign-in as a whole, with the browser and the server replaced by stubs:
/// what gets opened, what gets redeemed, and what is refused.
struct SignInFlowTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let serverID = "45bff33f"

    private func makeFlow(
        client: StubAuthenticator = StubAuthenticator(),
        opened: @escaping @Sendable (URL) async throws -> Void = { _ in }
    ) -> (SignInFlow, StubAuthenticator) {
        (SignInFlow(client: client, openBrowser: opened), client)
    }

    // MARK: - Offer

    @Test
    func onlyProvidersThatCanSignInNativelyAreOffered() async throws {
        let (flow, _) = makeFlow()
        let offer = try await flow.offer(baseURL: base)

        #expect(offer.providers.map(\.id) == ["plugin-3"])
        #expect(offer.passwordLoginAvailable)
        #expect(offer.nativeSignInServed)
    }

    /// When the server does not serve the app handoff, an oauth provider's
    /// start path is listed but must not be presented as working.
    @Test
    func aServerThatDoesNotServeTheHandoffSaysSo() async throws {
        let client = StubAuthenticator(
            capabilities: OAuthCapabilities(native: false, state: .notConfigured)
        )
        let (flow, _) = makeFlow(client: client)
        let offer = try await flow.offer(baseURL: base)
        #expect(!offer.nativeSignInServed)
    }

    @Test
    func aTransportFailureIsReportedNotThrownRaw() async {
        let client = StubAuthenticator(providersError: SiloAPIError.network(URLError(.cannotConnectToHost)))
        let (flow, _) = makeFlow(client: client)
        await #expect(throws: SignInError.self) { try await flow.offer(baseURL: base) }
    }

    // MARK: - Start

    @Test
    func startingOpensOnlyTheSavedServersStartWithPKCE() async throws {
        let opened = OpenedURLs()
        let (flow, _) = makeFlow(opened: { await opened.record($0) })
        let request = try await flow.start(provider: StubAuthenticator.ssoProvider, baseURL: base)
        let url = try #require(await opened.single)

        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.host == "10.10.0.2")
        #expect(components.path == "/api/v2/auth/oauth/3/native/start")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items["code_challenge"] == request.codeChallenge)
        #expect(items["app_state"] == request.state)
    }

    @Test
    func aBrowserThatWillNotOpenEndsTheStart() async {
        let (flow, _) = makeFlow(opened: { _ in throw SystemBrowser.OpenFailure.refused })
        await #expect(throws: SignInError.browserCouldNotOpen) {
            try await flow.start(provider: StubAuthenticator.ssoProvider, baseURL: base)
        }
    }

    // MARK: - Finish

    private func callback(_ query: String) -> URL {
        URL(string: "\(OAuthRedirect.scheme):/auth/callback?\(query)")!
    }

    private func query(state: String) -> String {
        "code=one-time&state=\(state)&server=\(serverID)&iss=http%3A%2F%2F10.10.0.2%3A8090"
    }

    @Test
    func aTrustedCallbackIsRedeemedWithItsVerifier() async throws {
        let (flow, client) = makeFlow()
        let request = try await flow.start(provider: StubAuthenticator.ssoProvider, baseURL: base)

        let session = try await flow.finish(
            url: callback(query(state: request.state)), request: request, baseURL: base, serverID: serverID
        )

        let redeemed = await client.redeemed
        #expect(redeemed == [StubAuthenticator.Redemption(code: "one-time", verifier: request.codeVerifier)])
        #expect(session.account.username == "laura")
        #expect(session.accessToken == "acc")
    }

    /// A relay's callback must reach the server with nothing.
    @Test
    func anUntrustedCallbackIsNeverRedeemed() async throws {
        let (flow, client) = makeFlow()
        let request = try await flow.start(provider: StubAuthenticator.ssoProvider, baseURL: base)
        let foreign = callback(
            "code=x&state=\(request.state)&server=\(serverID)&iss=https%3A%2F%2Fevil.example"
        )

        await #expect(throws: SignInError.redirectRejected) {
            try await flow.finish(url: foreign, request: request, baseURL: base, serverID: serverID)
        }
        #expect(await client.redeemed.isEmpty)
    }

    @Test
    func aServerReportedFailureIsNotRedeemed() async throws {
        let (flow, client) = makeFlow()
        let request = try await flow.start(provider: StubAuthenticator.ssoProvider, baseURL: base)
        let failed = callback("error=not_permitted&state=\(request.state)&server=\(serverID)&iss=http%3A%2F%2F10.10.0.2%3A8090")

        await #expect(throws: SignInError.refused(reason: "not_permitted")) {
            try await flow.finish(url: failed, request: request, baseURL: base, serverID: serverID)
        }
        #expect(await client.redeemed.isEmpty)
    }
}

/// The message a person reads must not name a cause Astrid did not establish.
struct SignInMessageTests {
    @Test
    func anUnclassifiedFailureDoesNotClaimTheServerIsUnreachable() {
        let message = SignInMessage.describe(SignInError(transport: CocoaError(.featureUnsupported)))
        #expect(!message.contains("could not be reached"))
        // It says something went wrong without guessing why.
        #expect(message.contains("went wrong while signing in"))
    }

    @Test
    func anUnknownNetworkErrorDoesNotClaimTheServerIsUnreachable() {
        let message = SignInMessage.describe(SignInError.transport(.network(URLError(.unknown))))
        #expect(!message.contains("could not be reached"))
    }

    /// A real refusal is still named as one.
    @Test
    func aRefusedConnectionStillSaysTheServerCouldNotBeReached() {
        let message = SignInMessage.describe(
            SignInError.transport(.network(URLError(.cannotConnectToHost)))
        )
        #expect(message.contains("could not be reached"))
    }
}

/// Records the URLs the flow hands the browser.
actor OpenedURLs {
    private(set) var values: [URL] = []
    func record(_ url: URL) { values.append(url) }
    var single: URL? { values.count == 1 ? values[0] : nil }
}

/// A stand-in for the server's sign-in operations.
final class StubAuthenticator: Authenticating, @unchecked Sendable {
    struct Redemption: Equatable {
        let code: String
        let verifier: String
    }

    static let ssoProvider = SignInProvider(
        id: "plugin-3", displayName: "Example SSO", mode: .oauth, iconURL: nil,
        nativeStartPath: "/api/v2/auth/oauth/3/native/start", isDefault: false
    )

    private let lock = NSLock()
    private var redemptions: [Redemption] = []
    private let capabilities: OAuthCapabilities
    private let providers: [SignInProvider]
    private let providersError: SiloAPIError?
    private let refreshError: SiloAPIError?
    private let loginError: SiloAPIError?

    init(
        capabilities: OAuthCapabilities = OAuthCapabilities(native: true, state: .available),
        providers: [SignInProvider] = [
            SignInProvider(id: "local", displayName: "Silo account", mode: .credentials,
                           iconURL: nil, nativeStartPath: nil, isDefault: true),
            StubAuthenticator.ssoProvider
        ],
        providersError: SiloAPIError? = nil,
        refreshError: SiloAPIError? = nil,
        loginError: SiloAPIError? = nil
    ) {
        self.loginError = loginError
        self.capabilities = capabilities
        self.providers = providers
        self.providersError = providersError
        self.refreshError = refreshError
    }

    var redeemed: [Redemption] { lock.withLock { redemptions } }

    func passwordLogin(_ username: String, password: String, provider: String?, baseURL: URL) async throws -> AuthSession {
        if let loginError { throw loginError }
        guard username == "laura", password == " secret " else { throw SignInError.nothingToOffer }
        return StubbedSession.session
    }

    func authProviders(baseURL: URL) async throws -> SignInProviderList {
        if let providersError { throw providersError }
        return SignInProviderList(providers: providers, passwordLogin: true)
    }

    func oauthCapabilities(baseURL: URL) async throws -> OAuthCapabilities {
        capabilities
    }

    func completeOAuthLogin(code: String, codeVerifier: String, baseURL: URL) async throws -> AuthSession {
        lock.withLock { redemptions.append(Redemption(code: code, verifier: codeVerifier)) }
        return StubbedSession.session
    }

    func refreshSession(refreshToken: String, baseURL: URL) async throws -> RefreshedTokens {
        if let refreshError { throw refreshError }
        return RefreshedTokens(accessToken: "acc", refreshToken: "ref", expiresIn: 3600)
    }

    func providerLogout(accessToken: String, baseURL: URL) async throws -> ProviderLogout {
        ProviderLogout(endSessionURL: nil)
    }

    func logout(accessToken: String, baseURL: URL) async throws {}
}

/// One decoded session, from the contract's native completion fixture.
enum StubbedSession {
    static let session: AuthSession = {
        // Decoding the official fixture keeps the stub honest about the shape.
        // swiftlint:disable:next force_try
        try! JSONDecoder().decode(AuthSession.self, from: Fixture.completeOAuthLoginNative)
    }()
}
