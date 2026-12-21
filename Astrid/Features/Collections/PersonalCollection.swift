//
//  PersonalCollection.swift
//  Astrid
//
//  Personal collections: the record, list, groups and write bodies.
//
//  Shapes follow `contracts/api/v2/openapi.json` and `docs/collections-api.md` /
//  `docs/catalog-api.md` of https://github.com/Silo-Server/silo-server
//  (inspected 2026-12-15). Decoders tolerate unknown future members and
//  missing optional members so a newer server never fails Astrid's decode.
//

import Foundation

// MARK: - Personal collection

/// `PersonalCollection`: one personal collection as the acting profile reads
/// it. `creatorProfileID` is the profile that made it; a collection whose
/// creator is not the acting profile is another profile's shared collection
/// and is read-only.
nonisolated struct PersonalCollection: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    /// The profile the row is scoped to.
    let profileID: String
    /// The profile that created the collection.
    let creatorProfileID: String
    let name: String
    let description: String
    /// `manual`, `smart`, or an import source (`mdblist`, `tmdb`, `tmdb_list`).
    let collectionType: String
    /// Every profile on the login sees the collection read-only.
    let isShared: Bool
    /// Smart-collection query document; `{}` for a manual collection.
    let queryDefinition: WebJSON?
    /// Default sort document; `{}` when unset.
    let sortConfig: WebJSON?
    /// Display filter fragment (watched / media), absent when none.
    let displayQueryDefinition: WebJSON?
    /// Position in its creator's own order.
    let sortOrder: Int
    /// Always null: personal collection groups are no longer supported.
    let groupID: String?
    /// Where an imported collection is synced from; empty otherwise.
    let sourceURL: String
    let syncSchedule: String
    let syncCadence: String
    let nextSyncAt: String?
    let lastSyncAt: String?
    let lastSyncStatus: String
    let lastSyncMessage: String
    let itemCount: Int
    let includeInServerCollections: Bool
    /// Presigned, short-lived; empty when there is no poster.
    let posterURL: String?
    let posterThumbhash: String
    let posterIsCollage: Bool
    let createdAt: String
    let updatedAt: String
    /// Whether the collection holds the `contains_item` title. Present only
    /// when `contains_item` was sent, and only on the acting profile's own
    /// manual collections.
    let contains: Bool?

    /// Whether the collection is the acting profile's own: its creator is
    /// the acting profile (not one of the login's other profiles).
    func isOwned(by profileID: String) -> Bool {
        creatorProfileID == profileID || creatorProfileID.isEmpty
    }
    var isSmart: Bool { collectionType == "smart" }
    var isManual: Bool { collectionType == "manual" }
    /// A synced list: imported from MDBList or TMDB.
    var isSynced: Bool { !isManual && !isSmart }
    /// The type name the edit form and the API use (`manual`, `smart`, `mdblist` …).
    var kindLabel: String { collectionType }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, contains
        case profileID = "profile_id"
        case creatorProfileID = "creator_profile_id"
        case collectionType = "collection_type"
        case isShared = "is_shared"
        case queryDefinition = "query_definition"
        case sortConfig = "sort_config"
        case displayQueryDefinition = "display_query_definition"
        case sortOrder = "sort_order"
        case groupID = "group_id"
        case sourceURL = "source_url"
        case syncSchedule = "sync_schedule"
        case syncCadence = "sync_cadence"
        case nextSyncAt = "next_sync_at"
        case lastSyncAt = "last_sync_at"
        case lastSyncStatus = "last_sync_status"
        case lastSyncMessage = "last_sync_message"
        case itemCount = "item_count"
        case includeInServerCollections = "include_in_server_collections"
        case posterURL = "poster_url"
        case posterThumbhash = "poster_thumbhash"
        case posterIsCollage = "poster_is_collage"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        let scopeProfileID = try container.decodeIfPresent(String.self, forKey: .profileID) ?? ""
        profileID = scopeProfileID
        creatorProfileID = try container.decodeIfPresent(String.self, forKey: .creatorProfileID)
            ?? (scopeProfileID.isEmpty ? "" : scopeProfileID)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        collectionType = try container.decodeIfPresent(String.self, forKey: .collectionType) ?? "manual"
        isShared = try container.decodeIfPresent(Bool.self, forKey: .isShared) ?? false
        queryDefinition = try container.decodeIfPresent(WebJSON.self, forKey: .queryDefinition)
        sortConfig = try container.decodeIfPresent(WebJSON.self, forKey: .sortConfig)
        displayQueryDefinition = try container.decodeIfPresent(WebJSON.self, forKey: .displayQueryDefinition)
        sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        groupID = try container.decodeIfPresent(String.self, forKey: .groupID)
        sourceURL = try container.decodeIfPresent(String.self, forKey: .sourceURL) ?? ""
        syncSchedule = try container.decodeIfPresent(String.self, forKey: .syncSchedule) ?? ""
        syncCadence = try container.decodeIfPresent(String.self, forKey: .syncCadence) ?? ""
        nextSyncAt = try container.decodeIfPresent(String.self, forKey: .nextSyncAt)
        lastSyncAt = try container.decodeIfPresent(String.self, forKey: .lastSyncAt)
        lastSyncStatus = try container.decodeIfPresent(String.self, forKey: .lastSyncStatus) ?? ""
        lastSyncMessage = try container.decodeIfPresent(String.self, forKey: .lastSyncMessage) ?? ""
        itemCount = try container.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
        includeInServerCollections = try container.decodeIfPresent(Bool.self, forKey: .includeInServerCollections) ?? false
        posterURL = try container.decodeIfPresent(String.self, forKey: .posterURL)
        posterThumbhash = try container.decodeIfPresent(String.self, forKey: .posterThumbhash) ?? ""
        posterIsCollage = try container.decodeIfPresent(Bool.self, forKey: .posterIsCollage) ?? false
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt) ?? ""
        contains = try container.decodeIfPresent(Bool.self, forKey: .contains)
    }

    /// A copy with the display poster fields replaced. `getCollection` carries
    /// no `poster_url`; the presigned poster comes from the list read.
    func withPoster(url: String?, isCollage: Bool) -> PersonalCollection {
        PersonalCollection(
            id: id, profileID: profileID, creatorProfileID: creatorProfileID,
            name: name, description: description, collectionType: collectionType,
            isShared: isShared, queryDefinition: queryDefinition, sortConfig: sortConfig,
            displayQueryDefinition: displayQueryDefinition, sortOrder: sortOrder,
            groupID: groupID, sourceURL: sourceURL, syncSchedule: syncSchedule,
            syncCadence: syncCadence, nextSyncAt: nextSyncAt, lastSyncAt: lastSyncAt,
            lastSyncStatus: lastSyncStatus, lastSyncMessage: lastSyncMessage,
            itemCount: itemCount, includeInServerCollections: includeInServerCollections,
            posterURL: url, posterThumbhash: posterThumbhash, posterIsCollage: isCollage,
            createdAt: createdAt, updatedAt: updatedAt, contains: contains)
    }

    /// A convenience initializer for tests and locally-built copies.
    init(
        id: String,
        profileID: String,
        creatorProfileID: String,
        name: String,
        description: String = "",
        collectionType: String = "manual",
        isShared: Bool = false,
        queryDefinition: WebJSON? = nil,
        sortConfig: WebJSON? = nil,
        displayQueryDefinition: WebJSON? = nil,
        sortOrder: Int = 0,
        groupID: String? = nil,
        sourceURL: String = "",
        syncSchedule: String = "",
        syncCadence: String = "",
        nextSyncAt: String? = nil,
        lastSyncAt: String? = nil,
        lastSyncStatus: String = "",
        lastSyncMessage: String = "",
        itemCount: Int = 0,
        includeInServerCollections: Bool = false,
        posterURL: String? = nil,
        posterThumbhash: String = "",
        posterIsCollage: Bool = false,
        createdAt: String = "",
        updatedAt: String = "",
        contains: Bool? = nil
    ) {
        self.id = id
        self.profileID = profileID
        self.creatorProfileID = creatorProfileID
        self.name = name
        self.description = description
        self.collectionType = collectionType
        self.isShared = isShared
        self.queryDefinition = queryDefinition
        self.sortConfig = sortConfig
        self.displayQueryDefinition = displayQueryDefinition
        self.sortOrder = sortOrder
        self.groupID = groupID
        self.sourceURL = sourceURL
        self.syncSchedule = syncSchedule
        self.syncCadence = syncCadence
        self.nextSyncAt = nextSyncAt
        self.lastSyncAt = lastSyncAt
        self.lastSyncStatus = lastSyncStatus
        self.lastSyncMessage = lastSyncMessage
        self.itemCount = itemCount
        self.includeInServerCollections = includeInServerCollections
        self.posterURL = posterURL
        self.posterThumbhash = posterThumbhash
        self.posterIsCollage = posterIsCollage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.contains = contains
    }
}

/// `PersonalCollectionCollection`: `listCollections`.
nonisolated struct PersonalCollectionList: Decodable, Equatable, Sendable {
    let items: [PersonalCollection]
    let groups: [CollectionGroup]
    let page: PageInfo?

    private enum CodingKeys: String, CodingKey { case items, groups, page }

    init(items: [PersonalCollection], groups: [CollectionGroup] = [], page: PageInfo? = nil) {
        self.items = items
        self.groups = groups
        self.page = page
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([PersonalCollection].self, forKey: .items) ?? []
        groups = try container.decodeIfPresent([CollectionGroup].self, forKey: .groups) ?? []
        page = try container.decodeIfPresent(PageInfo.self, forKey: .page)
    }
}

/// `CollectionGroup` — personal collection groups are removed; the contract
/// keeps their members with fixed values so older clients still decode.
nonisolated struct CollectionGroup: Decodable, Equatable, Sendable {
    let id: String
    let name: String
    let slug: String
    let defaultSortMode: String
    let sortOrder: Int

    private enum CodingKeys: String, CodingKey {
        case id, name, slug, sortOrder = "sort_order"
        case defaultSortMode = "default_sort_mode"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        slug = try container.decodeIfPresent(String.self, forKey: .slug) ?? ""
        defaultSortMode = try container.decodeIfPresent(String.self, forKey: .defaultSortMode) ?? "manual"
        sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
    }
}

/// `PageInfo`: cursor state; absent for bounded unpaginated collections.
nonisolated struct PageInfo: Decodable, Equatable, Sendable {
    let hasMore: Bool
    let nextCursor: String?

    private enum CodingKeys: String, CodingKey {
        case hasMore = "has_more"
        case nextCursor = "next_cursor"
    }

    init(hasMore: Bool, nextCursor: String? = nil) {
        self.hasMore = hasMore
        self.nextCursor = nextCursor
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hasMore = try container.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false
        nextCursor = try container.decodeIfPresent(String.self, forKey: .nextCursor)
    }
}

// MARK: - Writes

/// `PersonalCollectionCreate`: `createCollection`. `collection_type` defaults
/// to manual. `description` is sent only when the caller has
/// `create_description`; a server without that flag rejects it as unknown.
nonisolated struct PersonalCollectionCreate: Encodable, Equatable, Sendable {
    let name: String
    var collectionType: String?
    var description: String?
    var isShared: Bool?
    var includeInServerCollections: Bool?
    var queryDefinition: WebJSON?
    var displayQueryDefinition: WebJSON?
    var sortConfig: WebJSON?
    var posterSourceURL: String?

    private enum CodingKeys: String, CodingKey {
        case name
        case collectionType = "collection_type"
        case description
        case isShared = "is_shared"
        case includeInServerCollections = "include_in_server_collections"
        case queryDefinition = "query_definition"
        case displayQueryDefinition = "display_query_definition"
        case sortConfig = "sort_config"
        case posterSourceURL = "poster_source_url"
    }

    init(
        name: String,
        collectionType: String? = nil,
        description: String? = nil,
        isShared: Bool? = nil,
        includeInServerCollections: Bool? = nil,
        queryDefinition: WebJSON? = nil,
        displayQueryDefinition: WebJSON? = nil,
        sortConfig: WebJSON? = nil,
        posterSourceURL: String? = nil
    ) {
        self.name = name
        self.collectionType = collectionType
        self.description = description
        self.isShared = isShared
        self.includeInServerCollections = includeInServerCollections
        self.queryDefinition = queryDefinition
        self.displayQueryDefinition = displayQueryDefinition
        self.sortConfig = sortConfig
        self.posterSourceURL = posterSourceURL
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(collectionType, forKey: .collectionType)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(isShared, forKey: .isShared)
        try container.encodeIfPresent(includeInServerCollections, forKey: .includeInServerCollections)
        try container.encodeIfPresent(queryDefinition, forKey: .queryDefinition)
        try container.encodeIfPresent(displayQueryDefinition, forKey: .displayQueryDefinition)
        try container.encodeIfPresent(sortConfig, forKey: .sortConfig)
        try container.encodeIfPresent(posterSourceURL, forKey: .posterSourceURL)
    }
}

/// `PersonalCollectionUpdate`: `updateCollection`. Omitted fields are
/// unchanged. `groupID` is never sent (groups are removed). `poster_source_url`
/// is refused by the server on update — posters change through upload.
nonisolated struct PersonalCollectionUpdate: Encodable, Equatable, Sendable {
    var name: String?
    var description: String?
    var isShared: Bool?
    var includeInServerCollections: Bool?
    var libraryIDs: [String]?
    var maxItems: Int?
    var queryDefinition: WebJSON?
    var displayQueryDefinition: WebJSON?
    var sortConfig: WebJSON?
    var sourceURL: String?
    var syncSchedule: String?

    private enum CodingKeys: String, CodingKey {
        case name, description
        case isShared = "is_shared"
        case includeInServerCollections = "include_in_server_collections"
        case libraryIDs = "library_ids"
        case maxItems = "max_items"
        case queryDefinition = "query_definition"
        case displayQueryDefinition = "display_query_definition"
        case sortConfig = "sort_config"
        case sourceURL = "source_url"
        case syncSchedule = "sync_schedule"
    }

    var isEmpty: Bool {
        name == nil && description == nil && isShared == nil && includeInServerCollections == nil
            && libraryIDs == nil && maxItems == nil && queryDefinition == nil
            && displayQueryDefinition == nil && sortConfig == nil && sourceURL == nil && syncSchedule == nil
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(isShared, forKey: .isShared)
        try container.encodeIfPresent(includeInServerCollections, forKey: .includeInServerCollections)
        try container.encodeIfPresent(libraryIDs, forKey: .libraryIDs)
        try container.encodeIfPresent(maxItems, forKey: .maxItems)
        try container.encodeIfPresent(queryDefinition, forKey: .queryDefinition)
        try container.encodeIfPresent(displayQueryDefinition, forKey: .displayQueryDefinition)
        try container.encodeIfPresent(sortConfig, forKey: .sortConfig)
        try container.encodeIfPresent(sourceURL, forKey: .sourceURL)
        try container.encodeIfPresent(syncSchedule, forKey: .syncSchedule)
    }
}
