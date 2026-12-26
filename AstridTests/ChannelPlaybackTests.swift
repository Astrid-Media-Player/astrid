//
//  ChannelPlaybackTests.swift
//  AstridTests
//
//  One TV channel after another in the player: what it says when there is no
//  picture, and what it does while the server is gone.
//

import Foundation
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
