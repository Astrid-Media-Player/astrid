//
//  CatalogItemsBatchTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// The contract shape, capability gate and wire behaviour of
/// `POST /api/v2/catalog/items/batch`.
struct CatalogItemsBatchContractTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope(profileToken: String? = "pvt-test") -> ProfileScope {
        ProfileScope(
            baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: profileToken)
    }

    private func card(
        _ id: String,
        type: String = "movie",
        favorite: Bool = false,
        watchlist: Bool = false,
        notInterested: Bool = false,
        playContentID: String? = nil
    ) -> [String: Any] {
        var value: [String: Any] = [
            "content_id": id,
            "type": type,
            "title": id,
            "genres": [String](),
            "status": "matched",
            "user_state": [
                "played": false,
                "is_favorite": favorite,
                "in_watchlist": watchlist,
                "not_interested": notInterested
            ]
        ]
        if let playContentID { value["play_content_id"] = playContentID }
        return value
    }

    private func resultJSON(items: [[String: Any]], missing: [String] = []) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["items": items, "missing_ids": missing])
    }

    private func jsonResponse(
        items: [[String: Any]], missing: [String] = []
    ) throws -> SiloStubResponse {
        let data = try resultJSON(items: items, missing: missing)
        guard let text = String(data: data, encoding: .utf8) else {
            throw SiloAPIError.malformedProblem(statusCode: 0)
        }
        return .json(200, text)
    }

    @Test
    func searchCapabilitiesAdvertiseItemsBatch() throws {
        let data = Data(#"""
        {
          "revision": "rev-1",
          "state": "available",
          "allowed": true,
          "items_batch": true
        }
        """#.utf8)
        let capabilities = try JSONDecoder().decode(SearchCapabilities.self, from: data)
        #expect(capabilities.itemsBatch)

        let older = Data(#"{"revision":"r","state":"available","allowed":true}"#.utf8)
        #expect(try JSONDecoder().decode(SearchCapabilities.self, from: older).itemsBatch == false)
    }

    @Test
    func entryPointIsTheDocumentedBatchPath() {
        #expect(SiloAPIEntryPoint.catalogItemsBatch.path == "/api/v2/catalog/items/batch")
    }

    /// The batch response keeps request order, viewer state, ratings and the
    /// playable episode selection (`play_content_id`) that the single-item card
    /// path carries.
    @Test
    func batchCardsCarryViewerStateRatingsAndPlayableEpisodeSelection() throws {
        var series = card("series:show", type: "series", favorite: true, playContentID: "episode:show-s01e02")
        series["rating_imdb"] = 8.4
        series["user_state"] = [
            "played": false,
            "is_favorite": true,
            "in_watchlist": true,
            "not_interested": false,
            "watched_count": 1,
            "unplayed_count": 2
        ]
        let missingID = "movie:hidden"
        let data = try resultJSON(
            items: [
                card("movie:heat", favorite: false, watchlist: true),
                series
            ],
            missing: [missingID]
        )

        let result = try JSONDecoder().decode(CatalogItemsBatchResult.self, from: data)

        #expect(result.items.map(\.id) == ["movie:heat", "series:show"])
        #expect(result.missingIDs == [missingID])
        #expect(result.items[0].userState?.inWatchlist == true)
        #expect(result.items[0].userState?.isFavorite == false)
        #expect(result.items[1].userState?.isFavorite == true)
        #expect(result.items[1].userState?.watchedCount == 1)
        #expect(result.items[1].userState?.unplayedCount == 2)
        #expect(result.items[1].playContentID == "episode:show-s01e02")
        #expect(result.items[1].overlaySummary?["rating_imdb"] != nil)
        #expect(result.card(for: "series:show")?.playContentID == "episode:show-s01e02")
        #expect(result.card(for: missingID) == nil)
    }

    @Test
    func batchRequestSendsTheDocumentedBodyAndProfileHeaders() async throws {
        let host = SiloStubHost([
            try jsonResponse(items: [card("movie:1")])
        ])
        defer { host.tearDown() }
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: "pvt-test")
        let client = HomeClient(session: SiloStubProtocol.session())

        let result = try await client.catalogItemsBatch(["movie:1"], libraryID: "lib-2", scope)

        #expect(result.items.map(\.id) == ["movie:1"])
        let requests = host.captured
        #expect(requests.count == 1)
        let sent = try #require(requests.first)
        #expect(sent.method == "POST")
        #expect(sent.url.path == "/api/v2/catalog/items/batch")
        #expect(sent.header("Authorization") == "Bearer token")
        #expect(sent.header("X-Profile-Id") == "p-owner")
        #expect(sent.header("X-Profile-Token") == "pvt-test")
        #expect(sent.header("Content-Type") == "application/json")
        #expect(sent.bodyJSON?["library_id"] as? String == "lib-2")
        #expect(sent.bodyJSON?["ids"] as? [String] == ["movie:1"])
    }

    /// Larger loads are split into bodies of at most 100 ids, preserving the
    /// request order and keeping successful cards when a sibling id is missing.
    @Test
    func largeLoadsAreChunkedAtOneHundredAndKeepSuccessfulResults() async throws {
        let ids = (0..<205).map { String(format: "movie:%03d", $0) }
        let firstChunk = Array(ids[0..<100])
        let secondChunk = Array(ids[100..<200])
        let thirdChunk = Array(ids[200..<205])
        let missing = ["movie:150"]
        let firstCards = firstChunk.map { card($0) }
        let secondCards = secondChunk.filter { $0 != "movie:150" }.map { card($0) }
        let thirdCards = thirdChunk.map { card($0) }
        let host = SiloStubHost([
            try jsonResponse(items: firstCards),
            try jsonResponse(items: secondCards, missing: missing),
            try jsonResponse(items: thirdCards)
        ])
        defer { host.tearDown() }
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        let client = HomeClient(session: SiloStubProtocol.session())

        let result = try await client.catalogItemsBatch(ids, libraryID: nil, scope)

        let requests = host.captured
        #expect(requests.count == 3)
        let sentIDs = requests.map { $0.bodyJSON?["ids"] as? [String] ?? [] }
        #expect(sentIDs == [firstChunk, secondChunk, thirdChunk])
        #expect(requests.allSatisfy { $0.bodyJSON?["library_id"] == nil })
        #expect(result.missingIDs == missing)
        let expectedItems = ids.filter { !missing.contains($0) }
        #expect(result.items.map(\.id) == expectedItems)
    }

    /// A failed chunk keeps the successful chunks and reports only the ids
    /// that failed, instead of discarding the whole load.
    @Test
    func aFailedChunkKeepsSuccessfulChunksAndReportsOnlyFailedIDs() async throws {
        let ids = (0..<205).map { String(format: "movie:%03d", $0) }
        let firstChunk = Array(ids[0..<100])
        let secondChunk = Array(ids[100..<200])
        let thirdChunk = Array(ids[200..<205])
        let host = SiloStubHost([
            try jsonResponse(items: firstChunk.map { card($0) }),
            .problem(500, #"{"type":"about:blank","title":"Internal Server Error","status":500,"code":"internal_error"}"#),
            try jsonResponse(items: thirdChunk.map { card($0) })
        ])
        defer { host.tearDown() }
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        let client = HomeClient(session: SiloStubProtocol.session())

        let result = try await client.catalogItemsBatch(ids, libraryID: nil, scope)

        #expect(host.captured.count == 3)
        #expect(result.items.map(\.id) == firstChunk + thirdChunk)
        #expect(result.missingIDs.isEmpty)
        #expect(result.failedIDs == secondChunk)
    }

    @Test
    func duplicateIDsAreSentOnceInFirstOccurrenceOrder() async throws {
        let host = SiloStubHost([
            try jsonResponse(items: [card("movie:1"), card("movie:2")])
        ])
        defer { host.tearDown() }
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        let client = HomeClient(session: SiloStubProtocol.session())

        _ = try await client.catalogItemsBatch(
            ["movie:2", "movie:1", "movie:2"], libraryID: nil, scope)

        #expect(host.captured.count == 1)
        #expect(host.captured.first?.bodyJSON?["ids"] as? [String] == ["movie:2", "movie:1"])
    }

    @Test
    func anEmptyRequestMakesNoCall() async throws {
        let host = SiloStubHost([])
        defer { host.tearDown() }
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        let client = HomeClient(session: SiloStubProtocol.session())

        let result = try await client.catalogItemsBatch([], libraryID: nil, scope)

        #expect(result.items.isEmpty)
        #expect(result.missingIDs.isEmpty)
        #expect(host.captured.isEmpty)
    }
}
