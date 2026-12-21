//
//  ServerConnector.swift
//  Astrid
//

import Foundation
import os

/// Verifies candidate addresses against a Silo server and keeps the address
/// that answered correctly.
///
/// Only documented public v2 operations are used (`getSystemInfo`,
/// `getSetupStatus`, `getServerIdentity`). No credential is sent: this runs
/// before anyone signs in.
struct ServerConnector: Sendable {
    private let probe: any SiloProbing

    init(probe: any SiloProbing) {
        self.probe = probe
    }

    /// The connector a view model starts with: the live Silo client.
    init() {
        self.probe = SiloAPIClient()
    }

    /// Tries every candidate in order and returns the first Silo server that
    /// answers. Failing candidates are collected so the screen can say what
    /// went wrong rather than only that nothing answered.
    func connect(candidates: [URL]) async throws -> VerifiedServer {
        let outcome = await attempt(candidates: candidates)
        if let verified = outcome.verified { return verified }
        if outcome.stopped { throw ServerConnectionError.cancelled }
        throw outcome.refusal ?? .noCandidates
    }

    /// Tries every candidate in order and keeps the full record: the server
    /// that answered, or every address that did not and why.
    func attempt(candidates: [URL]) async -> ConnectionOutcome {
        var failures: [FailedAttempt] = []
        SiloAPIClient.logger.debug("Trying server candidates")
        for url in candidates {
            if Task.isCancelled { return .stopped }
            do {
                let verified = try await verify(address: url)
                SiloAPIClient.logger.debug("Connected to server")
                return ConnectionOutcome(verified: verified, failures: failures)
            } catch let error as ServerConnectionError {
                // Stopping means stopping, not moving on to the next address.
                if error.isCancellation || Task.isCancelled { return .stopped }
                failures.append(FailedAttempt(address: url, error: error))
                if error.certificateRejected, !ServerAddressFormatter.isLocalAddress(url) { break }
            } catch is CancellationError {
                return .stopped
            } catch {
                // Verification only raises ServerConnectionError; anything else
                // came from stopping the task.
                return .stopped
            }
        }
        guard let first = failures.first else {
            return ConnectionOutcome(verified: nil, failures: [], refusal: .noCandidates)
        }
        // One candidate reaching a Silo server but the wrong API explains the
        // whole attempt; otherwise the first failure stands.
        let primary = failures.first(where: { $0.error.speaksForWholeServer })?.error ?? first.error
        return ConnectionOutcome(
            verified: nil,
            failures: failures,
            refusal: .allAttemptsFailed(candidates: candidates.map(\.absoluteString), primary: primary)
        )
    }

    /// Verifies one address against the documented contract.
    func verify(address url: URL) async throws -> VerifiedServer {
        guard let address = ServerAddress(url) else { throw ServerConnectionError.malformedAddress }
        let support = try await probeResult(url: url) { try await probe.checkAPICompatibility(baseURL: url) }
        switch support {
        case .supported:
            break
        case .unsupportedAPI(let major):
            throw ServerConnectionError.unsupportedAPI(major: major)
        }
        let needsSetup = try await probeResult(url: url) { try await probe.fetchSetupStatus(baseURL: url) }
        return VerifiedServer(address: address, needsSetup: needsSetup, serverID: await serverID(for: url))
    }

    /// The deployment identity, when the server offers it.
    ///
    /// Identity only groups addresses locally and authorizes nothing, so a
    /// server that does not answer `getServerIdentity` — an older build, a
    /// proxy filtering the path, a malformed document — is still usable. It is
    /// read after the info and setup operations so a wrong address never pays
    /// for it. Stopping the attempt is not swallowed.
    private func serverID(for url: URL) async -> String? {
        do {
            return try await probe.fetchServerIdentity(baseURL: url)
        } catch is CancellationError {
            return nil
        } catch {
            SiloAPIClient.logger.debug(
                "Deployment identity unavailable")
            return nil
        }
    }

    /// Runs one documented read, translating failures into what the screen can
    /// do about them. A temporary server failure is reported as temporary; it
    /// does not mean the address is wrong.
    private func probeResult<Value: Sendable>(
        url: URL,
        _ operation: () async throws -> Value
    ) async throws -> Value {
        do {
            return try await operation()
        } catch let error as SiloAPIError {
            throw ServerConnectionError.connectionFailed(url: url, failure: error)
        }
    }
}

/// One candidate address that did not answer as a Silo v2 server.
struct FailedAttempt: Sendable, Equatable {
    let address: URL
    let error: ServerConnectionError
}

/// What a whole attempt came to: the server that answered, with every address
/// tried before it, or the refusal with every address that failed.
struct ConnectionOutcome: Sendable {
    var verified: VerifiedServer?
    var failures: [FailedAttempt] = []
    var refusal: ServerConnectionError?

    /// The person stopped the attempt; nothing should be reported.
    var stopped = false

    static var stopped: ConnectionOutcome {
        var outcome = ConnectionOutcome()
        outcome.stopped = true
        return outcome
    }
}
