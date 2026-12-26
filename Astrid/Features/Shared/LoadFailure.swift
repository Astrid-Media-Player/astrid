//
//  LoadFailure.swift
//  Astrid
//

import Foundation

/// What a screen says when its data did not arrive, and what it offers to do.
///
/// One place decides this so every page fails the same way. The wording follows
/// what a person can act on: a server that is off, a session that ended, a
/// profile that vanished, or something the server refused — never one generic
/// "something went wrong" that hides which of those it was.
nonisolated struct LoadFailure: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// No answer at all: the server is off, unreachable, or the network is down.
        case unreachable
        /// The session ended, so the screen cannot act as anyone.
        case signedOut
        /// This profile cannot open the page: locked, gone, or no access.
        case noAccess
        /// The server answered with an error of its own.
        case refused(title: String)
        /// The answer could not be read.
        case unreadable
    }

    let kind: Kind

    /// A short headline: what happened.
    var title: String {
        switch kind {
        case .unreachable: L10n.string("Unable to connect to the server")
        case .signedOut: L10n.string("Your session has ended")
        case .noAccess: L10n.string("This profile can't open this page")
        case .refused: L10n.string("The server couldn't load this")
        case .unreadable: L10n.string("The server's answer could not be read")
        }
    }

    /// One line under it: what to do about it.
    var message: String {
        switch kind {
        case .unreachable:
            L10n.string("Check that the server is running and that this Mac can reach it.")
        case .signedOut:
            L10n.string("Sign in again to carry on.")
        case .noAccess:
            L10n.string("Choose another profile, or ask the server's administrator.")
        case .refused(let title):
            title.isEmpty ? L10n.string("Try again in a moment.") : title
        case .unreadable:
            L10n.string("Astrid could not read the server's answer. Update Astrid or the server.")
        }
    }

    /// Whether trying the same thing again could work. A refused answer or a
    /// malformed one will fail the same way, so no button is offered that would
    /// only fail again.
    var canRetry: Bool {
        switch kind {
        case .unreachable, .refused: true
        case .signedOut, .noAccess, .unreadable: false
        }
    }

    /// Whether the server refused the viewer, rather than failing to answer.
    /// Content already on screen must not outlive the access behind it.
    var revokesAccess: Bool { kind == .noAccess || kind == .signedOut }

    /// The symbol the page shows: a cable for a server that cannot be reached,
    /// a lock for a profile that cannot open something.
    var systemImage: String {
        switch kind {
        case .unreachable: "wifi.exclamationmark"
        case .signedOut: "person.crop.circle.badge.exclamationmark"
        case .noAccess: "lock"
        case .refused: "exclamationmark.triangle"
        case .unreadable: "questionmark.circle"
        }
    }

    /// The failure an error describes, in these terms.
    static func describe(_ error: Error) -> LoadFailure {
        switch error {
        case let apiError as SiloAPIError:
            return from(apiError)
        case is CancellationError:
            // The view went away: nothing to say.
            return LoadFailure(kind: .unreadable)
        default:
            return LoadFailure(kind: .unreachable)
        }
    }

    /// A transport failure, told apart by what a person could do about it.
    private static func from(_ error: SiloAPIError) -> LoadFailure {
        switch error {
        case .network(let urlError):
            return from(urlError.code)
        case .problem(let problem):
            switch problem.status {
            case 401:
                return LoadFailure(kind: .signedOut)
            case 403, 404:
                // A 404 on a profile-scoped read is the contract's "this
                // profile may not see it", not a missing page.
                return LoadFailure(kind: .noAccess)
            default:
                return LoadFailure(kind: .refused(title: problem.title))
            }
        case .malformedProblem, .undecodableResponse, .decodingFailed:
            return LoadFailure(kind: .unreadable)
        case .serializationFailed:
            return LoadFailure(kind: .refused(title: L10n.string("Astrid could not prepare the request.")))
        }
    }

    private static func from(_ code: URLError.Code) -> LoadFailure {
        switch code {
        case .cancelled:
            // Not a failure: the screen that replaced this one starts its own.
            return LoadFailure(kind: .unreadable)
        case .notConnectedToInternet, .networkConnectionLost:
            return LoadFailure(kind: .unreachable)
        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .secureConnectionFailed:
            let title = L10n.string(
                "The server's certificate is not trusted. Connect over HTTP, or trust its certificate."
            )
            return LoadFailure(kind: .refused(title: title))
        case .appTransportSecurityRequiresSecureConnection:
            return LoadFailure(kind: .refused(title: L10n.string("macOS blocked an unencrypted request to this address.")))
        default:
            return LoadFailure(kind: .unreachable)
        }
    }
}
