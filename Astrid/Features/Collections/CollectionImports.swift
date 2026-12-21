//
//  CollectionImports.swift
//  Astrid
//
//  Collection import sources: sync results, MDBList discovery, templates and
//  the import bodies, plus server collections and the sort preference.
//
//  Shapes follow `contracts/api/v2/openapi.json` and `docs/collections-api.md` /
//  `docs/catalog-api.md` of https://github.com/Silo-Server/silo-server
//  (inspected 2026-12-15).
//

import Foundation

// MARK: - Sync / import

/// `CollectionSyncResult`: the outcome of one `syncCollection`.
nonisolated struct CollectionSyncResult: Decodable, Equatable, Sendable {
    let status: String
    let message: String
    let itemsMatched: Int
    let itemsUnmatched: Int
    let startedAt: String
    let completedAt: String

    private enum CodingKeys: String, CodingKey {
        case status, message
        case itemsMatched = "items_matched"
        case itemsUnmatched = "items_unmatched"
        case startedAt = "started_at"
        case completedAt = "completed_at"
    }

    init(
        status: String, message: String = "", itemsMatched: Int = 0, itemsUnmatched: Int = 0,
        startedAt: String = "", completedAt: String = ""
    ) {
        self.status = status
        self.message = message
        self.itemsMatched = itemsMatched
        self.itemsUnmatched = itemsUnmatched
        self.startedAt = startedAt
        self.completedAt = completedAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
        message = try container.decodeIfPresent(String.self, forKey: .message) ?? ""
        itemsMatched = try container.decodeIfPresent(Int.self, forKey: .itemsMatched) ?? 0
        itemsUnmatched = try container.decodeIfPresent(Int.self, forKey: .itemsUnmatched) ?? 0
        startedAt = try container.decodeIfPresent(String.self, forKey: .startedAt) ?? ""
        completedAt = try container.decodeIfPresent(String.self, forKey: .completedAt) ?? ""
    }
}

/// `CollectionImportResult`: `importMDBListCollection`, `importTMDBCollection`,
/// `importTMDBListCollection`.
nonisolated struct CollectionImportResult: Decodable, Equatable, Sendable {
    let collection: PersonalCollection
    /// Absent when the first sync could not run.
    let sync: CollectionSyncResult?

    private enum CodingKeys: String, CodingKey { case collection, sync }

    init(collection: PersonalCollection, sync: CollectionSyncResult? = nil) {
        self.collection = collection
        self.sync = sync
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        collection = try container.decode(PersonalCollection.self, forKey: .collection)
        sync = try container.decodeIfPresent(CollectionSyncResult.self, forKey: .sync)
    }
}

/// `MDBListCollectionImport` / `TMDBCollectionImport` / `TMDBListCollectionImport`
/// share most members; one body type carries the union the three routes accept.
nonisolated struct CollectionImportBody: Encodable, Equatable, Sendable {
    var url: String?
    var preset: String?
    var mediaType: String?
    var timeWindow: String?
    var title: String?
    var description: String?
    var isShared: Bool?
    var libraryIDs: [String]?
    var limit: Int?
    var syncSchedule: String?
    var posterURL: String?
    var displayQueryDefinition: WebJSON?
    var sortConfig: WebJSON?

    private enum CodingKeys: String, CodingKey {
        case url, preset, title, description, limit
        case mediaType = "media_type"
        case timeWindow = "time_window"
        case isShared = "is_shared"
        case libraryIDs = "library_ids"
        case syncSchedule = "sync_schedule"
        case posterURL = "poster_url"
        case displayQueryDefinition = "display_query_definition"
        case sortConfig = "sort_config"
    }

    init(
        url: String? = nil,
        preset: String? = nil,
        mediaType: String? = nil,
        timeWindow: String? = nil,
        title: String? = nil,
        description: String? = nil,
        isShared: Bool? = nil,
        libraryIDs: [String]? = nil,
        limit: Int? = nil,
        syncSchedule: String? = nil,
        posterURL: String? = nil,
        displayQueryDefinition: WebJSON? = nil,
        sortConfig: WebJSON? = nil
    ) {
        self.url = url
        self.preset = preset
        self.mediaType = mediaType
        self.timeWindow = timeWindow
        self.title = title
        self.description = description
        self.isShared = isShared
        self.libraryIDs = libraryIDs
        self.limit = limit
        self.syncSchedule = syncSchedule
        self.posterURL = posterURL
        self.displayQueryDefinition = displayQueryDefinition
        self.sortConfig = sortConfig
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(url, forKey: .url)
        try container.encodeIfPresent(preset, forKey: .preset)
        try container.encodeIfPresent(mediaType, forKey: .mediaType)
        try container.encodeIfPresent(timeWindow, forKey: .timeWindow)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(isShared, forKey: .isShared)
        try container.encodeIfPresent(libraryIDs, forKey: .libraryIDs)
        try container.encodeIfPresent(limit, forKey: .limit)
        try container.encodeIfPresent(syncSchedule, forKey: .syncSchedule)
        try container.encodeIfPresent(posterURL, forKey: .posterURL)
        try container.encodeIfPresent(displayQueryDefinition, forKey: .displayQueryDefinition)
        try container.encodeIfPresent(sortConfig, forKey: .sortConfig)
    }
}

/// `MDBListList`: one MDBList list from discovery search or top lists.
nonisolated struct MDBListList: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let userID: String
    let userName: String
    let name: String
    let slug: String
    let description: String
    let mediaType: String
    let items: Int
    let likes: Int
    let url: String

    private enum CodingKeys: String, CodingKey {
        case id, name, slug, description, items, likes, url
        case userID = "user_id"
        case userName = "user_name"
        case mediaType = "media_type"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        userID = try container.decodeIfPresent(String.self, forKey: .userID) ?? ""
        userName = try container.decodeIfPresent(String.self, forKey: .userName) ?? ""
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        slug = try container.decodeIfPresent(String.self, forKey: .slug) ?? ""
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        mediaType = try container.decodeIfPresent(String.self, forKey: .mediaType) ?? ""
        items = try container.decodeIfPresent(Int.self, forKey: .items) ?? 0
        likes = try container.decodeIfPresent(Int.self, forKey: .likes) ?? 0
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
    }
}

/// `MDBListListCollection`: `searchMDBListLists` / `listTopMDBListLists`.
nonisolated struct MDBListListCollection: Decodable, Equatable, Sendable {
    let configured: Bool
    let items: [MDBListList]
    let page: PageInfo?

    private enum CodingKeys: String, CodingKey { case configured, items, page }

    init(configured: Bool = false, items: [MDBListList] = [], page: PageInfo? = nil) {
        self.configured = configured
        self.items = items
        self.page = page
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        configured = try container.decodeIfPresent(Bool.self, forKey: .configured) ?? false
        items = try container.decodeIfPresent([MDBListList].self, forKey: .items) ?? []
        page = try container.decodeIfPresent(PageInfo.self, forKey: .page)
    }
}

/// `MDBListAccountList`: one list of the profile's own MDBList account.
nonisolated struct MDBListAccountList: Decodable, Equatable, Sendable, Identifiable {
    let name: String
    let url: String
    let mediaTypes: [String]
    let items: Int
    let isPrivate: Bool
    let isDynamic: Bool
    let isOwned: Bool

    var id: String { url }

    private enum CodingKeys: String, CodingKey {
        case name, url, items
        case mediaTypes = "media_types"
        case isPrivate = "private"
        case isDynamic = "dynamic"
        case isOwned = "owned"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        mediaTypes = try container.decodeIfPresent([String].self, forKey: .mediaTypes) ?? []
        items = try container.decodeIfPresent(Int.self, forKey: .items) ?? 0
        isPrivate = try container.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
        isDynamic = try container.decodeIfPresent(Bool.self, forKey: .isDynamic) ?? false
        isOwned = try container.decodeIfPresent(Bool.self, forKey: .isOwned) ?? false
    }
}

/// `MDBListAccountListCollection`: `listMyMDBListLists`.
nonisolated struct MDBListAccountListCollection: Decodable, Equatable, Sendable {
    let configured: Bool
    let items: [MDBListAccountList]
    let page: PageInfo?

    private enum CodingKeys: String, CodingKey { case configured, items, page }

    init(configured: Bool = false, items: [MDBListAccountList] = [], page: PageInfo? = nil) {
        self.configured = configured
        self.items = items
        self.page = page
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        configured = try container.decodeIfPresent(Bool.self, forKey: .configured) ?? false
        items = try container.decodeIfPresent([MDBListAccountList].self, forKey: .items) ?? []
        page = try container.decodeIfPresent(PageInfo.self, forKey: .page)
    }
}

// MARK: - Templates

/// Template source specs (`CollectionTemplate`'s `mdblist`, `tmdb`, `tmdb_list`).
nonisolated struct TemplateMDBListSpec: Decodable, Sendable { let url: String? }
nonisolated struct TemplateTMDBListSpec: Decodable, Sendable { let url: String? }
nonisolated struct TemplateTMDBSpec: Decodable, Sendable {
    let preset: String?
    let mediaType: String?
    let timeWindow: String?

    private enum CodingKeys: String, CodingKey {
        case preset
        case mediaType = "media_type"
        case timeWindow = "time_window"
    }
}

/// `CollectionTemplate`: one curated import preset.
nonisolated struct CollectionTemplate: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let description: String
    let icon: String
    let category: String
    let source: String
    let mediaKind: String
    let defaultLimit: Int?
    let defaultSyncSchedule: String?
    let posterPath: String?
    let requiresProfile: Bool
    let mdblistURL: String?
    let tmdbListURL: String?
    let tmdbPreset: String?
    let tmdbMediaType: String?
    let tmdbTimeWindow: String?

    private enum CodingKeys: String, CodingKey {
        case id, title, description, icon, category, source
        case mediaKind = "media_kind"
        case defaultLimit = "default_limit"
        case defaultSyncSchedule = "default_sync_schedule"
        case posterPath = "poster_path"
        case requiresProfile = "requires_profile"
        case mdblist, tmdb, tmdbList = "tmdb_list"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        icon = try container.decodeIfPresent(String.self, forKey: .icon) ?? ""
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? ""
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? ""
        mediaKind = try container.decodeIfPresent(String.self, forKey: .mediaKind) ?? ""
        defaultLimit = try container.decodeIfPresent(Int.self, forKey: .defaultLimit)
        defaultSyncSchedule = try container.decodeIfPresent(String.self, forKey: .defaultSyncSchedule)
        posterPath = try container.decodeIfPresent(String.self, forKey: .posterPath)
        requiresProfile = try container.decodeIfPresent(Bool.self, forKey: .requiresProfile) ?? false
        mdblistURL = try container.decodeIfPresent(TemplateMDBListSpec.self, forKey: .mdblist)?.url
        tmdbListURL = try container.decodeIfPresent(TemplateTMDBListSpec.self, forKey: .tmdbList)?.url
        let tmdb = try container.decodeIfPresent(TemplateTMDBSpec.self, forKey: .tmdb)
        tmdbPreset = tmdb?.preset
        tmdbMediaType = tmdb?.mediaType
        tmdbTimeWindow = tmdb?.timeWindow
    }

    /// A template appears as a pick only when its source is one of the
    /// caller's `import_sources` and it needs no profile (catalog-api.md).
    func isPickable(importSources: [String]) -> Bool {
        guard importSources.contains(source), !requiresProfile else { return false }
        if source == "mdblist" || source == "tmdb_list" {
            // Named lists only: a "bring your own list" template has no URL.
            let url = source == "mdblist" ? mdblistURL : tmdbListURL
            return !(url ?? "").isEmpty
        }
        if source == "tmdb" { return !(tmdbPreset ?? "").isEmpty }
        return false
    }
}

nonisolated struct CollectionTemplateCategory: Decodable, Equatable, Sendable, Identifiable {
    let category: String
    let label: String
    let templates: [CollectionTemplate]
    var id: String { category }

    init(category: String, label: String, templates: [CollectionTemplate] = []) {
        self.category = category
        self.label = label
        self.templates = templates
    }
}

/// `CollectionTemplateCatalog`: `listCollectionTemplates`.
nonisolated struct CollectionTemplateCatalog: Decodable, Equatable, Sendable {
    let categories: [CollectionTemplateCategory]

    private enum CodingKeys: String, CodingKey { case categories }

    init(categories: [CollectionTemplateCategory] = []) {
        self.categories = categories
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        categories = try container.decodeIfPresent([CollectionTemplateCategory].self, forKey: .categories) ?? []
    }
}
