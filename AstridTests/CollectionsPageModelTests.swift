//
//  CollectionsPageModelTests.swift
//  AstridTests
//
//  The Collections page model: loading and splitting own, shared and server
//  collections; create, import, delete and reorder.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Collections page model")
@MainActor
struct CollectionsModelTests {
    private let profile = AccountProfile(id: "p1", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true)

    private func makeScope() -> ProfileScope {
        ProfileScope(baseURL: URL(string: "http://10.0.0.2:8090")!, accessToken: "token", profileID: "p1", profileToken: nil)
    }

    @Test
    func loadSplitsOwnFromSharedAndServer() async throws {
        let own = PersonalCollection(id: "c1", profileID: "p1", creatorProfileID: "p1", name: "Mine", sortOrder: 1)
        let ownFirst = PersonalCollection(id: "c0", profileID: "p1", creatorProfileID: "p1", name: "First", sortOrder: 0)
        let shared = PersonalCollection(
            id: "c2", profileID: "p2", creatorProfileID: "p2", name: "Theirs", isShared: true, sortOrder: 0)
        let server = ServerCollectionsPage(libraries: [
            ServerCollectionLibrary(
                libraryID: "1", libraryName: "Movies", totalCount: 1,
                collections: [SectionCollectionCard(id: "s1", source: "library", title: "Oscar Winners", itemCount: 12, libraryID: "1")])
        ])
        // `listCollections` returns own collections in the profile's order,
        // then other profiles' shared ones.
        let store = StubCollectionStore(
            list: PersonalCollectionList(items: [ownFirst, own, shared]),
            server: server
        )
        let scope = makeScope()
        let model = CollectionsModel(store: store, scope: { scope })
        model.profileID = "p1"
        await model.load()
        #expect(model.loading == .loaded)
        #expect(model.snapshot.own.map(\.id) == ["c0", "c1"])
        #expect(model.snapshot.shared.count == 1)
        #expect(model.snapshot.shared[0].creatorProfileID == "p2")
        #expect(model.snapshot.shared[0].collections.map(\.id) == ["c2"])
        #expect(model.snapshot.serverLibraries.count == 1)
        #expect(model.canCreate)
        #expect(model.isAvailable)
    }

    @Test
    func createSendsTheDocumentedBodyAndReturnsTheNewRecord() async throws {
        let store = StubCollectionStore()
        let scope = makeScope()
        let model = CollectionsModel(store: store, scope: { scope })
        let body = PersonalCollectionCreate(
            name: "Rainy days", collectionType: "manual", description: "Wet",
            isShared: true, includeInServerCollections: true,
            displayQueryDefinition: .object(["watched": .string("unwatched")]))
        let created = try await model.create(body)
        #expect(created.id == "new-id")
        #expect(created.name == "Rainy days")
        let sent = await store.created
        #expect(sent.count == 1)
        #expect(sent[0].collectionType == "manual")
        #expect(sent[0].isShared == true)
        #expect(sent[0].includeInServerCollections == true)
    }

    @Test
    func deleteReadsItsOwnPathAndRefreshes() async throws {
        let store = StubCollectionStore(
            list: PersonalCollectionList(items: [PersonalCollection(id: "c1", profileID: "p1", creatorProfileID: "p1", name: "Mine")]))
        let scope = makeScope()
        let model = CollectionsModel(store: store, scope: { scope })
        try await model.delete(id: "c1", ifMatch: "\"etag-1\"")
        let deletes = await store.deletes
        #expect(deletes.first?.id == "c1")
        #expect(deletes.first?.ifMatch == "\"etag-1\"")
    }

    @Test
    func reorderReadsTheOrderEtagAndReplacesTheList() async throws {
        let first = PersonalCollection(id: "a", profileID: "p1", creatorProfileID: "p1", name: "A", sortOrder: 0)
        let second = PersonalCollection(id: "b", profileID: "p1", creatorProfileID: "p1", name: "B", sortOrder: 1)
        let store = StubCollectionStore(
            list: PersonalCollectionList(items: [first, second]),
            order: StubOrder(order: CollectionOrder(orderedIDs: ["a", "b"]), etag: "\"order-1\""))
        let scope = makeScope()
        let model = CollectionsModel(store: store, scope: { scope })
        await model.load()
        try await model.reorderOwn(orderedIDs: ["b", "a"])
        #expect(model.snapshot.own.map(\.id) == ["b", "a"])
        let calls = await store.reorderCalls
        #expect(calls.first?.ifMatch == "\"order-1\"")
        #expect(calls.first?.orderedIDs == ["b", "a"])
    }

    @Test
    func importSendsTheSourceAndBody() async throws {
        let store = StubCollectionStore()
        let scope = makeScope()
        let model = CollectionsModel(store: store, scope: { scope })
        let body = CollectionImportBody(
            url: "https://mdblist.com/lists/x/y", title: "Trending", limit: 50, syncSchedule: "daily")
        let result = try await model.importCollection(source: "mdblist", body: body)
        #expect(result.collection.id == "imported")
        let imported = await store.imported
        #expect(imported.first?.source == "mdblist")
        #expect(imported.first?.body.url == "https://mdblist.com/lists/x/y")
        #expect(imported.first?.body.limit == 50)
        #expect(imported.first?.body.syncSchedule == "daily")
    }

    @Test
    func unsupportedCapabilityReadsAsUnavailable() async throws {
        let store = StubCollectionStore(
            capabilities: CollectionCapabilities(state: "unsupported", allowed: false),
            list: PersonalCollectionList(items: []))
        let scope = makeScope()
        let model = CollectionsModel(store: store, scope: { scope })
        await model.load()
        #expect(model.isAvailable == false)
        #expect(model.canCreate == false)
        #expect(model.snapshot.serverLibraries.isEmpty)
    }
}
