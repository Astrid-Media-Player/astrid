//
//  ConnectionAttemptTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

struct ConnectionAttemptTests {
    @Test
    func aRefusedHostKeepsTheAddressItBelongsTo() throws {
        let url = try #require(URL(string: "http://10.0.0.2:8090"))
        let attempt = ConnectionAttempt(address: url, outcome: .failed(.network(URLError(.cannotConnectToHost))))

        #expect(attempt.address == url)
        #expect(attempt.summary == "Nothing answered")
    }

    /// macOS 26 refuses plain HTTP to an IP address that App Transport
    /// Security does not exempt. That failure must be named, not folded into
    /// "could not be reached", so a changed ATS configuration is visible.
    @Test
    func aBlockedPlainHTTPRequestIsNamed() {
        let summary = ConnectionAttempt.describe(
            .network(URLError(.appTransportSecurityRequiresSecureConnection))
        )
        #expect(summary.contains("Blocked by macOS"))
    }

    @Test
    func anUntrustedCertificateIsNamedAcrossItsCodes() {
        for code in [URLError.serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .secureConnectionFailed] {
            #expect(ConnectionAttempt.describe(.network(URLError(code))) == "Certificate not trusted")
        }
    }

    @Test
    func anAddressNeverReachedSaysSoRatherThanClaimingAFailure() throws {
        let url = try #require(URL(string: "https://10.0.0.2"))
        #expect(ConnectionAttempt(address: url).summary == "Not tried")
        #expect(ConnectionAttempt(address: url, outcome: .skipped).summary.contains("another address answered"))
        #expect(ConnectionAttempt(address: url).isNotTried)
    }
}
