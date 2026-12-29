//
//  WebSessionController+Wrapped.swift
//  Astrid
//
//  Silo Wrapped on the bridge (`wrapped.*`).
//

import Foundation

extension WebSessionController {
    func handleWrappedCommand(_ command: String, _ payload: [String: WebJSON]?) async throws -> WebJSON? {
        switch command {
        case WebBridgeCommands.wrappedState:
            return try await WebJSON.encode(handleWrappedState(payload))
        case WebBridgeCommands.wrappedDismissPresent:
            try await handleWrappedDismissPresent(payload)
            return nil
        case WebBridgeCommands.wrappedReport:
            return try await WebJSON.encode(handleWrappedReport(payload))
        case WebBridgeCommands.wrappedClaimInvitation:
            return try await handleWrappedClaimInvitation(payload)
        case WebBridgeCommands.wrappedDismissInvitation:
            try await handleWrappedDismissInvitation(payload)
            return nil
        default:
            throw WebBridgeError(.unknownCommand, "unknown command \"\(command)\"")
        }
    }

    private func handleWrappedState(_ payload: [String: WebJSON]?) async throws -> WebWrappedState {
        _ = try Self.validateObject(payload, allowed: [])
        return try await forActingProfile { try await wrapped.state($0) }
    }

    private func handleWrappedDismissPresent(_ payload: [String: WebJSON]?) async throws {
        let fields = try Self.requireObject(payload, allowed: ["year"])
        let year = try Self.intField(fields, "year")
        guard let scope = await scope() else { throw WebBridgeError(.internalError, "no active profile") }
        try wrapped.dismissPresent(year: year, scope)
    }

    private func handleWrappedReport(_ payload: [String: WebJSON]?) async throws -> WebWrappedReport {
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

    private func handleWrappedClaimInvitation(_ payload: [String: WebJSON]?) async throws -> WebJSON {
        _ = try Self.validateObject(payload, allowed: [])
        let prompt = try await forActingProfile { await wrapped.claimInvitation($0) }
        return .object(["prompt": .bool(prompt)])
    }

    private func handleWrappedDismissInvitation(_ payload: [String: WebJSON]?) async throws {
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
