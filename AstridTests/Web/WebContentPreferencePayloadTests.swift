//
//  WebContentPreferencePayloadTests.swift
//  AstridTests
//
//  Round-trip and omission locks for the Content tab's advisory, provenance
//  and in-progress fields on the bridge payloads.
//

import Foundation
import Testing

@testable import Astrid

struct WebContentPreferencePayloadTests {
    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(value)
    }

    private static func asObject(_ data: Data) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: data)
        return object as? [String: Any] ?? [:]
    }

    private static func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(T.self, from: data)
    }

    @Test
    func titleDetailAndEpisodePayloadsRoundTripContentFields() throws {
        let detail = WebTitleDetailPayload(
            id: "episode:show-s01e02", kind: "episode", title: "Pilot", overview: "",
            tagline: "", genres: [], logoURL: nil, backdropURL: nil, posterURL: nil,
            posterIsEpisodeStill: true, backdropIsEpisodeStill: false, runtimeMinutes: 45,
            year: nil, contentRating: "TV-14", advisoryAge: 13, advisorySource: "commonsense",
            seasonCount: nil, episodeCount: nil, airDate: "", showStatus: "", seasonNumber: 1,
            episodeNumber: 2, seriesID: "series:show", seriesTitle: "Show", cast: [],
            viewerState: WebViewerFlags(played: false, isFavorite: false, inWatchlist: false),
            rollup: nil, isSeries: false, isEpisode: true, hasParentSeries: true,
            isFullyWatched: false, isSeriesWatched: false, playItemID: nil, playLabel: "Play",
            playUnavailableReason: nil, themes: nil)
        let detailObject = try Self.asObject(Self.encode(detail))
        #expect(detailObject["posterIsEpisodeStill"] as? Bool == true)
        #expect(detailObject["backdropIsEpisodeStill"] as? Bool == false)
        #expect(detailObject["advisoryAge"] as? Int == 13)
        #expect(detailObject["advisorySource"] as? String == "commonsense")
        #expect(detailObject["logoURL"] == nil)
        #expect(try Self.roundTrip(detail) == detail)

        let episode = WebEpisodeSummary(
            id: "episode:show-s01e02", seasonNumber: 1, episodeNumber: 2, episodeNumberEnd: nil,
            title: "Pilot", overview: "", runtimeMinutes: 45, airDate: "", stillURL: nil,
            stillIsEpisodeStill: true, seriesTitle: "Show", numbering: "S1 E2",
            runtimeLabel: "45 min", hasReadableFile: true, isPlayed: false, isFavorite: false, inWatchlist: false,
            progress: nil)
        let episodeObject = try Self.asObject(Self.encode(episode))
        #expect(episodeObject["stillIsEpisodeStill"] as? Bool == true)
        #expect(try Self.roundTrip(episode) == episode)
    }

    @Test
    func optionalContentFieldsStayOmittedWhenNil() throws {
        let result = WebCollectionSearchResult(
            itemID: "movie:heat", title: "Heat", kind: "movie", subtitle: nil,
            posterURL: nil, isSeries: false)
        let object = try Self.asObject(Self.encode(result))
        #expect(object["posterIsEpisodeStill"] == nil)
        #expect(object["positionSeconds"] == nil)
        #expect(object["isInProgress"] == nil)
        #expect(object["userState"] == nil)
    }
}
