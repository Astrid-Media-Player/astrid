//
//  WebSessionController+Wrapped.swift
//  Astrid
//
//  Silo Wrapped on the bridge (`wrapped.*`).
//

import Foundation

extension WebSessionController {
    func handleWrappedState(_ payload: [String: WebJSON]?) async throws -> WebWrappedState {
        _ = try Self.validateObject(payload, allowed: [])
        return try await forActingProfile { try await wrapped.state($0) }
    }

    func handleWrappedReport(_ payload: [String: WebJSON]?) async throws -> WebWrappedReport {
        let fields = try Self.requireObject(payload, allowed: ["year"])
        let year = try Self.intField(fields, "year")
        do {
            return try await forActingProfile { try await wrapped.report(year: year, $0) }
        } catch let error as SiloAPIError {
            // The page shows this message, so it says what the viewer can do.
            noteUnreachableFailure(error)
            throw WebBridgeError(.internalError, LoadFailure.describe(error).message)
        }
    }

    func handleWrappedClaimInvitation(_ payload: [String: WebJSON]?) async throws -> WebJSON {
        _ = try Self.validateObject(payload, allowed: [])
        let prompt = try await forActingProfile { await wrapped.claimInvitation($0) }
        return .object(["prompt": .bool(prompt)])
    }

    func handleWrappedDismissInvitation(_ payload: [String: WebJSON]?) async throws {
        _ = try Self.validateObject(payload, allowed: [])
        guard let scope = await scope() else { return }
        await wrapped.dismissInvitation(scope)
    }

    /// Drops an answer that arrives after the profile or server changed.
    private func forActingProfile<Value>(
        _ read: (ProfileScope) async throws -> Value
    ) async throws -> Value {
        guard let scope = await scope() else { throw WebBridgeError(.internalError, "no active profile") }
        let value = try await read(scope)
        guard let current = await self.scope(), current.addressesSameProfile(as: scope) else {
            throw WebBridgeError(.internalError, "the profile changed")
        }
        return value
    }
}
