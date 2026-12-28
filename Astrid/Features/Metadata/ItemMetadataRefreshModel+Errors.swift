//
//  ItemMetadataRefreshModel+Errors.swift
//  Astrid
//
//  What a refused refresh, rebuild or reset tells the person.
//

import Foundation

extension ItemMetadataRefreshModel {
    static func isForbidden(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 403 }
        return false
    }

    static func isConflict(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 409 }
        return false
    }

    static func isNotFound(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 404 }
        return false
    }

    static func isInvalid(_ error: SiloAPIError) -> Bool {
        if case .problem(let problem) = error { return problem.status == 422 }
        return false
    }

    /// A `422` for a reset: one season or episode of a series in its own order
    /// cannot be reset alone, and any other means the server predates reset
    /// (`docs/admin-catalog-api.md`).
    static func resetRefusal(_ error: SiloAPIError) -> String {
        if case .problem(let problem) = error, problem.errors.contains(where: { $0.code == "reordered_series" }) {
            return L10n.string("These episodes use their own order, so they can't be reset one at a time. Reset the whole title instead.")
        }
        return L10n.string("This server can't reset metadata. Update Silo to use this.")
    }

    /// A `409` for an item refresh: Silo's problem detail says whether a
    /// refresh is already queued/running or the item has no indexed files.
    static func conflictMessage(_ error: SiloAPIError) -> String {
        if case .problem(let problem) = error {
            let explanation = problem.explanation.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = explanation.lowercased()
            if lower.contains("already") {
                return L10n.string("A metadata refresh of this item is already running.")
            }
            if !explanation.isEmpty { return explanation }
            if !problem.title.isEmpty { return problem.title }
        }
        return L10n.string("A metadata refresh of this item is already running.")
    }

    static func message(for error: Error) -> String {
        if case .problem(let problem) = error as? SiloAPIError {
            if problem.status == 401 {
                return L10n.string("Your session has ended. Sign in again to carry on.")
            }
            let explanation = problem.explanation
            return explanation.isEmpty ? problem.title : explanation
        }
        return LoadFailure.describe(error).message
    }
}
