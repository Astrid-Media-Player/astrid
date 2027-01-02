//
//  CollectionsBridgeTests.swift
//  AstridTests
//
//  Collections bridge: the payloads the session controller sends the
//  hosted frontend, and the requests the collections client puts on the wire.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Bridge payloads

@Suite("Collections bridge payloads")
@MainActor
struct WebCollectionPayloadTests {
    private func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(T.self, from: data)
    }

    @Test
    func capabilitiesPayloadUsesCamelCaseAndRoundTrips() throws {
        let capabilities = try JSONDecoder().decode(CollectionCapabilities.self, from: CollectionFixture.capabilities)
        let payload = try #require(WebCollectionMapper.capabilities(capabilities))
        let data = try JSONEncoder().encode(payload)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["available"] as? Bool == true)
        #expect(object["canCreate"] as? Bool == true)
        #expect(object["loginSharing"] as? Bool == true)
        #expect(object["importSources"] as? [String] == [])
        #expect(object["containsItem"] as? Bool == true)
        #expect(object["syncScheduleEditable"] as? Bool == false)
        #expect(try roundTrip(payload) == payload)
    }

    @Test
    func collectionMapperMarksOwnershipAndCreator() throws {
        let own = try JSONDecoder().decode(PersonalCollection.self, from: CollectionFixture.collection)
        let mapped = WebCollectionMapper.collection(own, actingProfileID: "p-owner")
        #expect(mapped.isOwned)
        #expect(mapped.creatorName == nil)
        #expect(mapped.posterURL == nil)
        #expect(mapped.collectionType == "manual")
        let shared = PersonalCollection(
            id: "c2", profileID: "p-primary", creatorProfileID: "p-primary", name: "Family night", isShared: true)
        let mappedShared = WebCollectionMapper.collection(shared, actingProfileID: "p-owner", creatorName: "Alex")
        #expect(mappedShared.isOwned == false)
        #expect(mappedShared.creatorName == "Alex")
    }

    @Test
    func collectionsStateRoundTrips() throws {
        let state = WebCollectionsState(
            loading: .loaded,
            failure: nil,
            capabilities: WebCollectionMapper.capabilities(
                CollectionCapabilities(state: "available", allowed: true, createDescription: true)),
            own: [
                WebCollectionMapper.collection(
                    PersonalCollection(id: "c1", profileID: "p1", creatorProfileID: "p1", name: "Mine", itemCount: 3),
                    actingProfileID: "p1")
            ],
            shared: [
                WebSharedCollectionGroup(
                    creatorProfileID: "p2", creatorName: "Alex",
                    collections: [
                        WebCollectionMapper.collection(
                            PersonalCollection(id: "c2", profileID: "p2", creatorProfileID: "p2", name: "Theirs", isShared: true),
                            actingProfileID: "p1", creatorName: "Alex")
                    ])
            ],
            serverLibraries: [
                WebServerCollectionLibrary(
                    libraryID: "1", libraryName: "Movies", totalCount: 1,
                    collections: [
                        WebServerCollection(
                            id: "s1", title: "Oscar Winners", posterURL: nil, posterIsCollage: false,
                            itemCount: 12, libraryID: "1", backdropURL: nil)
                    ])
            ])
        let decoded = try roundTrip(state)
        #expect(decoded == state)
        let data = try JSONEncoder().encode(state)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["schema"] as? String == "collections.state.v1")
        #expect(object["own"] is [Any])
    }

    @Test
    func detailStateRoundTrips() throws {
        let detail = WebCollectionDetailState(
            loading: .loaded, failure: nil, source: "user", collectionID: "c1",
            collection: WebCollectionMapper.collection(
                PersonalCollection(id: "c1", profileID: "p1", creatorProfileID: "p1", name: "Mine"),
                actingProfileID: "p1"),
            serverCollection: nil, canEdit: true,
            capabilities: WebCollectionMapper.capabilities(CollectionCapabilities(state: "available", allowed: true)),
            items: [
                WebCollectionItem(
                    itemID: "movie:heat-1995", title: "Heat", kind: "movie", year: 1995,
                    posterURL: nil, posterIsEpisodeStill: true, positionSeconds: 0,
                    isInProgress: true, overview: "", isSeries: false, isDirectlyPlayable: true,
                    userState: WebCardUserState(played: false, isFavorite: false, inWatchlist: true),
                    canRemove: true)
            ],
            itemsLoading: false, itemsError: nil, total: 1, totalExact: true, hasMoreItems: false,
            isLoadingMoreItems: false, busyItemIDs: [], itemsOrder: ["movie:heat-1995"], isSaving: false,
            errorMessage: nil, notice: nil, hasConflict: false,
            preview: WebCollectionPreview(
                items: [WebCollectionPreviewItem(
                    itemID: "movie:heat-1995", title: "Heat", kind: "movie", posterURL: nil)],
                total: 1),
            previewLoading: false, previewError: nil, searchQuery: "heat",
            searchResults: [
                WebCollectionSearchResult(
                    itemID: "movie:heat-1995", title: "Heat", kind: "movie",
                    subtitle: "1995", posterURL: nil, posterIsEpisodeStill: false,
                    positionSeconds: 12, isInProgress: true,
                    userState: WebCardUserState(played: false, isFavorite: false, inWatchlist: false),
                    isSeries: false)
            ],
            searchLoading: false)
        #expect(try roundTrip(detail) == detail)
        let data = try JSONEncoder().encode(detail)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["schema"] as? String == "collection.detail.v1")
        #expect(object["canEdit"] as? Bool == true)
        let items = try #require(object["items"] as? [[String: Any]])
        #expect(items.first?["posterIsEpisodeStill"] as? Bool == true)
        #expect(items.first?["positionSeconds"] as? Double == 0)
        #expect(items.first?["isInProgress"] as? Bool == true)
        let results = try #require(object["searchResults"] as? [[String: Any]])
        #expect(results.first?["posterIsEpisodeStill"] as? Bool == false)
        #expect(results.first?["positionSeconds"] as? Double == 12)
        #expect(results.first?["isInProgress"] as? Bool == true)
    }

    struct ItemCase: Sendable {
        let facts: String
        var seriesTitle: String?
        var seriesID: String?
        var episodeLine: String?
        var compactLine: String?
    }

    /// A collection's episode carries its show and its own line, by the same
    /// rule as every other card. Other kinds send neither.
    @Test(arguments: [
        ItemCase(
            facts: #"""
            "type": "episode", "title": "Half Loop", "series_title": "Severance",
            "series_id": "series:severance", "season_number": 1, "episode_number": 2
            """#,
            seriesTitle: "Severance", seriesID: "series:severance",
            episodeLine: "Season 1 Episode 2 · Half Loop", compactLine: "S1 E2 · Half Loop"),
        ItemCase(
            facts: #""type": "episode", "title": "Half Loop", "season_number": 1, "episode_number": 2"#,
            episodeLine: "Season 1 Episode 2", compactLine: "S1 E2"),
        ItemCase(facts: #""type": "episode", "title": "Half Loop""#),
        ItemCase(facts: #""type": "episode", "title": "Half Loop", "series_id": "series:severance""#),
        ItemCase(facts: #""type": "movie", "title": "Heat", "year": 1995"#),
        ItemCase(facts: #""type": "series", "title": "Severance", "year": 2022"#)
    ])
    func anItemNamesItsShowAndEpisode(expected: ItemCase) throws {
        let json = #"{"content_id": "item:1", "genres": [], "status": "", \#(expected.facts)}"#
        let card = try JSONDecoder().decode(CatalogCard.self, from: Data(json.utf8))
        let item = WebCollectionMapper.item(card, canRemove: true)
        #expect(try roundTrip(item) == item)
        let sent = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        #expect(sent["title"] as? String == card.title)
        #expect(sent["seriesTitle"] as? String == expected.seriesTitle)
        #expect(sent["seriesID"] as? String == expected.seriesID)
        #expect(sent["episodeLine"] as? String == expected.episodeLine)
        #expect(sent["compactEpisodeLine"] as? String == expected.compactLine)
    }

    @Test
    func smartRulePayloadMapsTheWireOpKey() throws {
        let rule = WebSmartRule(field: "genre", operation: "is", value: "Drama")
        let data = try JSONEncoder().encode(rule)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["op"] as? String == "is")
        #expect(object["operation"] == nil)
        let decoded = try JSONDecoder().decode(WebSmartRule.self, from: data)
        #expect(decoded == rule)
    }

    @Test
    func webRuleDefinitionCoercesByFieldKind() {
        let yearRange = WebSmartRule(field: "year", operation: "between", value: "1990", valueMax: "1999").definition
        #expect(yearRange.value == .array([.number(1990), .number(1999)]))
        let runtime = WebSmartRule(field: "runtime", operation: "gte", value: "90").definition
        #expect(runtime.value == .number(90))
        let watched = WebSmartRule(field: "watched", operation: "is", value: "", isBoolean: true).definition
        #expect(watched.value == .bool(true))
        let genre = WebSmartRule(field: "genre", operation: "is", value: "Drama").definition
        #expect(genre.value == .string("Drama"))
        let span = WebSmartRule(field: "added_at", operation: "in_last", value: "30d").definition
        #expect(span.value == .string("30d"))
    }

    @Test
    func schemaOffersTheVocabularyFromCapabilities() {
        let caps = CollectionCapabilities(
            state: "available", allowed: true, imports: true, importSources: ["mdblist"],
            displayFilterPresets: CollectionDisplayFilterPresets(watched: ["all", "watched"], media: ["all", "movie"]))
        let schema = WebCollectionSchema.build(capabilities: caps, isPersonal: true)
        #expect(schema.fields.contains { $0.id == "watched" })
        #expect(schema.fields.first { $0.id == "content_rating" }?.label == "Content Rating")
        #expect(schema.sorts.first { $0.field == "added_at" }?.label == "Date Added")
        #expect(schema.operatorLabels["not_in_last"] == "Is Not in the Last")
        #expect(schema.importSources == ["mdblist"])
        #expect(schema.displayFilterPresets.watched == ["all", "watched"])
        #expect(schema.syncSchedules == ["", "daily", "weekly", "monthly"])
        let serverSchema = WebCollectionSchema.build(capabilities: caps, isPersonal: false)
        #expect(serverSchema.fields.contains { $0.id == "watched" } == false)
    }
}

// MARK: - Wire requests

@Suite("Collections client wire")
struct CollectionsClientWireTests {
    /// `updateCollection` is a PATCH to the documented path carrying
    /// `If-Match` with the record's ETag and the profile's headers.
    @Test
    func updateSendsPatchIfMatchAndProfileHeaders() async throws {
        let request = try await WireRecorder.capture { client, scope in
            var body = PersonalCollectionUpdate()
            body.name = "Sunny days"
            _ = try? await client.update(id: "c1", body: body, ifMatch: "\"etag-1\"", scope)
        }
        #expect(request.method == "PATCH")
        #expect(request.url.path == "/api/v2/collections/c1")
        #expect(request.header("If-Match") == "\"etag-1\"")
        #expect(request.header("X-Profile-Id") == "p-owner")
        #expect(request.header("Authorization") == "Bearer token")
    }

    /// `addCollectionItem` is a PUT to the item path with a `position` body
    /// and a 204 answer: the client must not wait for a collection body.
    @Test
    func addItemSendsPutWithPositionAndAcceptsNoContent() async throws {
        let host = SiloStubHost([.noContent])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        try await client.addItem(collectionID: "c1", itemID: "movie:heat-1995", position: 2, scope)
        let request = try #require(host.captured.first)
        #expect(request.method == "PUT")
        #expect(request.url.path == "/api/v2/collections/c1/items/movie:heat-1995")
        #expect(request.bodyJSON?["position"] as? Int == 2)
        #expect(request.header("If-Match") == nil)
        #expect(request.header("X-Profile-Id") == "p-owner")
        #expect(request.header("Authorization") == "Bearer token")
    }

    @Test
    func deleteSendsDeleteWithIfMatch() async throws {
        let request = try await WireRecorder.capture { client, scope in
            try? await client.delete(id: "c1", ifMatch: "\"etag-2\"", scope)
        }
        #expect(request.method == "DELETE")
        #expect(request.url.path == "/api/v2/collections/c1")
        #expect(request.header("If-Match") == "\"etag-2\"")
    }

    @Test
    func listReadsTheCollectionsPathWithContainsItem() async throws {
        let request = try await WireRecorder.capture { client, scope in
            _ = try? await client.list(containsItem: "movie:heat-1995", scope)
        }
        #expect(request.method == "GET")
        #expect(request.url.path == "/api/v2/collections")
        #expect(request.url.query?.contains("contains_item=movie:heat-1995") == true
            || request.url.query?.contains("contains_item=movie%3Aheat-1995") == true)
    }

    @Test
    func serverCollectionCountsAndTitlesFollowTheActingProfile() async throws {
        func list(count: Int) -> SiloStubResponse {
            .json(200, """
            {"libraries":[{"library_id":"1","library_name":"Movies","total_count":1,
              "collections":[{"id":"c1","library_id":"1","source":"library","title":"Oscar Winners","item_count":\(count)}]}]}
            """)
        }
        let host = SiloStubHost([
            list(count: 0), .json(200, #"{"items":[],"total":0,"total_exact":true}"#),
            list(count: 1), .json(200, """
            {"items":[{"content_id":"movie:heat-1995","type":"movie","title":"Heat","year":1995}],"total":1,"total_exact":true}
            """)
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let query = CollectionCatalogQuery(source: "library", collectionID: "c1", cursor: nil, limit: 60, posterWidth: nil)
        for (profileID, expectedIDs) in [("p1", []), ("p2", ["movie:heat-1995"])] {
            let scope = ProfileScope(baseURL: host.baseURL, accessToken: "token", profileID: profileID, profileToken: nil)
            let cards = try await client.serverCollections(scope)
            let page = try await client.catalogItems(query, scope)
            #expect(cards.libraries.first?.collections.first?.itemCount == expectedIDs.count)
            #expect(page.items.map(\.id) == expectedIDs)
        }
        #expect(host.captured.map { $0.header("X-Profile-Id") } == ["p1", "p1", "p2", "p2"])
        #expect(host.captured.filter { $0.url.query?.contains("source=library_collection") == true }.count == 2)
    }

    @Test
    func itemsReadUsesTheCatalogCollectionSource() async throws {
        let request = try await WireRecorder.capture { client, scope in
            _ = try? await client.catalogItems(
                CollectionCatalogQuery(source: "user", collectionID: "c1", cursor: nil, limit: 60, posterWidth: nil), scope)
        }
        #expect(request.url.path == "/api/v2/catalog")
        let query = request.url.query ?? ""
        #expect(query.contains("source=user_collection"))
        #expect(query.contains("collection_id=c1"))
        #expect(query.contains("limit=60"))
    }

    @Test
    func itemCollectionsReadsTheTitleCollectionsPath() async throws {
        let request = try await WireRecorder.capture { client, scope in
            _ = try? await client.itemCollections(itemID: "movie:heat-1995", scope)
        }
        #expect(request.method == "GET")
        #expect(request.url.path == "/api/v2/catalog/items/movie:heat-1995/collections"
            || request.url.path == "/api/v2/catalog/items/movie%3Aheat-1995/collections")
    }
}

@Suite("Collections client ETag")
struct CollectionsClientETagTests {
    @Test
    func getCollectionKeepsTheETagHeader() async throws {
        let body = Data(#"""
        {"id": "c1", "profile_id": "p-owner", "creator_profile_id": "p-owner", "name": "Rainy days",
         "description": "", "collection_type": "manual", "is_shared": false, "query_definition": {},
         "sort_config": {}, "sort_order": 0, "group_id": null, "source_url": "", "sync_schedule": "",
         "sync_cadence": "", "next_sync_at": null, "last_sync_at": null, "last_sync_status": "",
         "last_sync_message": "", "item_count": 3, "include_in_server_collections": false,
         "poster_url": "", "poster_thumbhash": "", "poster_is_collage": false,
         "created_at": "2026-01-02T03:04:05.678Z", "updated_at": "2026-01-02T03:04:05.678Z"}
        """#.utf8)
        let host = SiloStubHost([
            SiloStubResponse(
                status: 200, headers: ["Content-Type": "application/json", "ETag": "\"etag-1\""], body: body)
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        let result = try await client.collection(id: "c1", scope)
        #expect(result.collection.name == "Rainy days")
        #expect(result.etag == "\"etag-1\"")
    }
}
