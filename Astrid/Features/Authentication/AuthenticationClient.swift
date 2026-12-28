//
//  AuthenticationClient.swift
//  Astrid
//

import Foundation

/// The documented sign-in operations: provider discovery, the native OAuth
/// handoff and its token exchange.
///
/// Off the main actor, like `SiloAPIClient`: a request that no longer matters
/// must not keep the UI waiting. Every operation names a case of
/// `SiloAPIEntryPoint`, so a path can never be free-form.
nonisolated protocol AccountReading: Sendable {
    func currentUser(accessToken: String, baseURL: URL) async throws -> SignedInAccount
}

nonisolated protocol Authenticating: InteractiveLogin {
    /// `listAuthProviders`: how the server lets people sign in.
    func authProviders(baseURL: URL) async throws -> SignInProviderList
    /// `getOAuthHandshakeCapabilities`: whether the native handoff is served.
    func oauthCapabilities(baseURL: URL) async throws -> OAuthCapabilities
    /// `completeOAuthLogin`: redeems the callback's code for a session.
    func completeOAuthLogin(code: String, codeVerifier: String, baseURL: URL) async throws -> AuthSession
    /// `refreshSession`: exchanges the refresh token for a new pair, which
    /// replaces the old one.
    func refreshSession(refreshToken: String, baseURL: URL) async throws -> RefreshedTokens
    /// `getProviderLogout`: the provider's end-session URL, when it has one.
    func providerLogout(accessToken: String, baseURL: URL) async throws -> ProviderLogout
    /// `logout`: ends the session this access token belongs to.
    func logout(accessToken: String, baseURL: URL) async throws
    /// Cancels outstanding requests when the sign-in screen goes away.
    func invalidate()
}

extension Authenticating {
    func invalidate() {}
}

/// The documented `refreshSession` body: the token alone.
private struct RefreshSessionBody: Encodable {
    let refreshToken: String

    enum CodingKeys: String, CodingKey {
        case refreshToken = "refresh_token"
    }
}

/// The `completeOAuthLogin` request body: both members required and non-null.
private struct CompleteOAuthLoginBody: Encodable {
    let code: String
    let codeVerifier: String

    enum CodingKeys: String, CodingKey {
        case code
        case codeVerifier = "code_verifier"
    }
}

/// The sign-in operations over the same URLSession rules as every other
/// request: redirects refused, a session invalidated when released, and only
/// documented entry points.
final class AuthenticationClient: Authenticating, AccountReading, @unchecked Sendable {
    private let session: URLSession
    private let diagnostics: SiloDiagnostics

    init(timeoutSeconds: TimeInterval = 20, diagnostics: SiloDiagnostics = .shared) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeoutSeconds
        configuration.timeoutIntervalForResource = timeoutSeconds * 2
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration, delegate: RedirectRefusal(), delegateQueue: nil)
        self.diagnostics = diagnostics
    }

    /// For tests, which answer requests without a network.
    init(session: URLSession, diagnostics: SiloDiagnostics) {
        self.session = session
        self.diagnostics = diagnostics
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    func invalidate() {
        session.invalidateAndCancel()
    }

    func deviceCapability(baseURL: URL) async throws -> DeviceCapability {
        try await get(.deviceCapability, baseURL: baseURL, operationName: "getDeviceLoginCapability")
    }

    func passwordLogin(_ username: String, password: String, provider: String?, baseURL: URL) async throws -> AuthSession {
        var body = ["username": username, "password": password]
        body["provider"] = provider
        return try await submit(.passwordLogin, body, baseURL, "login")
    }

    private struct Capability: Decodable {
        let state: String
        let allowed: Bool
    }

    func offersPasswordReset(baseURL: URL) async -> Bool {
        let answer: Capability? = try? await get(
            .passwordResetCapability, baseURL: baseURL, operationName: "getPasswordResetCapability")
        return answer?.allowed == true && answer?.state == "available"
    }

    /// Silo answers the same whether or not an account matches.
    func requestPasswordReset(login: String, baseURL: URL) async throws {
        var request = makeRequest(.passwordResets, baseURL: baseURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["login": login])
        try await sendIgnoringBody(
            request, context: .account(baseURL: baseURL, hasAccessToken: false), operationName: "requestPasswordReset")
    }

    func startDevice(baseURL: URL) async throws -> DeviceStart {
        try await submit(.deviceStart,
                         ["device_name": "Astrid", "device_platform": SiloClientIdentity.devicePlatform], baseURL, "startDeviceLogin")
    }

    func pollDevice(_ code: String, baseURL: URL) async throws -> DevicePoll {
        try await submit(.devicePoll, ["device_code": code], baseURL, "pollDeviceLogin")
    }

    func cancelDevice(_ code: String, baseURL: URL) async throws {
        let _: [String: String] = try await submit(.deviceCancel, ["device_code": code], baseURL, "cancelDeviceLogin")
    }

    private func submit<Value: Decodable>(
        _ endpoint: SiloAPIEntryPoint, _ body: [String: String], _ baseURL: URL, _ operation: String) async throws -> Value {
        var request = makeRequest(endpoint, baseURL: baseURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await send(request, decoding: Value.self, baseURL: baseURL, operationName: operation)
    }

    func authProviders(baseURL: URL) async throws -> SignInProviderList {
        try await get(.authProviders, baseURL: baseURL, operationName: "listAuthProviders")
    }

    func oauthCapabilities(baseURL: URL) async throws -> OAuthCapabilities {
        try await get(.oauthCapabilities, baseURL: baseURL, operationName: "getOAuthHandshakeCapabilities")
    }

    func completeOAuthLogin(code: String, codeVerifier: String, baseURL: URL) async throws -> AuthSession {
        var request = makeRequest(.completeOAuthLogin, baseURL: baseURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            CompleteOAuthLoginBody(code: code, codeVerifier: codeVerifier),
            method: "POST", url: request.url ?? baseURL,
            context: .publicRequest(baseURL: baseURL), operationName: "completeOAuthLogin"
        )
        return try await send(request, decoding: AuthSession.self, baseURL: baseURL, operationName: "completeOAuthLogin")
    }

    func refreshSession(refreshToken: String, baseURL: URL) async throws -> RefreshedTokens {
        var request = makeRequest(.refreshSession, baseURL: baseURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            RefreshSessionBody(refreshToken: refreshToken),
            method: "POST", url: request.url ?? baseURL,
            context: .publicRequest(baseURL: baseURL), operationName: "refreshSession"
        )
        return try await send(request, decoding: RefreshedTokens.self, baseURL: baseURL, operationName: "refreshSession")
    }

    func providerLogout(accessToken: String, baseURL: URL) async throws -> ProviderLogout {
        var request = makeRequest(.providerLogout, baseURL: baseURL)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(
            request, decoding: ProviderLogout.self, baseURL: baseURL,
            context: .account(baseURL: baseURL, hasAccessToken: !accessToken.isEmpty),
            operationName: "getProviderLogout"
        )
    }

    func currentUser(accessToken: String, baseURL: URL) async throws -> SignedInAccount {
        var request = makeRequest(.accountMe, baseURL: baseURL)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        return try await send(request, decoding: SignedInAccount.self,
                              context: .account(baseURL: baseURL), operationName: "getCurrentUser")
    }

    func logout(accessToken: String, baseURL: URL) async throws {
        var request = makeRequest(.logout, baseURL: baseURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        try await sendIgnoringBody(
            request,
            context: .account(baseURL: baseURL, hasAccessToken: !accessToken.isEmpty),
            operationName: "logout"
        )
    }

    private func get<Value: Decodable>(
        _ entryPoint: SiloAPIEntryPoint, baseURL: URL, operationName: String
    ) async throws -> Value {
        var request = makeRequest(entryPoint, baseURL: baseURL)
        request.httpMethod = "GET"
        return try await send(request, decoding: Value.self, baseURL: baseURL, operationName: operationName)
    }

    private func makeRequest(_ entryPoint: SiloAPIEntryPoint, baseURL: URL) -> URLRequest {
        var request = URLRequest(url: SiloRequestURL.make(entryPoint: entryPoint, baseURL: baseURL))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        SiloClientIdentity.apply(to: &request)
        // Sign-in is where the server records the device on the session.
        SiloClientIdentity.applyDeviceHeaders(to: &request)
        request.setValue(SiloClientIdentity.devicePlatform, forHTTPHeaderField: "X-Silo-Device-Platform")
        return request
    }

    private func send<Value: Decodable>(
        _ request: URLRequest,
        decoding: Value.Type,
        baseURL: URL? = nil,
        context: SiloDiagnosticContext? = nil,
        operationName: String? = nil
    ) async throws -> Value {
        let context = context ?? .publicRequest(baseURL: baseURL ?? request.url ?? URL(fileURLWithPath: "/"))
        let response = try await perform(request, context: context, operationName: operationName)
        switch response.status {
        case 200..<300:
            do {
                let value = try JSONDecoder().decode(Value.self, from: response.data)
                response.exchange.complete(status: response.status, body: response.data, contentType: response.contentType)
                return value
            } catch {
                response.exchange.completeDecodingFailure(
                    status: response.status, body: response.data, error: error, contentType: response.contentType
                )
                throw SiloAPIError.decodingFailed(
                    statusCode: response.status,
                    detail: SiloDiagnosticExchange.describe(decodingError: error)
                )
            }
        case 429 where operationName == "pollDeviceLogin":
            diagnostics.completeHTTPFailure(response)
            throw DevicePollLimit(seconds: response.retryAfter ?? 5)
        default:
            throw diagnostics.httpFailureError(for: response)
        }
    }

    /// A request whose success carries no body, such as `logout`'s 204.
    private func sendIgnoringBody(
        _ request: URLRequest, context: SiloDiagnosticContext, operationName: String
    ) async throws {
        let response = try await perform(request, context: context, operationName: operationName)
        switch response.status {
        case 200..<300:
            response.exchange.complete(status: response.status, body: response.data, contentType: response.contentType)
        default:
            throw diagnostics.httpFailureError(for: response)
        }
    }

    /// Performs the request and applies the documented status handling.
    /// Every exchange is recorded in `SiloDiagnostics`, which redacts the
    /// authorization header and token-bearing body members.
    private func perform(
        _ request: URLRequest, context: SiloDiagnosticContext, operationName: String?
    ) async throws -> SiloDiagnosticHTTPResponse {
        try await diagnostics.send(
            request, session: session, context: context, operationName: operationName
        )
    }
}
