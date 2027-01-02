//
//  PlayingNextTests.swift
//  AstridTests
//
//  The playing-next system's pure rules: when the announcement triggers, who
//  comes next (the series' next unplayed episode, or the profile's in-progress
//  item), and how the card's model state behaves.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

// MARK: - Trigger

struct PlayingNextTriggerTests {
    /// `playback.next_up_prompt_seconds` is how many seconds before the end
    /// of the file the card's window starts; the default is 30 s.
    @Test
    func thePromptWindowIsTheConfiguredSecondsBeforeTheEnd() {
        let duration = 30.0 * 60
        let prompt: Double = 30
        #expect(PlayingNextTrigger.promptStart(duration: duration, promptSeconds: prompt) == duration - 30)
        #expect(!PlayingNextTrigger.isInWindow(
            position: duration - 31, duration: duration, promptSeconds: prompt))
        #expect(!PlayingNextTrigger.isInWindow(
            position: duration - 30.5, duration: duration, promptSeconds: prompt))
        #expect(PlayingNextTrigger.isInWindow(
            position: duration - 30, duration: duration, promptSeconds: prompt))
        #expect(PlayingNextTrigger.isInWindow(
            position: duration - 1, duration: duration, promptSeconds: prompt))
    }

    @Test
    func theProfileLeadSetsWhenTheCardOpens() {
        let duration = 45.0 * 60
        // A profile that chose a 120 s lead opens the card earlier.
        #expect(PlayingNextTrigger.isInWindow(
            position: duration - 120, duration: duration, promptSeconds: 120))
        // And a shorter lead (10 s) does not open it at 120 s out.
        #expect(!PlayingNextTrigger.isInWindow(
            position: duration - 120, duration: duration, promptSeconds: 10))
    }

    /// `0` is "At end": there is no window before the end — the card opens
    /// when playback ends instead.
    @Test
    func zeroSecondsHasNoWindowBeforeTheEnd() {
        let duration = 30.0 * 60
        #expect(!PlayingNextTrigger.isInWindow(
            position: duration - 0.5, duration: duration, promptSeconds: 0))
        #expect(PlayingNextTrigger.promptStart(duration: duration, promptSeconds: 0) == duration)
    }

    /// A position at or past the end is out of the window (the end of the
    /// file opens the card separately).
    @Test
    func theEndItselfIsNotInsideTheWindow() {
        let duration = 30.0 * 60
        #expect(!PlayingNextTrigger.isInWindow(
            position: duration, duration: duration, promptSeconds: 30))
        #expect(!PlayingNextTrigger.isInWindow(
            position: duration + 5, duration: duration, promptSeconds: 30))
    }

    @Test
    func anUnknownOrInvalidRuntimeNeverTriggers() {
        #expect(!PlayingNextTrigger.isInWindow(position: 0, duration: 0, promptSeconds: 30))
        #expect(!PlayingNextTrigger.isInWindow(position: 0, duration: .nan, promptSeconds: 30))
    }
}

// MARK: - Next episode

struct PlayingNextPlannerTests {
    @Test
    func theNextUnplayedEpisodeFollowsThePlayingOne() throws {
        let episodes = [
            try Self.episode("ep:1", season: 1, number: 1, played: true),
            try Self.episode("ep:2", season: 1, number: 2, played: false),
            try Self.episode("ep:3", season: 1, number: 3, played: false)
        ]
        let next = PlayingNextPlanner.nextEpisode(after: "ep:1", episodes: episodes)
        #expect(next?.id == "ep:2")
    }

    @Test
    func playedEpisodesInBetweenStillPlay() throws {
        let episodes = [
            try Self.episode("ep:1", season: 1, number: 1, played: false),
            try Self.episode("ep:2", season: 1, number: 2, played: true),
            try Self.episode("ep:3", season: 1, number: 3, played: false)
        ]
        #expect(PlayingNextPlanner.nextEpisode(after: "ep:1", episodes: episodes)?.id == "ep:2")
    }

    @Test
    func theLastEpisodeHasNoNextEpisode() throws {
        let episodes = [
            try Self.episode("ep:1", season: 1, number: 1, played: false),
            try Self.episode("ep:2", season: 1, number: 2, played: false)
        ]
        #expect(PlayingNextPlanner.nextEpisode(after: "ep:2", episodes: episodes) == nil)
    }

    @Test
    func theCurrentEpisodeIsMatchedByItsResolvedRow() throws {
        let episodes = [
            try Self.episode("ep:1", season: 1, number: 1, played: true),
            try Self.episode("ep:2", season: 1, number: 2, played: false)
        ]
        let next = PlayingNextPlanner.nextEpisode(after: "ep:1", episodes: episodes)
        let item = PlayingNextPlanner.resolveItem(
            episodeID: next?.id ?? "", episodes: episodes, isEpisode: true)
        #expect(item.id == "ep:2")
        #expect(item.seasonNumber == 1)
        #expect(item.episodeNumber == 2)
        #expect(item.numbering == "S1 E2")
    }

    @Test
    func theResolvedItemCarriesTheListingsFacts() throws {
        let json = """
        {"content_id":"ep:2","season_number":2,"episode_number":5,"title":"Trojan's Horse",
         "overview":"A new department.","runtime":48,"air_date":"2025-02-07",
         "still_url":"https://example.invalid/still.jpg"}
        """
        let summary = try JSONDecoder().decode(EpisodeSummary.self, from: Data(json.utf8))
        let item = PlayingNextPlanner.resolveItem(
            episodeID: summary.id, episodes: [summary], isEpisode: true)
        #expect(item.title == "Trojan's Horse")
        #expect(item.stillURL?.absoluteString == "https://example.invalid/still.jpg")
        #expect(item.overview == "A new department.")
        #expect(item.runtimeSeconds == 48.0 * 60)
        #expect(item.numbering == "S2 E5")
    }

    @Test
    func anEpisodeMissingFromTheListingFallsBackToItsId() {
        let item = PlayingNextPlanner.resolveItem(
            episodeID: "ep:unknown", episodes: [], isEpisode: true)
        #expect(item.id == "ep:unknown")
        #expect(item.title.isEmpty)
        #expect(item.stillURL == nil)
    }

    private static func episode(
        _ id: String, season: Int, number: Int, played: Bool, ended: Int? = nil
    ) throws -> EpisodeSummary {
        let end = ended.map { ",\"episode_number_end\":\($0)" } ?? ""
        let json = """
        {"content_id":"\(id)","season_number":\(season),"episode_number":\(number)\(end),
         "files":[{"file_id":"f","hdr":false,"file_size":1024}],
         "title":"Episode \(number)","overview":"","runtime":42,"air_date":"",
         "user_data":{"played":\(played),"is_in_progress":false}}
        """
        return try JSONDecoder().decode(EpisodeSummary.self, from: Data(json.utf8))
    }
}

// MARK: - Next from progress

struct PlayingNextProgressTests {
    @Test
    func theFirstMeaningfulInProgressEntryIsNext() throws {
        let entries = [
            try Self.entry("movie:a", position: 100, duration: 1000), // the item playing now
            try Self.entry("movie:b", position: 0, duration: 1000), // finished: not a resume point
            try Self.entry("movie:c", position: 500, duration: 1000),
            try Self.entry("movie:d", position: 700, duration: 1000)
        ]
        let next = PlayingNextPlanner.nextFromProgress(entries: entries, excluding: "movie:a")
        #expect(next?.mediaItemID == "movie:c")
    }

    @Test
    func completedEntriesAreNeverNext() throws {
        let json = """
        {"items":[
          {"media_item_id":"movie:a","position_seconds":500,"duration_seconds":1000,
           "completed":true,"updated_at":"2026-01-02T03:04:05.000Z"},
          {"media_item_id":"movie:b","position_seconds":500,"duration_seconds":1000,
           "completed":false,"updated_at":"2026-01-02T03:04:05.000Z"}
        ]}
        """
        let entries = try JSONDecoder().decode(ProgressCollection.self, from: Data(json.utf8)).items
        let next = PlayingNextPlanner.nextFromProgress(entries: entries, excluding: "movie:x")
        #expect(next?.mediaItemID == "movie:b")
    }

    @Test
    func noInProgressItemMeansNothingIsNext() throws {
        let entries = [
            try Self.entry("movie:a", position: 999, duration: 1000),
            try Self.entry("movie:b", position: 5, duration: 1000)
        ]
        #expect(PlayingNextPlanner.nextFromProgress(entries: entries, excluding: "movie:x") == nil)
    }

    private static func entry(_ id: String, position: Double, duration: Double) throws -> ProgressEntry {
        let json = """
        {"media_item_id":"\(id)","position_seconds":\(position),"duration_seconds":\(duration),
         "completed":false,"updated_at":"2026-01-02T03:04:05.000Z"}
        """
        return try JSONDecoder().decode(ProgressEntry.self, from: Data(json.utf8))
    }
}

// MARK: - Model state

@MainActor
struct PlayerPlayingNextModelTests {
    private static let next = PlayingNextItem(
        id: "ep:2", title: "Next", seasonNumber: 1, episodeNumber: 2,
        episodeNumberEnd: nil, stillURL: nil, overview: "", runtimeSeconds: 2400,
        isEpisode: true)

    @Test
    func theCardNeedsAResolvedNextItem() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.showPlayingNext()
        #expect(!model.showsPlayingNext)
        model.update(playingNext: Self.next)
        model.showPlayingNext()
        #expect(model.showsPlayingNext)
    }

    @Test
    func clearingTheNextItemTakesTheCardDown() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(playingNext: Self.next)
        model.showPlayingNext()
        #expect(model.showsPlayingNext)
        model.update(playingNext: nil)
        #expect(!model.showsPlayingNext)
    }

    /// Dismissing the card latches for the announced item: crossing the
    /// trigger again does not raise it. A different next item clears the latch.
    @Test
    func dismissingTheCardHoldsUntilADifferentItemIsAnnounced() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(playingNext: Self.next)
        model.showPlayingNext()
        #expect(model.showsPlayingNext)
        model.dismissPlayingNext()
        #expect(!model.showsPlayingNext)
        #expect(model.isPlayingNextDismissed)
        model.showPlayingNext()
        #expect(!model.showsPlayingNext)
        let second = PlayingNextItem(
            id: "ep:3", title: "After", seasonNumber: 1, episodeNumber: 3,
            episodeNumberEnd: nil, stillURL: nil, overview: "", runtimeSeconds: 2400,
            isEpisode: true)
        model.update(playingNext: second)
        #expect(!model.isPlayingNextDismissed)
        model.showPlayingNext()
        #expect(model.showsPlayingNext)
    }

    @Test
    func repeatedPlayNowActivationStartsOnceAndHidesTheCard() {
        let model = PlayerModel(title: "T", subtitle: nil, nowPlayingSeriesTitle: "Severance")
        var played = 0
        model.onPlayNext = { played += 1 }
        model.update(playingNext: Self.next)
        model.showPlayingNext()
        model.playNext()
        model.playNext()
        #expect(played == 1)
        #expect(!model.showsPlayingNext)
        #expect(model.playingNextSeriesTitle == "Severance")
    }

    @Test
    func stoppingPlaybackForwardsTheStopIntent() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var stops = 0
        model.onStop = { stops += 1 }
        model.stopPlayback()
        #expect(stops == 1)
    }

    @Test
    func noticeActionsForwardTheirIntents() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var primary = 0
        var secondary = 0
        model.onNoticeAction = { primary += 1 }
        model.onNoticeSecondaryAction = { secondary += 1 }
        model.performNoticeAction()
        model.performNoticeSecondaryAction()
        #expect(primary == 1)
        #expect(secondary == 1)
    }
}

// MARK: - End of media and settings

struct PlayingNextSettingsTests {
    private static func decide(
        queue: [String],
        autoPlayNext: Bool = true,
        prompts: PlaybackPromptSettings = .standard,
        dismissed: Bool = false
    ) -> EndOfMediaAction {
        EndOfMediaAction.decide(
            itemID: "ep:1", queue: queue, autoPlayNext: autoPlayNext,
            prompts: prompts, playingNextDismissed: dismissed)
    }

    @Test
    func endOfMediaContinuesWhenAutoPlayNextAndNextUpAreOn() {
        #expect(Self.decide(queue: ["ep:1", "ep:2"])
            == .playNext("ep:2", remainingQueue: ["ep:2"]))
    }

    /// `playback.next_up_enabled` false turns automatic advance off even when
    /// `playback.auto_play_next` is on: the player leaves to the title page.
    @Test
    func nextUpOffLeavesToTheTitleEvenWithAutoPlayNextOn() {
        #expect(Self.decide(queue: ["ep:1", "ep:2"],
                            prompts: PlaybackPromptSettings(nextUpEnabled: false))
            == .returnToTitle(itemID: "ep:1"))
    }

    @Test
    func aDismissedCardLeavesToTheTitleAtTheEnd() {
        #expect(Self.decide(queue: ["ep:1", "ep:2"], dismissed: true)
            == .returnToTitle(itemID: "ep:1"))
    }

    @MainActor
    @Test
    func dismissedEpisodeOpensItsDetailsWhenPlaybackEnds() throws {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        defer { controller.stop() }
        var destinations: [WebJSON] = []
        controller.emit = { event, payload in
            if event == WebBridgeEvents.navigation, let payload { destinations.append(payload) }
        }
        let model = PlayerModel(title: "Episode", subtitle: nil)
        model.onEnded = {
            controller.handleEndOfMedia(Self.decide(
                queue: ["ep:1", "ep:2"], dismissed: model.isPlayingNextDismissed))
        }
        defer { model.onEnded = {} }
        model.dismissPlayingNext()
        #expect(destinations.isEmpty)
        model.onEnded()
        let expected = try WebJSON.encode(WebNavigation(itemID: "ep:1"))
        #expect(destinations == [expected])
    }

    @MainActor
    @Test
    func dismissAfterTheEndReleasesStillWatchingOnce() {
        let model = PlayerModel(title: "Episode", subtitle: nil)
        model.hasAutomaticContinuation = true
        model.stillWatching = StillWatching(automaticStarts: 3, threshold: 3)
        model.update(stage: .ended)
        #expect(model.asksStillWatching)
        var ends = 0
        model.onEnded = { ends += 1 }
        model.dismissPlayingNext()
        model.dismissPlayingNext()
        #expect(!model.asksStillWatching)
        #expect(ends == 1)
    }

    @Test
    func autoPlayNextOffLeavesToTheTitle() {
        #expect(Self.decide(queue: ["ep:1", "ep:2"], autoPlayNext: false)
            == .returnToTitle(itemID: "ep:1"))
    }

    @Test
    func noNextItemLeavesToTheTitle() {
        #expect(Self.decide(queue: ["ep:1"]) == .returnToTitle(itemID: "ep:1"))
    }

    /// The prompt seconds are read from `playback.next_up_prompt_seconds`,
    /// clamped to the contract's 0..120 range, default 30.
    @Test
    func promptSettingsReadTheEffectiveValues() {
        let effective = EffectiveSettings(items: [
            EffectiveSettingValue(key: "playback.next_up_enabled", value: .bool(false),
                                  source: "profile", scope: "profile"),
            EffectiveSettingValue(key: "playback.next_up_prompt_seconds", value: .number(45),
                                  source: "profile", scope: "profile"),
            EffectiveSettingValue(key: "playback.buffering_quality_mode", value: .string("ask"),
                                  source: "profile", scope: "profile")
        ])
        let prompts = effective.playbackPrompts
        #expect(prompts.nextUpEnabled == false)
        #expect(prompts.nextUpPromptSeconds == 45)
        #expect(prompts.bufferingQualityMode == .ask)
    }

    @Test
    func promptSettingsDefaultWhenUnsetAndClampToTheContractRange() {
        #expect(EffectiveSettings(items: []).playbackPrompts
            == PlaybackPromptSettings(nextUpEnabled: true, nextUpPromptSeconds: 30,
                                      bufferingQualityMode: .always))
        let tooLong = EffectiveSettings(items: [
            EffectiveSettingValue(key: "playback.next_up_prompt_seconds", value: .number(999),
                                  source: "profile", scope: "profile")
        ])
        #expect(tooLong.playbackPrompts.nextUpPromptSeconds == 120)
        let negative = EffectiveSettings(items: [
            EffectiveSettingValue(key: "playback.next_up_prompt_seconds", value: .number(-4),
                                  source: "profile", scope: "profile")
        ])
        #expect(negative.playbackPrompts.nextUpPromptSeconds == 0)
    }
}

@MainActor
struct StillWatchingTests {
    @Test
    func onlyAnUnattendedAutomaticContinuationWaitsForConfirmation() {
        let model = PlayerModel(title: "Episode", subtitle: nil)
        model.stillWatching = StillWatching(automaticStarts: 2, threshold: 3)
        model.hasAutomaticContinuation = true
        #expect(!model.asksStillWatching)
        model.stillWatching.automaticStarts += 1
        #expect(model.asksStillWatching)
        model.stillWatching.threshold = 0
        #expect(!model.asksStillWatching)
        model.stillWatching.threshold = 1
        #expect(model.asksStillWatching)
        model.hasAutomaticContinuation = false
        #expect(!model.asksStillWatching)
        model.hasAutomaticContinuation = true
        model.dismissPlayingNext()
        #expect(!model.asksStillWatching)
    }

    @Test
    func thresholdUsesTheLocalSettingsContract() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = WebPreferenceItem.stillWatching(defaults: defaults)
        #expect(initial.value == .number(3))
        #expect(!initial.isSet)
        #expect(initial.writeScope == "client_local")
        #expect(initial.options.map(\.value) == (0...20).map(String.init))
        for count in [0, 1, 20] {
            defaults.set(count, forKey: StillWatching.key)
            let saved = WebPreferenceItem.stillWatching(defaults: defaults)
            #expect(saved.isSet)
            #expect(saved.value == .number(Double(count)))
        }
        for invalid in [-1.0, 0.5, 21.0] {
            defaults.set(invalid, forKey: StillWatching.key)
            #expect(WebPreferenceItem.stillWatching(defaults: defaults) == initial)
        }
    }
}
