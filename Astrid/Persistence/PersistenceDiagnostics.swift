//
//  PersistenceDiagnostics.swift
//  Astrid
//
//  Runtime persistence read/save failure reporting and the shared verified
//  save helper. Failures are logged with their underlying error and recorded
//  as the allowlisted diagnostics issues; a failed context save is rolled back
//  rather than left dirty for a later operation to persist accidentally.
//

import Foundation
import OSLog
import SwiftData

nonisolated enum AstridPersistenceDiagnostics {
    private static let logger = Logger(subsystem: "lewislarsen.Astrid", category: "persistence")

    static func recordReadFailure(
        _ error: Error, operation: String, storeURL: URL? = nil
    ) {
        log(error, kind: "read", operation: operation, storeURL: storeURL)
        AstridDiagnosticIssueLog.shared.record(.persistenceUnavailable)
    }

    static func recordSaveFailure(
        _ error: Error, operation: String, storeURL: URL? = nil
    ) {
        log(error, kind: "save", operation: operation, storeURL: storeURL)
        AstridDiagnosticIssueLog.shared.record(.persistenceSaveFailure)
    }

    static func recordBackupEvent(_ message: String, error: Error? = nil) {
        if let error {
            let nsError = error as NSError
            logger.error(
                "Persistence backup failed: \(message, privacy: .public)"
            )
            logger.error(
                "Persistence backup error: \(String(describing: error), privacy: .public)"
            )
            logger.error(
                "Persistence backup error domain \(nsError.domain, privacy: .public) code \(nsError.code, privacy: .public)"
            )
            AstridDiagnosticIssueLog.shared.record(.persistenceSaveFailure)
        } else {
            logger.notice("Persistence backup: \(message, privacy: .public)")
        }
    }

    private static func log(
        _ error: Error, kind: String, operation: String, storeURL: URL?
    ) {
        let nsError = error as NSError
        logger.error(
            "Persistence \(kind, privacy: .public) failure during \(operation, privacy: .public)"
        )
        logger.error(
            "Persistence failure error: \(String(describing: error), privacy: .public)"
        )
        logger.error(
            "Persistence failure domain \(nsError.domain, privacy: .public) code \(nsError.code, privacy: .public)"
        )
        logger.error(
            "Persistence failure store \(storeURL?.path ?? "unknown", privacy: .public)"
        )
        if !nsError.userInfo.isEmpty {
            logger.error(
                "Persistence failure user info: \(String(describing: nsError.userInfo), privacy: .public)"
            )
        }
    }
}

@MainActor
extension ModelContext {
    /// Saves pending changes and reports/rolls back a failure. Callers that
    /// need to surface an error to the user must check the return value.
    @discardableResult
    func saveReportingFailure(operation: String, storeURL: URL? = nil) -> Bool {
        guard hasChanges else { return true }
        do {
            try save()
            return true
        } catch {
            AstridPersistenceDiagnostics.recordSaveFailure(
                error, operation: operation, storeURL: storeURL)
            rollback()
            return false
        }
    }
}
