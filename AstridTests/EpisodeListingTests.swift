//
//  EpisodeListingTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// A season's episodes, decoded from the contract's `list_season_episodes_ok`
/// fixture.
struct EpisodeListingTests {
    @Test
    func theOfficialEpisodesFixtureDecodes() throws {
        let list = try JSONDecoder().decode(EpisodeList.self, from: EpisodeFixture.seasonEpisodes)
        #expect(list.items.count == 2)

        let first = try #require(list.items.first)
        #expect(first.id == "episode:severance-s01e01")
        #expect(first.seasonNumber == 1)
        #expect(first.episodeNumber == 1)
        #expect(first.title == "Good News About Hell")
        #expect(first.runtimeMinutes == 57)
        #expect(first.progress?.played == true)
    }

    /// A row's numbering is the contract's season and episode numbers, and a
    /// row that plays several episodes says so.
    @Test
    func numberingReadsAsTheSeasonAndEpisode() throws {
        let list = try JSONDecoder().decode(EpisodeList.self, from: EpisodeFixture.seasonEpisodes)
        #expect(list.items.map(\.numbering) == ["S1 E1", "S1 E2"])
    }

    @Test
    func aRowThatPlaysSeveralEpisodesSaysWhich() throws {
        let json = Data(#"""
        {"items":[{"content_id":"e","season_number":2,"episode_number":4,"episode_number_end":5,
                   "title":"Two-parter","runtime":98}]}
        """#.utf8)
        let list = try JSONDecoder().decode(EpisodeList.self, from: json)
        #expect(list.items.first?.numbering == "S2 E4–E5")
    }

    @Test
    func runtimesReadAsHoursAndMinutes() throws {
        let list = try JSONDecoder().decode(EpisodeList.self, from: EpisodeFixture.seasonEpisodes)
        #expect(list.items.first?.runtimeLabel == "57 min")

        for (minutes, expected) in [(59, "59 min"), (60, "1h"), (61, "1h 1m"), (75, "1h 15m"), (120, "2h")] {
            let json = Data(#"{"content_id":"e","season_number":1,"episode_number":1,"title":"T","runtime":\#(minutes)}"#.utf8)
            let episode = try JSONDecoder().decode(EpisodeSummary.self, from: json)
            #expect(episode.runtimeLabel == expected)
        }
    }

    /// A rewatch keeps its resume point, but a watched episode shows no
    /// partial bar.
    @Test
    func aRewatchCanResumeWithoutShowingAPartialBar() {
        let started = EpisodeProgress(played: false, isInProgress: true, positionSeconds: 600, durationSeconds: 2400)
        #expect(started.isUnfinished)
        #expect(abs((started.fraction ?? 0) - 0.25) < 0.0001)

        let rewatch = EpisodeProgress(played: true, isInProgress: false, positionSeconds: 600, durationSeconds: 2400)
        #expect(rewatch.resumePosition == 600)
        #expect(rewatch.fraction == nil)

        let finished = EpisodeProgress(played: true, isInProgress: false, positionSeconds: 0, durationSeconds: 2400)
        #expect(!finished.isUnfinished)

        let unstarted = EpisodeProgress(played: false, isInProgress: false, positionSeconds: nil, durationSeconds: nil)
        #expect(!unstarted.isUnfinished)
        #expect(unstarted.fraction == nil)
    }

    @Test
    func theEpisodePathIsTheDocumentedOneBelowTheServerBase() throws {
        let base = try #require(URL(string: "http://10.10.0.2:8090"))
        #expect(
            TitleRequestURL.episodes(seriesID: "series:x", season: 2, baseURL: base).absoluteString
                == "http://10.10.0.2:8090/api/v2/catalog/series/series:x/seasons/2/episodes"
        )
    }
}

/// Opening a season reads its episodes once and keeps them.
@MainActor
struct SeasonEpisodesModelTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let seasons = [
        SeasonSummary(id: "s1", seasonNumber: 1, title: "Season 1", episodeCount: 2, airDate: "", overview: "", posterURL: nil),
        SeasonSummary(id: "s2", seasonNumber: 2, title: "Season 2", episodeCount: 0, airDate: "", overview: "", posterURL: nil)
    ]

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func model(_ client: TitleStub) -> SeasonEpisodesModel {
        SeasonEpisodesModel(
            client: client, seriesID: "series:x", seriesTitle: "Severance",
            seasons: seasons, scope: { self.scope() }
        )
    }

    @Test
    func openingASeasonListsItsEpisodes() async {
        let client = TitleStub(series: TitleFixture.series, episodes: EpisodeFixture.seasonEpisodes)
        let episodes = model(client)

        await episodes.toggle(seasons[0])

        #expect(episodes.isOpen(seasons[0]))
        #expect(episodes.episodes.map(\.episodeNumber) == [1, 2])
        #expect(await client.episodeRequests == [1])
    }

    /// A season read once is not read again.
    @Test
    func reopeningASeasonUsesWhatWasAlreadyRead() async {
        let client = TitleStub(series: TitleFixture.series, episodes: EpisodeFixture.seasonEpisodes)
        let episodes = model(client)

        await episodes.toggle(seasons[0])
        await episodes.toggle(seasons[0]) // closes it
        await episodes.toggle(seasons[0]) // opens it again

        #expect(await client.episodeRequests == [1])
        #expect(episodes.episodes.count == 2)
    }

    /// Opening another season replaces the listing.
    @Test
    func openingAnotherSeasonReplacesTheListing() async {
        let client = TitleStub(series: TitleFixture.series, episodes: EpisodeFixture.seasonEpisodes)
        let episodes = model(client)

        await episodes.toggle(seasons[0])
        await episodes.toggle(seasons[1])

        #expect(episodes.isOpen(seasons[1]))
        #expect(await client.episodeRequests == [1, 2])
    }

    @Test
    func tappingTheOpenSeasonClosesIt() async {
        let client = TitleStub(series: TitleFixture.series, episodes: EpisodeFixture.seasonEpisodes)
        let episodes = model(client)
        await episodes.toggle(seasons[0])

        await episodes.toggle(seasons[0])

        #expect(episodes.openSeason == nil)
        #expect(episodes.episodes.isEmpty)
    }

    @Test
    func aFailedSeasonIsReported() async {
        let client = TitleStub(series: TitleFixture.series, episodes: EpisodeFixture.seasonEpisodes)
        await client.failEpisodes()
        let episodes = model(client)

        await episodes.toggle(seasons[0])

        guard case .failed(let failure) = episodes.loading else {
            Issue.record("Expected a failure, got \(episodes.loading)")
            return
        }
        #expect(failure.kind == .unreachable)
    }
}

/// The contract's `list_season_episodes_ok` fixture.
enum EpisodeFixture {
    static let seasonEpisodes = Data(#"""
    {
      "items": [
        {
          "content_id": "episode:severance-s01e01",
          "season_number": 1,
          "episode_number": 1,
          "title": "Good News About Hell",
          "air_date": "2022-02-18",
          "runtime": 57,
          "user_data": {"watched_count": 1, "unplayed_count": 0, "in_progress_count": 0, "played": true}
        },
        {
          "content_id": "episode:severance-s01e02",
          "season_number": 1,
          "episode_number": 2,
          "title": "Half Loop",
          "air_date": "2022-02-18",
          "runtime": 54,
          "user_data": {"watched_count": 0, "unplayed_count": 1, "in_progress_count": 1,
                        "played": false, "is_in_progress": true,
                        "position_seconds": 300, "duration_seconds": 3240}
        }
      ]
    }
    """#.utf8)
}
