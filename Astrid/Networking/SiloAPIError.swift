//
//  SiloAPIError.swift
//  Astrid
//

import Foundation

// Plain data raised by the networking layer off the main actor.

/// Why a Silo request failed, in terms of what the app can do about it.
///
/// Raised by the networking layer; the connection feature maps it to what a
/// person is told. Each case names the failure class so an HTTP refusal, a
/// transport failure and a client-side decoding or serialization failure are
/// never confused with one another.
nonisolated enum SiloAPIError: Error, Equatable {
    /// URLSession could not complete the exchange: no route, refused, timed
    /// out, TLS refused. These are the errors an untrusted certificate shows up as.
    case network(URLError)
    /// A non-2xx status from a Silo server, with its Problem Details document.
    case problem(SiloProblem)
    /// A non-2xx response whose body is not a Silo problem document.
    case malformedProblem(statusCode: Int)
    /// A 2xx response whose body does not match the documented schema.
    case undecodableResponse(SiloAPIEntryPoint)
    /// A 2xx response whose body could not be decoded into what the operation
    /// expects. The HTTP status is kept so the original answer is not lost.
    case decodingFailed(statusCode: Int, detail: String)
    /// A request body could not be serialized; nothing was sent to the server.
    case serializationFailed(String)

    /// Whether the exchange was stopped on purpose (`URLError(.cancelled)`)
    /// rather than refused by the server or the network.
    var isCancellation: Bool {
        if case .network(let error) = self { return error.code == .cancelled }
        return false
    }
}
