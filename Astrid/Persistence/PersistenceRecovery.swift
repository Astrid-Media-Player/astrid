//
//  PersistenceRecovery.swift
//  Astrid
//
//  Explicit, non-destructive recovery for a failed local store: the current
//  store and all SQLite companions are moved into a quarantine folder before a
//  validated backup is restored. Any failure moves the original files back;
//  nothing is deleted.
//

import Foundation

nonisolated struct AstridPersistenceRecoveryError: LocalizedError, Equatable {
    let message: String

    var errorDescription: String? { message }
}

nonisolated struct AstridPersistenceRecoveryOutcome: Equatable, Sendable {
    let restoredBackupURL: URL
    let quarantinedStoreURL: URL?
}

nonisolated enum AstridPersistenceRecovery {
    static func latestValidBackup(
        for storeURL: URL, backupDirectory: URL? = nil
    ) -> URL? {
        AstridPersistenceBackup.validBackups(
            for: storeURL, backupDirectory: backupDirectory).first
    }

    /// Restores the newest valid backup after quarantining the current store.
    /// Existing data is preserved in the quarantine directory or moved back on
    /// failure; the backup file itself is never modified.
    @discardableResult
    static func restoreLatestValidBackup(
        for storeURL: URL, backupDirectory: URL? = nil
    ) throws -> AstridPersistenceRecoveryOutcome {
        guard let backup = latestValidBackup(
            for: storeURL, backupDirectory: backupDirectory) else {
            throw AstridPersistenceRecoveryError(
                message: "No valid backup is available to restore. "
                    + "The existing local database was not changed.")
        }
        return try restore(
            backup: backup, to: storeURL, backupDirectory: backupDirectory)
    }

    static func restore(
        backup: URL, to storeURL: URL, backupDirectory: URL? = nil
    ) throws -> AstridPersistenceRecoveryOutcome {
        do {
            try AstridPersistenceBackup.validateBackup(at: backup)
        } catch {
            throw AstridPersistenceRecoveryError(
                message: "The selected backup failed validation: \(error.localizedDescription) "
                    + "The existing local database was not changed.")
        }
        let quarantine: URL?
        do {
            quarantine = try quarantineStore(at: storeURL)
        } catch let error as AstridPersistenceRecoveryError {
            throw error
        } catch {
            throw AstridPersistenceRecoveryError(
                message: "Could not move the existing database aside safely: \(error.localizedDescription)")
        }
        do {
            try AstridPersistenceBackup.restore(backup, to: storeURL)
        } catch {
            do {
                try restoreQuarantine(quarantine, to: storeURL)
            } catch {
                let location = quarantine?.path ?? storeURL.deletingLastPathComponent().path
                throw AstridPersistenceRecoveryError(
                    message: "Could not restore the backup, and the original database could not be moved back. "
                        + "Original files remain preserved at \(location).")
            }
            throw AstridPersistenceRecoveryError(
                message: "Could not restore the backup: \(error.localizedDescription) The existing local database was kept unchanged.")
        }
        return AstridPersistenceRecoveryOutcome(
            restoredBackupURL: backup, quarantinedStoreURL: quarantine)
    }

    private static func quarantineStore(at storeURL: URL) throws -> URL? {
        let manager = FileManager.default
        let companions = [
            storeURL,
            URL(fileURLWithPath: storeURL.path + "-wal"),
            URL(fileURLWithPath: storeURL.path + "-shm"),
            URL(fileURLWithPath: storeURL.path + "-journal")
        ]
        let existing = companions.filter { manager.fileExists(atPath: $0.path) }
        guard !existing.isEmpty else { return nil }
        let quarantine = storeURL.deletingLastPathComponent()
            .appendingPathComponent("Astrid", isDirectory: true)
            .appendingPathComponent("Recovery Quarantine", isDirectory: true)
            .appendingPathComponent(
                "\(timestamp())-\(UUID().uuidString.prefix(8))", isDirectory: true)
        do {
            try manager.createDirectory(
                at: quarantine, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw AstridPersistenceRecoveryError(
                message: "Could not create a recovery quarantine folder: \(error.localizedDescription)")
        }
        var moved: [(original: URL, destination: URL)] = []
        for original in existing {
            let destination = quarantine.appendingPathComponent(original.lastPathComponent)
            do {
                try manager.moveItem(at: original, to: destination)
                moved.append((original, destination))
            } catch {
                for item in moved.reversed() {
                    try? manager.moveItem(at: item.destination, to: item.original)
                }
                try? manager.removeItem(at: quarantine)
                throw AstridPersistenceRecoveryError(
                    message: "Could not move the existing database aside safely: \(error.localizedDescription)")
            }
        }
        return quarantine
    }

    private static func restoreQuarantine(_ quarantine: URL?, to storeURL: URL) throws {
        guard let quarantine, FileManager.default.fileExists(atPath: quarantine.path) else {
            return
        }
        let manager = FileManager.default
        let entries = try manager.contentsOfDirectory(
            at: quarantine, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        var restored: [(original: URL, destination: URL)] = []
        for entry in entries {
            let destination = storeURL.deletingLastPathComponent()
                .appendingPathComponent(entry.lastPathComponent)
            do {
                if manager.fileExists(atPath: destination.path) {
                    try manager.removeItem(at: destination)
                }
                try manager.moveItem(at: entry, to: destination)
                restored.append((entry, destination))
            } catch {
                for item in restored.reversed() {
                    try? manager.moveItem(at: item.destination, to: item.original)
                }
                throw error
            }
        }
        try? manager.removeItem(at: quarantine)
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}
