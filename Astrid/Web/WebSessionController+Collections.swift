//
//  WebSessionController+Collections.swift
//  Astrid
//
//  The collections bridge: the Collections page (`collections.list`,
//  `collections.capabilities`, `collections.schema`, `collections.reorder`,
//  `collections.discovery`, `collections.mdbSearch`, `collections.create`,
//  `collections.import`), one collection's detail/editor (`collections.detail`,
//  `collections.more`, `collections.update`, `collections.delete`,
//  `collections.addItem`, `collections.removeItem`, `collections.reorderItems`,
//  `collections.uploadPoster`, `collections.removePoster`, `collections.sync`,
//  `collections.previewDraft`, `collections.saveDraft`, `collections.searchTitles`)
//  and the title page's "Also in" row (`collections.titleCollections`).
//
//  Every operation follows `docs/collections-api.md` / `docs/catalog-api.md`
//  and `contracts/api/v2/openapi.json` of
//  https://github.com/Silo-Server/silo-server (inspected 2026-12-15).
//

import Foundation

extension WebSessionController {

    // MARK: - Models

    /// Drops the library pages' Collections-tab caches (and the collection
    /// title grids) so a collection created, edited, shared or deleted shows
    /// on the next visit to a library's Collections tab instead of a stale
    /// list. The Collections page's own model refreshes itself.
    func invalidateLibraryCollections() {
        libraryCollectionsModels = [:]
        let collectionKeys = catalogGridModels.keys.filter { $0.hasPrefix("collection/") }
        for key in collectionKeys { catalogGridModels[key] = nil }
    }

    /// A collection inside the editor changed (a title added or removed, the
    /// details saved, the poster changed, a sync ran): drop the library tab
    /// caches and re-read the Collections page's list so its counts and
    /// records are fresh the moment the editor closes.
    func collectionsDidChange() async {
        invalidateLibraryCollections()
        await collectionsModel?.refreshCollections()
    }

    func currentCollectionsModel() -> CollectionsModel {
        if let collectionsModel { return collectionsModel }
        let model = CollectionsModel(
            store: HomeClient(),
            scope: { [weak self] in
                guard let home = self?.homeModel else { return nil }
                return await home.scope()
            },
            profileName: { [weak self] profileID in
                self?.profileModel?.profiles.first(where: { $0.id == profileID })?.name
            }
        )
        model.profileID = homeModel?.profile.id ?? ""
        collectionsModel = model
        return model
    }

    func collectionEditor(source: String, collectionID: String) -> CollectionEditorModel {
        let key = "\(source)/\(collectionID)"
        if let existing = collectionEditors[key] { return existing }
        let model = CollectionEditorModel(
            source: source,
            collectionID: collectionID,
            store: HomeClient(),
            scope: { [weak self] in
                guard let home = self?.homeModel else { return nil }
                return await home.scope()
            },
            posterWidth: { [weak self] in self?.homeModel?.posterWidth() }
        )
        model.actingProfileID = homeModel?.profile.id ?? ""
        model.editingCapabilities = collectionCapabilities
        collectionEditors[key] = model
        return model
    }

    // MARK: - Capabilities / schema

    /// `collections.capabilities`: the server's collection feature document.
    func handleCollectionCapabilities(_ payload: [String: WebJSON]?) async throws -> WebCollectionCapabilities {
        _ = try Self.requireObject(payload, allowed: [])
        guard let home = homeModel, let scope = await home.scope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let reader: any CollectionCapabilityReading = collectionCapabilitiesReader ?? HomeClient()
        do {
            let capabilities = try await reader.collectionCapabilities(scope)
            if homeModel === home { applyCollectionCapabilities(capabilities) }
            return WebCollectionMapper.capabilities(capabilities) ?? Self.emptyCollectionCapabilities
        } catch let error as SiloAPIError where Self.isUnsupportedCapability(error) {
            let unsupported = CollectionCapabilities(state: "unsupported", allowed: false)
            if homeModel === home { applyCollectionCapabilities(unsupported) }
            return Self.emptyCollectionCapabilities
        }
    }

    static let emptyCollectionCapabilities = WebCollectionCapabilities(
        available: false, state: "unsupported", canCreate: false, loginSharing: false,
        imports: false, importSources: [], artwork: false, itemReorder: false,
        displayFilterFields: [], displayFilterPresets: .init(watched: ["all", "watched", "unwatched"], media: ["all", "movie", "series"]),
        collectionDefaultSort: false, collectionSortPreferences: false, sortPreferenceKinds: [],
        mdblistSearch: false, mdblistAccountLists: false, mdblistAccountListsConnectable: false,
        syncScheduleEditable: false, containsItem: false, previewPosters: false, posterCollages: false,
        scheduleTimeZone: nil, revision: "")

    /// `collections.schema`: the rule vocabulary and presets the editor form
    /// draws, from the cached capabilities.
    func handleCollectionSchema(_ payload: [String: WebJSON]?) async throws -> WebCollectionSchema {
        let fields = try Self.requireObject(payload, allowed: ["source"])
        let source = fields["source"]?.stringValue ?? "user"
        if collectionCapabilities == nil {
            _ = try? await handleCollectionCapabilities(nil)
        }
        return WebCollectionSchema.build(capabilities: collectionCapabilities, isPersonal: source == "user",
            ratingSources: await shownRatingSources())
    }

    // MARK: - List

    /// `collections.list`: the Collections page's payload.
    func handleCollectionsList(_ payload: [String: WebJSON]?) async throws -> WebCollectionsState {
        let fields = try Self.requireObject(payload, allowed: ["force"])
        if fields["force"]?.boolValue() ?? false {
            await collectionsModel?.reload()
        }
        let model = currentCollectionsModel()
        await model.load()
        return collectionsState(model)
    }

    func collectionsState(_ model: CollectionsModel) -> WebCollectionsState {
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
        }
        let snapshot = model.snapshot
        if let capabilities = snapshot.capabilities {
            applyCollectionCapabilities(capabilities)
        }
        return WebCollectionsState(
            loading: Self.loadingState(for: model.loading),
            failure: failure,
            capabilities: WebCollectionMapper.capabilities(snapshot.capabilities),
            own: snapshot.own.map { collection in
                let creatorName = collection.creatorProfileID.isEmpty
                    ? nil : snapshot.profileNames[collection.creatorProfileID]
                return WebCollectionMapper.collection(
                    collection, actingProfileID: snapshot.actingProfileID, creatorName: creatorName,
                    baseURL: artworkServerBaseURL)
            },
            shared: snapshot.shared.map { group in
                WebSharedCollectionGroup(
                    creatorProfileID: group.creatorProfileID,
                    creatorName: snapshot.profileNames[group.creatorProfileID] ?? model.creatorName(group.creatorProfileID),
                    collections: group.collections.map { collection in
                        WebCollectionMapper.collection(
                            collection, actingProfileID: snapshot.actingProfileID,
                            creatorName: snapshot.profileNames[group.creatorProfileID]
                                ?? model.creatorName(group.creatorProfileID),
                            baseURL: artworkServerBaseURL)
                    }
                )
            },
            serverLibraries: snapshot.serverLibraries.map { library in
                WebServerCollectionLibrary(
                    libraryID: library.libraryID, libraryName: library.libraryName,
                    totalCount: library.totalCount,
                    collections: library.collections.map {
                        WebCollectionMapper.serverCollection($0, baseURL: artworkServerBaseURL)
                    })
            }
        )
    }

    /// `collections.reorder`: saves the acting profile's own collection order.
    func handleCollectionsReorder(_ payload: [String: WebJSON]?) async throws -> WebCollectionsState {
        let fields = try Self.requireObject(payload, allowed: ["orderedIDs"])
        let orderedIDs = try Self.stringArrayField(fields, "orderedIDs")
        let model = currentCollectionsModel()
        do {
            try await model.reorderOwn(orderedIDs: orderedIDs)
        } catch {
            throw WebBridgeError(.internalError, CollectionEditorModel.describe(error))
        }
        return collectionsState(model)
    }

    /// `collections.delete`: deletes an own collection from the list. Reads
    /// the record for its strong ETag first (`deleteCollection` is guarded by
    /// `If-Match`), then deletes and answers the refreshed list.
    func handleCollectionsDelete(_ payload: [String: WebJSON]?) async throws -> WebCollectionsState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID"])
        let collectionID = try Self.stringField(fields, "collectionID")
        guard let home = homeModel, let scope = await home.scope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let model = currentCollectionsModel()
        do {
            let client = HomeClient()
            let record = try await client.collection(id: collectionID, scope)
            guard let etag = record.etag else {
                throw SiloAPIError.problem(SiloProblem(
                    type: "https://siloserver.org/docs/api/v2/problems/precondition_required",
                    title: L10n.string("Precondition required"), status: 428,
                    detail: L10n.string("The server did not send an ETag for the collection."), instance: ""))
            }
            try await model.delete(id: collectionID, ifMatch: etag)
            invalidateLibraryCollections()
        } catch {
            throw WebBridgeError(.internalError, CollectionEditorModel.describe(error))
        }
        collectionEditors.removeValue(forKey: "user/\(collectionID)")
        collectionEditors.removeValue(forKey: "library/\(collectionID)")
        return collectionsState(model)
    }

    /// `collections.setShared`: turns "Show to other profiles" on or off from
    /// a list card. Reads the record + ETag, sends the guarded
    /// `updateCollection`, and answers the refreshed list.
    func handleCollectionsSetShared(_ payload: [String: WebJSON]?) async throws -> WebCollectionsState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "shared"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let shared = try Self.boolField(fields, "shared")
        guard let home = homeModel, let scope = await home.scope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let model = currentCollectionsModel()
        do {
            let client = HomeClient()
            let record = try await client.collection(id: collectionID, scope)
            guard let etag = record.etag else {
                throw SiloAPIError.problem(SiloProblem(
                    type: "https://siloserver.org/docs/api/v2/problems/precondition_required",
                    title: L10n.string("Precondition required"), status: 428,
                    detail: L10n.string("The server did not send an ETag for the collection."), instance: ""))
            }
            var body = PersonalCollectionUpdate()
            body.isShared = shared
            _ = try await client.update(id: collectionID, body: body, ifMatch: etag, scope)
            invalidateLibraryCollections()
            await model.refreshCollections()
        } catch {
            throw WebBridgeError(.internalError, CollectionEditorModel.describe(error))
        }
        if let editor = collectionEditors["user/\(collectionID)"] {
            await editor.reload()
        }
        return collectionsState(model)
    }

    /// `collections.create`: creates a manual or smart collection from the
    /// form draft. Staged titles are added by the caller after the id lands
    /// (`collections.addItem`).
    func handleCollectionsCreate(_ payload: [String: WebJSON]?) async throws -> WebCollection {
        let fields = try Self.requireObject(payload, allowed: ["draft", "posterURL"])
        let draftPayload = try Self.decodeField(fields, "draft", as: WebCollectionDraft.self)
        let draft = CollectionDraft(web: draftPayload)
        let capabilities = collectionCapabilities
        let trimmedName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw WebBridgeError.invalidPayload("\"name\" must not be empty")
        }
        if draft.isSmart, !draft.smartQuery.hasCompleteRule {
            throw WebBridgeError.invalidPayload("A smart collection needs at least one complete rule")
        }
        var body = PersonalCollectionCreate(
            name: trimmedName,
            collectionType: draft.isSmart ? "smart" : "manual",
            isShared: capabilities?.loginSharing == true ? draft.isShared : nil,
            includeInServerCollections: draft.includeInServerCollections,
            queryDefinition: draft.isSmart ? draft.smartQuery.json : nil,
            displayQueryDefinition: draft.displayFilter.json,
            sortConfig: Self.sortConfig(field: draft.sortField, order: draft.sortOrder)
        )
        if capabilities?.createDescription ?? true {
            body.description = draft.description
        }
        if let posterURL = fields["posterURL"]?.stringValue, !posterURL.isEmpty {
            body.posterSourceURL = posterURL
        }
        let model = currentCollectionsModel()
        do {
            let created = try await model.create(body)
            invalidateLibraryCollections()
            return WebCollectionMapper.collection(
                created, actingProfileID: model.snapshot.actingProfileID, creatorName: nil,
                baseURL: artworkServerBaseURL)
        } catch {
            throw WebBridgeError(.internalError, CollectionEditorModel.describe(error))
        }
    }

    private static func sortConfig(field: String, order: String) -> WebJSON? {
        guard !field.isEmpty else { return nil }
        var object: [String: WebJSON] = ["field": .string(field)]
        if !order.isEmpty { object["order"] = .string(order) }
        return .object(object)
    }

    // MARK: - Discovery / import

    /// `collections.discovery`: the Synced list step's templates, the
    /// profile's MDBList account lists and MDBList's top lists.
    func handleCollectionsDiscovery(_ payload: [String: WebJSON]?) async throws -> WebCollectionDiscoveryState {
        _ = try Self.requireObject(payload, allowed: [])
        let model = currentCollectionsModel()
        await model.load()
        await model.loadDiscovery()
        return discoveryState(model)
    }

    /// `collections.mdbSearch`: MDBList free-text list search.
    func handleCollectionsMDBSearch(_ payload: [String: WebJSON]?) async throws -> WebCollectionDiscoveryState {
        let fields = try Self.requireObject(payload, allowed: ["query"])
        let query = fields["query"]?.stringValue ?? ""
        let model = currentCollectionsModel()
        await model.searchMDBLists(query)
        return discoveryState(model)
    }

    func discoveryState(_ model: CollectionsModel) -> WebCollectionDiscoveryState {
        let caps = model.snapshot.capabilities
        let sources = caps?.importSources ?? []
        let templates = model.snapshot.templates.filter { $0.isPickable(importSources: sources) }
        return WebCollectionDiscoveryState(
            schema: WebCollectionDiscoveryState.schemaVersion,
            loading: model.isLoadingDiscovery,
            errorMessage: model.discoveryError,
            templates: templates.map(WebCollectionMapper.template),
            accountLists: model.accountLists.map(WebCollectionMapper.accountList),
            accountListsConfigured: model.accountListsConfigured,
            topLists: model.topLists.map(WebCollectionMapper.list),
            topListsConfigured: model.topListsConfigured,
            searchResults: model.searchResults.map(WebCollectionMapper.list),
            searchConfigured: model.searchConfigured,
            isSearching: model.isSearching
        )
    }

    /// `collections.import`: creates a synced list from an MDBList link, a
    /// TMDB list link or a TMDB preset.
    func handleCollectionsImport(_ payload: [String: WebJSON]?) async throws -> WebCollection {
        let fields = try Self.requireObject(payload, allowed: [
            "source", "url", "title", "description", "preset", "mediaType", "timeWindow",
            "limit", "syncSchedule", "posterURL", "isShared", "libraryIDs"
        ])
        let source = try Self.stringField(fields, "source")
        guard ["mdblist", "tmdb", "tmdb_list"].contains(source) else {
            throw WebBridgeError.invalidPayload("\"source\" must be mdblist, tmdb or tmdb_list")
        }
        let title = try Self.stringField(fields, "title")
        let capabilities = collectionCapabilities
        if let capabilities, capabilities.isAvailable, !capabilities.imports {
            throw WebBridgeError(.internalError, L10n.string("This account may not import collections"))
        }
        var body = CollectionImportBody(
            url: fields["url"]?.stringValue,
            preset: fields["preset"]?.stringValue,
            mediaType: fields["mediaType"]?.stringValue,
            timeWindow: fields["timeWindow"]?.stringValue,
            title: title,
            description: fields["description"]?.stringValue,
            isShared: capabilities?.loginSharing == true ? (fields["isShared"]?.boolValue() ?? false) : nil,
            limit: fields["limit"]?.intValue,
            syncSchedule: fields["syncSchedule"]?.stringValue,
            posterURL: fields["posterURL"]?.stringValue
        )
        if let libraryIDs = fields["libraryIDs"]?.arrayValue { body.libraryIDs = libraryIDs.compactMap(\.stringValue) }
        let model = currentCollectionsModel()
        do {
            let result = try await model.importCollection(source: source, body: body)
            invalidateLibraryCollections()
            return WebCollectionMapper.collection(
                result.collection, actingProfileID: model.snapshot.actingProfileID, creatorName: nil,
                baseURL: artworkServerBaseURL)
        } catch {
            throw WebBridgeError(.internalError, CollectionEditorModel.describe(error))
        }
    }

}
