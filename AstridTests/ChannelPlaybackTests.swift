//
//  ChannelPlaybackTests.swift
//  AstridTests
//
//  One TV channel after another in the player: what it says when there is no
//  picture, and what it does while the server is gone.
//

import Foundation
import MediaPlayer
import Testing

@testable import Astrid

@Suite("Channel playback") @MainActor
struct ChannelPlaybackTests {
    private let client = LiveTVTestClient()
    private let stage = PlaybackStage()

    private func watch(_ id: String = "ch-000") -> ChannelPlayback {
        let channel = ChannelPlayback(
            channelID: id, filter: TVListFilter(), stage: stage, client: client,
            scope: { LiveTVTestClient.scope }, capability: { TVCapability(state: "available", allowed: true) })
        channel.watch(id)
        return channel
    }

    private func tune(_ status: String, file: String? = nil) -> TVTune {
        TVTune(
            status: status, serverTime: TVInstant(.now), lineupRevision: "a", fileID: file, mediaItemID: file.map { _ in "movie-1" },
            startPositionSeconds: 60, slotEndAt: TVInstant(.now.addingTimeInterval(600)),
            program: (try? LiveTVFixture.decode(TVTune.self, "tv_tune_on_air"))?.program)
    }

    @Test func anEmptyChannelWaitsAndNamesItself() async {
        let channel = watch()
        #expect(stage.mode == .full && stage.model?.channel === channel.info)
        await waitUntil { channel.info.message != nil && !channel.info.lineup.isEmpty }
        #expect(channel.info.message == .nothingPlaying)
        #expect(channel.info.name == "Movies" && channel.info.number == "1")
        stage.stop()
        #expect(stage.channel == nil && stage.model == nil)
    }

    @Test func aChannelThatIsGoneSaysSo() async {
        client.tune = { _ in throw SiloAPIError.problem(LiveTVTestClient.problem(404)) }
        let channel = watch()
        await waitUntil { channel.info.message != nil }
        #expect(channel.info.message == .unavailableChannel)
        stage.stop()
    }

    @Test func aFileTheProfileCannotOpenIsNotReplaced() async throws {
        let onAir = tune("on_air", file: "42")
        client.tune = { _ in onAir }
        let other = try WatchState(data: PlaybackStartingTests.watchDocument(fileIDs: ["41"]))
        client.watch = { other }
        let channel = watch()
        await waitUntil { channel.info.message != nil }
        #expect(channel.info.message == .programFailed)
        stage.stop()
    }

    @Test func aRefusedLiveChannelSaysWhatTheViewerCanDo() async {
        let live = tune("session_required")
        client.tune = { _ in live }
        client.startSession = { _ in
            throw TVRequestRefusal(
                problem: SiloProblem(
                    type: "https://siloserver.org/docs/api/v2/problems/tv_stream_limit_reached", title: "", status: 409,
                    detail: "raw server words", instance: "",
                    errors: [ProblemError(location: "", code: "account", detail: "")]),
                retryAfterSeconds: nil)
        }
        let channel = watch()
        await waitUntil { channel.info.message != nil }
        #expect(channel.info.message == .refused(.streamLimit(.account)))
        #expect(channel.info.message?.detail.contains("raw server words") == false)
        stage.stop()
    }

    @Test func leavingStopsASessionThatWasStillStarting() async {
        let live = tune("session_required")
        client.tune = { _ in live }
        var started = false
        client.startSession = {
            started = true
            return TVLiveSession(
                id: "s1", channelID: $0, state: "starting", heartbeatIntervalSeconds: 15,
                playlistURL: "/api/v2/tv/live/s/x/master.m3u8", timeshiftWindowSeconds: 0)
        }
        weak var released: ChannelPlayback?
        do {
            let channel = watch()
            released = channel
            await waitUntil { started }
            await waitUntil { channel.info.message == nil }
            stage.stop()
        }
        await waitUntil { client.stopped == ["s1"] && released == nil }
        #expect(client.stopped == ["s1"])
        #expect(released == nil, "a stopped channel holds itself")
    }

    // MARK: - Timeshifting

    private func watchLive(window: Double) async throws -> (ChannelPlayback, PlayerModel) {
        let live = tune("session_required")
        client.tune = { _ in live }
        client.startSession = { Self.session($0, window: window) }
        let channel = watch()
        await waitUntil { stage.liveStream != nil }
        // The controls are connected as the stream begins to load.
        await waitUntil { stage.model?.stage == .preparing }
        return (channel, try #require(stage.liveStream?.model))
    }

    private nonisolated static func session(_ channelID: String, window: Double) -> TVLiveSession {
        TVLiveSession(
            id: "s1", channelID: channelID, state: "ready", heartbeatIntervalSeconds: 15,
            playlistURL: "/api/v2/tv/live/s/x/master.m3u8", timeshiftWindowSeconds: window)
    }

    @Test func aChannelWithoutTimeshiftingCannotBePausedOrRewound() async throws {
        let (channel, model) = try await watchLive(window: 0)
        #expect(!model.canTogglePlayback)
        #expect(model.playbackToggleLabel == L10n.string("This channel can't be paused"))
        #expect(!MPRemoteCommandCenter.shared().pauseCommand.isEnabled)
        #expect(!MPRemoteCommandCenter.shared().togglePlayPauseCommand.isEnabled)
        #expect(!MPRemoteCommandCenter.shared().changePlaybackPositionCommand.isEnabled)
        model.togglePlayback()
        // The web bridge and the media keys do not go through the toggle.
        model.onPause()
        #expect(model.wantsToPlay && !channel.live.isPaused)
        channel.info.window = .init(start: 0, end: 600, behind: 0, isAtEdge: true)
        model.update(positionSeconds: 590)
        model.skipBack()
        model.seek(toSourcePosition: 100)
        #expect(model.positionSeconds == 590)
        stage.stop()
    }

    @Test func timeshiftingTurnedOffDuringAChannelStopsPausingAtOnce() async throws {
        let (channel, model) = try await watchLive(window: 300)
        #expect(model.canTogglePlayback)
        model.togglePlayback()
        #expect(!model.wantsToPlay && channel.live.isPaused)

        channel.live.onSession?(Self.session(channel.info.id, window: 0))
        // The pause it was turned off in can still be ended.
        #expect(!model.wantsToPlay && model.canTogglePlayback)
        model.togglePlayback()
        #expect(model.wantsToPlay && !channel.live.isPaused)
        #expect(!model.canTogglePlayback)
        stage.stop()
    }

    @Test(arguments: [true, false])
    func playAfterAPauseFollowsTheResumeSetting(resumesAtLive: Bool) async throws {
        let (channel, model) = try await watchLive(window: 300)
        channel.info.resumesAtLive = { resumesAtLive }
        #expect(!model.playReturnsToLive, "nothing to return from while it plays")
        model.togglePlayback()
        #expect(model.playReturnsToLive == resumesAtLive)

        // A place chosen during the pause is where Play starts.
        channel.info.window = .init(start: 0, end: 600, behind: 300, isAtEdge: false)
        model.seek(toSourcePosition: 100)
        #expect(!model.wantsToPlay && !model.playReturnsToLive)
        model.togglePlayback()
        #expect(model.wantsToPlay && model.positionSeconds == 100)

        // The next pause starts afresh.
        model.togglePlayback()
        #expect(model.playReturnsToLive == resumesAtLive)
        model.togglePlayback()
        #expect(model.wantsToPlay && !channel.live.isPaused)
        stage.stop()
    }

    @Test(arguments: [true, false])
    func aScheduledProgrammeResumesAtLiveOnlyWhenAsked(resumesAtLive: Bool) async {
        let harness = LifecycleHarness(HeldTransport())
        defer { harness.session.finish() }
        let model = harness.model, info = PlayerChannel(id: "ch-000")
        info.livePosition = { 900 }
        info.resumesAtLive = { resumesAtLive }
        model.channel = info
        await harness.session.begin(request: LifecycleHarness.request())
        model.update(positionSeconds: 300)
        // Play while it already plays moves nothing.
        harness.session.play()
        #expect(model.positionSeconds == 300)

        harness.session.pause()
        harness.session.play()
        #expect(model.wantsToPlay && model.positionSeconds == (resumesAtLive ? 900 : 300))

        harness.session.pause()
        model.seek(toSourcePosition: 500)
        harness.session.play()
        #expect(model.positionSeconds == 500)
    }

    /// A channel takes Play over once another programme is on behind a pause.
    @Test func everyPlayControlReachesTheChannel() async {
        let harness = LifecycleHarness(HeldTransport())
        defer { harness.session.finish() }
        await harness.session.begin(request: LifecycleHarness.request())
        harness.session.pause()
        var plays = 0
        harness.model.onPlay = { plays += 1 }
        harness.session.nowPlaying.onPlay?()
        harness.session.nowPlaying.onToggle?()
        #expect(plays == 2 && !harness.model.wantsToPlay)
    }

    @Test func anotherChannelCanBePausedAgain() async throws {
        let (channel, _) = try await watchLive(window: 0)
        #expect(!channel.info.allowsTimeshift)
        client.tune = { _ in try LiveTVFixture.decode(TVTune.self, "tv_tune_unavailable") }
        channel.watch("ch-001")
        #expect(channel.info.allowsTimeshift)
        stage.stop()
    }

    @Test func aFavouriteTheServerRefusesIsTakenBack() async {
        let channel = watch()
        await waitUntil { !channel.info.lineup.isEmpty }
        let was = channel.info.isFavorite
        channel.onSetFavorite = { _, _ in throw LiveTVTestClient.Unscripted() }
        channel.info.onToggleFavorite()
        #expect(channel.info.isFavorite == !was)
        await waitUntil { channel.info.isFavorite == was }
        #expect(channel.info.isFavorite == was)
        stage.stop()
    }

    // MARK: - Connection

    @Test func anUnansweredChannelAsksForAConnectionCheckAndComesBackByItself() async {
        var checks = 0
        stage.onServerUnreachable = { checks += 1 }
        client.tune = { _ in throw LiveTVTestClient.offline }
        let channel = watch()
        await waitUntil { channel.info.message != nil }
        #expect(checks == 1)
        #expect(channel.info.message == .retrying)

        channel.connectionLost()
        #expect(stage.model?.isServerUnavailable == true)
        #expect(stage.model.flatMap(PlayerOutageNotice.message) == L10n.string("Connection lost"))
        // Another channel picked meanwhile says the same.
        channel.watch("ch-001")
        #expect(stage.model?.isServerUnavailable == true)

        client.tune = { _ in try LiveTVFixture.decode(TVTune.self, "tv_tune_unavailable") }
        channel.connectionRestored()
        #expect(stage.model?.isServerUnavailable == false)
        // Long before the next retry was due.
        await waitUntil { channel.info.message == .nothingPlaying }
        #expect(channel.info.message == .nothingPlaying)
        #expect(client.tuned.last == "ch-001")
        stage.stop()
    }

    @Test func aRefusalIsNoSignOfAnOutage() async {
        var checks = 0
        stage.onServerUnreachable = { checks += 1 }
        client.tune = { _ in throw SiloAPIError.problem(LiveTVTestClient.problem(503, "dependency_unavailable")) }
        let channel = watch()
        await waitUntil { channel.info.message != nil }
        #expect(checks == 0)
        stage.stop()
    }

    @Test func aLiveStartWithoutAnAnswerAsksForAConnectionCheck() async {
        var checks = 0
        stage.onServerUnreachable = { checks += 1 }
        let live = tune("session_required")
        client.tune = { _ in live }
        client.startSession = { _ in throw LiveTVTestClient.offline }
        let channel = watch()
        await waitUntil { checks > 0 }
        #expect(checks > 0)
        await waitUntil { stage.model?.stage == .reconnecting }
        #expect(channel.info.message == nil && stage.model?.stage == .reconnecting)
        stage.stop()
    }
}
