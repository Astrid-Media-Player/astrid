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
    /// The initial the current search is narrowed to, if any.
    private(set) var letterFilter: SearchLetter?

    /// The page size for a search.
    static let pageSize = 60
    static let peopleLimit = 20
    static let suggestionsLimit = 8
    static let suggestionsPeopleLimit = 6
    static let facetLimit = 12
    /// The people contract caps `q` at 200 characters; titles are trimmed to the same.
    static let maxQueryLength = 200
    static let previewDebounce: Duration = .milliseconds(250)
    /// A `name_prefix` no title starts with, for `loadLetterFilterSupport`.
    static let unmatchedNamePrefix = "zzqx-astrid-prefix-probe"

    @ObservationIgnored private let client: any SearchReading
    @ObservationIgnored private let scopeProvider: @MainActor () async -> ProfileScope?
    @ObservationIgnored private let posterWidth: @MainActor () -> Int?
    @ObservationIgnored private let sleep: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private var nextCursor: String?
    @ObservationIgnored private var seen: Set<String> = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var capabilityRead: Task<SearchCapabilities?, Never>?
    /// Whether the server applies `name_prefix` to a text search, once known.
    @ObservationIgnored private var letterFilterSupported: Bool?

    init(
        client: any SearchReading,
        scope: @escaping @MainActor () async -> ProfileScope?,
        posterWidth: @escaping @MainActor () -> Int?,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.client = client
        self.scopeProvider = scope
        self.posterWidth = posterWidth
        self.sleep = sleep
    }

    var canLoadMore: Bool { searchTask == nil && nextCursor != nil && loading == .loaded }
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

    /// Supersedes the last search immediately. Only toolbar edits wait for more input.
    func search(
        query raw: String,
        scope newScope: SearchMediaScope? = nil,
        genre newGenre: String? = nil,
        letter newLetter: SearchLetter? = nil,
        preview: Bool = false,
        onStart: (@MainActor () -> Void)? = nil
    ) async {
        let trimmed = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxQueryLength))
        guard !trimmed.isEmpty else {
            clear()
            return
        }
        generation += 1
        let current = generation
        searchTask?.cancel()
        // Old cursors stop belonging to the current request as soon as it is superseded.
        isLoadingMore = false
        let task = Task {
            if preview {
                do {
                    try await sleep(Self.previewDebounce)
                } catch {
                    return
                }
            }
            guard current == generation, !Task.isCancelled else { return }
            onStart?()
            await loadCapabilitiesIfNeeded()
            guard current == generation, !Task.isCancelled else { return }
            await startSearch(query: trimmed, scope: newScope, genre: newGenre, letter: newLetter, generation: current)
        }
        searchTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if current == generation { searchTask = nil }
    }

    private func startSearch(
        query trimmed: String, scope newScope: SearchMediaScope?, genre newGenre: String?,
        letter newLetter: SearchLetter?, generation current: Int
    ) async {
        let requestedScope = newScope ?? scope
        let resolvedScope = requestedScope == .videoWithEpisodes && !videoWithEpisodesSupported ? .video : requestedScope
        let resolvedGenre: String? = if let newGenre { newGenre.isEmpty ? nil : newGenre } else { genreFilter }
        if trimmed == query, scope == resolvedScope, genreFilter == resolvedGenre,
           letterFilter == newLetter, loading == .loaded {
            // The same query in the same scope keeps the results already shown.
            return
        }
        scope = resolvedScope
        genreFilter = resolvedGenre
        letterFilter = newLetter
        query = trimmed
        nextCursor = nil
        seen = []
        items = []
        people = []
        total = nil
        totalExact = false
        diagnostics = nil
        loading = .loading
        await loadResults(query: trimmed, generation: current)
    }

    private func loadResults(query trimmed: String, generation current: Int) async {
        do {
            try Task.checkCancellation()
            let resolvedScope = await scopeProvider()
            guard current == generation else { return }
            try Task.checkCancellation()
            guard let profileScope = resolvedScope else {
                loading = .failed(LoadFailure(kind: .signedOut))
                return
            }
            let mediaScope = mediaScopeParameter()
            // The letter files titles; the people search has no such filter.
            let peopleAvailable = offersPeople && letterFilter == nil
            async let titlesTask = client.searchTitles(profileScope, titlesRequest())
            async let peopleTask: [PersonSummary] = peopleAvailable
                ? client.searchPeople(profileScope, query: trimmed, mediaScope: mediaScope, limit: Self.peopleLimit)
                : []
            let (page, peopleResults) = try await (titlesTask, peopleTask)
            guard current == generation else { return }
            try Task.checkCancellation()
            append(page)
            diagnostics = page.diagnostics
            people = peopleResults
            loading = .loaded
        } catch {
            guard current == generation else { return }
            if Task.isCancelled || error is CancellationError || (error as? SiloAPIError)?.isCancellation == true {
                loading = .idle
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
        await search(query: currentQuery, letter: letterFilter)
    }

    /// Whether the server narrows a text search by `name_prefix`.
    ///
    /// Silo has no capability for it, and an older server accepts the
    /// parameter but ignores it. So the current search is repeated once with a
    /// prefix no title has: a server that applies it finds nothing. The genre
    /// is left out because older servers did apply the prefix beside a rule.
    /// Undecided (no results yet, or a failed read) answers false and is asked
    /// again next time.
    func loadLetterFilterSupport() async -> Bool {
        if let letterFilterSupported { return letterFilterSupported }
        guard loading == .loaded, !query.isEmpty, !items.isEmpty else { return false }
        let request = SearchRequest(
            query: query, mediaScope: mediaScopeParameter(), limit: 1, namePrefix: Self.unmatchedNamePrefix)
        guard let profileScope = await scopeProvider(),
              let page = try? await client.searchTitles(profileScope, request) else { return false }
        letterFilterSupported = page.items.isEmpty
        return page.items.isEmpty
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
        searchTask?.cancel()
        searchTask = nil
        query = ""
        genreFilter = nil
        letterFilter = nil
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
        await search(query: current, letter: letterFilter)
    }

    func loadMoreIfNeeded() async {
        guard canLoadMore, !isLoadingMore, let cursor = nextCursor, !query.isEmpty else { return }
        isLoadingMore = true
        let current = generation
        defer {
            if current == generation { isLoadingMore = false }
        }
        guard let profileScope = await scopeProvider(), current == generation else { return }
        do {
            do {
                let page = try await client.searchTitles(profileScope, titlesRequest(cursor: cursor))
                guard current == generation else { return }
                append(page)
            } catch SiloAPIError.problem(let problem) where problem.code == "invalid_cursor" {
                guard current == generation else { return }
                try await restartPaging(profileScope, generation: current)
            }
        } catch {
            // A later page failing leaves what was already read in place.
            guard current == generation else { return }
            HomeLog.sectionFailed("Search", reason: LoadFailure.describe(error).title)
        }
    }

    /// Continues after the server dropped the cursor (an expired ranking
    /// session or an upgrade), which only a new search from its first page can
    /// do. Titles already shown stay, and pages holding nothing new are passed
    /// over, up to as many as were read before.
    private func restartPaging(_ profileScope: ProfileScope, generation current: Int) async throws {
        let shown = items.count
        var cursor: String?
        for _ in 0...(shown / Self.pageSize + 1) {
            let page = try await client.searchTitles(profileScope, titlesRequest(cursor: cursor))
            guard current == generation else { return }
            append(page)
            cursor = page.nextCursor
            if items.count > shown || cursor == nil { return }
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

    /// One page of the current search with its filters.
    private func titlesRequest(cursor: String? = nil) -> SearchRequest {
        SearchRequest(
            query: query, mediaScope: mediaScopeParameter(), cursor: cursor, limit: Self.pageSize,
            posterWidth: posterWidth(), genre: genreFilter, namePrefix: letterFilter?.namePrefix)
    }

    private func append(_ page: SearchPage) {
        let fresh = page.items.filter { seen.insert($0.id).inserted }
        items += fresh
        total = page.total
        totalExact = page.totalExact
        nextCursor = page.nextCursor
    }
}
