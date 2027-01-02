//
//  PersonalListEpisodeTitleTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// An episode on the Favourites and Watchlist pages names its show and itself.
///
/// Silo servers before silo-server#5415 send these episodes with only their own
/// title. The cards below are the two shapes, as `CatalogItem` describes them.
@MainActor
struct PersonalListEpisodeTitleTests {
    private nonisolated static let bareEpisode = #"""
    {"content_id": "episode:severance-s01e02", "type": "episode", "title": "Half Loop",
     "year": 2022, "genres": ["Drama"], "status": ""}
    """#
    private nonisolated static let fullEpisode = #"""
    {"content_id": "episode:severance-s01e02", "type": "episode", "title": "Half Loop",
     "series_id": "series:severance", "series_title": "Severance", "season_number": 1,
     "episode_number": 2, "year": 2022, "genres": ["Drama"], "status": ""}
    """#
    private nonisolated static let detail = #"""
    {"content_id": "episode:severance-s01e02", "type": "episode", "title": "Half Loop",
     "series_id": "series:severance", "series_title": "Severance", "season_number": 1,
     "episode_number": 2, "genres": [], "status": ""}
    """#
    /// Silo names group 1 "Series 2" here, so a bare "S1" would be wrong.
    private nonisolated static let groups = SiloStubResponse.json(200, #"""
    {"items": [{"content_id": "season:1", "season_number": 1, "title": "Series 2", "episode_count": 9}]}
    """#)
    private nonisolated static let film = #"""
    {"content_id": "movie:heat-1995", "type": "movie", "title": "Heat", "year": 1995, "genres": [], "status": "matched"}
    """#
    private nonisolated static let series = #"""
    {"content_id": "series:severance", "type": "series", "title": "Severance", "year": 2022,
     "genres": [], "status": "matched"}
    """#
    private nonisolated static let refusal = SiloStubResponse.problem(
        404, #"{"type":"about:blank","title":"Not Found","status":404,"code":"not_found"}"#)

    private static func page(_ items: [String], next: String? = nil) -> SiloStubResponse {
        let cursor = next.map { #""next_cursor": "\#($0)", "has_more": true"# } ?? #""has_more": false"#
        return .json(200, #"{"items": [\#(items.joined(separator: ","))], "page": {\#(cursor)}}"#)
    }

    private func grid(_ host: SiloStubHost, _ kind: BrowseKind) -> BrowseGridModel {
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        return BrowseGridModel(
            client: HomeClient(session: SiloStubProtocol.session()), kind: kind,
            scope: { scope }, posterWidth: { nil })
    }

    private func expectNamed(_ card: CatalogCard, _ kind: BrowseKind) throws {
        #expect(card.title == "Half Loop")
        #expect(card.seriesTitle == "Severance")
        #expect(card.seriesID == "series:severance")
        #expect(card.year == 2022, "the list's own facts are kept")
        #expect(kind == .favorites ? card.userState?.isFavorite == true : card.isInWatchlist)

        let data = try JSONEncoder().encode(WebFeatureMapper.card(card))
        let sent = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(sent["title"] as? String == "Half Loop")
        #expect(sent["seriesTitle"] as? String == "Severance")
        #expect(sent["seriesID"] as? String == "series:severance")
        #expect(sent["seasonNumber"] as? Int == 1)
        #expect(sent["episodeNumber"] as? Int == 2)
        #expect(sent["headline"] as? String == "Severance")
        #expect(sent["subtitle"] as? String == "Series 2 Episode 2 · Half Loop")
        #expect(sent["compactSubtitle"] as? String == "E2 · Half Loop")
    }

    @Test(arguments: [BrowseKind.favorites, .watchlist])
    func anEpisodeSentWithoutItsShowIsCompleted(kind: BrowseKind) async throws {
        let host = SiloStubHost([Self.page([Self.film, Self.bareEpisode, Self.series]), .json(200, Self.detail), Self.groups])
        defer { host.tearDown() }
        let model = grid(host, kind)

        await model.load()

        #expect(model.items.map(\.id) == ["movie:heat-1995", "episode:severance-s01e02", "series:severance"])
        try expectNamed(model.items[1], kind)
        #expect(model.items[0].headline == "Heat")
        #expect(model.items[0].subtitle == "1995")
        #expect(model.items[2].headline == "Severance")
        #expect(model.items[2].subtitle == "2022")
        #expect(host.captured.map(\.url.path) == [
            kind == .favorites ? "/api/v2/favorites" : "/api/v2/watchlist",
            "/api/v2/catalog/items/episode:severance-s01e02",
            "/api/v2/catalog/series/series:severance/seasons"
        ], "only the episode without a show is read again")
    }

    @Test(arguments: [BrowseKind.favorites, .watchlist])
    func aCompleteEpisodeIsNotReadAgain(kind: BrowseKind) async throws {
        let host = SiloStubHost([Self.page([Self.fullEpisode]), Self.groups])
        defer { host.tearDown() }
        let model = grid(host, kind)

        await model.load()

        try expectNamed(try #require(model.items.first), kind)
        #expect(host.captured.count == 2, "the list and its group names")
    }

    /// A restart and a live update both read the list afresh into a new model.
    @Test(arguments: [BrowseKind.favorites, .watchlist])
    func theShowSurvivesALaterPageAndAFreshRead(kind: BrowseKind) async throws {
        let first = Self.page([Self.film], next: "c2")
        let second = Self.page([Self.bareEpisode])
        let detail = SiloStubResponse.json(200, Self.detail)
        let host = SiloStubHost([first, second, detail, Self.groups, first, second, detail, Self.groups])
        defer { host.tearDown() }
        let model = grid(host, kind)
        await model.load()
        await model.loadMoreIfNeeded()
        try expectNamed(try #require(model.items.last), kind)

        let fresh = try #require(await model.reread())

        #expect(fresh.items.count == 2)
        try expectNamed(try #require(fresh.items.last), kind)
    }

    @Test(arguments: [BrowseKind.favorites, .watchlist])
    func anUnknownShowKeepsTheListAndNamesTheEpisodeOnce(kind: BrowseKind) async throws {
        let host = SiloStubHost([Self.page([Self.bareEpisode, Self.film]), Self.refusal])
        defer { host.tearDown() }
        let model = grid(host, kind)

        await model.load()

        #expect(model.loading == .loaded)
        #expect(model.items.count == 2)
        let sent = WebFeatureMapper.card(try #require(model.items.first))
        #expect(sent.headline == "Half Loop")
        #expect(sent.subtitle == nil)
        #expect(sent.seriesTitle == nil)
    }

    @Test
    func anUnreachableServerIsNotAskedForEveryEpisode() async throws {
        let episodes = (1...20).map {
            #"{"content_id": "episode:\#($0)", "type": "episode", "title": "Part \#($0)", "genres": [], "status": ""}"#
        }
        let host = SiloStubHost([Self.page(episodes), SiloStubResponse(transportError: URLError(.timedOut))])
        defer { host.tearDown() }
        let model = grid(host, .favorites)

        await model.load()

        #expect(model.items.count == 20)
        #expect(host.captured.count <= 7, "the list, then one group of reads")
    }

    /// A detail read that never finishes must not hold back the list.
    @Test
    func aStalledReadStillShowsTheList() async throws {
        let stall = SiloStubInterruption()
        defer { stall.drop() }
        var stalled = SiloStubResponse.json(200, Self.detail)
        stalled.interruption = stall
        let host = SiloStubHost([stalled])
        defer { host.tearDown() }
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        let bare = #"{"items": [\#(Self.bareEpisode), \#(Self.film)], "page": {"next_cursor": "c2"}}"#
        let page = try JSONDecoder().decode(BrowsePage.self, from: Data(bare.utf8))
        let clock = ContinuousClock()
        let started = clock.now

        let shown = try await HomeClient(session: SiloStubProtocol.session())
            .completingEpisodes(in: page, scope: scope, budget: .milliseconds(100))

        #expect(shown == page)
        #expect(started.duration(to: clock.now) < .seconds(10), "far below the request timeout")
    }
}
