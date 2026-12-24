import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct PersistenceMigrationTests {
    @Test
    func everyPreviousSchemaStoreMigratesWithoutDataLoss() throws {
        let schemas = AstridMigration.schemas
        #expect(schemas.count >= 2)
        for schemaNumber in 1..<schemas.count {
            let directory = try PersistenceTestSupport.makeTemporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let storeURL = directory.appending(path: "legacy-\(schemaNumber).store")
            let legacySchema = Schema(versionedSchema: schemas[schemaNumber - 1])
            let configuration = ModelConfiguration(schema: legacySchema, url: storeURL)

            do {
                let legacyContainer = try ModelContainer(
                    for: legacySchema, configurations: [configuration])
                try PersistenceTestSupport.insertFixtures(
                    for: schemaNumber, into: ModelContext(legacyContainer))
            }

            let startup = AstridPersistence.open(storeURL: storeURL)
            let container = try #require(
                startup.container, "\(startup.failure?.diagnosticDetails ?? "")")
            let context = ModelContext(container)
            try PersistenceTestSupport.verifyFixtures(for: schemaNumber, in: context)

            // The migrated store is writable under the current schema.
            context.insert(DownloadReplacementRecord(
                serverURL: "http://a.test:8090", profileID: "p1", downloadID: "dl-migrated",
                quality: "original", phase: .preparing,
                snapshot: DownloadReplacementSnapshot(
                    entry: DownloadEntry(id: "dl-migrated", contentID: "movie:heat", status: "ready"),
                    quality: nil)))
            try context.save()
        }
    }
}
