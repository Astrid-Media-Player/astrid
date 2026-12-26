//
//  CollectionsModelTests.swift
//  AstridTests
//
//  Collections models and bridge: the Collections page model, the collection
//  editor model (ETag-guarded saves, conflicts, item writes), the bridge
//  payloads and the wire requests.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Editor model

/// A scripted `CollectionStore` for the models: answers reads from its
/// fields and records every write.
/// One stored collection record with its strong ETag.
struct StubCollectionRecord {
    var collection: PersonalCollection
    var etag: String?
}

/// One scripted order document and its ETag.
struct StubOrder {
    var order: CollectionOrder
    var etag: String?
}

/// One scripted item-order document and its ETag.
struct StubItemsOrder {
    var order: CollectionItemsOrder
    var etag: String?
}

nonisolated final class StubCollectionStore: CollectionStore, @unchecked Sendable {
    var capabilities: CollectionCapabilities
    var list: PersonalCollectionList
    var records: [String: StubCollectionRecord]
    var catalog: SectionPage
    private var catalogPages: [String?: SectionPage] = [:]
    var preview: PersonalCollectionPreview
    var templates: CollectionTemplateCatalog
    var server: ServerCollectionsPage
    var itemCollections: CatalogItemCollections
    var order: StubOrder
    var itemsOrder: StubItemsOrder
    var searchCards: [CatalogCard]
    /// When set, `update` throws this error (for a 412 conflict test).
    var updateError: SiloAPIError?
    /// The record `uploadPoster` answers (with the new poster URL), when a
    /// test needs the upload answer to differ from the stored record.
    var uploadPosterResult: PersonalCollection?
    // swiftlint:disable large_tuple
    private(set) var updates: [(id: String, body: PersonalCollectionUpdate, ifMatch: String)] = []
    private(set) var addedItems: [(collectionID: String, itemID: String, position: Int)] = []
    private(set) var removedItems: [(collectionID: String, itemID: String)] = []
    private(set) var reorders: [(collectionID: String, orderedIDs: [String], ifMatch: String)] = []
    private(set) var deletes: [(id: String, ifMatch: String)] = []
    private(set) var reorderCalls: [(orderedIDs: [String], ifMatch: String)] = []
    private(set) var catalogQueries: [CollectionCatalogQuery] = []
    private(set) var created: [PersonalCollectionCreate] = []
    private(set) var imported: [(source: String, body: CollectionImportBody)] = []
    // swiftlint:enable large_tuple

    init(
        capabilities: CollectionCapabilities = CollectionCapabilities(state: "available", allowed: true, createDescription: true),
        list: PersonalCollectionList = PersonalCollectionList(items: []),
        records: [String: StubCollectionRecord] = [:],
        catalog: SectionPage = SectionPage(items: [], total: 0, totalExact: true, nextCursor: nil),
        preview: PersonalCollectionPreview = PersonalCollectionPreview(items: [], total: 0),
        templates: CollectionTemplateCatalog = CollectionTemplateCatalog(categories: []),
        server: ServerCollectionsPage = ServerCollectionsPage(libraries: []),
        itemCollections: CatalogItemCollections = CatalogItemCollections(items: [], previewItems: []),
        order: StubOrder = StubOrder(order: CollectionOrder(orderedIDs: []), etag: "\"order-1\""),
        itemsOrder: StubItemsOrder = StubItemsOrder(
            order: CollectionItemsOrder(orderedIDs: []), etag: "\"items-1\""),
        searchCards: [CatalogCard] = []
    ) {
        self.capabilities = capabilities
        self.list = list
        self.records = records
        self.catalog = catalog
        self.preview = preview
        self.templates = templates
        self.server = server
        self.itemCollections = itemCollections
        self.order = order
        self.itemsOrder = itemsOrder
        self.searchCards = searchCards
    }

    func setUpdateError(_ error: SiloAPIError?) { updateError = error }
    func setPreview(_ preview: PersonalCollectionPreview) { self.preview = preview }
    func setCatalog(_ page: SectionPage) { catalog = page }
    func setCatalogPages(_ pages: [String?: SectionPage]) { catalogPages = pages }
    func setList(_ list: PersonalCollectionList) { self.list = list }
    func setRecord(_ record: PersonalCollection, etag: String?) {
        records[record.id] = StubCollectionRecord(collection: record, etag: etag)
    }

    func collectionCapabilities(_ scope: ProfileScope) async throws -> CollectionCapabilities { capabilities }
    func list(containsItem: String?, _ scope: ProfileScope) async throws -> PersonalCollectionList {
        // Items whose record changed (a title added, a rename) read fresh, as
        // the server's list would after the write. The record stands in for
        // `getCollection`, which carries no poster; the list row keeps its
        // poster fields (docs/collections-api.md, "Posters").
        let refreshed = list.items.map { item -> PersonalCollection in
            guard let record = records[item.id]?.collection else { return item }
            if record.posterURL?.isEmpty != false, item.posterURL?.isEmpty == false {
                return record.withPoster(url: item.posterURL, isCollage: item.posterIsCollage)
            }
            return record
        }
        return PersonalCollectionList(items: refreshed, groups: list.groups, page: list.page)
    }
    func collection(id: String, _ scope: ProfileScope) async throws -> (collection: PersonalCollection, etag: String?) {
        guard let record = records[id] else {
            throw SiloAPIError.problem(SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/not_found", title: "Not found",
                status: 404, detail: "", instance: ""))
        }
        return (record.collection, record.etag)
    }
    func items(collectionID: String, cursor: String?, limit: Int, _ scope: ProfileScope) async throws -> PersonalCollectionItemsPage {
        PersonalCollectionItemsPage(items: [])
    }
    func itemsOrder(collectionID: String, _ scope: ProfileScope) async throws -> (order: CollectionItemsOrder, etag: String?) {
        (itemsOrder.order, itemsOrder.etag)
    }
    func catalogItems(_ query: CollectionCatalogQuery, _ scope: ProfileScope) async throws -> SectionPage {
        catalogQueries.append(query)
        return catalogPages[query.cursor] ?? catalog
    }
    func searchTitles(query: String, posterWidth: Int?, _ scope: ProfileScope) async throws -> [CatalogCard] { searchCards }
    func preview(query: SmartQueryDefinition, limit: Int, _ scope: ProfileScope) async throws -> PersonalCollectionPreview { preview }
    func templates(_ scope: ProfileScope) async throws -> CollectionTemplateCatalog { templates }
    func serverCollections(_ scope: ProfileScope) async throws -> ServerCollectionsPage { server }
    func itemCollections(itemID: String, _ scope: ProfileScope) async throws -> CatalogItemCollections { itemCollections }
    func mdbListAccountLists(_ scope: ProfileScope) async throws -> MDBListAccountListCollection {
        MDBListAccountListCollection(configured: false, items: [], page: nil)
    }
    func mdbListSearch(query: String, _ scope: ProfileScope) async throws -> MDBListListCollection {
        MDBListListCollection(configured: false, items: [], page: nil)
    }
    func mdbListTop(_ scope: ProfileScope) async throws -> MDBListListCollection {
        MDBListListCollection(configured: false, items: [], page: nil)
    }
    func collectionOrder(_ scope: ProfileScope) async throws -> (order: CollectionOrder, etag: String?) {
        (order.order, order.etag)
    }

    func create(_ body: PersonalCollectionCreate, _ scope: ProfileScope) async throws -> PersonalCollection {
        created.append(body)
        return PersonalCollection(
            id: "new-id", profileID: "p1", creatorProfileID: "p1", name: body.name,
            description: body.description ?? "", collectionType: body.collectionType ?? "manual",
            isShared: body.isShared ?? false, includeInServerCollections: body.includeInServerCollections ?? false)
    }

    func update(
        id: String, body: PersonalCollectionUpdate, ifMatch: String, _ scope: ProfileScope
    ) async throws -> (collection: PersonalCollection, etag: String?) {
        updates.append((id, body, ifMatch))
        if let updateError { throw updateError }
        let record = records[id]?.collection
            ?? PersonalCollection(id: id, profileID: "p1", creatorProfileID: "p1", name: "")
        let updated = record.copy(name: body.name, description: body.description, isShared: body.isShared)
        records[id] = StubCollectionRecord(collection: updated, etag: "\"etag-2\"")
        return (updated, "\"etag-2\"")
    }

    func delete(id: String, ifMatch: String, _ scope: ProfileScope) async throws {
        deletes.append((id, ifMatch))
    }

    func addItem(
        collectionID: String, itemID: String, position: Int, _ scope: ProfileScope
    ) async throws {
        addedItems.append((collectionID, itemID, position))
        let record = records[collectionID]?.collection
            ?? PersonalCollection(id: collectionID, profileID: "p1", creatorProfileID: "p1", name: "C")
        records[collectionID] = StubCollectionRecord(
            collection: record.copy(itemCount: record.itemCount + 1), etag: "\"etag-item\"")
    }

    func removeItem(collectionID: String, itemID: String, _ scope: ProfileScope) async throws {
        removedItems.append((collectionID, itemID))
    }

    func reorderItems(
        collectionID: String, orderedIDs: [String], ifMatch: String, _ scope: ProfileScope
    ) async throws -> (order: CollectionItemsOrder, etag: String?) {
        reorders.append((collectionID, orderedIDs, ifMatch))
        return (CollectionItemsOrder(orderedIDs: orderedIDs, hasMore: false), "\"items-2\"")
    }

    func reorderCollections(
        orderedIDs: [String], ifMatch: String, _ scope: ProfileScope
    ) async throws -> (order: CollectionOrder, etag: String?) {
        reorderCalls.append((orderedIDs, ifMatch))
        order = StubOrder(order: CollectionOrder(orderedIDs: orderedIDs), etag: "\"order-2\"")
        // The list read after the reorder reflects the new order, as the
        // server's `listCollections` does.
        let byID = Dictionary(uniqueKeysWithValues: list.items.map { ($0.id, $0) })
        let reordered = orderedIDs.compactMap { byID[$0] }
        list = PersonalCollectionList(items: reordered, groups: list.groups, page: list.page)
        return (order.order, order.etag)
    }

    func uploadPoster(
        collectionID: String, data: Data, filename: String, contentType: String, _ scope: ProfileScope
    ) async throws -> (collection: PersonalCollection, etag: String?) {
        if let uploadPosterResult { return (uploadPosterResult, "\"etag-poster\"") }
        let record = records[collectionID]?.collection
            ?? PersonalCollection(id: collectionID, profileID: "p1", creatorProfileID: "p1", name: "C")
        return (record, "\"etag-poster\"")
    }

    func removePoster(collectionID: String, _ scope: ProfileScope) async throws {}
    func sync(collectionID: String, _ scope: ProfileScope) async throws -> CollectionSyncResult {
        CollectionSyncResult(status: "success", itemsMatched: 5)
    }
    func importCollection(
        source: String, body: CollectionImportBody, _ scope: ProfileScope
    ) async throws -> CollectionImportResult {
        imported.append((source, body))
        return CollectionImportResult(
            collection: PersonalCollection(id: "imported", profileID: "p1", creatorProfileID: "p1", name: body.title ?? ""),
            sync: nil)
    }
}

private extension PersonalCollection {
    func copy(
        name: String? = nil, description: String? = nil, isShared: Bool? = nil,
        collectionType: String? = nil, query: WebJSON? = nil, itemCount: Int? = nil
    ) -> PersonalCollection {
        PersonalCollection(
            id: id, profileID: profileID, creatorProfileID: creatorProfileID,
            name: name ?? self.name, description: description ?? self.description,
            collectionType: collectionType ?? self.collectionType, isShared: isShared ?? self.isShared,
            queryDefinition: query ?? queryDefinition, sortConfig: sortConfig,
            displayQueryDefinition: displayQueryDefinition, sortOrder: sortOrder, groupID: groupID,
            sourceURL: sourceURL, syncSchedule: syncSchedule, syncCadence: syncCadence,
            nextSyncAt: nextSyncAt, lastSyncAt: lastSyncAt, lastSyncStatus: lastSyncStatus,
            lastSyncMessage: lastSyncMessage, itemCount: itemCount ?? self.itemCount,
            includeInServerCollections: includeInServerCollections, posterURL: posterURL,
            posterThumbhash: posterThumbhash, posterIsCollage: posterIsCollage,
            createdAt: createdAt, updatedAt: updatedAt, contains: contains)
    }
}

@Suite("Collection editor model")
@MainActor
struct CollectionEditorModelTests {
    private let scope = ProfileScope(
        baseURL: URL(string: "http://10.0.0.2:8090")!, accessToken: "token", profileID: "p1", profileToken: nil)

    private func makeRecord(
        id: String = "c1", name: String = "Rainy days", creator: String = "p1", type: String = "manual",
        query: WebJSON? = nil, itemCount: Int = 2
    ) -> PersonalCollection {
        PersonalCollection(
            id: id, profileID: creator, creatorProfileID: creator, name: name, description: "Wet",
            collectionType: type, queryDefinition: query, itemCount: itemCount)
    }

    private func makeModel(
        store: StubCollectionStore, id: String = "c1", source: String = "user"
    ) -> CollectionEditorModel {
        let model = CollectionEditorModel(
            source: source, collectionID: id, store: store, scope: { [scope] in scope }, posterWidth: { nil })
        model.actingProfileID = "p1"
        return model
    }

    @Test
    func loadReadsTheRecordItsEtagAndItsTitles() async throws {
        let card = CatalogCard(
            id: "movie:heat-1995", kind: "movie", title: "Heat", seriesTitle: nil, seriesID: nil, year: 1995,
            overview: "", genres: [], posterURL: nil, backdropURL: nil, positionSeconds: nil,
            durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil, episodeNumber: nil,
            seasonNumber: nil, userState: nil)
        let store = StubCollectionStore(
            records: ["c1": StubCollectionRecord(collection: makeRecord(), etag: "\"etag-1\"")],
            catalog: SectionPage(items: [card], total: 1, totalExact: true, nextCursor: nil),
            itemsOrder: StubItemsOrder(order: CollectionItemsOrder(orderedIDs: ["movie:heat-1995"]), etag: "\"items-1\""))
        let model = makeModel(store: store)
        await model.load()
        #expect(model.loading == .loaded)
        #expect(model.collection?.name == "Rainy days")
        #expect(model.etag == "\"etag-1\"")
        #expect(model.isOwner)
        #expect(model.items.map(\.id) == ["movie:heat-1995"])
        #expect(model.itemsOrder == ["movie:heat-1995"])
        #expect(model.itemsOrderETag == "\"items-1\"")
    }

    @Test
    func titlesPageFromTheCollectionsOwnCatalogSource() async throws {
        let userStore = StubCollectionStore(records: ["c1": StubCollectionRecord(collection: makeRecord(), etag: "\"e1\"")])
        let userModel = makeModel(store: userStore, id: "c1", source: "user")
        await userModel.load()
        let userQueries = await userStore.catalogQueries
        #expect(userQueries.first?.source == "user")
        // A server (library) collection pages from `library_collection`.
        let serverStore = StubCollectionStore()
        let serverModel = makeModel(store: serverStore, id: "s1", source: "library")
        await serverModel.load()
        let serverQueries = await serverStore.catalogQueries
        #expect(serverQueries.first?.source == "library")
        #expect(serverQueries.first?.collectionID == "s1")
    }

    @Test
    func anotherProfilesSharedCollectionIsReadOnly() async throws {
        let store = StubCollectionStore(records: [
            "c2": StubCollectionRecord(
                collection: makeRecord(id: "c2", name: "Family", creator: "p2"), etag: "\"etag-2\"")
        ])
        let model = makeModel(store: store, id: "c2")
        await model.load()
        #expect(model.isOwner == false)
        #expect(model.isReadOnly)
        await model.addItem("movie:heat-1995")
        await model.removeItem("movie:heat-1995")
        await model.save()
        let added = await store.addedItems
        let removed = await store.removedItems
        let updates = await store.updates
        #expect(added.isEmpty)
        #expect(removed.isEmpty)
        #expect(updates.isEmpty)
    }

    @Test
    func saveSendsTheEtagAndChangedFields() async throws {
        let store = StubCollectionStore(records: ["c1": StubCollectionRecord(collection: makeRecord(), etag: "\"etag-1\"")])
        let model = makeModel(store: store)
        await model.load()
        model.draft?.name = "Sunny days"
        await model.save()
        #expect(model.hasConflict == false)
        #expect(model.errorMessage == nil)
        #expect(model.collection?.name == "Sunny days")
        #expect(model.etag == "\"etag-2\"")
        let updates = await store.updates
        #expect(updates.count == 1)
        #expect(updates[0].ifMatch == "\"etag-1\"")
        #expect(updates[0].body.name == "Sunny days")
        #expect(updates[0].body.description == nil)
    }

    @Test
    func aStaleEtagAnswersAConflictRatherThanOverwriting() async throws {
        let conflict = SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/precondition_failed",
            title: "Precondition failed", status: 412,
            detail: "The resource changed.", instance: ""))
        let store = StubCollectionStore(records: ["c1": StubCollectionRecord(collection: makeRecord(), etag: "\"etag-1\"")])
        await store.setUpdateError(conflict)
        let model = makeModel(store: store)
        await model.load()
        model.draft?.description = "Changed"
        await model.save()
        #expect(model.hasConflict)
        #expect(model.errorMessage != nil)
        // The fresh record's ETag was read back for the next attempt.
        #expect(model.collection != nil)
    }

    @Test
    func addItemAppendsAtTheEndAndRefreshesTheRecordEtag() async throws {
        let store = StubCollectionStore(records: ["c1": StubCollectionRecord(collection: makeRecord(), etag: "\"etag-1\"")])
        let model = makeModel(store: store)
        await model.load()
        await model.addItem("movie:heat-1995")
        let added = await store.addedItems
        #expect(added.count == 1)
        #expect(added[0].collectionID == "c1")
        #expect(added[0].itemID == "movie:heat-1995")
        #expect(added[0].position == 2)
        #expect(model.errorMessage == nil)
        // `addCollectionItem` answers 204: the record's new ETag comes from
        // the re-read after the write.
        #expect(model.etag == "\"etag-item\"")
        #expect(model.collection?.itemCount == 3)
    }

    @Test
    func removeItemRemovesFromTheListAndRefreshes() async throws {
        let card = CatalogCard(
            id: "movie:heat-1995", kind: "movie", title: "Heat", seriesTitle: nil, seriesID: nil, year: 1995,
            overview: "", genres: [], posterURL: nil, backdropURL: nil, positionSeconds: nil,
            durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil, episodeNumber: nil,
            seasonNumber: nil, userState: nil)
        let store = StubCollectionStore(
            records: ["c1": StubCollectionRecord(collection: makeRecord(), etag: "\"etag-1\"")],
            catalog: SectionPage(items: [card], total: 1, totalExact: true, nextCursor: nil))
        let model = makeModel(store: store)
        await model.load()
        await model.removeItem("movie:heat-1995")
        let removed = await store.removedItems
        #expect(removed.first?.itemID == "movie:heat-1995")
        #expect(model.items.isEmpty)
    }

    @Test
    func reorderUsesTheItemOrderEtag() async throws {
        let first = CatalogCard(
            id: "a", kind: "movie", title: "A", seriesTitle: nil, seriesID: nil, year: nil,
            overview: "", genres: [], posterURL: nil, backdropURL: nil, positionSeconds: nil,
            durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil, episodeNumber: nil,
            seasonNumber: nil, userState: nil)
        let second = CatalogCard(
            id: "b", kind: "movie", title: "B", seriesTitle: nil, seriesID: nil, year: nil,
            overview: "", genres: [], posterURL: nil, backdropURL: nil, positionSeconds: nil,
            durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil, episodeNumber: nil,
            seasonNumber: nil, userState: nil)
        let store = StubCollectionStore(
            records: ["c1": StubCollectionRecord(collection: makeRecord(itemCount: 2), etag: "\"etag-1\"")],
            catalog: SectionPage(items: [first, second], total: 2, totalExact: true, nextCursor: nil),
            itemsOrder: StubItemsOrder(order: CollectionItemsOrder(orderedIDs: ["a", "b"]), etag: "\"items-1\""))
        let model = makeModel(store: store)
        await model.load()
        await model.reorderItems(from: 0, to: 2)
        let reorders = await store.reorders
        #expect(reorders.count == 1)
        #expect(reorders[0].orderedIDs == ["b", "a"])
        #expect(reorders[0].ifMatch == "\"items-1\"")
        #expect(model.items.map(\.id) == ["b", "a"])
    }

    @Test
    func smartPreviewSendsTheDraftQueryAndRefusesIncompleteRules() async throws {
        let smartQuery = WebJSON.object([
            "match": .string("all"),
            "groups": .array([.object(["match": .string("all"), "rules": .array([
                .object(["field": .string("genre"), "op": .string("is"), "value": .string("Drama")])
            ])])])
        ])
        let store = StubCollectionStore(
            records: ["c1": StubCollectionRecord(collection: makeRecord(type: "smart", query: smartQuery), etag: "\"etag-1\"")],
            preview: PersonalCollectionPreview(
                items: [PersonalCollectionPreviewItem(contentID: "movie:heat-1995", title: "Heat", type: "movie")],
                total: 1))
        let model = makeModel(store: store)
        await model.load()
        #expect(model.isSmart)
        await model.runPreview()
        #expect(model.preview?.items.count == 1)
        #expect(model.previewError == nil)
        // Clearing the rules makes the preview ask for a rule rather than sending.
        model.draft?.smartQuery.groups = []
        await model.runPreview()
        #expect(model.preview == nil)
        #expect(model.previewError != nil)
    }

    @Test
    func deleteUsesTheRecordEtag() async throws {
        let store = StubCollectionStore(records: ["c1": StubCollectionRecord(collection: makeRecord(), etag: "\"etag-1\"")])
        let model = makeModel(store: store)
        await model.load()
        let deleted = await model.deleteRecord()
        #expect(deleted)
        let deletes = await store.deletes
        #expect(deletes.first?.id == "c1")
        #expect(deletes.first?.ifMatch == "\"etag-1\"")
    }

    @Test
    func searchTitlesReturnsViewerScopedCards() async throws {
        let card = CatalogCard(
            id: "movie:heat-1995", kind: "movie", title: "Heat", seriesTitle: nil, seriesID: nil, year: 1995,
            overview: "", genres: [], posterURL: nil, backdropURL: nil, positionSeconds: nil,
            durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil, episodeNumber: nil,
            seasonNumber: nil, userState: nil)
        let store = StubCollectionStore(
            records: ["c1": StubCollectionRecord(collection: makeRecord(), etag: "\"etag-1\"")],
            searchCards: [card])
        let model = makeModel(store: store)
        await model.searchTitles("heat")
        #expect(model.searchResults.map(\.id) == ["movie:heat-1995"])
    }

}
