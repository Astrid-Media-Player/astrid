//
//  CatalogSortMetricsTests.swift
//  Astrid
//
//  The value Silo sorted a catalog card by (`CatalogItem.sort_metrics`).
//

import Foundation
import Testing

@testable import Astrid

@Suite("Catalog sort metrics")
@MainActor
struct CatalogSortMetricsTests {
    /// A series card with two of four episodes watched, so a value worked out
    /// from the counts would differ from the server's.
    private func card(sortMetrics: String?) throws -> CatalogCard {
        let metrics = sortMetrics.map { #","sort_metrics":\#($0)"# } ?? ""
        let json = #"{"content_id":"series:1","type":"series","title":"Show","#
            + #""user_state":{"played":false,"watched_count":2,"unplayed_count":2}\#(metrics)}"#
        return try JSONDecoder().decode(CatalogCard.self, from: Data(json.utf8))
    }

    @Test
    func theServersValuesReachTheWebCardUnchanged() throws {
        let progress = WebFeatureMapper.card(try card(sortMetrics: #"{"progress_ratio":0.25}"#))
        #expect(progress.sortProgressRatio == 0.25)
        #expect(progress.sortPlayCount == nil)

        let plays = WebFeatureMapper.card(try card(sortMetrics: #"{"play_count":7}"#))
        #expect(plays.sortPlayCount == 7)
        #expect(plays.sortProgressRatio == nil)
    }

    @Test
    func aStartedShowWithNoFinishedEpisodeIsAtZeroNotMissing() throws {
        #expect(WebFeatureMapper.card(try card(sortMetrics: #"{"progress_ratio":0}"#)).sortProgressRatio == 0)
    }

    @Test(arguments: [
        nil, "null", "{}", #"{"release_date":"2022-02-18"}"#, #""later""#,
        #"{"progress_ratio":1.5}"#, #"{"progress_ratio":"half"}"#, #"{"play_count":-1}"#
    ])
    func missingOrUnusableValuesStayMissing(sortMetrics: String?) throws {
        let card = try card(sortMetrics: sortMetrics)
        #expect(card.title == "Show")
        #expect(card.sortMetrics == nil)
        #expect(WebFeatureMapper.card(card).sortProgressRatio == nil)
        #expect(WebFeatureMapper.card(card).sortPlayCount == nil)
    }
}
