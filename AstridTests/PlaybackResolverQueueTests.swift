//
//  PlaybackResolverQueueTests.swift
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

struct PlaybackResolverQueueTests {

    @Test
    func rewatchingEpisodeFourContinuesInOrder() {
        let episodes = (1...6).map { Self.episode("e\($0)", season: 1, number: $0, played: true) }
        let resolution = PlaybackResolver.resolve(selected: .episode(itemID: "e4"), episodes: episodes)
        #expect(resolution.plan?.queue == ["e4", "e5", "e6"])
    }

    @Test
    func continuingIncludesWatchedEpisodesAndCrossesSeasons() {
        let episodes = [
            Self.episode("s1e1", season: 1, number: 1, played: true),
            Self.episode("s1e2", season: 1, number: 2),
            Self.episode("s1e3", season: 1, number: 3, played: true),
            Self.episode("s2e1", season: 2, number: 1)
        ]
        let next = PlaybackResolver.resolve(
            selected: .series(itemID: "s"),
            episodes: episodes,
            intent: .continueAfterEpisode("s1e2"))
        #expect(next.plan?.targetEpisodeID == "s1e3")
        #expect(next.plan?.start == .fromBeginning)
        #expect(next.plan?.queue == ["s1e3", "s2e1"])

        // The end of the last season ends the queue; it never wraps to S1E1.
        let afterLast = PlaybackResolver.resolve(
            selected: .series(itemID: "s"),
            episodes: episodes,
            intent: .continueAfterEpisode("s2e1"))
        #expect(afterLast == .unavailable(.noNextEpisode))
    }

    @Test
    func theQueueStartsAtTheFirstUnwatchedAndIncludesLaterRewatches() {
        let episodes = [
            Self.episode("s1e1", season: 1, number: 1, played: true),
            Self.episode("s1e2", season: 1, number: 2),
            Self.episode("s1e3", season: 1, number: 3, played: true),
            Self.episode("s1e4", season: 1, number: 4),
            Self.episode("s2e1", season: 2, number: 1)
        ]
        let resolution = PlaybackResolver.resolve(
            selected: .series(itemID: "s"), episodes: episodes)
        #expect(resolution.plan?.targetEpisodeID == "s1e2")
        #expect(resolution.plan?.queue == ["s1e2", "s1e3", "s1e4", "s2e1"])
    }

    /// A multi-episode file and a separate row for a folded episode do not
    /// appear twice in the queue.
    @Test
    func multiEpisodeRowsAreFoldedAndNotQueuedTwice() {
        let combined = PlaybackEpisodeCandidate(
            id: "e2e3", seasonNumber: 1, episodeNumber: 2, episodeNumberEnd: 3)
        let folded = PlaybackEpisodeCandidate(id: "e3", seasonNumber: 1, episodeNumber: 3)
        let ordered = PlaybackResolver.canonicalOrder([
            Self.episode("e1", season: 1, number: 1),
            folded,
            combined,
            Self.episode("e4", season: 1, number: 4)
        ])
        #expect(ordered.map(\.id) == ["e1", "e2e3", "e4"])
        #expect(ordered[1].episodeNumberEnd == 3)
        #expect(ordered[1].plays("e3"))

        let resolution = PlaybackResolver.resolve(
            selected: .episode(itemID: "e3"),
            episodes: [combined, folded, Self.episode("e4", season: 1, number: 4)],
            intent: .playSelectedEpisode("e3"))
        #expect(resolution.plan?.targetEpisodeID == "e2e3")
        #expect(resolution.plan?.queue == ["e2e3", "e4"])
    }

    // MARK: - Labels and missing input

    @Test
    func theLabelsNameTheDistinctActions() {
        #expect(PlaybackButtonLabel.playFromEpisodeOne.title == "Play from episode 1")
        #expect(PlaybackButtonLabel.resume.title == "Resume")
        #expect(PlaybackButtonLabel.continueEpisode("S1 E4").title == "Continue S1 E4")
        #expect(PlaybackButtonLabel.playEpisode.title == "Play episode")
        #expect(PlaybackButtonLabel.playEpisodeCode("S1 E4").title == "Play S1 E4")
        #expect(PlaybackButtonLabel.resumeEpisodeCode("S1 E4").title == "Continue playing")
        #expect(PlaybackButtonLabel.play.title == "Play")
    }

    @Test
    func aMoviePlaysItsOwnID() {
        let resolution = PlaybackResolver.resolve(
            selected: .movie(itemID: "movie-1"), episodes: [])
        #expect(resolution.plan?.targetEpisodeID == "movie-1")
        #expect(resolution.plan?.start == .fromBeginning)
        #expect(resolution.plan?.label == .play)
        #expect(resolution.plan?.queue == ["movie-1"])
    }

    @Test
    func anEpisodePagePlaysItsOwnEpisode() {
        let resolution = PlaybackResolver.resolve(
            selected: .episode(itemID: "ep-9"), episodes: [])
        #expect(resolution.plan?.targetEpisodeID == "ep-9")
        #expect(resolution.plan?.queue == ["ep-9"])
    }

    @Test
    func aSeriesWithNoEpisodesSaysSo() {
        let resolution = PlaybackResolver.resolve(selected: .series(itemID: "s1"), episodes: [])
        #expect(resolution == .unavailable(.noEpisodes))
        #expect(PlaybackUnavailableReason.noEpisodes.help == "This title has no episodes to play")
    }

    @Test
    func resumingWhenNothingIsIncompleteSaysSo() {
        let resolution = PlaybackResolver.resolve(
            selected: .series(itemID: "s"),
            episodes: [Self.episode("e1", season: 1, number: 1, played: true)],
            intent: .resume)
        #expect(resolution == .unavailable(.nothingToResume))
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
