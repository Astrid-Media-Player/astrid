//
//  PlaybackResolverSeasonTests.swift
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

struct PlaybackResolverSeasonTests {

    // MARK: - 7. Season partially watched while another season has progress

    @Test
    func aSeasonResumesItsOwnIncompleteEpisodeNotAnotherSeasons() {
        let episodes = [
            // Season 1 has a part-way episode.
            Self.episode("s1e1", season: 1, number: 1, played: true),
            Self.episode("s1e2", season: 1, number: 2, position: 600, duration: 2700),
            // Season 2 has a more recently watched incomplete episode.
            Self.episode("s2e1", season: 2, number: 1, position: 1200, duration: 2700,
                         activity: Date(timeIntervalSince1970: 5_000)),
            Self.episode("s2e2", season: 2, number: 2)
        ]
        let seasonOne = PlaybackResolver.resolve(
            selected: .season(seriesID: "s", seasonNumber: 1), episodes: episodes)
        #expect(seasonOne.plan?.targetEpisodeID == "s1e2")
        #expect(seasonOne.plan?.start == .resume(atPosition: 600))
        #expect(seasonOne.plan?.label == .resume)
        // The season's queue never spills into another season.
        #expect(seasonOne.plan?.queue == ["s1e2"])

        let seasonTwo = PlaybackResolver.resolve(
            selected: .season(seriesID: "s", seasonNumber: 2), episodes: episodes)
        #expect(seasonTwo.plan?.targetEpisodeID == "s2e1")
        #expect(seasonTwo.plan?.start == .resume(atPosition: 1200))

        // A season with no incomplete episode continues with its next
        // unwatched episode from another season's progress.
        let seasonTwoNext = PlaybackResolver.resolve(
            selected: .season(seriesID: "s", seasonNumber: 2),
            episodes: [
                Self.episode("s1e1", season: 1, number: 1, position: 600, duration: 2700),
                Self.episode("s2e1", season: 2, number: 1, played: true),
                Self.episode("s2e2", season: 2, number: 2)
            ])
        #expect(seasonTwoNext.plan?.targetEpisodeID == "s2e2")
        #expect(seasonTwoNext.plan?.start == .fromBeginning)
        #expect(seasonTwoNext.plan?.label == .continueEpisode("S2 E2"))
    }

    @Test
    func aFullyWatchedSeasonPlaysFromItsFirstEpisode() {
        let episodes = [
            Self.episode("s1e1", season: 1, number: 1, played: true),
            Self.episode("s1e2", season: 1, number: 2, played: true),
            Self.episode("s2e1", season: 2, number: 1, position: 600, duration: 2700)
        ]
        let resolution = PlaybackResolver.resolve(
            selected: .season(seriesID: "s", seasonNumber: 1),
            episodes: episodes,
            seasons: [PlaybackSeasonCandidate(seasonNumber: 1, isPlayed: true)])
        #expect(resolution.plan?.targetEpisodeID == "s1e1")
        #expect(resolution.plan?.start == .fromBeginning)
        #expect(resolution.plan?.label == .playFromEpisodeOne)
        #expect(resolution.plan?.queue == ["s1e1", "s1e2"])
    }

    // MARK: - 8. Explicitly playing a completed episode

    @Test
    func explicitlyPlayingACompletedEpisodeStartsItFromTheBeginning() {
        let episodes = [
            Self.episode("e1", season: 1, number: 1, played: true, position: 2600, duration: 2700),
            Self.episode("e2", season: 1, number: 2, position: 600, duration: 2700)
        ]
        let resolution = PlaybackResolver.resolve(
            selected: .episode(itemID: "e1"),
            episodes: episodes,
            intent: .playSelectedEpisode("e1"))
        guard case .play(let plan) = resolution else {
            Issue.record("Expected a plan, got \(resolution)")
            return
        }
        #expect(plan.targetEpisodeID == "e1")
        #expect(plan.start == .fromBeginning)
        #expect(plan.start.startPositionSeconds == 0)
        #expect(!plan.resumesSession)
        #expect(plan.action == .playEpisode)
        #expect(plan.label == .playEpisodeCode("S1 E1"))
    }

    // MARK: - 9. Explicitly playing an episode different from the suggestion

    @Test
    func explicitlyPlayingAnotherEpisodeIsNeverRedirected() {
        let episodes = [
            Self.episode("e1", season: 1, number: 1, position: 600, duration: 2700),
            Self.episode("e2", season: 1, number: 2),
            Self.episode("e3", season: 1, number: 3, played: true)
        ]
        // The series would resume e1, but the viewer chose e2.
        let chosen = PlaybackResolver.resolve(
            selected: .episode(itemID: "e2"),
            episodes: episodes,
            intent: .playSelectedEpisode("e2"))
        #expect(chosen.plan?.targetEpisodeID == "e2")
        #expect(chosen.plan?.start == .fromBeginning)
        #expect(chosen.plan?.label == .playEpisodeCode("S1 E2"))
        // The queue still starts with the chosen episode, not the suggestion.
        #expect(chosen.plan?.queue.first == "e2")

        // Choosing another incomplete episode resumes that one, not e1.
        let otherIncomplete = PlaybackResolver.resolve(
            selected: .episode(itemID: "e2"),
            episodes: [
                Self.episode("e1", season: 1, number: 1, position: 600, duration: 2700),
                Self.episode("e2", season: 1, number: 2, position: 1200, duration: 2700)
            ],
            intent: .playSelectedEpisode("e2"))
        #expect(otherIncomplete.plan?.targetEpisodeID == "e2")
        #expect(otherIncomplete.plan?.start == .resume(atPosition: 1200))
    }

    // MARK: - 10. Specials and unusual ordering

    @Test
    func specialsSortFirstButAFreshSeriesStartsAtSeasonOneEpisodeOne() {
        // The server returns episodes out of order; the resolver sorts them.
        let episodes = [
            Self.episode("s2e1", season: 2, number: 1),
            Self.episode("special-1", season: 0, number: 1),
            Self.episode("s1e2", season: 1, number: 2),
            Self.episode("s1e1", season: 1, number: 1)
        ]
        let ordered = PlaybackResolver.canonicalOrder(episodes).map(\.id)
        #expect(ordered == ["special-1", "s1e1", "s1e2", "s2e1"])

        let fresh = PlaybackResolver.resolve(
            selected: .series(itemID: "s"), episodes: episodes)
        #expect(fresh.plan?.targetEpisodeID == "s1e1")
        #expect(fresh.plan?.label == .playFromEpisodeOne)
        #expect(fresh.plan?.queue == ["s1e1", "s1e2", "s2e1"])

        // An unwatched Special does not interrupt the regular watch.
        let regular = PlaybackResolver.resolve(
            selected: .series(itemID: "s"),
            episodes: [
                Self.episode("s1e1", season: 0, number: 1),
                Self.episode("s2e1", season: 1, number: 1, played: true),
                Self.episode("s2e2", season: 1, number: 2)
            ])
        #expect(regular.plan?.targetEpisodeID == "s2e2")
        #expect(regular.plan?.label == .continueEpisode("S1 E2"))

        // Finishing a regular episode never continues into Specials.
        let next = PlaybackResolver.resolve(
            selected: .series(itemID: "s"),
            episodes: [
                Self.episode("special-1", season: 0, number: 1),
                Self.episode("s1e1", season: 1, number: 1)
            ],
            intent: .continueAfterEpisode("s1e1"))
        #expect(next == .unavailable(.noNextEpisode))

        // Finishing the last Special continues into S1E1.
        let afterSpecial = PlaybackResolver.resolve(
            selected: .series(itemID: "s"),
            episodes: [
                Self.episode("special-1", season: 0, number: 1),
                Self.episode("s1e1", season: 1, number: 1)
            ],
            intent: .continueAfterEpisode("special-1"))
        #expect(afterSpecial.plan?.targetEpisodeID == "s1e1")
        #expect(afterSpecial.plan?.start == .fromBeginning)
    }

    /// A series with only specials starts at the first special.
    @Test
    func aSpecialsOnlySeriesStartsAtItsFirstEpisode() {
        let resolution = PlaybackResolver.resolve(
            selected: .series(itemID: "s"),
            episodes: [Self.episode("special-1", season: 0, number: 1)])
        #expect(resolution.plan?.targetEpisodeID == "special-1")
        #expect(resolution.plan?.label == .playFromEpisodeOne)
    }

    /// Unusual metadata: a missing/unknown numbering gap (e.g. E1 then E3) or
    /// a series that starts at a season number other than 1 still orders by
    /// the canonical numbers and starts at its first available episode.
    @Test
    func numberingGapsAndLaterStartingSeasonsStillOrderCanonically() {
        let episodes = [
            Self.episode("s3e2", season: 3, number: 2),
            Self.episode("s3e1", season: 3, number: 1),
            Self.episode("s3e4", season: 3, number: 4)
        ]
        let resolution = PlaybackResolver.resolve(
            selected: .series(itemID: "s"), episodes: episodes)
        #expect(resolution.plan?.targetEpisodeID == "s3e1")
        #expect(resolution.plan?.queue == ["s3e1", "s3e2", "s3e4"])
    }

    // MARK: - Helpers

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
