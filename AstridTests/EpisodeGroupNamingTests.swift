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
          {"content_id":"e1","type":"episode","title":"The Crossing","series_id":"show","season_number":1,"episode_number":2},
          {"content_id":"e2","type":"episode","title":"A New Day","series_id":"show","season_number":2,"episode_number":1}
        ]
        """.utf8))
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let named = await client.namingEpisodeGroups(in: cards, scope: scope, libraryID: "library")
        let payload = named.map { WebFeatureMapper.card($0) }
        #expect(payload.map(\.episodeLabel) == ["Series 1 Episode 2", "Season 2 Episode 1"])
        #expect(payload.first?.subtitle == "Series 1 Episode 2 · The Crossing")
        #expect(payload.map(\.seasonNumber) == [1, 2])
        #expect(payload.map(\.id) == ["e1", "e2"])
        let requests = SiloStubRegistry.shared.captured(host: host)
        let request = try #require(requests.first)
        #expect(requests.count == 1)
        #expect(request.url.path == "/silo/api/v2/catalog/series/show/seasons")
        #expect(request.url.query == "include_artwork=false&library_id=library")
        #expect(request.header("X-Profile-Id") == "p1")
    }
}
