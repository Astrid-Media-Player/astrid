import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct PersistenceBackupTests {
    private func makeLegacyStore(at storeURL: URL) throws {
        let schema = Schema(versionedSchema: AstridSchemaV4.self)
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        try PersistenceTestSupport.insertFixtures(for: 4, into: ModelContext(container))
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
        let before = PersistenceTestSupport.storeFiles(for: storeURL)
        let blocker = directory.appending(path: "Astrid")
        try Data("not a directory".utf8).write(to: blocker)

        let startup = AstridPersistence.open(storeURL: storeURL)
        #expect(startup.container == nil)
        let failure = try #require(startup.failure)
        #expect(failure.kind == .backupFailed)
        #expect(failure.localizedDescription.localizedCaseInsensitiveContains("back up"))
        let after = PersistenceTestSupport.storeFiles(for: storeURL)
        #expect(after["blocked.store"] == before["blocked.store"])
        #expect(after["blocked.store-wal"] == before["blocked.store-wal"])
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
}
