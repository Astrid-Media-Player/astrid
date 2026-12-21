//
//  ProgressBarRuleTests.swift
//  AstridTests
//
//  One rule for every watched-progress bar in Astrid: a card, an episode row
//  and the episode poster draw the bar only for partial progress — a position
//  strictly between 0 and the duration on an item that is not marked watched.
//  A watched item never shows a bar (the contract omits the position while
//  `user_state.played` is true); a `next_up` card is the next episode waiting,
//  not a resume point; and a fully-watched position is not partial progress.
//

import Foundation
import Testing

@testable import Astrid

struct ProgressBarRuleTests {
    private func card(
        position: Double? = nil,
        duration: Double? = nil,
        itemSource: String? = "in_progress",
        played: Bool = false,
        kind: String = "episode"
    ) -> CatalogCard {
        CatalogCard(
            id: "episode:1", kind: kind, title: "Pilot", seriesTitle: nil, seriesID: nil,
            year: 2026, overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: position, durationSeconds: duration, progressUpdatedAt: nil,
            itemSource: itemSource, episodeNumber: 1, seasonNumber: 1,
            userState: CardUserState(played: played, isFavorite: false, inWatchlist: false))
    }

    @Test
    func aPartiallyWatchedCardShowsTheBar() {
        let value = card(position: 600, duration: 2400).progress
        #expect(value != nil)
        #expect(abs((value ?? 0) - 0.25) < 0.0001)
    }

    @Test
    func aWatchedCardNeverShowsTheBarEvenWithAStalePosition() {
        #expect(card(position: 600, duration: 2400, played: true).progress == nil)
    }

    @Test
    func aNextUpCardShowsNoBar() {
        // Next Up is the episode waiting to be played, not a resume point.
        #expect(card(position: 600, duration: 2400, itemSource: "next_up").progress == nil)
    }

    @Test
    func aFullyWatchedOrUnstartedPositionShowsNoBar() {
        #expect(card(position: 2400, duration: 2400).progress == nil)
        #expect(card(position: 0, duration: 2400).progress == nil)
        #expect(card(position: 600, duration: 0).progress == nil)
        #expect(card(position: nil, duration: 2400).progress == nil)
    }

    @Test
    func anEpisodeRowFollowsTheSameRule() {
        let started = EpisodeProgress(played: false, isInProgress: true, positionSeconds: 600, durationSeconds: 2400)
        #expect(started.fraction != nil)
        #expect(abs((started.fraction ?? 0) - 0.25) < 0.0001)

        let watched = EpisodeProgress(played: true, isInProgress: false, positionSeconds: 600, durationSeconds: 2400)
        #expect(watched.fraction == nil)

        let complete = EpisodeProgress(played: false, isInProgress: true, positionSeconds: 2400, durationSeconds: 2400)
        #expect(complete.fraction == nil)

        let atStart = EpisodeProgress(played: false, isInProgress: true, positionSeconds: 0, durationSeconds: 2400)
        #expect(atStart.fraction == nil)
    }
}
