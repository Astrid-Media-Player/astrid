//
//  PlayerMediaCommandsTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct PlayerMediaCommandsTests {
    @Test func aFilmOffersItsSkipIntervals() {
        let model = PlayerModel(title: "Film", subtitle: nil)
        model.update(skipIntervals: PlaybackSkipIntervals(backSeconds: 15, forwardSeconds: 45))
        let commands = PlayerMediaCommands(model)
        #expect(commands.skipBack == 15)
        #expect(commands.skipForward == 45)
        #expect(!commands.goesToPrevious && !commands.goesToNext)
        #expect(commands.speeds == PlayerSpeedStore.supportedSpeeds)
    }

    @Test func anEpisodeOffersItsNeighboursInstead() throws {
        let model = PlayerModel(title: "Two", subtitle: nil)
        let json = #"{"content_id":"episode:3","season_number":1,"episode_number":3,"title":"Three","files":[]}"#
        model.nextEpisode = EpisodeNavigationTarget(
            try JSONDecoder().decode(EpisodeSummary.self, from: Data(json.utf8)))
        let commands = PlayerMediaCommands(model)
        #expect(commands.goesToNext)
        #expect(!commands.goesToPrevious)
        #expect(commands.skipBack == nil && commands.skipForward == nil)

        // Neither command may start a second transition on top of the first.
        model.update(isChangingEpisode: true)
        #expect(!PlayerMediaCommands(model).goesToNext)
        #expect(PlayerMediaCommands(model).skipForward == nil)
    }
}
