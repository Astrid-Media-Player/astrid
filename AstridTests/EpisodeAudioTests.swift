import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct EpisodeAudioTests {
    private typealias Fixtures = PlaybackStartingTests
    private let scope = Fixtures.scope

    private func watch(_ id: String? = "ep1", language: String = "fr") throws -> WatchState {
        try WatchState(data: Fixtures.watchDocument(
            fileIDs: ["42", "43"], episodeID: id,
            audioTracks: [["language": "en"], ["language": language]]))
    }

    @Test
    func replayUsesLastChoiceUnlessViewerPicksAgain() async throws {
        let container = try ModelContainer(for: EpisodeAudio.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let episode = try watch()
        let version = try #require(episode.preferredVersion)
        let store = try #require(EpisodeAudioStore(container: container, scope: scope, watch: episode))
        let starter = PlaybackStarter(client: FakePlaybackClient(watch: episode, capabilities: Fixtures.capabilities))
        func start(_ choice: Int? = nil) async throws -> Int? {
            let request = try await starter.prepare(
                itemID: episode.contentID, scope: scope, attemptID: "attempt-abcdefgh", capabilitiesProbe: Fixtures.probe,
                tracks: choice.map { TitleTrackChoice(fileID: 42, audio: $0, subtitle: nil) }, container: container)
            return request.startRequest.audioTrack?.index
        }
        #expect(try await start() == nil)
        store.save(1, in: version)
        #expect(try await start() == 1)
        #expect(try await start(0) == 0)
        #expect(store.load(version) == 1)
        store.save(0, in: version)
        #expect(try await start() == 0)
    }

    @Test
    func choiceRequiresSameEpisodeFileTrackAndProfile() throws {
        let container = try ModelContainer(for: EpisodeAudio.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let episode = try watch()
        let version = try #require(episode.preferredVersion)
        let store = try #require(EpisodeAudioStore(container: container, scope: scope, watch: episode))
        store.save(1, in: version)
        let changed = try #require(watch(language: "de").preferredVersion)
        #expect(store.load(changed) == nil)
        #expect(store.load(episode.versions[1]) == nil)
        let other = ProfileScope(baseURL: scope.baseURL, accessToken: "", profileID: "other", profileToken: nil)
        #expect(EpisodeAudioStore(container: container, scope: other, watch: episode)?.load(version) == nil)
        let next = try watch("ep2")
        #expect(EpisodeAudioStore(container: container, scope: scope, watch: next)?.load(version) == nil)
        let movie = try watch(nil)
        #expect(EpisodeAudioStore(container: container, scope: scope, watch: movie) == nil)
    }

    @Test
    func existingStoreMigratesAndReopens() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = ModelConfiguration(url: directory.appending(path: "test.store"))
        let episode = try watch()
        let version = try #require(episode.preferredVersion)
        do {
            let old = try ModelContainer(for: Schema([SavedServer.self, SubtitleDelay.self]), configurations: [config])
            SubtitleDelayStore(container: old, server: "s", profile: "p", item: "i").save(2)
        }
        func open() throws -> ModelContainer {
            try ModelContainer(for: Schema(versionedSchema: AstridSchemaV4.self),
                               migrationPlan: AstridMigration.self, configurations: [config])
        }
        do {
            let migrated = try open()
            #expect(SubtitleDelayStore(container: migrated, server: "s", profile: "p", item: "i").load() == 2)
            EpisodeAudioStore(container: migrated, scope: scope, watch: episode)?.save(1, in: version)
        }
        let reopened = try open()
        #expect(EpisodeAudioStore(container: reopened, scope: scope, watch: episode)?.load(version) == 1)
    }
}

extension SubtitleBrowseSessionTests {
    @Test
    func onlyConfirmedAudioChangesAreRemembered() async throws {
        let transport = ScriptedSubtitleTransport()
        let engine = ScriptedSubtitleEngine()
        let harness = await makeSession(transport: transport, engine: engine)
        let container = try ModelContainer(for: EpisodeAudio.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let episode = try WatchState(data: PlaybackStartingTests.watchDocument(
            fileIDs: ["42"], episodeID: "episode-1", audioTracks: [["language": "en"], ["language": "fr"]]))
        let version = try #require(episode.preferredVersion)
        let store = try #require(EpisodeAudioStore(container: container, scope: PlaybackStartingTests.scope, watch: episode))
        harness.session.originalWatch = episode
        harness.session.episodeAudioStore = store
        engine.audioOptions = [
            AudioTrackOption(index: 0, id: "English", name: "English", language: "en", isSelected: true),
            AudioTrackOption(index: 1, id: "French", name: "French", language: "fr", isSelected: false)
        ]
        let wanted = TrackIdentity(id: "file:42:audio:1", index: 1)
        for selected in [TrackIdentity(id: "file:42:audio:0", index: 0), wanted] {
            let replacement = Self.plan(fileID: 42, position: 590, inventory: [], audio: selected)
            transport.replanAnswer = { _ in .playable(replacement) }
            harness.session.select(audio: wanted)
            await harness.session.replanTask?.value
            await harness.session.audioSwitch?.task.value
            #expect(store.load(version) == (selected == wanted ? 1 : nil))
        }
    }
}
