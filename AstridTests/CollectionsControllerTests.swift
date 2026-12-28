//
//  CollectionsControllerTests.swift
//  AstridTests
//
//  The collections bridge handlers: update (save draft), delete record and
//  the payload shapes the frontend sends.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@Suite("Collections controller handlers")
@MainActor
struct CollectionsControllerTests {
    private let baseURL = URL(string: "http://10.0.0.2:8090")!
    private let profile = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )

    private func makeController(store: StubCollectionStore) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        let profile = self.profile
        controller.collectionCapabilities = CollectionCapabilities(
            state: "available", allowed: true, createDescription: true, loginSharing: true, imports: true)
        controller.homeModel = HomeModel(
            client: StubHomeReadingForCollections(),
            baseURL: baseURL,
            profile: profile,
            accountName: "laura",
            scope: { [baseURL] in
                ProfileScope(baseURL: baseURL, accessToken: "token", profileID: profile.id, profileToken: nil)
            },
            posterWidth: { nil }
        )
        return controller
    }

    private func makeEditor(
        store: StubCollectionStore, record: PersonalCollection, etag: String
    ) -> CollectionEditorModel {
        let model = CollectionEditorModel(
            source: "user", collectionID: record.id, store: store,
            scope: { [baseURL] in
                ProfileScope(baseURL: baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
            },
            posterWidth: { nil }
        )
        model.actingProfileID = "p-owner"
        return model
    }

    private func payload(_ json: String) throws -> [String: WebJSON] {
        let value = try JSONDecoder().decode(WebJSON.self, from: Data(json.utf8))
        return try #require(value.objectValue)
    }

    @Test
    func watchedChangesDropServerMembershipAndCountsButKeepPersonalDrafts() throws {
        let controller = try makeController(store: StubCollectionStore())
        let personal = controller.collectionEditor(source: "user", collectionID: "c1")
        let server = controller.collectionEditor(source: "library", collectionID: "c1")
        let list = controller.currentCollectionsModel()

        controller.watchedDidChange(itemID: "movie:heat-1995")

        #expect(controller.currentCollectionsModel() !== list)
        #expect(controller.collectionEditor(source: "library", collectionID: "c1") !== server)
        #expect(controller.collectionEditor(source: "user", collectionID: "c1") === personal)

        controller.clearPageCaches()
        #expect(controller.collectionsModel == nil)
        #expect(controller.collectionEditors.isEmpty)
    }

    @Test
    func updateSavesTheFrontendDraftAndAnswersTheFreshRecord() async throws {
        let record = PersonalCollection(
            id: "c1", profileID: "p-owner", creatorProfileID: "p-owner", name: "Rainy days",
            description: "Wet", collectionType: "manual", itemCount: 3)
        let store = StubCollectionStore(records: ["c1": StubCollectionRecord(collection: record, etag: "\"etag-1\"")])
        let controller = try makeController(store: store)
        let editor = makeEditor(store: store, record: record, etag: "\"etag-1\"")
        controller.collectionEditors["user/c1"] = editor
        await editor.load()
        let payload = try payload("""
        {"collectionID": "c1", "source": "user", "draft": {
          "name": "Sunny days", "description": "Wet", "isShared": false,
          "includeInServerCollections": false,
          "smartQuery": {"match": "all", "groups": [], "libraryIDs": [], "mediaScope": ""},
          "displayFilter": {"watched": "all", "media": "all"},
          "sortField": "", "sortOrder": "", "syncSchedule": "", "maxItems": 3,
          "sourceURL": "", "collectionType": "manual"}}
        """)
        let state = try await controller.handleCollectionUpdate(payload)
        #expect(state.errorMessage == nil)
        #expect(state.collection?.name == "Sunny days")
        #expect(state.notice == "The changes to “Sunny days” have been saved.")
        let updates = await store.updates
        #expect(updates.count == 1)
        #expect(updates.first?.body.name == "Sunny days")
        #expect(updates.first?.ifMatch == "\"etag-1\"")
    }

    @Test
    func addItemRefreshesTheListCountAndClearsTheNoticeAfterItIsShown() async throws {
        let record = PersonalCollection(
            id: "c1", profileID: "p-owner", creatorProfileID: "p-owner", name: "Rainy days",
            description: "Wet", collectionType: "manual", itemCount: 0)
        let card = CatalogCard(
            id: "movie:heat-1995", kind: "movie", title: "Heat", seriesTitle: nil, seriesID: nil, year: 1995,
            overview: "", genres: [], posterURL: nil, backdropURL: nil, positionSeconds: nil,
            durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil, episodeNumber: nil,
            seasonNumber: nil, userState: nil)
        let store = StubCollectionStore(
            list: PersonalCollectionList(items: [record]),
            records: ["c1": StubCollectionRecord(collection: record, etag: "\"etag-1\"")],
            catalog: SectionPage(items: [card], total: 1, totalExact: true, nextCursor: nil))
        let controller = try makeController(store: store)
        let scope = ProfileScope(
            baseURL: baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        controller.collectionsModel = CollectionsModel(store: store, scope: { scope }, profileName: { _ in nil })
        let editor = makeEditor(store: store, record: record, etag: "\"etag-1\"")
        controller.collectionEditors["user/c1"] = editor
        await editor.load()
        // The stub catalog lists the title as already a member; empty the
        // model's loaded titles so this is an add of a new title.
        editor.items = []
        editor.itemsOrder = []

        let added = try await controller.handleCollectionAddItem(
            try payload(#"{"collectionID": "c1", "source": "user", "itemID": "movie:heat-1995"}"#))
        #expect(added.items.map(\.itemID) == ["movie:heat-1995"])
        #expect(added.collection?.itemCount == 1)
        #expect(added.notice == "“Heat” has been added to “Rainy days”.")

        // Reopening reads the editor again: the old notice must not replay.
        let reopened = try await controller.handleCollectionDetail(
            try payload(#"{"collectionID": "c1", "source": "user"}"#))
        #expect(reopened.notice == nil)
        #expect(reopened.items.map(\.itemID) == ["movie:heat-1995"])

        // The Collections page's list now reports the new count.
        let list = try await controller.handleCollectionsList(try payload("{}"))
        #expect(list.own.first?.itemCount == 1)
    }

    @Test
    func detailPageTakesThePosterFromTheList() async throws {
        // getCollection carries no poster_url (docs/collections-api.md): the
        // page's poster comes from the list row (uploaded or collage).
        let listed = PersonalCollection(
            id: "c1", profileID: "p-owner", creatorProfileID: "p-owner", name: "Rainy days",
            description: "Wet", collectionType: "manual", itemCount: 3,
            posterURL: "https://cdn.example/poster.jpg", posterIsCollage: true)
        let record = PersonalCollection(
            id: "c1", profileID: "p-owner", creatorProfileID: "p-owner", name: "Rainy days",
            description: "Wet", collectionType: "manual", itemCount: 3)
        let store = StubCollectionStore(
            list: PersonalCollectionList(items: [listed]),
            records: ["c1": StubCollectionRecord(collection: record, etag: "\"etag-1\"")])
        let controller = try makeController(store: store)
        let scope = ProfileScope(
            baseURL: baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        controller.collectionsModel = CollectionsModel(store: store, scope: { scope }, profileName: { _ in nil })
        controller.collectionEditors["user/c1"] = makeEditor(store: store, record: record, etag: "\"etag-1\"")
        let state = try await controller.handleCollectionDetail(
            try payload(#"{"collectionID": "c1", "source": "user"}"#))
        #expect(state.collection?.posterURL == "https://cdn.example/poster.jpg")
        #expect(state.collection?.posterIsCollage == true)
    }

    @Test
    func detailPageLoadsTheListWhenTheCollectionsPageWasNeverVisited() async throws {
        let listed = PersonalCollection(
            id: "c1", profileID: "p-owner", creatorProfileID: "p-owner", name: "Rainy days",
            collectionType: "manual", posterURL: "https://cdn.example/poster.jpg", posterIsCollage: false)
        let record = PersonalCollection(
            id: "c1", profileID: "p-owner", creatorProfileID: "p-owner", name: "Rainy days",
            collectionType: "manual")
        let store = StubCollectionStore(
            list: PersonalCollectionList(items: [listed]),
            records: ["c1": StubCollectionRecord(collection: record, etag: "\"etag-1\"")])
        let controller = try makeController(store: store)
        let scope = ProfileScope(
            baseURL: baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        controller.collectionsModel = CollectionsModel(store: store, scope: { scope }, profileName: { _ in nil })
        controller.collectionEditors["user/c1"] = makeEditor(store: store, record: record, etag: "\"etag-1\"")
        let state = try await controller.handleCollectionDetail(
            try payload(#"{"collectionID": "c1", "source": "user"}"#))
        #expect(state.collection?.posterURL == "https://cdn.example/poster.jpg")
    }

    @Test
    func titleCollectionsReadsTheServerAnswerThroughTheClient() async throws {
        // The whole read: the client's request, decoding the server's
        // `CatalogItemCollections` answer, and the payload the title page's
        // "Also in" row draws from.
        let host = SiloStubHost([.json(200, String(data: CollectionFixture.itemCollections, encoding: .utf8)!)])
        defer { host.tearDown() }
        let profile = self.profile
        let controller = WebSessionController(
            modelContext: ModelContext(try ModelContainer(
                for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))),
            openExternal: { _ in })
        controller.homeModel = HomeModel(
            client: StubHomeReadingForCollections(),
            baseURL: host.baseURL,
            profile: profile,
            accountName: "laura",
            scope: { ProfileScope(baseURL: host.baseURL, accessToken: "token", profileID: profile.id, profileToken: nil) },
            posterWidth: { nil }
        )
        controller.collectionsClient = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let state = try await controller.handleTitleCollections(
            try payload(#"{"itemID": "movie:heat-1995"}"#))
        #expect(state.loading == .loaded)
        #expect(state.collections.map(\.title) == ["Crime classics", "Favorites"])
        #expect(host.captured.first?.url.path == "/api/v2/catalog/items/movie:heat-1995/collections"
            || host.captured.first?.url.path == "/api/v2/catalog/items/movie%3Aheat-1995/collections")
    }

    @Test
    func titleCollectionsAnswersTheCollectionsHoldingTheTitle() async throws {
        let libraryCard = SectionCollectionCard(
            id: "s1", source: "library", title: "Crime classics",
            posterURL: "/api/v2/images/collections/s1/poster", posterIsCollage: false,
            itemCount: 24, libraryID: "1")
        let personalCard = SectionCollectionCard(
            id: "c1", source: "user", title: "Favorites", posterIsCollage: true,
            itemCount: 7, creatorProfileID: "p-owner")
        let store = StubCollectionStore(
            itemCollections: CatalogItemCollections(items: [libraryCard, personalCard]))
        let controller = try makeController(store: store)
        controller.collectionsClient = store
        let state = try await controller.handleTitleCollections(
            try payload(#"{"itemID": "movie:heat-1995"}"#))
        #expect(state.loading == .loaded)
        #expect(state.collections.map(\.id) == ["s1", "c1"])
        #expect(state.collections[0].libraryID == "1")
        #expect(state.collections[0].posterIsCollage == false)
        #expect(state.collections[1].libraryID == nil)
        #expect(state.collections[1].posterIsCollage == true)
        // The payload the frontend reads keeps the camelCase keys.
        let data = try JSONEncoder().encode(state)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let items = try #require(object["collections"] as? [[String: Any]])
        #expect(items[0]["title"] as? String == "Crime classics")
        #expect(items[0]["itemCount"] as? Int == 24)
        #expect(items[1]["title"] as? String == "Favorites")
        // The command dispatch answers the same payload the row reads.
        let dispatched = try await controller.handle(
            command: WebBridgeCommands.titleCollections,
            payload: try payload(#"{"itemID": "movie:heat-1995"}"#))
        let answer = try #require(dispatched?.objectValue)
        #expect(answer["loading"]?.stringValue == "loaded")
        #expect(answer["schema"]?.stringValue == "collections.title.v1")
        #expect(answer["collections"]?.arrayValue?.count == 2)
    }

    @Test
    func uploadPosterKeepsTheAnsweredPosterWhenTheListLags() async throws {
        // `uploadCollectionPoster` answers the new poster URL; the list read
        // right after can still return the old row (the server's list cache).
        // The editor must keep showing the poster that was just uploaded.
        let record = PersonalCollection(
            id: "c1", profileID: "p-owner", creatorProfileID: "p-owner", name: "Rainy days",
            description: "Wet", collectionType: "manual", itemCount: 3)
        let staleListed = PersonalCollection(
            id: "c1", profileID: "p-owner", creatorProfileID: "p-owner", name: "Rainy days",
            description: "Wet", collectionType: "manual", itemCount: 3, posterIsCollage: true)
        let store = StubCollectionStore(
            list: PersonalCollectionList(items: [staleListed]),
            records: ["c1": StubCollectionRecord(collection: record, etag: "\"etag-1\"")])
        store.uploadPosterResult = record.withPoster(url: "https://cdn.example/new.jpg", isCollage: false)
        let controller = try makeController(store: store)
        let scope = ProfileScope(
            baseURL: baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        controller.collectionsModel = CollectionsModel(store: store, scope: { scope }, profileName: { _ in nil })
        let editor = makeEditor(store: store, record: record, etag: "\"etag-1\"")
        controller.collectionEditors["user/c1"] = editor
        await editor.load()
        let state = try await controller.handleCollectionUploadPoster(try payload("""
        {"collectionID": "c1", "source": "user", "data": "AAAA", "filename": "p.png", "contentType": "image/png"}
        """))
        #expect(state.errorMessage == nil)
        #expect(state.collection?.posterURL == "https://cdn.example/new.jpg")
        #expect(state.collection?.posterIsCollage == false)
    }

    @Test
    func openingThePageRefreshesThePresignedPosterFromTheList() async throws {
        // The list's poster URL is presigned and short-lived: opening the
        // collection page re-reads the list so the poster is current.
        let stale = PersonalCollection(
            id: "c1", profileID: "p-owner", creatorProfileID: "p-owner", name: "Rainy days",
            collectionType: "manual")
        let fresh = stale.withPoster(url: "https://cdn.example/fresh.jpg", isCollage: false)
        let record = PersonalCollection(
            id: "c1", profileID: "p-owner", creatorProfileID: "p-owner", name: "Rainy days",
            collectionType: "manual")
        let store = StubCollectionStore(
            list: PersonalCollectionList(items: [stale]),
            records: ["c1": StubCollectionRecord(collection: record, etag: "\"etag-1\"")])
        let controller = try makeController(store: store)
        let scope = ProfileScope(
            baseURL: baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        let listModel = CollectionsModel(store: store, scope: { scope }, profileName: { _ in nil })
        controller.collectionsModel = listModel
        await listModel.load()
        #expect(listModel.snapshot.own.first?.posterURL == nil)
        store.setList(PersonalCollectionList(items: [fresh]))
        controller.collectionEditors["user/c1"] = makeEditor(store: store, record: record, etag: "\"etag-1\"")
        let state = try await controller.handleCollectionDetail(
            try payload(#"{"collectionID": "c1", "source": "user"}"#))
        #expect(state.collection?.posterURL == "https://cdn.example/fresh.jpg")
    }

    @Test
    func deleteRecordDeletesAndAnswersTheRefreshedList() async throws {
        let record = PersonalCollection(
            id: "c1", profileID: "p-owner", creatorProfileID: "p-owner", name: "Rainy days",
            description: "Wet", collectionType: "manual", itemCount: 3)
        let store = StubCollectionStore(records: ["c1": StubCollectionRecord(collection: record, etag: "\"etag-1\"")])
        let controller = try makeController(store: store)
        let editor = makeEditor(store: store, record: record, etag: "\"etag-1\"")
        controller.collectionEditors["user/c1"] = editor
        await editor.load()
        // The controller refreshes its own Collections model after a delete:
        // give it the stub store so the test never reaches the network.
        let scope = ProfileScope(
            baseURL: baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        controller.collectionsModel = CollectionsModel(
            store: store, scope: { scope }, profileName: { _ in nil })
        let payload = try payload(#"{"collectionID": "c1", "source": "user"}"#)
        _ = try await controller.handleCollectionDeleteRecord(payload)
        let deletes = await store.deletes
        #expect(deletes.first?.id == "c1")
        #expect(deletes.first?.ifMatch == "\"etag-1\"")
    }
}

private nonisolated struct StubHomeReadingForCollections: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        throw SiloAPIError.network(URLError(.unsupportedURL))
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}
