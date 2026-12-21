//
//  SeriesCardPlaybackTests.swift
//  AstridTests
//
//  What a TV show card's Play disc does: the same `PlaybackResolver` rule the
//  series' title page uses, computed from the series' own facts, so a series
//  card resumes, continues or restarts exactly as its page does — and never
//  sends the series id itself to the playback entry point.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct SeriesCardPlaybackTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func resolution(_ stub: SeriesCardStub, seriesID: String = "series:show") async -> PlaybackResolution? {
        await SeriesCardPlayback.load(seriesID: seriesID, client: stub, scope: scope())
    }

    // MARK: - Watched state

    @Test
    func aBrandNewSeriesCardPlaysFromEpisodeOne() async {
        let stub = SeriesCardStub(seasons: [
            SeriesCardStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1),
                .init(id: "e2", season: 1, number: 2)
            ])
        ])
        let plan = await resolution(stub)?.plan
        #expect(plan?.targetEpisodeID == "e1")
        #expect(plan?.start == .fromBeginning)
        #expect(plan?.label.title == "Play from episode 1")
        #expect(plan?.queue == ["e1", "e2"])
    }

    @Test
    func aSeriesMarkedWatchedStartsFromEpisodeOneIgnoringResumePoints() async {
        let stub = SeriesCardStub(seriesWatched: true, seasons: [
            SeriesCardStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1, played: true, position: 2650, duration: 2700),
                .init(id: "e2", season: 1, number: 2, played: true)
            ])
        ])
        let plan = await resolution(stub)?.plan
        #expect(plan?.targetEpisodeID == "e1")
        #expect(plan?.start == .fromBeginning)
        #expect(plan?.start.startPositionSeconds == 0)
        #expect(plan?.label.title == "Play from episode 1")
    }

    /// Every episode played is a completed series even without the series-level
    /// flag: Play starts a new viewing session from episode 1.
    @Test
    func aFullyPlayedSeriesCardStartsANewSessionAtEpisodeOne() async {
        let stub = SeriesCardStub(seasons: [
            SeriesCardStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1, played: true, position: 2900, duration: 2700),
                .init(id: "e2", season: 1, number: 2, played: true)
            ])
        ])
        let plan = await resolution(stub)?.plan
        #expect(plan?.targetEpisodeID == "e1")
        #expect(plan?.start == .fromBeginning)
    }

    // MARK: - Resume progress

    @Test
    func anIncompleteEpisodeIsResumedAtItsSavedPosition() async {
        let stub = SeriesCardStub(seasons: [
            SeriesCardStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1, played: true),
                .init(id: "e2", season: 1, number: 2, position: 600, duration: 2700),
                .init(id: "e3", season: 1, number: 3)
            ])
        ])
        let plan = await resolution(stub)?.plan
        #expect(plan?.targetEpisodeID == "e2")
        #expect(plan?.start == .resume(atPosition: 600))
        #expect(plan?.resumesSession == true)
        #expect(plan?.label == .resume)
    }

    /// Several incomplete episodes resume the most recently watched one, using
    /// the profile's progress recency exactly as the title page does.
    @Test
    func severalIncompleteEpisodesResumeTheMostRecentlyWatched() async {
        let stub = SeriesCardStub(
            seasons: [
                SeriesCardStub.season(1, episodes: [
                    .init(id: "e1", season: 1, number: 1, position: 600, duration: 2700),
                    .init(id: "e2", season: 1, number: 2, position: 600, duration: 2700)
                ])
            ],
            activity: PlaybackActivity(updatedAt: [
                "e1": Date(timeIntervalSince1970: 1_000),
                "e2": Date(timeIntervalSince1970: 2_000)
            ]))
        let plan = await resolution(stub)?.plan
        #expect(plan?.targetEpisodeID == "e2")
    }

    // MARK: - Episode ordering

    /// After completed episodes the card continues with the next unwatched one
    /// in canonical order, crossing into the next season.
    @Test
    func afterCompletedEpisodesPlayContinuesWithTheNextUnwatchedInOrder() async {
        let stub = SeriesCardStub(seasons: [
            SeriesCardStub.season(1, episodes: [
                .init(id: "s1e1", season: 1, number: 1, played: true),
                .init(id: "s1e2", season: 1, number: 2, played: true)
            ]),
            SeriesCardStub.season(2, episodes: [
                .init(id: "s2e1", season: 2, number: 1),
                .init(id: "s2e2", season: 2, number: 2)
            ])
        ])
        let plan = await resolution(stub)?.plan
        #expect(plan?.targetEpisodeID == "s2e1")
        #expect(plan?.label.title == "Continue S2 E1")
        #expect(plan?.queue == ["s2e1", "s2e2"])
    }

    /// Specials (season 0) lead canonical order for display, but a fresh series
    /// starts at episode 1 of its first numbered season; an unwatched special
    /// never interrupts the regular watch.
    @Test
    func aFreshSeriesCardStartsAtEpisodeOneNotASpecial() async {
        let stub = SeriesCardStub(seasons: [
            SeriesCardStub.season(0, episodes: [.init(id: "s0e1", season: 0, number: 1)], specials: true),
            SeriesCardStub.season(1, episodes: [
                .init(id: "s1e1", season: 1, number: 1),
                .init(id: "s1e2", season: 1, number: 2)
            ])
        ])
        let plan = await resolution(stub)?.plan
        #expect(plan?.targetEpisodeID == "s1e1")
        #expect(plan?.queue == ["s1e1", "s1e2"])
    }

    /// Episodes are ordered canonically whatever order the server answers the
    /// seasons in: numbered seasons ascending by episode number.
    @Test
    func seasonsOutOfOrderStillResolveInCanonicalOrder() async {
        let stub = SeriesCardStub(seasons: [
            SeriesCardStub.season(2, episodes: [
                .init(id: "s2e1", season: 2, number: 1),
                .init(id: "s2e2", season: 2, number: 2)
            ]),
            SeriesCardStub.season(1, episodes: [
                .init(id: "s1e1", season: 1, number: 1),
                .init(id: "s1e2", season: 1, number: 2)
            ])
        ])
        let plan = await resolution(stub)?.plan
        #expect(plan?.targetEpisodeID == "s1e1")
    }

    // MARK: - Never the series id

    /// The series id is only used to read the series' facts; the plan names a
    /// real episode so `getWatchState` is never handed the series itself.
    @Test
    func theResolvedTargetIsAlwaysAnEpisodeNeverTheSeries() async {
        let stub = SeriesCardStub(seasons: [
            SeriesCardStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1),
                .init(id: "e2", season: 1, number: 2)
            ])
        ])
        let plan = await resolution(stub, seriesID: "series:show")?.plan
        #expect(plan?.targetEpisodeID == "e1")
        #expect(plan?.targetEpisodeID != "series:show")
    }

    @Test
    func aSeriesWithNoEpisodesHasNothingToPlay() async {
        let stub = SeriesCardStub(seasons: [])
        let resolution = await resolution(stub)
        #expect(resolution?.unavailableReason == .noEpisodes)
    }

    @Test
    func aFailedReadLeavesTheCardWithoutAPlayPlan() async {
        let stub = SeriesCardStub(seasons: [], failItem: true)
        #expect(await resolution(stub) == nil)
    }
}

// MARK: - Stub

private final class SeriesCardStub: TitlePageClient, @unchecked Sendable {
    struct EpisodeSeed {
        let id: String
        let season: Int
        let number: Int
        var played = false
        var position: Double?
        var duration: Double?
    }

    struct SeasonSeed {
        let number: Int
        var episodes: [EpisodeSeed]
        var specials = false
    }

    private let seriesWatched: Bool
    private let seasonSeeds: [SeasonSeed]
    private let activity: PlaybackActivity
    private let failItem: Bool

    init(
        seriesWatched: Bool = false,
        seasons: [SeasonSeed],
        activity: PlaybackActivity = .unknown,
        failItem: Bool = false
    ) {
        self.seriesWatched = seriesWatched
        seasonSeeds = seasons
        self.activity = activity
        self.failItem = failItem
    }

    static func season(_ number: Int, episodes: [EpisodeSeed], specials: Bool = false) -> SeasonSeed {
        SeasonSeed(number: number, episodes: episodes, specials: specials)
    }

    func item(itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?) async throws -> TitleDetail {
        if failItem { throw SiloAPIError.malformedProblem(statusCode: 500) }
        let allPlayed = seriesWatched || (!seasonSeeds.isEmpty && seasonSeeds.allSatisfy { season in
            !season.episodes.isEmpty && season.episodes.allSatisfy(\.played)
        })
        // `{}` in a `[String: Any]` literal is inferred as an empty closure
        // (`() -> ()`), which JSONSerialization rejects with an uncatchable
        // ObjC exception that kills the test host. Spell empty collections out.
        let json: [String: Any] = [
            "content_id": "series:show", "type": "series", "title": "Show",
            "year": 2024, "genres": [String](), "status": "matched", "cast": [String](), "crew": [String](),
            "versions": [String](), "ratings": [String: Any](), "subtitles": [String](),
            "user_state": ["played": seriesWatched, "is_favorite": false, "in_watchlist": false],
            "user_data": [
                "played": allPlayed,
                "watched_count": 0, "unplayed_count": 1, "in_progress_count": 0
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        return try JSONDecoder().decode(TitleDetail.self, from: data)
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] {
        try seasonSeeds.map { season in
            let episodes = season.episodes
            let allPlayed = !episodes.isEmpty && episodes.allSatisfy(\.played)
            var seasonJSON: [String: Any] = [
                "content_id": "\(seriesID)-S\(season.number)",
                "season_number": season.number, "title": "Season \(season.number)",
                "episode_count": episodes.count,
                "user_data": ["played": allPlayed, "watched_count": episodes.filter(\.played).count,
                              "unplayed_count": episodes.filter { !$0.played }.count,
                              "in_progress_count": episodes.filter { !$0.played && $0.position != nil }.count]
            ]
            if season.specials { seasonJSON["is_specials"] = true }
            let data = try JSONSerialization.data(withJSONObject: seasonJSON)
            return try JSONDecoder().decode(SeasonSummary.self, from: data)
        }
    }

    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        let seeds = seasonSeeds.first(where: { $0.number == season })?.episodes ?? []
        let items: [[String: Any]] = seeds.map { seed in
            var userData: [String: Any] = [
                "played": seed.played, "watched_count": seed.played ? 1 : 0,
                "unplayed_count": seed.played ? 0 : 1,
                "in_progress_count": (!seed.played && seed.position != nil) ? 1 : 0
            ]
            // Only non-optional values go into the JSON dictionary: JSONSerialization
            // refuses an Optional (even wrapped) and throws an uncatchable
            // NSInvalidArgumentException from Swift.
            if let position = seed.position {
                userData["position_seconds"] = position
                userData["is_in_progress"] = !seed.played
            }
            if let duration = seed.duration { userData["duration_seconds"] = duration }
            return [
                "content_id": seed.id, "season_number": seed.season, "episode_number": seed.number,
                "title": "Episode \(seed.number)", "runtime": 45, "air_date": "2024-01-01",
                "files": [["file_id": seed.id, "hdr": false, "file_size": 1024]],
                "user_data": userData
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: ["items": items])
        return try JSONDecoder().decode(EpisodeList.self, from: data).items
    }

    func similar(itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?) async throws -> [CatalogCard] {
        []
    }

    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}

    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity {
        activity
    }
}
