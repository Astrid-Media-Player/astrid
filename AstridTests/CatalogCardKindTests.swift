//
//  CatalogCardKindTests.swift
//  AstridTests
//
//  History mixes films and shows, so the card must say which one it is under
//  the poster: a series, season or episode belongs to television; a film does
//  not. The bridge sends `isTelevision` so React never re-derives the rule.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

struct CatalogCardKindTests {
    @MainActor
    private static func payload(_ card: CatalogCard) -> WebCatalogCard {
        WebFeatureMapper.card(card)
    }

    private nonisolated static func card(kind: String, seriesTitle: String? = nil, seriesID: String? = nil) -> CatalogCard {
        CatalogCard(
            id: "\(kind):1", kind: kind, title: "Title", seriesTitle: seriesTitle, seriesID: seriesID,
            year: nil, overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
            episodeNumber: nil, seasonNumber: nil, userState: nil
        )
    }

    @Test
    func aSeriesIsTelevision() {
        #expect(Self.card(kind: "series").isTelevision)
    }

    @Test
    func aSeasonAndAnEpisodeAreTelevision() {
        #expect(Self.card(kind: "season").isTelevision)
        #expect(Self.card(kind: "episode", seriesTitle: "Severance", seriesID: "series:severance").isTelevision)
    }

    @Test
    func aMovieIsNotTelevision() {
        #expect(!Self.card(kind: "movie").isTelevision)
    }

    @Test
    func aFilmedBookIsNotTelevision() {
        #expect(!Self.card(kind: "audiobook").isTelevision)
        #expect(!Self.card(kind: "ebook").isTelevision)
    }

    /// The history fixture is a series card: it must be named a TV show.
    @Test
    @MainActor
    func theHistoryFixtureIsATelevisionCard() throws {
        let page = try JSONDecoder().decode(HistoryPage.self, from: BrowsingFixture.history)
        let entry = try #require(page.entries.first)
        #expect(entry.card.isTelevision)

        // And it reaches the frontend marked as such.
        let payload = Self.payload(entry.card)
        #expect(payload.isTelevision)
    }

    @Test
    @MainActor
    func afilmReachesTheFrontendAsNotTelevision() {
        let payload = Self.payload(Self.card(kind: "movie"))
        #expect(!payload.isTelevision)
    }

    /// A re-match or refresh drops the cached season count for the series so
    /// the card's "N seasons" line refreshes on the next request.
    @Test
    @MainActor
    func forgettingASeriesCountDropsItFromTheCache() throws {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        controller.seriesCounts["series:severance"] = WebSeriesCounts(seasonCount: 2, episodeCount: 19)
        controller.seriesCounts["movie:heat"] = WebSeriesCounts(seasonCount: 1, episodeCount: 1)

        controller.forgetSeriesCounts(for: "series:severance")

        #expect(controller.seriesCounts["series:severance"] == nil)
        #expect(controller.seriesCounts["movie:heat"] != nil)
    }
}
