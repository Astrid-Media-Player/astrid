//
//  SearchClient.swift
//  Astrid
//

import Foundation

/// Search media scope: the `type` of a catalog search and the `media_scope` of
/// a people search. Covers the scopes Astrid supports; a scope is
/// only offered when the server's search is available, and `video_with_episodes`
/// only when `getCatalogSearchCapabilities.video_with_episodes_scope` says so.
nonisolated enum SearchMediaScope: String, CaseIterable, Sendable {
    case all
    case videoWithEpisodes = "video_with_episodes"
    case video
    case movie
    case series
    case episode
    case audiobook

    static let profileDefaults: Set<String> = [Self.all.rawValue, Self.video.rawValue]

    /// Everything omits the media filter. The combined video scope is optional.
    static func available(serverSupportsVideoWithEpisodes: Bool) -> [SearchMediaScope] {
        var scopes: [SearchMediaScope] = [
            .all, .video,
            .movie,
            .series,
            .episode, .audiobook
        ]
        if serverSupportsVideoWithEpisodes { scopes.insert(.videoWithEpisodes, at: 2) }
        return scopes
    }

    /// The value sent to the server for this scope, or nil for Everything.
    func wireValue(serverSupportsVideoWithEpisodes: Bool) -> String? {
        if self == .all { return nil }
        if self == .videoWithEpisodes, !serverSupportsVideoWithEpisodes { return Self.video.rawValue }
        return rawValue
    }

    /// Whether this scope is a video scope (titles Astrid can play).
    var isVideo: Bool {
        switch self {
        case .videoWithEpisodes, .video, .movie, .series, .episode: true
        default: false
        }
    }
}

/// `getCatalogSearchCapabilities`: what the server's search supports.
///
/// The document names the search provider, scope support, the query-rule
/// feature flags and the ranking session bounds. The client reads all of it
/// so it only offers what the server accepts (older servers return 422 for
/// unsupported parameters) and can tell the person when semantic/hybrid
/// ranking is in use.
nonisolated struct SearchCapabilities: Decodable, Equatable, Sendable {
    let allowed: Bool
    /// `available`, `disabled`, `not_configured` or `unsupported`.
    let state: String
    let videoWithEpisodesScope: Bool
    let peopleMediaScope: Bool
    /// Which search backend actually answers: `postgres` or `meilisearch`.
    let provider: String
    /// Maximum ranked candidates kept for a Meilisearch search window.
    let resultWindowLimit: Int?
    /// Fixed lifetime of a retained ranking session.
    let sessionTTLSeconds: Int?
    /// How many retained ranking sessions an account may hold.
    let maxSessionsPerAccount: Int?
    /// Whether `catalog.query` accepts extended rule fields (title, decade,
    /// runtime, ratings, …).
    let extendedQueryRules: Bool
    /// Whether rule groups accept `keyword` comparisons.
    let keywordRules: Bool
    /// Whether rule groups accept `show_title` comparisons.
    let showTitleRules: Bool
    /// Whether `searchCatalogFacet` accepts `library_ids` and answers ranked
    /// `values`.
    let facetValueSearch: Bool
    /// Whether `queryCatalogLetters` is served for the alphabetical jump bar.
    let letterIndex: Bool
    /// Whether `searchCatalogBoxSets` is served.
    let boxSets: Bool
    /// Whether `listCatalogItemCollections` is served.
    let itemCollections: Bool
    /// Whether person reads accept `prefetch=true`.
    let personPrefetch: Bool
    /// Whether `getCatalogItemsBatch` (`POST /api/v2/catalog/items/batch`) is
    /// served for loading up to 100 catalog cards in one request.
    let itemsBatch: Bool

    private enum CodingKeys: String, CodingKey {
        case allowed
        case state
        case provider
        case videoWithEpisodesScope = "video_with_episodes_scope"
        case peopleMediaScope = "people_media_scope"
        case resultWindowLimit = "result_window_limit"
        case sessionTTLSeconds = "session_ttl_seconds"
        case maxSessionsPerAccount = "max_sessions_per_account"
        case extendedQueryRules = "extended_query_rules"
        case keywordRules = "keyword_rules"
        case showTitleRules = "show_title_rules"
        case facetValueSearch = "facet_value_search"
        case letterIndex = "letter_index"
        case boxSets = "box_sets"
        case itemCollections = "item_collections"
        case personPrefetch = "person_prefetch"
        case itemsBatch = "items_batch"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        allowed = try container.decodeIfPresent(Bool.self, forKey: .allowed) ?? false
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? "unsupported"
        videoWithEpisodesScope = try container.decodeIfPresent(Bool.self, forKey: .videoWithEpisodesScope) ?? false
        peopleMediaScope = try container.decodeIfPresent(Bool.self, forKey: .peopleMediaScope) ?? false
        provider = try container.decodeIfPresent(String.self, forKey: .provider) ?? "postgres"
        resultWindowLimit = try container.decodeIfPresent(Int.self, forKey: .resultWindowLimit)
        sessionTTLSeconds = try container.decodeIfPresent(Int.self, forKey: .sessionTTLSeconds)
        maxSessionsPerAccount = try container.decodeIfPresent(Int.self, forKey: .maxSessionsPerAccount)
        extendedQueryRules = try container.decodeIfPresent(Bool.self, forKey: .extendedQueryRules) ?? false
        keywordRules = try container.decodeIfPresent(Bool.self, forKey: .keywordRules) ?? false
        showTitleRules = try container.decodeIfPresent(Bool.self, forKey: .showTitleRules) ?? false
        facetValueSearch = try container.decodeIfPresent(Bool.self, forKey: .facetValueSearch) ?? false
        letterIndex = try container.decodeIfPresent(Bool.self, forKey: .letterIndex) ?? false
        boxSets = try container.decodeIfPresent(Bool.self, forKey: .boxSets) ?? false
        itemCollections = try container.decodeIfPresent(Bool.self, forKey: .itemCollections) ?? false
        personPrefetch = try container.decodeIfPresent(Bool.self, forKey: .personPrefetch) ?? false
        itemsBatch = try container.decodeIfPresent(Bool.self, forKey: .itemsBatch) ?? false
    }

    init(
        allowed: Bool,
        state: String,
        videoWithEpisodesScope: Bool,
        peopleMediaScope: Bool,
        provider: String = "postgres",
        resultWindowLimit: Int? = nil,
        sessionTTLSeconds: Int? = nil,
        maxSessionsPerAccount: Int? = nil,
        extendedQueryRules: Bool = false,
        keywordRules: Bool = false,
        showTitleRules: Bool = false,
        facetValueSearch: Bool = false,
        letterIndex: Bool = false,
        boxSets: Bool = false,
        itemCollections: Bool = false,
        personPrefetch: Bool = false,
        itemsBatch: Bool = false
    ) {
        self.allowed = allowed
        self.state = state
        self.videoWithEpisodesScope = videoWithEpisodesScope
        self.peopleMediaScope = peopleMediaScope
        self.provider = provider
        self.resultWindowLimit = resultWindowLimit
        self.sessionTTLSeconds = sessionTTLSeconds
        self.maxSessionsPerAccount = maxSessionsPerAccount
        self.extendedQueryRules = extendedQueryRules
        self.keywordRules = keywordRules
        self.showTitleRules = showTitleRules
        self.facetValueSearch = facetValueSearch
        self.letterIndex = letterIndex
        self.boxSets = boxSets
        self.itemCollections = itemCollections
        self.personPrefetch = personPrefetch
        self.itemsBatch = itemsBatch
    }

    var isAvailable: Bool { allowed && state == "available" }
    /// People results are offered only where the server advertises filtered people search.
    var offersPeople: Bool { isAvailable && peopleMediaScope }
    /// Whether the server searches with a Meilisearch backend (which is where
    /// semantic/hybrid ranking runs; PostgreSQL answers keyword-only).
    var usesMeilisearch: Bool { provider == "meilisearch" }
}

/// Which retrieval path served a search, from `search_diagnostics`: `keyword`,
/// `semantic` or `hybrid` after any fallback, and whether semantic ranking was
/// actually used.
nonisolated struct SearchDiagnostics: Decodable, Equatable, Sendable {
    /// The search backend that answered (`postgres` or `meilisearch`).
    let provider: String
    /// `keyword`, `semantic` or `hybrid` after any fallback.
    let mode: String
    /// True only when a semantic/hybrid search succeeded and used the vectors.
    let semanticUsed: Bool
    /// Why the server fell back from semantic/hybrid to keyword, when it did.
    let fallbackReason: String?
    /// Meilisearch ranked-candidate window limit for this search.
    let resultWindowLimit: Int?

    private enum CodingKeys: String, CodingKey {
        case provider, mode
        case semanticUsed = "semantic_used"
        case fallbackReason = "fallback_reason"
        case resultWindowLimit = "result_window_limit"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        provider = try container.decodeIfPresent(String.self, forKey: .provider) ?? "postgres"
        mode = try container.decodeIfPresent(String.self, forKey: .mode) ?? "keyword"
        semanticUsed = try container.decodeIfPresent(Bool.self, forKey: .semanticUsed) ?? false
        fallbackReason = try container.decodeIfPresent(String.self, forKey: .fallbackReason)
        resultWindowLimit = try container.decodeIfPresent(Int.self, forKey: .resultWindowLimit)
    }
}

/// One page of search results.
nonisolated struct SearchPage: Equatable, Sendable {
    let items: [CatalogCard]
    let nextCursor: String?
    let total: Int?
    let totalExact: Bool
    /// Present when a relevance-sorted search ran through a search provider.
    let diagnostics: SearchDiagnostics?

    init(
        items: [CatalogCard],
        nextCursor: String?,
        total: Int?,
        totalExact: Bool,
        diagnostics: SearchDiagnostics? = nil
    ) {
        self.items = items
        self.nextCursor = nextCursor
        self.total = total
        self.totalExact = totalExact
        self.diagnostics = diagnostics
    }
}

extension SearchPage: Decodable {
    private enum CodingKeys: String, CodingKey {
        case items
        case page
        case total
        case totalExact = "total_exact"
        case searchDiagnostics = "search_diagnostics"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([CatalogCard].self, forKey: .items) ?? []
        nextCursor = try container.decodeIfPresent(CursorPage.self, forKey: .page)?.nextCursor
        total = try container.decodeIfPresent(Int.self, forKey: .total)
        totalExact = try container.decodeIfPresent(Bool.self, forKey: .totalExact) ?? false
        diagnostics = try container.decodeIfPresent(SearchDiagnostics.self, forKey: .searchDiagnostics)
    }
}

/// `GET /catalog/search/capabilities` requires a profile, like every search read.
nonisolated struct SearchRequest: Equatable, Sendable {
    let query: String
    let mediaScope: String?
    var cursor: String?
    var limit: Int
    var posterWidth: Int?
    /// Facet filters applied alongside the text query (`genre`, `year_min`…).
    var genre: String?
    var yearMin: Int?
    var yearMax: Int?
    /// Keeps only matches whose sort title starts with this (`name_prefix`);
    /// `#` stands for every initial outside A to Z.
    var namePrefix: String?
}

/// The initial a text search is narrowed to: `#` or a letter A to Z, matched
/// by the server against each title's sort title.
nonisolated struct SearchLetter: Equatable, Sendable {
    let rawValue: String

    init?(_ raw: String) {
        guard raw.utf8.count == 1, raw == "#" || ("A"..."Z").contains(raw) else { return nil }
        rawValue = raw
    }

    var namePrefix: String { rawValue.lowercased() }
}

/// Human labels for the search scope chips: the profile's own library names
/// where one exists ("Films" instead of "Movies", the TV library's name
/// instead of "Shows"), falling back to the standard wording. The
/// terminology follows what the person named their libraries in Silo.
nonisolated struct SearchScopeTitles: Equatable, Sendable {
    /// The first movies library's name, when the profile has one.
    let movies: String?
    /// The first TV-shows library's name, when the profile has one.
    let shows: String?

    init(libraries: [Library]) {
        movies = libraries.first { $0.kind == .movies }.map(\.name)
        shows = libraries.first { $0.kind == .tvShows }.map(\.name)
    }

    init(movies: String? = nil, shows: String? = nil) {
        self.movies = movies
        self.shows = shows
    }

    func title(for scope: SearchMediaScope) -> String {
        switch scope {
        case .all: L10n.string("Everything")
        case .videoWithEpisodes: videoTitle + " + " + L10n.string("Episodes")
        case .video: videoTitle
        case .movie: moviesTitle
        case .series: showsTitle
        case .episode: L10n.string("Episodes")
        case .audiobook: L10n.string("Audiobooks")
        }
    }

    /// "Movies & Shows", with either library's own name where one exists.
    private var videoTitle: String {
        switch (movies, shows) {
        case let (movies?, shows?):
            return String(localized: "\(movies) & \(shows)")
        case let (movies?, nil):
            return movies
        case let (nil, shows?):
            return shows
        case (nil, nil):
            return L10n.string("Movies & Series")
        }
    }

    private var moviesTitle: String {
        movies ?? L10n.string("Movies")
    }

    private var showsTitle: String {
        shows ?? L10n.string("Series")
    }
}

/// One facet value with the number of titles in the scope that carry it.
nonisolated struct SearchFacetValue: Decodable, Equatable, Sendable, Identifiable {
    let value: String
    let count: Int
    var id: String { value }
}

/// `searchCatalogFacet`: ranked facet values for a scope and text query.
nonisolated struct SearchFacets: Decodable, Equatable, Sendable {
    let matches: [String]
    let values: [SearchFacetValue]
    let hasMore: Bool
    let valuesHasMore: Bool

    private enum CodingKeys: String, CodingKey {
        case matches, values
        case hasMore = "has_more"
        case valuesHasMore = "values_has_more"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        matches = try container.decodeIfPresent([String].self, forKey: .matches) ?? []
        values = try container.decodeIfPresent([SearchFacetValue].self, forKey: .values) ?? []
        hasMore = try container.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false
        valuesHasMore = try container.decodeIfPresent(Bool.self, forKey: .valuesHasMore) ?? false
    }

    init(matches: [String] = [], values: [SearchFacetValue] = [], hasMore: Bool = false, valuesHasMore: Bool = false) {
        self.matches = matches
        self.values = values
        self.hasMore = hasMore
        self.valuesHasMore = valuesHasMore
    }
}

nonisolated protocol SearchReading: Sendable {
    func capabilities(_ scope: ProfileScope) async throws -> SearchCapabilities
    func searchTitles(_ scope: ProfileScope, _ request: SearchRequest) async throws -> SearchPage
    func searchPeople(
        _ scope: ProfileScope, query: String, mediaScope: String?, limit: Int
    ) async throws -> [PersonSummary]
    /// `searchCatalogFacet`: typeahead over one facet (`genre`, `studio`, …).
    func facetValues(
        _ scope: ProfileScope, facet: String, mediaScope: String?, query: String, limit: Int
    ) async throws -> SearchFacets
}

extension HomeClient: SearchReading {
    func capabilities(_ scope: ProfileScope) async throws -> SearchCapabilities {
        try await get(
            SiloRequestURL.make(entryPoint: .catalogSearchCapabilities, baseURL: scope.baseURL),
            scope: scope,
            decoding: SearchCapabilities.self
        )
    }

    /// `listCatalogItems` with `source=query` and `q`: the documented text search.
    func searchTitles(_ scope: ProfileScope, _ request: SearchRequest) async throws -> SearchPage {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .catalogBrowse, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        var items = [
            URLQueryItem(name: "q", value: request.query),
            URLQueryItem(name: "limit", value: String(request.limit))
        ]
        if let mediaScope = request.mediaScope { items.append(URLQueryItem(name: "type", value: mediaScope)) }
        if let genre = request.genre { items.append(URLQueryItem(name: "genre", value: genre)) }
        if let yearMin = request.yearMin { items.append(URLQueryItem(name: "year_min", value: String(yearMin))) }
        if let yearMax = request.yearMax { items.append(URLQueryItem(name: "year_max", value: String(yearMax))) }
        if let namePrefix = request.namePrefix {
            items.append(URLQueryItem(name: "name_prefix", value: namePrefix))
        }
        if let cursor = request.cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let posterWidth = request.posterWidth {
            items.append(URLQueryItem(name: "poster_width", value: String(posterWidth)))
        }
        components?.queryItems = items
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let page = try await get(url, scope: scope, decoding: SearchPage.self)
        let namedCards = await namingEpisodeGroups(in: page.items, scope: scope)
        return SearchPage(
            items: namedCards, nextCursor: page.nextCursor, total: page.total,
            totalExact: page.totalExact, diagnostics: page.diagnostics)
    }

    /// `listPeople`: `GET /api/v2/catalog/people` with `q` and `media_scope`.
    func searchPeople(
        _ scope: ProfileScope,
        query: String,
        mediaScope: String?,
        limit: Int
    ) async throws -> [PersonSummary] {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .listPeople, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        var items = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        if let mediaScope { items.append(URLQueryItem(name: "media_scope", value: mediaScope)) }
        components?.queryItems = items
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: PersonList.self).items
    }

    /// `searchCatalogFacet`: `GET /api/v2/catalog/filters/search` for the query
    /// source, with the media scope and facet text.
    func facetValues(
        _ scope: ProfileScope,
        facet: String,
        mediaScope: String?,
        query: String,
        limit: Int
    ) async throws -> SearchFacets {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .catalogFacetSearch, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        var items = [
            URLQueryItem(name: "source", value: "query"),
            URLQueryItem(name: "facet", value: facet),
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        if let mediaScope { items.append(URLQueryItem(name: "type", value: mediaScope)) }
        components?.queryItems = items
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: SearchFacets.self)
    }
}

extension SearchReading {
    /// The scoped searches a test client without a wire can leave unimplemented.
    func capabilities(_ scope: ProfileScope) async throws -> SearchCapabilities {
        SearchCapabilities(allowed: true, state: "available", videoWithEpisodesScope: true, peopleMediaScope: true)
    }

    func searchTitles(_ scope: ProfileScope, _ request: SearchRequest) async throws -> SearchPage {
        throw SiloAPIError.network(URLError(.unsupportedURL))
    }

    func searchPeople(
        _ scope: ProfileScope, query: String, mediaScope: String?, limit: Int
    ) async throws -> [PersonSummary] {
        []
    }

    func facetValues(
        _ scope: ProfileScope, facet: String, mediaScope: String?, query: String, limit: Int
    ) async throws -> SearchFacets {
        SearchFacets()
    }
}
