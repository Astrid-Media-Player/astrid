//
//  SeriesCountsTests.swift
//  Astrid
//
import Foundation
import Testing

@testable import Astrid

@Suite("Series card subtitles")
struct SeriesCountsTests {
    private func card(kind: String, year: Int?, title: String = "Title") -> CatalogCard {
        CatalogCard(
            id: "\(kind):1", kind: kind, title: title, seriesTitle: nil, seriesID: nil,
            year: year, overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
            episodeNumber: nil, seasonNumber: nil, userState: nil
        )
    }

    @Test
    func aSeriesCardProvidesItsYearAsFallback() {
        #expect(card(kind: "series", year: 2022).subtitle == "2022")
        #expect(card(kind: "series", year: nil).subtitle == nil)
    }

    @Test
    func onlyNumberedSeasonsWithLibraryEpisodesCount() throws {
        let data = Data(#"""
        {"items":[
          {"content_id":"series:x-S00","season_number":0,"title":"Specials","episode_count":2},
          {"content_id":"series:x-S01","season_number":1,"title":"Season 1","episode_count":9},
          {"content_id":"series:x-S07","season_number":7,"title":"Season 7","episode_count":1},
          {"content_id":"series:x-S10","season_number":10,"title":"Season 10","episode_count":0}
        ]}
        """#.utf8)
        let seasons = try JSONDecoder().decode(SeasonList.self, from: data)
        #expect(WebSeriesCounts.from(seasons.items) == WebSeriesCounts(seasonCount: 2, episodeCount: 12))
        #expect(WebSeriesCounts.from([]).seasonCount == 0)
    }

    @Test
    func aFilmKeepsItsYear() {
        #expect(card(kind: "movie", year: 1995).subtitle == "1995")
    }

    @Test
    func theSeriesCountsResultDecodesFromTheBridgeShape() throws {
        let data = Data(#"{"counts":{"series:severance":{"seasonCount":2,"episodeCount":19}}}"#.utf8)
        let result = try JSONDecoder().decode(WebSeriesCountsResult.self, from: data)
        #expect(result.counts["series:severance"] == WebSeriesCounts(seasonCount: 2, episodeCount: 19))
    }
}
