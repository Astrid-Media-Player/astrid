//
//  LibraryTabs.swift
//  Astrid
//
//  The library page's other two tabs beside Recommended: the whole library as
//  a browsable grid ("Library"), and the library's curated collections
//  ("Collections"). Both are sourced from the server: the library grid pages
//  `GET /api/v2/catalog?library_id=…`, the collections read
//  `GET /api/v2/library/{id}/collections`, and a collection's titles come from
//  `GET /api/v2/catalog?source=library_collection|user_collection&collection_id=…`.
//

import Foundation
import Observation

// MARK: - Library collections

/// One curated collection card in a library's Collections tab.
nonisolated struct LibraryCollectionCard: Identifiable, Equatable, Sendable, Decodable {
    let id: String
    let title: String
    let posterURL: URL?
    let itemCount: Int
    /// `creator_profile_id`: present on a personal collection.
    let creatorProfileID: String?

    private enum CodingKeys: String, CodingKey {
        case id, title
        case posterURL = "poster_url"
        case itemCount = "item_count"
        case creatorProfileID = "creator_profile_id"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        posterURL = (try container.decodeIfPresent(String.self, forKey: .posterURL)).flatMap(URL.init(string:))
        itemCount = try container.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
        creatorProfileID = try container.decodeIfPresent(String.self, forKey: .creatorProfileID)
    }
}

/// One named group of collections in the Collections tab
/// (`LibraryCollectionGroup`: `admin` server collections or `user_collections`).
nonisolated struct LibraryCollectionGroup: Identifiable, Equatable, Sendable, Decodable {
    let id: String
    /// `admin` or `user_collections`.
    let kind: String
    let name: String
    let collections: [LibraryCollectionCard]
}

/// `getLibraryCollections` (`LibraryCollectionTab`): the grouped collections
/// plus the ungrouped ones.
nonisolated struct LibraryCollectionsPage: Equatable, Sendable, Decodable {
    let libraryID: String
    let groups: [LibraryCollectionGroup]
    let ungrouped: [LibraryCollectionCard]

    private struct Ungrouped: Decodable {
        let collections: [LibraryCollectionCard]
    }

    private enum CodingKeys: String, CodingKey {
        case libraryID = "library_id"
        case groups
        case ungrouped
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        libraryID = try container.decodeIfPresent(String.self, forKey: .libraryID) ?? ""
        groups = try container.decodeIfPresent([LibraryCollectionGroup].self, forKey: .groups) ?? []
        ungrouped = try container.decodeIfPresent(Ungrouped.self, forKey: .ungrouped)?.collections ?? []
    }
}

/// The Collections tab's model.
@MainActor
@Observable
final class LibraryCollectionsModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    private(set) var loading: Loading = .idle
    private(set) var page: LibraryCollectionsPage?
    let libraryID: String

    @ObservationIgnored private let client: any LibraryTabsReading
    @ObservationIgnored private let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    init(
        client: any LibraryTabsReading,
        libraryID: String,
        scope: @escaping @MainActor () async -> ProfileScope?
    ) {
        self.client = client
        self.libraryID = libraryID
        self.scope = scope
    }

    var isEmpty: Bool { loading == .loaded && (page?.groups.isEmpty ?? true) && (page?.ungrouped.isEmpty ?? true) }

    func load() async {
        guard loading != .loaded else { return }
        if let loadTask {
            await loadTask.value
            return
        }
        loading = .loading
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetch()
        }
        loadTask = task
        await task.value
        if loadTask == task { loadTask = nil }
    }

    func reload() async {
        loadTask?.cancel()
        loadTask = nil
        page = nil
        loading = .idle
        await load()
    }

    /// Reads the same page into a new model (`CatalogPage`).
    func reread() async -> LibraryCollectionsModel? {
        let fresh = LibraryCollectionsModel(client: client, libraryID: libraryID, scope: scope)
        await fresh.load()
        return fresh
    }

    private func fetch() async {
        guard let scope = await scope() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            page = try await client.libraryCollections(libraryID: libraryID, scope)
            loading = .loaded
        } catch {
            guard !LibraryCatalogModel.isCancellation(error) else {
                loading = .idle
                return
            }
            loading = .failed(LoadFailure.describe(error))
        }
    }
}

// MARK: - Reads

/// The library tabs' reads: the library's collections and paged catalog lists.
nonisolated protocol LibraryTabsReading: Sendable {
    /// `getLibraryCollections`: `GET /api/v2/library/{id}/collections`.
    func libraryCollections(libraryID: String, _ scope: ProfileScope) async throws -> LibraryCollectionsPage
    /// `listCatalogItems`: a page of the library's titles or a collection's titles.
    func catalogPage(
        _ request: LibraryCatalogPageRequest,
        _ scope: ProfileScope
    ) async throws -> SectionPage
}

extension HomeClient: LibraryTabsReading {
    func libraryCollections(libraryID: String, _ scope: ProfileScope) async throws -> LibraryCollectionsPage {
        try await get(
            LibraryRequestURL.collections(libraryID: libraryID, baseURL: scope.baseURL),
            scope: scope,
            decoding: LibraryCollectionsPage.self
        )
    }

    func catalogPage(
        _ request: LibraryCatalogPageRequest,
        _ scope: ProfileScope
    ) async throws -> SectionPage {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .catalogBrowse, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        var query = [URLQueryItem(name: "limit", value: String(request.limit))]
        switch request.source {
        case .library(let libraryID, let kind):
            query.append(URLQueryItem(name: "library_id", value: libraryID))
            if let mediaType = Self.mediaType(kind) {
                query.append(URLQueryItem(name: "type", value: mediaType))
            }
        case .collection(let collectionID, let kind):
            query.append(URLQueryItem(name: "source", value: kind == "user" ? "user_collection" : "library_collection"))
            query.append(URLQueryItem(name: "collection_id", value: collectionID))
        }
        // Documented listCatalogItems filters (genre today; extensible).
        for filter in request.filters {
            query.append(filter.queryItem)
        }
        query.append(contentsOf: request.sort.queryItems)
        if let seek = request.seek, seek > 0 {
            query.append(URLQueryItem(name: "seek", value: String(seek)))
        }
        if let cursor = request.cursor {
            query.append(URLQueryItem(name: "cursor", value: cursor))
        }
        if let posterWidth = request.posterWidth {
            query.append(URLQueryItem(name: "poster_width", value: String(posterWidth)))
        }
        components?.queryItems = query
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: SectionPage.self, operationName: "listCatalogItems")
    }

    /// `queryCatalogLetters` (`POST /api/v2/catalog/letters`): the letter
    /// index of a title-ordered, filtered library, used for alphabet jumps.
    func catalogLetterIndex(
        libraryID: String,
        kind: Library.Kind,
        filters: [LibraryFilter],
        order: LibrarySortOrder,
        _ scope: ProfileScope
    ) async throws -> CatalogLetters {
        let url = SiloRequestURL.make(entryPoint: .catalogLetters, baseURL: scope.baseURL)
        let body = CatalogLettersRequestBody(
            libraryID: libraryID,
            type: Self.mediaType(kind),
            match: "all",
            groups: filters.map(\.ruleGroup),
            order: order.rawValue
        )
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try diagnostics.encodeBody(
            body, method: "POST", url: url,
            context: .profile(scope),
            operationName: "queryCatalogLetters"
        )
        return try await sendJSONRequest(
            request, scope: scope, decoding: CatalogLetters.self, operationName: "queryCatalogLetters"
        )
    }

    /// `getCatalogFilters`: the genre values available in the library's scope.
    /// `skip_technical=true` avoids the file-derived facet lists the filter
    /// picker does not show.
    func catalogFilterOptions(
        libraryID: String,
        kind: Library.Kind,
        _ scope: ProfileScope
    ) async throws -> CatalogFilterOptions {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .catalogFilters, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        var query = [
            URLQueryItem(name: "source", value: "query"),
            URLQueryItem(name: "library_id", value: libraryID),
            URLQueryItem(name: "skip_technical", value: "true")
        ]
        if let mediaType = Self.mediaType(kind) {
            query.append(URLQueryItem(name: "type", value: mediaType))
        }
        components?.queryItems = query
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(
            url, scope: scope, decoding: CatalogFilterOptions.self, operationName: "getCatalogFilters"
        )
    }

    /// The catalog's media scope for a library kind: films → `movie`, TV →
    /// `series`; other library kinds leave the scope open.
    private static func mediaType(_ kind: Library.Kind) -> String? {
        switch kind {
        case .movies: "movie"
        case .tvShows: "series"
        case .other: nil
        }
    }
}
