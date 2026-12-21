//
//  CatalogCardPlayabilityTests.swift
//  AstridTests
//
//  Which cards offer Play, and what Play does for each kind of card. A film
//  and an episode play their own item; a series resolves its episodes through
//  the shared playback resolver; anything else offers no disc.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct CatalogCardPlayabilityTests {

    // MARK: - Cards

    /// A Continue Watching card is usually an episode, and an episode is
    /// directly playable: the disc plays the episode, not its series.
    @Test
    func anEpisodeCardIsDirectlyPlayable() {
        #expect(Self.card(kind: "episode", id: "ep-2").isDirectlyPlayable)
    }

    @Test
    func aMovieCardIsDirectlyPlayable() {
        #expect(Self.card(kind: "movie", id: "movie-1").isDirectlyPlayable)
    }

    /// A series has no file of its own, so it must never send its id to
    /// `getWatchState`; it is still playable because its card resolves an
    /// episode through the shared resolver.
    @Test
    func aSeriesCardIsPlayableWithoutBeingDirectlyPlayable() {
        let series = Self.card(kind: "series", id: "series-tvdb-1")
        #expect(!series.isDirectlyPlayable, "getWatchState refuses a series id with a 422")
        #expect(series.isSeries)
        #expect(series.isPlayable)
    }

    /// A season, a collection and an unknown kind have neither a file nor an
    /// episode rule, so they offer no disc.
    @Test
    func otherKindsOfferNoPlayDisc() {
        for kind in ["season", "collection", "audiobook_unrelated", ""] {
            let card = Self.card(kind: kind, id: "x")
            #expect(!card.isDirectlyPlayable)
            #expect(!card.isSeries)
            #expect(!card.isPlayable)
        }
    }

    @Test
    func theBridgeDistinguishesDirectPlayFromSeriesResolution() {
        let movie = WebFeatureMapper.card(Self.card(kind: "movie", id: "movie:heat-1995"))
        let series = WebFeatureMapper.card(Self.card(kind: "series", id: "series:severance"))
        let season = WebFeatureMapper.card(Self.card(kind: "season", id: "s1"))
        #expect(movie.isDirectlyPlayable)
        #expect(series.isPlayable && series.isSeries)
        #expect(!series.isDirectlyPlayable)
        #expect(!season.isPlayable)
    }

    // MARK: - Helpers

    private static func card(kind: String, id: String) -> CatalogCard {
        CatalogCard(
            id: id, kind: kind, title: "Title", seriesTitle: nil, seriesID: nil,
            year: 2026, overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
            episodeNumber: nil, seasonNumber: nil, userState: nil)
    }
}
