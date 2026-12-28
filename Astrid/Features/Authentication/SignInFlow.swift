//
//  SignInFlow.swift
//  Astrid
//

import Foundation

/// The whole native sign-in, in the order the contract describes:
///
/// 1. Read the handshake capabilities and the providers.
/// 2. Build the PKCE request and open the server's native start in the
///    system browser.
/// 3. Wait for the app redirect.
/// 4. Check its `state`, `iss` and `server`, then redeem the code.
///
/// The browser is injected so the whole flow is testable without one, and so
/// the app keeps the one rule the contract states: the app opens the saved
/// server's own start and never a provider's origin.
nonisolated struct SignInFlow: Sendable {
    /// Hands a URL to the system browser. Throwing means it could not open.
    typealias OpenBrowser = @Sendable (URL) async throws -> Void

    let client: any Authenticating
    let openBrowser: OpenBrowser

    /// What the sign-in screen can offer for one saved server.
    struct Offer: Equatable, Sendable {
        /// Providers this build can sign in with: oauth, with a native start.
        var providers: [SignInProvider]
        /// Whether any listed provider takes a password.
        let passwordLoginAvailable: Bool
        /// Whether the server serves the native handoff at all.
        let nativeSignInServed: Bool
        var device: DeviceCapability?
        /// The providers that take a password, when there is one to choose.
        var credentialProviders: [SignInProvider] = []
        var passwordResetAvailable = false
    }

    /// Reads what the screen may offer. Transport failures are thrown as
    /// `SignInError` so one message type covers the whole screen.
    func offer(baseURL: URL) async throws -> Offer {
        do {
            async let device = try? client.deviceCapability(baseURL: baseURL)
            async let capabilities = try? client.oauthCapabilities(baseURL: baseURL)
            async let reset = client.offersPasswordReset(baseURL: baseURL)
            let list = try await client.authProviders(baseURL: baseURL)
            let credentials = list.providers.filter { $0.mode == .credentials }
            return Offer(
                providers: list.providers.filter(\.supportsNativeSignIn),
                passwordLoginAvailable: list.passwordLogin,
                nativeSignInServed: await capabilities?.supportsNativeSignIn == true, device: await device,
                credentialProviders: credentials.count > 1 ? credentials : [],
                passwordResetAvailable: await reset
            )
        } catch {
            throw SignInError(transport: error)
        }
    }

    /// Starts a sign-in: builds the request, opens the browser, and returns
    /// the request whose state and verifier the redirect is checked against.
    func start(provider: SignInProvider, baseURL: URL, request: OAuthRequest = OAuthRequest()) async throws -> OAuthRequest {
        guard let url = request.authorizationURL(provider: provider, baseURL: baseURL) else {
            throw SignInError.noNativeStart(provider: provider.displayName)
        }
        do {
            try await openBrowser(url)
        } catch {
            throw SignInError.browserCouldNotOpen
        }
        return request
    }

    /// Finishes a sign-in from the app redirect: checks it, then redeems the
    /// code at the saved server. A redirect that cannot be trusted is reported
    /// as `.redirectRejected` and nothing is redeemed.
    func finish(
        url: URL,
        request: OAuthRequest,
        baseURL: URL,
        serverID: String?
    ) async throws -> AuthSession {
        switch OAuthRedirect.outcome(for: url, state: request.state, savedBaseURL: baseURL, serverID: serverID) {
        case .rejected:
            throw SignInError.redirectRejected
        case .failure(let reason):
            throw SignInError.refused(reason: reason)
        case .code(let code):
            do {
                return try await client.completeOAuthLogin(
                    code: code, codeVerifier: request.codeVerifier, baseURL: baseURL
                )
            } catch {
                throw SignInError(transport: error)
            }
        }
    }
}

/// Why a sign-in did not end with a session, in terms the screen can act on.
nonisolated enum SignInError: Error, Equatable, Sendable {
    /// The provider cannot start a native sign-in, though the list offered it.
    case noNativeStart(provider: String)
    /// The system browser did not open.
    case browserCouldNotOpen
    /// The redirect did not carry this attempt's state, the saved server's
    /// origin, or the saved server's identity. Nothing was redeemed.
    case redirectRejected
    /// The server reported a documented failure reason on the redirect.
    case refused(reason: String)
    /// The server refused the request.
    case problem(SiloProblem)
    /// The server could not be reached, or answered unusably.
    case transport(SiloAPIError)
    /// Nothing usable remains to offer.
    case nothingToOffer

    init(transport error: Error) {
        switch error {
        case let apiError as SiloAPIError:
            switch apiError {
            case .problem(let problem): self = .problem(problem)
            default: self = .transport(apiError)
            }
        default:
            self = .transport(.network(URLError(.unknown)))
        }
    }
}

extension SiloProblem {
    /// Whether the server refused the username or password, rather than
    /// failing to answer the attempt.
    var rejectsCredentials: Bool {
        status == 401 || ["invalid_credentials", "invalid_password"].contains(code)
    }
}

/// What the sign-in screen tells a person about a failure.
enum SignInMessage {
    static func describe(_ error: Error) -> String {
        switch error {
        case SignInError.browserCouldNotOpen:
            return L10n.string("Astrid could not open your browser. Sign-in needs it to reach your provider.")
        case SignInError.redirectRejected:
            return L10n.string("This sign-in came back in a way Astrid could not trust, so nothing was signed in.")
        case SignInError.noNativeStart:
            return L10n.string("That provider cannot sign in from Astrid on this server.")
        case SignInError.refused(let reason):
            return refusal(reason)
        case SignInError.nothingToOffer:
            return L10n.string("This server has no sign-in method Astrid supports yet.")
        case SignInError.problem(let problem):
            return problemMessage(for: problem)
        case SignInError.transport(let failure):
            return transportMessage(for: failure)
        default:
            // A sign-in step that did not raise a typed error. Saying the
            // server was unreachable would invent a reason, so it does not:
            // an unknown transport failure reaches here with its own message.
            return L10n.string("Something went wrong while signing in. Try again, or use your server's web page.")
        }
    }

    /// The documented failure reasons the redirect can carry.
    private static func refusal(_ reason: String) -> String {
        switch reason {
        case "not_permitted":
            return L10n.string("Your provider did not permit access to this server.")
        case "account_required":
            return L10n.string("This server has no account for you, and does not create accounts automatically.")
        case "account_disabled":
            return L10n.string("That account is disabled on this server.")
        case "email_in_use":
            return L10n.string("That email already belongs to a different account on this server.")
        case "identity_linked_elsewhere":
            return L10n.string("That sign-in is already linked to a different account on this server.")
        case "provider_unavailable":
            return L10n.string("Your provider could not be reached. Try again shortly.")
        case "session_expired":
            return L10n.string("That sign-in took too long. Try again.")
        case "state_invalid":
            return L10n.string("This sign-in came back in a way Astrid could not trust, so nothing was signed in.")
        case "login_failed":
            return L10n.string("Signing in failed at the provider.")
        default:
            return L10n.string("Astrid could not sign you in.")
        }
    }

    private static func problemMessage(for problem: SiloProblem) -> String {
        switch problem.code {
        case _ where problem.rejectsCredentials:
            return L10n.string("Incorrect username or password. Please try again.")
        case "rate_limited":
            return L10n.string("Too many sign-in attempts. Wait a moment, then try again.")
        case "provider_unavailable":
            return L10n.string("Your provider could not be reached. Try again shortly.")
        case "invalid_grant":
            return L10n.string("That sign-in could not be completed. Try again.")
        case "invalid_token":
            return L10n.string("That sign-in has expired. Try again.")
        case _ where problem.status >= 500:
            return L10n.string("The server could not answer right now. Try again shortly.")
        default:
            return L10n.string("The server refused sign-in. Check your account or contact your administrator.")
        }
    }

    private static func transportMessage(for failure: SiloAPIError) -> String {
        switch failure {
        case .network(let error):
            switch error.code {
            case .timedOut:
                return L10n.string("The server did not answer in time.")
            case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost:
                return L10n.string("The server could not be reached. Check it is running.")
            case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .secureConnectionFailed,
                 .serverCertificateHasBadDate, .serverCertificateNotYetValid:
                return L10n.string("The server's certificate is not trusted by this Mac.")
            case .unknown:
                // Raised when a step failed for a reason Astrid did not
                // classify; saying the server was unreachable would be a guess.
                return L10n.string("Something went wrong while signing in. Try again.")
            default:
                return L10n.string("The server could not be reached.")
            }
        default:
            return L10n.string("The server answered in a way Astrid could not read.")
        }
    }
}

extension SignInModel {
    /// Asks Silo to email a reset link. Answers whether the request was taken.
    func requestPasswordReset(login: String) async -> Bool {
        let name = login.trimmingCharacters(in: .whitespacesAndNewlines)
        guard offer?.passwordResetAvailable == true, !name.isEmpty else { return false }
        return (try? await flow.client.requestPasswordReset(login: name, baseURL: baseURL)) != nil
    }
}
