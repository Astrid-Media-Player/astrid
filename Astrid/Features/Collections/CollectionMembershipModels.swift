//
//  CollectionMembershipModels.swift
//  Astrid
//
//  Collection membership, preview, sync/import, MDBList, templates, server collections and sort preference.
//
//  Shapes follow `contracts/api/v2/openapi.json` and `docs/collections-api.md` /
//  `docs/catalog-api.md` of https://github.com/Silo-Server/silo-server
//  (inspected 2026-12-15). Decoders tolerate unknown future members and
//  missing optional members so a newer server never fails Astrid's decode.
//

import Foundation

// MARK: - Order

/// `CollectionOrder`: the profile's own collection order under `If-Match`.
nonisolated struct CollectionOrder: Codable, Equatable, Sendable {
    let orderedIDs: [String]

    private enum CodingKeys: String, CodingKey {
        case orderedIDs = "ordered_ids"
    }

}

/// `CollectionItemsOrder`: the manual item order of one collection.
nonisolated struct CollectionItemsOrder: Codable, Equatable, Sendable {
    let orderedIDs: [String]
    let hasMore: Bool

    private enum CodingKeys: String, CodingKey {
        case orderedIDs = "ordered_ids"
        case hasMore = "has_more"
    }

    init(orderedIDs: [String], hasMore: Bool = false) {
        self.orderedIDs = orderedIDs
        self.hasMore = hasMore
    }
}

/// `PersonalCollectionItemsOrderInputBody`.
nonisolated struct CollectionItemsOrderBody: Encodable, Equatable, Sendable {
    let orderedIDs: [String]

    private enum CodingKeys: String, CodingKey {
        case orderedIDs = "ordered_ids"
    }
}

/// `PersonalCollectionAddItemInputBody`.
nonisolated struct CollectionAddItemBody: Encodable, Equatable, Sendable {
    let position: Int
}

// MARK: - Items

/// `PersonalCollectionItem`: one membership row of a personal collection.
nonisolated struct PersonalCollectionItem: Decodable, Equatable, Sendable {
    let collectionID: String
    let mediaItemID: String
    let position: Int
    let addedAt: String
    let title: String

    private enum CodingKeys: String, CodingKey {
        case collectionID = "collection_id"
        case mediaItemID = "media_item_id"
        case position
        case addedAt = "added_at"
        case title
    }

    init(
        collectionID: String, mediaItemID: String, position: Int, addedAt: String = "", title: String = ""
    ) {
        self.collectionID = collectionID
        self.mediaItemID = mediaItemID
        self.position = position
        self.addedAt = addedAt
        self.title = title
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        collectionID = try container.decodeIfPresent(String.self, forKey: .collectionID) ?? ""
        mediaItemID = try container.decodeIfPresent(String.self, forKey: .mediaItemID) ?? ""
        position = try container.decodeIfPresent(Int.self, forKey: .position) ?? 0
        addedAt = try container.decodeIfPresent(String.self, forKey: .addedAt) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
    }
}

/// `CollectionPersonalCollectionItem`: `getCollectionItems`.
nonisolated struct PersonalCollectionItemsPage: Decodable, Equatable, Sendable {
    let items: [PersonalCollectionItem]
    let page: PageInfo?

    private enum CodingKeys: String, CodingKey { case items, page }

    init(items: [PersonalCollectionItem], page: PageInfo? = nil) {
        self.items = items
        self.page = page
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([PersonalCollectionItem].self, forKey: .items) ?? []
        page = try container.decodeIfPresent(PageInfo.self, forKey: .page)
    }
}

// MARK: - Preview

/// `PersonalCollectionPreviewItem`: one smart-query preview match.
nonisolated struct PersonalCollectionPreviewItem: Decodable, Equatable, Sendable, Identifiable {
    let contentID: String
    let title: String
    let type: String
    /// Card-size poster URL; omitted when the item has none.
    let posterURL: String?

    var id: String { contentID }

    private enum CodingKeys: String, CodingKey {
        case contentID = "content_id"
        case title, type
        case posterURL = "poster_url"
    }

    init(contentID: String, title: String, type: String, posterURL: String? = nil) {
        self.contentID = contentID
        self.title = title
        self.type = type
        self.posterURL = posterURL
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        contentID = try container.decodeIfPresent(String.self, forKey: .contentID) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        posterURL = try container.decodeIfPresent(String.self, forKey: .posterURL)
    }
}

/// `PersonalCollectionPreviewOutputBody`: `previewCollection`.
nonisolated struct PersonalCollectionPreview: Decodable, Equatable, Sendable {
    let items: [PersonalCollectionPreviewItem]
    let total: Int

    private enum CodingKeys: String, CodingKey { case items, total }

    init(items: [PersonalCollectionPreviewItem], total: Int) {
        self.items = items
        self.total = total
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([PersonalCollectionPreviewItem].self, forKey: .items) ?? []
        total = try container.decodeIfPresent(Int.self, forKey: .total) ?? 0
    }
}

/// `PersonalCollectionPreviewInputBody`.
nonisolated struct CollectionPreviewBody: Encodable, Equatable, Sendable {
    let queryDefinition: WebJSON
    let limit: Int

    private enum CodingKeys: String, CodingKey {
        case queryDefinition = "query_definition"
        case limit
    }
}
