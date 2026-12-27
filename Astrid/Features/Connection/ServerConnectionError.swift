//
//  ServerConnectionError.swift
//  Astrid
//

import Foundation

/// Why a connection attempt did not end with a verified server.
indirect enum ServerConnectionError: Error, Sendable, Equatable {
    case noCandidates
    case malformedAddress
    /// The address answered, but this API major is not v2, which Astrid speaks.
    case unsupportedAPI(major: Int)
    /// The transport failed or the server answered with an error.
    case connectionFailed(url: URL, failure: SiloAPIError)
    case allAttemptsFailed(candidates: [String], primary: ServerConnectionError)
    case cancelled

    /// Whether this failure says the address is not a Silo v2 server, rather
    /// than that this particular attempt failed.
    var speaksForWholeServer: Bool {
        if case .unsupportedAPI = self { return true }
        return false
    }

    /// Distinguish certificate rejection from a listener that does not speak TLS.
    var certificateRejected: Bool {
        guard case .connectionFailed(_, .network(let error)) = self else { return false }
        return [.serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateUntrusted,
                .serverCertificateHasUnknownRoot, .clientCertificateRejected, .clientCertificateRequired].contains(error.code)
    }

    /// Whether the attempt was stopped rather than refused. A cancelled
    /// URLSession request arrives as a `.network(URLError(.cancelled))`.
    var isCancellation: Bool {
        switch self {
        case .cancelled:
            return true
        case .connectionFailed(_, let failure):
            return failure.isCancellation
        case .allAttemptsFailed(_, let primary):
            return primary.isCancellation
        case .noCandidates, .malformedAddress, .unsupportedAPI:
            return false
        }
    }
}

/// Why a verified server still cannot be kept.
enum ServerSaveError: Error, Sendable, Equatable {
    /// A different Silo deployment already holds this address. Kept separate
    /// so two servers never share one local record.
    case addressBelongsToAnotherServer
    /// An edited address did not prove to be the server being edited.
    case notTheEditedServer
}
