//
//  MetadataEditTests.swift
//  Astrid
//
//  The metadata editor: the documented curation routes, the partial edit body
//  the builder sends, and the model's answers for saving, refreshing and match
//  repair.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Metadata editor")
struct MetadataEditClientTests {
    @Test
    func entryPointsAreTheDocumentedPaths() {
        #expect(SiloAPIEntryPoint.adminCatalogCapabilities.path == "/api/v2/admin/catalog/capabilities")
        #expect(SiloAPIEntryPoint.adminItemMetadataEdit.path == "/api/v2/admin/items/{id}/metadata")
        #expect(SiloAPIEntryPoint.adminItemRefreshMetadata.path == "/api/v2/admin/items/{id}/refresh-metadata")
        #expect(SiloAPIEntryPoint.adminItemMatchSearch.path == "/api/v2/admin/items/{id}/match/search")
        #expect(SiloAPIEntryPoint.adminItemMatchApply.path == "/api/v2/admin/items/{id}/match/apply")
        #expect(SiloAPIEntryPoint.adminItemMatchHints.path == "/api/v2/admin/items/{id}/match/hints")
    }

    @Test
    func capabilitiesDecodeFromTheContractShape() throws {
        let data = Data(#"""
        {
          "revision": 4, "state": "available", "allowed": true,
          "item_match_hints": true, "item_metadata_reset": true, "image_slot_locks": false,
          "item_listing": true, "unknown_future_flag": true
        }
        """#.utf8)
        let capabilities = try JSONDecoder().decode(AdminCatalogCapabilities.self, from: data)
        #expect(capabilities.canCurate)
        #expect(capabilities.itemMatchHints)
        #expect(capabilities.itemMetadataReset)
        #expect(!capabilities.imageSlotLocks)
    }

    @Test
    func metadataEditIsAPatchToTheAdminItemRoute() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            var body = MetadataEditBody()
            body.title = .value("Heat")
            body.ratingImdb = .clear
            _ = try? await client.updateMetadata(itemID: "movie:heat-1995", body: body, scope)
        }
        let request = try #require(sent)
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.path == "/api/v2/admin/items/movie:heat-1995/metadata")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "X-Profile-Id") == "p-owner")
        let payload = try #require(WireBody.payload(request))
        #expect(payload["title"] as? String == "Heat")
        #expect(payload["rating_imdb"] is NSNull)
        #expect(payload["overview"] == nil)
    }

    @Test
    func refreshIsAPostWithModeAndLibrary() async throws {
        let sent = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.refreshMetadata(
                itemID: "series:sev",
                body: MetadataRefreshBody(libraryID: "3", mode: .reset),
                scope
            )
        }
        let request = try #require(sent)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/api/v2/admin/items/series:sev/refresh-metadata")
        let payload = try #require(WireBody.payload(request))
        #expect(payload["mode"] as? String == "reset")
        #expect(payload["library_id"] as? String == "3")
    }

    @Test
    func matchSearchApplyAndHintsUseTheirRoutes() async throws {
        let search = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.searchMatches(
                itemID: "movie:x", body: ItemMatchSearchBody(title: "Heat", year: 1995, limit: 50), scope
            )
        }
        #expect(search?.httpMethod == "POST")
        #expect(search?.url?.path == "/api/v2/admin/items/movie:x/match/search")
        let searchBody = try #require(search.flatMap(WireBody.payload))
        #expect(searchBody["title"] as? String == "Heat")
        #expect(searchBody["year"] as? Int == 1995)

        let apply = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.applyMatch(
                itemID: "local-1", body: ApplyMatchBody(providerIDs: ["tmdb": "949"], libraryID: nil), scope
            )
        }
        #expect(apply?.httpMethod == "POST")
        #expect(apply?.url?.path == "/api/v2/admin/items/local-1/match/apply")
        let applyBody = try #require(apply.flatMap(WireBody.payload))
        #expect((applyBody["provider_ids"] as? [String: String])?["tmdb"] == "949")

        let hints = try await WireRecorder.capture { scope in
            let client = HomeClient(session: WireRecorder.session())
            _ = try? await client.matchHints(itemID: "movie:x", libraryID: "2", scope)
        }
        #expect(hints?.httpMethod == "GET")
        #expect(hints?.url?.path == "/api/v2/admin/items/movie:x/match/hints")
        let components = URLComponents(url: try #require(hints?.url), resolvingAgainstBaseURL: false)
        #expect(components?.queryItems?.first(where: { $0.name == "library_id" })?.value == "2")
    }

    @Test
    func itemDetailDecodesFolderPathsWhenTheServerSendsThem() throws {
        let withPaths = Data(#"""
        {"content_id":"movie:heat","type":"movie","title":"Heat","year":1995,
         "folder_paths":["/Volumes/Media/Movies/Heat (1995)"],"genres":[],"status":"matched",
         "cast":[],"crew":[],"versions":[],"ratings":[],"subtitles":[]}
        """#.utf8)
        let detail = try JSONDecoder().decode(MetadataAdminDetail.self, from: withPaths)
        #expect(detail.folderPaths == ["/Volumes/Media/Movies/Heat (1995)"])

        // A caller without file-path visibility receives no `folder_paths`.
        let withoutPaths = Data(#"""
        {"content_id":"movie:heat","type":"movie","title":"Heat","year":1995,
         "genres":[],"status":"matched","cast":[],"crew":[],"versions":[],"ratings":[],"subtitles":[]}
        """#.utf8)
        let hidden = try JSONDecoder().decode(MetadataAdminDetail.self, from: withoutPaths)
        #expect(hidden.folderPaths.isEmpty)
    }

    @Test
    func candidatesDecodeFromTheContractShape() throws {
        let data = Data(#"""
        {"candidates":[{"title":"Heat","year":1995,"content_type":"movie",
          "provider_ids":{"tmdb":"949","imdb":"tt0113277"},"sources":["tmdb"],
          "agreement_hints":["title agrees"],"match_score":0.92,"overview":"A crew."}],"truncated":false}
        """#.utf8)
        let results = try JSONDecoder().decode(MatchCandidates.self, from: data)
        #expect(results.candidates.count == 1)
        let candidate = try #require(results.candidates.first)
        #expect(candidate.providerIDs["tmdb"] == "949")
        #expect(candidate.matchScore == 0.92)
        #expect(!results.truncated)
    }
}

@Suite("Metadata edit body builder")
struct MetadataEditBuilderTests {
    private let original = MetadataAdminDetail(testKind: "movie", title: "Heat", year: 1995)

    @Test
    func unchangedDraftSendsNothing() {
        let draft = MetadataEditDraft(detail: original)
        let body = MetadataEditBuilder.body(draft: draft, original: original)
        #expect(body.isEmpty)
    }

    @Test
    func changedFieldsAreSentAndClearedOnesAreNull() {
        var draft = MetadataEditDraft(detail: original)
        draft.title = "Heat (Director's Cut)"
        draft.year = ""
        draft.genres = "Crime, Thriller"
        draft.imdbID = "TT0113277"
        let body = MetadataEditBuilder.body(draft: draft, original: original)
        #expect(body.sentKeys == ["genres", "imdbID", "title", "year"])
        if case .value(let value) = body.title { #expect(value == "Heat (Director's Cut)") } else { Issue.record("title not sent") }
        if case .clear = body.year {} else { Issue.record("cleared year not null") }
        if case .value(let value) = body.genres { #expect(value == ["Crime", "Thriller"]) } else { Issue.record("genres not sent") }
    }

    @Test
    func seasonDraftOmitsFieldsASeasonHasNoFieldFor() {
        let season = MetadataAdminDetail(testKind: "season", title: "Season 1", year: 2022)
        var draft = MetadataEditDraft(detail: season)
        draft.sortTitle = "Order"
        draft.contentRating = "TV-14"
        let body = MetadataEditBuilder.body(draft: draft, original: season)
        #expect(body.isEmpty)
    }
}

@MainActor
@Suite("Metadata editor model")
struct MetadataEditModelTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    @Test
    func aSavedEditAdoptsTheRefreshedDetail() async {
        let stub = MetadataStub()
        let model = MetadataEditModel(itemID: "movie:heat", client: stub, scope: { self.scope() })
        await model.load()
        #expect(model.loading == .loaded)
        #expect(model.canCurate == true)
        #expect(model.matchQuery == "Heat")

        model.draft.title = "Heat Remastered"
        #expect(model.hasChanges)
        let saved = await model.save()
        #expect(saved)
        #expect(model.detail?.title == "Heat Remastered")
        #expect(model.notice != nil)
        #expect(stub.lastEditBody?.sentKeys == ["title"])
        #expect(!model.hasChanges)
    }

    @Test
    func aRefusedAccountIsToldAndCannotSave() async {
        let stub = MetadataStub()
        stub.failure = SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/permission_denied",
            title: "Permission denied", status: 403, detail: "", instance: ""
        ))
        let model = MetadataEditModel(itemID: "movie:heat", client: stub, scope: { self.scope() })
        await model.load()
        if case .failed = model.loading {} else { Issue.record("load should have failed") }
        #expect(model.canCurate == false)
        let saved = await model.save()
        #expect(!saved)
        #expect(model.errorMessage != nil)
    }

    @Test
    func resetIsOfferedOnlyWhenTheServerAdvertisesIt() async {
        let stub = MetadataStub()
        stub.capabilities = AdminCatalogCapabilities(
            allowed: true, state: "available", itemMatchHints: true, itemMetadataReset: false
        )
        let model = MetadataEditModel(itemID: "movie:heat", client: stub, scope: { self.scope() })
        await model.load()
        #expect(model.offersReset == false)
        #expect(model.offersMatchHints)
        #expect(model.matchResults == nil)
        // Reset is still queued when asked; the server decides.
        let queued = await model.refresh(.reset)
        #expect(queued)
        #expect(stub.lastRefreshBody?.mode == .reset)
    }

    @Test(arguments: [true, false])
    func episodeMatchUsesDetailWhenHintsFailOrAreUnsupported(advertised: Bool) async {
        let stub = MetadataStub()
        stub.current = MetadataAdminDetail(testKind: "episode", title: "Pilot", year: 2021)
        stub.capabilities = AdminCatalogCapabilities(allowed: true, state: "available", itemMatchHints: advertised)
        stub.hints = nil
        let model = MetadataEditModel(itemID: "episode:pilot", client: stub, scope: { self.scope() })
        await model.load()
        #expect(model.matchQuery == "Pilot")
        #expect(model.matchYear == "2021")
        #expect(model.errorMessage == nil)
        model.setMatchYear("")
        _ = await model.searchMatches()
        #expect(stub.lastSearchBody?.title == "Pilot")
        #expect(stub.lastSearchBody?.year == nil)
    }

    @Test
    func episodeMatchPrefersScannerValuesAndFillsMissingYear() async {
        let stub = MetadataStub()
        stub.current = MetadataAdminDetail(testKind: "episode", title: "Pilot", year: 2021)
        stub.hints = ItemMatchHints(title: "Scanner title", year: 0, providerIDs: ["tvdb": "42"])
        let model = MetadataEditModel(itemID: "episode:pilot", client: stub, scope: { self.scope() })
        await model.load()
        #expect(model.matchQuery == "Scanner title")
        #expect(model.matchYear == "2021")
        #expect(model.matchTvdbID == "42")
    }

    @Test
    func matchRepairSearchesThenAppliesTheChosenCandidate() async throws {
        let stub = MetadataStub()
        let model = MetadataEditModel(itemID: "local-1", client: stub, scope: { self.scope() })
        await model.load()
        #expect(model.matchHints?.providerIDs["tmdb"] == "949")

        let searched = await model.searchMatches()
        #expect(searched)
        let candidate = try #require(model.matchResults?.candidates.first)
        #expect(stub.lastSearchBody?.title == "Heat")
        #expect(stub.lastSearchBody?.year == 1995)

        let applied = await model.applyMatch(candidate)
        #expect(applied)
        #expect(stub.lastApplyBody?.providerIDs["tmdb"] == "949")
        #expect(model.appliedContentID == "movie:tmdb-949")
    }

    @Test
    func clearFeedbackDropsTheLastNoticeAndErrorWithoutTouchingTheDraft() async {
        let stub = MetadataStub()
        let model = MetadataEditModel(itemID: "movie:heat", client: stub, scope: { self.scope() })
        await model.load()
        model.draft.title = "Heat Remastered"
        let saved = await model.save()
        #expect(saved)
        #expect(model.notice != nil)
        model.clearFeedback()
        #expect(model.notice == nil)
        #expect(model.errorMessage == nil)
        // The draft survives: clearing feedback is not a revert.
        #expect(model.draft.title == "Heat Remastered")
        #expect(model.detail?.title == "Heat Remastered")
    }
}

/// Reads a captured request's JSON body: `URLSession` hands a URLProtocol
/// the body as a stream rather than `httpBody`.
enum WireBody {
    static func payload(_ request: URLRequest) -> [String: Any]? {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
        }
        guard !data.isEmpty else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

/// A scripted metadata client: answers each call with a fixture and records
/// what was sent.
private final class MetadataStub: MetadataEditClientProtocol, @unchecked Sendable {
    var capabilities = AdminCatalogCapabilities(allowed: true, state: "available", itemMatchHints: true, itemMetadataReset: true)
    var failure: Error?
    var lastEditBody: MetadataEditBody?
    var lastRefreshBody: MetadataRefreshBody?
    var lastSearchBody: ItemMatchSearchBody?
    var lastApplyBody: ApplyMatchBody?
    var hints: ItemMatchHints? = ItemMatchHints(title: "", year: 1995, providerIDs: ["tmdb": "949"])
    var current = MetadataAdminDetail(testKind: "movie", title: "Heat", year: 1995)

    func adminCapabilities(_ scope: ProfileScope) async throws -> AdminCatalogCapabilities {
        if let failure { throw failure }
        return capabilities
    }

    func updateMetadata(itemID: String, body: MetadataEditBody, _ scope: ProfileScope) async throws -> MetadataAdminDetail {
        if let failure { throw failure }
        lastEditBody = body
        if case .value(let title) = body.title {
            current = MetadataAdminDetail(testKind: current.kind, title: title, year: current.year)
        }
        return current
    }

    func refreshMetadata(itemID: String, body: MetadataRefreshBody, _ scope: ProfileScope) async throws -> AdminJob {
        if let failure { throw failure }
        lastRefreshBody = body
        return AdminJob(id: "job-1", kind: "refresh_metadata", state: "queued", terminal: false, progress: nil)
    }

    func matchHints(itemID: String, libraryID: String?, _ scope: ProfileScope) async throws -> ItemMatchHints {
        if let failure { throw failure }
        guard let hints else { throw URLError(.timedOut) }
        return hints
    }

    func searchMatches(itemID: String, body: ItemMatchSearchBody, _ scope: ProfileScope) async throws -> MatchCandidates {
        if let failure { throw failure }
        lastSearchBody = body
        let candidate = MatchCandidate.testFixture(title: "Heat", year: 1995, providerIDs: ["tmdb": "949"])
        return MatchCandidates(candidates: [candidate], truncated: false)
    }

    func applyMatch(itemID: String, body: ApplyMatchBody, _ scope: ProfileScope) async throws -> AppliedMatch {
        if let failure { throw failure }
        lastApplyBody = body
        return AppliedMatch(contentID: "movie:tmdb-949", updated: true)
    }

    func metadataDetail(itemID: String, _ scope: ProfileScope) async throws -> MetadataAdminDetail {
        if let failure { throw failure }
        if itemID == "movie:tmdb-949" {
            return MetadataAdminDetail(testKind: "movie", title: "Heat", year: 1995)
        }
        return current
    }

    var imagePages: [ItemImagesPage] = []
    private var imagePageIndex = 0
    var lastAppliedImage: ApplyItemImageBody?
    var lastUpload: ItemImageUpload?

    func itemImages(
        itemID: String, cursor: String?, limit: Int, _ scope: ProfileScope
    ) async throws -> ItemImagesPage {
        if let failure { throw failure }
        if imagePageIndex < imagePages.count {
            let page = imagePages[imagePageIndex]
            imagePageIndex += 1
            return page
        }
        return ItemImagesPage(items: [])
    }

    func applyItemImage(
        itemID: String, body: ApplyItemImageBody, _ scope: ProfileScope
    ) async throws -> AppliedItemImage {
        if let failure { throw failure }
        lastAppliedImage = body
        return AppliedItemImage(contentID: itemID, storedPath: "poster-abc.jpg", thumbhash: "hash")
    }

    func uploadItemImage(
        itemID: String, upload: ItemImageUpload, _ scope: ProfileScope
    ) async throws -> AppliedItemImage {
        if let failure { throw failure }
        lastUpload = upload
        return AppliedItemImage(contentID: itemID, storedPath: "upload-abc.png", thumbhash: "hash2")
    }
}

extension MetadataAdminDetail {
    /// A detail with everything empty except what a test changes.
    init(
        testKind: String,
        title: String,
        year: Int?,
        sortTitle: String = "",
        originalTitle: String = "",
        overview: String = "",
        tagline: String = "",
        releaseDate: String = "",
        firstAirDate: String = "",
        lastAirDate: String = "",
        airDate: String = "",
        airTime: String = "",
        airTimezone: String = "",
        runtime: Int? = nil,
        contentRating: String = "",
        genres: [String] = [],
        studios: [String] = [],
        networks: [String] = [],
        countries: [String] = [],
        ratingImdb: Double? = nil,
        ratingTmdb: Double? = nil,
        ratingRTCritic: Int? = nil,
        ratingRTAudience: Int? = nil,
        imdbID: String = "",
        tmdbID: String = "",
        tvdbID: String = "",
        seasonNumber: Int? = nil,
        episodeNumber: Int? = nil,
        lockedFields: [Int] = [],
        status: String = "matched"
    ) {
        self.init(
            id: "movie:heat-1995", kind: testKind, title: title, sortTitle: sortTitle,
            originalTitle: originalTitle, overview: overview, tagline: tagline, year: year,
            releaseDate: releaseDate, firstAirDate: firstAirDate, lastAirDate: lastAirDate,
            airDate: airDate, airTime: airTime, airTimezone: airTimezone, runtime: runtime,
            contentRating: contentRating, genres: genres, studios: studios, networks: networks,
            countries: countries, ratingImdb: ratingImdb, ratingTmdb: ratingTmdb,
            ratingRTCritic: ratingRTCritic, ratingRTAudience: ratingRTAudience, imdbID: imdbID,
            tmdbID: tmdbID, tvdbID: tvdbID, seasonNumber: seasonNumber, episodeNumber: episodeNumber,
            lockedFields: lockedFields, status: status, seriesID: nil, seriesTitle: "", posterURL: nil,
            folderPaths: []
        )
    }
}

extension MatchCandidate {
    static func testFixture(title: String, year: Int, providerIDs: [String: String]) -> MatchCandidate {
        MatchCandidate(
            title: title, year: year, contentType: "movie", matchedTitle: nil, originalTitle: nil,
            overview: nil, imageURL: nil, providerIDs: providerIDs, sources: ["tmdb"],
            matchScore: 0.9, matchReasons: [], agreementHints: []
        )
    }
}
