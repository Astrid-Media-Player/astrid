//
//  WebSessionControllerTitleDetailTests.swift
//  AstridTests
//
//  Regression tests for the bridge's title detail transaction: a series (or
//  film, or person) requested from the hosted frontend must never answer the
//  idle placeholder, which the screen would render as a blank page.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// A stand-in for the title reads, holding its answers until released so the
/// request and the session's own load can overlap.
actor GatedTitleReading: TitlePageClient {
    private var itemData: Data
    private var refusal: Int?
    private var seasonsData: Data
    private let episodeData: Data
    private(set) var itemCalls = 0
    private var gate: CheckedContinuation<Void, Never>?
    private var gateReached: CheckedContinuation<Void, Never>?
    private var isGated = false

    init(item: Data, seasons: Data, episode: Data) {
        itemData = item
        seasonsData = seasons
        episodeData = episode
    }

    func updateItem(_ data: Data, refusal: Int? = nil) {
        itemData = data
        self.refusal = refusal
    }

    func updateSeasons(_ data: Data) { seasonsData = data }

    func hold() { isGated = true }

    func waitForItemRequest() async {
        if gate != nil { return }
        await withCheckedContinuation { gateReached = $0 }
    }

    func release() {
        gate?.resume()
        gate = nil
    }

    func item(
        itemID: String,
        _ scope: ProfileScope,
        posterWidth: Int?,
        backdropWidth: Int?
    ) async throws -> TitleDetail {
        itemCalls += 1
        if let refusal {
            throw SiloAPIError.problem(SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/not_found",
                title: "Not Found", status: refusal, detail: "Catalog item not found.", instance: ""))
        }
        if isGated {
            await withCheckedContinuation { continuation in
                gate = continuation
                gateReached?.resume()
                gateReached = nil
            }
        }
        return try JSONDecoder().decode(TitleDetail.self, from: itemData)
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] {
        try JSONDecoder().decode(SeasonList.self, from: seasonsData).items
    }

    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        try JSONDecoder().decode(EpisodeList.self, from: episodeData).items
    }

    func similar(
        itemID: String,
        _ scope: ProfileScope,
        limit: Int,
        posterWidth: Int?
    ) async throws -> [CatalogCard] {
        []
    }

    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {}

    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}

    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity {
        .unknown
    }
}

@MainActor
struct WebSessionControllerTitleDetailTests {
    /// The official series fixture shape: a series with one season.
    private static let seriesItem = Data(#"""
    {"content_id": "series:1", "type": "series", "title": "The Series", "year": 2020,
     "show_status": "returning_series", "overview": "A show.", "genres": ["Drama"]}
    """#.utf8)

    private static let seasons = Data(#"""
    {"items": [{"content_id": "series:1-S01", "season_number": 1, "episode_count": 1, "title": "Season 1"}]}
    """#.utf8)

    private static let episodes = Data(#"""
    {"items": [{"content_id": "episode:1", "season_number": 1, "episode_number": 1,
       "title": "Pilot", "runtime": 42}]}
    """#.utf8)

    private func makeController() throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        // The title and person handlers read the profile scope from the Home
        // model the session is on.
        let base = URL(string: "http://10.0.0.2:8090")!
        let profile = AccountProfile(
            id: "p-owner", name: "Owner", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
        )
        controller.homeModel = HomeModel(
            client: TitleTestHomeReading(),
            baseURL: base,
            profile: profile,
            accountName: "owner",
            scope: {
                ProfileScope(baseURL: base, accessToken: "token", profileID: profile.id, profileToken: nil)
            },
            posterWidth: { nil }
        )
        return controller
    }

    @Test
    func retainedMovieLosesPlaybackThenAccessAndCanReturn() async throws {
        let retained = #"{"content_id":"movie:heat","type":"movie","title":"Heat","versions":[]}"#
        let active = retained.replacingOccurrences(of: "[]", with: #"[{"file_id":"42"}]"#)
        let reading = GatedTitleReading(item: Data(active.utf8), seasons: Self.seasons, episode: Self.episodes)
        let controller = try makeController()
        let scope = try #require(await controller.homeModel?.scope())
        controller.titleModels["movie:heat"] = TitleDetailModel(
            client: reading, itemID: "movie:heat", scope: { scope },
            artworkWidths: { .init(poster: nil, backdrop: nil) })
        let request: [String: WebJSON] = ["itemID": .string("movie:heat"), "force": .bool(true)]
        let original = try await controller.handleTitleDetail(request)
        #expect(original.detail?.playItemID == "movie:heat")

        await reading.updateItem(Data(retained.utf8))
        let removed = try await controller.handleTitleDetail(request)
        #expect(removed.detail?.title == "Heat")
        #expect(removed.detail?.playItemID == nil)
        #expect(removed.detail?.playLabel == nil)
        #expect(removed.detail?.playUnavailableReason != nil)

        await reading.updateItem(Data(retained.utf8), refusal: 404)
        let hidden = try await controller.handleTitleDetail(request)
        #expect(hidden.detail == nil)
        #expect(hidden.failure != nil)
        #expect(await reading.itemCalls == 3)

        await reading.updateItem(Data(active.utf8))
        let restored = try await controller.handleTitleDetail(request)
        #expect(restored.detail?.playItemID == "movie:heat")
    }

    @Test(arguments: [403, 404])
    func inaccessibleSeriesClearsCachedEpisodes(_ status: Int) async throws {
        let reading = GatedTitleReading(item: Self.seriesItem, seasons: Self.seasons, episode: Self.episodes)
        let controller = try makeController()
        let scope = try #require(await controller.homeModel?.scope())
        controller.titleModels["series:1"] = TitleDetailModel(
            client: reading, itemID: "series:1", scope: { scope },
            artworkWidths: { .init(poster: nil, backdrop: nil) })
        let request: [String: WebJSON] = ["itemID": .string("series:1"), "force": .bool(true)]
        let retained = try await controller.handleTitleDetail(request)
        #expect(retained.episodesBySeason["1"]?.first?.hasReadableFile == false)
        #expect(retained.detail?.playItemID == nil)
        #expect(retained.seasons.first?.playLabel.isEmpty == true)
        await reading.updateItem(Self.seriesItem, refusal: status)
        let hidden = try await controller.handleTitleDetail(request)
        #expect(hidden.detail == nil)
        #expect(hidden.seasons.isEmpty)
        #expect(hidden.episodesBySeason.isEmpty)
    }

    @Test
    func catalogChangesRefreshCachedSeriesAndPosters() async throws {
        let reading = GatedTitleReading(item: Self.seriesItem, seasons: Self.seasons, episode: Self.episodes)
        let controller = try makeController()
        let base = try #require(URL(string: "http://10.0.0.2:8090"))
        controller.titleModels["series:1"] = TitleDetailModel(
            client: reading, itemID: "series:1",
            scope: { ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil) },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        let request: [String: WebJSON] = ["itemID": .string("series:1")]
        let original = try await controller.handleTitleDetail(request)
        #expect(original.detail?.seasonCount == 1)
        controller.seriesCounts["series:1"] = WebSeriesCounts(seasonCount: 1, episodeCount: 1)
        await reading.updateSeasons(Data(#"""
        {"items":[
          {"content_id":"series:1-S01","season_number":1,"episode_count":1,"title":"Season 1"},
          {"content_id":"series:1-S02","season_number":2,"episode_count":1,"title":"Season 2"}
        ]}
        """#.utf8))
        var events: [String] = []
        controller.emit = { event, _ in events.append(event) }
        controller.scheduleSeriesRefresh()
        controller.scheduleSeriesRefresh(after: .zero)
        await controller.seriesRefreshTask?.value
        #expect(events == [WebBridgeEvents.seriesInvalidated])
        #expect(controller.seriesCounts.isEmpty)
        let updated = try await controller.handleTitleDetail(request)
        #expect(updated.detail?.seasonCount == 2)
        #expect(updated.seasons.count == 2)

        await reading.updateSeasons(Self.seasons)
        controller.invalidateSeriesCounts()
        let removed = try await controller.handleTitleDetail(request)
        #expect(removed.detail?.seasonCount == 1)
        #expect(removed.episodesBySeason["2"] == nil)
        #expect(await reading.itemCalls == 1)
    }

    @Test
    func aSeriesRequestNeverAnswersTheIdlePlaceholder() async throws {
        let reading = GatedTitleReading(
            item: Self.seriesItem, seasons: Self.seasons, episode: Self.episodes
        )
        let controller = try makeController()
        let base = URL(string: "http://10.0.0.2:8090")!
        controller.titleModels["series:1"] = TitleDetailModel(
            client: reading,
            itemID: "series:1",
            scope: {
                ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
            },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        await reading.hold()

        let load = Task { try await controller.handleTitleDetail(["itemID": .string("series:1")]) }
        await reading.waitForItemRequest()
        let request = Task { try await controller.handleTitleDetail(["itemID": .string("series:1")]) }
        await reading.release()

        let state = try await request.value
        _ = try await load.value
        #expect(state.loading != .idle)
        #expect(state.detail?.title == "The Series")
        #expect(state.detail?.isSeries == true)
        #expect(state.seasons.count == 1)
        #expect(state.episodesBySeason["1"]?.count == 1)
        #expect(await reading.itemCalls == 1)
        #expect(state.toast == nil)
    }

    @Test
    func aSeasonWatchedActionIsAcceptedAndReportsThroughTheToast() async throws {
        let client = SeasonActionClient()
        let controller = try makeController()
        let base = URL(string: "http://10.0.0.2:8090")!
        controller.titleModels["series:1"] = TitleDetailModel(
            client: client,
            itemID: "series:1",
            scope: {
                ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
            },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        _ = try await controller.handleTitleDetail(["itemID": .string("series:1")])

        let initial = try await controller.handleHomeLayout(nil)
        #expect(initial.rows.isEmpty)
        var events: [String] = []
        controller.emit = { event, _ in events.append(event) }

        let state = try await controller.handleTitleActions([
            "itemID": .string("series:1"),
            "type": .string("seasonWatched"),
            "seasonID": .string("series:1-S01"),
            "value": .bool(true)
        ])
        #expect(client.watchedWrites.last?.0 == true)
        #expect(client.watchedWrites.last?.1 == "series:1-S01")
        #expect(state.seasons.first?.isPlayed == true)
        #expect(state.toast?.kind == "watched")
        #expect(state.toast?.message == "“Show · Season 1” has been marked as watched.")
        #expect(events.contains(WebBridgeEvents.titleChanged))
        let refreshed = try await controller.handleHomeLayout(nil)
        #expect(refreshed.rows.first?.id == "continue_watching")
        #expect(refreshed.rows.first?.items.first?.id == "episode:4e1")
    }

    @Test
    func aWatchlistActionTargetsTheTitlesOwnIdAndReportsThroughTheToast() async throws {
        let client = SeasonActionClient()
        let controller = try makeController()
        let base = URL(string: "http://10.0.0.2:8090")!
        let page = TitleDetailModel(
            client: client,
            itemID: "series:1",
            scope: {
                ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
            },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        controller.titleModels["series:1"] = page
        _ = try await controller.handleTitleDetail(["itemID": .string("series:1")])

        let added = try await controller.handleTitleActions([
            "itemID": .string("series:1"),
            "type": .string("watchlist"),
            "value": .bool(true)
        ])
        #expect(client.watchlistWrites.last?.0 == "series:1")
        #expect(client.watchlistWrites.last?.1 == true)
        #expect(added.detail?.viewerState.inWatchlist == true)
        #expect(added.toast?.kind == "watchlistAdded")

        let revisited = try await controller.handleTitleDetail(["itemID": .string("series:1")])
        #expect(revisited.detail?.viewerState.inWatchlist == true)
        #expect(revisited.toast == nil)

        let removed = try await controller.handleTitleActions([
            "itemID": .string("series:1"),
            "type": .string("watchlist"),
            "value": .bool(false)
        ])
        #expect(client.watchlistWrites.last?.0 == "series:1")
        #expect(client.watchlistWrites.last?.1 == false)
        #expect(removed.detail?.viewerState.inWatchlist == false)
        #expect(removed.toast?.kind == "watchlistRemoved")
    }

    /// Toggling an episode from its own detail page and toggling the same
    /// episode from its series page keep the two cached pages in step: an
    /// episode detail action updates the series page's episode flag, and a
    /// series-page episode action updates a cached episode page's own flag.
    @Test
    func anEpisodeWatchlistWriteKeepsTheEpisodePageAndItsSeriesPageInStep() async throws {
        let controller = try makeController()
        let base = URL(string: "http://10.0.0.2:8090")!
        let scope: @MainActor () async -> ProfileScope? = {
            ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
        }
        let widths: @MainActor () -> TitleDetailModel.ArtworkWidths = {
            TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil)
        }
        let seriesClient = SeasonActionClient()
        let seriesPage = TitleDetailModel(client: seriesClient, itemID: "series:1", scope: scope, artworkWidths: widths)
        controller.titleModels["series:1"] = seriesPage
        _ = try await controller.handleTitleDetail(["itemID": .string("series:1")])

        let episodeClient = SeasonActionClient()
        episodeClient.itemKind = "episode"
        let episodePage = TitleDetailModel(
            client: episodeClient, itemID: "episode:1e1", scope: scope, artworkWidths: widths
        )
        controller.titleModels["episode:1e1"] = episodePage
        _ = try await controller.handleTitleDetail(["itemID": .string("episode:1e1")])

        // The episode's own page adds the episode to the watchlist.
        let episodeState = try await controller.handleTitleActions([
            "itemID": .string("episode:1e1"),
            "type": .string("watchlist"),
            "value": .bool(true)
        ])
        #expect(episodeClient.watchlistWrites.last?.0 == "episode:1e1")
        #expect(episodeState.detail?.viewerState.inWatchlist == true)
        // The series page's listing now reports the same episode flag, and
        // the episode's own page was not touched by the propagation.
        #expect(seriesPage.episodeWatchlist["episode:1e1"] == true)

        // Removing it from the series page's season row flips the episode's
        // own page back.
        let seriesState = try await controller.handleTitleActions([
            "itemID": .string("series:1"),
            "type": .string("episodeWatchlist"),
            "episodeID": .string("episode:1e1"),
            "value": .bool(false)
        ])
        #expect(seriesClient.watchlistWrites.last?.0 == "episode:1e1")
        #expect(seriesState.episodesBySeason["1"]?.first?.inWatchlist == false)
        #expect(episodePage.isInWatchlist == false)
    }
}

/// Home starts empty. A fresh read returns the episode chosen by Silo.
private actor TitleTestHomeReading: HomeReading {
    private var firstRead = true

    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        if firstRead {
            firstRead = false
            return HomeLayout(sections: [], includedSections: [])
        }
        let layout = Data(#"""
        {"sections": [{"id": "continue_watching", "section_type": "continue_watching",
           "title": "Continue Watching", "featured": false, "is_custom": false}],
         "included_sections": [{"id": "continue_watching", "section_type": "continue_watching",
           "title": "Continue Watching", "featured": false, "is_custom": false,
           "items": [{"content_id": "episode:4e1", "type": "episode", "title": "Premiere",
                      "series_id": "series:1", "season_number": 4, "episode_number": 1}]}]}
        """#.utf8)
        return try JSONDecoder().decode(HomeLayout.self, from: layout)
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        HomeSection(
            id: sectionID, sectionType: "section", title: "Section",
            isFeatured: false, isCustom: false, items: [], collections: [], hasMore: false
        )
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

/// A title client that records the watched write and answers a series with
/// two seasons and one episode, for the season-watched bridge action.
private final class SeasonActionClient: TitlePageClient, EpisodePersonalListActing, @unchecked Sendable {
    private(set) var watchedWrites: [(Bool, String)] = []
    private(set) var watchlistWrites: [(String, Bool)] = []
    /// The kind the item read answers as: a series for the series tests, an
    /// episode for an episode detail page.
    var itemKind = "series"

    func item(itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?) async throws -> TitleDetail {
        let parent = itemKind == "episode"
            ? #", "series_id": "series:1", "series_title": "Show", "season_number": 1, "episode_number": 1"#
            : ""
        let json = """
        {"content_id": "\(itemID)", "type": "\(itemKind)", "title": "Show", "year": 2026,
         "genres": [], "status": "matched", "cast": [], "crew": [], "versions": [],
         "ratings": {}, "subtitles": [], "user_state": {"played": false, "is_favorite": false, "in_watchlist": false}\(parent)}
        """
        return try JSONDecoder().decode(TitleDetail.self, from: Data(json.utf8))
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] {
        let json = """
        {"items": [{"content_id": "\(seriesID)-S01", "season_number": 1, "title": "Season 1",
                    "episode_count": 1, "user_data": {"played": false}}]}
        """
        return try JSONDecoder().decode(SeasonList.self, from: Data(json.utf8)).items
    }

    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        let json = """
        {"items": [{"content_id": "episode:1e1", "season_number": 1, "episode_number": 1,
                    "title": "Pilot", "runtime": 50, "air_date": "2026-01-01",
                    "user_data": {"played": false}}]}
        """
        return try JSONDecoder().decode(EpisodeList.self, from: Data(json.utf8)).items
    }

    func similar(itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?) async throws -> [CatalogCard] { [] }
    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {
        watchedWrites.append((watched, itemID))
    }
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {
        watchlistWrites.append((itemID, inWatchlist))
        watchlistState[itemID] = inWatchlist
    }
    func personalListMembership(favorites: Bool, itemID: String, _ scope: ProfileScope) async throws -> Bool {
        favorites ? false : watchlistState[itemID] ?? false
    }
    /// The profile's current watchlist flags for this stub, so membership
    /// reads after a write agree with the write.
    private var watchlistState: [String: Bool] = [:]
    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity { .unknown }
}
