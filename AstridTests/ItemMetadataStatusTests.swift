//
//  ItemMetadataStatusTests.swift
//  AstridTests
//
//  The per-item metadata match state Silo sends on every `CatalogItem` card
//  (`status`: `pending`, `matched`, `unmatched`, `ambiguous`). A `pending`
//  item is one whose metadata is still being processed (a newly discovered
//  item); the poster card's per-item loading treatment is driven only by this
//  per-item Silo data.
//

import Foundation
import Testing

@testable import Astrid

struct ItemMetadataStatusTests {
    private func decode(_ json: String) throws -> CatalogCard {
        try JSONDecoder().decode(CatalogCard.self, from: Data(json.utf8))
    }

    @Test
    func aPendingCardIsMetadataPending() throws {
        let card = try decode(#"{"content_id":"series:new-show","type":"series","title":"New Show","status":"pending","genres":[]}"#)
        #expect(card.status == "pending")
        #expect(card.isMetadataPending)
    }

    @Test
    func establishedItemsAreNotMetadataPending() throws {
        for status in ["matched", "unmatched", "ambiguous"] {
            let card = try decode(#"{"content_id":"movie:heat-1995","type":"movie","title":"Heat","status":"\#(status)","genres":[]}"#)
            #expect(card.status == status)
            #expect(!card.isMetadataPending)
        }
    }

    @Test
    func aCardWithoutAStatusNeverAssumesPending() throws {
        let card = try decode(#"{"content_id":"movie:heat-1995","type":"movie","title":"Heat","genres":[]}"#)
        #expect(card.status == nil)
        #expect(!card.isMetadataPending)
    }

    @Test
    @MainActor
    func theBridgeCarriesTheItemsStatus() {
        let pending = CatalogCard(
            id: "series:new", kind: "series", title: "New Show", seriesTitle: nil, seriesID: nil,
            year: nil, overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
            episodeNumber: nil, seasonNumber: nil, userState: nil, status: "pending"
        )
        #expect(WebFeatureMapper.card(pending).status == "pending")
        let matched = CatalogCard(
            id: "movie:old", kind: "movie", title: "Old", seriesTitle: nil, seriesID: nil,
            year: nil, overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
            episodeNumber: nil, seasonNumber: nil, userState: nil, status: "matched"
        )
        #expect(WebFeatureMapper.card(matched).status == "matched")
    }
}
