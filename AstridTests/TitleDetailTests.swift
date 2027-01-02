//
//  TitleDetailTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// The film and series page, decoded from the contract's `get_catalog_item_ok`
/// and `list_series_seasons_ok` fixtures.
struct TitleDetailTests {
    @Test
    func theOfficialMovieFixtureDecodes() throws {
        let detail = try JSONDecoder().decode(TitleDetail.self, from: TitleFixture.movie)

        #expect(detail.id == "movie:heat-1995")
        #expect(detail.kind == "movie")
        #expect(detail.title == "Heat")
        #expect(detail.year == 1995)
        #expect(detail.tagline == "A Los Angeles crime saga")
        #expect(detail.genres == ["Crime"])
        #expect(!detail.isSeries)
    }

    /// Cast comes back in billed order, whatever order the server lists it in.
    @Test
    func castIsOrderedByTheServersBilling() throws {
        let detail = try JSONDecoder().decode(TitleDetail.self, from: TitleFixture.movie)
        #expect(detail.cast.map(\.name) == ["Al Pacino", "Robert De Niro"])
        #expect(detail.cast.map(\.character) == ["Vincent Hanna", "Neil McCauley"])
    }

    @Test
    func theOfficialSeasonsFixtureDecodes() throws {
        let list = try JSONDecoder().decode(SeasonList.self, from: TitleFixture.seasons)
        let season = try #require(list.items.first)
        #expect(season.seasonNumber == 1)
        #expect(season.label == "Season 1")
        #expect(season.episodeCount == 9)
    }

    @Test
    func aSeasonWithNoTitleIsLabelledByItsNumber() throws {
        let list = try JSONDecoder().decode(
            SeasonList.self,
            from: Data(#"{"items":[{"content_id":"s","season_number":3,"title":"","episode_count":0}]}"#.utf8)
        )
        #expect(list.items.first?.label == "Season 3")
    }

    @Test
    func theTitlePathsAreTheDocumentedOnes() throws {
        let base = try #require(URL(string: "http://10.10.0.2:8090"))
        #expect(
            TitleRequestURL.item(itemID: "movie:heat-1995", baseURL: base).absoluteString
                == "http://10.10.0.2:8090/api/v2/catalog/items/movie:heat-1995"
        )
        #expect(
            TitleRequestURL.seasons(seriesID: "series:x", baseURL: base).absoluteString
                == "http://10.10.0.2:8090/api/v2/catalog/series/series:x/seasons"
        )
    }

    /// A catalog id cannot escape its segment.
    @Test
    func anIdentifierCannotEscapeItsSegment() throws {
        let base = try #require(URL(string: "http://h"))
        let url = TitleRequestURL.item(itemID: "a/b", baseURL: base)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.percentEncodedPath == "/api/v2/catalog/items/a%2Fb")
    }
}

/// What the page asks for and what it tolerates.
@MainActor
struct TitleDetailModelTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func model(_ client: any TitlePageClient, itemID: String = "movie:heat-1995") -> TitleDetailModel {
        TitleDetailModel(
            client: client,
            itemID: itemID,
            scope: { self.scope() },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: 300, backdrop: 3600) }
        )
    }

    @Test
    func aMovieLoadsWithoutAskingForSeasons() async {
        let client = TitleStub(movie: TitleFixture.movie)
        let detail = model(client)

        await detail.load()

        #expect(detail.loading == .loaded)
        #expect(detail.detail?.title == "Heat")
        #expect(detail.seasons.isEmpty)
        #expect(await client.seasonCalls == 0, "a film has no seasons to read")
        #expect(await client.lastPosterWidth == 300)
        #expect(await client.lastBackdropWidth == 3600)
    }

    @Test
    func aSeriesLoadsItsSeasons() async {
        let client = TitleStub(series: TitleFixture.series, seasons: TitleFixture.seasons)
        let detail = model(client, itemID: "series:severance")

        await detail.load()

        #expect(detail.detail?.isSeries == true)
        #expect(detail.seasons.map(\.seasonNumber) == [1])
        #expect(await client.seasonCalls == 1)
    }

    /// A season list that fails leaves the title on screen: only the listing is
    /// missing.
    @Test
    func aFailedSeasonListLeavesTheSeriesPageStanding() async {
        let client = TitleStub(series: TitleFixture.series, seasons: TitleFixture.seasons)
        await client.failSeasons()
        let detail = model(client, itemID: "series:severance")

        await detail.load()

        #expect(detail.loading == .loaded)
        #expect(detail.detail?.isSeries == true)
        #expect(detail.detail?.seasonCount == nil)
        #expect(detail.seasons.isEmpty)
    }

    /// The title read carries the cast, so once the title is loaded the cast
    /// is settled: a title with no cast shows no skeleton, and one with cast
    /// shows the row.
    @Test
    func aLoadedTitleHasNoPendingCast() async {
        let movie = TitleStub(movie: TitleFixture.movie)
        let withCast = model(movie)
        await withCast.load()
        #expect(withCast.isCastPending == false)
        #expect(withCast.detail?.cast.isEmpty == false)

        let series = TitleStub(series: TitleFixture.series, seasons: TitleFixture.seasons)
        let withoutCast = model(series, itemID: "series:severance")
        await withoutCast.load()
        #expect(withoutCast.isCastPending == false)
        #expect(withoutCast.detail?.cast.isEmpty == true)
    }

    /// Before the title lands the cast is not pending: the page shows its own
    /// skeleton rather than a cast row with nothing above it.
    @Test
    func anUnloadedTitleHasNoPendingCast() {
        let detail = model(TitleStub(movie: TitleFixture.movie))
        #expect(detail.isCastPending == false)
    }

    /// Silo leaves an episode's own content rating empty and keeps the age
    /// rating on the series, so the episode page reads it from its parent.
    @Test
    func anEpisodePageInheritsItsContentRatingFromTheParentSeries() async {
        let client = EpisodeParentStub(episodeRating: "")
        let detail = model(client, itemID: "episode:spooks-s05e10")

        await detail.load()

        #expect(detail.loading == .loaded)
        #expect(detail.detail?.title == "Aftermath")
        #expect(detail.detail?.contentRating == "TV-MA")
        #expect(await client.requestedItemIDs == ["episode:spooks-s05e10", "series:spooks"])
    }

    @Test
    func anEpisodeWithItsOwnContentRatingDoesNotReadItsParentSeries() async {
        let client = EpisodeParentStub(episodeRating: "TV-14")
        let detail = model(client, itemID: "episode:spooks-s05e10")

        await detail.load()

        #expect(detail.detail?.contentRating == "TV-14")
        #expect(await client.requestedItemIDs == ["episode:spooks-s05e10"])
    }

    @Test
    func anEpisodePageLoadsItsSeasonsEpisodesForNavigation() async {
        let client = EpisodeSeasonStub()
        let detail = model(client, itemID: "episode:spooks-s05e10")

        await detail.load()

        #expect(detail.loading == .loaded)
        #expect(
            await client.episodeRequests
                == [EpisodeSeasonStub.EpisodeRequest(seriesID: "series:spooks", season: 5)]
        )
        #expect(
            detail.episodesBySeason[5]?.map(\.id) == [
                "episode:spooks-s05e09",
                "episode:spooks-s05e10",
                "episode:spooks-s05e11"
            ]
        )
        #expect(detail.episodesBySeason[5]?.allSatisfy { $0.seriesTitle == "Spooks" } == true)
        #expect(detail.episodesBySeason[4] == nil)
        #expect(detail.detail?.episodeLabel == "Series 5 Episode 10")
    }

    @Test
    func anEpisodePlaybackRefreshReReadsItsSeasonsEpisodes() async {
        let client = EpisodeSeasonStub()
        let detail = model(client, itemID: "episode:spooks-s05e10")

        await detail.load()
        await detail.refreshPlaybackState()

        #expect(await client.episodeRequests.count == 2)
        #expect(detail.episodesBySeason[5]?.count == 3)
    }

    @Test
    func aFailedEpisodeSeasonListLeavesTheEpisodePageStanding() async {
        let client = EpisodeSeasonStub(failsEpisodes: true)
        let detail = model(client, itemID: "episode:spooks-s05e10")

        await detail.load()

        #expect(detail.loading == .loaded)
        #expect(detail.detail?.title == "Aftermath")
        #expect(detail.episodesBySeason.isEmpty)
    }

    @Test
    func aTitleThatCannotBeLoadedIsReported() async {
        let client = TitleStub(movie: nil)
        let detail = model(client)

        await detail.load()

        guard case .failed(let failure) = detail.loading else {
            Issue.record("Expected a failure, got \(detail.loading)")
            return
        }
        #expect(failure.kind == .unreachable)
    }
}

/// The contract's fixtures.
enum TitleFixture {
    /// `get_catalog_item_ok.json`.
    static let movie = Data(#"""
    {
      "content_id": "movie:heat-1995",
      "type": "movie",
      "title": "Heat",
      "year": 1995,
      "runtime": 170,
      "content_rating": "R",
      "tagline": "A Los Angeles crime saga",
      "genres": ["Crime"],
      "status": "matched",
      "cast": [
        {"name": "Robert De Niro", "character": "Neil McCauley", "order": 1, "person_id": "8"},
        {"name": "Al Pacino", "character": "Vincent Hanna", "order": 0, "person_id": "7"}
      ],
      "crew": [],
      "versions": [],
      "ratings": {},
      "subtitles": []
    }
    """#.utf8)

    /// A series, from the members the contract names for one.
    static let series = Data(#"""
    {
      "content_id": "series:severance",
      "type": "series",
      "title": "Severance",
      "year": 2022,
      "content_rating": "TV-14",
      "season_count": 2,
      "episode_count": 19,
      "show_status": "ended",
      "genres": ["Drama"],
      "status": "matched",
      "cast": [],
      "crew": [],
      "versions": [],
      "ratings": {},
      "subtitles": []
    }
    """#.utf8)

    /// `list_series_seasons_ok.json`.
    static let seasons = Data(#"""
    {
      "items": [
        {
          "content_id": "series:severance-S01",
          "play_content_id": "episode:severance-s01e02",
          "season_number": 1,
          "title": "Season 1",
          "air_date": "2022-02-18",
          "episode_count": 9,
          "poster_url": "https://images.example/season.webp"
        }
      ]
    }
    """#.utf8)
}

/// A stand-in for the title reads.
actor TitleStub: TitlePageClient {
    private let movie: Data?
    private let series: Data?
    private let seasonsData: Data?
    private let episodesData: Data?
    private var seasonsShouldFail = false
    private var episodesShouldFail = false
    private(set) var episodeRequests: [Int] = []
    private(set) var seasonCalls = 0
    private(set) var lastPosterWidth: Int?
    private(set) var lastBackdropWidth: Int?

    init(movie: Data? = nil, series: Data? = nil, seasons: Data? = nil, episodes: Data? = nil) {
        self.movie = movie
        self.series = series
        seasonsData = seasons
        episodesData = episodes
    }

    func failSeasons() { seasonsShouldFail = true }
    func failEpisodes() { episodesShouldFail = true }

    func item(
        itemID: String,
        _ scope: ProfileScope,
        posterWidth: Int?,
        backdropWidth: Int?
    ) async throws -> TitleDetail {
        lastPosterWidth = posterWidth
        lastBackdropWidth = backdropWidth
        let data = itemID.hasPrefix("series") ? series : movie
        guard let data else { throw SiloAPIError.network(URLError(.cannotConnectToHost)) }
        return try JSONDecoder().decode(TitleDetail.self, from: data)
    }

    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        episodeRequests.append(season)
        if episodesShouldFail { throw SiloAPIError.network(URLError(.timedOut)) }
        guard let episodesData else { return [] }
        return try JSONDecoder().decode(EpisodeList.self, from: episodesData).items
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

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] {
        seasonCalls += 1
        if seasonsShouldFail { throw SiloAPIError.network(URLError(.timedOut)) }
        guard let seasonsData else { return [] }
        return try JSONDecoder().decode(SeasonList.self, from: seasonsData).items
    }

    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity {
        .unknown
    }
}

/// An episode page whose parent series carries the age rating Silo omits from
/// the episode detail.
actor EpisodeParentStub: TitlePageClient {
    private let episodeRating: String
    private(set) var requestedItemIDs: [String] = []

    init(episodeRating: String) {
        self.episodeRating = episodeRating
    }

    func item(
        itemID: String,
        _ scope: ProfileScope,
        posterWidth: Int?,
        backdropWidth: Int?
    ) async throws -> TitleDetail {
        requestedItemIDs.append(itemID)
        let json = itemID == "series:spooks"
            ? """
              {"content_id": "series:spooks", "type": "series", "title": "Spooks",
               "content_rating": "TV-MA", "genres": ["Drama"], "status": "matched",
               "cast": [], "crew": [], "versions": [], "ratings": {}, "subtitles": []}
              """
            : """
              {"content_id": "episode:spooks-s05e10", "type": "episode", "title": "Aftermath",
               "runtime": 60, "air_date": "2010-10-18", "content_rating": "\(episodeRating)",
               "genres": [], "series_id": "series:spooks", "series_title": "Spooks",
               "season_number": 5, "episode_number": 10, "status": "matched",
               "cast": [], "crew": [], "versions": [], "ratings": {}, "subtitles": []}
              """
        return try JSONDecoder().decode(TitleDetail.self, from: Data(json.utf8))
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] { [] }

    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] { [] }

    func similar(
        itemID: String,
        _ scope: ProfileScope,
        limit: Int,
        posterWidth: Int?
    ) async throws -> [CatalogCard] { [] }

    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}

    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity { .unknown }
}

/// An episode page with sibling episodes in its season for the navigator.
actor EpisodeSeasonStub: TitlePageClient {
    struct EpisodeRequest: Equatable, Sendable {
        let seriesID: String
        let season: Int
    }

    private let failsEpisodes: Bool
    private(set) var episodeRequests: [EpisodeRequest] = []

    init(failsEpisodes: Bool = false) {
        self.failsEpisodes = failsEpisodes
    }

    func item(
        itemID: String,
        _ scope: ProfileScope,
        posterWidth: Int?,
        backdropWidth: Int?
    ) async throws -> TitleDetail {
        let json = """
        {"content_id": "episode:spooks-s05e10", "type": "episode", "title": "Aftermath",
         "runtime": 60, "air_date": "2010-10-18", "content_rating": "TV-MA",
         "genres": [], "series_id": "series:spooks", "series_title": "Spooks",
         "season_number": 5, "episode_number": 10, "status": "matched",
         "cast": [], "crew": [], "versions": [], "ratings": {}, "subtitles": []}
        """
        return try JSONDecoder().decode(TitleDetail.self, from: Data(json.utf8))
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] { [] }

    func season(seriesID: String, number: Int, _ scope: ProfileScope) async throws -> SeasonSummary? {
        guard seriesID == "series:spooks", number == 5 else { return nil }
        return SeasonSummary(
            id: "season:spooks-5", seasonNumber: number, title: "Series 5", episodeCount: 3,
            airDate: "", overview: "", posterURL: nil)
    }

    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        episodeRequests.append(EpisodeRequest(seriesID: seriesID, season: season))
        if failsEpisodes { throw SiloAPIError.network(URLError(.timedOut)) }
        let json = """
        {"items": [
          {"content_id": "episode:spooks-s05e09", "season_number": 5, "episode_number": 9,
           "title": "Previous", "runtime": 60},
          {"content_id": "episode:spooks-s05e10", "season_number": 5, "episode_number": 10,
           "title": "Aftermath", "runtime": 60},
          {"content_id": "episode:spooks-s05e11", "season_number": 5, "episode_number": 11,
           "title": "Next", "runtime": 60}
        ]}
        """
        return try JSONDecoder().decode(EpisodeList.self, from: Data(json.utf8)).items
    }

    func similar(
        itemID: String,
        _ scope: ProfileScope,
        limit: Int,
        posterWidth: Int?
    ) async throws -> [CatalogCard] { [] }

    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}

    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity { .unknown }
}
