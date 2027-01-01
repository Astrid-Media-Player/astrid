//
//  TitleDetailPlaybackTests.swift
//  AstridTests
//
//  The title page's Play controls resolve through the shared
//  `PlaybackResolver` from the page's own facts: the series Play label, a
//  season's own Play (never another season's episode) and an episode
//  thumbnail's own Play (never redirected).
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct TitleDetailPlaybackTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func model(_ client: SeriesPlaybackStub) -> TitleDetailModel {
        TitleDetailModel(
            client: client,
            itemID: "series:show",
            scope: { self.scope() },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
    }

    // MARK: - Series

    @Test
    func aSeriesResumesItsIncompleteEpisodeAndLabelsTheButtonResume() async {
        let client = SeriesPlaybackStub(
            seasons: [SeriesPlaybackStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1, played: true),
                .init(id: "e2", season: 1, number: 2, position: 600, duration: 2700),
                .init(id: "e3", season: 1, number: 3)
            ])]
        )
        let page = model(client)
        await page.load()

        let plan = page.playResolution?.plan
        #expect(plan?.targetEpisodeID == "e2")
        #expect(plan?.start == .resume(atPosition: 600))
        #expect(plan?.label == .resume)
        #expect(plan?.label.title == "Resume")
        #expect(plan?.resumesSession == true)
    }

    @Test
    func aBrandNewSeriesShowsPlayFromEpisodeOne() async {
        let client = SeriesPlaybackStub(
            seasons: [SeriesPlaybackStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1),
                .init(id: "e2", season: 1, number: 2)
            ])]
        )
        let page = model(client)
        await page.load()

        let plan = page.playResolution?.plan
        #expect(plan?.targetEpisodeID == "e1")
        #expect(plan?.start == .fromBeginning)
        #expect(plan?.label.title == "Play from episode 1")
    }

    @Test
    func afterTheLastEpisodeCompletesPlayContinuesWithTheNextUnwatched() async {
        let client = SeriesPlaybackStub(
            seasons: [SeriesPlaybackStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1, played: true),
                .init(id: "e2", season: 1, number: 2),
                .init(id: "e3", season: 1, number: 3)
            ])]
        )
        let page = model(client)
        await page.load()

        let plan = page.playResolution?.plan
        #expect(plan?.targetEpisodeID == "e2")
        #expect(plan?.label.title == "Continue S1 E2")
        #expect(plan?.start == .fromBeginning)
    }

    @Test
    func aWatchedSeriesWithNoRewatchStartsFromEpisodeOne() async {
        let client = SeriesPlaybackStub(
            seriesWatched: true,
            seasons: [SeriesPlaybackStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1, played: true, position: 0, duration: 2700),
                .init(id: "e2", season: 1, number: 2, played: true)
            ])]
        )
        let page = model(client)
        await page.load()

        let plan = page.playResolution?.plan
        #expect(plan?.targetEpisodeID == "e1")
        #expect(plan?.start == .fromBeginning)
        #expect(plan?.startPositionForServerTest == 0)
        #expect(plan?.label.title == "Play from episode 1")
    }

    @Test(arguments: [true, false])
    func bulkMarkWatchedPreservesExistingRewatches(entireSeries: Bool) async throws {
        let client = SeriesPlaybackStub(seasons: [SeriesPlaybackStub.season(1, episodes: [
            .init(id: "e1", season: 1, number: 1, position: 600, duration: 2700),
            .init(id: "e2", season: 1, number: 2, played: true, position: 900, duration: 2700)
        ])])
        let page = model(client)
        await page.load()
        if entireSeries {
            #expect(await page.setWatched(true))
        } else {
            let season = try #require(page.seasons.first)
            page.seasonWatchedChanged(season.id, watched: true)
        }
        #expect(page.playResolution?.plan?.targetEpisodeID == "e2")
        #expect(page.playResolution(forSeason: 1).plan?.start == .resume(atPosition: 900))
        #expect(page.playResolution(forEpisode: "e1").plan?.start == .fromBeginning)
        #expect(page.playResolution(forEpisode: "e2").plan?.start == .resume(atPosition: 900))
        #expect(page.episodeList(forSeason: 1).last?.progress?.resumePosition == 900)
    }

    @Test
    func markingASeriesWatchedClearsEpisodeResumeState() async {
        let client = SeriesPlaybackStub(
            seasons: [SeriesPlaybackStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1, position: 600, duration: 2700),
                .init(id: "e2", season: 1, number: 2)
            ])]
        )
        let page = model(client)
        await page.load()
        #expect(page.playResolution?.plan?.label.title == "Resume")

        await page.setWatched(true)

        let plan = page.playResolution?.plan
        #expect(plan?.targetEpisodeID == "e1")
        #expect(plan?.start == .fromBeginning)
        #expect(plan?.label.title == "Play from episode 1")
        let allPlayed = page.episodes.allSatisfy { $0.isPlayed }
        #expect(allPlayed)
    }

    // MARK: - Seasons

    @Test
    func eachSeasonResolvesItsOwnEpisodesWithoutSpillingAcrossSeasons() async {
        let client = SeriesPlaybackStub(
            seasons: [
                SeriesPlaybackStub.season(1, episodes: [
                    .init(id: "s1e1", season: 1, number: 1, played: true),
                    .init(id: "s1e2", season: 1, number: 2)
                ]),
                SeriesPlaybackStub.season(2, episodes: [
                    .init(id: "s2e1", season: 2, number: 1, position: 900, duration: 2700),
                    .init(id: "s2e2", season: 2, number: 2)
                ])
            ]
        )
        let page = model(client)
        await page.load()

        // Season 1 has no incomplete episode: its next unwatched episode.
        let one = page.playResolution(forSeason: 1).plan
        #expect(one?.targetEpisodeID == "s1e2")
        #expect(one?.label.title == "Continue S1 E2")
        #expect(one?.queue == ["s1e2"])

        // Season 2 resumes its own incomplete episode.
        let two = page.playResolution(forSeason: 2).plan
        #expect(two?.targetEpisodeID == "s2e1")
        #expect(two?.start == .resume(atPosition: 900))
        #expect(two?.label.title == "Resume")
        #expect(two?.queue == ["s2e1", "s2e2"])
    }

    // MARK: - Episode thumbnails

    @Test
    func anEpisodeThumbnailPlaysItsOwnEpisodeNeverTheSuggestion() async {
        let client = SeriesPlaybackStub(
            seasons: [SeriesPlaybackStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1, position: 600, duration: 2700),
                .init(id: "e2", season: 1, number: 2),
                .init(id: "e3", season: 1, number: 3, played: true, position: 2699, duration: 2700)
            ])]
        )
        let page = model(client)
        await page.load()

        // The series would resume e1; choosing e2 plays e2 from its start.
        let chosen = page.playResolution(forEpisode: "e2").plan
        #expect(chosen?.targetEpisodeID == "e2")
        #expect(chosen?.start == .fromBeginning)
        #expect(chosen?.startPositionForServerTest == 0)
        #expect(chosen?.queue.first == "e2")

        // Choosing the incomplete e1 resumes it.
        let incomplete = page.playResolution(forEpisode: "e1").plan
        #expect(incomplete?.targetEpisodeID == "e1")
        #expect(incomplete?.start == .resume(atPosition: 600))

        // Choosing the completed e3 starts it again from the beginning, not a
        // resume a few seconds before the end.
        let completed = page.playResolution(forEpisode: "e3").plan
        #expect(completed?.targetEpisodeID == "e3")
        #expect(completed?.start == .fromBeginning)
        #expect(completed?.startPositionForServerTest == 0)
    }

    // MARK: - Activity ranking

    /// Several incomplete episodes resume the most recently watched one, using
    /// the profile's progress recency.
    @Test
    func severalIncompleteEpisodesResumeTheMostRecentlyWatched() async throws {
        let client = SeriesPlaybackStub(
            seasons: [SeriesPlaybackStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1, position: 600, duration: 2700),
                .init(id: "e2", season: 1, number: 2, position: 600, duration: 2700)
            ])],
            activity: PlaybackActivity(updatedAt: [
                "e1": Date(timeIntervalSince1970: 1_000),
                "e2": Date(timeIntervalSince1970: 2_000)
            ])
        )
        let page = model(client)
        await page.load()

        let detail = try #require(page.detail)
        let payload = WebSessionController.titleDetail(detail, model: page)
        #expect(page.playResolution?.plan?.targetEpisodeID == "e2")
        #expect(payload.playItemID == "e2")
        #expect(payload.seriesResume?.seasonNumber == 1)
        #expect(payload.seriesResume?.episodeNumber == 2)
        #expect(payload.seriesResume?.episodeNumberEnd == nil)
        #expect(payload.seriesResume?.title == "Episode 2")
        #expect(payload.seriesResume?.fraction == 600.0 / 2700)
        #expect(payload.seriesResume?.remainingMinutes == 35)
    }

    @Test
    func anEarlierRewatchLeavesBothEpisodesExplicitlyResumableAfterRefresh() async {
        let mainEpisode = SeriesPlaybackStub.EpisodeSeed(
            id: "s6e2", season: 6, number: 2, position: 1200, duration: 2700)
        let client = SeriesPlaybackStub(seasons: [
            SeriesPlaybackStub.season(1, episodes: [
                .init(id: "s1e1", season: 1, number: 1, played: true)
            ]),
            SeriesPlaybackStub.season(6, episodes: [mainEpisode])
        ])
        let page = model(client)
        await page.load()
        #expect(page.playResolution?.plan?.targetEpisodeID == mainEpisode.id)

        client.episodesBySeason[1] = [
            .init(id: "s1e1", season: 1, number: 1, played: true, position: 300, duration: 2700)
        ]
        await page.refreshPlaybackState()

        #expect(page.episodeList(forSeason: 1).first?.isPlayed == true)
        #expect(page.episodeList(forSeason: 6).first?.isPlayed == false)
        #expect(page.playResolution(forEpisode: "s1e1").plan?.start == .resume(atPosition: 300))
        #expect(page.playResolution(forEpisode: mainEpisode.id).plan?.start == .resume(atPosition: 1200))
        #expect(page.playResolution(forSeason: 6).plan?.targetEpisodeID == mainEpisode.id)
    }

    @Test
    func resumeContextTracksPlaybackAndOmitsUnknownMetadata() async throws {
        let client = SeriesPlaybackStub(seasons: [SeriesPlaybackStub.season(1, episodes: [
            .init(id: "e1", season: 1, number: 0, position: 120, title: "  ")
        ])])
        let page = model(client)
        await page.load()
        let detail = try #require(page.detail)
        let initial = try #require(WebSessionController.titleDetail(detail, model: page).seriesResume)
        #expect(initial.seasonNumber == nil)
        #expect(initial.episodeNumber == nil)
        #expect(initial.episodeNumberEnd == nil)
        #expect(initial.title == nil)
        #expect(initial.fraction == nil)
        #expect(initial.remainingMinutes == nil)

        client.episodesBySeason[1] = [.init(id: "e1", season: 1, number: 1, position: 151, duration: 600)]
        await page.refreshPlaybackState()
        let updated = try #require(WebSessionController.titleDetail(detail, model: page).seriesResume)
        #expect(updated.fraction == 151.0 / 600)
        #expect(updated.remainingMinutes == 8)

        client.episodesBySeason[1] = [.init(id: "e1", season: 1, number: 1)]
        await page.refreshPlaybackState()
        let unwatched = WebSessionController.titleDetail(detail, model: page)
        #expect(unwatched.seriesResume == nil)
        #expect(unwatched.playLabel == "Play from episode 1")
    }

    @Test
    func resumeShowsSpecialsOnlyWhenTheSeasonListingConfirmsZero() async throws {
        for season in [0, 1] {
            let page = model(SeriesPlaybackStub(seasons: [SeriesPlaybackStub.season(season, episodes: [
                .init(id: "special", season: 0, number: 2, position: 120, duration: 600)
            ])]))
            await page.load()
            let detail = try #require(page.detail)
            let resume = try #require(WebSessionController.titleDetail(detail, model: page).seriesResume)
            #expect(resume.seasonNumber == (season == 0 ? 0 : nil))
            #expect(resume.episodeNumber == (season == 0 ? 2 : nil))
        }
    }

    @Test
    func resumeUsesTheFoldedDurationAndKeepsThePlayableTitle() async throws {
        let page = model(SeriesPlaybackStub(seasons: [SeriesPlaybackStub.season(1, episodes: [
            .init(id: "pair", season: 1, number: 1, end: 2),
            .init(id: "second", season: 1, number: 2, position: 300, duration: 1200)
        ])]))
        await page.load()
        let detail = try #require(page.detail)
        let payload = WebSessionController.titleDetail(detail, model: page)
        #expect(payload.playItemID == "pair")
        #expect(payload.seriesResume?.title == "Episode 1")
        #expect(payload.seriesResume?.seasonNumber == 1)
        #expect(payload.seriesResume?.episodeNumber == 1)
        #expect(payload.seriesResume?.episodeNumberEnd == 2)
        #expect(payload.seriesResume?.fraction == 0.25)
        #expect(payload.seriesResume?.remainingMinutes == 15)
    }

    // MARK: - Refresh after playback

    /// After playback ends the page re-reads the server's state, so the next
    /// Play label follows what actually was watched.
    @Test
    func refreshingAfterPlaybackUpdatesThePlayLabel() async {
        let client = SeriesPlaybackStub(
            seasons: [SeriesPlaybackStub.season(1, episodes: [
                .init(id: "e1", season: 1, number: 1),
                .init(id: "e2", season: 1, number: 2)
            ])]
        )
        let page = model(client)
        await page.load()
        #expect(page.playResolution?.plan?.label.title == "Play from episode 1")

        client.episodesBySeason[1] = [
            .init(id: "e1", season: 1, number: 1, played: true),
            .init(id: "e2", season: 1, number: 2)
        ]
        await page.refreshPlaybackState()

        #expect(page.playResolution?.plan?.targetEpisodeID == "e2")
        #expect(page.playResolution?.plan?.label.title == "Continue S1 E2")
    }
}

private extension PlaybackSelection {
    /// The explicit start position the server will be sent.
    var startPositionForServerTest: Double { start.startPositionSeconds }
}

// MARK: - Stub

private final class SeriesPlaybackStub: TitlePageClient, @unchecked Sendable {
    struct EpisodeSeed {
        let id: String
        let season: Int
        let number: Int
        var played = false
        var position: Double?
        var duration: Double?
        var title: String?
        var end: Int?
    }

    struct SeasonSeed {
        let number: Int
        var episodes: [EpisodeSeed]
        var played = false
    }

    private let seriesWatched: Bool
    private let seasonSeeds: [SeasonSeed]
    private let activity: PlaybackActivity
    private let lock = NSLock()
    private var storedSeasons: [Int: [EpisodeSeed]]

    init(seriesWatched: Bool = false, seasons: [SeasonSeed], activity: PlaybackActivity = .unknown) {
        self.seriesWatched = seriesWatched
        seasonSeeds = seasons
        self.activity = activity
        storedSeasons = Dictionary(uniqueKeysWithValues: seasons.map { ($0.number, $0.episodes) })
    }

    var episodesBySeason: [Int: [EpisodeSeed]] {
        get { lock.withLock { storedSeasons } }
        set { lock.withLock { storedSeasons = newValue } }
    }

    static func season(_ number: Int, episodes: [EpisodeSeed], played: Bool = false) -> SeasonSeed {
        SeasonSeed(number: number, episodes: episodes, played: played)
    }

    func item(itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?) async throws -> TitleDetail {
        var rollup = WatchRollup(played: seriesWatched)
        if seriesWatched { rollup = WatchRollup(played: true, unplayedCount: 0, inProgressCount: 0) }
        // `{}` in a `[String: Any]` literal is inferred as an empty closure
        // (`() -> ()`), which JSONSerialization rejects with an uncatchable
        // ObjC exception that kills the test host. Spell empty collections out.
        let json: [String: Any] = [
            "content_id": "series:show", "type": "series", "title": "Show",
            "year": 2024, "genres": [String](), "status": "matched", "cast": [String](), "crew": [String](),
            "versions": [String](), "ratings": [String: Any](), "subtitles": [String](),
            "user_state": ["played": seriesWatched, "is_favorite": false, "in_watchlist": false],
            "user_data": ["played": rollup.played, "watched_count": 0, "unplayed_count": 1, "in_progress_count": 0]
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        return try JSONDecoder().decode(TitleDetail.self, from: data)
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] {
        try seasonSeeds.map { season in
            let episodes = episodesBySeason[season.number] ?? []
            let allPlayed = !episodes.isEmpty && episodes.allSatisfy(\.played)
            var seasonJSON: [String: Any] = [
                "content_id": "\(seriesID)-S\(season.number)",
                "season_number": season.number, "title": "Season \(season.number)",
                "episode_count": episodes.count,
                "user_data": ["played": allPlayed, "watched_count": episodes.filter(\.played).count,
                              "unplayed_count": episodes.filter { !$0.played }.count,
                              "in_progress_count": episodes.filter { !$0.played && $0.position != nil }.count]
            ]
            if season.number == 0 { seasonJSON["is_specials"] = true }
            let data = try JSONSerialization.data(withJSONObject: seasonJSON)
            return try JSONDecoder().decode(SeasonSummary.self, from: data)
        }
    }

    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        let seeds = episodesBySeason[season] ?? []
        let items: [[String: Any]] = seeds.map { seed in
            var userData: [String: Any] = [
                "played": seed.played, "watched_count": seed.played ? 1 : 0,
                "unplayed_count": seed.played ? 0 : 1,
                "in_progress_count": (!seed.played && seed.position != nil) ? 1 : 0
            ]
            if let position = seed.position {
                userData["position_seconds"] = position
                userData["is_in_progress"] = !seed.played
            }
            if let duration = seed.duration { userData["duration_seconds"] = duration }
            return [
                "content_id": seed.id, "season_number": seed.season, "episode_number": seed.number,
                "episode_number_end": seed.end as Any,
                "title": seed.title ?? "Episode \(seed.number)", "runtime": 45, "air_date": "2024-01-01",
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
