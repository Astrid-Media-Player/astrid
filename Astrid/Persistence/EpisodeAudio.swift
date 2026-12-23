import Foundation
import OSLog
import SwiftData

enum AstridSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { [SavedServer.self, SubtitleDelay.self] }
}

enum AstridSchemaV2: VersionedSchema {
    static let versionIdentifier = Schema.Version(2, 0, 0)
    static var models: [any PersistentModel.Type] { AstridSchemaV1.models + [EpisodeAudio.self] }
}

enum AstridSchemaV3: VersionedSchema {
    static let versionIdentifier = Schema.Version(3, 0, 0)
    static var models: [any PersistentModel.Type] { AstridSchemaV2.models + [PhoneRemotePreference.self] }
}

enum AstridSchemaV4: VersionedSchema {
    static let versionIdentifier = Schema.Version(4, 0, 0)
    static var models: [any PersistentModel.Type] { AstridSchemaV3.models + [DockProgressPreference.self] }
}

enum AstridSchemaV5: VersionedSchema {
    static let versionIdentifier = Schema.Version(5, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV4.models + [
            OfflineDownloadRecord.self, OfflineProgressRecord.self, DownloadSubscriptionRecord.self
        ]
    }
}

enum AstridSchemaV6: VersionedSchema {
    static let versionIdentifier = Schema.Version(6, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV5.models + [DownloadQueuePriorityRecord.self]
    }
}

enum AstridSchemaV7: VersionedSchema {
    static let versionIdentifier = Schema.Version(7, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV6.models + [DownloadStoragePreference.self]
    }
}

enum AstridSchemaV8: VersionedSchema {
    static let versionIdentifier = Schema.Version(8, 0, 0)
    static var models: [any PersistentModel.Type] {
        AstridSchemaV7.models + [DownloadReplacementRecord.self]
    }
}

enum AstridMigration: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            AstridSchemaV1.self, AstridSchemaV2.self, AstridSchemaV3.self, AstridSchemaV4.self,
            AstridSchemaV5.self, AstridSchemaV6.self, AstridSchemaV7.self, AstridSchemaV8.self
        ]
    }
    static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: AstridSchemaV1.self, toVersion: AstridSchemaV2.self),
            .lightweight(fromVersion: AstridSchemaV2.self, toVersion: AstridSchemaV3.self),
            .lightweight(fromVersion: AstridSchemaV3.self, toVersion: AstridSchemaV4.self),
            .lightweight(fromVersion: AstridSchemaV4.self, toVersion: AstridSchemaV5.self),
            .lightweight(fromVersion: AstridSchemaV5.self, toVersion: AstridSchemaV6.self),
            .lightweight(fromVersion: AstridSchemaV6.self, toVersion: AstridSchemaV7.self),
            .lightweight(fromVersion: AstridSchemaV7.self, toVersion: AstridSchemaV8.self)
        ]
    }
}

@Model
final class EpisodeAudio {
    #Unique<EpisodeAudio>([\.server, \.profile, \.episode, \.file])
    var server: String
    var profile: String
    var episode: String
    var file: Int
    var ordinal: Int
    var track: Data

    init(server: String, profile: String, episode: String, file: Int, ordinal: Int, track: Data) {
        self.server = server
        self.profile = profile
        self.episode = episode
        self.file = file
        self.ordinal = ordinal
        self.track = track
    }
}

/// Silo's audio preference applies to an entire series. A viewer's explicit
/// choice here belongs only to this episode and version.
@MainActor
struct EpisodeAudioStore {
    let container: ModelContainer
    let server: String
    let profile: String
    let episode: String

    init?(container: ModelContainer?, scope: ProfileScope, watch: WatchState) {
        guard let container, watch.isEpisode,
              !watch.contentID.isEmpty else { return nil }
        self.container = container
        server = scope.baseURL.absoluteString
        profile = scope.profileID
        episode = watch.contentID
    }

    private func record(_ file: Int, in context: ModelContext) throws -> EpisodeAudio? {
        let server = self.server, profile = self.profile, episode = self.episode
        return try context.fetch(FetchDescriptor<EpisodeAudio>(predicate: #Predicate {
            $0.server == server && $0.profile == profile && $0.episode == episode && $0.file == file
        })).first
    }

    func load(_ version: PlayableVersion) -> Int? {
        do {
            guard let file = version.fileID, let row = try record(file, in: ModelContext(container)),
                  version.audioTracks.indices.contains(row.ordinal),
                  try JSONDecoder().decode(WatchAudioTrack.self, from: row.track) == version.audioTracks[row.ordinal]
            else { return nil }
            return row.ordinal
        } catch {
            Logger().error("Could not load episode audio")
            return nil
        }
    }

    func save(_ index: Int, in version: PlayableVersion) {
        guard let file = version.fileID, version.audioTracks.indices.contains(index) else { return }
        let context = ModelContext(container)
        do {
            let track = try JSONEncoder().encode(version.audioTracks[index])
            if let row = try record(file, in: context) {
                row.ordinal = index
                row.track = track
            } else {
                context.insert(EpisodeAudio(server: server, profile: profile, episode: episode,
                                            file: file, ordinal: index, track: track))
            }
            try context.save()
        } catch {
            Logger().error("Could not save episode audio")
        }
    }
}
