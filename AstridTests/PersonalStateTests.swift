//
//  PersonalStateTests.swift
//  AstridTests
//
//  Ratings, Not Interested and history removal on the wire.
//

@testable import Astrid
import Foundation
import Testing

struct PersonalStateTests {
    private func requests(
        _ responses: [SiloStubResponse], _ body: (HomeClient, ProfileScope) async throws -> Void
    ) async throws -> [SiloCapturedRequest] {
        let host = "personal-\(UUID().uuidString.lowercased()).test"
        SiloStubRegistry.shared.register(host, responses)
        defer { SiloStubRegistry.shared.remove(host: host) }
        let scope = ProfileScope(
            baseURL: try #require(URL(string: "http://\(host):8090")), accessToken: "token",
            profileID: "p", profileToken: nil)
        try await body(HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics()), scope)
        return SiloStubRegistry.shared.captured(host: host)
    }

    @Test
    func eachActionIsTheDocumentedWrite() async throws {
        let sent = try await requests([.noContent]) { client, scope in
            try await client.setRating(7, itemID: "movie:1", scope)
            try await client.setRating(nil, itemID: "movie:1", scope)
            try await client.setNotInterested(true, itemID: "movie:1", scope)
            try await client.setNotInterested(false, itemID: "movie:1", scope)
            try await client.removeFromHistory(itemID: "episode:1", wholeShow: true, scope)
        }
        #expect(sent.map { "\($0.method) \($0.url.path)" } == [
            "PUT /api/v2/ratings/movie:1", "DELETE /api/v2/ratings/movie:1",
            "PUT /api/v2/not-interested/movie:1", "DELETE /api/v2/not-interested/movie:1",
            "POST /api/v2/history/remove"
        ])
        #expect(sent.first?.bodyJSON?["rating"] as? Int == 7)
        let target = (sent.last?.bodyJSON?["targets"] as? [[String: String]])?.first
        #expect(target == ["content_id": "episode:1", "scope": "show"])
    }

    @Test
    func aLibraryChoiceIsAPartialEditWhereNullInherits() async throws {
        let sent = try await requests([.noContent, .json(200, #"""
        {"items":[{"profile_id":"p","library_id":"3","show_forced_subtitles":true,"updated_at":"2026-01-01T00:00:00.000Z"}]}
        """#)]) { client, scope in
            try await client.updateLibraryPlaybackPreference(
                libraryID: "3", changes: ["audio_language": .null, "subtitle_mode": .string("always")], scope)
            let saved = try await client.libraryPlaybackPreferences(scope)
            #expect(saved == [LibraryPlaybackPreference(libraryID: "3", showForcedSubtitles: true)])
        }
        #expect(sent.first?.method == "PATCH")
        #expect(sent.first?.url.path == "/api/v2/library-playback-prefs/3")
        let body = try JSONDecoder().decode([String: WebJSON].self, from: #require(sent.first?.body))
        #expect(body == ["audio_language": .null, "subtitle_mode": .string("always")])
    }

    /// Repeating a removal could take a viewing made in between.
    @Test
    func aFailedHistoryRemovalIsSentOnce() async throws {
        let sent = try await requests([SiloStubResponse(status: 503)]) { client, scope in
            await #expect(throws: SiloAPIError.self) {
                try await client.removeFromHistory(itemID: "movie:1", wholeShow: false, scope)
            }
        }
        #expect(sent.count == 1)
    }

    @Test
    func aServerWithoutTheFeatureOffersNeither() async throws {
        _ = try await requests([SiloStubResponse(status: 404)]) { client, scope in
            #expect(await client.personalStateSupport(scope) == PersonalStateSupport(ratings: false, notInterested: false))
        }
        _ = try await requests([.json(200, #"{"state":"available","allowed":true}"#)]) { client, scope in
            #expect(await client.personalStateSupport(scope) == PersonalStateSupport(ratings: true, notInterested: true))
        }
    }

    @Test
    func aTitleCarriesTheProfilesOpinion() throws {
        let detail = try JSONDecoder().decode(TitleDetail.self, from: Data(#"""
        {"content_id":"movie:1","type":"movie","title":"Heat","user_rating":7,
         "user_state":{"played":true,"is_favorite":false,"in_watchlist":false,"not_interested":true}}
        """#.utf8))
        #expect(detail.userRating == 7)
        #expect(detail.viewerState.isNotInterested)
    }
}
