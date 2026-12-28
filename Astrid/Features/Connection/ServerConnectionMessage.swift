//
//  ServerConnectionMessage.swift
//  Astrid
//

import Foundation

/// What the connection screen tells a person about a failed attempt: what
/// happened and what to do about it, without blaming the server when the
/// network is at fault.
enum ServerConnectionMessage {
    nonisolated static func describe(_ error: ServerConnectionError) -> String {
        switch error {
        case .noCandidates, .malformedAddress:
            return validationMessage(for: ServerAddressFormatter.ValidationError.invalidAddress)
        case .unsupportedAPI(let major):
            return major < 2
                ? L10n.string("This server runs an older Silo than Astrid needs. Update Silo on the server, then try again.")
                : L10n.string("This server runs a newer Silo than this version of Astrid supports. Update Astrid, then try again.")
        case .cancelled:
            return L10n.string("The connection was cancelled.")
        case .allAttemptsFailed(_, let primary):
            return describe(primary)
        case .connectionFailed(let url, let failure):
            return message(for: failure, at: url)
        }
    }

    /// The failure with the fields it asks the person to correct. A server that
    /// is off or a network that is down is nobody's typing mistake.
    nonisolated static func failure(for error: ServerConnectionError) -> InputFailure {
        InputFailure(describe(error), fields: blamesAddress(error) ? [.address] : [])
    }

    nonisolated static func validationFailure(for error: Error) -> InputFailure {
        let isPort = error as? ServerAddressFormatter.ValidationError == .invalidPort
        return InputFailure(validationMessage(for: error), fields: [isPort ? .port : .address])
    }

    private nonisolated static func blamesAddress(_ error: ServerConnectionError) -> Bool {
        switch error {
        case .noCandidates, .malformedAddress: return true
        case .unsupportedAPI, .cancelled: return false
        case .allAttemptsFailed(_, let primary): return blamesAddress(primary)
        case .connectionFailed(_, let failure):
            switch failure {
            case .network(let error): return [.cannotFindHost, .dnsLookupFailed].contains(error.code)
            case .malformedProblem, .undecodableResponse, .decodingFailed: return true
            case .problem(let problem):
                return ["not_found", "validation_failed", "malformed_request"].contains(problem.code)
            case .serializationFailed: return false
            }
        }
    }

    nonisolated static func validationMessage(for error: Error) -> String {
        switch error as? ServerAddressFormatter.ValidationError {
        case .invalidPort:
            return L10n.string("The port must be a number from 1 to 65535.")
        case .invalidAddress:
            return L10n.string("Astrid doesn't recognise that address. Enter one like 192.168.1.20 or silo.example.com.")
        default:
            return L10n.string("Enter the IP address or domain of your Silo server.")
        }
    }

    private nonisolated static func message(for failure: SiloAPIError, at url: URL) -> String {
        switch failure {
        case .network(let urlError):
            return networkMessage(for: urlError)
        case .malformedProblem:
            return L10n.string(
                "Something answered at {host}, but it did not answer as a Silo server.",
                arguments: ["host": url.host() ?? L10n.string("this address")]
            )
        case .undecodableResponse, .decodingFailed:
            return L10n.string("This address answered, but not like a Silo server. Check the address and try again.")
        case .serializationFailed:
            return L10n.string("Astrid could not prepare that request.")
        case .problem(let problem):
            return problemMessage(for: problem)
        }
    }

    private nonisolated static func problemMessage(for problem: SiloProblem) -> String {
        switch problem.code {
        case "not_found", "validation_failed", "malformed_request":
            return L10n.string("No Silo server answered at this address. If yours is in a folder, include it, such as example.com/silo.")
        case "rate_limited":
            return L10n.string("The server is busy. Wait a moment, then try again.")
        case "dependency_unavailable", "internal_error":
            return L10n.string("The server could not answer right now. Try again shortly.")
        default:
            return L10n.string("The server refused the connection: {title}.", arguments: ["title": problem.title])
        }
    }

    /// A certificate the system does not trust looks like a transport failure,
    /// so it is named before the generic cases.
    private nonisolated static func networkMessage(for error: URLError) -> String {
        switch error.code {
        case .timedOut:
            return L10n.string("The server did not answer in time. Check the address and that the server is running.")
        case .cannotFindHost, .dnsLookupFailed:
            return L10n.string("That address could not be found. Check the spelling, or the IP address.")
        case .cannotConnectToHost:
            return L10n.string("Nothing answered at that address and port. Check the server is running and reachable.")
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected:
            let advice = L10n.string("Check the certificate, or connect over HTTP under Advanced Options.")
            return L10n.string("The server's HTTPS certificate could not be trusted. {advice}", arguments: ["advice": advice])
        case .notConnectedToInternet, .networkConnectionLost, .internationalRoamingOff:
            return L10n.string("This Mac is not connected to a network.")
        default:
            // Includes macOS refusing the request (App Transport Security) and
            // a sandbox or firewall blocking this app's outgoing traffic.
            return L10n.string("Could not reach that address. Check the IP address or domain, and the port.")
        }
    }
}
