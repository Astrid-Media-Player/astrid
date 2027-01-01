//
//  PeopleSearchTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

struct PeopleSearchTests {
    @Test(arguments: ["PENÉLOPE CRÚZ", "Penelope Cruz", "Penelpoe Cruz", "Penél Cr", "Penélope Cruz"])
    func peopleSearchSendsTheQueryAndActingProfileUnchanged(query: String) async throws {
        let host = SiloStubHost([.json(200, #"{"items":[{"id":"7","name":"Penélope Cruz"}]}"#)])
        defer { host.tearDown() }
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-viewer", profileToken: "pvt")
        let client = HomeClient(session: SiloStubProtocol.session())
        let people = try await client.searchPeople(scope, query: query, mediaScope: "movie", limit: 20)

        let request = try #require(host.captured.first)
        let components = try #require(URLComponents(url: request.url, resolvingAgainstBaseURL: false))
        let parameters = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
        #expect(request.method == "GET")
        #expect(components.path == "/api/v2/catalog/people")
        #expect(parameters == ["q": query, "media_scope": "movie", "limit": "20"])
        #expect(request.header("Authorization") == "Bearer token")
        #expect(request.header("X-Profile-Id") == "p-viewer")
        #expect(request.header("X-Profile-Token") == "pvt")
        #expect(people.map(\.name) == ["Penélope Cruz"])
    }

    @MainActor
    @Test
    func peopleKeepTheServersRankingForANonLiteralQuery() async {
        let client = SearchStub()
        client.titles = client.more
        client.people = [
            PersonSummary(id: "7", name: "Penélope Cruz", photoURL: nil),
            PersonSummary(id: "3", name: "Alicia Penélope Cruz", photoURL: nil)
        ]
        let host = SiloStubHost([])
        defer { host.tearDown() }
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "token", profileID: "p-viewer", profileToken: nil)
        let search = SearchModel(client: client, scope: { scope }, posterWidth: { nil })

        await search.search(query: "Penelpoe Cruz", scope: .movie)

        #expect(search.loading == .loaded)
        #expect(client.peopleQueries == ["Penelpoe Cruz"])
        #expect(client.peopleScopes == ["movie"])
        #expect(client.peopleLimits == [20])
        #expect(search.people.map(\.id) == ["7", "3"])
    }
}
