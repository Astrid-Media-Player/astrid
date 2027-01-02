//
//  BrowsingModels.swift
//  Astrid
//

import Foundation
import Observation

/// Which list a grid page shows.
///
/// One model and one view serve all of them; the difference is only which read
/// fills the grid, and what the page says when it is empty.
enum BrowseKind: Equatable, Sendable {
    case watchlist
    case favorites
    case history

    /// The wire value the bridge uses for this list (`browse.grid`'s `kind`
    /// and the `kind` field of its answer).
    var wireName: String {
        switch self {
        case .watchlist: "watchlist"
        case .favorites: "favorites"
        case .history: "history"
        }
    }

    var title: String {
        switch self {
        case .watchlist: L10n.string("Watchlist")
        case .favorites: L10n.string("Favourites")
        case .history: L10n.string("History")
        }
    }

    /// What an empty list means, in the person's terms rather than the API's.
    var emptyTitle: String {
        switch self {
        case .watchlist: L10n.string("Your watchlist is empty")
        case .favorites: L10n.string("No favourites yet")
        case .history: L10n.string("Nothing watched yet")
        }
    }

    var emptyMessage: String {
        switch self {
        case .watchlist:
            L10n.string("Titles you add to your watchlist appear here.")
        case .favorites:
            L10n.string("Titles you mark as favourites appear here.")
        case .history:
            L10n.string("Titles you watch appear here, most recent first.")
        }
    }

    var systemImage: String {
        switch self {
        case .watchlist: "bookmark"
        case .favorites: "heart"
        case .history: "clock.arrow.circlepath"
        }
    }
}

/// A paged grid of cards: the watchlist, the favourites, or the watch history.
///
/// Pages are appended and never re-requested, as everywhere else in the app; a
/// card repeated across pages is shown once.
@MainActor
@Observable
final class BrowseGridModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    private(set) var loading: Loading = .idle
    private(set) var items: [CatalogCard] = []
    /// History rows carry when each was watched; empty for the watchlist and
    /// the favourites.
    private(set) var watchRecords: [String: WatchRecord] = [:]
    private(set) var isLoadingMore = false
    let kind: BrowseKind

    @ObservationIgnored private let client: any BrowsingReading
    @ObservationIgnored private let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored private let posterWidth: @MainActor () -> Int?
    @ObservationIgnored private var nextCursor: String?
    @ObservationIgnored private var seen: Set<String> = []

    /// The server's page size for these lists.
    static let pageSize = 60

    init(
        client: any BrowsingReading,
        kind: BrowseKind,
        scope: @escaping @MainActor () async -> ProfileScope?,
        posterWidth: @escaping @MainActor () -> Int?
    ) {
        self.client = client
        self.kind = kind
        self.scope = scope
        self.posterWidth = posterWidth
    }

    /// The first page read in flight, so a second caller waits for it instead
    /// of starting a duplicate or seeing the idle placeholder.
    @ObservationIgnored private var firstPageTask: Task<Void, Never>?
    /// The next page read in flight while a list is already loaded.
    @ObservationIgnored private var moreTask: Task<Void, Never>?

    var canLoadMore: Bool { nextCursor != nil && loading == .loaded }
    /// Nothing yet, and the read finished: an empty list, which is not a fault.
    var isEmpty: Bool { loading == .loaded && items.isEmpty }

    func load() async {
        // The next page is requested through `loadMoreIfNeeded`; a plain load
        // must not re-read the first page over the list that arrived.
        guard loading != .loaded else { return }
        if let firstPageTask {
            await firstPageTask.value
            return
        }
        if let moreTask {
            await moreTask.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetch(cursor: nil, replacing: true)
        }
        firstPageTask = task
        await task.value
        if firstPageTask == task {
            firstPageTask = nil
        }
    }

    func reload() async {
        firstPageTask?.cancel()
        firstPageTask = nil
        moreTask?.cancel()
        moreTask = nil
        isLoadingMore = false
        items = []
        watchRecords = [:]
        nextCursor = nil
        seen = []
        loading = .idle
        await load()
    }

    /// Reads the same list into a new model (`CatalogPage`).
    func reread() async -> BrowseGridModel? {
        let fresh = BrowseGridModel(client: client, kind: kind, scope: scope, posterWidth: posterWidth)
        await fresh.load()
        return await fresh.extend(toCover: self) ? fresh : nil
    }

    func loadMoreIfNeeded() async {
        if let moreTask {
            await moreTask.value
            return
        }
        guard canLoadMore, !isLoadingMore, let cursor = nextCursor else { return }
        isLoadingMore = true
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetch(cursor: cursor, replacing: false)
            self.isLoadingMore = false
        }
        moreTask = task
        await task.value
        if moreTask == task {
            moreTask = nil
        }
    }

    /// When a history row was watched, for its label.
    func watch(for card: CatalogCard) -> WatchRecord? {
        watchRecords[card.id]
    }

    private func fetch(cursor: String?, replacing: Bool) async {
        loading = replacing ? .loading : .loaded
        guard let scope = await scope() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            try await readPage(scope, cursor: cursor, replacing: replacing)
        } catch {
            if case .network(let urlError) = error as? SiloAPIError, urlError.code == .cancelled {
                // The page went away: not a failure to show.
                if replacing { loading = .idle }
                return
            }
            if error is CancellationError || Task.isCancelled {
                if replacing {
                    loading = .idle
                    items = []
                    watchRecords = [:]
                }
                return
            }
            if replacing {
                loading = .failed(LoadFailure.describe(error))
            } else {
                // A later page failing leaves what was read in place.
                HomeLog.sectionFailed(kind.title, reason: LoadFailure.describe(error).title)
            }
        }
    }

    /// Reads one page of this list's cards and applies them to the grid.
    private func readPage(_ scope: ProfileScope, cursor: String?, replacing: Bool) async throws {
        let width = posterWidth()
        switch kind {
        case .watchlist:
            let page = try await client.watchlist(scope, cursor: cursor, limit: Self.pageSize, posterWidth: width)
            // The watchlist endpoint's cards do not carry a viewer state
            // (or carry one with `in_watchlist` unset), but every card in
            // this list is on the profile's watchlist by definition. Mark
            // those cards as listed so their right-click menu offers
            // "Remove from Watchlist" rather than "Add to Watchlist".
            let items = page.items.map { card in
                card.userState?.inWatchlist == true ? card : card.settingInWatchlist(true)
            }
            apply(items, next: page.nextCursor, replacing: replacing)
        case .favorites:
            let page = try await client.favorites(scope, cursor: cursor, limit: Self.pageSize, posterWidth: width)
            // Like the watchlist, the favourites listing may not carry the
            // viewer's flag on each card; every card in this grid IS one of
            // the profile's favourites, so mark it as such so the card's
            // menu offers "Remove from Favourites" rather than "Add".
            let items = page.items.map { card in
                card.userState?.isFavorite == true ? card : card.settingFavorite(true)
            }
            apply(items, next: page.nextCursor, replacing: replacing)
        case .history:
            try await readHistory(scope, cursor: cursor, width: width, replacing: replacing)
        }
    }

    /// Silo's listHistory scans raw watches before grouping by movie or series.
    /// Even an empty window can lead to more titles (api-contract.md, listHistory).
    private func readHistory(_ scope: ProfileScope, cursor: String?, width: Int?, replacing: Bool) async throws {
        var cursor = cursor
        var visited = Set<String>()
        while true {
            try Task.checkCancellation()
            if let cursor, !visited.insert(cursor).inserted {
                throw SiloAPIError.undecodableResponse(.watchHistory)
            }
            let page = try await client.history(scope, cursor: cursor, limit: Self.pageSize, posterWidth: width)
            try Task.checkCancellation()
            if let next = page.nextCursor, page.entries.allSatisfy({ seen.contains($0.card.id) }) {
                cursor = next
                continue
            }
            for entry in page.entries { watchRecords[entry.card.id] = entry.watch }
            apply(page.entries.map(\.card), next: page.nextCursor, replacing: replacing)
            return
        }
    }

    private func apply(_ cards: [CatalogCard], next: String?, replacing: Bool) {
        let fresh = cards.filter { seen.insert($0.id).inserted }
        items += fresh
        nextCursor = next
        loading = .loaded
        if replacing { items = fresh }
    }
}

/// "For you": the server's main recommendation row.
///
/// A row rather than a list, so it does not page; the cards are the same
/// catalog items a Home row shows.
@MainActor
@Observable
final class ForYouModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    private(set) var loading: Loading = .idle
    private(set) var items: [CatalogCard] = []
    private(set) var title = ""

    @ObservationIgnored private let client: any BrowsingReading
    @ObservationIgnored private let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored private let posterWidth: @MainActor () -> Int?
    /// The read in flight, so a second caller waits for it.
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    init(
        client: any BrowsingReading,
        scope: @escaping @MainActor () async -> ProfileScope?,
        posterWidth: @escaping @MainActor () -> Int?
    ) {
        self.client = client
        self.scope = scope
        self.posterWidth = posterWidth
    }

    var isEmpty: Bool { loading == .loaded && items.isEmpty }

    func load() async {
        if let loadTask {
            await loadTask.value
            return
        }
        guard loading != .loaded else { return }
        loading = .loading
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetch()
        }
        loadTask = task
        await task.value
        if loadTask == task {
            loadTask = nil
        }
    }

    func reload() async {
        loadTask?.cancel()
        loadTask = nil
        loading = .idle
        items = []
        await load()
    }

    /// Reads the same row into a new model (`CatalogPage`).
    func reread() async -> ForYouModel? {
        let fresh = ForYouModel(client: client, scope: scope, posterWidth: posterWidth)
        await fresh.load()
        return fresh
    }

    private func fetch() async {
        guard let scope = await scope() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            let row = try await client.forYou(scope, limit: nil, posterWidth: posterWidth())
            title = row.title
            items = row.items
            loading = .loaded
        } catch {
            if case .network(let urlError) = error as? SiloAPIError, urlError.code == .cancelled {
                loading = .idle
                return
            }
            if error is CancellationError || Task.isCancelled {
                loading = .idle
                items = []
                return
            }
            loading = .failed(LoadFailure.describe(error))
        }
    }
}

/// The reads behind the grid pages.
nonisolated protocol BrowsingReading: Sendable {
    /// `getForYouMain`: the profile's main recommendation row.
    func forYou(_ scope: ProfileScope, limit: Int?, posterWidth: Int?) async throws -> ForYouRow
    /// `listWatchlist`: the profile's watchlist, a page at a time.
    func watchlist(_ scope: ProfileScope, cursor: String?, limit: Int, posterWidth: Int?) async throws -> BrowsePage
    /// `listFavorites`: the profile's favourites as catalog cards, newest
    /// favourite first, a page at a time.
    func favorites(_ scope: ProfileScope, cursor: String?, limit: Int, posterWidth: Int?) async throws -> BrowsePage
    /// `listHistory`: what the profile has watched, a page at a time.
    func history(_ scope: ProfileScope, cursor: String?, limit: Int, posterWidth: Int?) async throws -> HistoryPage
}

extension BrowsingReading {
    /// Lists that existed before favourites default to an empty favourites
    /// page, so stand-ins for the other reads need not implement it.
    func favorites(_ scope: ProfileScope, cursor: String?, limit: Int, posterWidth: Int?) async throws -> BrowsePage {
        BrowsePage(items: [], nextCursor: nil)
    }
}

extension HomeClient: BrowsingReading {
    func forYou(_ scope: ProfileScope, limit: Int?, posterWidth: Int?) async throws -> ForYouRow {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .forYouMain, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        var query: [URLQueryItem] = []
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        if let posterWidth { query.append(URLQueryItem(name: "poster_width", value: String(posterWidth))) }
        components?.queryItems = query.isEmpty ? nil : query
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: ForYouRow.self)
    }

    func watchlist(_ scope: ProfileScope, cursor: String?, limit: Int, posterWidth: Int?) async throws -> BrowsePage {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .watchlist, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = Self.pageQuery(cursor: cursor, limit: limit, posterWidth: posterWidth)
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let page = try await get(url, scope: scope, decoding: BrowsePage.self)
        return try await completingEpisodes(in: page, scope: scope)
    }

    func favorites(_ scope: ProfileScope, cursor: String?, limit: Int, posterWidth: Int?) async throws -> BrowsePage {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .favorites, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = Self.pageQuery(cursor: cursor, limit: limit, posterWidth: posterWidth)
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let page = try await get(url, scope: scope, decoding: BrowsePage.self)
        return try await completingEpisodes(in: page, scope: scope)
    }

    func history(_ scope: ProfileScope, cursor: String?, limit: Int, posterWidth: Int?) async throws -> HistoryPage {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .watchHistory, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = Self.pageQuery(cursor: cursor, limit: limit, posterWidth: posterWidth)
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: HistoryPage.self)
    }

    /// The paging parameters the two list reads share.
    private static func pageQuery(cursor: String?, limit: Int, posterWidth: Int?) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let posterWidth { items.append(URLQueryItem(name: "poster_width", value: String(posterWidth))) }
        return items
    }
}
