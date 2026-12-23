import Foundation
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
}
