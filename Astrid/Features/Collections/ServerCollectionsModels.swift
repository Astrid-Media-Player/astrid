//
//  ServerCollectionsModels.swift
//  Astrid
//
//  Server (library) collection cards, library groups, the "Also in" list
//  response and the saved collection sort preference.
//
//  Shapes follow `contracts/api/v2/openapi.json` and `docs/collections-api.md` /
//  `docs/catalog-api.md` of https://github.com/Silo-Server/silo-server
//  (inspected 2026-12-15).
//

import Foundation

// MARK: - Server collections

/// `SectionCollectionCard`: a collection card as rows and "Also in" list it.
nonisolated struct SectionCollectionCard: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    /// `library` for a server collection, `user` for a personal collection.
    let source: String
    let title: String
    let posterURL: String?
    let posterIsCollage: Bool
    let itemCount: Int
    /// Present on a server collection: a library the viewer can open that holds it.
    let libraryID: String?
    /// Present on a personal collection: the profile that made it.
    let creatorProfileID: String?
    let backdropURL: String?

    var isPersonal: Bool { source == "user" }

    private enum CodingKeys: String, CodingKey {
        case id, source, title
        case posterURL = "poster_url"
        case posterIsCollage = "poster_is_collage"
        case itemCount = "item_count"
        case libraryID = "library_id"
        case creatorProfileID = "creator_profile_id"
        case backdropURL = "backdrop_url"
    }

    init(
        id: String, source: String, title: String, posterURL: String? = nil,
        posterIsCollage: Bool = false, itemCount: Int = 0, libraryID: String? = nil,
        creatorProfileID: String? = nil, backdropURL: String? = nil
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.posterURL = posterURL
        self.posterIsCollage = posterIsCollage
        self.itemCount = itemCount
        self.libraryID = libraryID
        self.creatorProfileID = creatorProfileID
        self.backdropURL = backdropURL
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? "library"
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        posterURL = try container.decodeIfPresent(String.self, forKey: .posterURL)
        posterIsCollage = try container.decodeIfPresent(Bool.self, forKey: .posterIsCollage) ?? false
        itemCount = try container.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
        libraryID = try container.decodeIfPresent(String.self, forKey: .libraryID)
        creatorProfileID = try container.decodeIfPresent(String.self, forKey: .creatorProfileID)
        backdropURL = try container.decodeIfPresent(String.self, forKey: .backdropURL)
    }
}

/// `ServerCollectionLibrary`: one library's server collections in
/// `listServerCollections`.
nonisolated struct ServerCollectionLibrary: Decodable, Equatable, Sendable, Identifiable {
    let libraryID: String
    let libraryName: String
    let totalCount: Int
    let collections: [SectionCollectionCard]

    var id: String { libraryID }

    private enum CodingKeys: String, CodingKey {
        case libraryID = "library_id"
        case libraryName = "library_name"
        case totalCount = "total_count"
        case collections
    }

    init(
        libraryID: String, libraryName: String, totalCount: Int = 0,
        collections: [SectionCollectionCard] = []
    ) {
        self.libraryID = libraryID
        self.libraryName = libraryName
        self.totalCount = totalCount
        self.collections = collections
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        libraryID = try container.decodeIfPresent(String.self, forKey: .libraryID) ?? ""
        libraryName = try container.decodeIfPresent(String.self, forKey: .libraryName) ?? ""
        totalCount = try container.decodeIfPresent(Int.self, forKey: .totalCount) ?? 0
        collections = try container.decodeIfPresent([SectionCollectionCard].self, forKey: .collections) ?? []
    }
}

/// `ServerCollectionsOutputBody`: `listServerCollections`.
nonisolated struct ServerCollectionsPage: Decodable, Equatable, Sendable {
    let libraries: [ServerCollectionLibrary]

    private enum CodingKeys: String, CodingKey { case libraries }

    init(libraries: [ServerCollectionLibrary] = []) {
        self.libraries = libraries
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        libraries = try container.decodeIfPresent([ServerCollectionLibrary].self, forKey: .libraries) ?? []
    }
}

/// `CatalogItemCollections`: `listCatalogItemCollections` — the collections a
/// title's page lists under "Also in".
nonisolated struct CatalogItemCollections: Decodable, Equatable, Sendable {
    let items: [SectionCollectionCard]
    let previewItems: [CatalogCard]

    private enum CodingKeys: String, CodingKey {
        case items
        case previewItems = "preview_items"
    }

    init(items: [SectionCollectionCard], previewItems: [CatalogCard] = []) {
        self.items = items
        self.previewItems = previewItems
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([SectionCollectionCard].self, forKey: .items) ?? []
        previewItems = try container.decodeIfPresent([CatalogCard].self, forKey: .previewItems) ?? []
    }
}

/// `CollectionSortPreference`: the profile's saved sort for a collection,
/// Watchlist or Favorites.
nonisolated struct CollectionSortPreference: Codable, Equatable, Sendable {
    let collectionKind: String
    let collectionID: String?
    let field: String
    let order: String

    private enum CodingKeys: String, CodingKey {
        case collectionKind = "collection_kind"
        case collectionID = "collection_id"
        case field, order
    }
}
