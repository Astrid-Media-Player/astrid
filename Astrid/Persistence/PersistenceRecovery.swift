//
//  PersistenceRecovery.swift
//  Astrid
//
//  Explicit, non-destructive recovery for a failed local store: the current
//  store and all SQLite companions are moved into a quarantine folder before a
//  validated backup is restored. Any failure moves the original files back;
//  nothing is deleted.
//

import Darwin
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
    enum Recommendation: Equatable, Sendable {
        case retry
        case restore(URL, Date)
        case startFresh
    }

    static func recommendation(
        for failure: AstridPersistenceFailure,
        verifyCopy: (URL) throws -> Void = AstridPersistence.verifyRecoveryCopy
    ) throws -> Recommendation {
        guard let store = failure.storeURL, failure.kind != .storeLocked, failure.kind != .backupFailed,
              try !exists(pendingDirectory(for: store)), try hasStoreFiles(at: store) else { return .retry }
        try checkAccess(to: store)
        let directory = AstridPersistenceBackup.defaultDirectory(for: store)
        guard try exists(directory) else { return .startFresh }
        var firstFailure: Error?
        for backup in try AstridPersistenceBackup.candidates(in: directory) {
            do {
                let date = try backup.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                guard let date else { throw CocoaError(.fileReadUnknown) }
                // Restore validates the source before copying. Only migrate the disposable copy.
                let scratch = FileManager.default.temporaryDirectory.appending(
                    path: UUID().uuidString, directoryHint: .isDirectory)
                defer { try? FileManager.default.removeItem(at: scratch) }
                let copy = scratch.appending(path: "verification.store")
                try AstridPersistenceBackup.restore(backup, to: copy)
                try verifyCopy(copy)
                return .restore(backup, date)
            } catch let error as AstridPersistenceBackupError where error.invalidBackup {
                continue
            } catch {
                if AstridPersistenceFailure.classify(error) == .newerOrUnknownSchema { continue }
                AstridPersistenceDiagnostics.recordBackupEvent("Backup verification incomplete", error: error)
                if firstFailure == nil { firstFailure = error }
            }
        }
        if let firstFailure {
            throw AstridPersistenceRecoveryError(
                message: "Could not verify a backup. Check folder permissions and free disk space, "
                    + "close other apps using the backup and try again. \(firstFailure.localizedDescription)")
        }
        return .startFresh
    }

    static func perform(_ recommendation: Recommendation, for store: URL) throws {
        switch recommendation {
        case .retry: return
        case .restore(let backup, let date):
            let values = try URL(fileURLWithPath: backup.path).resourceValues(forKeys: [.contentModificationDateKey])
            guard values.contentModificationDate == date else {
                throw AstridPersistenceRecoveryError(message: "The selected backup changed.")
            }
            _ = try restore(backup: backup, to: store)
        case .startFresh:
            _ = try startFresh(at: store)
        }
    }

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
            backup: backup, to: storeURL)
    }

    static func restore(
        backup: URL, to storeURL: URL
    ) throws -> AstridPersistenceRecoveryOutcome {
        do {
            try AstridPersistenceBackup.validateBackup(at: backup)
            let archive = try replaceStore(at: storeURL, with: backup)
            return AstridPersistenceRecoveryOutcome(
                restoredBackupURL: backup, quarantinedStoreURL: archive)
        } catch {
            throw AstridPersistenceRecoveryError(message: error.localizedDescription)
        }
    }

    static func startFresh(at storeURL: URL) throws -> URL {
        try replaceStore(at: storeURL, with: nil)
    }

    // The staged file doubles as a journal. While it exists every move is
    // reversible. Its exclusive rename to the live path commits the entire
    // set. Startup resolves this journal before even probing the live store.
    static func pendingDirectory(for store: URL) -> URL {
        store.deletingLastPathComponent()
            .appending(path: ".pending-\(store.lastPathComponent)", directoryHint: .isDirectory)
    }

    static func archiveDirectory(for store: URL) -> URL {
        store.deletingLastPathComponent().appending(
            path: "Astrid/Recovery Quarantine", directoryHint: .isDirectory)
    }

    private static func files(for store: URL) -> [URL] {
        ["", "-wal", "-shm", "-journal"].map { URL(fileURLWithPath: store.path + $0) }
    }

    static func hasStoreFiles(at store: URL) throws -> Bool {
        try files(for: store).contains { try exists($0) }
    }

    private static func move(_ source: URL, to destination: URL) throws {
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private static func replaceStore(at store: URL, with backup: URL?) throws -> URL {
        let manager = FileManager.default
        let pending = pendingDirectory(for: store)
        let parent = archiveDirectory(for: store)
        let work = parent.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(
            at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            let staged = work.appending(path: "replacement")
            if let backup {
                try AstridPersistenceBackup.restore(backup, to: staged)
            } else {
                // An empty store follows the same creation path as first launch.
                try Data().write(to: staged, options: .withoutOverwriting)
                try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staged.path)
            }
            try checkAccess(to: store)
            try move(work, to: pending)
        } catch {
            // This private preparation directory has never held originals.
            try? manager.removeItem(at: work)
            throw error
        }
        do {
            for file in files(for: store) where try exists(file) {
                try move(file, to: pending.appending(path: file.lastPathComponent))
            }
            try move(pending.appending(path: "replacement"), to: store)
        } catch {
            try finishInterruptedRecovery(for: store)
            throw error
        }
        try move(pending, to: work)
        return work
    }

    private static func checkAccess(to store: URL) throws {
        for file in files(for: store) where try exists(file) {
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw POSIXError(.EINVAL)
            }
        }
        do {
            _ = try AstridPersistence.preflight(storeURL: store)
        } catch AstridPersistencePreflightError.unsupportedStoreVersion,
                AstridPersistencePreflightError.storeProbeFailed,
                AstridPersistencePreflightError.invalidStore {
            // These are precisely the files recovery can set aside.
        }
    }

    private static func exists(_ url: URL) throws -> Bool {
        var info = stat()
        if lstat(url.path, &info) == 0 {
            guard (info.st_mode & S_IFMT) != S_IFLNK else { throw POSIXError(.ELOOP) }
            return true
        }
        guard errno == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return false
    }

    static func finishInterruptedRecovery(for store: URL) throws {
        let pending = pendingDirectory(for: store)
        guard try exists(pending) else { return }
        let staged = pending.appending(path: "replacement")
        if try exists(staged) {
            for file in files(for: store).reversed() {
                let original = pending.appending(path: file.lastPathComponent)
                if try exists(original) { try move(original, to: file) }
            }
        } else if try !exists(store) {
            throw AstridPersistenceRecoveryError(message: "Recovery is incomplete.")
        }
        let archive = archiveDirectory(for: store).appending(path: UUID().uuidString)
        try move(pending, to: archive)
    }
}
