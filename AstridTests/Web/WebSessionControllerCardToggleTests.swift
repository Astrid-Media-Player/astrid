//
//  WebSessionControllerCardToggleTests.swift
//  AstridTests
//
//  `home.toggleCard` beyond the Home rows: the watchlist screen (and every
//  other grid) offers the same card menu for items Home may not carry, so a
//  removal there must write the server, not fail because the card is not in
//  the Home rows.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct WebSessionControllerCardToggleTests {
    /// The Home layout holds Heat only; the watchlist grid holds another show.
    private static let layout = Data(#"""
    {"sections": [{"id": "continue_watching", "section_type": "continue_watching",
       "title": "Continue Watching", "featured": false, "is_custom": false}],
     "included_sections": [{"id": "continue_watching", "section_type": "continue_watching",
       "title": "Continue Watching", "featured": false, "is_custom": false,
       "items": [{"content_id": "movie:heat-1995", "type": "movie", "title": "Heat",
                  "user_state": {"played": false, "is_favorite": false, "in_watchlist": true}}]}]}
    """#.utf8)

    private let profile = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )

    private func makeController(reading: CardToggleHomeReading) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        controller.homeModel = HomeModel(
            client: reading,
            baseURL: URL(string: "http://10.0.0.2:8090")!,
            profile: profile,
            accountName: "laura",
            scope: {
                ProfileScope(
                    baseURL: URL(string: "http://10.0.0.2:8090")!,
                    accessToken: "token",
                    profileID: "p-owner",
                    profileToken: nil
                )
            },
            posterWidth: { nil }
        )
        return controller
    }

    /// The watchlist grid's card is not on Home: passing the target value
    /// removes it with one write (no membership read), and the cached
    /// watchlist grid is dropped so the next read lists the server's current
    /// watchlist without it.
    @Test
    func removingAnItemOffHomeWritesTheTargetValueAndDropsTheWatchlistCache() async throws {
        let reading = CardToggleHomeReading(layout: Self.layout)
        await reading.setWatchlistFlag("series:other", true)
        let controller = try makeController(reading: reading)
        _ = try await controller.handleHomeLayout(nil)
        // A watchlist grid was read before the removal: its cached page would
        // still show the removed item.
        controller.browseModels["watchlist"] = BrowseGridModel(
            client: BrowseTestReading(),
            kind: .watchlist,
            scope: { nil },
            posterWidth: { nil }
        )

        let result = try await controller.handleHomeToggleCard([
            "kind": .string("watchlist"),
            "itemID": .string("series:other"),
            "value": .bool(false)
        ])

        #expect(result.accepted)
        #expect(result.added == false)
        #expect(await reading.watchlistWrites.last?.0 == "series:other")
        #expect(await reading.watchlistWrites.last?.1 == false)
        #expect(await reading.membershipReads.isEmpty, "the target value needs no membership read")
        #expect(controller.browseModels["watchlist"] == nil)
    }

    /// Without a target value the toggle reads the membership and flips it:
    /// also for a card that is not on Home.
    @Test
    func togglingAnItemOffHomeReadsMembershipThenWritesTheOpposite() async throws {
        let reading = CardToggleHomeReading(layout: Self.layout)
        await reading.setWatchlistFlag("series:other", true)
        let controller = try makeController(reading: reading)
        _ = try await controller.handleHomeLayout(nil)

        let result = try await controller.handleHomeToggleCard([
            "kind": .string("watchlist"),
            "itemID": .string("series:other")
        ])

        #expect(result.accepted)
        #expect(result.added == false)
        #expect(await reading.membershipReads.contains { !$0.0 && $0.1 == "series:other" })
        #expect(await reading.watchlistWrites.last?.0 == "series:other")
        #expect(await reading.watchlistWrites.last?.1 == false)
    }

    /// Removing a favourite (not a watchlist entry) also drops the cached
    /// favourites grid so the next read lists the server's current
    /// favourites without it, and leaves the watchlist cache untouched.
    @Test
    func removingAFavouriteDropsTheFavouritesCacheOnly() async throws {
        let reading = CardToggleHomeReading(layout: Self.layout)
        let controller = try makeController(reading: reading)
        _ = try await controller.handleHomeLayout(nil)
        controller.browseModels["favorites"] = BrowseGridModel(
            client: BrowseTestReading(),
            kind: .favorites,
            scope: { nil },
            posterWidth: { nil }
        )
        controller.browseModels["watchlist"] = BrowseGridModel(
            client: BrowseTestReading(),
            kind: .watchlist,
            scope: { nil },
            posterWidth: { nil }
        )

        let result = try await controller.handleHomeToggleCard([
            "kind": .string("favorite"),
            "itemID": .string("series:other"),
            "value": .bool(false)
        ])

        #expect(result.accepted)
        #expect(result.added == false)
        #expect(await reading.favoriteWrites.last?.0 == "series:other")
        #expect(await reading.favoriteWrites.last?.1 == false)
        #expect(controller.browseModels["favorites"] == nil)
        #expect(controller.browseModels["watchlist"] != nil, "a favourites write leaves the watchlist cache alone")
    }

    /// A favourites write that the server refuses leaves the cached
    /// favourites grid in place.
    @Test
    func aRefusedFavoriteWriteLeavesTheFavouritesCacheInPlace() async throws {
        let reading = CardToggleHomeReading(layout: Self.layout)
        await reading.failFavoriteWrites(SiloAPIError.network(URLError(.timedOut)))
        let controller = try makeController(reading: reading)
        _ = try await controller.handleHomeLayout(nil)
        controller.browseModels["favorites"] = BrowseGridModel(
            client: BrowseTestReading(),
            kind: .favorites,
            scope: { nil },
            posterWidth: { nil }
        )

        let result = try await controller.handleHomeToggleCard([
            "kind": .string("favorite"),
            "itemID": .string("series:other"),
            "value": .bool(false)
        ])

        #expect(!result.accepted)
        #expect(controller.browseModels["favorites"] != nil)
    }

    @Test
    func revisitingAPersonDropsCreditsAfterVisibilityChanges() async throws {
        let controller = try makeController(reading: CardToggleHomeReading(layout: Self.layout))
        let scope = try #require(await controller.homeModel?.scope())
        let reading = PersonStub()
        controller.personModels["person:1"] = PersonModel(
            client: reading, personID: "person:1", knownName: "Al Pacino", scope: { scope })
        let request: [String: WebJSON] = ["personID": .string("person:1")]
        let visible = try await controller.handlePersonDetail(request)
        #expect(visible.credits.map(\.title) == ["Heat"])
        await reading.hidePerson()
        let hidden = try await controller.handlePersonDetail(request)
        #expect(hidden.person == nil)
        #expect(hidden.credits.isEmpty)
    }

    @Test
    func historyPagesOnlyOnContinuationAndRechecksVisibilityOnReturn() async throws {
        let controller = try makeController(reading: CardToggleHomeReading(layout: Self.layout))
        _ = try await controller.handleHomeLayout(nil)
        let scope = try #require(await controller.homeModel?.scope())
        let page = try JSONDecoder().decode(HistoryPage.self, from: BrowsingFixture.history)
        let movie = try #require(String(data: BrowsingFixture.history, encoding: .utf8))
            .replacingOccurrences(of: "series:heat", with: "movie:heat")
            .replacingOccurrences(of: "episode:heat-s01e02", with: "movie:heat")
            .replacingOccurrences(of: "series", with: "movie")
        let older = try JSONDecoder().decode(HistoryPage.self, from: Data(movie.utf8))
        let client = BrowsingStub(history: page, historyPages: [
            "abc": HistoryPage(entries: older.entries, nextCursor: nil)
        ])
        controller.browseModels["history"] = BrowseGridModel(
            client: client, kind: .history, scope: { scope }, posterWidth: { nil })
        let request: [String: WebJSON] = ["kind": .string("history")]
        let first = try await controller.handleBrowseGrid(request)
        #expect(first.watchRecords["series:heat"]?.mediaItemID == "episode:heat-s01e02")
        let next = try await controller.handleBrowseGrid(["kind": .string("history"), "more": .bool(true)])
        #expect(next.items.map(\.id) == ["series:heat", "movie:heat"])
        #expect(!next.hasMore)
        #expect(next.items.allSatisfy { !$0.isPlayable && !$0.isDirectlyPlayable && $0.playContentID == nil })
        await client.replaceHistory(HistoryPage(entries: [], nextCursor: nil))
        let hidden = try await controller.handleBrowseGrid(request)
        #expect(hidden.items.isEmpty)
        #expect(hidden.watchRecords.isEmpty)
    }

    /// `browse.grid` accepts the favourites kind and answers a
    /// `browse.state.v1` grid whose kind is "favorites".
    @Test
    func browseGridAcceptsFavoritesKind() async throws {
        let reading = CardToggleHomeReading(layout: Self.layout)
        let controller = try makeController(reading: reading)
        _ = try await controller.handleHomeLayout(nil)
        controller.browseModels["favorites"] = BrowseGridModel(
            client: BrowseTestReading(),
            kind: .favorites,
            scope: { nil },
            posterWidth: { nil }
        )

        let state = try await controller.handleBrowseGrid(["kind": .string("favorites")])

        #expect(state.kind == "favorites")
        #expect(state.schema == WebBrowseGridState.schemaVersion)
    }

    /// The wire name of the favourites kind is "favorites" (Silo's own
    /// `listFavorites` spelling), not the frontend's British copy.
    @Test
    func favoritesKindWireNameIsFavorites() {
        #expect(BrowseKind.favorites.wireName == "favorites")
        #expect(BrowseKind.favorites.title == "Favourites")
    }

    /// A refused write answers `accepted: false` and leaves the cached
    /// watchlist grid alone (nothing changed on the server).
    @Test
    func aRefusedOffHomeWriteIsNotAccepted() async throws {
        let reading = CardToggleHomeReading(layout: Self.layout)
        await reading.failWatchlistWrites(SiloAPIError.network(URLError(.timedOut)))
        let controller = try makeController(reading: reading)
        _ = try await controller.handleHomeLayout(nil)
        controller.browseModels["watchlist"] = BrowseGridModel(
            client: BrowseTestReading(),
            kind: .watchlist,
            scope: { nil },
            posterWidth: { nil }
        )

        let result = try await controller.handleHomeToggleCard([
            "kind": .string("watchlist"),
            "itemID": .string("series:other"),
            "value": .bool(false)
        ])

        #expect(!result.accepted)
        #expect(result.added == nil)
        #expect(result.failureMessage == LoadFailure(kind: .unreachable).message)
        #expect(controller.browseModels["watchlist"] != nil)
    }
}

/// A Home reading with the membership read and the toggle writes recorded.
actor CardToggleHomeReading: HomeReading, EpisodePersonalListActing {
    private let layoutData: Data
    private var favoriteFlags: [String: Bool] = [:]
    private var watchlistFlags: [String: Bool] = [:]
    private(set) var favoriteWrites: [(String, Bool)] = []
    private(set) var watchlistWrites: [(String, Bool)] = []
    private(set) var membershipReads: [(Bool, String)] = []
    private var watchlistWriteError: Error?
    private var favoriteWriteError: Error?

    init(layout: Data) {
        layoutData = layout
    }

    func setWatchlistFlag(_ id: String, _ value: Bool) { watchlistFlags[id] = value }
    func failWatchlistWrites(_ error: Error) { watchlistWriteError = error }
    func failFavoriteWrites(_ error: Error) { favoriteWriteError = error }

    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        try JSONDecoder().decode(HomeLayout.self, from: layoutData)
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        try JSONDecoder().decode(HomeSection.self, from: layoutData)
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}

    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {
        favoriteWrites.append((itemID, favorite))
        if let favoriteWriteError { throw favoriteWriteError }
        favoriteFlags[itemID] = favorite
    }

    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {
        watchlistWrites.append((itemID, inWatchlist))
        if let watchlistWriteError { throw watchlistWriteError }
        watchlistFlags[itemID] = inWatchlist
    }

    func personalListMembership(favorites: Bool, itemID: String, _ scope: ProfileScope) async throws -> Bool {
        membershipReads.append((favorites, itemID))
        return favorites ? favoriteFlags[itemID] ?? false : watchlistFlags[itemID] ?? false
    }
}

/// A browsing reading for building the cached watchlist grid model the test
/// asserts is dropped; it is never asked for a page.
private actor BrowseTestReading: BrowsingReading {
    func forYou(_ scope: ProfileScope, limit: Int?, posterWidth: Int?) async throws -> ForYouRow {
        ForYouRow(title: "", items: [])
    }
    func watchlist(_ scope: ProfileScope, cursor: String?, limit: Int, posterWidth: Int?) async throws -> BrowsePage {
        BrowsePage(items: [], nextCursor: nil)
    }
    func history(_ scope: ProfileScope, cursor: String?, limit: Int, posterWidth: Int?) async throws -> HistoryPage {
        HistoryPage(entries: [], nextCursor: nil)
    }
}
