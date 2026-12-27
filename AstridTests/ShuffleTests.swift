//
//  ShuffleTests.swift
//  AstridTests
//

@testable import Astrid
import Foundation
import Testing

struct ShuffleTests {
    private func shuffle(_ current: String, _ next: String) -> SiloStubResponse {
        .json(200, #"""
        {"id":"s1","scope":{"kind":"library","id":"1","title":"Films"},
         "current":{"content_id":"\#(current)","type":"movie","title":"A"},
         "next":{"content_id":"\#(next)","type":"movie","title":"B"}}
        """#)
    }

    @Test
    func siloPicksEachItemAndIsToldWhatFinished() async throws {
        let host = "shuffle-\(UUID().uuidString.lowercased()).test"
        SiloStubRegistry.shared.register(host, [shuffle("a", "b"), shuffle("b", "c")])
        defer { SiloStubRegistry.shared.remove(host: host) }
        let scope = ProfileScope(
            baseURL: try #require(URL(string: "http://\(host):8090")), accessToken: "token",
            profileID: "p", profileToken: nil)
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        let first = try await client.createShuffle(kind: .library, id: "1", scope)
        #expect(first.queue == ["a", "b"])
        let second = try await client.advanceShuffle(first, scope)
        #expect(second.queue == ["b", "c"])

        let sent = SiloStubRegistry.shared.captured(host: host)
        #expect(sent.map(\.url.path) == ["/api/v2/shuffles", "/api/v2/shuffles/s1/advance"])
        #expect(sent.first?.bodyJSON?["scope"] as? [String: String] == ["kind": "library", "id": "1"])
        #expect(sent.last?.bodyJSON?["from_content_id"] as? String == "a")
    }

    @Test
    func aSinglePlayableItemDoesNotQueueItself() {
        #expect(Shuffle(id: "s", currentID: "a", nextID: "a").queue == ["a"])
    }

    @Test
    func trailersOpenOnlyOnKnownSites() throws {
        let detail = try JSONDecoder().decode(TitleDetail.self, from: Data(#"""
        {"content_id":"m","type":"movie","title":"Heat",
         "extras":[{"content_id":"x1","kind":"featurette","title":"Making of","duration_seconds":600},{"title":"No id"}],
         "videos":[{"name":"Trailer","site":"YouTube","site_key":"ab_C-1","is_official":true,"kind":"Trailer"},
                   {"name":"Odd","site":"YouTube","site_key":"x&list=1","kind":"Clip"},
                   {"name":"Other","site":"Example","site_key":"1","kind":"Clip"}]}
        """#.utf8))
        #expect(detail.extras.map(\.id) == ["x1"])
        #expect(detail.trailers.map { $0.url?.absoluteString } == ["https://www.youtube.com/watch?v=ab_C-1"])
    }

    @Test
    func hiddenRatingsAreNotOfferedAsSorts() {
        let fields = CollectionRuleVocabulary.sorts(includePersonalized: false, ratingSources: ["imdb"]).map(\.field)
        #expect(fields.contains("rating_imdb"))
        #expect(!fields.contains("rating_rt_critic"))
        #expect(fields.contains("runtime"))
        #expect(CollectionRuleVocabulary.sorts(includePersonalized: false).map(\.field).contains("rating_rt_critic"))
    }
}
