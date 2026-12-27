//
//  PlayerSkipControlTests.swift
//  AstridTests
//
//  Skip Back and Skip Forward: Silo's configured intervals, how a change
//  reaches an open player, and what can be skipped.
//

import Foundation
import os
import SwiftData
import Testing

@testable import Astrid

@Suite("Player skip controls") @MainActor
struct PlayerSkipControlTests {
    private static let custom = PlaybackSkipIntervals(backSeconds: 5, forwardSeconds: 90)

    // The values of the `seek_intervals_p1` case in Silo's settings
    // conformance fixture.
    private nonisolated static func settings(back: Double = 5, forward: Double = 90) -> EffectiveSettings {
        EffectiveSettings(items: [
            EffectiveSettingValue(
                key: "player.video_skip_back_seconds", value: .number(back), source: "profile", scope: "profile"),
            EffectiveSettingValue(
                key: "player.video_skip_forward_seconds", value: .number(forward), source: "profile", scope: "profile")
        ])
    }

    private func title(duration: Double?) -> (model: PlayerModel, skips: () -> [Double]) {
        let model = PlayerModel(title: "T", subtitle: nil)
        var requested: [Double] = []
        model.onSkip = { requested.append($0) }
        model.update(plan: PlayerControlsTests.plan(duration: duration))
        return (model, { requested })
    }

    private func liveChannel(_ window: PlayerChannel.Window?) -> (model: PlayerModel, skips: () -> [Double]) {
        let model = PlayerModel(title: "T", subtitle: nil)
        let channel = PlayerChannel(id: "ch-000")
        channel.window = window
        model.channel = channel
        var requested: [Double] = []
        model.onSkip = { requested.append($0) }
        return (model, { requested })
    }

    // MARK: - What can be skipped

    @Test func skipsStopAtBothEndsOfTheTitle() {
        let (model, skips) = title(duration: 100)
        model.update(skipIntervals: Self.custom)
        #expect(model.skipBackLabel == "Back 5 seconds" && model.skipForwardLabel == "Forward 90 seconds")
        model.update(positionSeconds: 3)
        model.skipBack()
        model.skipForward()
        model.update(positionSeconds: 50)
        model.skipForward()
        #expect(skips() == [0, 93, 100])
    }

    @Test func nothingSkipsBeforeAPlanArrives() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var requested: [Double] = []
        model.onSkip = { requested.append($0) }
        #expect(!model.canSkipBack && !model.canSkipForward)
        model.skipBack()
        model.skipForward()
        #expect(requested.isEmpty)
    }

    /// Silo: "an unknown duration must not prevent forward seeking".
    @Test func anUnknownRuntimeStillSkips() {
        let (model, skips) = title(duration: nil)
        model.update(positionSeconds: 20)
        #expect(model.canSkipBack && model.canSkipForward)
        model.skipForward()
        #expect(skips() == [50])
    }

    @Test func aChannelWithoutARewindWindowCannotSkip() {
        for window in [nil, PlayerChannel.Window(start: 600, end: 600, behind: 0, isAtEdge: true)] {
            let (model, skips) = liveChannel(window)
            model.update(positionSeconds: 600)
            #expect(!model.canSkipBack && !model.canSkipForward)
            model.skipBack()
            model.skipForward()
            #expect(skips().isEmpty)
        }
    }

    @Test func aRewoundChannelSkipsForwardOnlyUntilLive() {
        let (model, skips) = liveChannel(.init(start: 0, end: 600, behind: 0, isAtEdge: true))
        model.update(positionSeconds: 598)
        #expect(model.canSkipBack && !model.canSkipForward)
        model.skipForward()
        #expect(skips().isEmpty)

        model.channel?.window = .init(start: 0, end: 600, behind: 200, isAtEdge: false)
        model.update(positionSeconds: 400)
        #expect(model.canSkipForward)
        model.skipForward()
        #expect(skips() == [430])

        model.channel?.message = .retrying
        #expect(!model.canSkipBack && !model.canSkipForward)
    }

    /// The window of a live session must not hold back a programme after it.
    @Test func aScheduledProgrammeIgnoresAnOldLiveWindow() {
        let (model, _) = title(duration: 100)
        let channel = PlayerChannel(id: "ch-000")
        channel.window = .init(start: 0, end: 600, behind: 0, isAtEdge: true)
        model.channel = channel
        #expect(model.canSkipForward)
    }

    // MARK: - Keeping the intervals current

    private func stage(_ client: ScriptedSettingsClient) -> PlaybackStage {
        let stage = PlaybackStage()
        stage.playbackStartClient = client
        stage.profileScope = { PlaybackStartingTests.scope }
        return stage
    }

    private func loadingPlayer(on stage: PlaybackStage) throws -> PlayerModel {
        stage.prepare(
            watch: try WatchState(data: PlaybackStartingTests.watchDocument(fileIDs: ["41"])), itemID: "movie-1")
    }

    @Test func aRefreshReachesTheOpenPlayerAndTheNextOne() async throws {
        let stage = stage(ScriptedSettingsClient(.success(Self.settings())))
        let model = try loadingPlayer(on: stage)
        #expect(model.skipBackSeconds == 10 && model.skipForwardSeconds == 30)

        stage.refreshSkipIntervals()
        await waitUntil { model.skipForwardSeconds == 90 }
        #expect(model.skipBackSeconds == 5 && model.skipForwardSeconds == 90)
        #expect(try loadingPlayer(on: stage).skipForwardSeconds == 90)

        stage.resetProfilePreferences()
        #expect(stage.skipIntervals == .standard, "another profile starts from Silo's defaults")
        stage.stop()
    }

    @Test func aFailedRefreshKeepsTheLastKnownIntervals() async throws {
        let stage = stage(ScriptedSettingsClient(.failure(URLError(.notConnectedToInternet))))
        let model = try loadingPlayer(on: stage)
        stage.update(skipIntervals: Self.custom)
        stage.refreshSkipIntervals()
        await stage.skipIntervalRead?.value
        #expect(stage.skipIntervals == Self.custom && model.skipForwardSeconds == 90)
        stage.stop()
    }

    @Test func anOlderReadDoesNotReplaceANewerWrite() async throws {
        let client = ScriptedSettingsClient(.success(Self.settings(back: 60, forward: 60)), held: true)
        let stage = stage(client)
        stage.refreshSkipIntervals()
        let read = try #require(stage.skipIntervalRead)
        await waitUntil { client.reads == 1 }
        stage.update(skipIntervals: Self.custom)
        client.release()
        await read.value
        #expect(stage.skipIntervals == Self.custom)
    }

    /// A TV channel has no playback request to carry the intervals.
    @Test func aTVChannelUsesTheProfilesIntervals() async {
        let stage = stage(ScriptedSettingsClient(.success(Self.settings())))
        let channel = ChannelPlayback(
            channelID: "ch-000", filter: TVListFilter(), stage: stage, client: LiveTVTestClient(),
            scope: { LiveTVTestClient.scope }, capability: { TVCapability(state: "available", allowed: true) })
        channel.watch("ch-000")
        await waitUntil { stage.model?.skipForwardSeconds == 90 }
        #expect(stage.model?.skipBackSeconds == 5)
        #expect(channel.makeModel().skipForwardSeconds == 90)
        stage.stop()
    }

    @Test func aChangeOnAnotherClientReachesAnOpenPlayer() async throws {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        let client = ScriptedSettingsClient(.success(Self.settings()))
        controller.playback.playbackStartClient = client
        controller.playback.profileScope = { PlaybackStartingTests.scope }
        let change = UserSettingsChangedEvent(key: "player.video_skip_back_seconds", scope: "profile")

        controller.handleUserSettingsChanged(change)
        #expect(controller.playback.skipIntervalRead == nil, "the next playback reads its own")

        let model = try loadingPlayer(on: controller.playback)
        controller.handleUserSettingsChanged(UserSettingsChangedEvent(key: "ui.theme", scope: "profile"))
        #expect(controller.playback.skipIntervalRead == nil)
        controller.handleUserSettingsChanged(change)
        await waitUntil { model.skipBackSeconds == 5 }
        #expect(model.skipBackSeconds == 5 && client.reads == 1)
        controller.playback.stop()
    }

    @Test func theEventsConnectionForwardsSettingsChanges() async {
        let realtime = ScanRealtimeStub()
        let model = RealtimeEventsModel(scope: { PlaybackStartingTests.scope })
        model.client = realtime
        defer { model.reset() }
        var received: [UserSettingsChangedEvent] = []
        model.onUserSettingsChanged = { received.append($0) }
        model.start()
        await waitUntilAsync { await realtime.opens == 1 }
        let change = UserSettingsChangedEvent(key: "player.video_skip_back_seconds", scope: "profile")
        await realtime.send(.userSettingsChanged(change))
        await waitUntilAsync { !received.isEmpty }
        #expect(received == [change])
    }

    @Test func aSettingsEventNamesTheChangedKey() {
        let frame = Data((#"{"type":"event","channel":"user_settings","event":"user_settings.changed","event_id":"e1","# +
            #""data":{"key":"player.video_skip_forward_seconds","scope":"profile","profile_id":"p1"}}"#).utf8)
        let change = UserSettingsChangedEvent(key: "player.video_skip_forward_seconds", scope: "profile")
        #expect(ScanRealtimeFrame.parse(frame) == .userSettingsChanged(change))
        #expect(ScanRealtimeFrame.parse(frame).update == .userSettingsChanged(change))
        let other = Data(#"{"type":"event","channel":"user_settings","event":"other","data":{"key":"a","scope":"b"}}"#.utf8)
        #expect(ScanRealtimeFrame.parse(other) == .ignore)
    }
}

/// Answers the settings read, optionally only once released.
private final class ScriptedSettingsClient: PlaybackStarting, Sendable {
    private let answer: Result<EffectiveSettings, any Error>
    private let state: OSAllocatedUnfairLock<(reads: Int, held: Bool)>

    init(_ answer: Result<EffectiveSettings, any Error>, held: Bool = false) {
        self.answer = answer
        state = OSAllocatedUnfairLock(initialState: (0, held))
    }

    var reads: Int { state.withLock { $0.reads } }
    func release() { state.withLock { $0.held = false } }

    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings {
        state.withLock { $0.reads += 1 }
        while state.withLock({ $0.held }) { await Task.yield() }
        return try answer.get()
    }

    func watchState(itemID: String, scope: ProfileScope) async throws -> WatchState { throw URLError(.unsupportedURL) }
    func capabilities(scope: ProfileScope) async throws -> PlaybackCapabilities { throw URLError(.unsupportedURL) }
    func nowPlayingArtworkFallback(itemID: String, scope: ProfileScope) async -> PlaybackArtwork? { nil }
}
