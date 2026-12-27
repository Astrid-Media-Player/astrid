import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
enum PersistenceTestSupport {
    static func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func storeFiles(for storeURL: URL) -> [String: Data] {
        let urls = [
            storeURL,
            URL(fileURLWithPath: storeURL.path + "-wal"),
            URL(fileURLWithPath: storeURL.path + "-shm")
        ]
        var result: [String: Data] = [:]
        for url in urls where FileManager.default.fileExists(atPath: url.path) {
            result[url.lastPathComponent] = try? Data(contentsOf: url)
        }
        return result
    }

    @discardableResult
    static func seedCurrentStore(at storeURL: URL, schemaNumber: Int) throws -> ModelContainer {
        let startup = AstridPersistence.open(storeURL: storeURL)
        let container = try #require(
            startup.container, "\(startup.failure?.diagnosticDetails ?? "")")
        try insertFixtures(for: schemaNumber, into: ModelContext(container))
        return container
    }

    static func seedClosedCurrentStore(at storeURL: URL, schemaNumber: Int) throws {
        try autoreleasepool {
            _ = try seedCurrentStore(at: storeURL, schemaNumber: schemaNumber)
        }
    }

    static func insertFixtures(for version: Int, into context: ModelContext) throws {
        let url = try #require(URL(string: "https://silo.test"))
        let address = try #require(ServerAddress(url))
        context.insert(SavedServer(
            verified: VerifiedServer(address: address, needsSetup: false, serverID: "server-\(version)")))
        context.insert(SubtitleDelay(server: "s", profile: "p", item: "item", seconds: 1.5))
        if version >= 2 {
            context.insert(EpisodeAudio(
                server: "s", profile: "p", episode: "episode", file: 42, ordinal: 1,
                track: Data("track".utf8)))
        }
        if version >= 3 {
            context.insert(PhoneRemotePreference(enabled: true))
        }
        if version >= 4 {
            context.insert(DockProgressPreference(enabled: false))
        }
        if version >= 5 {
            context.insert(OfflineDownloadRecord(
                serverURL: "http://a.test:8090", profileID: "p1",
                entry: DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready"),
                title: "Heat", subtitle: nil, kind: "movie",
                seriesID: nil, seasonNumber: nil, episodeNumber: nil))
            if version >= 10 {
                context.insert(OfflineProgressRecord(
                    serverURL: "http://a.test:8090", profileID: "p1", mediaItemID: "movie:heat",
                    positionMs: 42_000, durationMs: 120_000, updatedAt: "2026-01-02T03:04:05.000Z"))
            } else {
                context.insert(AstridSchemaV8OfflineProgressRecord.OfflineProgressRecord(
                    serverURL: "http://a.test:8090", profileID: "p1", mediaItemID: "movie:heat",
                    positionMs: 42_000, durationMs: 120_000, updatedAt: "2026-01-02T03:04:05.000Z"))
            }
            let subscription = try JSONDecoder().decode(
                DownloadSubscription.self,
                from: Data(#"""
                    {"id":"sub-1","series_id":"series-1","mode":"new","season_numbers":[1,2],
                     "target_season":2,"delete_watched":true,"max_storage_bytes":1048576,
                     "quality":"original","active":true,"created_at":"2026-01-01T00:00:00.000Z",
                     "updated_at":"2026-01-02T00:00:00.000Z","etag":"etag-1"}
                    """#.utf8))
            context.insert(DownloadSubscriptionRecord(
                serverURL: "http://a.test:8090", profileID: "p1", subscription: subscription))
        }
        if version >= 6 {
            context.insert(DownloadQueuePriorityRecord(
                serverURL: "http://a.test:8090", profileID: "p1", downloadID: "dl-1", priority: -1))
        }
        if version >= 7 {
            context.insert(DownloadStoragePreference(
                directoryPath: "/tmp/astrid-downloads", bookmark: Data("bookmark".utf8)))
        }
        if version >= 8 {
            context.insert(DownloadReplacementRecord(
                serverURL: "http://a.test:8090", profileID: "p1", downloadID: "dl-1",
                quality: "original", phase: .preparing,
                snapshot: DownloadReplacementSnapshot(
                    entry: DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready"),
                    quality: nil)))
        }
        try context.save()
    }

    static func verifyFixtures(for version: Int, in context: ModelContext) throws {
        let servers = try context.fetch(FetchDescriptor<SavedServer>())
        #expect(servers.count == 1)
        #expect(servers.first?.serverID == "server-\(version)")
        #expect(servers.first?.baseURL == "https://silo.test")

        let delays = try context.fetch(FetchDescriptor<SubtitleDelay>())
        #expect(delays.count == 1)
        #expect(delays.first?.seconds == 1.5)

        if version >= 2 {
            let audio = try context.fetch(FetchDescriptor<EpisodeAudio>())
            #expect(audio.count == 1)
            #expect(audio.first?.file == 42)
            #expect(audio.first?.track == Data("track".utf8))
        }
        if version >= 3 {
            let remote = try context.fetch(FetchDescriptor<PhoneRemotePreference>())
            #expect(remote.first?.enabled == true)
        }
        if version >= 4 {
            let dock = try context.fetch(FetchDescriptor<DockProgressPreference>())
            #expect(dock.first?.enabled == false)
        }
        if version >= 5 {
            let downloads = try context.fetch(FetchDescriptor<OfflineDownloadRecord>())
            #expect(downloads.count == 1)
            #expect(downloads.first?.title == "Heat")
            #expect(downloads.first?.downloadID == "dl-1")

            let progress = try context.fetch(FetchDescriptor<OfflineProgressRecord>())
            #expect(progress.count == 1)
            #expect(progress.first?.positionMs == 42_000)
            #expect(progress.first?.updatedAt == "2026-01-02T03:04:05.000Z")
            #expect(progress.first?.pending == true)
            #expect(progress.first?.overtakenPositionMs == nil)

            let subscriptions = try context.fetch(FetchDescriptor<DownloadSubscriptionRecord>())
            #expect(subscriptions.count == 1)
            #expect(subscriptions.first?.seriesID == "series-1")
            #expect(subscriptions.first?.seasonNumbers == [1, 2])
            #expect(subscriptions.first?.deleteWatched == true)
        }
        if version >= 6 {
            let priorities = try context.fetch(FetchDescriptor<DownloadQueuePriorityRecord>())
            #expect(priorities.first?.priority == -1)
        }
        if version >= 7 {
            let storage = try context.fetch(FetchDescriptor<DownloadStoragePreference>())
            #expect(storage.first?.directoryPath == "/tmp/astrid-downloads")
            #expect(storage.first?.bookmark == Data("bookmark".utf8))
        }
        if version >= 8 {
            let replacements = try context.fetch(FetchDescriptor<DownloadReplacementRecord>())
            #expect(replacements.count == 1)
            #expect(replacements.first?.downloadID == "dl-1")
            #expect(replacements.first?.phase == .preparing)
        }
    }
}

enum LegacyV4Migration: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [AstridSchemaV1.self, AstridSchemaV2.self, AstridSchemaV3.self, AstridSchemaV4.self]
    }

    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: AstridSchemaV1.self, toVersion: AstridSchemaV2.self),
            .lightweight(fromVersion: AstridSchemaV2.self, toVersion: AstridSchemaV3.self),
            .lightweight(fromVersion: AstridSchemaV3.self, toVersion: AstridSchemaV4.self)
        ]
    }
}

enum FailingMigrationError: Error {
    case intentionalFailure
}

enum FailingMigration: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            AstridSchemaV1.self, AstridSchemaV2.self, AstridSchemaV3.self,
            AstridSchemaV4.self, AstridSchemaV5.self
        ]
    }

    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: AstridSchemaV1.self, toVersion: AstridSchemaV2.self),
            .lightweight(fromVersion: AstridSchemaV2.self, toVersion: AstridSchemaV3.self),
            .lightweight(fromVersion: AstridSchemaV3.self, toVersion: AstridSchemaV4.self),
            .custom(
                fromVersion: AstridSchemaV4.self,
                toVersion: AstridSchemaV5.self,
                willMigrate: { _ in throw FailingMigrationError.intentionalFailure },
                didMigrate: nil
            )
        ]
    }
}

@Model
final class PersistenceFutureRecord {
    var value: String

    init(value: String) {
        self.value = value
    }
}
