//
//  PlaybackResolverTests.swift
//  AstridTests
//
//  The shared playback resolver: which episode series, season and episode
//  Play chooses, where it starts, what the queue holds and what the button
//  says. A series, a season and an episode row all go through this one rule,
//  following the official Silo Apple client.
//

import Foundation
import Testing

@testable import Astrid

struct PlaybackResolverTests {

    // MARK: - 1. Entire series marked watched

    @Test
    func aWatchedSeriesIgnoresStaleFirstViewingProgress() {
        let episodes = [
            Self.episode("s1e1", season: 1, number: 1),
            // An old incomplete episode from before the series was marked
            // watched must not be resumed.
            Self.episode("s1e2", season: 1, number: 2, position: 900, duration: 2700),
            Self.episode("s1e3", season: 1, number: 3, played: true)
        ]
        let resolution = PlaybackResolver.resolve(
            selected: .series(itemID: "series-1"),
            episodes: episodes,
            seriesWatched: true)
        guard case .play(let plan) = resolution else {
            Issue.record("Expected a rewatch plan, got \(resolution)")
            return
        }
        #expect(plan.targetEpisodeID == "s1e1")
        #expect(plan.start == .fromBeginning)
        #expect(plan.start.startPositionSeconds == 0)
        #expect(!plan.resumesSession)
        #expect(plan.action == .startFromFirst)
        #expect(plan.label == .playFromEpisodeOne)
        #expect(plan.label.title == "Play from episode 1")
        #expect(plan.queue.first == "s1e1")
    }

    // MARK: - 2. Brand-new series with no playback history

    @Test
    func aBrandNewSeriesPlaysFromEpisodeOne() {
        let episodes = [
            Self.episode("s1e1", season: 1, number: 1),
            Self.episode("s1e2", season: 1, number: 2)
        ]
        let resolution = PlaybackResolver.resolve(
            selected: .series(itemID: "series-1"), episodes: episodes)
        guard case .play(let plan) = resolution else {
            Issue.record("Expected a plan, got \(resolution)")
            return
        }
        #expect(plan.targetEpisodeID == "s1e1")
        #expect(plan.start == .fromBeginning)
        #expect(plan.label == .playFromEpisodeOne)
        #expect(plan.label.title == "Play from episode 1")
        #expect(!plan.resumesSession)
        #expect(plan.queue == ["s1e1", "s1e2"])
    }

    // MARK: - 3. Partially watched first episode

    @Test
    func aPartiallyWatchedEpisodeIsResumedAtItsSavedPosition() {
        let episodes = [
            Self.episode("s1e1", season: 1, number: 1, position: 754.5, duration: 2700),
            Self.episode("s1e2", season: 1, number: 2)
        ]
        let resolution = PlaybackResolver.resolve(
            selected: .series(itemID: "series-1"), episodes: episodes)
        guard case .play(let plan) = resolution else {
            Issue.record("Expected a plan, got \(resolution)")
            return
        }
        #expect(plan.targetEpisodeID == "s1e1")
        #expect(plan.start == .resume(atPosition: 754.5))
        #expect(plan.start.startPositionSeconds == 754.5)
        #expect(plan.resumesSession)
        #expect(plan.action == .resume)
        #expect(plan.label == .resume)
        #expect(plan.label.title == "Resume")
        #expect(plan.queue == ["s1e1", "s1e2"])
    }

    /// A position inside the start grace or end guard is not a resume point:
    /// the episode counts as unwatched or finished, never resumed.
    @Test
    func aBriefStartOrNearEndPositionNeverResumes() {
        let brief = PlaybackResolver.resolve(
            selected: .series(itemID: "s"),
            episodes: [Self.episode("e1", season: 1, number: 1, position: 30, duration: 2700)])
        #expect(brief.plan?.start == .fromBeginning)
        #expect(brief.plan?.label == .playFromEpisodeOne)

        let nearEnd = PlaybackResolver.resolve(
            selected: .series(itemID: "s"),
            episodes: [
                Self.episode("e1", season: 1, number: 1, played: true),
                Self.episode("e2", season: 1, number: 2, position: 2698, duration: 2700)
            ])
        // e2 is not resumable (within 5 s of the end, not marked played) and
        // is not played, so it is the next unwatched episode, from the start.
        #expect(nearEnd.plan?.targetEpisodeID == "e2")
        #expect(nearEnd.plan?.start == .fromBeginning)
    }

    // MARK: - 4. Previous episode completed, next episode unwatched

    @Test
    func afterACompletedEpisodePlayContinuesWithTheNextUnwatched() {
        let episodes = [
            Self.episode("e1", season: 1, number: 1, played: true, position: 0, duration: 2700),
            Self.episode("e2", season: 1, number: 2),
            Self.episode("e3", season: 1, number: 3)
        ]
        let resolution = PlaybackResolver.resolve(
            selected: .series(itemID: "series-1"), episodes: episodes)
        guard case .play(let plan) = resolution else {
            Issue.record("Expected a plan, got \(resolution)")
            return
        }
        #expect(plan.targetEpisodeID == "e2")
        #expect(plan.start == .fromBeginning)
        #expect(plan.label == .continueEpisode("S1 E2"))
        #expect(plan.label.title == "Continue S1 E2")
        #expect(!plan.resumesSession)
        #expect(plan.action == .continueNext)
        #expect(plan.queue == ["e2", "e3"])
    }

    @Test
    func aPreviousCompletionDoesNotHideARewatch() {
        let episodes = [
            Self.episode("e1", season: 1, number: 1, played: true),
            Self.episode("e2", season: 1, number: 2, played: true, position: 650, duration: 2700),
            Self.episode("e3", season: 1, number: 3, played: true)
        ]
        let targets: [PlaybackSelectedItem] = [
            .series(itemID: "s"), .season(seriesID: "s", seasonNumber: 1), .episode(itemID: "e2")
        ]
        for target in targets {
            for intent in [PlaybackIntent.automatic, .resume] {
                let plan = PlaybackResolver.resolve(
                    selected: target, episodes: episodes, seriesWatched: true, intent: intent).plan
                #expect(plan?.targetEpisodeID == "e2")
                #expect(plan?.start == .resume(atPosition: 650))
                #expect(plan?.queue == ["e2", "e3"])
            }
            let restart = PlaybackResolver.resolve(
                selected: target, episodes: episodes, seriesWatched: true, intent: .startFromBeginning).plan
            #expect(restart?.targetEpisodeID == (target == .episode(itemID: "e2") ? "e2" : "e1"))
            #expect(restart?.start == .fromBeginning)
        }
        let next = PlaybackResolver.resolve(
            selected: .series(itemID: "s"), episodes: episodes,
            seriesWatched: true, intent: .continueAfterEpisode("e1")).plan
        #expect(next?.targetEpisodeID == "e2")
        #expect(next?.start == .fromBeginning)
    }

    // MARK: - 5. Multiple incomplete episodes

    @Test
    func multipleIncompleteEpisodesResumeTheMostRecentlyWatched() {
        let older = Date(timeIntervalSince1970: 1_000)
        let newer = Date(timeIntervalSince1970: 2_000)
        let episodes = [
            Self.episode("e1", season: 1, number: 1, position: 600, duration: 2700, activity: older),
            Self.episode("e2", season: 1, number: 2, position: 1200, duration: 2700, activity: newer),
            Self.episode("e3", season: 1, number: 3, position: 300, duration: 2700, activity: older)
        ]
        let resolution = PlaybackResolver.resolve(
            selected: .series(itemID: "s"), episodes: episodes)
        #expect(resolution.plan?.targetEpisodeID == "e2")
        #expect(resolution.plan?.start == .resume(atPosition: 1200))
        // Without activity timestamps the canonical order decides.
        let withoutActivity = episodes.map { episode in
            PlaybackEpisodeCandidate(
                id: episode.id, seasonNumber: episode.seasonNumber,
                episodeNumber: episode.episodeNumber, positionSeconds: episode.positionSeconds,
                durationSeconds: episode.durationSeconds)
        }
        let canonical = PlaybackResolver.resolve(
            selected: .series(itemID: "s"), episodes: withoutActivity)
        #expect(canonical.plan?.targetEpisodeID == "e1")
        #expect(canonical.plan?.start == .resume(atPosition: 600))
    }

    // MARK: - 6. All episodes completed

    @Test
    func aSeriesWithEveryEpisodeCompletedPlaysFromEpisodeOne() {
        let episodes = [
            Self.episode("e1", season: 1, number: 1, played: true),
            Self.episode("e2", season: 1, number: 2, played: true)
        ]
        let resolution = PlaybackResolver.resolve(
            selected: .series(itemID: "s"), episodes: episodes)
        guard case .play(let plan) = resolution else {
            Issue.record("Expected a rewatch, got \(resolution)")
            return
        }
        #expect(plan.targetEpisodeID == "e1")
        #expect(plan.start == .fromBeginning)
        #expect(plan.start.startPositionSeconds == 0)
        #expect(plan.label == .playFromEpisodeOne)
        #expect(plan.action == .startFromFirst)
    }

    // MARK: - Helpers

    private static func card(kind: String, id: String) -> CatalogCard {
        CatalogCard(
            id: id, kind: kind, title: "Title", seriesTitle: nil, seriesID: nil,
            year: 2026, overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
            episodeNumber: nil, seasonNumber: nil, userState: nil)
    }

    private static func episode(
        _ id: String,
        season: Int,
        number: Int,
        played: Bool = false,
        position: Double? = nil,
        duration: Double? = nil,
        activity: Date? = nil
    ) -> PlaybackEpisodeCandidate {
        PlaybackEpisodeCandidate(
            id: id, seasonNumber: season, episodeNumber: number,
            isPlayed: played, positionSeconds: position, durationSeconds: duration,
            lastActivity: activity)
    }
}
