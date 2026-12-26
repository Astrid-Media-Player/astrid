//
//  ServerCollectionPagingTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

@Suite("Server collection paging")
@MainActor
struct ServerCollectionPagingTests {
    @Test
    func serverCollectionContinuesThroughEmptyPages() async {
        let heat = card(id: "movie:heat-1995", title: "Heat", year: 1995)
        let alien = card(id: "movie:alien-1979", title: "Alien", year: 1979)
        let store = StubCollectionStore()
        store.setCatalogPages([
            nil: SectionPage(items: [], total: 2, totalExact: true, nextCursor: "first-visible"),
            "first-visible": SectionPage(items: [heat], total: 2, totalExact: true, nextCursor: "filtered"),
            "filtered": SectionPage(items: [], total: 2, totalExact: true, nextCursor: "last-visible"),
            "last-visible": SectionPage(items: [alien], total: 2, totalExact: true, nextCursor: nil)
        ])

        let model = makeModel(store: store)
        await model.load()
        #expect(model.items.map(\.id) == [heat.id])
        #expect(model.hasMoreItems)
        let initialQueries = store.catalogQueries
        #expect(initialQueries.map(\.cursor) == [nil, "first-visible"])

        await model.loadMoreItems()
        #expect(model.items.map(\.id) == [heat.id, alien.id])
        #expect(!model.hasMoreItems)
        let allQueries = store.catalogQueries
        #expect(allQueries.map(\.cursor) == [nil, "first-visible", "filtered", "last-visible"])
    }

    @Test
    func serverCollectionStopsWhenEmptyPageCursorsCycle() async {
        let store = StubCollectionStore()
        store.setCatalogPages([
            nil: SectionPage(items: [], total: 0, totalExact: true, nextCursor: "first"),
            "first": SectionPage(items: [], total: 0, totalExact: true, nextCursor: "second"),
            "second": SectionPage(items: [], total: 0, totalExact: true, nextCursor: "first")
        ])

        let model = makeModel(store: store)
        await model.load()

        #expect(model.items.isEmpty)
        #expect(!model.hasMoreItems)
        let queries = store.catalogQueries
        #expect(queries.map(\.cursor) == [nil, "first", "second"])
    }

    private func makeModel(store: StubCollectionStore) -> CollectionEditorModel {
        let scope = ProfileScope(
            baseURL: URL(string: "http://10.0.0.2:8090")!, accessToken: "token", profileID: "p1", profileToken: nil)
        return CollectionEditorModel(
            source: "library", collectionID: "s1", store: store, scope: { scope }, posterWidth: { nil })
    }

    private func card(id: String, title: String, year: Int) -> CatalogCard {
        CatalogCard(
            id: id, kind: "movie", title: title, seriesTitle: nil, seriesID: nil, year: year,
            overview: "", genres: [], posterURL: nil, backdropURL: nil, positionSeconds: nil,
            durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil, episodeNumber: nil,
            seasonNumber: nil, userState: nil)
    }
}
