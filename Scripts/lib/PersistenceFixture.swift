//
//  PersistenceFixture.swift
//
//  Standalone store fixture builder for Scripts/check-persistence.sh. It is
//  compiled into a temporary executable so packaged-app checks can create
//  historical and newer-schema stores without touching the app module or any
//  production user data.
//

import Foundation
import SwiftData

enum LegacyV1 {
    enum SchemaV1: VersionedSchema {
        static let versionIdentifier = Schema.Version(1, 0, 0)
        static var models: [any PersistentModel.Type] {
            [SavedServer.self, SubtitleDelay.self]
        }
    }

    @Model
    final class SavedServer {
        var serverID: String?
        var baseURL: String
        var addressKey: String
        var lastProfileID: String?
        var isLastUsed: Bool
        var createdAt: Date
        var lastUsedAt: Date

        init(serverID: String, baseURL: String, addressKey: String) {
            self.serverID = serverID
            self.baseURL = baseURL
            self.addressKey = addressKey
            lastProfileID = nil
            isLastUsed = true
            createdAt = Date()
            lastUsedAt = Date()
        }
    }

    @Model
    final class SubtitleDelay {
        #Unique<SubtitleDelay>([\.server, \.profile, \.item])
        var server: String
        var profile: String
        var item: String
        var seconds: Double

        init(server: String, profile: String, item: String, seconds: Double) {
            self.server = server
            self.profile = profile
            self.item = item
            self.seconds = seconds
        }
    }
}

enum FutureStore {
    /// Far above any released version, so it stays newer than the app.
    enum FutureSchema: VersionedSchema {
        static let versionIdentifier = Schema.Version(1000, 0, 0)
        static var models: [any PersistentModel.Type] { [FutureRecord.self] }
    }

    @Model
    final class FutureRecord {
        var value: String

        init(value: String) {
            self.value = value
        }
    }
}

enum PersistenceFixtureError: Error {
    case invalidArguments
    case unknownMode(String)
}

@main
struct PersistenceFixture {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            throw PersistenceFixtureError.invalidArguments
        }
        let mode = CommandLine.arguments[1]
        let url = URL(fileURLWithPath: CommandLine.arguments[2])
        switch mode {
        case "legacy-v1":
            let schema = Schema(versionedSchema: LegacyV1.SchemaV1.self)
            let configuration = ModelConfiguration(schema: schema, url: url)
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(container)
            context.insert(LegacyV1.SavedServer(
                serverID: "legacy-v1", baseURL: "https://legacy.test",
                addressKey: "https://legacy.test"))
            context.insert(LegacyV1.SubtitleDelay(
                server: "https://legacy.test", profile: "p1", item: "movie:heat", seconds: 1.5))
            try context.save()
        case "future":
            let schema = Schema(versionedSchema: FutureStore.FutureSchema.self)
            let configuration = ModelConfiguration(schema: schema, url: url)
            let container = try ModelContainer(for: schema, configurations: [configuration])
            let context = ModelContext(container)
            context.insert(FutureStore.FutureRecord(value: "future"))
            try context.save()
        default:
            throw PersistenceFixtureError.unknownMode(mode)
        }
    }
}
