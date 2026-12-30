import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct PersistenceBackupTests {
    private func makeLegacyStore(at storeURL: URL) throws {
        try autoreleasepool {
            let schema = Schema(versionedSchema: AstridSchemaV4.self)
            let configuration = ModelConfiguration(schema: schema, url: storeURL)
            let container = try ModelContainer(for: schema, configurations: [configuration])
            try PersistenceTestSupport.insertFixtures(for: 4, into: ModelContext(container))
        }
    }

    private func backupFiles(in directory: URL) -> [URL] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil) else { return [] }
        return urls.filter {
            $0.lastPathComponent.hasPrefix("Astrid-") && $0.pathExtension == "store"
        }
    }

    @Test
    func preMigrationBackupIsCreatedAndRestorable() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "legacy.store")
        try makeLegacyStore(at: storeURL)

        let startup = AstridPersistence.open(storeURL: storeURL)
        let container = try #require(
            startup.container, "\(startup.failure?.diagnosticDetails ?? "")")
        try PersistenceTestSupport.verifyFixtures(for: 4, in: ModelContext(container))

        let backupDirectory = AstridPersistenceBackup.defaultDirectory(for: storeURL)
        let backups = backupFiles(in: backupDirectory)
        #expect(backups.count == 1)
        let backupURL = try #require(backups.first)

        let legacySchema = Schema(versionedSchema: AstridSchemaV4.self)
        do {
            let backupContainer = try ModelContainer(
                for: legacySchema,
                configurations: [ModelConfiguration(schema: legacySchema, url: backupURL)])
            try PersistenceTestSupport.verifyFixtures(for: 4, in: ModelContext(backupContainer))
        }

        let restoredURL = directory.appending(path: "restored/restored.store")
        try AstridPersistenceBackup.restore(backupURL, to: restoredURL)
        do {
            let restoredContainer = try ModelContainer(
                for: legacySchema,
                configurations: [ModelConfiguration(schema: legacySchema, url: restoredURL)])
            try PersistenceTestSupport.verifyFixtures(for: 4, in: ModelContext(restoredContainer))
        }
        #expect(throws: AstridPersistenceBackupError.self) {
            try AstridPersistenceBackup.restore(backupURL, to: backupURL)
        }
    }

    @Test
    func onlineBackupCapturesCommittedWALDataAndRestoresWithoutOverwrite() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "online.store")
        let schemaNumber = AstridCurrentSchema.versionIdentifier.major
        let container = try PersistenceTestSupport.seedCurrentStore(
            at: storeURL, schemaNumber: schemaNumber)
        try withExtendedLifetime(container) {
            #expect(
                FileManager.default.fileExists(atPath: storeURL.path + "-wal"))
            let backupURL = try AstridPersistenceBackup.createBackup(
                of: storeURL, label: "online")
            #expect(FileManager.default.fileExists(atPath: backupURL.path))
            let restoredURL = directory.appending(path: "restored/online.store")
            try AstridPersistenceBackup.restore(backupURL, to: restoredURL)
            let startup = AstridPersistence.open(storeURL: restoredURL)
            let restored = try #require(
                startup.container, "\(startup.failure?.diagnosticDetails ?? "")")
            try PersistenceTestSupport.verifyFixtures(
                for: schemaNumber, in: ModelContext(restored))
        }
    }

    @Test
    func backupFailureBlocksMigrationWithoutChangingExistingStore() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "blocked.store")
        try makeLegacyStore(at: storeURL)
        let blocker = directory.appending(path: "Astrid")
        try Data("not a directory".utf8).write(to: blocker)

        let startup = AstridPersistence.open(storeURL: storeURL)
        #expect(startup.container == nil)
        let failure = try #require(startup.failure)
        #expect(failure.kind == .backupFailed)
        #expect(failure.localizedDescription.localizedCaseInsensitiveContains("back up"))
        let after = PersistenceTestSupport.storeFiles(for: storeURL)
        #expect(after["blocked.store"] != nil)
        #expect(FileManager.default.fileExists(atPath: storeURL.path + "-shm"))

        let legacySchema = Schema(versionedSchema: AstridSchemaV4.self)
        do {
            let legacyContainer = try ModelContainer(
                for: legacySchema,
                configurations: [ModelConfiguration(schema: legacySchema, url: storeURL)])
            try PersistenceTestSupport.verifyFixtures(for: 4, in: ModelContext(legacyContainer))
        }

        try FileManager.default.removeItem(at: blocker)
        let retried = AstridPersistence.open(storeURL: storeURL)
        let migrated = try #require(
            retried.container, "\(retried.failure?.diagnosticDetails ?? "")")
        try PersistenceTestSupport.verifyFixtures(for: 4, in: ModelContext(migrated))
        #expect(backupFiles(in: AstridPersistenceBackup.defaultDirectory(for: storeURL)).count == 1)
    }

    @Test
    func restoreRejectsCorruptBackupAndCleansInterruptedRestoreTemporaries() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "online.store")
        let schemaNumber = AstridCurrentSchema.versionIdentifier.major
        do {
            let container = try PersistenceTestSupport.seedCurrentStore(
                at: storeURL, schemaNumber: schemaNumber)
            withExtendedLifetime(container) {}
        }
        let backupURL = try AstridPersistenceBackup.createBackup(
            of: storeURL, label: "validation")
        let corruptURL = directory.appending(path: "corrupt.store")
        let corruptBytes = Data("not a sqlite backup".utf8)
        try corruptBytes.write(to: corruptURL)

        let destination = directory.appending(path: "restored/corrupt-restore.store")
        #expect(throws: AstridPersistenceBackupError.self) {
            try AstridPersistenceBackup.restore(corruptURL, to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(try Data(contentsOf: corruptURL) == corruptBytes)
        #expect(throws: AstridPersistenceBackupError.self) {
            try AstridPersistenceBackup.validateBackup(at: corruptURL)
        }

        let validDestination = directory.appending(path: "restored/valid.store")
        let staleTemporary = validDestination.deletingLastPathComponent()
            .appending(path: ".valid.store.astrid-restore-stale.tmp")
        try FileManager.default.createDirectory(
            at: staleTemporary.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("unfinished".utf8).write(to: staleTemporary)
        try AstridPersistenceBackup.restore(backupURL, to: validDestination)
        #expect(!FileManager.default.fileExists(atPath: staleTemporary.path))
        #expect(FileManager.default.fileExists(atPath: validDestination.path))
        try AstridPersistenceBackup.validateBackup(at: validDestination)
    }

    @Test
    func retentionPruningValidatesBackupsBeforeDeleting() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "retention.store")
        let schemaNumber = AstridCurrentSchema.versionIdentifier.major
        do {
            let container = try PersistenceTestSupport.seedCurrentStore(
                at: storeURL, schemaNumber: schemaNumber)
            withExtendedLifetime(container) {}
        }
        let backupDirectory = directory.appending(path: "backups")
        let first = try AstridPersistenceBackup.createBackup(
            of: storeURL, to: backupDirectory, label: "retention", maximumBackups: 10)
        let second = try AstridPersistenceBackup.createBackup(
            of: storeURL, to: backupDirectory, label: "retention", maximumBackups: 10)
        let third = try AstridPersistenceBackup.createBackup(
            of: storeURL, to: backupDirectory, label: "retention", maximumBackups: 10)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        for (url, offset) in [(first, 0.0), (second, 60.0), (third, 120.0)] {
            try FileManager.default.setAttributes(
                [.modificationDate: baseDate.addingTimeInterval(offset)],
                ofItemAtPath: url.path)
        }

        AstridPersistenceBackup.pruneBackups(
            in: backupDirectory, maximumBackups: 1)
        #expect(backupFiles(in: backupDirectory).map(\.lastPathComponent) == [third.lastPathComponent])

        let corruptNewest = try AstridPersistenceBackup.createBackup(
            of: storeURL, to: backupDirectory, label: "retention", maximumBackups: 10)
        try Data("corrupt".utf8).write(to: corruptNewest)
        try FileManager.default.setAttributes(
            [.modificationDate: baseDate.addingTimeInterval(300)],
            ofItemAtPath: corruptNewest.path)
        AstridPersistenceBackup.pruneBackups(
            in: backupDirectory, maximumBackups: 1)
        #expect(
            Set(backupFiles(in: backupDirectory).map(\.lastPathComponent))
                == [third.lastPathComponent, corruptNewest.lastPathComponent])
        try AstridPersistenceBackup.validateBackup(at: third)
    }

    @Test
    func repeatedMigrationsKeepAnOlderSchemaBackup() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = directory.appending(path: "legacy.store")
        try makeLegacyStore(at: store)
        let legacy = try AstridPersistenceBackup.createBackup(of: store, label: "legacy")
        let current = directory.appending(path: "current.store")
        try PersistenceTestSupport.seedClosedCurrentStore(
            at: current, schemaNumber: AstridCurrentSchema.versionIdentifier.major)
        for _ in 0..<2 {
            try AstridPersistenceBackup.createBackup(of: current, label: "current", maximumBackups: 1)
        }
        #expect(AstridPersistenceBackup.validBackups(for: store).count == 2)
        #expect(try AstridPersistenceBackup.validateBackup(at: legacy) == AstridSchemaV4.versionIdentifier)
    }
}
