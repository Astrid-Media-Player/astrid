//
//  CollectionsSearchTests.swift
//  AstridTests
//
//  The add-titles search of a manual collection: titles the collection
//  already holds are not offered and cannot be added a second time.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Collection add-titles search")
@MainActor
struct CollectionsSearchTests {
    private let scope = ProfileScope(
        baseURL: URL(string: "http://10.0.0.2:8090")!, accessToken: "token", profileID: "p1", profileToken: nil)

    private func card(_ id: String, _ title: String) -> CatalogCard {
        CatalogCard(
            id: id, kind: "movie", title: title, seriesTitle: nil, seriesID: nil, year: 1995,
            overview: "", genres: [], posterURL: nil, backdropURL: nil, positionSeconds: nil,
            durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil, episodeNumber: nil,
            seasonNumber: nil, userState: nil)
    }

    @Test
    func searchHidesTitlesTheCollectionAlreadyHolds() async throws {
        let held = card("movie:heat-1995", "Heat")
        let fresh = card("movie:collateral-2004", "Collateral")
        let record = PersonalCollection(
            id: "c1", profileID: "p1", creatorProfileID: "p1", name: "Rainy days", itemCount: 1)
        let store = StubCollectionStore(
            records: ["c1": StubCollectionRecord(collection: record, etag: "\"etag-1\"")],
            catalog: SectionPage(items: [held], total: 1, totalExact: true, nextCursor: nil),
            itemsOrder: StubItemsOrder(order: CollectionItemsOrder(orderedIDs: [held.id]), etag: "\"items-1\""),
            searchCards: [held, fresh])
        let model = CollectionEditorModel(
            source: "user", collectionID: "c1", store: store, scope: { [scope] in scope }, posterWidth: { nil })
        model.actingProfileID = "p1"
        await model.load()
        await model.searchTitles("heat")
        #expect(model.searchResults.map(\.id) == ["movie:collateral-2004"])
    }

    @Test
    func addingATitleAlreadyInTheCollectionIsRefused() async throws {
        let held = card("movie:heat-1995", "Heat")
        let record = PersonalCollection(
            id: "c1", profileID: "p1", creatorProfileID: "p1", name: "Rainy days", itemCount: 1)
        let store = StubCollectionStore(
            records: ["c1": StubCollectionRecord(collection: record, etag: "\"etag-1\"")],
            catalog: SectionPage(items: [held], total: 1, totalExact: true, nextCursor: nil),
            itemsOrder: StubItemsOrder(order: CollectionItemsOrder(orderedIDs: [held.id]), etag: "\"items-1\""))
        let model = CollectionEditorModel(
            source: "user", collectionID: "c1", store: store, scope: { [scope] in scope }, posterWidth: { nil })
        model.actingProfileID = "p1"
        await model.load()
        await model.addItem(held.id)
        let adds = await store.addedItems
        #expect(adds.isEmpty)
    }
}
