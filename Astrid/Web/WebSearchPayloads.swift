//
//  WebSearchPayloads.swift
//  Astrid
//
//  The search wire shapes: scopes, suggestions, results, diagnostics and
//  facet values, in lockstep with Frontend/src/bridge/types.ts.
//

import Foundation

// MARK: - Search

nonisolated struct WebSearchScope: Codable, Equatable, Sendable {
    let id: String
    let title: String
}

nonisolated struct WebSearchPerson: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let photoURL: String?
}

/// The first batch of suggestions for the search field, fetched without a query.
nonisolated struct WebSearchSuggestions: Codable, Equatable, Sendable {
    static let schemaVersion = "search.suggestions.v1"

    let schema: String
    let scopes: [WebSearchScope]
    let scopesAvailable: Bool
    let topResults: [WebCatalogCard]
    let people: [WebSearchPerson]

    init(scopes: [WebSearchScope], scopesAvailable: Bool, topResults: [WebCatalogCard], people: [WebSearchPerson]) {
        schema = Self.schemaVersion
        self.scopes = scopes
        self.scopesAvailable = scopesAvailable
        self.topResults = topResults
        self.people = people
    }
}

nonisolated struct WebSearchFacetValue: Codable, Equatable, Sendable {
    let value: String
    let count: Int
}

/// `search.facets`: the genre facet values for the current search scope.
nonisolated struct WebSearchFacets: Codable, Equatable, Sendable {
    static let schemaVersion = "search.facets.v1"

    let schema: String
    let values: [WebSearchFacetValue]

    init(values: [WebSearchFacetValue]) {
        schema = Self.schemaVersion
        self.values = values
    }
}

/// `search.letters`: whether the server narrows a text search by initial.
nonisolated struct WebSearchLetters: Codable, Equatable, Sendable {
    static let schemaVersion = "search.letters.v1"

    let schema: String
    let available: Bool

    init(available: Bool) {
        schema = Self.schemaVersion
        self.available = available
    }
}

nonisolated struct WebSearchState: Codable, Equatable, Sendable {
    static let schemaVersion = "search.state.v1"

    let schema: String
    let query: String
    let scope: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let items: [WebCatalogCard]
    let people: [WebSearchPerson]
    let total: Int?
    let totalExact: Bool
    let hasMore: Bool
    let isLoadingMore: Bool
    /// Whether the server ranked this search with the semantic/hybrid system.
    let semanticUsed: Bool
    /// `keyword`, `semantic` or `hybrid` after any fallback.
    let searchMode: String?
    /// The search backend that answered (`postgres` or `meilisearch`).
    let searchProvider: String?
    /// The genre facet filter applied, if any.
    let genreFilter: String?
    /// The initial the titles are narrowed to (`#` or A to Z), if any.
    let letterFilter: String?
    /// Whether the server advertises facet value search.
    let offersFacets: Bool

    init(
        query: String,
        scope: String,
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        items: [WebCatalogCard],
        people: [WebSearchPerson],
        total: Int?,
        totalExact: Bool,
        hasMore: Bool,
        isLoadingMore: Bool,
        semanticUsed: Bool = false,
        searchMode: String? = nil,
        searchProvider: String? = nil,
        genreFilter: String? = nil,
        letterFilter: String? = nil,
        offersFacets: Bool = false
    ) {
        schema = Self.schemaVersion
        self.query = query
        self.scope = scope
        self.loading = loading
        self.failure = failure
        self.items = items
        self.people = people
        self.total = total
        self.totalExact = totalExact
        self.hasMore = hasMore
        self.isLoadingMore = isLoadingMore
        self.semanticUsed = semanticUsed
        self.searchMode = searchMode
        self.searchProvider = searchProvider
        self.genreFilter = genreFilter
        self.letterFilter = letterFilter
        self.offersFacets = offersFacets
    }
}
