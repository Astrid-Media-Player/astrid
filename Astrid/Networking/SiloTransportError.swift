//
//  SiloTransportError.swift
//  Astrid
//

import Foundation

/// Recovers URLSession's transport error code from whatever `catch` hands over.
///
/// The code is what the connection feature keys its advice on (no route, no
/// such host, untrusted certificate), so it has to survive the trip. The
/// bridging `NSError` is read first because `as? URLError` can produce a bare
/// `.unknown` for an error that still carries its own domain and code.
nonisolated func siloAPIError(for error: Error) -> SiloAPIError {
    if let apiError = error as? SiloAPIError { return apiError }
    if error is CancellationError { return .network(URLError(.cancelled)) }
    let nsError = error as NSError
    if nsError.domain == NSURLErrorDomain {
        return .network(URLError(URLError.Code(rawValue: nsError.code)))
    }
    if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError,
       underlying.domain == NSURLErrorDomain {
        return .network(URLError(URLError.Code(rawValue: underlying.code)))
    }
    return .network(URLError(.unknown))
}

nonisolated enum SiloTransportFailure {
    /// Whether the error is a transport failure that means the Silo server
    /// could not be reached at all: no route, connection refused, a dropped
    /// connection, a timeout, a DNS failure or a TLS refusal. HTTP refusals
    /// (401, 403, 404, …) are answers from a reachable server and are not
    /// transport failures; neither is a deliberate cancellation.
    ///
    /// This is the classification the connection-availability monitor uses to
    /// treat a failed request as an observed outage.
    static func isUnreachable(_ error: Error) -> Bool {
        switch siloAPIError(for: error) {
        case .network(let urlError):
            switch urlError.code {
            case .cancelled, .appTransportSecurityRequiresSecureConnection:
                return false
            default:
                return true
            }
        case .problem, .malformedProblem:
            return false
        case .undecodableResponse, .decodingFailed, .serializationFailed:
            // The server answered (or the client failed before sending): not
            // a connectivity loss.
            return false
        }
    }
}
