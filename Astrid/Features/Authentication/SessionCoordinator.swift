//
//  SessionCoordinator.swift
//  Astrid
//

import Foundation
import Observation

/// A signed-in session, kept alive across refreshes.
///
/// One place owns the tokens after sign-in: it refreshes before an access token
/// expires, replaces the refresh token the server rotates on every refresh, and
/// ends the session only when the server refuses the refresh. The contract
/// separates those two cases sharply (`auth-api.md`, "When the server cannot
/// check a session"): a 503 means the server did not judge the credential, so
/// the tokens are kept and the call is retried; only a 401 ends the session.
@MainActor
@Observable
final class SessionCoordinator {
    enum State: Equatable {
        /// A usable token pair is held.
        case active
        /// The server refused the refresh: the session is over.
        case ended
    }

    private(set) var state: State = .active
    /// `expires_in` of the access token currently held.
    private(set) var accessTokenExpiry: Date

    @ObservationIgnored private let client: any Authenticating
    @ObservationIgnored private let store: any CredentialStoring
    @ObservationIgnored private let serverKey: String
    @ObservationIgnored private let baseURL: URL
    @ObservationIgnored private var tokens: RefreshedTokens
    /// The access token just rotated, so a request that raced the rotation can
    /// retry once with the committed replacement instead of failing with 401.
    @ObservationIgnored private var supersededAccessToken: String?
    /// Public account details, kept with the session for the screen.
    @ObservationIgnored private(set) var account: SignedInAccount?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    // Weak membership avoids retaining a session or an access token after a window closes.
    private static let sessions = NSHashTable<SessionCoordinator>.weakObjects()
    @ObservationIgnored var onAccountChanged: ((SignedInAccount) -> Void)?
    @ObservationIgnored var onRevoked: (() -> Void)?
    @ObservationIgnored private var retryAfter = Date.distantPast
    @ObservationIgnored private var forcedRefreshToken: String?
    private(set) var hasRefreshed = false
    private(set) var deletionFailed = false

    /// Refresh this long before expiry, so a request never races the clock.
    static let refreshMargin: TimeInterval = 60

    init(
        client: any Authenticating,
        store: any CredentialStoring,
        serverKey: String,
        baseURL: URL,
        tokens: RefreshedTokens,
        account: SignedInAccount?
    ) {
        self.client = client
        self.store = store
        self.serverKey = serverKey
        self.baseURL = baseURL
        self.tokens = tokens
        self.account = account
        accessTokenExpiry = tokens.accessTokenExpiry
        Self.sessions.add(self)
    }

    /// A new access token for a request Silo refused because its own expired.
    static func replacement(for request: URLRequest, refusedWith status: Int, body: Data) async -> String? {
        guard status == 401, !Task.isCancelled,
              let problem = try? JSONDecoder().decode(SiloProblem.self, from: body),
              ["token_refresh_required", "session_expired", "authentication_required"].contains(problem.code)
        else { return nil }
        return await replacement(for: request)
    }

    /// Only the session that sent this exact bearer to its own API may rotate it.
    static func replacement(for request: URLRequest) async -> String? {
        guard let sent = request.value(forHTTPHeaderField: "Authorization"),
              sent.hasPrefix("Bearer "),
              let url = request.url,
              let owner = sessions.allObjects.first(where: {
                  $0.state == .active &&
                      (sent == "Bearer \($0.tokens.accessToken)" ||
                          sent == $0.supersededAccessToken.map { "Bearer \($0)" }) &&
                      url.absoluteString.hasPrefix($0.baseURL.appendingPathComponent("api/v2").absoluteString + "/")
              }) else { return nil }
        let sentToken = String(sent.dropFirst("Bearer ".count))
        guard !sentToken.isEmpty else { return nil }
        if sentToken != owner.tokens.accessToken {
            guard !Task.isCancelled else { return nil }
            return owner.tokens.accessToken
        }
        await owner.refreshIfPossible(force: true)
        guard owner.state == .active, !Task.isCancelled else { return nil }
        let replacement = owner.tokens.accessToken
        guard !replacement.isEmpty, replacement != sentToken else { return nil }
        return replacement
    }

    /// The access token for a request, after refreshing when it is due.
    ///
    /// Returns nil when the session has ended, so a caller never sends a
    /// credential the server already refused.
    func accessToken() async -> String? {
        guard state == .active else { return nil }
        if needsRefresh {
            await refreshIfPossible()
        }
        return state == .active && accessTokenExpiry > Date() ? tokens.accessToken : nil
    }

    /// Prevent late results from updating a departed server.
    ///
    /// A refresh already sent may have rotated the token at the server, so it is
    /// returned for the caller to let finish: its new pair is still stored for
    /// the next visit, or the saved session would be a token Silo has retired.
    @discardableResult
    func detach() -> Task<Void, Never>? {
        state = .ended
        supersededAccessToken = nil
        forcedRefreshToken = nil
        Self.sessions.remove(self)
        return refreshTask
    }

    /// Keeps a rotation that arrived after this session was detached. Only the
    /// session the refresh replaced is updated: a sign-out, a forgotten server
    /// or a newer sign-in must not be undone.
    private func storeDetachedRotation(_ pair: RefreshedTokens, replacing refreshToken: String) {
        guard !pair.accessToken.isEmpty, !pair.refreshToken.isEmpty else { return }
        do {
            guard let stored = try store.credentials(for: serverKey),
                  stored.refreshToken == refreshToken else { return }
            try store.save(
                StoredCredentials(
                    accessToken: pair.accessToken, refreshToken: pair.refreshToken, account: stored.account),
                for: serverKey)
        } catch {
            AstridDiagnosticIssueLog.shared.record(.credentialStorageFailure)
            SignInLog.signOutStepFailed("keychain save", error: error)
        }
    }

    func refreshIfPossible(force: Bool = false) async {
        guard state == .active else { return }
        if let refreshTask {
            await refreshTask.value
            return
        }
        if force {
            // A 401 is an authoritative rejection, so retry once immediately;
            // never hammer a failing refresh for the same access token.
            guard forcedRefreshToken != tokens.accessToken || Date() >= retryAfter else { return }
            forcedRefreshToken = tokens.accessToken
        } else {
            guard Date() >= retryAfter else { return }
        }
        let task = Task {
            defer { refreshTask = nil }
            guard state == .active else { return }
            let sent = tokens.refreshToken
            do {
                let pair = try await client.refreshSession(refreshToken: sent, baseURL: baseURL)
                guard state == .active else {
                    storeDetachedRotation(pair, replacing: sent)
                    return
                }
                guard !pair.accessToken.isEmpty, !pair.refreshToken.isEmpty, pair.expiresIn > 0 else {
                    retryAfter = Date(timeIntervalSinceNow: 15)
                    return
                }
                hasRefreshed = true
                apply(pair)
                await updateAccount()
            } catch {
                if state == .active { handleRefreshFailure(error) }
            }
        }
        refreshTask = task
        await task.value
    }

    /// End local authority before any suspension. Fetch the provider URL before remote logout.
    func signOut() async -> URL? {
        guard state == .active else { return nil }
        detach()?.cancel()
        removeCredentials()
        let accessToken = tokens.accessToken
        var endSessionURL: URL?
        do {
            endSessionURL = try await client.providerLogout(accessToken: accessToken, baseURL: baseURL).endSessionURL
        } catch {
            SignInLog.signOutStepFailed("provider-logout", error: error)
        }
        do {
            try await client.logout(accessToken: accessToken, baseURL: baseURL)
        } catch {
            SignInLog.signOutStepFailed("logout", error: error)
        }
        if !deletionFailed { SignInLog.signedOut() }
        return endSessionURL
    }

    /// Reads the account again. Silo renews the session after a role change,
    /// but a changed permission or access group reaches only this read.
    func refreshAccount() async {
        guard await accessToken() != nil else { return }
        await updateAccount()
    }

    // MARK: - Private

    private func removeCredentials() {
        do {
            try store.remove(for: serverKey)
        } catch {
            AstridDiagnosticIssueLog.shared.record(.credentialStorageFailure)
            deletionFailed = true
            SignInLog.signOutStepFailed("keychain", error: error)
        }
    }

    private var needsRefresh: Bool {
        Date(timeIntervalSinceNow: Self.refreshMargin) >= accessTokenExpiry
    }

    private func updateAccount() async {
        guard let reader = client as? any AccountReading, let account else { return }
        do {
            let latest = try await reader.currentUser(accessToken: tokens.accessToken, baseURL: baseURL)
            guard state == .active, latest.id == account.id, latest != account else { return }
            self.account = latest
            onAccountChanged?(latest)
            // The pair may have rotated during the read. Keep the current one.
            try store.save(StoredCredentials(accessToken: tokens.accessToken, refreshToken: tokens.refreshToken,
                                             account: latest), for: serverKey)
        } catch {
            SignInLog.refreshDeferred(SignInLog.describe(error))
        }
    }

    private func apply(_ refreshed: RefreshedTokens) {
        // The server rotates the refresh token on every refresh, so the one
        // just replaced is gone: only the new pair is kept, in memory and in
        // the Keychain.
        let previousAccessToken = tokens.accessToken
        tokens = refreshed
        if refreshed.accessToken != previousAccessToken {
            supersededAccessToken = previousAccessToken
        }
        forcedRefreshToken = nil
        accessTokenExpiry = refreshed.accessTokenExpiry
        do {
            try store.save(
                StoredCredentials(
                    accessToken: refreshed.accessToken,
                    refreshToken: refreshed.refreshToken,
                    account: account
                ),
                for: serverKey
            )
        } catch {
            // The session still works for this run; a storage failure must not
            // sign the person out, and is reported rather than hidden.
            AstridDiagnosticIssueLog.shared.record(.credentialStorageFailure)
            SignInLog.signOutStepFailed("keychain save", error: error)
        }
        SignInLog.refreshed()
    }

    private func handleRefreshFailure(_ error: Error) {
        guard let problem = Self.refusedProblem(error), problem.status == 401 else {
            // A 503 (server could not check), a provider outage, or a network
            // failure: the credential was not judged. Keep the tokens.
            retryAfter = Date(timeIntervalSinceNow: 15)
            SignInLog.refreshDeferred(SignInLog.describe(error))
            return
        }
        // The only answer that ends a session: the server judged the refresh
        // token and refused it. `refreshSession` throws the transport error
        // (`SiloAPIError.problem`), not the typed `SignInError`; both forms
        // end the session here.
        state = .ended
        removeCredentials()
        onRevoked?()
        SignInLog.sessionEnded(reason: problem.code)
    }

    private static func refusedProblem(_ error: Error) -> SiloProblem? {
        switch error {
        case SignInError.problem(let problem): problem
        case SiloAPIError.problem(let problem): problem
        default: nil
        }
    }
}
