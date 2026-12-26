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

            try verifyMigrationAndReopen(storeURL: storeURL, schemaNumber: schemaNumber)
        }
    }

    private func verifyMigrationAndReopen(storeURL: URL, schemaNumber: Int) throws {
        let retryAt = Date(timeIntervalSince1970: 1_800_000_000)
        let payload = Data("deferred request".utf8)
        try autoreleasepool {
            let startup = AstridPersistence.open(storeURL: storeURL)
            let container = try #require(
                startup.container, "\(startup.failure?.diagnosticDetails ?? "")")
            let context = ModelContext(container)
            try PersistenceTestSupport.verifyFixtures(for: schemaNumber, in: context)
            #expect(try context.fetchCount(FetchDescriptor<DownloadWaitRecord>()) == 0)

            context.insert(DownloadWaitRecord(
                serverURL: "http://a.test:8090", profileID: "p1", key: "dl-1",
                retryAt: retryAt, payload: payload))
            context.insert(DownloadWaitRecord(
                serverURL: "http://a.test:8090", profileID: "p2", key: "dl-1",
                retryAt: retryAt))
            context.insert(DownloadWaitRecord(
                serverURL: "http://b.test:8090", profileID: "p1", key: "dl-1",
                retryAt: retryAt))
            try context.save()
        }

        let reopened = AstridPersistence.open(storeURL: storeURL)
        let container = try #require(
            reopened.container, "\(reopened.failure?.diagnosticDetails ?? "")")
        let context = ModelContext(container)
        try PersistenceTestSupport.verifyFixtures(for: schemaNumber, in: context)
        let waits = try context.fetch(FetchDescriptor<DownloadWaitRecord>())
        #expect(waits.count == 3)
        #expect(waits.allSatisfy { $0.key == "dl-1" && $0.retryAt == retryAt })
        let payloadRow = try #require(waits.first { $0.payload != nil })
        #expect(payloadRow.serverURL == "http://a.test:8090")
        #expect(payloadRow.profileID == "p1")
        #expect(payloadRow.payload == payload)
    }
}
