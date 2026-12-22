//
//  TitleDetailBatchEpisodeTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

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
        let membershipReads = await client.membershipReads
        let expectedPairs = Set([
            "true-episode:show-s01e01", "false-episode:show-s01e01",
            "true-episode:show-s01e02", "false-episode:show-s01e02",
            "true-episode:show-s01e03", "false-episode:show-s01e03"
        ])
        #expect(Set(membershipReads.map { "\($0.0)-\($0.1)" }) == expectedPairs)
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
    func failedCapabilityReadIsRetriedOnALaterRefresh() async {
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
        let initialMembershipReads = await client.membershipReads.count
        #expect(initialMembershipReads == 6)

        await client.recoverCapabilities()
        await detail.refreshPlaybackState()

        #expect(await client.capabilityReads == 2)
        #expect(await client.batchRequests.count == 1)
        #expect(await client.membershipReads.count == initialMembershipReads)
        #expect(detail.episodeFavorites["episode:show-s01e01"] == true)
    }

    @Test
    func cancelledCapabilityReadDoesNotFallBackOrCacheFailure() async {
        let client = BatchTitleClient(
            capabilities: SearchCapabilities(
                allowed: true, state: "available", videoWithEpisodesScope: false,
                peopleMediaScope: false, itemsBatch: true),
            states: [
                "episode:show-s01e01": .init(favorite: true, watchlist: false)
            ],
            capabilitiesError: SiloAPIError.network(URLError(.cancelled))
        )
        let detail = model(client)

        await detail.load()
        #expect(await client.batchRequests.isEmpty)
        #expect(await client.membershipReads.isEmpty)
        #expect(detail.episodeFavorites.isEmpty)

        await client.recoverCapabilities()
        await detail.refreshPlaybackState()
        #expect(await client.capabilityReads == 2)
        #expect(await client.batchRequests.count == 1)
        #expect(detail.episodeFavorites["episode:show-s01e01"] == true)
    }

    @Test
    func failedBatchIDsFallBackIndividuallyWithoutDroppingSuccessfulCards() async {
        let client = BatchTitleClient(
            capabilities: SearchCapabilities(
                allowed: true, state: "available", videoWithEpisodesScope: false,
                peopleMediaScope: false, itemsBatch: true),
            states: [
                "episode:show-s01e01": .init(favorite: true, watchlist: false),
                "episode:show-s01e02": .init(favorite: false, watchlist: true),
                "episode:show-s01e03": .init(favorite: true, watchlist: true)
            ],
            failedBatchIDs: ["episode:show-s01e02"]
        )
        let detail = model(client)

        await detail.load()

        #expect(await client.batchRequests == [[
            "episode:show-s01e01",
            "episode:show-s01e02",
            "episode:show-s01e03"
        ]])
        let reads = await client.membershipReads
        #expect(reads.count == 2)
        #expect(Set(reads.map(\.1)) == ["episode:show-s01e02"])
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

    /// A confirmed episode action that completes while a batch read is in
    /// flight survives the older answer instead of being reverted.
    @Test
    func aConfirmedEpisodeActionDuringAnInFlightBatchIsNotReverted() async {
        let client = BatchTitleClient(
            capabilities: SearchCapabilities(
                allowed: true, state: "available", videoWithEpisodesScope: false,
                peopleMediaScope: false, itemsBatch: true),
            states: [
                "episode:show-s01e01": .init(favorite: false, watchlist: false),
                "episode:show-s01e02": .init(favorite: false, watchlist: false),
                "episode:show-s01e03": .init(favorite: false, watchlist: false)
            ]
        )
        await client.holdBatch()
        let detail = model(client)
        let loadTask = Task { await detail.load() }
        await client.waitForBatchRequest()
        await detail.setEpisodeFavorite("episode:show-s01e01", favorite: true)
        await detail.setEpisodeWatchlist("episode:show-s01e01", inWatchlist: true)
        await client.releaseBatch()
        await loadTask.value

        #expect(detail.episodeFavorites["episode:show-s01e01"] == true)
        #expect(detail.episodeWatchlist["episode:show-s01e01"] == true)
        #expect(detail.episodeFavorites["episode:show-s01e02"] == false)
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

@MainActor
struct WebCatalogCardBatchFieldTests {
    @Test
    func webCatalogCardCarriesThePlayableEpisodeTarget() throws {
        let data = Data(#"""
        {"content_id": "series:show", "type": "series", "title": "Show",
         "play_content_id": "episode:show-s01e02", "genres": [], "status": "matched",
         "user_state": {"played": false, "is_favorite": true, "in_watchlist": false,
                        "not_interested": false}}
        """#.utf8)
        let card = try JSONDecoder().decode(CatalogCard.self, from: data)
        let mapped = WebFeatureMapper.card(card)
        #expect(mapped.playContentID == "episode:show-s01e02")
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
    private let failedBatchIDs: Set<String>
    private var capabilitiesError: Error?
    private var holdsBatch = false
    private var batchGate: CheckedContinuation<Void, Never>?
    private var batchGateReached: CheckedContinuation<Void, Never>?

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
        failedBatchIDs: Set<String> = [],
        capabilitiesError: Error? = nil
    ) {
        self.capabilities = capabilities
        self.states = states
        self.missing = missing
        self.failedBatchIDs = failedBatchIDs
        self.capabilitiesError = capabilitiesError
    }

    func recoverCapabilities() {
        capabilitiesError = nil
    }

    func holdBatch() {
        holdsBatch = true
    }

    func waitForBatchRequest() async {
        if batchGate != nil { return }
        await withCheckedContinuation { batchGateReached = $0 }
    }

    func releaseBatch() {
        batchGate?.resume()
        batchGate = nil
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
        if holdsBatch {
            await withCheckedContinuation { continuation in
                batchGate = continuation
                batchGateReached?.resume()
                batchGateReached = nil
            }
        }
        // Return cards in reverse order to prove the model keys by id rather
        // than by position; the server's own order is covered by the wire test.
        var cards: [CatalogCard] = []
        var missingIDs: [String] = []
        var failedIDs: [String] = []
        for id in ids.reversed() {
            if failedBatchIDs.contains(id) {
                failedIDs.append(id)
                continue
            }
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
        return CatalogItemsBatchResult(items: cards, missingIDs: missingIDs, failedIDs: failedIDs)
    }

    func personalListMembership(
        favorites: Bool, itemID: String, _ scope: ProfileScope
    ) async throws -> Bool {
        membershipReads.append((favorites, itemID))
        guard let state = states[itemID] else { return false }
        return favorites ? state.favorite : state.watchlist
    }
}
