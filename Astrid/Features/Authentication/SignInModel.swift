//
//  SignInModel.swift
//  Astrid
//

import Foundation
import Observation

/// Drives the sign-in screen for one saved server: what it may offer, the
/// attempt in progress, and what to say when one fails.
///
/// It owns the state machine so the view only describes the screen. One
/// attempt exists at a time: starting another discards the first. An explicit
/// state rather than a catch-all keeps "a redirect that is not ours" from
/// being confused with "the sign-in failed".
@MainActor
@Observable
final class SignInModel {
    /// Where the screen is.
    enum Stage: Equatable {
        /// Reading what the server offers.
        case loading
        case ready
        /// A password, browser or device request is in progress.
        case waiting
        /// A session exists.
        case signedIn(AccountSession)
    }

    private(set) var stage: Stage = .loading
    private(set) var offer: SignInFlow.Offer?
    private(set) var devicePrompt: DevicePrompt?
    private(set) var activity: String?
    var onChange: (() -> Void)?
    /// Why the last attempt failed, with the fields to correct.
    private(set) var inputFailure: InputFailure?
    /// Setting a message alone reports a failure of the whole form.
    private(set) var errorMessage: String? {
        get { inputFailure?.message }
        set { inputFailure = newValue.map { InputFailure($0) } }
    }
    private(set) var previousUsername: String?

    @ObservationIgnored let flow: SignInFlow
    /// The saved server this screen signs in to. The view resolves a
    /// provider's relative icon path against it.
    @ObservationIgnored let baseURL: URL
    @ObservationIgnored private let serverID: String?
    @ObservationIgnored private let store: any CredentialStoring
    /// The attempt waiting for its redirect, with the provider it belongs to.
    @ObservationIgnored private var pending: PendingSignIn?
    /// Claim the callback before suspending for redemption.
    @ObservationIgnored private var redeeming = false
    @ObservationIgnored private var loadingOffer = false
    /// Ends a wait the system never answers.
    @ObservationIgnored private var waitTask: Task<Void, Never>?

    /// How long the screen waits for the browser before it stops. The server
    /// bounds its own completion code; this bounds the person's patience.
    static let browserWaitLimit: Duration = .seconds(300)

    init(
        flow: SignInFlow,
        baseURL: URL,
        serverID: String?,
        store: any CredentialStoring = MigratingCredentials()
    ) {
        self.flow = flow
        self.baseURL = baseURL
        self.serverID = serverID
        self.store = store
    }

    /// Not actor-isolated: SwiftUI releases a screen's model during a view
    /// update, and under the project's default MainActor isolation the
    /// compiler-synthesised isolated deinit routes through
    /// `swift_task_deinitOnExecutor`, which crashes in the Swift concurrency
    /// runtime's main-executor check on this toolchain (Swift 6.4.2). The
    /// nonisolated deinit releases the model's storage without that path.
    nonisolated deinit {}

    private struct PendingSignIn {
        let request: OAuthRequest
        let provider: SignInProvider
    }

    /// The live session, once one exists; it owns refresh and sign-out.
    private(set) var coordinator: SessionCoordinator?

    /// The signed-in account, when there is one.
    var signedInAccount: SignedInAccount? {
        if case .signedIn(let session) = stage { return session.account }
        return nil
    }

    /// The access token for an authenticated request, refreshed when due.
    ///
    /// Returns nil when the session has ended, so no caller ever sends a
    /// credential the server already refused.
    func currentAccessToken() async -> String? {
        await coordinator?.accessToken()
    }

    /// The provider a restored session was signed in with, when known.
    @ObservationIgnored private var restoredProvider: SignInProvider?

    /// Start checking reachability alongside the first Keychain session refresh.
    @ObservationIgnored var onRestoringSession: (() -> Void)?

    /// Production checks a known deployment before sending its saved refresh token.
    @ObservationIgnored var deploymentIdentity: ((URL) async throws -> String)?
    /// The server refused the stored session, so local profile memory tied to
    /// it must not survive for a different account.
    @ObservationIgnored var onSessionRevoked: (() -> Void)?
    @ObservationIgnored private var detached = false

    func detach() {
        detached = true
        cancel()
        let client = flow.client
        if let refresh = coordinator?.detach() {
            // Closing the client now would drop the rotated token.
            Task {
                await refresh.value
                client.invalidate()
            }
        } else {
            client.invalidate()
        }
        onChange = nil
        onRestoringSession = nil
        onSessionRevoked = nil
    }

}

extension SignInModel {
    /// A session from a previous launch, if the Keychain holds one for this
    /// server. A session the server has already refused is discarded here.
    private func restoreSession() async throws -> AccountSession? {
        guard let stored = try store.credentials(for: CredentialKey.forServer(at: baseURL)),
              let account = stored.account else { return nil }
        guard !stored.refreshToken.isEmpty, !stored.accessToken.isEmpty, !account.id.isEmpty else { return nil }
        if let serverID, let deploymentIdentity {
            guard try await deploymentIdentity(baseURL) == serverID else { throw RestoreError.changedServer }
        }
        guard !detached else { return nil }
        onRestoringSession?()
        let tokens = RefreshedTokens(
            accessToken: stored.accessToken,
            refreshToken: stored.refreshToken,
            // A restored token has an unknown remaining life; treat it as
            // due now so it is checked before it is used.
            expiresIn: 0
        )
        let coordinator = makeCoordinator(tokens: tokens, account: account)
        self.coordinator = coordinator
        await coordinator.refreshIfPossible()
        guard coordinator.state == .active else {
            self.coordinator = nil
            previousUsername = account.username
            return nil
        }
        guard coordinator.hasRefreshed else {
            coordinator.detach()
            self.coordinator = nil
            throw RestoreError.deferred
        }
        let provider = restoredProvider ?? SignInProvider(
            id: "restored", displayName: "your sign-in provider", mode: .other("restored"),
            iconURL: nil, nativeStartPath: nil, isDefault: false
        )
        SignInLog.sessionRestored(accountID: account.id)
        return AccountSession(account: coordinator.account ?? account, provider: provider)
    }

    /// The coordinator shares this screen's client and store, so a refresh
    /// replaces the same Keychain item the sign-in wrote.
    private func makeCoordinator(tokens: RefreshedTokens, account: SignedInAccount) -> SessionCoordinator {
        let session = SessionCoordinator(
            client: flow.client,
            store: store,
            serverKey: CredentialKey.forServer(at: baseURL),
            baseURL: baseURL,
            tokens: tokens,
            account: account
        )
        session.onAccountChanged = { [weak self, weak session] account in
            guard let self, self.coordinator === session, case .signedIn(let current) = self.stage else { return }
            self.stage = .signedIn(AccountSession(account: account, provider: current.provider))
            self.onChange?()
        }
        session.onRevoked = { [weak self, weak session] in
            guard let self, self.coordinator === session, let account = self.signedInAccount else { return }
            self.previousUsername = account.username
            self.coordinator = nil
            self.restoredProvider = nil
            self.onSessionRevoked?()
            self.stage = .loading
            self.offer = nil
            self.onChange?()
            Task {
                await self.discoverOffer()
                self.onChange?()
            }
        }
        return session
    }

    /// Ends the session at the server, then locally, and opens the provider's
    /// end-session page when it has one. Returns to the sign-in choices.
    func signOut(openURL: (URL) -> Void) async {
        guard let coordinator, coordinator.state == .active else { return }
        let endSessionURL = await coordinator.signOut()
        guard !detached else { return }
        self.coordinator = nil
        restoredProvider = nil
        previousUsername = nil
        errorMessage = nil
        if let endSessionURL { openURL(endSessionURL) }
        offer = nil
        stage = .loading
        await discoverOffer()
        if coordinator.deletionFailed {
            errorMessage = L10n.string("Couldn’t remove the saved session. Check Keychain access and forget this server.")
        }
    }

    private enum RestoreError: Error { case changedServer, deferred }

    /// Reads what the server offers. Safe to call again after a failure.
    ///
    /// A session left in the Keychain by a previous launch is restored first,
    /// so a person who signed in yesterday is not asked again. The tokens are
    /// never printed; the session is checked by the same refresh path every
    /// other request uses.
    func loadOffer() async {
        guard stage == .loading, !loadingOffer else { return }
        loadingOffer = true
        defer { loadingOffer = false }
        do {
            if let restored = try await restoreSession() {
                guard !detached else { return }
                stage = .signedIn(restored)
                return
            }
        } catch RestoreError.changedServer {
            stage = .ready
            errorMessage = L10n.string("A different server answered at this address. Check the address before reconnecting.")
            return
        } catch is CredentialStoreError {
            stage = .ready
            errorMessage = L10n.string("Couldn’t read the saved session. Check Keychain access and try again.")
            return
        } catch {
            stage = .ready
            errorMessage = L10n.string("Couldn’t verify the saved session. Check the connection and try again.")
            return
        }
        guard !detached else { return }
        await discoverOffer()
    }

    private func discoverOffer() async {
        guard !detached else { return }
        SignInLog.offerStarted(server: baseURL)
        do {
            var offer = try await flow.offer(baseURL: baseURL)
            guard !detached else { return }
            if serverID?.isEmpty != false { offer.providers = [] }
            SignInLog.offer(offer)
            self.offer = offer
            stage = .ready
            // "Nothing to sign in with" is only said when the server offers
            // nothing at all: no provider that can sign in natively, and no
            // password. Otherwise the screen explains what each provider does
            // under its button.
            if offer.providers.isEmpty || !offer.nativeSignInServed, !offer.passwordLoginAvailable, offer.device?.available != true {
                errorMessage = SignInMessage.describe(SignInError.nothingToOffer)
            }
        } catch {
            guard !detached else { return }
            errorMessage = SignInMessage.describe(error)
            stage = .ready
        }
    }

    /// Whether a sign-in is in progress, so the screen can offer to cancel it.
    var isWaitingForBrowser: Bool { stage == .waiting && pending != nil }

    /// Opens the provider's native start in the system browser.
    func begin(provider: SignInProvider) async {
        guard !detached, stage == .ready, offer?.nativeSignInServed == true, offer?.providers.contains(provider) == true else { return }
        errorMessage = nil
        let request = OAuthRequest()
        pending = PendingSignIn(request: request, provider: provider)
        stage = .waiting
        startBrowserWait()
        do {
            _ = try await flow.start(provider: provider, baseURL: baseURL, request: request)
        } catch {
            guard pending?.request.state == request.state, !redeeming else { return }
            SignInLog.browserFailed(error)
            endAttempt(with: SignInMessage.describe(error))
        }
    }

    /// The API-v2 origin of the saved server. Every request goes here, and a
    /// browser handed the bare address of the app's own site reaches this.
    var apiBaseURL: URL { baseURL }

    /// The URL the system opened Astrid for.
    ///
    /// Ignored when no attempt is waiting. A redirect carrying an error
    /// reason ends the attempt and is shown. Everything else goes to the flow,
    /// whose own answer decides: a redirect that fails its checks is reported
    /// as such.
    func opened(_ url: URL) async {
        SignInLog.redirectArrived(url: url)
        guard let attempt = pending, !redeeming else {
            SignInLog.redirectHadNoAttempt(url: url)
            return
        }
        let redirect = OAuthRedirect.outcome(
            for: url, state: attempt.request.state, savedBaseURL: baseURL, serverID: serverID
        )
        switch redirect {
        case .rejected(let check):
            // Not this attempt's redirect. It belongs to another server, an
            // older attempt, or the system choosing another app's copy: it is
            // not an answer to what is waiting here, so keep waiting. The
            // check that refused it is logged, because a screen that keeps
            // waiting needs to show why.
            SignInLog.redirectRejected(check: check.rawValue)
            return
        case .failure(let reason):
            SignInLog.redirectRefused(reason: reason)
            let message = SignInMessage.describe(SignInError.refused(reason: reason))
            endAttempt(with: message)
        case .code:
            redeeming = true
            do {
                SignInLog.redeemStarted()
                let session = try await flow.finish(
                    url: url, request: attempt.request, baseURL: baseURL, serverID: serverID
                )
                guard pending?.request.state == attempt.request.state else { return }
                SignInLog.redeemSucceeded(accountID: session.account.id)
                try complete(session, provider: attempt.provider)
            } catch {
                guard pending?.request.state == attempt.request.state else { return }
                SignInLog.redeemFailed(error)
                endAttempt(with: SignInMessage.describe(error))
            }
        }
    }

    private func complete(_ session: AuthSession, provider: SignInProvider) throws {
        guard !session.account.id.isEmpty, !session.accessToken.isEmpty, !session.refreshToken.isEmpty,
              session.expiresIn > 0 else { throw SignInError.nothingToOffer }
        devicePrompt = nil
        activity = nil
        do {
            try persist(session)
        } catch {
            AstridDiagnosticIssueLog.shared.record(.credentialStorageFailure)
            endAttempt(with: L10n.string("Couldn’t save the session. Check Keychain access and sign in again."))
            return
        }
        stopWaiting()
        pending = nil
        let tokens = RefreshedTokens(
            accessToken: session.accessToken,
            refreshToken: session.refreshToken,
            expiresIn: session.expiresIn
        )
        coordinator = makeCoordinator(tokens: tokens, account: session.account)
        restoredProvider = provider
        stage = .signedIn(AccountSession(session: session, provider: provider))
    }

    func retry() async {
        guard stage == .ready else { return }
        errorMessage = nil
        stage = .loading
        await loadOffer()
    }

    func passwordLogin(username: String, password: String, provider: String? = nil) {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard offer?.passwordLoginAvailable == true else { return }
        guard !name.isEmpty, name.count <= 254, (1...1024).contains(password.count) else {
            let field: InputField = name.isEmpty || name.count > 254 ? .username : .password
            inputFailure = InputFailure(L10n.string("Enter your username and password."), fields: [field])
            return
        }
        performLogin("password") { [flow, baseURL] in
            try await flow.client.passwordLogin(name, password: password, provider: provider, baseURL: baseURL)
        }
    }

    func deviceLogin() {
        guard let capability = offer?.device, capability.available else { return }
        let login = DeviceLogin(client: flow.client, baseURL: baseURL, canCancel: capability.cancel)
        performLogin("device") { [weak self] in
            try await login.run { prompt in
                self?.devicePrompt = prompt
                self?.onChange?()
            }
        }
    }

    private func performLogin(_ method: String, request: @escaping @MainActor () async throws -> AuthSession) {
        guard !detached, stage == .ready else { return }
        errorMessage = nil
        activity = method
        stage = .waiting
        waitTask = Task { [weak self] in
            do {
                let session = try await request()
                try Task.checkCancellation()
                let provider = SignInProvider(id: method, displayName: "Silo", mode: .credentials,
                                              iconURL: nil, nativeStartPath: nil, isDefault: false)
                try self?.complete(session, provider: provider)
            } catch SiloAPIError.problem(let problem) where method == "password" && problem.rejectsCredentials {
                guard !Task.isCancelled else { return }
                // Silo never says which of the two was wrong.
                self?.endAttempt(with: L10n.string("Incorrect username or password. Please try again."),
                                 fields: [.username, .password])
            } catch {
                guard !Task.isCancelled else { return }
                self?.endAttempt(with: (error as? DeviceFailure)?.message ?? SignInMessage.describe(SignInError(transport: error)))
            }
            self?.onChange?()
        }
    }

    /// Withdraw the current request without signing out a saved account.
    func cancel() {
        guard stage == .waiting else { return }
        stopWaiting()
        pending = nil
        errorMessage = nil
        stage = .ready
    }

    private func startBrowserWait() {
        waitTask?.cancel()
        waitTask = Task { [weak self] in
            try? await Task.sleep(for: Self.browserWaitLimit)
            guard !Task.isCancelled else { return }
            self?.expireAttempt()
        }
    }

    private func expireAttempt() {
        guard stage == .waiting else { return }
        SignInLog.waitingExpired()
        endAttempt(with: L10n.string("Your browser did not complete the sign-in. Try again."))
        onChange?()
    }

    private func endAttempt(with message: String, fields: [InputField] = []) {
        stopWaiting()
        pending = nil
        inputFailure = InputFailure(message, fields: fields)
        stage = .ready
    }

    private func stopWaiting() {
        redeeming = false
        activity = nil
        devicePrompt = nil
        waitTask?.cancel()
        waitTask = nil
    }

}

extension SignInModel {
    /// The tokens go to the Keychain and nothing else is kept of them.
    private func persist(_ session: AuthSession) throws {
        try store.save(
            StoredCredentials(
                accessToken: session.accessToken,
                refreshToken: session.refreshToken,
                account: session.account
            ),
            for: CredentialKey.forServer(at: baseURL)
        )
    }
}

/// The Keychain item name for a saved server's session: the same stable key
/// the server record uses for its address.
enum CredentialKey {
    static func forServer(at baseURL: URL) -> String {
        ServerAddress(baseURL)?.identityKey ?? baseURL.absoluteString.lowercased()
    }
}
