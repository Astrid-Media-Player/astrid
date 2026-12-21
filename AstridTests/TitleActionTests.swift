//
//  TitleActionTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// Marking watched, favouriting, and what the season check marks mean.
@MainActor
struct TitleActionTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func model(_ client: ActionStub, itemID: String = "movie:heat-1995") -> TitleDetailModel {
        TitleDetailModel(
            client: client,
            itemID: itemID,
            scope: { self.scope() },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
    }

    private func card(_ id: String) -> CatalogCard {
        CatalogCard(
            id: id, kind: "movie", title: id, seriesTitle: nil, seriesID: nil, year: nil,
            overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
            episodeNumber: nil, seasonNumber: nil, userState: nil
        )
    }

    /// The button's state comes from the server's own flags, not from a local
    /// guess, so a title watched elsewhere is already watched here.
    @Test
    func thePageStartsFromTheServersFlags() async {
        let client = ActionStub(state: ViewerFlags(played: true, isFavorite: true))
        let page = model(client)

        await page.load()

        #expect(page.isWatched)
        #expect(page.isFavorite)
    }

    @Test
    func markingWatchedWritesOnceAndSaysSo() async {
        let client = ActionStub()
        let page = model(client)
        await page.load()

        await page.setWatched(true)

        #expect(await client.writes == ["watched:true"])
        #expect(page.isWatched)
        #expect(page.toast == .watched)
    }

    @Test
    func unmarkingWatchedIsItsOwnWrite() async {
        let client = ActionStub(state: ViewerFlags(played: true))
        let page = model(client)
        await page.load()

        await page.setWatched(false)

        #expect(await client.writes == ["watched:false"])
        #expect(!page.isWatched)
        #expect(page.toast == .unwatched)
    }

    @Test
    func favouritingWritesOneAndSaysSo() async {
        let client = ActionStub()
        let page = model(client)
        await page.load()

        await page.setFavorite(true)

        #expect(await client.writes == ["favorite:true"])
        #expect(page.isFavorite)
        #expect(page.toast == .favoriteAdded)
    }

    /// A write the server refuses changes nothing and says what happened: the
    /// button must not claim a state the server did not accept.
    @Test
    func aRefusedWriteLeavesTheStateAloneAndSaysSo() async {
        let client = ActionStub(failure: .problem(Self.problem(403)))
        let page = model(client)
        await page.load()

        await page.setWatched(true)

        #expect(!page.isWatched, "the server refused, so it is not watched")
        guard case .failed = page.toast else {
            Issue.record("Expected a failure toast, got \(String(describing: page.toast))")
            return
        }
    }

    // MARK: - Watchlist

    /// The detail page opens on the server's own watchlist flag, so a title
    /// already on the list shows "Remove from Watchlist", not "Add".
    @Test
    func theWatchlistFlagComesFromTheServersState() async {
        let onList = model(ActionStub(state: ViewerFlags(inWatchlist: true)))
        await onList.load()
        #expect(onList.isInWatchlist)

        let offList = model(ActionStub(state: ViewerFlags(inWatchlist: false)))
        await offList.load()
        #expect(!offList.isInWatchlist)
    }

    @Test
    func addingAndRemovingAWatchlistEntryWritesTheTitlesOwnIdAndSaysSo() async {
        let client = ActionStub()
        let page = model(client, itemID: "movie:heat-1995")
        await page.load()

        await page.setWatchlist(true)
        #expect(await client.watchlistWrites.map(\.0) == ["movie:heat-1995"])
        #expect(await client.watchlistWrites.map(\.1) == [true])
        #expect(page.isInWatchlist)
        #expect(page.toast == .watchlistAdded)

        await page.setWatchlist(false)
        #expect(await client.watchlistWrites.map(\.0) == ["movie:heat-1995", "movie:heat-1995"])
        #expect(await client.watchlistWrites.map(\.1) == [true, false])
        #expect(!page.isInWatchlist)
        #expect(page.toast == .watchlistRemoved)
    }

    /// A series page's watchlist action targets the show itself, never a
    /// season or an episode.
    @Test
    func aSeriesWatchlistActionTargetsTheSeries() async {
        let client = ActionStub(isSeries: true)
        let page = model(client, itemID: "series:severance")
        await page.load()

        await page.setWatchlist(true)

        #expect(await client.watchlistWrites.map(\.0) == ["series:severance"])
        #expect(page.isInWatchlist)
    }

    /// An episode page's watchlist action targets the episode, not the show
    /// or its season.
    @Test
    func anEpisodeWatchlistActionTargetsTheEpisode() async {
        let client = ActionStub(isEpisode: true)
        let page = model(client, itemID: "episode:series-s01e01")
        await page.load()

        await page.setWatchlist(true)

        #expect(await client.watchlistWrites.map(\.0) == ["episode:series-s01e01"])
        #expect(page.isInWatchlist)
        #expect(page.toast == .watchlistAdded)
    }

    /// A watchlist write the server refuses leaves the button's state alone
    /// and reports the failure; there is no optimistic flip to roll back.
    @Test
    func aRefusedWatchlistWriteLeavesTheStateAlone() async {
        let client = ActionStub(failure: .problem(Self.problem(403)))
        let page = model(client, itemID: "movie:heat-1995")
        await page.load()

        await page.setWatchlist(true)

        #expect(!page.isInWatchlist, "the server refused, so it is not on the list")
        guard case .failed = page.toast else {
            Issue.record("Expected a failure toast, got \(String(describing: page.toast))")
            return
        }
    }

    /// An episode's watchlist state read for the season listing and the
    /// episode's own page stay in step: a confirmed change updates both.
    @Test
    func aConfirmedWatchlistWriteUpdatesTheEpisodeRowAndThePage() async {
        let client = ActionStub(isSeries: true, episodesBySeason: [1: [(1, false)]])
        let page = model(client, itemID: "series:show")
        await page.load()

        await page.setEpisodeWatchlist("series:show-S01E01", inWatchlist: true)
        #expect(page.episodeWatchlist["series:show-S01E01"] == true)
        #expect(page.listsEpisode("series:show-S01E01"))

        await page.setEpisodeWatchlist("series:show-S01E01", inWatchlist: false)
        #expect(page.episodeWatchlist["series:show-S01E01"] == false)
    }

    /// For a series, watched is every episode played — an empty series is not
    /// a watched one.
    @Test
    func aSeriesIsWatchedOnlyWhenEveryEpisodeIs() async {
        let series = ActionStub(
            isSeries: true,
            episodesBySeason: [
                1: [(1, true), (2, true)],
                2: [(1, true), (2, false)]
            ]
        )
        let page = model(series, itemID: "series:severance")

        await page.load()

        #expect(page.episodes.count == 4)
        #expect(!page.isWatched, "one episode is unplayed")

        await page.setWatched(true)

        #expect(page.isWatched)
        let allPlayed = page.episodes.allSatisfy(\.isPlayed)
        #expect(allPlayed, "marking the series marks its episodes")
    }

    @Test
    func aSeriesWithNothingToWatchIsNotWatched() async {
        let client = ActionStub(isSeries: true, episodesBySeason: [:])
        let page = model(client, itemID: "series:severance")

        await page.load()

        #expect(page.episodes.isEmpty)
        #expect(!page.isWatched)
    }

    /// The season's own check mark is the server's rollup, read from the season
    /// object, not inferred from the episode list.
    @Test
    func aSeasonSaysWhenItIsWatched() async {
        let client = ActionStub(isSeries: true, watchedSeasons: [1], episodesBySeason: [1: [(1, true)]])
        let page = model(client, itemID: "series:severance")

        await page.load()

        #expect(page.seasons.first?.isPlayed == true)
    }

    /// "More like this" is its own read; a failure there leaves the page
    /// standing without the row, since the title is still worth showing.
    @Test
    func similarTitlesLoadButTheirFailureDoesNotTakeThePage() async {
        let loaded = ActionStub(similar: [card("movie:heat-1995")])
        let page = model(loaded)
        await page.load()
        #expect(page.similar.map(\.id) == ["movie:heat-1995"])

        let failed = ActionStub(similarFailure: true)
        let broken = model(failed)
        await broken.load()
        #expect(broken.similar.isEmpty)
        #expect(broken.detail != nil, "the page itself survived")
    }

    private static func problem(_ status: Int) -> SiloProblem {
        SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/permission_denied",
            title: "Permission denied", status: status, detail: "", instance: ""
        )
    }
}

/// A title page's client, with the writes recorded.
actor ActionStub: TitlePageClient, EpisodePersonalListActing {
    private let state: ViewerFlags
    private let failure: SiloAPIError?
    private let similarCards: [CatalogCard]?
    private let isSeries: Bool
    private let isEpisode: Bool
    private let watchedSeasons: Set<Int>
    private let episodesBySeason: [Int: [(Int, Bool)]]
    private(set) var writes: [String] = []
    /// Every `setWatchlist` call: the item id and the flag asked for.
    private(set) var watchlistWrites: [(String, Bool)] = []

    init(
        state: ViewerFlags = ViewerFlags(),
        failure: SiloAPIError? = nil,
        similar: [CatalogCard]? = nil,
        similarFailure: Bool = false,
        isSeries: Bool = false,
        isEpisode: Bool = false,
        watchedSeasons: Set<Int> = [],
        episodesBySeason: [Int: [(Int, Bool)]] = [:]
    ) {
        self.state = state
        self.failure = failure
        similarCards = similarFailure ? nil : similar
        self.similarFailure = similarFailure
        self.isSeries = isSeries
        self.isEpisode = isEpisode
        self.watchedSeasons = watchedSeasons
        self.episodesBySeason = episodesBySeason
    }

    private let similarFailure: Bool

    func item(itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?) async throws -> TitleDetail {
        let kind = isSeries ? "series" : isEpisode ? "episode" : "movie"
        let parent = isEpisode ? #", "series_id": "series:show", "series_title": "Show", "season_number": 1, "episode_number": 1"# : ""
        let json = """
        {
          "content_id": "\(itemID)",
          "type": "\(kind)",
          "title": "Heat", "year": 1995, "genres": [], "status": "matched",
          "cast": [], "crew": [], "versions": [], "ratings": {}, "subtitles": [],
          "user_state": {"played": \(state.played), "is_favorite": \(state.isFavorite),
                         "in_watchlist": \(state.inWatchlist)}\(parent)
        }
        """
        return try JSONDecoder().decode(TitleDetail.self, from: Data(json.utf8))
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] {
        let items = episodesBySeason.keys.sorted().map { season in
            let played = watchedSeasons.contains(season)
            return """
            {"content_id": "\(seriesID)-S0\(season)", "season_number": \(season), "title": "Season \(season)",
             "episode_count": 0, "user_data": {"played": \(played)}}
            """
        }
        let json = "{\"items\": [\(items.joined(separator: ","))]}"
        return try JSONDecoder().decode(SeasonList.self, from: Data(json.utf8)).items
    }

    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        let items = (episodesBySeason[season] ?? []).map { number, played in
            """
            {"content_id": "\(seriesID)-S0\(season)E0\(number)", "season_number": \(season),
             "episode_number": \(number), "title": "Episode \(number)", "runtime": 50,
             "air_date": "2022-02-18", "user_data": {"played": \(played)}}
            """
        }
        let json = "{\"items\": [\(items.joined(separator: ","))]}"
        return try JSONDecoder().decode(EpisodeList.self, from: Data(json.utf8)).items
    }

    func similar(itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?) async throws -> [CatalogCard] {
        if similarFailure { throw SiloAPIError.network(URLError(.timedOut)) }
        return similarCards ?? []
    }

    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {
        writes.append("watched:\(watched)")
        if let failure { throw failure }
    }

    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {
        writes.append("favorite:\(favorite)")
        if let failure { throw failure }
    }

    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {
        watchlistWrites.append((itemID, inWatchlist))
        writes.append("watchlist:\(inWatchlist)@\(itemID)")
        if let failure { throw failure }
    }

    /// The profile's flags for the episode listing reads: nothing is on
    /// either list unless a test says so.
    func personalListMembership(favorites: Bool, itemID: String, _ scope: ProfileScope) async throws -> Bool {
        false
    }

    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity {
        .unknown
    }
}
