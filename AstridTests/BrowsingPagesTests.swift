//
//  BrowsingPagesTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// The three new sidebar pages: For You, the watchlist and the history.
struct BrowsingPagesTests {
    @Test
    func theOfficialForYouFixtureDecodes() throws {
        let row = try JSONDecoder().decode(ForYouRow.self, from: BrowsingFixture.forYou)
        #expect(row.title == "Because you enjoy Crime")
        #expect(row.items.map(\.title) == ["Heat"])
    }

    @Test
    func theOfficialWatchlistFixtureDecodesWithACursor() throws {
        let page = try JSONDecoder().decode(BrowsePage.self, from: BrowsingFixture.watchlist)
        #expect(page.items.map(\.id) == ["series:c"])
        #expect(page.nextCursor != nil, "the fixture has another page")
    }

    /// A history row is a catalog card plus `watch`, and the watch is what the
    /// page labels it with.
    @Test
    func theOfficialHistoryFixtureDecodesWithItsWatchRecord() throws {
        let page = try JSONDecoder().decode(HistoryPage.self, from: BrowsingFixture.history)
        let entry = try #require(page.entries.first)

        #expect(entry.card.id == "series:heat")
        #expect(entry.card.title == "Heat: The Series")
        #expect(entry.watch.completed)
        #expect(entry.watch.watchedAt != nil)
        #expect(entry.watch.status == "Watched")
        #expect(entry.watch.whenLabel != nil)
        #expect(page.nextCursor != nil)
    }

    @Test
    func anUnfinishedWatchSaysSo() {
        let watch = WatchRecord(mediaItemID: "e", watchedAt: nil, durationSeconds: 600, completed: false)
        #expect(watch.status == "Partly watched")
        #expect(watch.whenLabel == nil, "no date is shown when there is none")
    }

    @Test
    func theTitleEmptyStatesSayWhatTheListIsFor() {
        #expect(BrowseKind.watchlist.emptyTitle.contains("watchlist"))
        #expect(BrowseKind.watchlist.emptyMessage.contains("appear here"))
        #expect(BrowseKind.favorites.emptyTitle.contains("favourites"))
        #expect(BrowseKind.favorites.emptyMessage.contains("appear here"))
        #expect(BrowseKind.history.emptyTitle.contains("watched"))
        #expect(BrowseKind.history.emptyMessage.contains("most recent"))
    }

    /// `list_favorites_ok.json`: the same paged card collection the watchlist
    /// answers with, so the shared `BrowsePage` decodes it unchanged.
    @Test
    func theOfficialFavoritesFixtureDecodesWithACursor() throws {
        let page = try JSONDecoder().decode(BrowsePage.self, from: BrowsingFixture.favorites)
        #expect(page.items.map(\.id) == ["movie:c"])
        #expect(page.items.first?.kind == "movie")
        #expect(page.nextCursor != nil, "the fixture has another page")
    }

    /// `listFavorites`: `GET /api/v2/favorites`, the documented favourites
    /// listing (distinct from the watchlist at `/api/v2/watchlist`).
    @Test
    func theFavoritesEntryPointIsTheDocumentedFavoritesListing() {
        #expect(SiloAPIEntryPoint.favorites.path == "/api/v2/favorites")
        #expect(SiloAPIEntryPoint.favorites.path != SiloAPIEntryPoint.watchlist.path)
        #expect(SiloAPIEntryPoint.favoriteItem.path == "/api/v2/favorites/{item_id}")
    }
}

/// The pages' loading rules.
@MainActor
struct BrowsingModelTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func card(_ id: String) -> CatalogCard {
        CatalogCard(
            id: id, kind: "movie", title: id, seriesTitle: nil, seriesID: nil, year: nil,
            overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
            episodeNumber: nil, seasonNumber: nil, userState: nil
        )
    }

    private func grid(_ client: BrowsingStub, kind: BrowseKind = .watchlist) -> BrowseGridModel {
        BrowseGridModel(client: client, kind: kind, scope: { self.scope() }, posterWidth: { nil })
    }

    @Test
    func anEmptyWatchlistReportsEmptyRatherThanFailing() async {
        let client = BrowsingStub(watchlist: BrowsePage(items: [], nextCursor: nil))
        let model = grid(client)

        await model.load()

        #expect(model.loading == .loaded)
        #expect(model.isEmpty, "empty is a state, not an error")
    }

    @Test
    func watchlistPagesAppendOnceEach() async throws {
        let client = BrowsingStub(
            watchlist: BrowsePage(items: [card("a")], nextCursor: "c2"),
            watchlistNext: BrowsePage(items: [card("a"), card("b")], nextCursor: nil)
        )
        let model = grid(client)
        await model.load()

        await model.loadMoreIfNeeded()

        #expect(model.items.map(\.id) == ["a", "b"], "a repeated card is shown once")
        #expect(!model.canLoadMore)
    }

    @Test
    func watchlistCardsReportTheyAreInTheWatchlist() async throws {
        // The watchlist endpoint returns cards without a user state (or with
        // `in_watchlist` false), but every card in this grid is on the
        // watchlist by definition: the context menu must read "Remove from
        // Watchlist", not "Add to Watchlist".
        let episodeJSON = Data("""
        {"items": [{"content_id": "episode:show-s01e01", "type": "episode",
                    "title": "Pilot", "series_title": "Show", "series_id": "series:show",
                    "season_number": 1, "episode_number": 1, "genres": [],
                    "status": "matched",
                    "user_state": {"played": false, "is_favorite": false, "in_watchlist": false}}],
         "page": {"next_cursor": null, "has_more": false}}
        """.utf8)
        let page = try JSONDecoder().decode(BrowsePage.self, from: episodeJSON)
        let client = BrowsingStub(watchlist: page)
        let model = grid(client)

        await model.load()

        let item = model.items.first
        #expect(item?.isInWatchlist == true)
        #expect(item?.userState?.inWatchlist == true)
        #expect(item?.userState?.played == false, "the rest of the user state is kept")
    }

    @Test
    func historyCarriesWhenEachWasWatched() async throws {
        let page = try JSONDecoder().decode(HistoryPage.self, from: BrowsingFixture.history)
        let client = BrowsingStub(history: page)
        let model = grid(client, kind: .history)

        await model.load()

        let entry = try #require(model.items.first)
        #expect(model.watch(for: entry)?.completed == true)
    }

    @Test
    func historyContinuesAcrossEmptyAndOverlappingWindows() async throws {
        let first = try JSONDecoder().decode(HistoryPage.self, from: BrowsingFixture.history)
        let older = try #require(String(bytes: BrowsingFixture.history, encoding: .utf8))
            .replacingOccurrences(of: "heat", with: "older")
        let last = try JSONDecoder().decode(HistoryPage.self, from: Data(older.utf8))
        let client = BrowsingStub(history: first, historyPages: [
            "abc": HistoryPage(entries: [], nextCursor: "overlap"),
            "overlap": HistoryPage(entries: first.entries, nextCursor: "older"),
            "older": HistoryPage(entries: last.entries, nextCursor: nil)
        ])
        let model = grid(client, kind: .history)

        await model.load()
        await model.loadMoreIfNeeded()

        #expect(model.items.map(\.id) == ["series:heat", "series:older"])
        #expect(model.watchRecords["series:older"]?.completed == true)
        #expect(!model.canLoadMore)
    }

    @Test
    func historyStopsOnACursorCycleAndKeepsTheLoadedPageForRetry() async throws {
        let first = try JSONDecoder().decode(HistoryPage.self, from: BrowsingFixture.history)
        let client = BrowsingStub(history: first, historyPages: ["abc": first])
        let model = grid(client, kind: .history)

        await model.load()
        await model.loadMoreIfNeeded()

        #expect(model.items.count == 1)
        #expect(model.canLoadMore)
    }

    @Test
    func anEmptyFavouritesListReportsEmptyRatherThanFailing() async {
        let client = BrowsingStub(favorites: BrowsePage(items: [], nextCursor: nil))
        let model = grid(client, kind: .favorites)

        await model.load()

        #expect(model.loading == .loaded)
        #expect(model.isEmpty, "empty is a state, not an error")
    }

    @Test
    func favoritesPagesAppendOnceEachAndMarkCardsAsFavourites() async throws {
        let favoriteJSON = Data("""
        {"items": [{"content_id": "episode:show-s01e01", "type": "episode",
                    "title": "Pilot", "series_title": "Show", "series_id": "series:show",
                    "season_number": 1, "episode_number": 1, "genres": [],
                    "status": "matched",
                    "user_state": {"played": false, "is_favorite": false, "in_watchlist": false}}],
         "page": {"next_cursor": "c2", "has_more": true}}
        """.utf8)
        let next = BrowsePage(items: [card("movie:b")], nextCursor: nil)
        let client = BrowsingStub(favorites: try JSONDecoder().decode(BrowsePage.self, from: favoriteJSON), favoritesNext: next)
        let model = grid(client, kind: .favorites)

        await model.load()
        #expect(model.items.map(\.id) == ["episode:show-s01e01"])
        // Every card in this grid is a favourite by definition; the menu must
        // offer "Remove from Favourites" rather than "Add to Favourites".
        #expect(model.items.first?.userState?.isFavorite == true)
        #expect(model.items.first?.userState?.inWatchlist == false, "the rest of the user state is kept")

        await model.loadMoreIfNeeded()
        #expect(model.items.map(\.id) == ["episode:show-s01e01", "movie:b"])
        #expect(!model.canLoadMore)
    }

    @Test
    func favoritesDefaultToEmptyOnAReaderThatDoesNotImplementThem() async {
        let client = BrowsingStub()
        let model = grid(client, kind: .favorites)

        await model.load()

        #expect(model.loading == .loaded)
        #expect(model.items.isEmpty)
        #expect(model.isEmpty)
    }

    @Test
    func anUnreachableServerIsAFailureNotAnEmptyList() async {
        let client = BrowsingStub(watchlist: nil)
        let model = grid(client)

        await model.load()

        guard case .failed(let failure) = model.loading else {
            Issue.record("Expected a failure, got \(model.loading)")
            return
        }
        #expect(failure.kind == .unreachable)
        #expect(!model.isEmpty)
    }

    @Test
    func forYouLoadsItsRowAndSaysWhy() async {
        let client = BrowsingStub()
        let model = ForYouModel(client: client, scope: { self.scope() }, posterWidth: { nil })

        await model.load()

        #expect(model.title == "Because you enjoy Crime")
        #expect(model.items.count == 1)
        #expect(!model.isEmpty)
    }

    @Test
    func forYouWithNothingToShowIsEmptyNotBroken() async {
        let client = BrowsingStub(forYou: ForYouRow(title: "", items: []))
        let model = ForYouModel(client: client, scope: { self.scope() }, posterWidth: { nil })

        await model.load()

        #expect(model.isEmpty)
    }
}

/// The contract's fixtures.
enum BrowsingFixture {
    /// `get_for_you_main_ok.json`.
    static let forYou = Data(#"""
    {"type": "cluster", "title": "Because you enjoy Crime", "kind": "cluster", "key": "0",
     "items": [{"content_id": "movie:heat-1995", "type": "movie", "title": "Heat", "year": 1995,
                "genres": ["Crime"], "status": "matched"}]}
    """#.utf8)

    /// `list_watchlist_ok.json`.
    static let watchlist = Data(#"""
    {"items": [{"content_id": "series:c", "type": "series", "title": "Title series:c",
                "genres": [], "status": "matched"}],
     "page": {"next_cursor": "abc", "has_more": true}}
    """#.utf8)

    /// `list_history_ok.json`.
    static let history = Data(#"""
    {"items": [{"content_id": "series:heat", "type": "series", "title": "Heat: The Series",
                "genres": ["Crime"], "status": "matched",
                "watch": {"media_item_id": "episode:heat-s01e02", "watched_at": "2026-01-03T00:00:00.000Z",
                          "duration_seconds": 2600, "completed": true, "source": "playback"}}],
     "page": {"next_cursor": "abc", "has_more": true}}
    """#.utf8)

    /// `list_favorites_ok.json`.
    static let favorites = Data(#"""
    {"items": [{"content_id": "movie:c", "type": "movie", "title": "Title movie:c",
                "genres": [], "status": "matched"}],
     "page": {"next_cursor": "eyJ2IjoxfQ", "has_more": true}}
    """#.utf8)
}

/// A stand-in for the browsing reads.
actor BrowsingStub: BrowsingReading {
    private var forYouRow: ForYouRow
    private let firstWatchlist: BrowsePage?
    private let nextWatchlist: BrowsePage
    private let firstFavorites: BrowsePage?
    private let nextFavorites: BrowsePage
    private var historyPage: HistoryPage
    private let historyPages: [String: HistoryPage]

    init(
        forYou: ForYouRow = ForYouRow(title: "Because you enjoy Crime", items: []),
        watchlist: BrowsePage? = nil,
        watchlistNext: BrowsePage = BrowsePage(items: [], nextCursor: nil),
        favorites: BrowsePage? = nil,
        favoritesNext: BrowsePage = BrowsePage(items: [], nextCursor: nil),
        history: HistoryPage = HistoryPage(entries: [], nextCursor: nil),
        historyPages: [String: HistoryPage] = [:]
    ) {
        forYouRow = forYou
        firstWatchlist = watchlist
        nextWatchlist = watchlistNext
        firstFavorites = favorites
        nextFavorites = favoritesNext
        historyPage = history
        self.historyPages = historyPages
    }

    func forYou(_ scope: ProfileScope, limit: Int?, posterWidth: Int?) async throws -> ForYouRow {
        if forYouRow.items.isEmpty, forYouRow.title == "Because you enjoy Crime" {
            // The default row, for tests that only care that it loaded.
            let row = try JSONDecoder().decode(ForYouRow.self, from: BrowsingFixture.forYou)
            forYouRow = row
            return row
        }
        return forYouRow
    }

    func watchlist(_ scope: ProfileScope, cursor: String?, limit: Int, posterWidth: Int?) async throws -> BrowsePage {
        guard let firstWatchlist else { throw SiloAPIError.network(URLError(.cannotConnectToHost)) }
        return cursor == nil ? firstWatchlist : nextWatchlist
    }

    func favorites(_ scope: ProfileScope, cursor: String?, limit: Int, posterWidth: Int?) async throws -> BrowsePage {
        guard let firstFavorites else {
            // Exercised only when a test did not script favourites: fall back
            // to the protocol's default empty page.
            return BrowsePage(items: [], nextCursor: nil)
        }
        return cursor == nil ? firstFavorites : nextFavorites
    }

    func replaceHistory(_ page: HistoryPage) { historyPage = page }

    func history(_ scope: ProfileScope, cursor: String?, limit: Int, posterWidth: Int?) async throws -> HistoryPage {
        guard let cursor else { return historyPage }
        guard let page = historyPages[cursor] else { throw SiloAPIError.network(URLError(.timedOut)) }
        return page
    }
}
