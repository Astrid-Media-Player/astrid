//
//  WebSessionController+LibraryTabs.swift
//  Astrid
//
//  The library page's tabs beside Recommended: `library.collections` (the
//  library's curated collections), `library.browse` (the whole library as a
//  paged grid) and `collection.items` (a collection's titles as a paged grid).
//

import Foundation

extension WebSessionController {

    // MARK: - Library tabs

    /// `library.collections`: the acting profile's visible collections on the
    /// library's Collections tab.
    func handleLibraryCollections(_ payload: [String: WebJSON]?) async throws -> WebLibraryCollectionsState {
        let fields = try Self.requireObject(payload, allowed: ["libraryID", "refresh"])
        let libraryID = try Self.stringField(fields, "libraryID")
        if fields["refresh"]?.boolValue() == true,
           let model = await refreshedPage(.collections(libraryID), at: \.libraryCollectionsModels[libraryID]) {
            return collectionsState(model)
        }
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        let model: LibraryCollectionsModel
        if let cached = libraryCollectionsModels[libraryID] {
            model = cached
        } else {
            model = LibraryCollectionsModel(
                client: HomeClient(),
                libraryID: libraryID,
                scope: { [home] in await home.scope() }
            )
            libraryCollectionsModels[libraryID] = model
        }
        await model.load()
        announceIfStale(.collections(libraryID), libraryID: libraryID)
        return collectionsState(model)
    }

    /// `library.browse`: a page of the library's whole catalog, optionally
    /// filtered by the documented `listCatalogItems` criteria. A loaded grid
    /// asking again advances to its next page; a first request starts at the
    /// top. Models are cached per source and filter set.
    func handleLibraryBrowse(_ payload: [String: WebJSON]?) async throws -> WebCatalogGridState {
        let fields = try Self.requireObject(payload, allowed: ["libraryID", "filters", "sort", "refresh"])
        let libraryID = try Self.stringField(fields, "libraryID")
        let filters = try Self.parseLibraryFilters(fields["filters"])
        let sort = try Self.parseLibrarySort(fields["sort"])
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        let refresh = fields["refresh"]?.boolValue() == true
        guard let library = await visibleLibrary(libraryID, in: home, refresh: refresh) else {
            if refresh { return Self.revokedGridState() }
            throw WebBridgeError.invalidPayload("no such library \"\(libraryID)\"")
        }
        let source = CatalogGridSource.library(libraryID: libraryID, kind: library.kind)
        let key = LibraryCatalogModel.cacheKey(source: source, filters: filters, sort: sort)
        if refresh, let model = await refreshedPage(.grid(key), at: \.catalogGridModels[key]) {
            return Self.catalogGridState(model, baseURL: artworkServerBaseURL)
        }
        let model = catalogGridModel(for: source, filters: filters, sort: sort) { [home] in await home.scope() }
        let state = await gridState(model)
        announceIfStale(.grid(key), libraryID: libraryID)
        return state
    }

    /// `library.jump`: seeks the cached library grid's window to a letter's
    /// first title position (the documented `listCatalogItems` `seek`).
    func handleLibraryJump(_ payload: [String: WebJSON]?) async throws -> WebCatalogGridState {
        let fields = try Self.requireObject(payload, allowed: ["libraryID", "filters", "sort", "position"])
        let libraryID = try Self.stringField(fields, "libraryID")
        let filters = try Self.parseLibraryFilters(fields["filters"])
        let sort = try Self.parseLibrarySort(fields["sort"])
        let position = try Self.intField(fields, "position")
        guard position >= 0 else {
            throw WebBridgeError.invalidPayload("\"position\" must be a non-negative integer")
        }
        guard sort.isTitle else {
            throw WebBridgeError.invalidPayload("\"sort.field\" must be \"title\" for a letter jump")
        }
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        guard let library = home.libraries.first(where: { $0.id == libraryID }) else {
            throw WebBridgeError.invalidPayload("no such library \"\(libraryID)\"")
        }
        let source = CatalogGridSource.library(libraryID: libraryID, kind: library.kind)
        let model = catalogGridModel(for: source, filters: filters, sort: sort) { [home] in await home.scope() }
        if model.loading != .loaded {
            await model.load()
        }
        if let failure = await model.jump(to: position) {
            throw WebBridgeError(.internalError, failure.message)
        }
        return Self.catalogGridState(model, baseURL: artworkServerBaseURL)
    }

    /// `library.earlier`: loads the page before a jumped-to window, preserving
    /// the titles currently shown below it.
    func handleLibraryEarlier(_ payload: [String: WebJSON]?) async throws -> WebCatalogGridState {
        let fields = try Self.requireObject(payload, allowed: ["libraryID", "filters", "sort"])
        let libraryID = try Self.stringField(fields, "libraryID")
        let filters = try Self.parseLibraryFilters(fields["filters"])
        let sort = try Self.parseLibrarySort(fields["sort"])
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        guard let library = home.libraries.first(where: { $0.id == libraryID }) else {
            throw WebBridgeError.invalidPayload("no such library \"\(libraryID)\"")
        }
        let source = CatalogGridSource.library(libraryID: libraryID, kind: library.kind)
        let key = LibraryCatalogModel.cacheKey(source: source, filters: filters, sort: sort)
        guard let model = catalogGridModels[key] else {
            throw WebBridgeError.invalidPayload("library grid not loaded")
        }
        await model.loadEarlierIfNeeded()
        return Self.catalogGridState(model, baseURL: artworkServerBaseURL)
    }

    /// `library.letters`: the alphabet index of a title-ordered, filtered
    /// library (`queryCatalogLetters`). Gated on the documented
    /// `letter_index` capability; unsupported servers answer `available: false`
    /// so the library stays usable without the rail.
    func handleLibraryLetters(_ payload: [String: WebJSON]?) async throws -> WebLibraryLettersState {
        let fields = try Self.requireObject(payload, allowed: ["libraryID", "filters", "sort"])
        let libraryID = try Self.stringField(fields, "libraryID")
        let filters = try Self.parseLibraryFilters(fields["filters"])
        let sort = try Self.parseLibrarySort(fields["sort"])
        guard sort.isTitle else {
            throw WebBridgeError.invalidPayload("\"sort.field\" must be \"title\" for the letter index")
        }
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        guard let library = home.libraries.first(where: { $0.id == libraryID }) else {
            throw WebBridgeError.invalidPayload("no such library \"\(libraryID)\"")
        }
        let key = Self.libraryLettersCacheKey(libraryID: libraryID, filters: filters, sort: sort)
        if let cached = libraryLetterIndexes[key] {
            return Self.libraryLettersState(cached)
        }
        guard let scope = await home.scope() else {
            return Self.failedLibraryLettersState(LoadFailure(kind: .signedOut))
        }
        switch await letterIndexCapability(scope) {
        case .unavailable:
            return Self.unavailableLibraryLettersState()
        case .failed(let failure):
            return Self.failedLibraryLettersState(failure)
        case .available:
            break
        }
        do {
            let letters = try await HomeClient().catalogLetterIndex(
                libraryID: libraryID, kind: library.kind, filters: filters, order: sort.order, scope
            )
            libraryLetterIndexes[key] = letters
            return Self.libraryLettersState(letters)
        } catch {
            return Self.failedLibraryLettersState(for: error)
        }
    }

    private enum LetterIndexCapability {
        case available
        case unavailable
        case failed(LoadFailure)
    }

    /// Reads (once) whether the server advertises the letter index.
    private func letterIndexCapability(_ scope: ProfileScope) async -> LetterIndexCapability {
        if let cached = catalogSearchCapabilities {
            return cached.isAvailable && cached.letterIndex ? .available : .unavailable
        }
        do {
            let read = try await HomeClient().capabilities(scope)
            catalogSearchCapabilities = read
            return read.isAvailable && read.letterIndex ? .available : .unavailable
        } catch {
            if LibraryCatalogModel.isCancellation(error) { return .unavailable }
            return .failed(LoadFailure.describe(error))
        }
    }

    static func unavailableLibraryLettersState() -> WebLibraryLettersState {
        WebLibraryLettersState(
            loading: .loaded, failure: nil, available: false, total: 0, letters: [], runs: []
        )
    }

    static func failedLibraryLettersState(_ failure: LoadFailure) -> WebLibraryLettersState {
        WebLibraryLettersState(
            loading: .failed, failure: WebLoadFailure(failure), available: false, total: 0,
            letters: [], runs: []
        )
    }

    static func failedLibraryLettersState(for error: Error) -> WebLibraryLettersState {
        if let apiError = error as? SiloAPIError,
           case .problem(let problem) = apiError,
           [404, 405, 501].contains(problem.status) {
            return unavailableLibraryLettersState()
        }
        if LibraryCatalogModel.isCancellation(error) {
            return WebLibraryLettersState(
                loading: .idle, failure: nil, available: false, total: 0, letters: [], runs: []
            )
        }
        return failedLibraryLettersState(LoadFailure.describe(error))
    }

    /// Parses the bridge's `sort` object into the native sort model.
    nonisolated static func parseLibrarySort(_ value: WebJSON?) throws -> LibrarySort {
        guard let value else { return .titleAscending }
        guard case .object(let object) = value else {
            throw WebBridgeError.invalidPayload("\"sort\" must be an object")
        }
        let unknown = object.keys.filter { $0 != "field" && $0 != "order" }.sorted()
        if !unknown.isEmpty {
            throw WebBridgeError.invalidPayload(
                "unknown sort field\(unknown.count == 1 ? "" : "s"): \(unknown.joined(separator: ", "))"
            )
        }
        guard let fieldRaw = object["field"]?.stringValue,
              let field = LibrarySortField(rawValue: fieldRaw) else {
            let allowed = LibrarySortField.allCases.map(\.rawValue).joined(separator: ", ")
            throw WebBridgeError.invalidPayload("\"sort.field\" must be one of \(allowed)")
        }
        guard let orderRaw = object["order"]?.stringValue,
              let order = LibrarySortOrder(rawValue: orderRaw) else {
            throw WebBridgeError.invalidPayload("\"sort.order\" must be \"asc\" or \"desc\"")
        }
        return LibrarySort(field: field, order: order)
    }

    nonisolated static func libraryLettersCacheKey(
        libraryID: String, filters: [LibraryFilter], sort: LibrarySort
    ) -> String {
        var key = "letters/\(libraryID)"
        if !filters.isEmpty {
            key += "|" + filters.map(\.cacheKey).sorted().joined(separator: "&")
        }
        return key + "|\(sort.cacheKey)"
    }

    static func libraryLettersState(_ letters: CatalogLetters) -> WebLibraryLettersState {
        WebLibraryLettersState(
            loading: .loaded,
            failure: nil,
            available: true,
            total: letters.total,
            letters: letters.letters.map {
                WebLibraryLetter(letter: $0.letter, count: $0.count, position: $0.position)
            },
            runs: letters.runs.map {
                WebLibraryLetterRun(letter: $0.letter, position: $0.position)
            }
        )
    }

    /// `library.filters`: the values available to filter a library's titles
    /// (`getCatalogFilters` for the library's media scope).
    func handleLibraryFilters(_ payload: [String: WebJSON]?) async throws -> WebLibraryFiltersState {
        let fields = try Self.requireObject(payload, allowed: ["libraryID"])
        let libraryID = try Self.stringField(fields, "libraryID")
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        guard let library = home.libraries.first(where: { $0.id == libraryID }) else {
            throw WebBridgeError.invalidPayload("no such library \"\(libraryID)\"")
        }
        if let cached = libraryFilterOptions[libraryID] {
            return WebLibraryFiltersState(loading: .loaded, failure: nil, options: cached)
        }
        guard let scope = await home.scope() else {
            let failure = LoadFailure(kind: .signedOut)
            return WebLibraryFiltersState(loading: .failed, failure: WebLoadFailure(failure))
        }
        do {
            let options = try await HomeClient().catalogFilterOptions(
                libraryID: libraryID, kind: library.kind, scope
            )
            libraryFilterOptions[libraryID] = options
            return WebLibraryFiltersState(loading: .loaded, failure: nil, options: options)
        } catch {
            if LibraryCatalogModel.isCancellation(error) {
                return WebLibraryFiltersState(loading: .idle, failure: nil)
            }
            let failure = LoadFailure.describe(error)
            return WebLibraryFiltersState(loading: .failed, failure: WebLoadFailure(failure))
        }
    }

    /// Validates the bridge's `filters` array into the native filter model.
    /// Unknown kinds, empty values and duplicate criteria are refused with a
    /// typed payload error rather than reaching the server.
    nonisolated static func parseLibraryFilters(_ value: WebJSON?) throws -> [LibraryFilter] {
        guard let value else { return [] }
        guard case .array(let items) = value else {
            throw WebBridgeError.invalidPayload("\"filters\" must be an array")
        }
        var seenKinds: Set<LibraryFilter.Kind> = []
        var filters: [LibraryFilter] = []
        for item in items {
            guard case .object(let object) = item else {
                throw WebBridgeError.invalidPayload("each filter must be an object")
            }
            let unknown = object.keys.filter { $0 != "kind" && $0 != "value" }.sorted()
            if !unknown.isEmpty {
                throw WebBridgeError.invalidPayload(
                    "unknown filter field\(unknown.count == 1 ? "" : "s"): \(unknown.joined(separator: ", "))"
                )
            }
            guard let kindRaw = object["kind"]?.stringValue,
                  let kind = LibraryFilter.Kind(rawValue: kindRaw) else {
                let allowed = LibraryFilter.Kind.allCases.map(\.rawValue).joined(separator: ", ")
                throw WebBridgeError.invalidPayload("\"filters[].kind\" must be one of \(allowed)")
            }
            guard let rawValue = object["value"]?.stringValue,
                  !rawValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw WebBridgeError.invalidPayload("\"filters[].value\" must be a non-empty string")
            }
            guard seenKinds.insert(kind).inserted else {
                throw WebBridgeError.invalidPayload("duplicate library filter kind \"\(kindRaw)\"")
            }
            let filter = LibraryFilter(kind: kind, value: rawValue)
            if kind == .year, filter.year == nil {
                throw WebBridgeError.invalidPayload("a \"year\" filter must be a four-digit year")
            }
            filters.append(filter)
        }
        return filters
    }

    /// `collection.items`: a page of one collection's titles, whichever kind
    /// of collection it is (`library` server or `user` personal).
    func handleCollectionItems(_ payload: [String: WebJSON]?) async throws -> WebCatalogGridState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "source"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let kind = fields["source"]?.stringValue ?? "library"
        guard let home = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        let source = CatalogGridSource.collection(collectionID: collectionID, source: kind)
        let model = catalogGridModel(for: source, filters: [], sort: .titleAscending) { [home] in await home.scope() }
        return await gridState(model)
    }

    private func catalogGridModel(
        for source: CatalogGridSource,
        filters: [LibraryFilter],
        sort: LibrarySort,
        scope: @escaping @MainActor () async -> ProfileScope?
    ) -> LibraryCatalogModel {
        let key = LibraryCatalogModel.cacheKey(source: source, filters: filters, sort: sort)
        if let cached = catalogGridModels[key] { return cached }
        let model = LibraryCatalogModel(
            client: HomeClient(),
            source: source,
            filters: filters,
            sort: sort,
            scope: scope,
            posterWidth: { [weak self] in self?.homeModel?.posterWidth() }
        )
        catalogGridModels[key] = model
        return model
    }

    /// Loads the first page or advances to the next, then reports the grid.
    private func gridState(_ model: LibraryCatalogModel) async -> WebCatalogGridState {
        if case .loaded = model.loading {
            await model.loadMoreIfNeeded()
        } else {
            await model.load()
        }
        return Self.catalogGridState(model, baseURL: artworkServerBaseURL)
    }

    // MARK: - State

    func collectionsState(_ model: LibraryCollectionsModel) -> WebLibraryCollectionsState {
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
        }
        return WebLibraryCollectionsState(
            loading: Self.loadingState(model.loading),
            failure: failure,
            groups: (model.page?.groups ?? []).map { group in
                WebLibraryCollectionGroup(
                    id: group.id, name: group.name, kind: group.kind,
                    collections: group.collections.map {
                        Self.libraryCollectionCard($0, baseURL: artworkServerBaseURL)
                    }
                )
            },
            ungrouped: (model.page?.ungrouped ?? []).map {
                Self.libraryCollectionCard($0, baseURL: artworkServerBaseURL)
            }
        )
    }

    static func libraryCollectionCard(
        _ card: LibraryCollectionCard, baseURL: URL? = nil
    ) -> WebLibraryCollectionCard {
        WebLibraryCollectionCard(
            id: card.id,
            title: card.title,
            posterURL: ArtworkURLResolver.displayString(card.posterURL, against: baseURL),
            itemCount: card.itemCount,
            source: card.creatorProfileID == nil ? "library" : "user",
            creatorProfileID: card.creatorProfileID
        )
    }

    static func catalogGridState(
        _ model: LibraryCatalogModel, baseURL: URL? = nil
    ) -> WebCatalogGridState {
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
        }
        return WebCatalogGridState(
            loading: loadingState(model.loading),
            failure: failure,
            items: model.items.map { WebFeatureMapper.card($0, baseURL: baseURL) },
            total: model.total,
            totalExact: model.totalExact,
            hasMore: model.canLoadMore,
            isLoadingMore: model.isLoadingMore,
            windowStart: model.windowStart,
            hasEarlier: model.hasEarlier
        )
    }

    static func loadingState(_ loading: LibraryCollectionsModel.Loading) -> WebLoadingState {
        switch loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }

    static func loadingState(_ loading: LibraryCatalogModel.Loading) -> WebLoadingState {
        switch loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }
}
