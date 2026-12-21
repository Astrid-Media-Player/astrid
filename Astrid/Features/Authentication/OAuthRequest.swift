//
//  OAuthRequest.swift
//  Astrid
//

import CryptoKit
import Foundation

/// The one-time values one native sign-in attempt carries.
///
/// RFC 7636 PKCE binds the authorization request to the code redemption: the
/// challenge goes to the server, the verifier stays here until the code comes
/// back, so a stolen code is useless without it. `app_state` is returned
/// unchanged and proves the redirect answers this attempt.
nonisolated struct OAuthRequest: Sendable {
    /// 43–128 unreserved characters, as RFC 7636 requires.
    let codeVerifier: String
    /// `S256` challenge: base64url of the SHA-256 of `codeVerifier`.
    let codeChallenge: String
    /// The value the server echoes back as `state`.
    let state: String

    init() {
        let verifier = Self.randomURLSafeString()
        codeVerifier = verifier
        codeChallenge = Self.challenge(for: verifier)
        state = Self.randomURLSafeString()
    }

    /// The URL to open in the system browser: the saved server base with the
    /// provider's `native_start_path` appended, keeping any reverse-proxy path
    /// prefix, and the PKCE and state parameters added.
    ///
    /// The app never opens a provider's own origin: the server owns that
    /// redirect chain, and opens browser, server and app handoff on one host.
    func authorizationURL(provider: SignInProvider, baseURL: URL) -> URL? {
        guard provider.supportsNativeSignIn, let nativeStartPath = provider.nativeStartPath,
              var components = URLComponents(url: SiloRequestURL.make(path: nativeStartPath, baseURL: baseURL),
                                             resolvingAgainstBaseURL: false) else { return nil }
        components.queryItems = [
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "app_state", value: state)
        ]
        return components.url
    }

    /// The S256 challenge: base64url of the SHA-256 of the verifier (RFC 7636
    /// §4.2). Exposed so the rule can be checked against the RFC's vector.
    static func challenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncodedString()
    }

    /// 32 random bytes, base64url without padding: 43 unreserved characters.
    private static func randomURLSafeString() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "The system random generator failed")
        return Data(bytes).base64URLEncodedString()
    }
}

extension Data {
    /// base64url without padding, the spelling RFC 7636 and JWT use.
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
