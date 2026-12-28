//
//  WebSessionController+CollectionEditor.swift
//  Astrid
//
//  One collection's detail and editor commands, the title page's "Also in"
//  row and the shared payload helpers for the collections bridge.
//

import Foundation

extension WebSessionController {

    // MARK: - Detail / editor

    /// `collections.detail`: opens (or re-reads) one collection's page.
    func handleCollectionDetail(_ payload: [String: WebJSON]?) async throws -> WebCollectionDetailState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "source", "force"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let source = fields["source"]?.stringValue ?? "user"
        if collectionCapabilities == nil {
            _ = try? await handleCollectionCapabilities(nil)
        }
        let model = collectionEditor(source: source, collectionID: collectionID)
        if fields["force"]?.boolValue() ?? false {
            await model.reload()
        } else {
            await model.load()
        }
        // The collection's poster is served by the list reads, not by
        // `getCollection` (`docs/collections-api.md`, "Posters"), and the URL
        // is presigned and short-lived: re-read the list as the page opens so
        // its row carries a current poster.
        if model.isPersonal {
            let listModel = currentCollectionsModel()
            if listModel.loading == .loaded {
                await listModel.refreshList()
            } else {
                await listModel.load()
            }
        }
        return collectionDetailState(model)
    }

    /// `collections.more`: reads the next page of a collection's titles.
    func handleCollectionMore(_ payload: [String: WebJSON]?) async throws -> WebCollectionDetailState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "source"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let source = fields["source"]?.stringValue ?? "user"
        let model = collectionEditor(source: source, collectionID: collectionID)
        await model.loadMoreItems()
        return collectionDetailState(model)
    }

    func collectionDetailState(_ model: CollectionEditorModel) -> WebCollectionDetailState {
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
        }
        let capabilities = model.editingCapabilities ?? collectionCapabilities
        let creatorName = model.collection.flatMap { collection -> String? in
            guard !model.isOwner else { return nil }
            return profileModel?.profiles.first(where: { $0.id == collection.creatorProfileID })?.name
        }
        // `getCollection` / `updateCollection` carry no `poster_url` by
        // contract (docs/collections-api.md, "Posters"): the presigned poster
        // lives in the list. Merge the list's poster onto the record so the
        // collection's page and editor show the uploaded or collage artwork.
        let listedPoster = model.collection.flatMap { collection in
            listedCollection(id: collection.id)
        }
        let webCollection = model.collection.map { collection in
            var merged = collection
            if merged.posterURL?.isEmpty != false, let listedPoster {
                merged = collection.withPoster(
                    url: listedPoster.posterURL, isCollage: listedPoster.posterIsCollage)
            }
            return WebCollectionMapper.collection(
                merged,
                actingProfileID: model.actingProfileID,
                creatorName: creatorName,
                baseURL: artworkServerBaseURL)
        }
        return WebCollectionDetailState(
            loading: Self.loadingState(for: model.loading),
            failure: failure,
            source: model.source,
            collectionID: model.collectionID,
            collection: webCollection,
            serverCollection: nil,
            canEdit: model.isOwner,
            capabilities: WebCollectionMapper.capabilities(capabilities),
            items: model.items.map {
                WebCollectionMapper.item(
                    $0, canRemove: model.isOwner && model.isManual,
                    baseURL: artworkServerBaseURL)
            },
            itemsLoading: model.itemsLoading,
            itemsError: model.itemsError,
            total: model.total,
            totalExact: model.totalExact,
            hasMoreItems: model.hasMoreItems,
            isLoadingMoreItems: model.isLoadingMoreItems,
            busyItemIDs: Array(model.busyItemIDs).sorted(),
            itemsOrder: model.itemsOrder,
            isSaving: model.isSaving,
            errorMessage: model.errorMessage,
            // Read first: taking the notice clears it.
            noticeIsWarning: model.noticeIsWarning,
            notice: model.takeNotice(),
            hasConflict: model.hasConflict,
            preview: WebCollectionMapper.preview(model.preview, baseURL: artworkServerBaseURL),
            previewLoading: model.previewLoading,
            previewError: model.previewError,
            searchQuery: model.searchQuery,
            searchResults: model.searchResults.map {
                WebCollectionMapper.searchResult($0, baseURL: artworkServerBaseURL)
            },
            searchLoading: model.rechercheLoading
        )
    }

    /// The collection's row from the Collections page's list (own or shared),
    /// where the server returns its poster URL and `poster_is_collage`.
    func listedCollection(id: String) -> PersonalCollection? {
        guard let snapshot = collectionsModel?.snapshot else { return nil }
        if let own = snapshot.own.first(where: { $0.id == id }) { return own }
        for group in snapshot.shared {
            if let shared = group.collections.first(where: { $0.id == id }) { return shared }
        }
        return nil
    }

    /// `collections.saveDraft`: updates the editor's draft (without saving).
    /// Answers the refreshed detail state so the preview and save bar follow.
    func handleCollectionDraft(_ payload: [String: WebJSON]?) async throws -> WebCollectionDetailState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "source", "draft", "preview"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let source = fields["source"]?.stringValue ?? "user"
        let model = collectionEditor(source: source, collectionID: collectionID)
        let draftPayload = try Self.decodeField(fields, "draft", as: WebCollectionDraft.self)
        model.draft = CollectionDraft(web: draftPayload)
        if fields["preview"]?.boolValue() ?? false {
            await model.runPreview()
        }
        return collectionDetailState(model)
    }

    /// `collections.update`: saves the draft's changed fields under the
    /// record's ETag. The draft travels with the command when supplied.
    func handleCollectionUpdate(_ payload: [String: WebJSON]?) async throws -> WebCollectionDetailState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "source", "draft"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let source = fields["source"]?.stringValue ?? "user"
        let model = collectionEditor(source: source, collectionID: collectionID)
        if let rawDraft = fields["draft"] {
            let draftPayload = try Self.decodeValue(rawDraft, as: WebCollectionDraft.self)
            model.draft = CollectionDraft(web: draftPayload)
        }
        await model.save()
        if model.errorMessage == nil { await collectionsDidChange() }
        return collectionDetailState(model)
    }

    /// `collections.discardDraft`: discards the unsaved draft edits.
    func handleCollectionDiscard(_ payload: [String: WebJSON]?) async throws -> WebCollectionDetailState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "source"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let source = fields["source"]?.stringValue ?? "user"
        let model = collectionEditor(source: source, collectionID: collectionID)
        model.discardDraft()
        return collectionDetailState(model)
    }

    /// `collections.addItem`: adds a title to the manual collection.
    func handleCollectionAddItem(_ payload: [String: WebJSON]?) async throws -> WebCollectionDetailState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "itemID", "source"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let itemID = try Self.stringField(fields, "itemID")
        let source = fields["source"]?.stringValue ?? "user"
        let model = collectionEditor(source: source, collectionID: collectionID)
        await model.addItem(itemID)
        if model.errorMessage == nil { await collectionsDidChange() }
        return collectionDetailState(model)
    }

    /// `collections.removeItem`: removes a title from the manual collection.
    func handleCollectionRemoveItem(_ payload: [String: WebJSON]?) async throws -> WebCollectionDetailState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "itemID", "source"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let itemID = try Self.stringField(fields, "itemID")
        let source = fields["source"]?.stringValue ?? "user"
        let model = collectionEditor(source: source, collectionID: collectionID)
        await model.removeItem(itemID)
        if model.errorMessage == nil { await collectionsDidChange() }
        return collectionDetailState(model)
    }

    /// `collections.reorderItems`: moves a title within the manual order.
    func handleCollectionReorderItems(_ payload: [String: WebJSON]?) async throws -> WebCollectionDetailState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "source", "orderedIDs", "from", "to"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let source = fields["source"]?.stringValue ?? "user"
        let model = collectionEditor(source: source, collectionID: collectionID)
        if let orderedIDs = fields["orderedIDs"]?.arrayValue?.compactMap(\.stringValue) {
            model.applyItemOrder(orderedIDs)
            await model.saveItemOrder()
        } else if let fromIndex = fields["from"]?.intValue, let toIndex = fields["to"]?.intValue {
            await model.reorderItems(from: fromIndex, to: toIndex)
        } else {
            throw WebBridgeError.invalidPayload("reorderItems needs \"from\" and \"to\", or \"orderedIDs\"")
        }
        if model.errorMessage == nil { await collectionsDidChange() }
        return collectionDetailState(model)
    }

    /// `collections.uploadPoster`: uploads a base64 image as the poster.
    func handleCollectionUploadPoster(_ payload: [String: WebJSON]?) async throws -> WebCollectionDetailState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "source", "data", "filename", "contentType"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let source = fields["source"]?.stringValue ?? "user"
        let dataString = try Self.stringField(fields, "data")
        guard let data = Data(base64Encoded: dataString) else {
            throw WebBridgeError.invalidPayload("\"data\" must be base64-encoded image bytes")
        }
        let filename = fields["filename"]?.stringValue ?? "poster"
        let contentType = fields["contentType"]?.stringValue ?? "image/png"
        let model = collectionEditor(source: source, collectionID: collectionID)
        await model.uploadPoster(data: data, filename: filename, contentType: contentType)
        if model.errorMessage == nil {
            // `uploadCollectionPoster` answers the record with the new poster
            // URL (no ETag); `getCollection` and `updateCollection` carry no
            // `poster_url`, and the list read can lag behind an upload. Keep
            // the URL the upload answered while refreshing the record's ETag.
            let uploadedPoster = model.collection?.posterURL
            await collectionsDidChange()
            await model.refreshRecord()
            if let uploadedPoster, !uploadedPoster.isEmpty {
                model.collection = model.collection?.withPoster(url: uploadedPoster, isCollage: false)
            }
        }
        return collectionDetailState(model)
    }

    /// `collections.removePoster`: removes the uploaded poster.
    func handleCollectionRemovePoster(_ payload: [String: WebJSON]?) async throws -> WebCollectionDetailState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "source"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let source = fields["source"]?.stringValue ?? "user"
        let model = collectionEditor(source: source, collectionID: collectionID)
        await model.removePoster()
        if model.errorMessage == nil { await collectionsDidChange() }
        return collectionDetailState(model)
    }

    /// `collections.sync`: runs one sync of an imported list.
    func handleCollectionSync(_ payload: [String: WebJSON]?) async throws -> WebCollectionDetailState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "source"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let source = fields["source"]?.stringValue ?? "user"
        let model = collectionEditor(source: source, collectionID: collectionID)
        _ = await model.sync()
        if model.errorMessage == nil { await collectionsDidChange() }
        return collectionDetailState(model)
    }

    /// `collections.searchTitles`: searches the viewer's catalog to pick
    /// titles to add to a manual collection.
    func handleCollectionSearchTitles(_ payload: [String: WebJSON]?) async throws -> WebCollectionDetailState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "source", "query"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let source = fields["source"]?.stringValue ?? "user"
        let query = fields["query"]?.stringValue ?? ""
        let model = collectionEditor(source: source, collectionID: collectionID)
        model.searchQuery = query
        await model.searchTitles(query)
        return collectionDetailState(model)
    }

    /// `collections.deleteRecord`: deletes the collection whose editor is
    /// open, answering the refreshed Collections page.
    func handleCollectionDeleteRecord(_ payload: [String: WebJSON]?) async throws -> WebCollectionsState {
        let fields = try Self.requireObject(payload, allowed: ["collectionID", "source"])
        let collectionID = try Self.stringField(fields, "collectionID")
        let source = fields["source"]?.stringValue ?? "user"
        let model = collectionEditor(source: source, collectionID: collectionID)
        let deleted = await model.deleteRecord()
        if !deleted {
            throw WebBridgeError(.internalError, model.errorMessage ?? L10n.string("Could not delete the collection"))
        }
        collectionEditors.removeValue(forKey: "\(source)/\(collectionID)")
        await collectionsDidChange()
        return collectionsState(currentCollectionsModel())
    }

    // MARK: - Title page "Also in"

    /// `collections.titleCollections`: the collections a title's page lists
    /// under "Also in" (`listCatalogItemCollections`).
    func handleTitleCollections(_ payload: [String: WebJSON]?) async throws -> WebTitleCollectionsState {
        let fields = try Self.requireObject(payload, allowed: ["itemID"])
        let itemID = try Self.stringField(fields, "itemID")
        guard let home = homeModel, let scope = await home.scope() else {
            return WebTitleCollectionsState(
                itemID: itemID, loading: .failed, errorMessage: nil, collections: [], previewItems: [])
        }
        do {
            let client = collectionsClient ?? HomeClient()
            let result = try await client.itemCollections(itemID: itemID, scope)
            return WebTitleCollectionsState(
                itemID: itemID,
                loading: .loaded,
                errorMessage: nil,
                collections: result.items.map {
                    WebCollectionMapper.serverCollection($0, baseURL: artworkServerBaseURL)
                },
                previewItems: result.previewItems.map {
                    WebFeatureMapper.card($0, baseURL: artworkServerBaseURL)
                })
        } catch let error as SiloAPIError where Self.isUnsupportedCapability(error) {
            return WebTitleCollectionsState(
                itemID: itemID, loading: .unavailable, errorMessage: nil, collections: [], previewItems: [])
        } catch {
            return WebTitleCollectionsState(
                itemID: itemID, loading: .failed,
                errorMessage: LoadFailure.describe(error).message, collections: [], previewItems: [])
        }
    }

    // MARK: - Payload helpers

    static func loadingState(for loading: CollectionsModel.Loading) -> WebLoadingState {
        switch loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }

    static func loadingState(for loading: CollectionEditorModel.Loading) -> WebLoadingState {
        switch loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }

    static func stringArrayField(_ fields: [String: WebJSON], _ name: String) throws -> [String] {
        guard case .array(let values)? = fields[name] else {
            throw WebBridgeError.invalidPayload("\"\(name)\" must be an array of strings")
        }
        let strings = values.compactMap(\.stringValue)
        guard strings.count == values.count else {
            throw WebBridgeError.invalidPayload("\"\(name)\" must be an array of strings")
        }
        return strings
    }

    static func decodeField<T: Decodable>(_ fields: [String: WebJSON], _ name: String, as type: T.Type) throws -> T {
        guard let value = fields[name] else {
            throw WebBridgeError.invalidPayload("missing \"\(name)\"")
        }
        return try decodeValue(value, as: type)
    }

    static func decodeValue<T: Decodable>(_ value: WebJSON, as type: T.Type) throws -> T {
        do {
            let data = try JSONEncoder().encode(value)
            return try JSONDecoder().decode(type, from: data)
        } catch let error as WebBridgeError {
            throw error
        } catch {
            throw WebBridgeError.invalidPayload("payload did not match the expected shape")
        }
    }
}

extension WebJSON {
    /// The value as an array, or nil when it is not one.
    var arrayValue: [WebJSON]? {
        if case .array(let values) = self { return values }
        return nil
    }
}
