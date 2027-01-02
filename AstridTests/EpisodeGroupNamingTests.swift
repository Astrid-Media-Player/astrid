//
//  EpisodeGroupNamingTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

struct EpisodeGroupNamingTests {
    @Test(arguments: ["Season 1", "Series 1", "Volume Two", "Part III", "The Lost Voyages", "特別編"])
    func explicitNameKeepsItsWording(title: String) {
        #expect(EpisodeGroupNaming.label(title: "  \(title)\n", number: 1) == title)
    }

    @Test(arguments: [nil, "", " \n\t", "\u{200B}", "—"] as [String?])
    func unusableNameFallsBackToNumber(title: String?) {
        #expect(EpisodeGroupNaming.label(title: title, number: 2) == "Season 2")
    }

    @Test
    func specialsKeepAnExplicitNameOrUseTheLocalisedFallback() {
        #expect(EpisodeGroupNaming.label(title: "Christmas Specials", number: 0) == "Christmas Specials")
        #expect(EpisodeGroupNaming.label(number: 0) == "Specials")
        #expect(EpisodeGroupNaming.label(number: 13, isSpecials: true) == "Specials")
    }

    @Test
    func missingOrInvalidNumberDoesNotInventAGroup() {
        #expect(EpisodeGroupNaming.label(number: nil) == nil)
        #expect(EpisodeGroupNaming.label(number: -1) == nil)
        #expect(EpisodeGroupNaming.label(title: "The Lost Voyages", number: nil) == "The Lost Voyages")
    }

    struct CompactCase: Sendable {
        let title: String?
        let number: Int?
        var isSpecials = false
        var episode: Int? = 2
        let code: String?
    }

    /// The short code never contradicts the name the full label shows.
    @Test(arguments: [
        CompactCase(title: nil, number: 4, code: "S4 E2"),
        CompactCase(title: " \n", number: 4, code: "S4 E2"),
        CompactCase(title: "Season 4", number: 4, code: "S4 E2"),
        CompactCase(title: "Series 04: The Return", number: 4, code: "S4 E2"),
        CompactCase(title: "الموسم ٤", number: 4, code: "S4 E2"),
        CompactCase(title: "2024", number: 2024, code: "S2024 E2"),
        CompactCase(title: "Series 1", number: 2, code: "E2"),
        CompactCase(title: "Season 12", number: 1, code: "E2"),
        CompactCase(title: "The Final Season", number: 5, code: "E2"),
        CompactCase(title: "Season 99999999999999999999999", number: 9, code: "E2"),
        CompactCase(title: nil, number: 0, code: "S0 E2"),
        CompactCase(title: "Christmas Specials", number: 0, code: "S0 E2"),
        CompactCase(title: nil, number: 13, isSpecials: true, code: "E2"),
        CompactCase(title: nil, number: nil, code: "E2"),
        CompactCase(title: nil, number: -1, code: "E2"),
        CompactCase(title: nil, number: 4, episode: nil, code: "S4"),
        CompactCase(title: "The Final Season", number: 5, episode: nil, code: nil),
        CompactCase(title: nil, number: nil, episode: nil, code: nil)
    ])
    func compactCodeAgreesWithTheName(expected: CompactCase) {
        #expect(EpisodeGroupNaming.compactLabel(
            title: expected.title, number: expected.number, isSpecials: expected.isSpecials,
            episode: expected.episode) == expected.code)
    }

    @Test
    func missingNullAndMalformedSeasonTitlesUseTheSameFallback() throws {
        let data = Data("""
        {"items":[
          {"content_id":"missing","season_number":1},
          {"content_id":"null","season_number":2,"title":null},
          {"content_id":"invalid","season_number":3,"title":3},
          {"content_id":"specials","season_number":4,"is_specials":true},
          {"content_id":"unknown"}
        ]}
        """.utf8)
        let list = try JSONDecoder().decode(SeasonList.self, from: data)
        #expect(list.items.map(\.label) == ["Season 1", "Season 2", "Season 3", "Specials", "Episodes"])
        #expect(list.items.map(\.seasonNumber) == [1, 2, 3, 4, 0])
    }

    @Test
    func includedRowsShareGroupLookupsWithinEachLibraryScope() async throws {
        let card = """
        {"content_id":"e1","type":"episode","title":"The Crossing",
         "series_id":"show","season_number":1,"episode_number":2}
        """
        let host = SiloStubHost([
            .json(200, """
            {"sections":[{"id":"a"},{"id":"b"},{"id":"c"},{"id":"d"}],"included_sections":[
              {"id":"b","library_id":"one","items":[\(card)]},
              {"id":"a","library_id":"one","items":[\(card)]},
              {"id":"c","library_id":"two","items":[\(card)]},
              {"id":"d","items":[\(card)]}
            ]}
            """),
            .json(200, """
            {"items":[{"content_id":"group-1","season_number":1,"title":"Series 1","episode_count":2}]}
            """)
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-viewer", profileToken: nil)

        let layout = try await client.layout(scope, includeCards: 4, itemLimit: 10, posterWidth: nil)

        #expect(layout.orderedRows.map(\.id) == ["a", "b", "c", "d"])
        #expect(layout.orderedRows.compactMap { $0.items.first?.episodeLabel } ==
            Array(repeating: "Series 1 Episode 2", count: 4))
        let requests = host.captured.dropFirst()
        #expect(requests.count == 3)
        #expect(requests.allSatisfy { $0.url.path == "/api/v2/catalog/series/show/seasons" })
        #expect(Set(requests.compactMap { $0.url.query }) == [
            "include_artwork=false", "include_artwork=false&library_id=one", "include_artwork=false&library_id=two"
        ])
    }

    @Test
    @MainActor
    func episodeCardsJoinGroupingMetadataBeforeCrossingTheBridge() async throws {
        let host = "episode-groups-\(UUID().uuidString.lowercased()).test"
        let base = try #require(URL(string: "https://\(host)/silo"))
        let scope = ProfileScope(baseURL: base, accessToken: "token", profileID: "p1", profileToken: nil)
        SiloStubRegistry.shared.register(host, [.json(200, """
        {"items":[{"content_id":"group-1","season_number":1,"title":"Series 1","episode_count":2}]}
        """)])
        defer { SiloStubRegistry.shared.remove(host: host) }
        let cards = try JSONDecoder().decode([CatalogCard].self, from: Data("""
        [
          {"content_id":"e1","type":"episode","title":"The Crossing","series_title":"Show",
           "series_id":"show","season_number":1,"episode_number":2},
          {"content_id":"e2","type":"episode","title":"A New Day","series_id":"show","season_number":2,"episode_number":1}
        ]
        """.utf8))
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let named = await client.namingEpisodeGroups(in: cards, scope: scope, libraryID: "library")
        let payload = named.map { WebFeatureMapper.card($0) }
        #expect(payload.map(\.episodeLabel) == ["Series 1 Episode 2", "Season 2 Episode 1"])
        #expect(payload.first?.subtitle == "Series 1 Episode 2 · The Crossing")
        #expect(payload.map(\.compactSubtitle) == ["S1 E2 · The Crossing", "S2 E1"])
        #expect(payload.map(\.seasonNumber) == [1, 2])
        #expect(payload.map(\.id) == ["e1", "e2"])
        let requests = SiloStubRegistry.shared.captured(host: host)
        let request = try #require(requests.first)
        #expect(requests.count == 1)
        #expect(request.url.path == "/silo/api/v2/catalog/series/show/seasons")
        #expect(request.url.query == "include_artwork=false&library_id=library")
        #expect(request.header("X-Profile-Id") == "p1")
    }

    /// Every page that lists episodes reads the same names, so a card reads the
    /// same on each. A name that cannot be read leaves the page as it was.
    @Test(arguments: ["Series 1", nil])
    func collectionAndLibraryPagesReadTheGroupName(name: String?) async throws {
        let episode = """
        {"content_id":"e1","type":"episode","title":"The Crossing","series_title":"Show",
         "series_id":"show","season_number":2,"episode_number":3}
        """
        let page = SiloStubResponse.json(200, #"{"items":[\#(episode)],"total":1,"page":{}}"#)
        let rows = SiloStubResponse.json(200, """
        {"sections":[{"id":"r","section_type":"x","title":"Row","items":[\(episode)]}]}
        """)
        let groups = name.map {
            SiloStubResponse.json(200, """
            {"items":[{"content_id":"g","season_number":2,"title":"\($0)","episode_count":3}]}
            """)
        } ?? SiloStubResponse(status: 500)
        let host = SiloStubHost([page, groups, page, groups, rows, groups])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p1", profileToken: nil)

        let collection = try await client.catalogItems(
            CollectionCatalogQuery(source: "user", collectionID: "c1", cursor: nil, limit: 20, posterWidth: nil), scope)
        let grid = try await client.catalogPage(
            LibraryCatalogPageRequest(
                source: .collection(collectionID: "c1", source: "library"), limit: 20), scope)
        let library = try await client.librarySections(libraryID: "lib", scope, itemLimit: 20, posterWidth: nil)

        let cards = collection.items + grid.items + library.flatMap(\.items)
        #expect(cards.map(\.compactSubtitle) == Array(
            repeating: name == nil ? "S2 E3 · The Crossing" : "E3 · The Crossing", count: 3))
        #expect(cards.map(\.episodeLabel) == Array(
            repeating: name == nil ? "Season 2 Episode 3" : "Series 1 Episode 3", count: 3))
        #expect(host.captured.last?.url.query == "include_artwork=false&library_id=lib")
    }
}
