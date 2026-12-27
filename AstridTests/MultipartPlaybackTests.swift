//
//  MultipartPlaybackTests.swift
//  AstridTests
//
//  A title split over several files: which file a start names, what follows a
//  part, and which positions never leave the part they belong to.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct MultipartPlaybackTests {
    private typealias Fixtures = PlaybackStartingTests

    private static let feature = PlaybackCapabilities.Feature.multipartItemTimeline.rawValue
    private static let server = PlaybackCapabilities(
        installationID: "install-1", revision: nil, state: nil, isAllowed: true,
        protocolVersions: [3], features: ["playback_plan_v3", feature], deliveries: ["original_http"])

    /// Silo lists the largest file first, so part 2 leads.
    private static func watch(
        itemID: String = "movie-1", position: Double? = nil, played: Bool = false, parts: [Int] = [2, 1],
        kind: String = "multipart_movie", language: String = "fr"
    ) throws -> WatchState {
        let versions = parts.flatMap { part in
            [("2160p", 40), ("1080p", 50)].map { resolution, base -> [String: Any] in
                ["file_id": String(base + part), "resolution": resolution, "codec_video": "h264", "codec_audio": "aac",
                 "container": "mp4", "duration_seconds": 3600, "hdr": false,
                 "presentation_kind": kind, "presentation_group_key": "movie",
                 "presentation_part_index": part, "presentation_part_total": 2,
                 "audio_tracks": [["language": "en"], ["language": part == 1 ? "fr" : language]]]
            }
        }
        var user: [String: Any] = ["played": played]
        if let position {
            user["position_seconds"] = position
            user["duration_seconds"] = 7200
        }
        return try WatchState(data: JSONSerialization.data(withJSONObject: [
            "content_id": itemID, "type": kind == "split_episode" ? "episode" : "movie", "title": "A Title",
            "versions": versions, "user_data": user
        ] as [String: Any]))
    }

    private static func request(
        _ watch: WatchState, server: PlaybackCapabilities = server, at position: Double? = nil,
        in file: Int? = nil, tracks: TitleTrackChoice? = nil
    ) async throws -> PlaybackRequest {
        try await PlaybackStarter(client: FakePlaybackClient(watch: watch, capabilities: server)).prepare(
            itemID: watch.contentID, scope: Fixtures.scope, attemptID: "attempt-abcdefgh",
            capabilitiesProbe: Fixtures.probe, startPosition: position, positionFileID: file, tracks: tracks)
    }

    // MARK: - Starts

    @Test func resumeLeavesThePartToTheServer() async throws {
        let start = try await Self.request(Self.watch(position: 5000), at: 5000).startRequest
        #expect(start.fileID == 41)
        #expect(start.clientFeatures.contains(Self.feature))
        #expect(start.encoded()["start_position"] == nil)
        #expect(start.progressPersistence == .server)
    }

    @Test func startOverNamesTheFirstPart() async throws {
        let start = try await Self.request(Self.watch(position: 5000), at: 0).startRequest
        #expect(start.fileID == 41)
        #expect(start.startPositionSeconds == 0)
    }

    @Test(arguments: [0, 512.75])
    func aPositionInsideAPartNamesThatPart(position: Double) async throws {
        let start = try await Self.request(Self.watch(), at: position, in: 42).startRequest
        #expect(start.fileID == 42)
        #expect(start.startPositionSeconds == position)
    }

    @Test func aMissingNextPartNeverReplaysTheFirst() async throws {
        let watch = try Self.watch(parts: [1])
        await #expect(throws: PlaybackStartError.noVersions) {
            _ = try await Self.request(watch, at: 0, in: 42)
        }
    }

    /// It cannot place the position, so an unknown part means the first one.
    @Test func anOlderServerKeepsTheExplicitPosition() async throws {
        let start = try await Self.request(Self.watch(position: 5000), server: Fixtures.capabilities, at: 5000).startRequest
        #expect(start.fileID == 41)
        #expect(start.startPositionSeconds == 5000)
        #expect(!start.clientFeatures.contains(Self.feature))
    }

    @Test func aSingleFileKeepsItsExplicitPosition() async throws {
        let watch = try WatchState(data: Fixtures.watchDocument(fileIDs: ["42"]))
        let start = try await Self.request(watch, at: 5000).startRequest
        #expect(start.fileID == 42)
        #expect(start.startPositionSeconds == 5000)
    }

    // MARK: - Parts

    @Test func theNextPartKeepsTheVersion() throws {
        let watch = try Self.watch()
        #expect(watch.part(after: 41)?.fileID == 42)
        #expect(watch.part(after: 51)?.fileID == 52)
        #expect(watch.part(after: 42) == nil)
        #expect(watch.areDifferentParts(41, 42))
        #expect(!watch.areDifferentParts(41, 51))
    }

    @Test func aSavedPointIsOnTheWholeTitle() throws {
        #expect(try Self.watch(position: 5000).savedResumePosition == 5000)
    }

    @Test func aTrackChoiceMovesOnlyWhereItStillHolds() async throws {
        let choice = TitleTrackChoice(fileID: 42, audio: 1, subtitle: .playbackID("file:42:subtitle:0"))
        let moved = try await Self.request(Self.watch(), at: 0, tracks: choice)
        #expect(moved.startRequest.audioTrack?.index == 1)
        #expect(moved.titleTracks?.fileID == 41)
        #expect(moved.titleTracks?.subtitle == nil)
        let changed = try await Self.request(Self.watch(language: "de"), at: 0, tracks: choice)
        #expect(changed.startRequest.audioTrack == nil)
    }

    // MARK: - Session

    private struct Playing {
        let session: PlayerSession
        let model: PlayerModel
        let transport: ReacquireTransport
    }

    private func start(
        playing file: Int, server: PlaybackCapabilities = server
    ) async throws -> Playing {
        let transport = ReacquireTransport()
        transport.capabilityFeatures = server.features
        transport.effectiveFileID = file
        let watch = try Self.watch(position: 5000)
        let request = try await Self.request(watch, server: server, at: 5000)
        let engine = PlaybackEngineRouter(scriptedEngine: SessionEngine())
        let model = PlayerModel(title: "A Title", subtitle: nil, itemID: "movie-1")
        let session = PlayerSession(
            model: model, engine: engine,
            coordinator: PlaybackCoordinator(transport: transport, engine: engine, mediaBaseURL: Fixtures.scope.baseURL),
            nowPlaying: PlayerNowPlaying(), installationID: "install-1", transport: transport,
            capabilities: request.startRequest.capabilities, playbackContext: request.startRequest.playbackContext)
        session.originalWatch = watch
        await session.begin(request: request.startRequest)
        return Playing(session: session, model: model, transport: transport)
    }

    @Test func aFreshAttemptStaysInThePartTheServerOpened() async throws {
        let playing = try await start(playing: 42)
        let session = playing.session
        defer { session.finish() }
        #expect(playing.transport.starts.last?.fileID == 41)
        await session.startNewAttempt(at: 700)
        #expect(playing.transport.starts.last?.fileID == 42)
        #expect(playing.transport.starts.last?.startPositionSeconds == 700)
        #expect(playing.transport.starts.last?.clientFeatures.contains(Self.feature) == true)
    }

    @Test func aFreshAttemptOnAnotherCopyKeepsTheFileAskedFor() async throws {
        let playing = try await start(playing: 51)
        let session = playing.session
        defer { session.finish() }
        await session.startNewAttempt(at: 700)
        #expect(playing.transport.starts.last?.fileID == 41)
    }

    @Test func theEndOfAPartGoesOnToTheNext() async throws {
        let playing = try await start(playing: 41)
        let session = playing.session
        defer { session.finish() }
        var next: [Int] = []
        var ended = 0
        session.onPartEnded = { next.append($0.fileID) }
        playing.model.onEnded = { ended += 1 }
        session.handleEndOfMedia()
        #expect(next == [42])
        #expect(session.countdownTask == nil)
        #expect(ended == 0)
    }

    @Test func theLastPartAndAnOlderServerEndTheTitle() async throws {
        for (file, server) in [(42, Self.server), (41, Fixtures.capabilities)] {
            let playing = try await start(playing: file, server: server)
            let session = playing.session
            defer { session.finish() }
            var ended = 0
            session.onPartEnded = { _ in Issue.record("Nothing follows") }
            playing.model.onEnded = { ended += 1 }
            session.handleEndOfMedia()
            await session.countdownTask?.value
            #expect(ended == 1)
        }
    }

    // MARK: - Downloads

    private func harness(watch: WatchState) throws -> SourceAgnosticHarness {
        let harness = try makeSourceAgnosticHarness()
        harness.controller.playback.playbackStartClient = SourceAgnosticPlaybackClient(
            watchByItem: ["episode:1": watch], capabilities: Self.server)
        harness.controller.playbackCapabilityProbe = Fixtures.probe
        return harness
    }

    @Test func aStreamedPartNeverTouchesTheDownload() async throws {
        let watch = try Self.watch(itemID: "episode:1", kind: "split_episode")
        let harness = try harness(watch: watch)
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1, progressMilliseconds: 42_000)
        let streamed = try await Self.request(watch, at: 0)
        harness.controller.mirrorPlaybackProgress(request: streamed, position: 3600, duration: 3600)
        #expect(harness.manager.localProgress(for: "episode:1")?.positionSeconds == 42)
    }

    @Test func theNextPartStreamsEvenWithADownload() async throws {
        let harness = try harness(watch: Self.watch(itemID: "episode:1", kind: "split_episode"))
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1)
        let resolver = harness.controller.playbackSourceResolver
        let scope = try #require(await resolver.scopeProvider())
        let next = try await resolver.prepareEpisodeTransition(
            targetID: "episode:1", currentScope: scope, startPosition: 0, queue: ["episode:1"],
            part: NextPart(fileID: 42, tracks: nil))
        #expect(!next.isOfflinePlayback)
        #expect(next.startRequest.fileID == 42)
        #expect(next.startRequest.startPositionSeconds == 0)
    }

    @Test(arguments: [true, false])
    func episodePlayOffersAFreshRewatchPosition(isSplit: Bool) async throws {
        let watch = isSplit
            ? try Self.watch(itemID: "episode:1", position: 5000, played: true, kind: "split_episode")
            : try episodeWatch(id: "episode:1", number: 1, position: 5000, duration: 7200, played: true)
        let harness = try harness(watch: watch)
        defer { harness.cleanup() }
        await harness.controller.startResolvedPlayback(
            itemID: "episode:1", preference: .server, fromBeginning: true, isEpisodePlay: true)
        #expect(harness.controller.resumePrompt?.position == 5000)
    }

    @Test
    func aCompletedRewatchOverridesAnOlderEpisodeListPosition() async throws {
        let watch = try episodeWatch(id: "episode:1", number: 1, position: 0, duration: 7200, played: true)
        let harness = try harness(watch: watch)
        defer { harness.cleanup() }
        let play = Task {
            await harness.controller.startResolvedPlayback(
                itemID: "episode:1", preference: .server, fallbackStartPosition: 5000)
        }
        await waitUntilAsync { harness.controller.playback.model != nil }
        #expect(harness.controller.resumePrompt == nil)
        // There is no server to start on, so do not wait out the retries.
        harness.controller.playback.stop()
        await play.value
    }
}
