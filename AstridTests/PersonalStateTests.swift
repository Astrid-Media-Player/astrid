//
//  PersonalStateTests.swift
//  AstridTests
//
//  Ratings, Not Interested and history removal on the wire.
//

@testable import Astrid
import Foundation
import SwiftData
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
            try await client.removeFromHistory(itemIDs: ["episode:1"], wholeShow: true, scope)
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

    @Test
    func mediaRequestsUseTheDocumentedCalls() async throws {
        let sent = try await requests([
            .json(200, #"""
            {"page":1,"total_pages":1,"total_results":1,"results":[{"media_type":"movie","tmdb_id":949,"title":"Heat",
             "year":1995,"availability":"missing","in_watchlist":false,
             "request":{"requestable":true,"following":false,"requested_by_viewer":false}}]}
            """#),
            .noContent, .noContent
        ]) { client, scope in
            let found = try #require(try await client.searchRequests("heat & co", scope).first)
            #expect(found.request.requestable)
            #expect(found.libraryContentID == nil)
            try await client.createRequest(
                mediaType: found.mediaType, tmdbID: found.tmdbID, title: found.title, year: found.year, scope)
            try await client.cancelRequest(id: "r-1", scope)
        }
        #expect(sent.first?.url.query()?.contains("q=heat%20%26%20co") == true)
        #expect(sent[1].bodyJSON?["tmdb_id"] as? Int == 949)
        #expect(sent[2].url.path == "/api/v2/requests/r-1/cancel")
    }

    @Test
    func readingTheInboxStopsAtWhatWasShown() async throws {
        let sent = try await requests([.json(200, #"""
        {"items":[{"id":"n","type":"request.approved","profile_id":"p","reason_flags":{},
          "created_at":"2026-01-02T03:04:05.678Z","read_at":null}],"read_cutoff":"cut"}
        """#), .noContent]) { client, scope in
            let inbox = try await client.inbox(scope)
            #expect(inbox.items.first?.readAt == nil)
            try await client.markInboxRead(through: inbox.readCutoff, scope)
        }
        #expect(sent.last?.bodyJSON as? [String: String] == ["through": "cut"])
    }

    /// Repeating a removal could take a viewing made in between.
    @Test
    func aFailedHistoryRemovalIsSentOnce() async throws {
        let sent = try await requests([SiloStubResponse(status: 503)]) { client, scope in
            await #expect(throws: SiloAPIError.self) {
                try await client.removeFromHistory(itemIDs: ["movie:1"], wholeShow: false, scope)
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

    @MainActor
    @Test
    func ratingActionsReportOnlyTheirOwnOutcome() async throws {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        let host = "rating-\(UUID().uuidString.lowercased()).test"
        let refusal = SiloStubResponse(status: 403)
        SiloStubRegistry.shared.register(host, [.noContent, refusal, .noContent, refusal])
        defer { SiloStubRegistry.shared.remove(host: host) }
        let scope = ProfileScope(
            baseURL: try #require(URL(string: "http://\(host):8090")), accessToken: "token",
            profileID: "p-owner", profileToken: nil)
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let model = TitleDetailModel(
            client: client, itemID: "movie:heat", scope: { scope },
            artworkWidths: { .init(poster: nil, backdrop: nil) })
        model.detail = try JSONDecoder().decode(
            TitleDetail.self, from: Data(#"{"content_id":"movie:heat","type":"movie","title":"Heat"}"#.utf8))
        controller.titleModels[model.itemID] = model

        let rate: [String: WebJSON] = ["itemID": .string(model.itemID), "type": .string("rating"), "value": .number(9)]
        let remove = rate.merging(["value": .null]) { _, new in new }

        let saved = try await controller.handleTitleActions(rate)
        #expect(saved.detail?.viewerState.rating == 9)
        #expect(saved.toast == WebToast(kind: "ratingSaved", message: "You rated “Heat” 4.5 out of 5."))
        #expect(controller.titleState(model).toast == nil)

        try #require(model.beginTitleAction())
        let busySave = try await controller.handleTitleActions(rate)
        let busyRemoval = try await controller.handleTitleActions(remove)
        #expect(busySave.toast == WebToast(
            kind: "failed", message: "Could not save your rating for “Heat”.",
            detail: "Wait for the other change to finish, then try again."))
        #expect(busyRemoval.toast == WebToast(
            kind: "failed", message: "Could not remove your rating for “Heat”.",
            detail: "Wait for the other change to finish, then try again."))
        #expect(busyRemoval.detail?.viewerState.rating == 9)
        #expect(SiloStubRegistry.shared.captured(host: host).count == 1)
        #expect(model.isApplyingAction)
        model.endTitleAction()

        let refusedRemoval = try await controller.handleTitleActions(remove)
        #expect(refusedRemoval.detail?.viewerState.rating == 9)
        #expect(refusedRemoval.toast?.kind == "failed")
        #expect(refusedRemoval.toast?.message == "Could not remove your rating for “Heat”.")
        #expect(refusedRemoval.toast?.detail?.isEmpty == false)

        let removed = try await controller.handleTitleActions(remove)
        #expect(removed.detail?.viewerState.rating == nil)
        #expect(removed.toast == WebToast(kind: "ratingRemoved", message: "Removed your rating for “Heat”."))

        let refusedSave = try await controller.handleTitleActions(rate)
        #expect(refusedSave.detail?.viewerState.rating == nil)
        #expect(refusedSave.toast?.kind == "failed")
        #expect(refusedSave.toast?.message == "Could not save your rating for “Heat”.")
        #expect(refusedSave.toast?.detail?.isEmpty == false)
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
