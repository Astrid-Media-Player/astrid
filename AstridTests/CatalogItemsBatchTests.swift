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

/// How the title page loads episode favourite/watchlist flags.
@MainActor
struct TitleDetailBatchEpisodeTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func model(_ client: BatchTitleClient) -> TitleDetailModel {
        TitleDetailModel(
            client: client,
            itemID: "series:show",
            scope: { self.scope() },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
    }

    @Test
    func batchingReplacesPerEpisodeMembershipReads() async {
        let client = BatchTitleClient(
            capabilities: SearchCapabilities(
                allowed: true, state: "available", videoWithEpisodesScope: false,
                peopleMediaScope: false, itemsBatch: true),
            states: [
                "episode:show-s01e01": .init(favorite: true, watchlist: false),
                "episode:show-s01e02": .init(favorite: false, watchlist: true),
                "episode:show-s01e03": .init(favorite: true, watchlist: true)
            ]
        )
        let detail = model(client)

        await detail.load()

        // One capability read, one batch request (three episodes in one body)
        // instead of two membership reads per episode.
        #expect(await client.capabilityReads == 1)
        #expect(await client.batchRequests == [[
            "episode:show-s01e01",
            "episode:show-s01e02",
            "episode:show-s01e03"
        ]])
        #expect(await client.membershipReads.isEmpty)
        #expect(detail.episodeFavorites == [
            "episode:show-s01e01": true,
            "episode:show-s01e02": false,
            "episode:show-s01e03": true
        ])
        #expect(detail.episodeWatchlist == [
            "episode:show-s01e01": false,
            "episode:show-s01e02": true,
            "episode:show-s01e03": true
        ])
    }

    @Test
    func missingIDsDoNotDropSuccessfulEpisodeViewerState() async {
        let client = BatchTitleClient(
            capabilities: SearchCapabilities(
                allowed: true, state: "available", videoWithEpisodesScope: false,
                peopleMediaScope: false, itemsBatch: true),
            states: [
                "episode:show-s01e01": .init(favorite: true, watchlist: true),
                "episode:show-s01e03": .init(favorite: false, watchlist: true)
            ],
            missing: ["episode:show-s01e02"]
        )
        let detail = model(client)

        await detail.load()

        #expect(detail.episodeFavorites == [
            "episode:show-s01e01": true,
            "episode:show-s01e02": false,
            "episode:show-s01e03": false
        ])
        #expect(detail.episodeWatchlist == [
            "episode:show-s01e01": true,
            "episode:show-s01e02": false,
            "episode:show-s01e03": true
        ])
        #expect(await client.membershipReads.isEmpty)
    }

    @Test
    func olderServersKeepSingleItemMembershipReads() async {
        let client = BatchTitleClient(
            capabilities: SearchCapabilities(
                allowed: true, state: "available", videoWithEpisodesScope: false,
                peopleMediaScope: false, itemsBatch: false),
            states: [
                "episode:show-s01e01": .init(favorite: true, watchlist: false),
                "episode:show-s01e02": .init(favorite: false, watchlist: true),
                "episode:show-s01e03": .init(favorite: true, watchlist: true)
            ]
        )
        let detail = model(client)

        await detail.load()

        #expect(await client.batchRequests.isEmpty)
        #expect((await client.membershipReads).map(\.0) == [
            true, false, true, false, true, false
        ])
        #expect(detail.episodeFavorites == [
            "episode:show-s01e01": true,
            "episode:show-s01e02": false,
            "episode:show-s01e03": true
        ])
        #expect(detail.episodeWatchlist == [
            "episode:show-s01e01": false,
            "episode:show-s01e02": true,
            "episode:show-s01e03": true
        ])
    }

    @Test
    func capabilityFailureFallsBackToSingleItemMembershipReads() async {
        let client = BatchTitleClient(
            capabilities: SearchCapabilities(
                allowed: true, state: "available", videoWithEpisodesScope: false,
                peopleMediaScope: false, itemsBatch: true),
            states: [
                "episode:show-s01e01": .init(favorite: true, watchlist: false)
            ],
            capabilitiesError: SiloAPIError.malformedProblem(statusCode: 500)
        )
        let detail = model(client)

        await detail.load()

        #expect(await client.batchRequests.isEmpty)
        #expect(await client.membershipReads.count == 6)
        #expect(detail.episodeFavorites["episode:show-s01e01"] == true)
    }

    @Test
    func capabilityIsReadOnceAndBatchIsReusedOnPlaybackRefresh() async {
        let client = BatchTitleClient(
            capabilities: SearchCapabilities(
                allowed: true, state: "available", videoWithEpisodesScope: false,
                peopleMediaScope: false, itemsBatch: true),
            states: [
                "episode:show-s01e01": .init(favorite: true, watchlist: false)
            ]
        )
        let detail = model(client)

        await detail.load()
        await detail.refreshPlaybackState()

        #expect(await client.capabilityReads == 1)
        #expect(await client.batchRequests.count == 2)
        #expect(await client.membershipReads.isEmpty)
    }
}

/// A title page client that serves the series reads and records the batch and
/// single-item membership requests it receives.
private actor BatchTitleClient: TitlePageClient, CatalogBatchReading, EpisodePersonalListActing {
    struct State {
        let favorite: Bool
        let watchlist: Bool
    }

    private let capabilities: SearchCapabilities
    private let states: [String: State]
    private let missing: Set<String>
    private let capabilitiesError: Error?

    private(set) var capabilityReads = 0
    private(set) var batchRequests: [[String]] = []
    private(set) var membershipReads: [(Bool, String)] = []

    private let episodeIDs = [
        "episode:show-s01e01",
        "episode:show-s01e02",
        "episode:show-s01e03"
    ]

    init(
        capabilities: SearchCapabilities,
        states: [String: State],
        missing: Set<String> = [],
        capabilitiesError: Error? = nil
    ) {
        self.capabilities = capabilities
        self.states = states
        self.missing = missing
        self.capabilitiesError = capabilitiesError
    }

    func item(
        itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?
    ) async throws -> TitleDetail {
        let json = """
        {"content_id": "series:show", "type": "series", "title": "Show", "year": 2026,
         "genres": [], "status": "matched", "cast": [], "crew": [], "versions": [],
         "ratings": {}, "subtitles": [],
         "user_state": {"played": false, "is_favorite": false, "in_watchlist": false}}
        """
        return try JSONDecoder().decode(TitleDetail.self, from: Data(json.utf8))
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] {
        let json = """
        {"items": [{"content_id": "series:show-S01", "season_number": 1, "title": "Season 1",
                    "episode_count": 3, "user_data": {"played": false}}]}
        """
        return try JSONDecoder().decode(SeasonList.self, from: Data(json.utf8)).items
    }

    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        let items = episodeIDs.enumerated().map { index, id in
            """
            {"content_id": "\(id)", "season_number": 1, "episode_number": \(index + 1),
             "title": "Episode \(index + 1)", "runtime": 50, "air_date": "2026-01-01",
             "user_data": {"played": false}}
            """
        }.joined(separator: ",")
        return try JSONDecoder().decode(EpisodeList.self, from: Data("{\"items\":[\(items)]}".utf8)).items
    }

    func similar(
        itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?
    ) async throws -> [CatalogCard] { [] }

    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity { .unknown }

    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}

    func catalogSearchCapabilities(_ scope: ProfileScope) async throws -> SearchCapabilities {
        capabilityReads += 1
        if let capabilitiesError { throw capabilitiesError }
        return capabilities
    }

    func catalogItemsBatch(
        _ ids: [String], libraryID: String?, _ scope: ProfileScope
    ) async throws -> CatalogItemsBatchResult {
        batchRequests.append(ids)
        // Return cards in reverse order to prove the model keys by id rather
        // than by position; the server's own order is covered by the wire test.
        var cards: [CatalogCard] = []
        var missingIDs: [String] = []
        for id in ids.reversed() {
            guard !missing.contains(id), let state = states[id] else {
                missingIDs.append(id)
                continue
            }
            let json = """
            {"content_id": "\(id)", "type": "episode", "title": "Episode",
             "genres": [], "status": "matched",
             "user_state": {"played": false, "is_favorite": \(state.favorite),
                            "in_watchlist": \(state.watchlist), "not_interested": false}}
            """
            cards.append(try JSONDecoder().decode(CatalogCard.self, from: Data(json.utf8)))
        }
        return CatalogItemsBatchResult(items: cards, missingIDs: missingIDs)
    }

    func personalListMembership(
        favorites: Bool, itemID: String, _ scope: ProfileScope
    ) async throws -> Bool {
        membershipReads.append((favorites, itemID))
        guard let state = states[itemID] else { return false }
        return favorites ? state.favorite : state.watchlist
    }
}
