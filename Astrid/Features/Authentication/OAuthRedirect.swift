//
//  OAuthRedirect.swift
//  Astrid
//

import Foundation

/// The app redirect `startNativeOAuthLogin` ends on, and the checks that make
/// it trustworthy.
///
/// The server sends the browser to
/// `org.siloserver.silo:/auth/callback?code&state&server&iss`, or with `error`
/// instead of `code`. Three things must hold before the code is redeemed
/// (`auth-api.md`, "Where a flow ends"):
///
/// - `state` is the one this app sent, so the answer belongs to this attempt.
/// - `iss` is the saved server base's origin, so the answer came back from the
///   server that was started, not a relay that redirected the app elsewhere.
/// - `server` is the saved server's identity.
///
/// A redirect that fails any of them is discarded unredeemed: nothing sign-in
/// related leaves the app.
nonisolated struct OAuthRedirect: Equatable, Sendable {
    /// The scheme the server uses for the app redirect.
    static let scheme = "org.siloserver.silo"
    /// The path the server writes. The redirect has no authority
    /// (`org.siloserver.silo:/auth/callback`, the server's own
    /// `NativeAppRedirectURI`), so its path is not behind a host: `URL` reports
    /// it as `path`, or as `opaque` when the authority part is absent.
    static let callbackPath = "/auth/callback"

    /// Whether a redirect carries the callback path, however `URL` split it.
    static func hasCallbackPath(_ url: URL, components: URLComponents) -> Bool {
        if !components.path.isEmpty { return components.path == callbackPath }
        // A colon with nothing after it makes `URL` read the rest as opaque.
        return url.absoluteString == "\(scheme):\(callbackPath)"
    }

    enum Outcome: Equatable, Sendable {
        /// A code to redeem at the saved server.
        case code(String)
        /// The flow failed at the server; `reason` is its documented reason.
        case failure(reason: String)
        /// The redirect cannot be trusted. The check that refused it is named
        /// so a stall can be diagnosed; nothing about a rejected redirect is
        /// acted on, and none of its values are kept.
        case rejected(OAuthRedirectCheck)
    }

    /// The redirect path the system hands the app, and what it means for a
    /// person who started a sign-in at `savedBaseURL` for `expectedServerID`.
    ///
    /// - Parameters:
    ///   - url: The URL from the app redirect.
    ///   - state: The `app_state` this attempt sent.
    ///   - savedBaseURL: The base URL of the saved server, with any path prefix.
    ///   - serverID: The saved server's deployment identity.
    static func outcome(
        for url: URL,
        state: String,
        savedBaseURL: URL,
        serverID: String?
    ) -> Outcome {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return .rejected(.notTheAppRedirect)
        }
        guard components.scheme?.lowercased() == scheme else {
            return .rejected(.notTheAppRedirect)
        }
        // No host is expected or required: the server's redirect is a
        // private-use scheme with the path directly after the colon.
        guard components.host == nil, components.fragment == nil,
              components.percentEncodedPath == callbackPath,
              let items = components.queryItems,
              Set(items.map(\.name)).count == items.count else {
            return .rejected(.notTheAppRedirect)
        }
        // `state` must match the attempt that is waiting for it.
        guard !state.isEmpty, components.queryItems?.first(named: "state") == state else {
            return .rejected(.state)
        }
        // `iss` is the origin the start arrived on. It must be the saved
        // server's own origin, serialized the same way.
        guard let issuer = components.queryItems?.first(named: "iss"),
              let origin = SavedServerOrigin(iss: issuer), origin == SavedServerOrigin(url: savedBaseURL) else {
            return .rejected(.issuer)
        }
        // `server` must name the deployment that was saved. A relay can send
        // no `server` at all, so a missing value is a mismatch.
        guard let serverID, !serverID.isEmpty, components.queryItems?.first(named: "server") == serverID else {
            return .rejected(.server)
        }

        guard items.contains(where: { $0.name == "code" }) != items.contains(where: { $0.name == "error" }) else {
            return .rejected(.noCodeOrReason)
        }
        if let code = components.queryItems?.first(named: "code"), !code.isEmpty {
            return .code(code)
        }
        // A failure carries a documented reason; anything else is not one.
        guard let reason = components.queryItems?.first(named: "error"), !reason.isEmpty else {
            return .rejected(.noCodeOrReason)
        }
        return .failure(reason: reason)
    }
}

/// Which part of a redirect did not hold when it was refused.
nonisolated enum OAuthRedirectCheck: String, Equatable, Sendable {
    case notTheAppRedirect
    case state
    case issuer
    case server
    case noCodeOrReason
}

/// An origin as the server serializes it for `iss`: `scheme://host[:port]`,
/// lower-case, the scheme's default port left out, no path, no trailing slash.
nonisolated struct SavedServerOrigin: Equatable, Sendable {
    let value: String

    init?(url: URL) {
        guard let scheme = url.scheme?.lowercased(), let host = url.host()?.lowercased() else { return nil }
        let defaultPort: Int? = scheme == "https" ? 443 : (scheme == "http" ? 80 : nil)
        let port = url.port.flatMap { $0 == defaultPort ? nil : $0 }
        value = port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)"
    }

    /// Parses the `iss` value, which always carries a scheme. Compared as a
    /// normalized string rather than through `URL`, which would spell the same
    /// origin several ways.
    init?(iss: String) {
        guard let url = URL(string: iss), let origin = SavedServerOrigin(url: url),
              // Reject anything that is more than an origin.
              url.user == nil, url.password == nil, url.host() != nil, url.path.isEmpty || url.path == "/",
              url.query == nil, url.fragment == nil else { return nil }
        self = origin
    }
}

private extension Array where Element == URLQueryItem {
    nonisolated func first(named name: String) -> String? {
        first { $0.name == name }?.value
    }
}
