//
//  PersistenceBackup.swift
//  Astrid
//
//  Consistent SQLite online backups used before schema migrations, plus a
//  non-overwriting restore helper for explicit recovery. The live store is
//  only read; backups live in a separate folder and never replace it.
//

import Foundation
import SQLite3
import SwiftData

nonisolated struct AstridPersistenceBackupError: LocalizedError, Equatable {
    let message: String
    let invalidBackup: Bool

    init(message: String, invalidBackup: Bool = false) {
        self.message = message
        self.invalidBackup = invalidBackup
    }

    var errorDescription: String? { message }
}

nonisolated enum AstridPersistenceBackup {
    static func defaultDirectory(for storeURL: URL) -> URL {
        storeURL.deletingLastPathComponent()
            .appendingPathComponent("Astrid", isDirectory: true)
            .appendingPathComponent("Persistence Backups", isDirectory: true)
    }

    /// Copies a consistent snapshot of the store into a unique backup file.
    /// SQLite's online backup API includes committed WAL content, so the backup
    /// is self-contained and can be restored without the source companions.
    @discardableResult
    static func createBackup(
        of storeURL: URL,
        to backupDirectory: URL? = nil,
        label: String,
        maximumBackups: Int = 5
    ) throws -> URL {
        guard FileManager.default.fileExists(atPath: storeURL.path) else {
            throw AstridPersistenceBackupError(
                message: "There is no local database to back up.")
        }
        let directory = backupDirectory ?? defaultDirectory(for: storeURL)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            throw AstridPersistenceBackupError(
                message: "Could not create the backup folder: \(error.localizedDescription)")
        }

        let finalURL = directory.appendingPathComponent(
            backupFileName(label: label), isDirectory: false)
        let temporaryURL = directory.appendingPathComponent(".tmp-\(UUID().uuidString).store")
        if FileManager.default.fileExists(atPath: temporaryURL.path) {
            try? FileManager.default.removeItem(at: temporaryURL)
        }
        defer { try? FileManager.default.removeItem(at: temporaryURL) }

        try copyStore(from: storeURL, to: temporaryURL)
        try validateBackup(at: temporaryURL)
        do {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: temporaryURL.path)
            try FileManager.default.moveItem(at: temporaryURL, to: finalURL)
        } catch {
            throw AstridPersistenceBackupError(
                message: "Could not write the backup file: \(error.localizedDescription)")
        }
        pruneBackups(in: directory, maximumBackups: maximumBackups)
        return finalURL
    }

    /// Restores a backup only to a new destination. Existing stores are never
    /// overwritten; a person recovering data moves the original aside first.
    static func restore(_ backupURL: URL, to destinationURL: URL) throws {
        try validateBackup(at: backupURL)
        guard !FileManager.default.fileExists(atPath: destinationURL.path) else {
            throw AstridPersistenceBackupError(
                message: "Restore refuses to overwrite an existing local database.")
        }
        let directory = destinationURL.deletingLastPathComponent()
        let temporaryURL = directory.appendingPathComponent(
            ".\(destinationURL.lastPathComponent).astrid-restore-\(UUID().uuidString).tmp")
        cleanupStaleRestoreFiles(for: destinationURL)
        defer { try? FileManager.default.removeItem(at: temporaryURL) }
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try copyStore(from: backupURL, to: temporaryURL)
            try validateBackup(at: temporaryURL)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: temporaryURL.path)
            guard !FileManager.default.fileExists(atPath: destinationURL.path) else {
                throw AstridPersistenceBackupError(
                    message: "Restore refuses to overwrite an existing local database.")
            }
            try FileManager.default.moveItem(at: temporaryURL, to: destinationURL)
        } catch {
            if let backupError = error as? AstridPersistenceBackupError {
                throw backupError
            }
            throw AstridPersistenceBackupError(
                message: "Could not restore the backup: \(error.localizedDescription)")
        }
    }

    /// Validates that a backup is a readable, internally consistent SQLite
    /// database carrying SwiftData/CoreData store metadata.
    @discardableResult
    static func validateBackup(at backupURL: URL) throws -> Schema.Version {
        let values = try backupURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false else {
            throw AstridPersistenceBackupError(
                message: "Expected a regular backup file.",
                invalidBackup: values.isRegularFile == false || values.isSymbolicLink == true)
        }
        let database = try openSQLite(
            backupURL, flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX,
            description: "backup file for validation")
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 250)
        try requireSQLiteText(
            database, sql: "PRAGMA integrity_check;", expected: "ok",
            failure: "The backup failed SQLite integrity validation.")
        do {
            return try AstridPersistence.readVersion(database)
        } catch let error as AstridPersistencePreflightError {
            switch error {
            case .invalidStore, .unsupportedStoreVersion:
                throw AstridPersistenceBackupError(message: error.localizedDescription, invalidBackup: true)
            default:
                throw AstridPersistenceBackupError(message: error.localizedDescription)
            }
        }
    }

    /// Valid backup files, newest first. Corrupt files are skipped without
    /// touching them.
    static func validBackups(
        for storeURL: URL, backupDirectory: URL? = nil
    ) -> [URL] {
        let directory = backupDirectory ?? defaultDirectory(for: storeURL)
        guard let urls = try? candidates(in: directory) else { return [] }
        return urls.filter { backup in
            do {
                try validateBackup(at: backup)
                return true
            } catch {
                return false
            }
        }
    }

    private static func backupFileName(label: String) -> String {
        let timestamp: String
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        timestamp = formatter.string(from: Date())
        let safeLabel = label.replacingOccurrences(
            of: "[^A-Za-z0-9]+", with: "-", options: .regularExpression)
        return "Astrid-\(safeLabel)-\(timestamp)-\(UUID().uuidString.prefix(8)).store"
    }

    private static func copyStore(from sourceURL: URL, to destinationURL: URL) throws {
        let source = try openSQLite(
            sourceURL, flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX,
            description: "local database for backup")
        defer { sqlite3_close(source) }
        sqlite3_busy_timeout(source, 250)

        let destination = try openSQLite(
            destinationURL,
            flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX,
            description: "backup file")
        var destinationClosed = false
        defer {
            if !destinationClosed { sqlite3_close(destination) }
        }

        guard let backup = sqlite3_backup_init(destination, "main", source, "main") else {
            throw AstridPersistenceBackupError(
                message: "Could not start the database backup: \(String(cString: sqlite3_errmsg(destination)))")
        }
        try runBackup(backup)
        try finalizeBackup(destination)
        destinationClosed = true
        let closeResult = sqlite3_close(destination)
        guard closeResult == SQLITE_OK else {
            throw AstridPersistenceBackupError(
                message: "Could not close the backup database (SQLite \(closeResult)).")
        }
    }

    private static func openSQLite(
        _ url: URL, flags: Int32, description: String
    ) throws -> OpaquePointer {
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &handle, flags, nil)
        guard result == SQLITE_OK, let database = handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) }
                ?? "Could not open the \(description)."
            if let handle { sqlite3_close(handle) }
            throw AstridPersistenceBackupError(message: message)
        }
        return database
    }

    private static func requireSQLiteText(
        _ database: OpaquePointer, sql: String, expected: String, failure: String
    ) throws {
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(database, sql, -1, &statement, nil)
        defer { sqlite3_finalize(statement) }
        let result = prepared == SQLITE_OK ? sqlite3_step(statement) : prepared
        guard result == SQLITE_ROW, let value = sqlite3_column_text(statement, 0) else {
            throw AstridPersistenceBackupError(
                message: "\(failure) \(String(cString: sqlite3_errmsg(database)))",
                invalidBackup: result == SQLITE_CORRUPT || result == SQLITE_NOTADB)
        }
        guard String(cString: value) == expected else {
            throw AstridPersistenceBackupError(message: failure, invalidBackup: true)
        }
    }

    private static func runBackup(_ backup: OpaquePointer) throws {
        var result = sqlite3_backup_step(backup, -1)
        var attempts = 0
        while result == SQLITE_BUSY || result == SQLITE_LOCKED {
            guard attempts < 20 else { break }
            attempts += 1
            Thread.sleep(forTimeInterval: 0.02)
            result = sqlite3_backup_step(backup, -1)
        }
        let finishResult = sqlite3_backup_finish(backup)
        guard result == SQLITE_DONE, finishResult == SQLITE_OK else {
            throw AstridPersistenceBackupError(
                message: "Could not finish the database backup (SQLite \(result), \(finishResult)).")
        }
    }

    /// A restored backup must be a self-contained single file. Switching the
    /// destination off WAL avoids requiring the original companion files.
    private static func finalizeBackup(_ destination: OpaquePointer) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(
            destination, "PRAGMA journal_mode=DELETE;", nil, nil, &errorMessage)
        if let errorMessage {
            let message = String(cString: errorMessage)
            sqlite3_free(errorMessage)
            throw AstridPersistenceBackupError(message: message)
        }
        guard result == SQLITE_OK else {
            throw AstridPersistenceBackupError(
                message: "Could not finalise the backup file (SQLite \(result)).")
        }
    }

    static func pruneBackups(in directory: URL, maximumBackups: Int) {
        guard maximumBackups > 0 else { return }
        let backups: [URL]
        do {
            backups = try candidates(in: directory)
        } catch {
            AstridPersistenceDiagnostics.recordBackupEvent(
                "could not list backups for retention", error: error)
            return
        }
        guard let newest = backups.first else { return }
        do {
            try validateBackup(at: newest)
        } catch {
            AstridPersistenceDiagnostics.recordBackupEvent(
                "newest backup failed validation; preserving all backups", error: error)
            return
        }
        // Repeated migration attempts must not evict the last snapshot a
        // previous release can read. Damaged and unknown files never count.
        var retained: [Schema.Version: Int] = [:]
        for url in backups {
            do {
                let version = try validateBackup(at: url)
                retained[version, default: 0] += 1
                guard retained[version, default: 0] > maximumBackups else { continue }
                try FileManager.default.removeItem(at: url)
            } catch {
                AstridPersistenceDiagnostics.recordBackupEvent(
                    "could not prune old backup", error: error)
            }
        }
    }

    static func candidates(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles])
            .filter { $0.lastPathComponent.hasPrefix("Astrid-") && $0.pathExtension == "store" }
            .sorted { left, right in
                let leftDate = (try? left.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate) ?? .distantPast
                let rightDate = (try? right.resourceValues(forKeys: [.contentModificationDateKey])
                    .contentModificationDate) ?? .distantPast
                return leftDate > rightDate
            }
    }

    private static func cleanupStaleRestoreFiles(for destinationURL: URL) {
        let directory = destinationURL.deletingLastPathComponent()
        let prefix = ".\(destinationURL.lastPathComponent).astrid-restore-"
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [])
        else { return }
        for entry in entries where entry.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: entry)
        }
    }
}
