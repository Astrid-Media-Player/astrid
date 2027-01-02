//
//  SectionBrowserModel.swift
//  Astrid
//

import Foundation
import Observation

/// The full list of one row, reached by "See all".
///
/// The row itself is the first page; this asks the browse for the same section
/// and keeps asking while the server offers a cursor. Each page rebuilds the
/// row's list on the server, so pages are appended and never re-requested: the
/// contract warns that a moving source can shift between pages.
@MainActor
@Observable
final class SectionBrowserModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    private(set) var items: [CatalogCard] = []
    private(set) var total = 0
    /// Whether the server vouched for `total` rather than estimating it.
    private(set) var totalExact = false
    private(set) var loading: Loading = .idle
    /// True while a later page is being fetched, so the footer can say so.
    private(set) var isLoadingMore = false
    let location: SectionLocation
    let title: String

    @ObservationIgnored private let client: any RowBrowsing
    @ObservationIgnored private let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored private let posterWidth: @MainActor () -> Int?
    @ObservationIgnored private var nextCursor: String?
    @ObservationIgnored private var seen: Set<String> = []

    /// The browse's maximum page size.
    static let pageSize = 100

    init(
        client: any RowBrowsing,
        location: SectionLocation,
        title: String,
        scope: @escaping @MainActor () async -> ProfileScope?,
        posterWidth: @escaping @MainActor () -> Int?
    ) {
        self.client = client
        self.location = location
        self.title = title
        self.scope = scope
        self.posterWidth = posterWidth
    }

    /// The first page read in flight, so a second caller waits for it.
    @ObservationIgnored private var firstPageTask: Task<Void, Never>?
    /// The next page read in flight while the list is already loaded.
    @ObservationIgnored private var moreTask: Task<Void, Never>?

    /// Whether another page can be asked for.
    var canLoadMore: Bool { nextCursor != nil && loading == .loaded }

    /// Reads the first page.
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
        total = 0
        totalExact = false
        nextCursor = nil
        seen = []
        loading = .idle
        await load()
    }

    /// Reads the same list into a new model (`CatalogPage`).
    func reread() async -> SectionBrowserModel? {
        let fresh = SectionBrowserModel(
            client: client, location: location, title: title, scope: scope, posterWidth: posterWidth
        )
        await fresh.load()
        return await fresh.extend(toCover: self) ? fresh : nil
    }

    /// Reads the next page, for a list that scrolls to its end.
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

    private func fetch(cursor: String?, replacing: Bool) async {
        loading = replacing ? .loading : .loaded
        guard let scope = await scope() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            let page = try await client.browse(
                location: location, scope, cursor: cursor, limit: Self.pageSize, posterWidth: posterWidth()
            )
            // A card repeated across pages (a moving source) is kept once.
            let fresh = page.items.filter { seen.insert($0.id).inserted }
            items += fresh
            total = page.total
            totalExact = page.totalExact
            nextCursor = page.nextCursor
            loading = .loaded
            HomeLog.sectionBrowsed(
                section: location.sectionID, items: items.count, total: page.total, more: page.hasMore
            )
        } catch {
            if error is CancellationError || Task.isCancelled {
                if replacing {
                    loading = .idle
                    items = []
                    total = 0
                    totalExact = false
                    nextCursor = nil
                    seen = []
                }
                return
            }
            if replacing {
                loading = .failed(Self.failure(for: error))
            } else {
                // A later page failing leaves what was already read in place;
                // asking again is the way forward, not losing the list.
                HomeLog.sectionFailed(location.sectionID, reason: Self.failure(for: error).title)
            }
        }
    }

    /// A failure in the terms the screen shows it: one classifier for every
    /// page, so two screens never word the same fault differently.
    private static func failure(for error: Error) -> LoadFailure {
        LoadFailure.describe(error)
    }
}

/// Browsing one row's full list.
nonisolated protocol RowBrowsing: Sendable {
    /// `GET /catalog` with `source=section` for the row at `location`.
    func browse(
        location: SectionLocation,
        _ scope: ProfileScope,
        cursor: String?,
        limit: Int,
        posterWidth: Int?
    ) async throws -> SectionPage
}

extension HomeClient: RowBrowsing {
    func browse(
        location: SectionLocation,
        _ scope: ProfileScope,
        cursor: String?,
        limit: Int,
        posterWidth: Int?
    ) async throws -> SectionPage {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .catalogBrowse, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        var query = [
            URLQueryItem(name: "source", value: "section"),
            URLQueryItem(name: "scope", value: location.scope.rawValue),
            URLQueryItem(name: "section_id", value: location.sectionID),
            URLQueryItem(name: "limit", value: String(limit))
        ]
        // A library row must name its library, or the server cannot resolve it.
        if let libraryID = location.libraryID {
            query.append(URLQueryItem(name: "library_id", value: libraryID))
        }
        if let cursor {
            query.append(URLQueryItem(name: "cursor", value: cursor))
        }
        if let posterWidth {
            query.append(URLQueryItem(name: "poster_width", value: String(posterWidth)))
        }
        components?.queryItems = query
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let page = try await get(url, scope: scope, decoding: SectionPage.self)
        let items = await namingEpisodeGroups(in: page.items, scope: scope, libraryID: location.libraryID)
        return SectionPage(items: items, total: page.total, totalExact: page.totalExact, nextCursor: page.nextCursor)
    }
}
