import Foundation
import SQLite3
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct PersistenceStartupTests {
    @Test
    func hostedLaunchUsesOnlyAnInMemoryStore() throws {
        let startup = AstridPersistence.openForLaunch()
        let container = try #require(startup.container)
        #expect(!container.configurations.isEmpty)
        #expect(container.configurations.allSatisfy { $0.isStoredInMemoryOnly })
    }

    @Test
    func freshStoreOpensAndReopensWithoutDataLoss() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "fresh.store")

        let first = AstridPersistence.open(storeURL: storeURL)
        let container = try #require(first.container, "\(first.failure?.diagnosticDetails ?? "")")
        let url = try #require(URL(string: "https://silo.test"))
        let address = try #require(ServerAddress(url))
        let server = SavedServer(
            verified: VerifiedServer(address: address, needsSetup: false, serverID: "server-1"))
        let context = ModelContext(container)
        context.insert(server)
        try context.save()

        let reopened = AstridPersistence.open(storeURL: storeURL)
        let reopenedContainer = try #require(
            reopened.container, "\(reopened.failure?.diagnosticDetails ?? "")")
        let servers = try ModelContext(reopenedContainer).fetch(FetchDescriptor<SavedServer>())
        #expect(servers.count == 1)
        #expect(servers.first?.serverID == "server-1")
        #expect(servers.first?.baseURL == "https://silo.test")
    }

    /// Astrid quit between creating the file and writing the schema.
    @Test(arguments: [false, true])
    func anInterruptedFirstLaunchCanStillCreateTheStore(hasHeader: Bool) throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "empty.store")
        try Data().write(to: storeURL)
        if hasHeader {
            var database: OpaquePointer?
            #expect(sqlite3_open(storeURL.path, &database) == SQLITE_OK)
            #expect(sqlite3_exec(database, "PRAGMA journal_mode=WAL; VACUUM;", nil, nil, nil) == SQLITE_OK)
            sqlite3_close(database)
        }
        let startup = AstridPersistence.open(storeURL: storeURL)
        let container = try #require(startup.container, "\(startup.failure?.diagnosticDetails ?? "")")
        let context = ModelContext(container)
        context.insert(DockProgressPreference(enabled: false))
        try context.save()
    }

    @Test
    func currentStoreOpensWithoutMigrationAndPreservesData() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "current.store")
        let schemaNumber = AstridCurrentSchema.versionIdentifier.major

        let container = try PersistenceTestSupport.seedCurrentStore(
            at: storeURL, schemaNumber: schemaNumber)
        try withExtendedLifetime(container) {
            let reopened = AstridPersistence.open(storeURL: storeURL)
            let started = try #require(
                reopened.container, "\(reopened.failure?.diagnosticDetails ?? "")")
            try PersistenceTestSupport.verifyFixtures(
                for: schemaNumber, in: ModelContext(started))
            #expect(reopened.failure == nil)
        }
    }

    @Test
    func corruptStoreReturnsAControlledFailureAndPreservesTheFile() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "corrupt.store")
        let originalBytes = Data("not a SwiftData store".utf8)
        let walURL = URL(fileURLWithPath: storeURL.path + "-wal")
        let shmURL = URL(fileURLWithPath: storeURL.path + "-shm")
        let originalWAL = Data("recoverable-wal-bytes".utf8)
        try originalBytes.write(to: storeURL)
        try originalWAL.write(to: walURL)
        try Data("shared-memory-index".utf8).write(to: shmURL)
        let beforeFiles = PersistenceTestSupport.storeFiles(for: storeURL)

        let startup = AstridPersistence.open(storeURL: storeURL)
        #expect(startup.container == nil)
        let failure = try #require(startup.failure)
        #expect(failure.kind == .storeUnavailable)
        #expect(failure.storeURL == storeURL)
        #expect(failure.schemaVersion == AstridPersistence.schemaVersion)
        #expect(!failure.errorDescription.isEmpty)
        #expect(!failure.errorDomain.isEmpty)
        #expect(failure.diagnosticDetails.contains(storeURL.path))
        #expect(failure.diagnosticDetails.contains(failure.errorDescription))
        #expect(try Data(contentsOf: storeURL) == originalBytes)
        #expect(try Data(contentsOf: walURL) == originalWAL)
        #expect(Set(PersistenceTestSupport.storeFiles(for: storeURL).keys) == Set(beforeFiles.keys))
        #expect(FileManager.default.fileExists(atPath: shmURL.path))
    }

    @Test
    func newerOrUnknownStoreSchemaIsReportedAsAnIncompatibleStore() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "future.store")

        do {
            let schema = Schema([PersistenceFutureRecord.self], version: Schema.Version(9, 0, 0))
            let configuration = ModelConfiguration(schema: schema, url: storeURL)
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(container)
            context.insert(PersistenceFutureRecord(value: "future"))
            try context.save()
        }

        let startup = AstridPersistence.open(storeURL: storeURL)
        #expect(startup.container == nil)
        let failure = try #require(startup.failure)
        #expect(failure.kind == .newerOrUnknownSchema)
        #expect(failure.diagnosticDetails.contains("Schema: \(AstridPersistence.schemaVersion)"))
        #expect(failure.diagnosticDetails.contains(storeURL.path))
    }

    @Test
    func unsupportedDowngradeToOlderSchemaPreservesStoreAndCompanionFiles() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "downgrade.store")
        let schemaNumber = AstridCurrentSchema.versionIdentifier.major
        let container = try PersistenceTestSupport.seedCurrentStore(
            at: storeURL, schemaNumber: schemaNumber)
        let before = PersistenceTestSupport.storeFiles(for: storeURL)
        #expect(before.keys.contains("downgrade.store-wal"))
        #expect(before.keys.contains("downgrade.store-shm"))

        try withExtendedLifetime(container) {
            let oldSchema = Schema(versionedSchema: AstridSchemaV4.self)
            let configuration = ModelConfiguration(schema: oldSchema, url: storeURL)
            do {
                _ = try ModelContainer(
                    for: oldSchema,
                    migrationPlan: LegacyV4Migration.self,
                    configurations: [configuration])
                Issue.record("An older schema unexpectedly opened a newer store.")
            } catch {
                let failure = AstridPersistenceFailure(
                    error: error, storeURL: storeURL,
                    schemaVersion: AstridPersistence.schemaVersion)
                #expect(failure.kind == .newerOrUnknownSchema)
            }

            #expect(PersistenceTestSupport.storeFiles(for: storeURL) == before)
            let reopened = AstridPersistence.open(storeURL: storeURL)
            let started = try #require(
                reopened.container, "\(reopened.failure?.diagnosticDetails ?? "")")
            try PersistenceTestSupport.verifyFixtures(
                for: schemaNumber, in: ModelContext(started))
            #expect(reopened.failure == nil)
        }
    }

    @Test
    func lockedStoreReturnsAControlledFailureWithoutTouchingStoreFiles() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "locked.store")
        let schemaNumber = AstridCurrentSchema.versionIdentifier.major
        try PersistenceTestSupport.seedClosedCurrentStore(
            at: storeURL, schemaNumber: schemaNumber)

        let markerURL = directory.appending(path: "lock-acquired.marker")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [
            "-c",
            """
            import sqlite3, sys, time
            connection = sqlite3.connect(sys.argv[1], isolation_level=None)
            connection.execute("PRAGMA locking_mode=EXCLUSIVE")
            connection.execute("BEGIN EXCLUSIVE")
            connection.execute("UPDATE Z_METADATA SET Z_VERSION = Z_VERSION")
            open(sys.argv[2], "w").close()
            time.sleep(30)
            """,
            storeURL.path,
            markerURL.path
        ]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        defer {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
        }

        let deadline = Date().addingTimeInterval(10)
        while !FileManager.default.fileExists(atPath: markerURL.path), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        #expect(FileManager.default.fileExists(atPath: markerURL.path))
        let before = PersistenceTestSupport.storeFiles(for: storeURL)

        let startedAt = Date()
        let startup = AstridPersistence.open(storeURL: storeURL)
        let elapsed = Date().timeIntervalSince(startedAt)
        #expect(startup.container == nil)
        let failure = try #require(startup.failure)
        #expect(failure.kind == .storeLocked)
        #expect(elapsed < 2)
        #expect(failure.diagnosticDetails.contains(storeURL.path))
        #expect(PersistenceTestSupport.storeFiles(for: storeURL) == before)

        if process.isRunning { process.terminate() }
        process.waitUntilExit()
        let reopened = AstridPersistence.open(storeURL: storeURL)
        let started = try #require(
            reopened.container, "\(reopened.failure?.diagnosticDetails ?? "")")
        try PersistenceTestSupport.verifyFixtures(
            for: schemaNumber, in: ModelContext(started))
    }

    @Test
    func unreadableStoreLocationReturnsAControlledFailure() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "store-in-a-directory")
        try FileManager.default.createDirectory(at: storeURL, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }

        let startup = AstridPersistence.open(storeURL: storeURL)
        #expect(startup.container == nil)
        let failure = try #require(startup.failure)
        #expect(failure.kind == .storeUnavailable || failure.kind == .unknown)
        #expect(failure.diagnosticDetails.contains(storeURL.path))
    }

    @Test
    func unreadableExistingStoreReturnsAControlledFailureAndPreservesData() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "unreadable.store")
        let schemaNumber = AstridCurrentSchema.versionIdentifier.major
        try PersistenceTestSupport.seedClosedCurrentStore(
            at: storeURL, schemaNumber: schemaNumber)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: storeURL.path)

        let startup = AstridPersistence.open(storeURL: storeURL)
        #expect(startup.container == nil)
        let failure = try #require(startup.failure)
        #expect(failure.kind == .storeUnavailable)
        #expect(failure.diagnosticDetails.contains(storeURL.path))
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: storeURL.path)
        #expect(FileManager.default.fileExists(atPath: storeURL.path))
        #expect(FileManager.default.fileExists(atPath: storeURL.path + "-wal"))
        #expect(FileManager.default.fileExists(atPath: storeURL.path + "-shm"))
        let reopened = AstridPersistence.open(storeURL: storeURL)
        let container = try #require(
            reopened.container, "\(reopened.failure?.diagnosticDetails ?? "")")
        try PersistenceTestSupport.verifyFixtures(
            for: schemaNumber, in: ModelContext(container))
    }

    @Test
    func failedMigrationPreservesRecoverableDataAndCompanionFiles() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "migration.store")
        let legacySchema = Schema(versionedSchema: AstridSchemaV4.self)
        let legacyConfiguration = ModelConfiguration(schema: legacySchema, url: storeURL)
        do {
            let legacyContainer = try ModelContainer(
                for: legacySchema, configurations: [legacyConfiguration])
            try PersistenceTestSupport.insertFixtures(
                for: 4, into: ModelContext(legacyContainer))
        }
        let before = PersistenceTestSupport.storeFiles(for: storeURL)
        #expect(before.keys.contains("migration.store-wal"))
        #expect(before.keys.contains("migration.store-shm"))

        let destinationSchema = Schema(versionedSchema: AstridSchemaV5.self)
        let destinationConfiguration = ModelConfiguration(schema: destinationSchema, url: storeURL)
        do {
            _ = try ModelContainer(
                for: destinationSchema,
                migrationPlan: FailingMigration.self,
                configurations: [destinationConfiguration])
            Issue.record("The failing migration unexpectedly succeeded.")
        } catch {
            let failure = AstridPersistenceFailure(
                error: error, storeURL: storeURL,
                schemaVersion: AstridPersistence.schemaVersion)
            #expect(failure.kind == .storeUnavailable)
            #expect(!failure.errorDescription.isEmpty)
        }

        let after = PersistenceTestSupport.storeFiles(for: storeURL)
        #expect(Set(after.keys) == Set(before.keys))
        #expect(FileManager.default.fileExists(atPath: storeURL.path))
        #expect(FileManager.default.fileExists(atPath: storeURL.path + "-wal"))
        #expect(FileManager.default.fileExists(atPath: storeURL.path + "-shm"))

        // The failed migration must leave the previous schema and its data
        // intact, and a later successful migration must recover them.
        do {
            let legacy = try ModelContainer(
                for: legacySchema, configurations: [legacyConfiguration])
            try PersistenceTestSupport.verifyFixtures(for: 4, in: ModelContext(legacy))
        }
        let migrated = AstridPersistence.open(storeURL: storeURL)
        let container = try #require(
            migrated.container, "\(migrated.failure?.diagnosticDetails ?? "")")
        try PersistenceTestSupport.verifyFixtures(for: 4, in: ModelContext(container))
    }
}
