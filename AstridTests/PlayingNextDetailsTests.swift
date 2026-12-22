//
//  PlayingNextDetailsTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

struct PlayingNextDetailsTests {
    private struct Reader: PlayingNextReading {
        let detail: TitleDetail
        var episodes: [EpisodeSummary] = []

        func item(itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?) async throws -> TitleDetail {
            #expect(itemID == "ep:2")
            return detail
        }

        func seasonEpisodes(seriesID: String, season: Int, scope: ProfileScope) async throws -> [EpisodeSummary] {
            episodes.filter { $0.seasonNumber == season }
        }
        func inProgress(scope: ProfileScope) async throws -> [ProgressEntry] { [] }
    }

    @Test
    func queuedEpisodeOutsideTheSeasonLoadsItsOwnDetails() async throws {
        let json = """
        {"content_id":"ep:2","type":"episode","season_number":2,"episode_number":1,
         "series_title":"Series","title":"The Return","overview":"The team reunites.","runtime":48,
         "backdrop_url":"https://example.invalid/episode.jpg"}
        """
        let detail = try JSONDecoder().decode(TitleDetail.self, from: Data(json.utf8))
        let scope = ProfileScope(baseURL: try #require(URL(string: "https://example.invalid")),
                                 accessToken: "", profileID: "profile", profileToken: nil)
        let loader = PlayingNextLoader(reader: Reader(detail: detail))
        let item = await loader.details(for: "ep:2", episodes: [], isEpisode: true, scope: scope)
        #expect(item.id == "ep:2")
        #expect(item.numbering == "S2 E1")
        #expect(item.seriesTitle == "Series")
        #expect(item.title == "The Return")
        #expect(item.overview == "The team reunites.")
        #expect(item.stillURL?.absoluteString == "https://example.invalid/episode.jpg")
        #expect(item.runtimeSeconds == 2880)
        let other = PlayingNextPlanner.resolveItem(
            episodeID: "other", episodes: [], isEpisode: true)
        #expect(other.enriched(with: detail) == other)
    }

    @Test
    func directStartCrossesSeasonsAndSkipsOnlyUnavailableFiles() async throws {
        let json = """
        [{"content_id":"e4","season_number":1,"episode_number":4,"user_data":{"played":true}},
         {"content_id":"e5","season_number":1,"episode_number":5,"files":[]},
         {"content_id":"e6","season_number":1,"episode_number":6,
          "files":[{"file_id":"f6","hdr":false,"file_size":1024,"unreadable":true}]},
         {"content_id":"s2e1","season_number":2,"episode_number":1,"user_data":{"played":true},
          "files":[{"file_id":"a","hdr":false,"file_size":1024,"unreadable":true},
                   {"file_id":"b","hdr":false,"file_size":1024}]}]
        """
        let episodes = try JSONDecoder().decode([EpisodeSummary].self, from: Data(json.utf8))
        let detail = try JSONDecoder().decode(TitleDetail.self, from: Data(#"{"content_id":"s2e1"}"#.utf8))
        let loader = PlayingNextLoader(reader: Reader(detail: detail, episodes: episodes))
        let scope = ProfileScope(baseURL: try #require(URL(string: "https://example.invalid")),
                                 accessToken: "", profileID: "profile", profileToken: nil)
        let next = await loader.successor(after: "e4", seriesID: "series", season: 1, scope: scope)
        #expect(next?.id == "s2e1")
        let candidates = episodes.map { $0.titleEpisode(seasonID: "season").candidate }
        #expect(PlaybackResolver.queue(from: candidates[0], in: candidates) == ["e4", "s2e1"])
    }
}
