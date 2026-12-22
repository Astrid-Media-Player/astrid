//
//  EpisodeSpoilerTests.swift
//  AstridTests
//
//  The Content tab's client-applied settings: advisory age, episode still
//  provenance and the shared unwatched-episode spoiler rule.
//

import Foundation
import Testing

@testable import Astrid

struct EpisodeSpoilerSettingsTests {
    private func effective(_ values: [String: Bool]) -> EffectiveSettings {
        EffectiveSettings(items: values.map { key, value in
            EffectiveSettingValue(
                key: key, value: .bool(value), source: "profile", scope: "profile")
        })
    }

    @Test
    func theSettingsDefaultOffAndReadTheProfilesEffectiveValues() {
        #expect(EpisodeSpoilerSettings(effective: EffectiveSettings(items: []))
            == EpisodeSpoilerSettings())
        let enabled = EpisodeSpoilerSettings(effective: effective([
            EpisodeSpoilerSettings.imagesKey: true,
            EpisodeSpoilerSettings.overviewsKey: true
        ]))
        #expect(enabled.hideImages)
        #expect(enabled.hideOverviews)
    }

    @Test
    func anEpisodeIsUnwatchedUntilPlayedOrStarted() {
        #expect(EpisodeSpoilerSettings.isUnwatched(played: nil))
        #expect(EpisodeSpoilerSettings.isUnwatched(played: false, isInProgress: false, positionSeconds: 0))
        #expect(EpisodeSpoilerSettings.isUnwatched(played: false, isInProgress: false, positionSeconds: nil))
        #expect(!EpisodeSpoilerSettings.isUnwatched(played: true))
        #expect(!EpisodeSpoilerSettings.isUnwatched(played: false, isInProgress: true))
        #expect(!EpisodeSpoilerSettings.isUnwatched(played: false, positionSeconds: 12))
    }

    @Test
    func imagesHideOnlyForUnwatchedEpisodesThatAreStills() {
        let enabled = EpisodeSpoilerSettings(hideImages: true)
        #expect(enabled.hidesImage(unwatched: true, isEpisodeStill: true))
        #expect(enabled.hidesImage(unwatched: true, isEpisodeStill: nil))
        #expect(!enabled.hidesImage(unwatched: true, isEpisodeStill: false))
        #expect(!enabled.hidesImage(unwatched: false, isEpisodeStill: true))
        #expect(!EpisodeSpoilerSettings.off.hidesImage(unwatched: true, isEpisodeStill: true))
    }

    @Test
    func overviewsHideForUnwatchedEpisodesOnlyWhenEnabled() {
        let enabled = EpisodeSpoilerSettings(hideOverviews: true)
        #expect(enabled.hidesOverview(unwatched: true))
        #expect(!enabled.hidesOverview(unwatched: false))
        #expect(!EpisodeSpoilerSettings.off.hidesOverview(unwatched: true))
    }

    @Test
    func cardAndTitleDetailPayloadsDecodeProvenanceAndAdvisoryFields() throws {
        let card = try JSONDecoder().decode(CatalogCard.self, from: Data(#"""
        {"content_id":"episode:show-s01e02","type":"episode","title":"Pilot",
         "series_id":"series:show","series_title":"Show","season_number":1,"episode_number":2,
         "poster_url":"https://example.invalid/still.jpg","poster_is_episode_still":true,
         "backdrop_url":"https://example.invalid/backdrop.jpg","backdrop_is_episode_still":false,
         "item_source":"in_progress","position_seconds":0,
         "user_state":{"played":false,"is_favorite":false,"in_watchlist":false,"not_interested":false}}
        """#.utf8))
        #expect(card.posterIsEpisodeStill == true)
        #expect(card.backdropIsEpisodeStill == false)
        #expect(card.isInProgress)

        let detail = try JSONDecoder().decode(TitleDetail.self, from: Data(#"""
        {"content_id":"movie:heat","type":"movie","title":"Heat","genres":[],
         "advisory_age":13,"advisory_source":"commonsense",
         "poster_is_episode_still":false,"backdrop_is_episode_still":false,"cast":[]}
        """#.utf8))
        #expect(detail.advisoryAge == 13)
        #expect(detail.advisorySource == "commonsense")
        #expect(detail.posterIsEpisodeStill == false)
        #expect(detail.backdropIsEpisodeStill == false)

        let episode = try JSONDecoder().decode(EpisodeSummary.self, from: Data(#"""
        {"content_id":"episode:show-s01e02","season_number":1,"episode_number":2,
         "title":"Pilot","overview":"The first one.","runtime":45,
         "still_url":"https://example.invalid/still.jpg","still_is_episode_still":true,
         "user_data":{"played":false,"is_in_progress":false,"position_seconds":0}}
        """#.utf8))
        #expect(episode.stillIsEpisodeStill == true)
    }
}

struct PlayingNextSpoilerTests {
    @Test
    func resolvedNextEpisodesCarryTheirProvenanceAndWatchState() throws {
        let summary = try JSONDecoder().decode(EpisodeSummary.self, from: Data(#"""
        {"content_id":"episode:show-s01e02","season_number":1,"episode_number":2,
         "title":"Pilot","overview":"The first one.","runtime":45,
         "still_url":"https://example.invalid/still.jpg","still_is_episode_still":true,
         "user_data":{"played":false,"is_in_progress":false,"position_seconds":0}}
        """#.utf8))
        let item = PlayingNextPlanner.resolveItem(
            episodeID: summary.id, episodes: [summary], isEpisode: true)
        #expect(item.stillIsEpisodeStill == true)
        #expect(item.isUnwatchedEpisode)
        let settings = EpisodeSpoilerSettings(hideImages: true, hideOverviews: true)
        #expect(item.hidesImage(settings))
        #expect(item.hidesOverview(settings))

        let progress = EpisodeProgress(
            played: false, isInProgress: true, positionSeconds: 120, durationSeconds: 2700)
        let started = summary.replacingProgress(progress)
        let startedItem = PlayingNextPlanner.resolveItem(
            episodeID: started.id, episodes: [started], isEpisode: true)
        #expect(!startedItem.isUnwatchedEpisode)
        #expect(!startedItem.hidesOverview(settings))
    }

    @Test
    func enrichmentUsesTheBackdropProvenanceAndWatchState() throws {
        let bare = PlayingNextPlanner.resolveItem(
            episodeID: "episode:show-s01e02", episodes: [], isEpisode: true)
        #expect(bare.isUnwatchedEpisode)
        let detail = try JSONDecoder().decode(TitleDetail.self, from: Data(#"""
        {"content_id":"episode:show-s01e02","type":"episode","title":"Pilot","overview":"",
         "backdrop_url":"https://example.invalid/series-backdrop.jpg",
         "backdrop_is_episode_still":false,
         "user_state":{"played":false,"is_favorite":false,"in_watchlist":false},
         "user_data":{"watched_count":0,"unplayed_count":1,"in_progress_count":0,
           "played":false,"is_in_progress":false,"position_seconds":0},
         "cast":[]}
        """#.utf8))
        let enriched = bare.enriched(with: detail)
        #expect(enriched.isEpisode)
        #expect(enriched.stillIsEpisodeStill == false)
        let settings = EpisodeSpoilerSettings(hideImages: true)
        #expect(!enriched.hidesImage(settings))
    }

    @Test
    func enrichmentPreservesKnownListingProgressWhenTheDetailOmitsIt() throws {
        let summary = try JSONDecoder().decode(EpisodeSummary.self, from: Data(#"""
        {"content_id":"episode:show-s01e02","season_number":1,"episode_number":2,
         "title":"Pilot","overview":"The first one.","runtime":45,
         "user_data":{"played":false,"is_in_progress":true,"position_seconds":0}}
        """#.utf8))
        let listing = PlayingNextPlanner.resolveItem(
            episodeID: summary.id, episodes: [summary], isEpisode: true)
        let detail = try JSONDecoder().decode(TitleDetail.self, from: Data(#"""
        {"content_id":"episode:show-s01e02","type":"episode","title":"Pilot","overview":"",
         "cast":[]}
        """#.utf8))
        let enriched = listing.enriched(with: detail)
        #expect(enriched.isInProgress)
        #expect(enriched.positionSeconds == 0)
        #expect(!enriched.isUnwatchedEpisode)
        #expect(!enriched.hidesImage(EpisodeSpoilerSettings(hideImages: true)))
    }

    @Test
    func nonEpisodeSuggestionsAreNeverTreatedAsEpisodes() {
        let movie = PlayingNextPlanner.resolveItem(
            episodeID: "movie:heat", episodes: [], isEpisode: false)
        let settings = EpisodeSpoilerSettings(hideImages: true, hideOverviews: true)
        #expect(!movie.isUnwatchedEpisode)
        #expect(!movie.hidesImage(settings))
        #expect(!movie.hidesOverview(settings))
    }
}
