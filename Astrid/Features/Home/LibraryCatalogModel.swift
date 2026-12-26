//
//  LibraryCatalogModel.swift
//  Astrid
//

import Foundation
import Observation

// MARK: - Paged catalog grid (library titles / a collection's titles)

/// What a paged catalog grid lists: a whole library, or one collection's titles.
nonisolated enum CatalogGridSource: Equatable, Sendable {
    /// The library's own titles, filtered by its kind's media type.
    case library(libraryID: String, kind: Library.Kind)
    /// A curated collection's titles: `library` (server) or `user` (personal).
    case collection(collectionID: String, source: String)

    /// The library the grid is limited to; nil for a collection, which may
    /// span several.
    var libraryID: String? {
        guard case .library(let id, _) = self else { return nil }
        return id
    }

    var cacheKey: String {
        switch self {
        case .library(let id, _): "library/\(id)"
        case .collection(let id, let source): "collection/\(source)/\(id)"
        }
    }
}

/// A paged grid of cards from `GET /api/v2/catalog`: a library's whole list
/// (the Library tab) or a collection's titles.
///
/// A library model holds a contiguous window of the full filtered, sorted
/// result: `windowStart` is the full-list index of `items[0]`. Jumping to a
/// letter seeks a window around its position without reading the titles before
/// it; `loadEarlierIfNeeded` fetches the page above it and `loadMoreIfNeeded`
/// continues after it.
@MainActor
@Observable
final class LibraryCatalogModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    private(set) var loading: Loading = .idle
    private(set) var items: [CatalogCard] = []
    private(set) var total = 0
    private(set) var totalExact = false
    private(set) var isLoadingMore = false
    /// Full-list index of `items[0]` in the current sorted result.
    private(set) var windowStart = 0
    let source: CatalogGridSource
    let filters: [LibraryFilter]
    let sort: LibrarySort

    @ObservationIgnored private let client: any LibraryTabsReading
    @ObservationIgnored private let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored private let posterWidth: @MainActor () -> Int?
    @ObservationIgnored private var nextCursor: String?
    @ObservationIgnored private var seen: Set<String> = []
    @ObservationIgnored private var firstPageTask: Task<Void, Never>?
    @ObservationIgnored private var moreTask: Task<Void, Never>?
    @ObservationIgnored private var earlierTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    static let pageSize = 60
    /// How many titles before a jumped-to letter are read with its window so
    /// a little context sits just above it.
    static let jumpLead = 24

    init(
        client: any LibraryTabsReading,
        source: CatalogGridSource,
        filters: [LibraryFilter] = [],
        sort: LibrarySort = .titleAscending,
        scope: @escaping @MainActor () async -> ProfileScope?,
        posterWidth: @escaping @MainActor () -> Int?
    ) {
        self.client = client
        self.source = source
        self.filters = filters
        self.sort = sort
        self.scope = scope
        self.posterWidth = posterWidth
    }

    /// The model's cache identity: the source, active filters and order, so
    /// differently filtered or sorted views keep separate paging state.
    nonisolated static func cacheKey(
        source: CatalogGridSource,
        filters: [LibraryFilter],
        sort: LibrarySort = .titleAscending
    ) -> String {
        var key = source.cacheKey
        if !filters.isEmpty {
            key += "|" + filters.map(\.cacheKey).sorted().joined(separator: "&")
        }
        return key + "|" + sort.cacheKey
    }

    var canLoadMore: Bool { nextCursor != nil && loading == .loaded }
    var hasEarlier: Bool { windowStart > 0 }
    var isEmpty: Bool { loading == .loaded && items.isEmpty }

    /// Whether a failure is a read that was stopped (the page went away).
    nonisolated static func isCancellation(_ error: Error) -> Bool {
        if case .network(let urlError) = error as? SiloAPIError, urlError.code == .cancelled { return true }
        return error is CancellationError
    }

    func load() async {
        guard loading != .loaded else { return }
        if let firstPageTask {
            await firstPageTask.value
            return
        }
        if let moreTask {
            await moreTask.value
            return
        }
        if let earlierTask {
            await earlierTask.value
            return
        }
        generation += 1
        let myGeneration = generation
        loading = .loading
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetchFirstPage(generation: myGeneration)
        }
        firstPageTask = task
        await task.value
        if firstPageTask == task { firstPageTask = nil }
    }

    func reload() async {
        generation += 1
        firstPageTask?.cancel()
        firstPageTask = nil
        moreTask?.cancel()
        moreTask = nil
        earlierTask?.cancel()
        earlierTask = nil
        isLoadingMore = false
        items = []
        windowStart = 0
        nextCursor = nil
        seen = []
        total = 0
        totalExact = false
        loading = .idle
        await load()
    }

    /// Reads the page after the current window (cursor continuation).
    func loadMoreIfNeeded() async {
        if let moreTask {
            await moreTask.value
            return
        }
        guard canLoadMore, !isLoadingMore, let cursor = nextCursor else { return }
        isLoadingMore = true
        let myGeneration = generation
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetchMore(cursor: cursor, generation: myGeneration)
            self.isLoadingMore = false
        }
        moreTask = task
        await task.value
        if moreTask == task { moreTask = nil }
    }

    /// Reads the page above a jumped-to window, preserving the titles already
    /// loaded below it.
    func loadEarlierIfNeeded() async {
        if let earlierTask {
            await earlierTask.value
            return
        }
        guard hasEarlier, loading == .loaded else { return }
        let start = max(0, windowStart - Self.pageSize)
        let count = windowStart - start
        guard count > 0 else { return }
        let myGeneration = generation
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetchEarlier(start: start, count: count, generation: myGeneration)
        }
        earlierTask = task
        await task.value
        if earlierTask == task { earlierTask = nil }
    }

    /// Moves the window to `position` by seeking the server (not filtering the
    /// library), returning a load failure when the seek could not be read. A
    /// cancelled seek returns nil and leaves the current window intact.
    func jump(to position: Int) async -> LoadFailure? {
        let target = max(0, position)
        generation += 1
        let myGeneration = generation
        firstPageTask?.cancel()
        firstPageTask = nil
        moreTask?.cancel()
        moreTask = nil
        earlierTask?.cancel()
        earlierTask = nil
        isLoadingMore = false
        guard let scope = await scope() else {
            return LoadFailure(kind: .signedOut)
        }
        let start = max(0, target - Self.jumpLead)
        do {
            let page = try await client.catalogPage(
                LibraryCatalogPageRequest(
                    source: source,
                    filters: filters,
                    sort: sort,
                    cursor: nil,
                    limit: Self.pageSize,
                    posterWidth: posterWidth(),
                    seek: start > 0 ? start : nil
                ),
                scope
            )
            guard myGeneration == generation, !Task.isCancelled else { return nil }
            var freshSeen: Set<String> = []
            var freshItems: [CatalogCard] = []
            for card in page.items where freshSeen.insert(card.id).inserted {
                freshItems.append(card)
            }
            items = freshItems
            seen = freshSeen
            windowStart = start
            total = page.total
            totalExact = page.totalExact
            nextCursor = page.nextCursor
            loading = .loaded
            return nil
        } catch {
            guard myGeneration == generation, !Self.isCancellation(error), !Task.isCancelled else {
                return nil
            }
            return LoadFailure.describe(error)
        }
    }

    private func fetchFirstPage(generation myGeneration: Int) async {
        guard let scope = await scope() else {
            guard myGeneration == generation else { return }
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            let page = try await client.catalogPage(
                LibraryCatalogPageRequest(
                    source: source,
                    filters: filters,
                    sort: sort,
                    cursor: nil,
                    limit: Self.pageSize,
                    posterWidth: posterWidth()
                ),
                scope
            )
            guard myGeneration == generation, !Task.isCancelled else { return }
            items = []
            seen = []
            windowStart = 0
            total = page.total
            totalExact = page.totalExact
            for card in page.items where seen.insert(card.id).inserted {
                items.append(card)
            }
            nextCursor = page.nextCursor
            loading = .loaded
        } catch {
            guard myGeneration == generation else { return }
            if Self.isCancellation(error) || Task.isCancelled {
                items = []
                loading = .idle
                return
            }
            loading = .failed(LoadFailure.describe(error))
        }
    }

    private func fetchMore(cursor: String, generation myGeneration: Int) async {
        guard let scope = await scope() else { return }
        do {
            let page = try await client.catalogPage(
                LibraryCatalogPageRequest(
                    source: source,
                    filters: filters,
                    sort: sort,
                    cursor: cursor,
                    limit: Self.pageSize,
                    posterWidth: posterWidth()
                ),
                scope
            )
            guard myGeneration == generation, !Task.isCancelled else { return }
            for card in page.items where !seen.contains(card.id) {
                seen.insert(card.id)
                items.append(card)
            }
            nextCursor = page.nextCursor
            total = max(total, windowStart + items.count)
            loading = .loaded
        } catch {
            if !Self.isCancellation(error) && !Task.isCancelled {
                // A later page failing leaves what was read in place.
                HomeLog.sectionFailed(source.cacheKey, reason: LoadFailure.describe(error).title)
            }
        }
    }

    private func fetchEarlier(start: Int, count: Int, generation myGeneration: Int) async {
        guard let scope = await scope() else { return }
        do {
            let page = try await client.catalogPage(
                LibraryCatalogPageRequest(
                    source: source,
                    filters: filters,
                    sort: sort,
                    cursor: nil,
                    limit: count,
                    posterWidth: posterWidth(),
                    seek: start > 0 ? start : nil
                ),
                scope
            )
            guard myGeneration == generation, !Task.isCancelled else { return }
            let fresh = page.items.filter { !seen.contains($0.id) }
            for card in fresh {
                seen.insert(card.id)
            }
            items.insert(contentsOf: fresh, at: 0)
            windowStart = start
            total = max(total, page.total)
        } catch {
            if !Self.isCancellation(error) && !Task.isCancelled {
                HomeLog.sectionFailed(source.cacheKey, reason: LoadFailure.describe(error).title)
            }
        }
    }
}

extension LibraryCatalogModel {
    /// Reads the same window into a new model (`CatalogPage`).
    func reread() async -> LibraryCatalogModel? {
        while !Task.isCancelled {
            let start = windowStart
            let fresh = LibraryCatalogModel(
                client: client, source: source, filters: filters, sort: sort, scope: scope, posterWidth: posterWidth
            )
            if start > 0, let failure = await fresh.jump(to: start + Self.jumpLead) {
                fresh.loading = .failed(failure)
                return fresh
            }
            if fresh.items.isEmpty {
                // At the top, or the list no longer reaches this far down.
                fresh.loading = .idle
                await fresh.load()
            }
            guard await fresh.extend(toCover: self) else { return nil }
            // A letter jump moved the window meanwhile: read the new one.
            if windowStart == start { return fresh }
        }
        return nil
    }
}
