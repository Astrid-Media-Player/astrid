import Foundation
import SwiftData

enum AstridSchemaV8EpisodeAudio {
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
}

typealias EpisodeAudio = AstridSchemaV8EpisodeAudio.EpisodeAudio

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
            guard let file = version.fileID,
                  let row = try record(file, in: AstridPersistence.makeContext(for: container)),
                  version.audioTracks.indices.contains(row.ordinal),
                  try JSONDecoder().decode(WatchAudioTrack.self, from: row.track) == version.audioTracks[row.ordinal]
            else { return nil }
            return row.ordinal
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "episodeAudio.load",
                storeURL: AstridPersistence.storeURL(for: container))
            return nil
        }
    }

    @discardableResult
    func save(_ index: Int, in version: PlayableVersion) -> Bool {
        guard let file = version.fileID, version.audioTracks.indices.contains(index) else { return true }
        let context = AstridPersistence.makeContext(for: container)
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
            return true
        } catch {
            AstridPersistenceDiagnostics.recordSaveFailure(
                error, operation: "episodeAudio.save",
                storeURL: AstridPersistence.storeURL(for: container))
            return false
        }
    }
}
