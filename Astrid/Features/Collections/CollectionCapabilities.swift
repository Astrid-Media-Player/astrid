//
//  CollectionCapabilities.swift
//  Astrid
//
//  Silo collection capabilities: `getCollectionCapabilities`.
//
//  Shapes follow `contracts/api/v2/openapi.json` and `docs/collections-api.md` /
//  `docs/catalog-api.md` of https://github.com/Silo-Server/silo-server
//  (inspected 2026-12-15). Decoders tolerate unknown future members and
//  missing optional members so a newer server never fails Astrid's decode.
//

import Foundation

// MARK: - Capability read

/// `getCollectionCapabilities`: the server and acting profile's collection
/// feature availability.
nonisolated protocol CollectionCapabilityReading: Sendable {
    func collectionCapabilities(_ scope: ProfileScope) async throws -> CollectionCapabilities
}

// MARK: - Collection capabilities

/// `getCollectionCapabilities`: the collection features this server supports.
/// Only the members the app offers are kept; everything else is ignored.
nonisolated struct CollectionCapabilities: Decodable, Equatable, Sendable {
    /// Support and configuration state, not health.
    let state: String
    /// Whether the current principal may use the capability.
    let allowed: Bool
    /// The caller may create a collection, and `createCollection` stores its
    /// description.
    let createDescription: Bool
    /// The model where a collection is private to its creator or shared with
    /// every profile on the login, and only the creator changes it.
    let loginSharing: Bool
    let imports: Bool
    /// Import sources the caller may create from (`mdblist`, `tmdb`, `tmdb_list`).
    let importSources: [String]
    /// The caller may upload and remove collection artwork.
    let artwork: Bool
    /// The caller may reorder collection items.
    let itemReorder: Bool
    /// Catalog query fields a display filter may use.
    let displayFilterFields: [String]
    /// Preset values for the display filter's watched and media fragments.
    let displayFilterPresets: CollectionDisplayFilterPresets
    let collectionDefaultSort: Bool
    let collectionSortPreferences: Bool
    let sortPreferenceKinds: [String]
    /// `mdblist_search` / `listTopMDBListLists` return lists.
    let mdblistSearch: Bool
    /// The profile's own MDBList account lists are readable.
    let mdblistAccountLists: Bool
    let mdblistAccountListsConnectable: Bool
    /// `updateCollection` accepts `sync_schedule`.
    let syncScheduleEditable: Bool
    /// `listCollections` accepts `contains_item`.
    let containsItem: Bool
    /// Preview items carry `poster_url`.
    let previewPosters: Bool
    /// Collections with no uploaded poster show a collage.
    let posterCollages: Bool
    /// `schedule_time_zone`: the node's current zone for cron schedules.
    let scheduleTimeZone: CollectionScheduleTimeZone?
    /// `patchCollectionItems` adds and removes many titles in one transaction.
    let itemsBatch: Bool
    /// The most titles one `patchCollectionItems` request accepts, when stated.
    let maxItemsPerPatch: Int?
    let revision: String

    /// The caller may use the collections feature at all. Silo's common
    /// capability contract treats every state other than `available` (and an
    /// unknown future state) as unavailable.
    var isAvailable: Bool { allowed && state == "available" }

    private enum CodingKeys: String, CodingKey {
        case state, allowed, imports, artwork, revision
        case createDescription = "create_description"
        case loginSharing = "login_sharing"
        case importSources = "import_sources"
        case itemReorder = "item_reorder"
        case displayFilterFields = "display_filter_fields"
        case displayFilterPresets = "display_filter_presets"
        case collectionDefaultSort = "collection_default_sort"
        case collectionSortPreferences = "collection_sort_preferences"
        case sortPreferenceKinds = "sort_preference_kinds"
        case mdblistSearch = "mdblist_search"
        case mdblistAccountLists = "mdblist_account_lists"
        case mdblistAccountListsConnectable = "mdblist_account_lists_connectable"
        case syncScheduleEditable = "sync_schedule_editable"
        case containsItem = "contains_item"
        case previewPosters = "preview_posters"
        case posterCollages = "poster_collages"
        case scheduleTimeZone = "schedule_time_zone"
        case itemsBatch = "items_batch"
        case maxItemsPerPatch = "max_items_per_patch"
    }

    init(
        state: String,
        allowed: Bool,
        createDescription: Bool = false,
        loginSharing: Bool = false,
        imports: Bool = false,
        importSources: [String] = [],
        artwork: Bool = false,
        itemReorder: Bool = false,
        displayFilterFields: [String] = [],
        displayFilterPresets: CollectionDisplayFilterPresets = .init(),
        collectionDefaultSort: Bool = false,
        collectionSortPreferences: Bool = false,
        sortPreferenceKinds: [String] = [],
        mdblistSearch: Bool = false,
        mdblistAccountLists: Bool = false,
        mdblistAccountListsConnectable: Bool = false,
        syncScheduleEditable: Bool = false,
        containsItem: Bool = false,
        previewPosters: Bool = false,
        posterCollages: Bool = false,
        scheduleTimeZone: CollectionScheduleTimeZone? = nil,
        itemsBatch: Bool = false,
        maxItemsPerPatch: Int? = nil,
        revision: String = ""
    ) {
        self.state = state
        self.allowed = allowed
        self.createDescription = createDescription
        self.loginSharing = loginSharing
        self.imports = imports
        self.importSources = importSources
        self.artwork = artwork
        self.itemReorder = itemReorder
        self.displayFilterFields = displayFilterFields
        self.displayFilterPresets = displayFilterPresets
        self.collectionDefaultSort = collectionDefaultSort
        self.collectionSortPreferences = collectionSortPreferences
        self.sortPreferenceKinds = sortPreferenceKinds
        self.mdblistSearch = mdblistSearch
        self.mdblistAccountLists = mdblistAccountLists
        self.mdblistAccountListsConnectable = mdblistAccountListsConnectable
        self.syncScheduleEditable = syncScheduleEditable
        self.containsItem = containsItem
        self.previewPosters = previewPosters
        self.posterCollages = posterCollages
        self.scheduleTimeZone = scheduleTimeZone
        self.itemsBatch = itemsBatch
        self.maxItemsPerPatch = maxItemsPerPatch
        self.revision = revision
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? "unsupported"
        allowed = try container.decodeIfPresent(Bool.self, forKey: .allowed) ?? false
        createDescription = try container.decodeIfPresent(Bool.self, forKey: .createDescription) ?? false
        loginSharing = try container.decodeIfPresent(Bool.self, forKey: .loginSharing) ?? false
        imports = try container.decodeIfPresent(Bool.self, forKey: .imports) ?? false
        importSources = try container.decodeIfPresent([String].self, forKey: .importSources) ?? []
        artwork = try container.decodeIfPresent(Bool.self, forKey: .artwork) ?? false
        itemReorder = try container.decodeIfPresent(Bool.self, forKey: .itemReorder) ?? false
        displayFilterFields = try container.decodeIfPresent([String].self, forKey: .displayFilterFields) ?? []
        displayFilterPresets = try container.decodeIfPresent(CollectionDisplayFilterPresets.self, forKey: .displayFilterPresets)
            ?? CollectionDisplayFilterPresets()
        collectionDefaultSort = try container.decodeIfPresent(Bool.self, forKey: .collectionDefaultSort) ?? false
        collectionSortPreferences = try container.decodeIfPresent(Bool.self, forKey: .collectionSortPreferences) ?? false
        sortPreferenceKinds = try container.decodeIfPresent([String].self, forKey: .sortPreferenceKinds) ?? []
        mdblistSearch = try container.decodeIfPresent(Bool.self, forKey: .mdblistSearch) ?? false
        mdblistAccountLists = try container.decodeIfPresent(Bool.self, forKey: .mdblistAccountLists) ?? false
        mdblistAccountListsConnectable = try container.decodeIfPresent(Bool.self, forKey: .mdblistAccountListsConnectable) ?? false
        syncScheduleEditable = try container.decodeIfPresent(Bool.self, forKey: .syncScheduleEditable) ?? false
        containsItem = try container.decodeIfPresent(Bool.self, forKey: .containsItem) ?? false
        previewPosters = try container.decodeIfPresent(Bool.self, forKey: .previewPosters) ?? false
        posterCollages = try container.decodeIfPresent(Bool.self, forKey: .posterCollages) ?? false
        scheduleTimeZone = try container.decodeIfPresent(CollectionScheduleTimeZone.self, forKey: .scheduleTimeZone)
        itemsBatch = try container.decodeIfPresent(Bool.self, forKey: .itemsBatch) ?? false
        maxItemsPerPatch = try container.decodeIfPresent(Int.self, forKey: .maxItemsPerPatch)
        revision = try container.decodeIfPresent(String.self, forKey: .revision) ?? ""
    }
}

/// The display filter's allowed presets (`display_filter_presets`).
nonisolated struct CollectionDisplayFilterPresets: Decodable, Equatable, Sendable {
    let watched: [String]
    let media: [String]

    init(watched: [String] = ["all", "watched", "unwatched"], media: [String] = ["all", "movie", "series"]) {
        self.watched = watched
        self.media = media
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        watched = try container.decodeIfPresent([String].self, forKey: .watched) ?? ["all", "watched", "unwatched"]
        media = try container.decodeIfPresent([String].self, forKey: .media) ?? ["all", "movie", "series"]
    }

    private enum CodingKeys: String, CodingKey { case watched, media }
}

/// The answering node's time zone for cron collection schedules.
nonisolated struct CollectionScheduleTimeZone: Decodable, Equatable, Sendable {
    let utcOffset: String
    let abbreviation: String
    let name: String?

    private enum CodingKeys: String, CodingKey {
        case utcOffset = "utc_offset"
        case abbreviation
        case name
    }
}
