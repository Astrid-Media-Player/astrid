//
//  OAuthRequestTests.swift
//  AstridTests
//

import CryptoKit
import Foundation
import Testing

@testable import Astrid

/// PKCE and the authorization URL. The challenge rule is RFC 7636's, so it is
/// checked against that specification's own example vector rather than
/// against an implementation detail.
struct OAuthRequestTests {
    /// RFC 7636 Appendix B.
    @Test
    func theChallengeIsTheRFCsS256OfTheVerifier() {
        #expect(
            OAuthRequest.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
                == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        )
    }

    @Test
    func anAttemptCarriesAUsableChallengeStateAndVerifier() {
        let request = OAuthRequest()

        // RFC 7636: 43 to 128 unreserved characters.
        #expect(request.codeVerifier.count == 43)
        #expect(request.codeVerifier.allSatisfy { $0.isLetter || $0.isNumber || "-._~".contains($0) })
        #expect(request.codeChallenge.count == 43)
        #expect(!request.codeChallenge.contains("="))
        #expect(request.state.count == 43)
        #expect(request.codeVerifier != request.state)
    }

    @Test
    func twoAttemptsNeverShareTheirOneTimeValues() {
        let first = OAuthRequest()
        let second = OAuthRequest()
        #expect(first.state != second.state)
        #expect(first.codeVerifier != second.codeVerifier)
    }

    /// The start goes to the saved server's own origin, with the server's
    /// `native_start_path` appended below its reverse-proxy prefix.
    @Test
    func theStartStaysOnTheSavedServerAndKeepsItsPathPrefix() throws {
        let provider = SignInProvider(
            id: "plugin-3", displayName: "Example SSO", mode: .oauth,
            iconURL: nil, nativeStartPath: "/api/v2/auth/oauth/3/native/start", isDefault: false
        )
        let base = try #require(URL(string: "https://example.com/silo"))
        let url = try #require(OAuthRequest().authorizationURL(provider: provider, baseURL: base))
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))

        #expect(components.scheme == "https")
        #expect(components.host == "example.com")
        #expect(components.path == "/silo/api/v2/auth/oauth/3/native/start")
        let items = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        )
        #expect(items["code_challenge_method"] == "S256")
        #expect(!items["code_challenge", default: ""].isEmpty)
        #expect(!items["app_state", default: ""].isEmpty)
        #expect(items["prompt"] == nil)
    }

    @Test
    func aProviderWithoutANativeStartHasNoAuthorizationURL() throws {
        let provider = SignInProvider(
            id: "local", displayName: "Silo account", mode: .credentials,
            iconURL: nil, nativeStartPath: nil, isDefault: true
        )
        let base = try #require(URL(string: "https://silo.example"))
        #expect(OAuthRequest().authorizationURL(provider: provider, baseURL: base) == nil)
    }
}
