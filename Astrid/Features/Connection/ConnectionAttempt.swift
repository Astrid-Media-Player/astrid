//
//  ConnectionAttempt.swift
//  Astrid
//

import Foundation

/// One address Astrid tried (or would try) when connecting, and what it
/// answered. A fixed set of candidates is shown after a failure so that an
/// address that was never reached cannot look like one that was refused.
struct ConnectionAttempt: Identifiable, Equatable, Sendable {
    let address: URL
    var outcome: Outcome

    init(address: URL, outcome: Outcome = .notTried) {
        self.address = address
        self.outcome = outcome
    }

    var id: URL { address }

    enum Outcome: Equatable, Sendable {
        case notTried
        case connected
        /// The server answered, but not as a Silo v2 server.
        case refused
        case failed(SiloAPIError)
        /// A later address answered; this one was never asked.
        case skipped
    }

    var isNotTried: Bool { outcome == .notTried }

    /// What this address answered, for the attempt list under the form.
    var summary: String {
        switch outcome {
        case .notTried:
            return L10n.string("Not tried")
        case .connected:
            return L10n.string("Connected")
        case .refused:
            return L10n.string("Not a Silo v2 server")
        case .skipped:
            return L10n.string("Skipped, because another address answered")
        case .failed(let failure):
            return Self.describe(failure)
        }
    }

    /// The plain-language reason, kept short to sit in a list.
    static func describe(_ failure: SiloAPIError) -> String {
        switch failure {
        case .network(let error): networkReason(for: error.code)
        case .problem: L10n.string("The server reported an error")
        case .malformedProblem: L10n.string("Not a Silo server")
        case .undecodableResponse: L10n.string("Silo server, but not one Astrid understands")
        case .decodingFailed: L10n.string("Silo server, but not one Astrid understands")
        case .serializationFailed: L10n.string("The request could not be prepared")
        }
    }

    /// Which transport failures read the same to a person.
    private static func networkReason(for code: URLError.Code) -> String {
        let certificates: Set<URLError.Code> = [
            .serverCertificateUntrusted, .serverCertificateHasUnknownRoot,
            .serverCertificateHasBadDate, .serverCertificateNotYetValid,
            .secureConnectionFailed, .clientCertificateRejected
        ]
        if certificates.contains(code) { return L10n.string("Certificate not trusted") }
        switch code {
        case .cannotConnectToHost:
            return L10n.string("Nothing answered")
        case .timedOut:
            return L10n.string("No answer in time")
        case .cannotFindHost, .dnsLookupFailed:
            return L10n.string("Address not found")
        case .appTransportSecurityRequiresSecureConnection:
            return L10n.string("Blocked by macOS (plain HTTP to this address)")
        case .notConnectedToInternet, .networkConnectionLost:
            return L10n.string("Not connected to a network")
        default:
            return L10n.string("Could not be reached")
        }
    }
}
