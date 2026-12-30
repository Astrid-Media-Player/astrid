import Foundation
import SQLite3
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct PersistenceRecoveryTests {
    private func makeLegacyStore(at storeURL: URL) throws {
        try autoreleasepool {
            let schema = Schema(versionedSchema: AstridSchemaV4.self)
            let configuration = ModelConfiguration(schema: schema, url: storeURL)
            let container = try ModelContainer(for: schema, configurations: [configuration])
            try PersistenceTestSupport.insertFixtures(for: 4, into: ModelContext(container))
        }
    }

    @Test
    func recoveryQuarantinesOriginalAndRestoresValidatedBackup() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "recover.store")
        try makeLegacyStore(at: storeURL)
        let backup = try AstridPersistenceBackup.createBackup(
            of: storeURL, label: "recovery")
        let damagedBytes = Data("damaged store bytes".utf8)
        try damagedBytes.write(to: storeURL)

        let outcome = try AstridPersistenceRecovery.restoreLatestValidBackup(for: storeURL)
        #expect(outcome.restoredBackupURL.lastPathComponent == backup.lastPathComponent)
        let quarantine = try #require(outcome.quarantinedStoreURL)
        let preservedOriginal = quarantine.appending(path: storeURL.lastPathComponent)
        #expect(try Data(contentsOf: preservedOriginal) == damagedBytes)
        #expect(FileManager.default.fileExists(atPath: backup.path))

        let legacySchema = Schema(versionedSchema: AstridSchemaV4.self)
        let restoredContainer = try ModelContainer(
            for: legacySchema,
            configurations: [ModelConfiguration(schema: legacySchema, url: storeURL)])
        try PersistenceTestSupport.verifyFixtures(for: 4, in: ModelContext(restoredContainer))
    }

    @Test
    func recoveryFailurePreservesOriginalStore() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "untouched.store")
        try makeLegacyStore(at: storeURL)
        let legacySchema = Schema(versionedSchema: AstridSchemaV4.self)
        func verifyOriginal() throws {
            let container = try ModelContainer(
                for: legacySchema,
                configurations: [ModelConfiguration(schema: legacySchema, url: storeURL)])
            try PersistenceTestSupport.verifyFixtures(for: 4, in: ModelContext(container))
        }

        #expect(throws: AstridPersistenceRecoveryError.self) {
            try AstridPersistenceRecovery.restoreLatestValidBackup(for: storeURL)
        }
        try verifyOriginal()

        let corruptBackup = directory.appending(path: "bad.store")
        try Data("not sqlite".utf8).write(to: corruptBackup)
        #expect(throws: AstridPersistenceRecoveryError.self) {
            try AstridPersistenceRecovery.restore(
                backup: corruptBackup, to: storeURL)
        }
        try verifyOriginal()
        #expect(!FileManager.default.fileExists(
            atPath: directory.appending(path: "Astrid/Recovery Quarantine").path))
    }

    @Test
    func quarantineFailureLeavesOriginalStoreUntouched() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        let backups = try PersistenceTestSupport.makeTemporaryDirectory()
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: backups)
        }
        let storeDirectory = directory.appending(path: "store", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: storeDirectory, withIntermediateDirectories: true)
        let storeURL = storeDirectory.appending(path: "untouched.store")
        try makeLegacyStore(at: storeURL)
        _ = try AstridPersistenceBackup.createBackup(
            of: storeURL, to: backups, label: "quarantine-test")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o500], ofItemAtPath: storeDirectory.path)

        #expect(throws: AstridPersistenceRecoveryError.self) {
            try AstridPersistenceRecovery.restoreLatestValidBackup(
                for: storeURL, backupDirectory: backups)
        }
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: storeDirectory.path)
        let legacySchema = Schema(versionedSchema: AstridSchemaV4.self)
        let container = try ModelContainer(
            for: legacySchema,
            configurations: [ModelConfiguration(schema: legacySchema, url: storeURL)])
        try PersistenceTestSupport.verifyFixtures(for: 4, in: ModelContext(container))
    }

    @Test
    func downgradeSkipsNewerAndDamagedCopiesAndMigratesTheRecommendedSnapshot() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appending(path: "default.store")
        let source = directory.appending(path: "legacy.store")
        try makeLegacyStore(at: source)
        let valid = try AstridPersistenceBackup.createBackup(of: source, label: "legacy")
        let backups = valid.deletingLastPathComponent()
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: valid.path)
        let damaged = backups.appending(path: "Astrid-damaged.store")
        try Data("incomplete".utf8).write(to: damaged)
        try autoreleasepool {
            let schema = Schema([PersistenceFutureRecord.self], version: Schema.Version(99, 0, 0))
            let container = try ModelContainer(
                for: schema, configurations: [ModelConfiguration(schema: schema, url: store)])
            let context = ModelContext(container)
            context.insert(PersistenceFutureRecord(value: "keep me"))
            try context.save()
        }
        let future = backups.appending(path: "Astrid-future.store")
        // Match the single-file journal mode of an online backup. A copied WAL-mode
        // store without its companions can fail read-only access before the schema probe.
        try FileManager.default.copyItem(at: store, to: future)
        do {
            var database: OpaquePointer?
            defer { sqlite3_close(database) }
            try #require(sqlite3_open(future.path, &database) == SQLITE_OK)
            try #require(sqlite3_exec(database, "PRAGMA journal_mode=DELETE", nil, nil, nil) == SQLITE_OK)
        }
        #expect(throws: AstridPersistenceBackupError.self) { try AstridPersistenceBackup.validateBackup(at: future) }
        let failure = try #require(AstridPersistence.open(storeURL: store).failure)
        #expect(failure.kind == .newerOrUnknownSchema)
        let original = PersistenceTestSupport.storeFiles(for: store)
        let incompatible = try AstridPersistenceRecovery.recommendation(for: failure) { _ in
            throw SwiftDataError.unknownSchema
        }
        #expect(incompatible == .startFresh)
        let plan = try AstridPersistenceRecovery.recommendation(for: failure)
        guard case .restore(let selected, _) = plan else {
            Issue.record("Expected a compatible backup")
            return
        }
        #expect(selected.lastPathComponent == valid.lastPathComponent)
        #expect(PersistenceTestSupport.storeFiles(for: store) == original)
        try AstridPersistenceRecovery.perform(plan, for: store)
        let archived = try FileManager.default.contentsOfDirectory(
            at: AstridPersistenceRecovery.archiveDirectory(for: store), includingPropertiesForKeys: nil)
        let folder = try #require(archived.first)
        #expect(PersistenceTestSupport.storeFiles(for: folder.appending(path: "default.store")) == original)
        let restored = try #require(AstridPersistence.open(storeURL: store).container)
        try PersistenceTestSupport.verifyFixtures(for: 4, in: ModelContext(restored))
        #expect(try Data(contentsOf: damaged) == Data("incomplete".utf8))
        #expect(try AstridPersistenceBackup.validateBackup(at: valid) == AstridSchemaV4.versionIdentifier)
    }

    @Test
    func startingFreshRequiresExplicitActionAndArchivesEveryFile() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appending(path: "default.store")
        let names = ["default.store", "default.store-wal", "default.store-shm", "default.store-journal"]
        for name in names { try Data(name.utf8).write(to: directory.appending(path: name)) }
        let failure = try #require(AstridPersistence.open(storeURL: store).failure)
        let backups = AstridPersistenceBackup.defaultDirectory(for: store)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        try Data("invalid".utf8).write(to: backups.appending(path: "Astrid-broken.store"))
        try Data().write(to: backups.appending(path: "Astrid-empty.store"))
        #expect(try AstridPersistenceRecovery.recommendation(for: failure) == .startFresh)
        #expect(try Data(contentsOf: store) == Data("default.store".utf8))
        let archive = try AstridPersistenceRecovery.startFresh(at: store)
        for name in names {
            #expect(try Data(contentsOf: archive.appending(path: name)) == Data(name.utf8))
        }
        let container = try #require(AstridPersistence.open(storeURL: store).container)
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<SavedServer>()) == 0)
    }

    @Test(arguments: [0, 1, 2, 3, 4])
    func interruptedMovesRollBackBeforeOpening(moved: Int) throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appending(path: "default.store")
        let pending = AstridPersistenceRecovery.pendingDirectory(for: store)
        try FileManager.default.createDirectory(at: pending, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: AstridPersistenceRecovery.archiveDirectory(for: store), withIntermediateDirectories: true)
        try Data().write(to: pending.appending(path: "replacement"))
        let names = ["default.store", "default.store-wal", "default.store-shm", "default.store-journal"]
        for (index, name) in names.enumerated() {
            let folder = index < moved ? pending : directory
            try Data(name.utf8).write(to: folder.appending(path: name))
        }
        #expect(AstridPersistence.open(storeURL: store).container == nil)
        #expect(!FileManager.default.fileExists(atPath: pending.path))
        for name in names {
            #expect(try Data(contentsOf: directory.appending(path: name)) == Data(name.utf8))
        }
    }

    @Test
    func interruptedCommitKeepsReplacementAndArchivesOriginal() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appending(path: "default.store")
        let pending = AstridPersistenceRecovery.pendingDirectory(for: store)
        let archives = AstridPersistenceRecovery.archiveDirectory(for: store)
        try FileManager.default.createDirectory(at: pending, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: archives, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: pending.appending(path: "default.store"))
        try Data().write(to: store)
        #expect(AstridPersistence.open(storeURL: store).container != nil)
        let folders = try FileManager.default.contentsOfDirectory(at: archives, includingPropertiesForKeys: nil)
        let folder = try #require(folders.first)
        #expect(try Data(contentsOf: folder.appending(path: "default.store")) == Data("old".utf8))
    }

    @Test
    func rollbackConflictPreservesBothFilesAndBlocksLaunch() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appending(path: "default.store")
        let pending = AstridPersistenceRecovery.pendingDirectory(for: store)
        try FileManager.default.createDirectory(at: pending, withIntermediateDirectories: true)
        try Data().write(to: pending.appending(path: "replacement"))
        let original = pending.appending(path: "default.store")
        try Data("original".utf8).write(to: original)
        try Data().write(to: store)
        #expect(AstridPersistence.open(storeURL: store).container == nil)
        #expect(try Data(contentsOf: original) == Data("original".utf8))
        #expect(try Data(contentsOf: store).isEmpty)
    }

    @Test
    func anotherLaunchCannotTakeTheRecoveryLease() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appending(path: "default.store")
        let lease = try AstridPersistence.acquireLease(for: store)
        #expect(throws: AstridPersistencePreflightError.storeLocked) {
            try AstridPersistence.acquireLease(for: store)
        }
        try lease.close()
        try AstridPersistence.acquireLease(for: store).close()
    }

    @Test
    func missingMainFileDoesNotDiscardAnOrphanedWAL() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appending(path: "default.store")
        let wal = directory.appending(path: "default.store-wal")
        try Data("pending".utf8).write(to: wal)
        let failure = try #require(AstridPersistence.open(storeURL: store).failure)
        #expect(try AstridPersistenceRecovery.recommendation(for: failure) == .startFresh)
        #expect(!FileManager.default.fileExists(atPath: store.path))
        #expect(try Data(contentsOf: wal) == Data("pending".utf8))
    }

    @Test
    func changedRecommendationCannotSilentlyRestoreAnotherSnapshot() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appending(path: "default.store")
        try makeLegacyStore(at: store)
        let backup = try AstridPersistenceBackup.createBackup(of: store, label: "original")
        try Data("damaged".utf8).write(to: store)
        let failure = try #require(AstridPersistence.open(storeURL: store).failure)
        let plan = try AstridPersistenceRecovery.recommendation(for: failure)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: backup.path)
        #expect(throws: AstridPersistenceRecoveryError.self) {
            try AstridPersistenceRecovery.perform(plan, for: store)
        }
        #expect(try Data(contentsOf: store) == Data("damaged".utf8))
    }
}

extension PersistenceRecoveryTests {
    @Test(arguments: [false, true])
    func inconclusiveBackupChecksAllowRetryAndOlderBackups(migrationFailure: Bool) throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appending(path: "default.store")
        try makeLegacyStore(at: store)
        let newest = try AstridPersistenceBackup.createBackup(of: store, label: "newest")
        let older = newest.deletingLastPathComponent().appending(path: "Astrid-older.store")
        let snapshot = try Data(contentsOf: newest)
        try Data("damaged".utf8).write(to: store)
        let failure = try #require(AstridPersistence.open(storeURL: store).failure)

        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        if !migrationFailure {
            try #require(sqlite3_open(newest.path, &database) == SQLITE_OK)
            try #require(sqlite3_exec(database, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
        }

        func checkBackups() throws -> AstridPersistenceRecovery.Recommendation {
            var first = true
            return try AstridPersistenceRecovery.recommendation(for: failure) { copy in
                if migrationFailure, first {
                    first = false
                    throw CocoaError(.fileWriteOutOfSpace)
                }
                try AstridPersistence.verifyRecoveryCopy(at: copy)
            }
        }

        #expect(throws: AstridPersistenceRecoveryError.self) { try checkBackups() }
        try snapshot.write(to: older)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: older.path)
        guard case .restore(let fallback, _) = try checkBackups() else {
            Issue.record("Expected the older verified backup")
            return
        }
        #expect(fallback.lastPathComponent == older.lastPathComponent)
        if !migrationFailure {
            try #require(sqlite3_exec(database, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
        }
        guard case .restore(let recovered, _) = try AstridPersistenceRecovery.recommendation(for: failure) else {
            Issue.record("Expected the newest backup after retry")
            return
        }
        #expect(recovered.lastPathComponent == newest.lastPathComponent)
        #expect(try Data(contentsOf: store) == Data("damaged".utf8))
        #expect(try Data(contentsOf: newest) == snapshot)
    }
}
