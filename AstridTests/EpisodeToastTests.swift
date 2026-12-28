//
//  EpisodeToastTests.swift
//  Astrid
//
//  The episode row's personal-list actions report what they did through the
//  title page's toast: watchlist adds/removes, favourites and watched state,
//  in the same wording the rest of the app uses.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
@Suite("Episode action toasts")
struct EpisodeToastTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    @Test
    func watchlistActionsReportTheirResult() async {
        let stub = ToastTitleClient()
        let model = TitleDetailModel(
            client: stub, itemID: "series:x",
            scope: { ProfileScope(
                baseURL: self.base, accessToken: "token", profileID: "p-owner", profileToken: nil) },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        await model.load()

        await model.setEpisodeWatchlist("episode:1e1", inWatchlist: true)
        #expect(model.toast == .watchlistAdded)
        #expect(model.episodeWatchlist["episode:1e1"] == true)

        await model.setEpisodeWatchlist("episode:1e1", inWatchlist: false)
        #expect(model.toast == .watchlistRemoved)
        #expect(model.episodeWatchlist["episode:1e1"] == false)
    }

    @Test
    func watchedAndFavouriteActionsReportTheirResult() async {
        let stub = ToastTitleClient()
        let model = TitleDetailModel(
            client: stub, itemID: "series:x",
            scope: { ProfileScope(
                baseURL: self.base, accessToken: "token", profileID: "p-owner", profileToken: nil) },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        await model.load()

        await model.setEpisodeWatched("episode:1e1", watched: true)
        #expect(model.toast == .watched)
        await model.setEpisodeWatched("episode:1e1", watched: false)
        #expect(model.toast == .unwatched)

        await model.setEpisodeFavorite("episode:1e1", favorite: true)
        #expect(model.toast == .favoriteAdded)
        #expect(model.episodeFavorites["episode:1e1"] == true)
        await model.setEpisodeFavorite("episode:1e1", favorite: false)
        #expect(model.toast == .favoriteRemoved)
    }

    @Test
    func markingASeasonWatchedUsesTheSeasonIdAndReportsThroughTheToast() async {
        let stub = ToastTitleClient()
        let model = TitleDetailModel(
            client: stub, itemID: "series:x",
            scope: { ProfileScope(
                baseURL: self.base, accessToken: "token", profileID: "p-owner", profileToken: nil) },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        await model.load()
        let season = try? #require(model.seasons.first)
        #expect(season?.isPlayed == false)

        await model.setSeasonWatched("series:x-S01", watched: true)
        #expect(stub.lastWatched?.0 == true)
        #expect(stub.lastWatched?.1 == "series:x-S01")
        #expect(model.toast == .watched)
        #expect(model.seasons.first?.isPlayed == true)
        #expect(model.episodesBySeason[1]?.allSatisfy(\.isPlayed) == true)

        await model.setSeasonWatched("series:x-S01", watched: false)
        #expect(stub.lastWatched?.0 == false)
        #expect(model.toast == .unwatched)
        #expect(model.seasons.first?.isPlayed == false)
        #expect(model.episodesBySeason[1]?.allSatisfy(\.isPlayed) == false)
    }

    @Test(arguments: [
        (TitleDetailModel.Toast.watched, "“Heat” has been marked as watched."),
        (.unwatched, "“Heat” has been marked as unwatched."),
        (.favoriteAdded, "“Heat” has been added to your favourites."),
        (.favoriteRemoved, "“Heat” has been removed from your favourites."),
        (.watchlistAdded, "“Heat” has been added to your watchlist."),
        (.watchlistRemoved, "“Heat” has been removed from your watchlist.")
    ])
    func aConfirmedActionNamesTheTitle(toast: TitleDetailModel.Toast, message: String) {
        let attempt = TitleActionAttempt(action: .watched(true), subject: "Heat")
        #expect(WebFeatureMapper.toast(toast, for: attempt)?.message == message)
    }

    @Test
    func aRefusedActionSaysWhatWasAttemptedAndWhy() {
        let attempt = TitleActionAttempt(action: .watchlist(true), subject: "Heat")
        let refused = WebFeatureMapper.toast(
            .failed(LoadFailure(kind: .refused(title: "Watchlist is full"))), for: attempt)
        #expect(refused == WebToast(
            kind: "failed", message: "Could not add “Heat” to your watchlist. Watchlist is full."))
        let offline = WebFeatureMapper.toast(.failed(LoadFailure(kind: .unreachable)), for: attempt)
        #expect(offline?.message == "Could not add “Heat” to your watchlist. "
            + "Check that the server is running and that this Mac can reach it.")
    }
}

/// A title client that answers the series read and accepts every write, with
/// the episode personal-list operations the toast tests drive.
private final class ToastTitleClient: TitlePageClient, EpisodePersonalListActing, @unchecked Sendable {
    func item(itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?) async throws -> TitleDetail {
        let json = """
        {
          "content_id": "\(itemID)", "type": "series", "title": "Show", "year": 2026,
          "genres": [], "status": "matched", "cast": [], "crew": [], "versions": [],
          "ratings": {}, "subtitles": [],
          "user_state": {"played": false, "is_favorite": false, "in_watchlist": false}
        }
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

    func similar(itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?) async throws -> [CatalogCard] {
        []
    }

    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity {
        .unknown
    }

    private(set) var lastWatched: (Bool, String)?

    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {
        lastWatched = (watched, itemID)
    }
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func personalListMembership(favorites: Bool, itemID: String, _ scope: ProfileScope) async throws -> Bool {
        false
    }
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}
