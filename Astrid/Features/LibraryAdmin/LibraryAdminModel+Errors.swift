//
//  LibraryAdminModel+Errors.swift
//  Astrid
//
//  Silo error classification and message mapping for `LibraryAdminModel`.
//

import Foundation

@MainActor
extension LibraryAdminModel {
// MARK: - Error mapping

static func isForbidden(_ error: SiloAPIError) -> Bool {
    if case .problem(let problem) = error { return problem.status == 403 }
    return false
}

/// A `401`: the session or credential is no longer valid, so reopening the
/// realtime channel would only fail again.
static func isCredentialError(_ error: SiloAPIError) -> Bool {
    if case .problem(let problem) = error { return problem.status == 401 }
    return false
}

/// `404`/`501`: this server does not serve the events realtime service.
static func isUnsupportedCapability(_ error: SiloAPIError) -> Bool {
    if case .problem(let problem) = error { return problem.status == 404 || problem.status == 501 }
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

static func isMissingCapability(_ error: SiloAPIError) -> Bool {
    guard case .problem(let problem) = error else { return false }
    return problem.status == 404 || problem.status == 501
}

static func problemMessage(_ error: SiloAPIError, fallback: String) -> String {
    if case .problem(let problem) = error {
        let explanation = problem.explanation
        if !explanation.isEmpty { return explanation }
        if !problem.title.isEmpty { return problem.title }
    }
    return fallback
}

static func message(for error: Error) -> String {
    if case .problem(let problem) = error as? SiloAPIError {
        if problem.status == 401 {
            return L10n.string("Your session has ended. Sign in again to carry on.")
        }
        let explanation = problem.explanation
        return explanation.isEmpty ? problem.title : explanation
    }
    let failure = LoadFailure.describe(error)
    return failure.message
}
}
