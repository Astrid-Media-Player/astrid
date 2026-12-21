//
//  CollectionsModel.swift
//  Astrid
//
//  The Collections page's model: the acting profile's own collections, the
//  collections other profiles on the login shared with it, the server
//  (library) collections, the server's collection capabilities and the
//  import templates and MDBList discovery lists the "New collection" flow
//  offers.
//
//  Reads follow `docs/collections-api.md` and `docs/catalog-api.md` of
//  https://github.com/Silo-Server/silo-server (inspected 2026-12-15):
//  `getCollectionCapabilities`, `listCollections`, `listServerCollections`,
//  `listCollectionTemplates`, `listMyMDBListLists`, `searchMDBListLists`,
//  `listTopMDBListLists`, `getCollectionOrder`/`reorderCollections` and the
//  three import operations.
//

import Foundation
import Observation

@MainActor
@Observable
final class CollectionsModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    /// The collections page payload, split the way the page draws it.
    struct Snapshot: Equatable, Sendable {
        /// The acting profile's own collections, in its order.
        var own: [PersonalCollection] = []
        /// Other profiles' shared collections, grouped by creator, each in its
        /// creator's order. The outer array is in the login's profile order.
        var shared: [SharedGroup] = []
        /// Server collections grouped by library.
        var serverLibraries: [ServerCollectionLibrary] = []
        var capabilities: CollectionCapabilities?
        var templates: [CollectionTemplate] = []
        var importSources: [String] = []
        /// The profile list's names, for labelling shared collections "by Name".
        var profileNames: [String: String] = [:]
        /// The acting profile's id.
        var actingProfileID: String = ""
    }

    struct SharedGroup: Equatable, Sendable, Identifiable {
        let creatorProfileID: String
        var collections: [PersonalCollection]
        var id: String { creatorProfileID }
    }

    private(set) var loading: Loading = .idle
    private(set) var snapshot = Snapshot()
    private(set) var isLoadingDiscovery = false
    private(set) var discoveryError: String?
    private(set) var accountLists: [MDBListAccountList] = []
    private(set) var accountListsConfigured = false
    private(set) var topLists: [MDBListList] = []
    private(set) var topListsConfigured = false
    private(set) var searchResults: [MDBListList] = []
    private(set) var searchConfigured = true
    private(set) var isSearching = false
    /// The profile the snapshot belongs to.
    var profileID: String = ""

    @ObservationIgnored private let store: any CollectionStore
    @ObservationIgnored private let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored private let profileName: @MainActor (String) -> String?
    @ObservationIgnored private var loadTask: Task<Void, Never>?

    init(
        store: any CollectionStore,
        scope: @escaping @MainActor () async -> ProfileScope?,
        profileName: @escaping @MainActor (String) -> String? = { _ in nil }
    ) {
        self.store = store
        self.scope = scope
        self.profileName = profileName
    }

    var isAvailable: Bool { snapshot.capabilities?.isAvailable ?? false }
    var canCreate: Bool { snapshot.capabilities?.createDescription ?? false }
    var importSources: [String] { snapshot.importSources }
    var isEmpty: Bool {
        loading == .loaded && snapshot.own.isEmpty && snapshot.shared.isEmpty
            && snapshot.serverLibraries.allSatisfy { $0.collections.isEmpty }
    }
    var hasAnyCollections: Bool { !snapshot.own.isEmpty || !snapshot.shared.isEmpty }

    /// The name shown for a shared collection's creator: the login's profile
    /// list name, falling back to "another profile".
    func creatorName(_ profileID: String) -> String? {
        if let cached = snapshot.profileNames[profileID], !cached.isEmpty { return cached }
        return profileName(profileID)
    }

    /// Loads the page once; a second caller waits for the first read.
    func load() async {
        guard loading != .loaded else { return }
        if let loadTask {
            await loadTask.value
            return
        }
        loading = .loading
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetch()
        }
        loadTask = task
        await task.value
        if loadTask == task { loadTask = nil }
    }

    /// Re-reads the page from the server (after a create, delete or sync).
    func reload() async {
        loadTask?.cancel()
        loadTask = nil
        loading = .idle
        await load()
    }

    /// Re-reads just the collection list, keeping the capabilities, server
    /// collections and templates already known. Used when a collection page
    /// opens: the list is where the server returns the presigned poster URL,
    /// and a fresh row keeps that URL current.
    func refreshList() async {
        guard let scope = await scope() else { return }
        do {
            let list = try await store.list(containsItem: nil, scope)
            var capabilities = snapshot.capabilities
            if capabilities == nil { capabilities = try await store.collectionCapabilities(scope) }
            guard let capabilities else { return }
            apply(capabilities: capabilities, list: list, server: snapshot.serverLibraries)
            if loading != .loaded { loading = .loaded }
        } catch {
            if Self.isCancellation(error) { return }
        }
    }

    /// Re-reads the collection list (own + shared + server) without dropping
    /// the capabilities or templates the page already knows.
    func refreshCollections() async {
        guard let scope = await scope() else { return }
        do {
            let capabilities = try await store.collectionCapabilities(scope)
            let list = try await store.list(containsItem: nil, scope)
            var server: [ServerCollectionLibrary] = []
            if capabilities.isAvailable {
                server = (try? await store.serverCollections(scope).libraries) ?? snapshot.serverLibraries
            }
            apply(capabilities: capabilities, list: list, server: server)
            loading = .loaded
        } catch {
            if Self.isCancellation(error) { return }
            if loading != .loaded { loading = .failed(LoadFailure.describe(error)) }
        }
    }

    private func fetch() async {
        guard let scope = await scope() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            let capabilities = try await store.collectionCapabilities(scope)
            let list = try await store.list(containsItem: nil, scope)
            var server: [ServerCollectionLibrary] = []
            var templates: [CollectionTemplate] = []
            if capabilities.isAvailable {
                server = (try? await store.serverCollections(scope).libraries) ?? []
                if capabilities.imports, !capabilities.importSources.isEmpty {
                    templates = Self.flatten((try? await store.templates(scope))?.categories ?? [])
                }
            }
            apply(capabilities: capabilities, list: list, server: server)
            snapshot.templates = templates
            snapshot.importSources = capabilities.isAvailable ? capabilities.importSources : []
            loading = .loaded
        } catch {
            if Self.isCancellation(error) {
                loading = .idle
                return
            }
            loading = .failed(LoadFailure.describe(error))
        }
    }

    private func apply(
        capabilities: CollectionCapabilities, list: PersonalCollectionList, server: [ServerCollectionLibrary]
    ) {
        let actingID = self.profileID.isEmpty
            ? (list.items.first?.profileID ?? "") : self.profileID
        var own: [PersonalCollection] = []
        var sharedByCreator: [String: [PersonalCollection]] = [:]
        var creatorOrder: [String] = []
        for item in list.items {
            let isOwn = item.creatorProfileID == actingID || item.creatorProfileID.isEmpty
            if isOwn {
                own.append(item)
            } else {
                if sharedByCreator[item.creatorProfileID] == nil { creatorOrder.append(item.creatorProfileID) }
                sharedByCreator[item.creatorProfileID, default: []].append(item)
            }
        }
        // Own collections arrive in the profile's order; shared groups follow
        // the login's profile order (the order the server returns them in).
        let shared = creatorOrder.map { id in
            SharedGroup(creatorProfileID: id, collections: sharedByCreator[id] ?? [])
        }
        snapshot = Snapshot(
            own: own,
            shared: shared,
            serverLibraries: server,
            capabilities: capabilities,
            templates: snapshot.templates,
            importSources: snapshot.importSources,
            profileNames: snapshot.profileNames,
            actingProfileID: actingID
        )
    }

    private static func flatten(_ categories: [CollectionTemplateCategory]) -> [CollectionTemplate] {
        categories.flatMap(\.templates)
    }

    // MARK: - Discovery (synced lists)

    /// Loads the "Synced list" step's picks: the profile's own MDBList lists
    /// and MDBList's most-liked lists, when the capabilities allow them.
    func loadDiscovery() async {
        guard let scope = await scope(), let caps = snapshot.capabilities else { return }
        isLoadingDiscovery = true
        discoveryError = nil
        defer { isLoadingDiscovery = false }
        if caps.mdblistAccountLists {
            if let mine = try? await store.mdbListAccountLists(scope) {
                accountLists = mine.items
                accountListsConfigured = mine.configured
            }
        }
        if caps.mdblistSearch {
            if let top = try? await store.mdbListTop(scope) {
                topLists = top.items
                topListsConfigured = top.configured
            }
        }
    }

    /// `searchMDBListLists`: free-text search over MDBList lists.
    func searchMDBLists(_ query: String) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scope = await scope(), !trimmed.isEmpty else {
            searchResults = []
            return
        }
        isSearching = true
        defer { isSearching = false }
        do {
            let result = try await store.mdbListSearch(query: trimmed, scope)
            searchResults = result.items
            searchConfigured = result.configured
        } catch {
            searchResults = []
            discoveryError = LoadFailure.describe(error).message
        }
    }

    // MARK: - Create / import / delete / order

    /// `createCollection`: creates a manual or smart collection and returns
    /// the new record (the editor then adds any staged titles).
    func create(_ body: PersonalCollectionCreate) async throws -> PersonalCollection {
        guard let scope = await scope() else { throw SiloAPIError.network(URLError(.userAuthenticationRequired)) }
        let created = try await store.create(body, scope)
        await refreshCollections()
        return created
    }

    /// `importMDBListCollection` / `importTMDBCollection` / `importTMDBListCollection`.
    func importCollection(source: String, body: CollectionImportBody) async throws -> CollectionImportResult {
        guard let scope = await scope() else { throw SiloAPIError.network(URLError(.userAuthenticationRequired)) }
        let result = try await store.importCollection(source: source, body: body, scope)
        await refreshCollections()
        return result
    }

    /// `deleteCollection` with the ETag the caller read for the record.
    func delete(id: String, ifMatch: String) async throws {
        guard let scope = await scope() else { throw SiloAPIError.network(URLError(.userAuthenticationRequired)) }
        try await store.delete(id: id, ifMatch: ifMatch, scope)
        await refreshCollections()
    }

    /// `reorderCollections`: saves the acting profile's own collection order.
    /// Reads the current order first for its ETag, then replaces it.
    func reorderOwn(orderedIDs: [String]) async throws {
        guard let scope = await scope() else { throw SiloAPIError.network(URLError(.userAuthenticationRequired)) }
        let current = try await store.collectionOrder(scope)
        guard let etag = current.etag else {
            throw SiloAPIError.problem(SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/precondition_required",
                title: L10n.string("Precondition required"), status: 428,
                detail: L10n.string("The server did not send an ETag for the collection order."), instance: ""))
        }
        let result = try await store.reorderCollections(orderedIDs: orderedIDs, ifMatch: etag, scope)
        let byID = Dictionary(uniqueKeysWithValues: snapshot.own.map { ($0.id, $0) })
        var reordered: [PersonalCollection] = []
        for id in result.order.orderedIDs {
            if let item = byID[id] { reordered.append(item) }
        }
        // Keep any own collection the server's order did not name (defensive).
        for item in snapshot.own where !result.order.orderedIDs.contains(item.id) {
            reordered.append(item)
        }
        snapshot.own = reordered
        await refreshCollections()
    }

    nonisolated static func isCancellation(_ error: Error) -> Bool {
        if case .network(let urlError) = error as? SiloAPIError, urlError.code == .cancelled { return true }
        return error is CancellationError
    }
}
