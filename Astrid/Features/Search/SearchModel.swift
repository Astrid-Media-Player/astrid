//
//  SearchModel.swift
//  Astrid
//

import Foundation
import Observation

/// One text search over the catalog: titles and, where the server advertises
/// filtered people search, people.
///
/// Every new query or scope replaces the previous result, so a slow earlier
/// answer can never overwrite a newer search. Pages are appended and never
/// re-requested; a card repeated across pages is shown once.
/// The first batch for an empty search field.
nonisolated struct SearchSuggestionBatch: Equatable, Sendable {
    let topResults: [CatalogCard]
    let people: [PersonSummary]
    let scopesAvailable: Bool
}

@MainActor
@Observable
final class SearchModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    private(set) var query = ""
    private(set) var scope: SearchMediaScope = .video
    private(set) var capabilities: SearchCapabilities?
    private(set) var loading: Loading = .idle
    private(set) var items: [CatalogCard] = []
    private(set) var people: [PersonSummary] = []
    private(set) var total: Int?
    private(set) var totalExact = false
    private(set) var isLoadingMore = false
    /// Which retrieval path served the latest search (`keyword`, `semantic`
    /// or `hybrid`) and whether semantic ranking was used, from the server's
    /// `search_diagnostics`.
    private(set) var diagnostics: SearchDiagnostics?
    /// The genre filter applied to the current search, if any.
    private(set) var genreFilter: String?

    /// The page size for a search.
    static let pageSize = 60
    static let peopleLimit = 20
    static let suggestionsLimit = 8
    static let suggestionsPeopleLimit = 6
    static let facetLimit = 12
    /// The people contract caps `q` at 200 characters; titles are trimmed to the same.
    static let maxQueryLength = 200

    @ObservationIgnored private let client: any SearchReading
    @ObservationIgnored private let scopeProvider: @MainActor () async -> ProfileScope?
    @ObservationIgnored private let posterWidth: @MainActor () -> Int?
    @ObservationIgnored private var nextCursor: String?
    @ObservationIgnored private var seen: Set<String> = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var capabilityRead: Task<SearchCapabilities?, Never>?

    init(
        client: any SearchReading,
        scope: @escaping @MainActor () async -> ProfileScope?,
        posterWidth: @escaping @MainActor () -> Int?
    ) {
        self.client = client
        self.scopeProvider = scope
        self.posterWidth = posterWidth
    }

    var canLoadMore: Bool { nextCursor != nil && loading == .loaded }
    var hasQuery: Bool { !query.isEmpty }
    var isEmpty: Bool { loading == .loaded && items.isEmpty && people.isEmpty }
    var scopes: [SearchMediaScope] {
        SearchMediaScope.available(serverSupportsVideoWithEpisodes: videoWithEpisodesSupported)
    }
    var offersPeople: Bool { capabilities?.offersPeople ?? false }
    /// True when the latest search ranked with the semantic/hybrid system.
    var semanticUsed: Bool { diagnostics?.semanticUsed ?? false }
    /// Whether facet typeahead is offered (facet search is always served on
    /// v2, but facet value search features sit behind the capability flag).
    var offersFacets: Bool { capabilities?.facetValueSearch ?? false }
    private var videoWithEpisodesSupported: Bool { capabilities?.videoWithEpisodesScope ?? false }

    // MARK: - Capabilities

    /// Reads `getCatalogSearchCapabilities` once per profile.
    func loadCapabilitiesIfNeeded() async {
        guard capabilities == nil else { return }
        // Results, suggestions and facets start together on the first search.
        if capabilityRead == nil {
            capabilityRead = Task { [scopeProvider, client] in
                guard let profileScope = await scopeProvider() else { return nil }
                do {
                    return try await client.capabilities(profileScope)
                } catch {
                    return SearchCapabilities(
                        allowed: true, state: "available", videoWithEpisodesScope: false, peopleMediaScope: false)
                }
            }
        }
        capabilities = await capabilityRead?.value
        capabilityRead = nil
    }

    // MARK: - Querying

    /// Starts a new search, replacing whatever was shown. An empty query
    /// clears the results without a request.
    func search(
        query raw: String,
        scope newScope: SearchMediaScope? = nil,
        genre newGenre: String? = nil
    ) async {
        if capabilities == nil {
            generation += 1
            let pending = generation
            await loadCapabilitiesIfNeeded()
            guard pending == generation else { return }
        }
        let previousScope = scope
        let previousGenre = genreFilter
        if let newScope {
            scope = newScope == .videoWithEpisodes && !videoWithEpisodesSupported ? .video : newScope
        }
        if let newGenre { genreFilter = newGenre.isEmpty ? nil : newGenre }
        let trimmed = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxQueryLength))
        guard !trimmed.isEmpty else {
            clear()
            return
        }
        if trimmed == query, scope == previousScope, genreFilter == previousGenre, loading == .loaded {
            // The same query in the same scope keeps the results already shown.
            return
        }
        generation += 1
        let current = generation
        query = trimmed
        nextCursor = nil
        seen = []
        items = []
        people = []
        total = nil
        totalExact = false
        isLoadingMore = false
        diagnostics = nil
        loading = .loading
        await loadResults(query: trimmed, generation: current)
    }

    private func loadResults(query trimmed: String, generation current: Int) async {
        let resolvedScope = await scopeProvider()
        guard current == generation else { return }
        guard let profileScope = resolvedScope else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        let mediaScope = mediaScopeParameter()
        let peopleAvailable = offersPeople
        do {
            async let titlesTask = client.searchTitles(
                profileScope,
                SearchRequest(query: trimmed, mediaScope: mediaScope, cursor: nil, limit: Self.pageSize,
                              posterWidth: posterWidth(), genre: genreFilter))
            async let peopleTask: [PersonSummary] = peopleAvailable
                ? client.searchPeople(profileScope, query: trimmed, mediaScope: mediaScope, limit: Self.peopleLimit)
                : []
            let (page, peopleResults) = try await (titlesTask, peopleTask)
            guard current == generation else { return }
            append(page)
            diagnostics = page.diagnostics
            people = peopleResults
            loading = .loaded
        } catch {
            guard current == generation else { return }
            if case .network(let urlError) = error as? SiloAPIError, urlError.code == .cancelled {
                if loading == .loading { loading = .idle }
                return
            }
            loading = .failed(LoadFailure.describe(error))
        }
    }

    /// Applies (or clears, with nil) a genre facet filter and re-runs the
    /// current query in place.
    func setGenreFilter(_ genre: String?) async {
        genreFilter = genre
        guard !query.isEmpty else { return }
        let currentQuery = query
        query = ""
        await search(query: currentQuery)
    }

    /// Reads facet values for the current scope: genres matching `facetQuery`
    /// (or the most common genres when empty), for filter suggestions.
    func loadGenreFacets(matching facetQuery: String, scope requested: SearchMediaScope? = nil) async -> [SearchFacetValue] {
        await loadCapabilitiesIfNeeded()
        guard let profileScope = await scopeProvider() else { return [] }
        do {
            let facets = try await client.facetValues(
                profileScope,
                facet: "genre",
                mediaScope: mediaScopeParameter(requested),
                query: facetQuery,
                limit: Self.facetLimit
            )
            return facets.values
        } catch {
            // A facet read failing leaves the filter bar empty, not the page.
            return []
        }
    }

    func clear() {
        generation += 1
        query = ""
        nextCursor = nil
        seen = []
        items = []
        people = []
        total = nil
        totalExact = false
        isLoadingMore = false
        diagnostics = nil
        loading = .idle
    }

    func reload() async {
        guard !query.isEmpty else { return }
        let current = query
        query = ""
        await search(query: current)
    }

    func loadMoreIfNeeded() async {
        guard canLoadMore, !isLoadingMore, let cursor = nextCursor, !query.isEmpty else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let current = generation
        guard let profileScope = await scopeProvider() else { return }
        do {
            let page = try await client.searchTitles(
                profileScope,
                SearchRequest(query: query, mediaScope: mediaScopeParameter(), cursor: cursor, limit: Self.pageSize,
                              posterWidth: posterWidth(), genre: genreFilter))
            guard current == generation else { return }
            append(page)
        } catch {
            // A later page failing leaves what was already read in place.
            HomeLog.sectionFailed("Search", reason: LoadFailure.describe(error).title)
        }
    }

    // MARK: - Suggestions (empty search field)

    /// The first batch of results for an empty query: top titles and, where
    /// offered, people. Seeds the search panel before anything is typed.
    func suggestions(scope requested: SearchMediaScope? = nil) async -> SearchSuggestionBatch {
        await loadCapabilitiesIfNeeded()
        let scopesAvailable = capabilities?.isAvailable ?? false
        guard let profileScope = await scopeProvider() else {
            return SearchSuggestionBatch(topResults: [], people: [], scopesAvailable: scopesAvailable)
        }
        let peopleAvailable = offersPeople
        let mediaScope = mediaScopeParameter(requested)
        do {
            async let titlesTask = client.searchTitles(
                profileScope,
                SearchRequest(query: "", mediaScope: mediaScope, cursor: nil, limit: Self.suggestionsLimit,
                              posterWidth: posterWidth()))
            async let peopleTask: [PersonSummary] = peopleAvailable
                ? client.searchPeople(
                    profileScope, query: "", mediaScope: mediaScope, limit: Self.suggestionsPeopleLimit)
                : []
            let (page, peopleResults) = try await (titlesTask, peopleTask)
            return SearchSuggestionBatch(
                topResults: page.items, people: peopleResults, scopesAvailable: scopesAvailable)
        } catch {
            return SearchSuggestionBatch(topResults: [], people: [], scopesAvailable: scopesAvailable)
        }
    }

    // MARK: - Private

    private func mediaScopeParameter(_ requested: SearchMediaScope? = nil) -> String? {
        (requested ?? scope).wireValue(serverSupportsVideoWithEpisodes: videoWithEpisodesSupported)
    }

    private func append(_ page: SearchPage) {
        let fresh = page.items.filter { seen.insert($0.id).inserted }
        items += fresh
        total = page.total
        totalExact = page.totalExact
        nextCursor = page.nextCursor
    }
}
