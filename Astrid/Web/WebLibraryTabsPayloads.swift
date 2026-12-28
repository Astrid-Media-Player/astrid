//
//  WebLibraryTabsPayloads.swift
//  Astrid
//
//  The library page's other two tabs beside Recommended — the whole library
//  as a grid, and the library's curated collections — in lockstep with
//  Frontend/src/bridge/types.ts.
//

import Foundation

// MARK: - Library tabs (Library / Collections)

/// A curated collection card in the library's Collections tab.
nonisolated struct WebLibraryCollectionCard: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let posterURL: String?
    let itemCount: Int
    /// `library` (server collection) or `user` (personal collection).
    let source: String
    /// The profile that made a personal collection, when another profile's.
    let creatorProfileID: String?
}

nonisolated struct WebLibraryCollectionGroup: Codable, Equatable, Sendable {
    let id: String
    let name: String
    /// `admin` or `user_collections`.
    let kind: String
    let collections: [WebLibraryCollectionCard]
}

nonisolated struct WebLibraryCollectionsState: Codable, Equatable, Sendable {
    static let schemaVersion = "library.collections.v1"

    let schema: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let groups: [WebLibraryCollectionGroup]
    let ungrouped: [WebLibraryCollectionCard]

    init(
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        groups: [WebLibraryCollectionGroup],
        ungrouped: [WebLibraryCollectionCard]
    ) {
        schema = Self.schemaVersion
        self.loading = loading
        self.failure = failure
        self.groups = groups
        self.ungrouped = ungrouped
    }
}

/// The filter values available in a library's title grid (`library.filters`).
nonisolated struct WebLibraryFiltersState: Codable, Equatable, Sendable {
    static let schemaVersion = "library.filters.v1"

    let schema: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let genres: [String]
    let contentRatings: [String]
    let resolutions: [String]
    let audioLanguages: [String]
    let subtitleLanguages: [String]

    init(
        loading: WebLoadingState, failure: WebLoadFailure?,
        options: CatalogFilterOptions = CatalogFilterOptions(genres: [])
    ) {
        schema = Self.schemaVersion
        self.loading = loading
        self.failure = failure
        genres = options.genres
        contentRatings = options.contentRatings
        resolutions = options.resolutions
        audioLanguages = options.audioLanguages
        subtitleLanguages = options.subtitleLanguages
    }
}

/// One letter with titles in a library's alphabetical index.
nonisolated struct WebLibraryLetter: Codable, Equatable, Sendable {
    let letter: String
    let count: Int
    /// Zero-based index of the letter's first title in the sorted result.
    let position: Int
}

/// A consecutive run of titles under one letter.
nonisolated struct WebLibraryLetterRun: Codable, Equatable, Sendable {
    let letter: String
    let position: Int
}

/// The alphabet index of a title-ordered, filtered library (`library.letters`).
nonisolated struct WebLibraryLettersState: Codable, Equatable, Sendable {
    static let schemaVersion = "library.letters.v1"

    let schema: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    /// False when this server does not offer the letter index.
    let available: Bool
    let total: Int
    let letters: [WebLibraryLetter]
    let runs: [WebLibraryLetterRun]

    init(
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        available: Bool,
        total: Int,
        letters: [WebLibraryLetter],
        runs: [WebLibraryLetterRun]
    ) {
        schema = Self.schemaVersion
        self.loading = loading
        self.failure = failure
        self.available = available
        self.total = total
        self.letters = letters
        self.runs = runs
    }
}

/// A paged grid of a library's titles (Library tab) or a collection's titles.
nonisolated struct WebCatalogGridState: Codable, Equatable, Sendable {
    static let schemaVersion = "catalog.grid.v1"

    let schema: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let items: [WebCatalogCard]
    let total: Int
    let totalExact: Bool
    let hasMore: Bool
    let isLoadingMore: Bool
    /// Full-list index of the first item in this window.
    let windowStart: Int
    /// True when the page before this window can be loaded.
    let hasEarlier: Bool

    init(
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        items: [WebCatalogCard],
        total: Int,
        totalExact: Bool,
        hasMore: Bool,
        isLoadingMore: Bool,
        windowStart: Int = 0,
        hasEarlier: Bool = false
    ) {
        schema = Self.schemaVersion
        self.loading = loading
        self.failure = failure
        self.items = items
        self.total = total
        self.totalExact = totalExact
        self.hasMore = hasMore
        self.isLoadingMore = isLoadingMore
        self.windowStart = windowStart
        self.hasEarlier = hasEarlier
    }
}
