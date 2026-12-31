//
//  WebSessionController+Search.swift
//  Astrid
//
//  Search handlers for the session controller: `search.query`, `search.more`
//  and `search.suggestions`, driving the same native SearchModel the SwiftUI
//  presentation uses.
//

import AppKit
import Foundation
import Observation
import SwiftData

extension WebSessionController {

    func searchState(_ model: SearchModel) -> WebSearchState {
        let baseURL = artworkServerBaseURL
        let loading: WebLoadingState = switch model.loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
        }
        return WebSearchState(
            query: model.query,
            scope: model.scope.rawValue,
            loading: loading,
            failure: failure,
            items: model.items.map { WebFeatureMapper.card($0, baseURL: baseURL) },
            people: model.people.map { Self.searchPerson($0, baseURL: baseURL) },
            total: model.total,
            totalExact: model.totalExact,
            hasMore: model.canLoadMore,
            isLoadingMore: model.isLoadingMore,
            semanticUsed: model.semanticUsed,
            searchMode: model.diagnostics?.mode,
            searchProvider: model.diagnostics?.provider,
            genreFilter: model.genreFilter,
            letterFilter: model.letterFilter?.rawValue,
            offersFacets: model.offersFacets
        )
    }

    func handleSearchQuery(_ payload: [String: WebJSON]?) async throws -> WebSearchState {
        let fields = try Self.requireObject(
            payload, allowed: ["query", "scope", "genre", "letter", "preview", "includeChannels"])
        let query = fields["query"]?.stringValue ?? ""
        let requestedScope = try Self.searchScope(fields["scope"]?.stringValue)
        let letter = try Self.searchLetter(fields["letter"]?.stringValue)
        let preview = fields["preview"]?.boolValue() ?? false
        let includeChannels = preview && (fields["includeChannels"]?.boolValue() ?? false)
        let model = try requireSearchModel(preview: preview)
        await model.search(
            query: query, scope: requestedScope ?? .video, genre: fields["genre"]?.stringValue ?? "",
            letter: letter, preview: preview
        ) { [weak self] in
            if includeChannels { self?.emitEvent(WebBridgeEvents.searchPreviewStarted, query) }
        }
        return searchState(model)
    }

    /// `search.letters`: whether the search on show can be narrowed by initial.
    func handleSearchLetters(_ payload: [String: WebJSON]?) async throws -> WebSearchLetters {
        _ = try Self.requireObject(payload, allowed: [])
        return try await WebSearchLetters(available: requireSearchModel().loadLetterFilterSupport())
    }

    func handleSearchMore(_ payload: [String: WebJSON]?) async throws -> WebSearchState {
        let fields = try Self.requireObject(payload, allowed: ["preview"])
        let model = try requireSearchModel(preview: fields["preview"]?.boolValue() ?? false)
        await model.loadMoreIfNeeded()
        return searchState(model)
    }

    func handleSearchSuggestions(_ payload: [String: WebJSON]?) async throws -> WebSearchSuggestions {
        let fields = try Self.requireObject(payload, allowed: ["scope"])
        let scope = try Self.searchScope(fields["scope"]?.stringValue)
        let model = try requireSearchModel()
        let suggestions = await model.suggestions(scope: scope)
        let titles = SearchScopeTitles(libraries: homeModel?.libraries ?? [])
        let baseURL = artworkServerBaseURL
        return WebSearchSuggestions(
            scopes: model.scopes.map { WebSearchScope(id: $0.rawValue, title: titles.title(for: $0)) },
            scopesAvailable: suggestions.scopesAvailable,
            topResults: suggestions.topResults.map { WebFeatureMapper.card($0, baseURL: baseURL) },
            people: suggestions.people.map { Self.searchPerson($0, baseURL: baseURL) }
        )
    }

    private func requireSearchModel(preview: Bool = false) throws -> SearchModel {
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        // A toolbar preview must never replace the full page’s pagination cursor.
        if let model = preview ? searchPreviewModel : searchModel { return model }
        let model = SearchModel(
            client: HomeClient(),
            scope: { [home] in await home.scope() },
            posterWidth: { [home] in home.posterWidth() }
        )
        if preview {
            searchPreviewModel = model
        } else {
            searchModel = model
        }
        return model
    }

    func clearSearchModels() {
        searchModel?.clear()
        searchPreviewModel?.clear()
        searchModel = nil
        searchPreviewModel = nil
    }

    private static func searchScope(_ raw: String?) throws -> SearchMediaScope? {
        guard let raw, !raw.isEmpty else { return nil }
        guard let value = SearchMediaScope(rawValue: raw) else {
            let allowed = SearchMediaScope.allCases.map(\.rawValue).joined(separator: ", ")
            throw WebBridgeError.invalidPayload("\"scope\" must be one of \(allowed)")
        }
        return value
    }

    static func searchLetter(_ raw: String?) throws -> SearchLetter? {
        guard let raw, !raw.isEmpty else { return nil }
        guard let letter = SearchLetter(raw) else {
            throw WebBridgeError.invalidPayload("\"letter\" must be # or a letter A to Z")
        }
        return letter
    }

    /// `search.facets`: genre facet values for the current scope and query,
    /// for the filter bar.
    func handleSearchFacets(_ payload: [String: WebJSON]?) async throws -> WebSearchFacets {
        let fields = try Self.requireObject(payload, allowed: ["query", "scope"])
        let scope = try Self.searchScope(fields["scope"]?.stringValue)
        let query = fields["query"]?.stringValue ?? ""
        let model = try requireSearchModel()
        let values = await model.loadGenreFacets(matching: query, scope: scope)
        return WebSearchFacets(
            values: values.map { WebSearchFacetValue(value: $0.value, count: $0.count) }
        )
    }

    private static func searchPerson(
        _ person: PersonSummary, baseURL: URL? = nil
    ) -> WebSearchPerson {
        WebSearchPerson(
            id: person.id, name: person.name,
            photoURL: ArtworkURLResolver.displayString(person.photoURL, against: baseURL))
    }
}
