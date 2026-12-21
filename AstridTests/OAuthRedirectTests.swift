//
//  OAuthRedirectTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// The checks that decide whether a redirect may be redeemed. Every rejection
/// here is a case the contract names, so these are the security boundary.
struct OAuthRedirectTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let serverID = "45bff33f"

    /// The server's own `NativeAppRedirectURI`, with query parameters.
    private func redirect(_ query: String, scheme: String = "org.siloserver.silo") -> URL {
        URL(string: "\(scheme):/auth/callback?\(query)")!
    }

    private func outcome(_ url: URL, state: String = "S1", serverID: String? = nil) -> OAuthRedirect.Outcome {
        OAuthRedirect.outcome(for: url, state: state, savedBaseURL: base, serverID: serverID ?? self.serverID)
    }

    @Test
    func onlyAnUnambiguousPrivateCallbackCanComplete() throws {
        let query = "code=abc&state=S1&server=45bff33f&iss=http%3A%2F%2F10.10.0.2%3A8090"
        for suffix in ["&state=S1", "&code=abc", "&error=expired", "#fragment"] {
            guard case .rejected = outcome(redirect(query + suffix)) else {
                Issue.record("Ambiguous redirect was accepted")
                continue
            }
        }
        let hosted = try #require(URL(string: "org.siloserver.silo://example.test/auth/callback?\(query)"))
        #expect(outcome(hosted) == .rejected(.notTheAppRedirect))
        let missing = redirect("code=abc&state=S1&iss=http%3A%2F%2F10.10.0.2%3A8090")
        #expect(OAuthRedirect.outcome(for: missing, state: "S1", savedBaseURL: base, serverID: nil) == .rejected(.server))
    }

    @Test
    func aCodeForThisAttemptThisServerAndThisOriginIsRedeemable() {
        let url = redirect("code=abc&state=S1&server=45bff33f&iss=http%3A%2F%2F10.10.0.2%3A8090")
        #expect(outcome(url) == .code("abc"))
    }

    @Test
    func aFailureCarriesItsReason() {
        let url = redirect("error=not_permitted&state=S1&server=45bff33f&iss=http%3A%2F%2F10.10.0.2%3A8090")
        #expect(outcome(url) == .failure(reason: "not_permitted"))
    }

    /// A redirect from another attempt must never be redeemed.
    @Test
    func anotherAttemptsStateIsDiscarded() {
        let url = redirect("code=abc&state=OTHER&server=45bff33f&iss=http%3A%2F%2F10.10.0.2%3A8090")
        #expect(outcome(url) == .rejected(.state))
    }

    /// The relay-by-redirect rule: a different origin is not this server.
    @Test
    func anotherServersOriginIsDiscarded() {
        let url = redirect("code=abc&state=S1&server=45bff33f&iss=https%3A%2F%2Fevil.example")
        #expect(outcome(url) == .rejected(.issuer))
    }

    /// A missing `iss`, or one that is the right origin plus a path, is not
    /// the origin the server serializes.
    @Test(arguments: [
        "code=abc&state=S1&server=45bff33f",
        "code=abc&state=S1&server=45bff33f&iss=http%3A%2F%2F10.10.0.2%3A8090%2Fevil"
    ])
    func anIssThatIsNotTheSavedOriginIsDiscarded(_ query: String) {
        #expect(outcome(redirect(query)) == .rejected(.issuer))
    }

    @Test
    func anotherServersIdentityIsDiscarded() {
        let url = redirect("code=abc&state=S1&server=another&iss=http%3A%2F%2F10.10.0.2%3A8090")
        #expect(outcome(url) == .rejected(.server))
    }

    /// A callback with neither a code nor an error reason is not an answer.
    @Test
    func neitherACodeNorAReasonIsRejected() {
        let url = redirect("state=S1&server=45bff33f&iss=http%3A%2F%2F10.10.0.2%3A8090")
        #expect(outcome(url) == .rejected(.noCodeOrReason))
    }

    @Test
    func aMissingServerIdentityIsDiscarded() {
        let url = redirect("code=abc&state=S1&iss=http%3A%2F%2F10.10.0.2%3A8090")
        #expect(outcome(url) == .rejected(.server))
    }

    @Test
    func anotherSchemeIsNotTheAppRedirect() {
        let otherScheme = redirect("code=abc&state=S1&server=45bff33f&iss=http%3A%2F%2F10.10.0.2%3A8090",
                                   scheme: "astrid")
        #expect(outcome(otherScheme) == .rejected(.notTheAppRedirect))
    }

    /// Another path on the right scheme is not this app's callback.
    @Test
    func anotherPathIsNotTheAppRedirect() throws {
        let url = try #require(URL(string: "org.siloserver.silo:/auth/other?code=abc&state=S1&server=45bff33f"))
        #expect(outcome(url) == .rejected(.notTheAppRedirect))
    }

    /// The server's redirect is host-less. This is the exact shape in its
    /// source (`NativeAppRedirectURI = "org.siloserver.silo:/auth/callback"`);
    /// a host-qualified form is not what it sends, and requiring one rejected
    /// every real callback.
    @Test
    func theServersHostLessRedirectIsAccepted() throws {
        let url = try #require(URL(
            string: "org.siloserver.silo:/auth/callback?code=abc&state=S1&server=45bff33f&iss=http%3A%2F%2F10.10.0.2%3A8090"
        ))
        #expect(outcome(url) == .code("abc"))
    }

    /// The default port is the same origin, spelled the way the server spells it.
    @Test
    func originIgnoresTheSchemesDefaultPort() throws {
        let url = try #require(URL(string: "https://silo.example/silo"))
        #expect(SavedServerOrigin(url: url)?.value == "https://silo.example")
        let withPort = try #require(URL(string: "https://silo.example:8443/silo"))
        #expect(SavedServerOrigin(url: withPort)?.value == "https://silo.example:8443")
        #expect(SavedServerOrigin(iss: "https://silo.example/")?.value == "https://silo.example")
    }

    /// A saved server without an identity cannot match, so nothing is redeemed.
    @Test
    func withNoSavedIdentityNothingMatches() {
        let url = redirect("code=abc&state=S1&server=45bff33f&iss=http%3A%2F%2F10.10.0.2%3A8090")
        let result = OAuthRedirect.outcome(for: url, state: "S1", savedBaseURL: base, serverID: nil)
        #expect(result == .rejected(.server))
    }
}
