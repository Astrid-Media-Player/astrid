import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct PlaybackSourceAgnosticTransitionTests {
    @Test
    func mixedSeasonNavigationAndTransitionsResolveEachEpisodeIndependently() async throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1)
        try seedEpisodeDownload(harness, number: 3, progressMilliseconds: 42_000)
        let reader = SourceAgnosticNavigationReader(
            episodes: [episodeSummary(1), episodeSummary(2), episodeSummary(3)])
        harness.controller.playback.episodeNavigationReader = reader
        let watch1 = try episodeWatch(id: "episode:1", number: 1)
        let watch2 = try episodeWatch(id: "episode:2", number: 2)
        let client = SourceAgnosticPlaybackClient(watchByItem: [
            "episode:1": watch1, "episode:2": watch2,
            "episode:3": try episodeWatch(id: "episode:3", number: 3)
        ])
        harness.controller.playback.playbackStartClient = client
        harness.controller.playbackCapabilityProbe = PlaybackStartingTests.probe
        let resolver = harness.controller.playbackSourceResolver
        let streamed1 = try await PlaybackStarter(client: client).prepare(
            itemID: "episode:1", scope: PlaybackStartingTests.scope,
            attemptID: "attempt-abcdefgh", capabilitiesProbe: PlaybackStartingTests.probe)

        let onlineNavigation = await resolver.episodeNavigation(for: streamed1)
        #expect(onlineNavigation.previous == nil)
        #expect(onlineNavigation.next?.id == "episode:2")
        #expect(onlineNavigation.seasonEpisodeIDs == ["episode:1", "episode:2", "episode:3"])

        // Offline current local episode: navigation skips the undownloaded
        // middle episode without contacting Silo.
        harness.controller.interruption.isInterrupted = true
        let local1 = try #require(resolver.localDownload(forItemID: "episode:1"))
        let localRequest1 = resolver.makeLocalRequest(local1, startPosition: 0)
        let offlineNavigation = await resolver.episodeNavigation(for: localRequest1)
        #expect(offlineNavigation.previous == nil)
        #expect(offlineNavigation.next?.id == "episode:3")
        #expect(offlineNavigation.seasonEpisodeIDs == ["episode:1", "episode:3"])

        // Next/previous target source resolves per episode, not from the
        // current source: a downloaded target plays locally offline...
        let toLocal = try await resolver.prepareEpisodeTransition(
            targetID: "episode:3", currentScope: localRequest1.scope,
            startPosition: nil, queue: ["episode:3"])
        #expect(toLocal.isOfflinePlayback)
        #expect(toLocal.itemID == "episode:3")
        let (_, localPlan) = try await playablePlan(for: toLocal)
        #expect(localPlan.stream.url.hasPrefix("file://"))
        #expect(localPlan.timeline.playerStartSeconds == 42)
        #expect(!client.watchItems.contains("episode:3"))

        // ...while an undownloaded target is resolved from Silo when online.
        harness.controller.interruption.isInterrupted = false
        let toStream = try await resolver.prepareEpisodeTransition(
            targetID: "episode:2", currentScope: localRequest1.scope,
            startPosition: 0, queue: ["episode:2", "episode:3"])
        #expect(!toStream.isOfflinePlayback)
        #expect(toStream.itemID == "episode:2")
        #expect(client.watchItems.contains("episode:2"))

        // An unavailable target offline fails cleanly rather than falling
        // back to a network request.
        harness.controller.interruption.isInterrupted = true
        await #expect(throws: PlaybackSourceError.episodeUnavailable) {
            _ = try await resolver.prepareEpisodeTransition(
                targetID: "episode:2", currentScope: localRequest1.scope,
                startPosition: 0, queue: ["episode:2"])
        }
    }

    @Test
    func onlineLocalPlaybackResolvesStreamedSeasonSuccessorForNextUp() async throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1)
        try seedEpisodeDownload(harness, number: 3)
        harness.controller.playback.episodeNavigationReader = SourceAgnosticNavigationReader(
            episodes: [episodeSummary(1), episodeSummary(2), episodeSummary(3)])
        let resolver = harness.controller.playbackSourceResolver
        let local1 = try #require(resolver.localDownload(forItemID: "episode:1"))
        #expect(!harness.controller.isServerUnavailable)
        #expect(!harness.controller.interruption.isInterrupted)
        #expect(resolver.localQueue(for: local1) == ["episode:1"])
        let localRequest = resolver.makeLocalRequest(local1, startPosition: 0)
        // Online, the local request does not pre-bake a local-only queue:
        // the Next Up lookup resolves E2 from the full season even though only
        // E1 and E3 are downloaded.
        #expect(localRequest.queue == ["episode:1"])
        let loader = PlayingNextLoader(reader: resolver.playingNextReader(for: localRequest))
        let next = await loader.load(request: localRequest, scope: localRequest.scope)
        #expect(next?.item.id == "episode:2")
        #expect(next?.isEpisode == true)
        #expect(next?.item.title == "Episode 2")
    }

    @Test
    func automaticNextEpisodeUsesTheLocalCopyAndFailsGracefullyWhenUnavailable() async throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1)
        try seedEpisodeDownload(harness, number: 3)
        let client = SourceAgnosticPlaybackClient(watchByItem: [
            "episode:3": try episodeWatch(id: "episode:3", number: 3)
        ])
        harness.controller.playback.playbackStartClient = client
        harness.controller.playbackCapabilityProbe = PlaybackStartingTests.probe
        harness.controller.interruption.isInterrupted = true
        var started: [PlaybackRequest] = []
        harness.controller.offlinePlaybackStartHandler = { started.append($0) }

        // Automatic continuation resolves its own source: the downloaded next
        // episode starts locally at 0 without a server read or resume prompt.
        harness.controller.handleEndOfMedia(.playNext("episode:3", remainingQueue: ["episode:3"]))
        await waitUntil { started.count == 1 }
        #expect(started.first?.isOfflinePlayback == true)
        #expect(started.first?.itemID == "episode:3")
        #expect(started.first?.startRequest.startPositionSeconds == 0)
        #expect(client.watchItems.isEmpty)

        // A missing next episode offline reports failure without disturbing
        // the current playback or starting another request.
        harness.controller.handleEndOfMedia(.playNext("episode:2", remainingQueue: ["episode:2"]))
        await waitUntil { harness.log.names(WebBridgeEvents.playbackFailure).count == 1 }
        #expect(started.count == 1)
        #expect(client.watchItems.isEmpty)
    }

    @Test
    func offlineBuilderCarriesCachedContinuationPromptsAndQueue() throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1)
        try seedEpisodeDownload(harness, number: 3)
        let effective = EffectiveSettings(items: [
            EffectiveSettingValue(
                key: "playback.auto_play_next", value: .bool(false), source: "profile", scope: nil),
            EffectiveSettingValue(
                key: "playback.next_up_enabled", value: .bool(false), source: "profile", scope: nil),
            EffectiveSettingValue(
                key: "playback.next_up_prompt_seconds", value: .number(0), source: "profile", scope: nil),
            EffectiveSettingValue(
                key: "player.video_skip_back_seconds", value: .number(15), source: "profile", scope: nil),
            EffectiveSettingValue(
                key: "player.video_skip_forward_seconds", value: .number(45), source: "profile", scope: nil),
            EffectiveSettingValue(
                key: "ui.time_format", value: .string("24h"), source: "profile", scope: nil)
        ])
        let preferences = OfflinePlaybackPreferences.from(effective)
        #expect(preferences.autoPlayNext == false)
        #expect(preferences.playbackPrompts.nextUpEnabled == false)
        #expect(preferences.playbackPrompts.nextUpPromptSeconds == 0)
        #expect(preferences.skipIntervals.backSeconds == 15)
        #expect(preferences.skipIntervals.forwardSeconds == 45)
        #expect(preferences.playerTimeFormat == .twentyFourHour)
        harness.controller.playbackSourceResolver.preferencesStore.save(
            preferences, serverURL: harness.baseURL.absoluteString, profileID: "p1")

        harness.controller.interruption.isInterrupted = true
        let resolver = harness.controller.playbackSourceResolver
        let local1 = try #require(resolver.localDownload(forItemID: "episode:1"))
        let request = resolver.makeLocalRequest(local1, startPosition: 0)
        #expect(request.queue == ["episode:1", "episode:3"])
        #expect(request.autoPlayNext == preferences.autoPlayNext)
        #expect(request.prompts == preferences.playbackPrompts)
        #expect(request.skipIntervals == preferences.skipIntervals)
        #expect(request.timeFormat == preferences.playerTimeFormat)
    }

    @Test
    func offlineSeriesCardResolvesALocalInProgressEpisodeWithoutTheServer() async throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1)
        try seedEpisodeDownload(harness, number: 3, progressMilliseconds: 42_000)
        let client = SourceAgnosticPlaybackClient(watchByItem: [:])
        harness.controller.playback.playbackStartClient = client
        harness.controller.interruption.isInterrupted = true
        var started: [PlaybackRequest] = []
        harness.controller.offlinePlaybackStartHandler = { started.append($0) }

        try await harness.controller.handleStartSeries(["seriesID": .string("series:show")])
        await waitUntil { harness.log.names(WebBridgeEvents.resume).count == 1 }
        let prompt = try #require(harness.controller.resumePrompt)
        #expect(prompt.itemID == "episode:3")
        #expect(prompt.offlineDownloadID == "dl-ep3")
        #expect(prompt.position == 42)
        #expect(client.watchItems.isEmpty)

        try await harness.controller.handleAnswerResume([
            "itemID": .string("episode:3"), "resume": .bool(true)
        ])
        await waitUntil { started.count == 1 }
        #expect(started.first?.isOfflinePlayback == true)
        #expect(started.first?.itemID == "episode:3")
        #expect(started.first?.startRequest.startPositionSeconds == 42)
        #expect(client.watchItems.isEmpty)
    }

    @Test
    func offlineStageLoadsLocalEpisodeNavigationWithoutTheServer() async throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1)
        try seedEpisodeDownload(harness, number: 3)
        let client = SourceAgnosticPlaybackClient(watchByItem: [:])
        harness.controller.playback.playbackStartClient = client
        harness.controller.interruption.isInterrupted = true
        let resolver = harness.controller.playbackSourceResolver
        let local1 = try #require(resolver.localDownload(forItemID: "episode:1"))
        let localRequest = resolver.makeLocalRequest(local1, startPosition: 0)
        let navigation = await resolver.episodeNavigation(for: localRequest)
        let model = PlayerModel(title: "Episode 1", subtitle: nil)
        model.update(episodeNavigation: navigation)
        #expect(model.previousEpisode == nil)
        #expect(model.nextEpisode?.id == "episode:3")
        #expect(model.canGoToNextEpisode)
        #expect(!model.canGoToPreviousEpisode)
        #expect(client.watchItems.isEmpty)
    }
}
