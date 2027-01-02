//
//  WebCollectionPayloads.swift
//  Astrid
//
//  The collections bridge payloads, in lockstep with the matching payload
//  types in Frontend/src/bridge/types.ts.
//

import Foundation

nonisolated struct WebCollectionCard: Codable, Equatable, Sendable {
    let id: String
    let source: String
    let title: String
    let posterURL: String?
    let itemCount: Int
}

// MARK: - Capabilities

/// `collections.capabilities`: what the server's collections feature offers
/// this profile, flattened for the page.
nonisolated struct WebCollectionCapabilities: Codable, Equatable, Sendable {
    let available: Bool
    let state: String
    let canCreate: Bool
    let loginSharing: Bool
    let imports: Bool
    let importSources: [String]
    let artwork: Bool
    let itemReorder: Bool
    let displayFilterFields: [String]
    let displayFilterPresets: WebCollectionDisplayFilterPresets
    let collectionDefaultSort: Bool
    let collectionSortPreferences: Bool
    let sortPreferenceKinds: [String]
    let mdblistSearch: Bool
    let mdblistAccountLists: Bool
    let mdblistAccountListsConnectable: Bool
    let syncScheduleEditable: Bool
    let containsItem: Bool
    let previewPosters: Bool
    let posterCollages: Bool
    let scheduleTimeZone: String?
    let revision: String
}

nonisolated struct WebCollectionDisplayFilterPresets: Codable, Equatable, Sendable {
    let watched: [String]
    let media: [String]
}

// MARK: - Collection (card + editor)

/// One collection as the list and editor paylods carry it.
nonisolated struct WebCollection: Codable, Equatable, Sendable {
    let id: String
    let profileID: String
    let creatorProfileID: String
    let name: String
    let description: String
    /// `manual`, `smart`, or an import source (`mdblist`, `tmdb`, `tmdb_list`).
    let collectionType: String
    let isShared: Bool
    /// Whether the acting profile created and may change it.
    let isOwned: Bool
    let itemCount: Int
    let includeInServerCollections: Bool
    let posterURL: String?
    let posterIsCollage: Bool
    let sortOrder: Int
    let sourceURL: String
    let syncSchedule: String
    let syncCadence: String
    let nextSyncAt: String?
    let lastSyncAt: String?
    let lastSyncStatus: String
    let lastSyncMessage: String
    let createdAt: String
    let updatedAt: String
    /// Stored smart query (`query_definition`), when the collection is smart.
    let queryDefinition: WebJSON?
    /// Stored display filter (`display_query_definition`), when any.
    let displayQueryDefinition: WebJSON?
    /// Stored default sort (`sort_config`), when any.
    let sortConfig: WebJSON?
    /// The creator's name for a shared collection, resolved natively.
    let creatorName: String?
    /// Present only for `listCollections` with `contains_item`.
    let contains: Bool?
}

/// A server (library) collection card.
nonisolated struct WebServerCollection: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let posterURL: String?
    let posterIsCollage: Bool
    let itemCount: Int
    let libraryID: String?
    let backdropURL: String?
}

nonisolated struct WebServerCollectionLibrary: Codable, Equatable, Sendable {
    let libraryID: String
    let libraryName: String
    let totalCount: Int
    let collections: [WebServerCollection]
}

nonisolated struct WebSharedCollectionGroup: Codable, Equatable, Sendable {
    let creatorProfileID: String
    let creatorName: String?
    let collections: [WebCollection]
}

/// `collections.list`: the Collections page's payload.
nonisolated struct WebCollectionsState: Codable, Equatable, Sendable {
    static let schemaVersion = "collections.state.v1"

    let schema: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let capabilities: WebCollectionCapabilities?
    let own: [WebCollection]
    let shared: [WebSharedCollectionGroup]
    let serverLibraries: [WebServerCollectionLibrary]

    init(
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        capabilities: WebCollectionCapabilities?,
        own: [WebCollection],
        shared: [WebSharedCollectionGroup],
        serverLibraries: [WebServerCollectionLibrary]
    ) {
        schema = Self.schemaVersion
        self.loading = loading
        self.failure = failure
        self.capabilities = capabilities
        self.own = own
        self.shared = shared
        self.serverLibraries = serverLibraries
    }
}

// MARK: - Editor state

/// One row of a collection's titles in the paged grid, with the collection
/// membership facts an editor row needs.
nonisolated struct WebCollectionItem: Codable, Equatable, Sendable {
    let itemID: String
    let title: String
    let kind: String
    /// An episode's show, and its line under the show's name (`CatalogCard`).
    /// Absent on other kinds. An episode whose show is unknown has only the line.
    let seriesTitle: String?
    let seriesID: String?
    let episodeLine: String?
    /// `episodeLine` with a short code, for the tile.
    let compactEpisodeLine: String?
    let year: Int?
    let posterURL: String?
    var posterIsEpisodeStill: Bool?
    var positionSeconds: Double?
    var isInProgress: Bool?
    let overview: String
    let isSeries: Bool
    let isDirectlyPlayable: Bool
    /// The viewer's flags for the title (watched, favourite, watchlist), so
    /// the card's context menu reads "Remove from Favourites" etc.
    let userState: WebCardUserState?
    /// Whether the acting profile can remove this title (owner, manual).
    let canRemove: Bool

    init(
        itemID: String, title: String, kind: String,
        seriesTitle: String? = nil, seriesID: String? = nil, episodeLine: String? = nil,
        compactEpisodeLine: String? = nil,
        year: Int?, posterURL: String?,
        posterIsEpisodeStill: Bool? = nil, positionSeconds: Double? = nil,
        isInProgress: Bool? = nil,
        overview: String, isSeries: Bool, isDirectlyPlayable: Bool,
        userState: WebCardUserState? = nil, canRemove: Bool
    ) {
        self.itemID = itemID
        self.title = title
        self.kind = kind
        self.seriesTitle = seriesTitle
        self.seriesID = seriesID
        self.episodeLine = episodeLine
        self.compactEpisodeLine = compactEpisodeLine
        self.year = year
        self.posterURL = posterURL
        self.posterIsEpisodeStill = posterIsEpisodeStill
        self.positionSeconds = positionSeconds
        self.isInProgress = isInProgress
        self.overview = overview
        self.isSeries = isSeries
        self.isDirectlyPlayable = isDirectlyPlayable
        self.userState = userState
        self.canRemove = canRemove
    }
}

/// `collections.detail`: the collection editor/detail page's payload.
nonisolated struct WebCollectionDetailState: Codable, Equatable, Sendable {
    static let schemaVersion = "collection.detail.v1"

    let schema: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let source: String
    let collectionID: String
    /// The collection record, when it is a personal collection.
    let collection: WebCollection?
    /// A server collection's card, when reading a server collection.
    let serverCollection: WebServerCollection?
    /// Whether the acting profile may change this collection.
    let canEdit: Bool
    let capabilities: WebCollectionCapabilities?
    // Titles
    let items: [WebCollectionItem]
    let itemsLoading: Bool
    let itemsError: String?
    let total: Int
    let totalExact: Bool
    let hasMoreItems: Bool
    let isLoadingMoreItems: Bool
    /// Item IDs in flight (add / remove).
    let busyItemIDs: [String]
    /// The editable manual item order (own manual collection only).
    let itemsOrder: [String]
    // Editor state
    let isSaving: Bool
    let errorMessage: String?
    /// The notice confirms work that left something out.
    let noticeIsWarning: Bool
    let notice: String?
    let hasConflict: Bool
    // Smart preview
    let preview: WebCollectionPreview?
    let previewLoading: Bool
    let previewError: String?
    // Title search (add titles)
    let searchQuery: String
    let searchResults: [WebCollectionSearchResult]
    let searchLoading: Bool

    init(
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        source: String,
        collectionID: String,
        collection: WebCollection?,
        serverCollection: WebServerCollection?,
        canEdit: Bool,
        capabilities: WebCollectionCapabilities?,
        items: [WebCollectionItem],
        itemsLoading: Bool,
        itemsError: String?,
        total: Int,
        totalExact: Bool,
        hasMoreItems: Bool,
        isLoadingMoreItems: Bool,
        busyItemIDs: [String],
        itemsOrder: [String],
        isSaving: Bool,
        errorMessage: String?,
        noticeIsWarning: Bool = false,
        notice: String?,
        hasConflict: Bool,
        preview: WebCollectionPreview?,
        previewLoading: Bool,
        previewError: String?,
        searchQuery: String,
        searchResults: [WebCollectionSearchResult],
        searchLoading: Bool
    ) {
        schema = Self.schemaVersion
        self.loading = loading
        self.failure = failure
        self.source = source
        self.collectionID = collectionID
        self.collection = collection
        self.serverCollection = serverCollection
        self.canEdit = canEdit
        self.capabilities = capabilities
        self.items = items
        self.itemsLoading = itemsLoading
        self.itemsError = itemsError
        self.total = total
        self.totalExact = totalExact
        self.hasMoreItems = hasMoreItems
        self.isLoadingMoreItems = isLoadingMoreItems
        self.busyItemIDs = busyItemIDs
        self.itemsOrder = itemsOrder
        self.isSaving = isSaving
        self.errorMessage = errorMessage
        self.noticeIsWarning = noticeIsWarning
        self.notice = notice
        self.hasConflict = hasConflict
        self.preview = preview
        self.previewLoading = previewLoading
        self.previewError = previewError
        self.searchQuery = searchQuery
        self.searchResults = searchResults
        self.searchLoading = searchLoading
    }
}

nonisolated struct WebCollectionPreview: Codable, Equatable, Sendable {
    let items: [WebCollectionPreviewItem]
    let total: Int
}

nonisolated struct WebCollectionPreviewItem: Codable, Equatable, Sendable, Identifiable {
    let itemID: String
    let title: String
    let kind: String
    let posterURL: String?
    var id: String { itemID }
}

nonisolated struct WebCollectionSearchResult: Codable, Equatable, Sendable {
    let itemID: String
    let title: String
    let kind: String
    let subtitle: String?
    let posterURL: String?
    var posterIsEpisodeStill: Bool?
    var positionSeconds: Double?
    var isInProgress: Bool?
    var userState: WebCardUserState?
    let isSeries: Bool
}

// MARK: - Templates / discovery

nonisolated struct WebCollectionTemplate: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let description: String
    let source: String
    let mediaKind: String
    let category: String
    let posterPath: String?
    let defaultLimit: Int?
    let defaultSyncSchedule: String?
    let mdblistURL: String?
    let tmdbListURL: String?
    let tmdbPreset: String?
    let tmdbMediaType: String?
    let tmdbTimeWindow: String?
}

nonisolated struct WebMDBListAccountList: Codable, Equatable, Sendable {
    let name: String
    let url: String
    let mediaTypes: [String]
    let itemCount: Int
    let isPrivate: Bool
    let isDynamic: Bool
    let isOwned: Bool
}

nonisolated struct WebMDBListList: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let userName: String
    let description: String
    let mediaType: String
    let itemCount: Int
    let likes: Int
    let url: String
}

/// `collections.discovery`: the "Synced list" step's picks.
nonisolated struct WebCollectionDiscoveryState: Codable, Equatable, Sendable {
    static let schemaVersion = "collections.discovery.v1"

    let schema: String
    let loading: Bool
    let errorMessage: String?
    let templates: [WebCollectionTemplate]
    let accountLists: [WebMDBListAccountList]
    let accountListsConfigured: Bool
    let topLists: [WebMDBListList]
    let topListsConfigured: Bool
    let searchResults: [WebMDBListList]
    let searchConfigured: Bool
    let isSearching: Bool
}

/// `collections.titleCollections`: the "Also in" row on a title page.
nonisolated struct WebTitleCollectionsState: Codable, Equatable, Sendable {
    static let schemaVersion = "collections.title.v1"

    let schema: String
    let itemID: String
    let loading: WebLoadingState
    let errorMessage: String?
    let collections: [WebServerCollection]
    /// When one collection holds the title, up to six of its other titles.
    let previewItems: [WebCatalogCard]

    init(
        itemID: String, loading: WebLoadingState, errorMessage: String?,
        collections: [WebServerCollection], previewItems: [WebCatalogCard]
    ) {
        schema = Self.schemaVersion
        self.itemID = itemID
        self.loading = loading
        self.errorMessage = errorMessage
        self.collections = collections
        self.previewItems = previewItems
    }
}
