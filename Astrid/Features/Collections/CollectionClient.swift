//
//  CollectionClient.swift
//  Astrid
//
//  The Silo v2 collections operations Astrid calls. Every path, method and
//  body mirrors `contracts/api/v2/openapi.json` (inspected 2026-12-15) and
//  `docs/collections-api.md` / `docs/catalog-api.md`:
//
//    getCollectionCapabilities   GET    /api/v2/collections/capabilities
//    listCollections             GET    /api/v2/collections[?contains_item=]
//    createCollection            POST   /api/v2/collections
//    getCollection               GET    /api/v2/collections/{id}        (ETag)
//    updateCollection            PATCH  /api/v2/collections/{id}        (If-Match)
//    deleteCollection            DELETE /api/v2/collections/{id}        (If-Match)
//    getCollectionItems          GET    /api/v2/collections/{id}/items
//    addCollectionItem           PUT    /api/v2/collections/{id}/items/{item_id}
//    removeCollectionItem        DELETE /api/v2/collections/{id}/items/{item_id}
//    getCollectionItemsOrder     GET    /api/v2/collections/{id}/items/order (ETag)
//    reorderCollectionItems      PUT    /api/v2/collections/{id}/items/order (If-Match)
//    uploadCollectionPoster      PUT    /api/v2/collections/{id}/poster (multipart)
//    deleteCollectionImage       DELETE /api/v2/collections/{id}/image
//    previewCollection           POST   /api/v2/collections/preview
//    getCollectionOrder          GET    /api/v2/collections/order      (ETag)
//    reorderCollections          PUT    /api/v2/collections/order      (If-Match)
//    syncCollection              POST   /api/v2/collections/{id}/sync
//    listCollectionTemplates     GET    /api/v2/collections/templates
//    importMDBListCollection     POST   /api/v2/collections/import/mdblist
//    importTMDBCollection        POST   /api/v2/collections/import/tmdb
//    importTMDBListCollection    POST   /api/v2/collections/import/tmdb-list
//    listMyMDBListLists          GET    /api/v2/collections/import/mdblist/mine
//    searchMDBListLists          GET    /api/v2/collections/import/mdblist/search?q=
//    listTopMDBListLists         GET    /api/v2/collections/import/mdblist/top
//    listServerCollections       GET    /api/v2/collections/server
//    listCatalogItemCollections  GET    /api/v2/catalog/items/{id}/collections
//    listCatalogItems            GET    /api/v2/catalog?source=user_collection|library_collection
//
//  Writes that change a collection are guarded by `If-Match` with the strong
//  `ETag` the previous read returned. A stale tag answers
//  `412 precondition_failed` with the current ETag; the editor reports the
//  conflict rather than overwriting.
//

import Foundation

/// What `catalogItems` asks for: a collection's titles as the catalog pages
/// them (`listCatalogItems` with `source=user_collection|library_collection`).
nonisolated struct CollectionCatalogQuery: Equatable, Sendable {
    let source: String
    let collectionID: String
    var cursor: String?
    var limit: Int
    var posterWidth: Int?
}

// MARK: - Reader protocol

/// The collections reads and writes the collections screens make, all with an
/// explicit profile. A protocol lets the models and the session controller be
/// tested without a server.
nonisolated protocol CollectionStore: Sendable {
    func collectionCapabilities(_ scope: ProfileScope) async throws -> CollectionCapabilities
    func list(containsItem: String?, _ scope: ProfileScope) async throws -> PersonalCollectionList
    func collection(id: String, _ scope: ProfileScope) async throws -> (collection: PersonalCollection, etag: String?)
    func items(
        collectionID: String, cursor: String?, limit: Int, _ scope: ProfileScope
    ) async throws -> PersonalCollectionItemsPage
    func itemsOrder(collectionID: String, _ scope: ProfileScope) async throws -> (order: CollectionItemsOrder, etag: String?)
    func catalogItems(_ query: CollectionCatalogQuery, _ scope: ProfileScope) async throws -> SectionPage
    /// The viewer-scoped catalog search used to pick titles to add
    /// (`listCatalogItems` with `q`).
    func searchTitles(query: String, posterWidth: Int?, _ scope: ProfileScope) async throws -> [CatalogCard]
    func preview(query: SmartQueryDefinition, limit: Int, _ scope: ProfileScope) async throws -> PersonalCollectionPreview
    func templates(_ scope: ProfileScope) async throws -> CollectionTemplateCatalog
    func serverCollections(_ scope: ProfileScope) async throws -> ServerCollectionsPage
    func itemCollections(itemID: String, _ scope: ProfileScope) async throws -> CatalogItemCollections
    func mdbListAccountLists(_ scope: ProfileScope) async throws -> MDBListAccountListCollection
    func mdbListSearch(query: String, _ scope: ProfileScope) async throws -> MDBListListCollection
    func mdbListTop(_ scope: ProfileScope) async throws -> MDBListListCollection
    func collectionOrder(_ scope: ProfileScope) async throws -> (order: CollectionOrder, etag: String?)

    // Writes
    func create(_ body: PersonalCollectionCreate, _ scope: ProfileScope) async throws -> PersonalCollection
    func update(
        id: String, body: PersonalCollectionUpdate, ifMatch: String, _ scope: ProfileScope
    ) async throws -> (collection: PersonalCollection, etag: String?)
    func delete(id: String, ifMatch: String, _ scope: ProfileScope) async throws
    /// `addCollectionItem` (`PUT .../items/{item_id}`): answers 204 No
    /// Content. The caller re-reads the collection for its new ETag.
    func addItem(
        collectionID: String, itemID: String, position: Int, _ scope: ProfileScope
    ) async throws
    func removeItem(collectionID: String, itemID: String, _ scope: ProfileScope) async throws
    func reorderItems(
        collectionID: String, orderedIDs: [String], ifMatch: String, _ scope: ProfileScope
    ) async throws -> (order: CollectionItemsOrder, etag: String?)
    func reorderCollections(
        orderedIDs: [String], ifMatch: String, _ scope: ProfileScope
    ) async throws -> (order: CollectionOrder, etag: String?)
    func uploadPoster(
        collectionID: String, data: Data, filename: String, contentType: String, _ scope: ProfileScope
    ) async throws -> (collection: PersonalCollection, etag: String?)
    func removePoster(collectionID: String, _ scope: ProfileScope) async throws
    func sync(collectionID: String, _ scope: ProfileScope) async throws -> CollectionSyncResult
    func importCollection(
        source: String, body: CollectionImportBody, _ scope: ProfileScope
    ) async throws -> CollectionImportResult
}

// MARK: - HomeClient conformance

extension HomeClient: CollectionStore, CollectionCapabilityReading {
    private func collectionURL(_ path: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: path, baseURL: baseURL)
    }

    func encodedCollectionID(_ id: String) -> String {
        // Identifiers are opaque and usually URL-safe; encode anything that
        // could change the path structure.
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        return id.addingPercentEncoding(withAllowedCharacters: allowed) ?? id
    }

    func collectionCapabilities(_ scope: ProfileScope) async throws -> CollectionCapabilities {
        try await get(
            collectionURL("/api/v2/collections/capabilities", baseURL: scope.baseURL),
            scope: scope, decoding: CollectionCapabilities.self,
            operationName: "getCollectionCapabilities"
        )
    }

    func list(containsItem: String?, _ scope: ProfileScope) async throws -> PersonalCollectionList {
        var components = URLComponents(
            url: collectionURL("/api/v2/collections", baseURL: scope.baseURL), resolvingAgainstBaseURL: false)
        if let containsItem, !containsItem.isEmpty {
            components?.queryItems = [URLQueryItem(name: "contains_item", value: containsItem)]
        }
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: PersonalCollectionList.self, operationName: "listCollections")
    }

    func collection(id: String, _ scope: ProfileScope) async throws -> (collection: PersonalCollection, etag: String?) {
        let url = collectionURL("/api/v2/collections/\(encodedCollectionID(id))", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let result = try await sendAuthenticated(request, scope: scope, decoding: PersonalCollection.self,
                                                 operationName: "getCollection")
        return (collection: result.value, etag: result.etag)
    }

    func items(
        collectionID: String, cursor: String?, limit: Int, _ scope: ProfileScope
    ) async throws -> PersonalCollectionItemsPage {
        var components = URLComponents(
            url: collectionURL("/api/v2/collections/\(encodedCollectionID(collectionID))/items", baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false)
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        components?.queryItems = query
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: PersonalCollectionItemsPage.self,
                             operationName: "getCollectionItems")
    }

    func itemsOrder(collectionID: String, _ scope: ProfileScope) async throws -> (order: CollectionItemsOrder, etag: String?) {
        let url = collectionURL("/api/v2/collections/\(encodedCollectionID(collectionID))/items/order", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let result = try await sendAuthenticated(request, scope: scope, decoding: CollectionItemsOrder.self,
                                                 operationName: "getCollectionItemsOrder")
        return (order: result.value, etag: result.etag)
    }

    /// The collection's titles as the catalog lists them (`listCatalogItems`
    /// with `source=user_collection|library_collection`), which is what the
    /// contract uses for a collection's item pages and its "Also in" list.
    func catalogItems(_ query: CollectionCatalogQuery, _ scope: ProfileScope) async throws -> SectionPage {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .catalogBrowse, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false)
        var items = [
            URLQueryItem(name: "limit", value: String(query.limit)),
            URLQueryItem(name: "source", value: query.source == "user" ? "user_collection" : "library_collection"),
            URLQueryItem(name: "collection_id", value: query.collectionID)
        ]
        if let cursor = query.cursor { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let posterWidth = query.posterWidth { items.append(URLQueryItem(name: "poster_width", value: String(posterWidth))) }
        components?.queryItems = items
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let page = try await get(url, scope: scope, decoding: SectionPage.self, operationName: "listCatalogItems")
        return await namingEpisodeGroups(in: page, scope: scope)
    }

    /// `listCatalogItems` with `q=`: the viewer-scoped title search. Only the
    /// titles the profile can see come back, and the personal item route is
    /// the access check when one is added.
    func searchTitles(
        query: String, posterWidth: Int?, _ scope: ProfileScope
    ) async throws -> [CatalogCard] {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .catalogBrowse, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false)
        var items = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "30"),
            URLQueryItem(name: "source", value: "query")
        ]
        if let posterWidth { items.append(URLQueryItem(name: "poster_width", value: String(posterWidth))) }
        components?.queryItems = items
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let page = try await get(url, scope: scope, decoding: SectionPage.self, operationName: "listCatalogItems")
        return page.items.filter { !$0.isEpisode && !$0.kind.isEmpty && $0.kind != "season" }
    }

    func preview(query: SmartQueryDefinition, limit: Int, _ scope: ProfileScope) async throws -> PersonalCollectionPreview {
        let url = collectionURL("/api/v2/collections/preview", baseURL: scope.baseURL)
        let body = CollectionPreviewBody(queryDefinition: query.json, limit: limit)
        return try await sendJSON(url: url, method: "POST", body: body, scope: scope,
                                  decoding: PersonalCollectionPreview.self, operationName: "previewCollection").value
    }

    func templates(_ scope: ProfileScope) async throws -> CollectionTemplateCatalog {
        try await get(
            collectionURL("/api/v2/collections/templates", baseURL: scope.baseURL),
            scope: scope, decoding: CollectionTemplateCatalog.self, operationName: "listCollectionTemplates"
        )
    }

    func serverCollections(_ scope: ProfileScope) async throws -> ServerCollectionsPage {
        try await get(
            collectionURL("/api/v2/collections/server", baseURL: scope.baseURL),
            scope: scope, decoding: ServerCollectionsPage.self, operationName: "listServerCollections"
        )
    }

    func itemCollections(itemID: String, _ scope: ProfileScope) async throws -> CatalogItemCollections {
        try await get(
            collectionURL("/api/v2/catalog/items/\(encodedCollectionID(itemID))/collections", baseURL: scope.baseURL),
            scope: scope, decoding: CatalogItemCollections.self, operationName: "listCatalogItemCollections"
        )
    }

    func mdbListAccountLists(_ scope: ProfileScope) async throws -> MDBListAccountListCollection {
        try await get(
            collectionURL("/api/v2/collections/import/mdblist/mine", baseURL: scope.baseURL),
            scope: scope, decoding: MDBListAccountListCollection.self, operationName: "listMyMDBListLists"
        )
    }

    func mdbListSearch(query: String, _ scope: ProfileScope) async throws -> MDBListListCollection {
        var components = URLComponents(
            url: collectionURL("/api/v2/collections/import/mdblist/search", baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: MDBListListCollection.self, operationName: "searchMDBListLists")
    }

    func mdbListTop(_ scope: ProfileScope) async throws -> MDBListListCollection {
        try await get(
            collectionURL("/api/v2/collections/import/mdblist/top", baseURL: scope.baseURL),
            scope: scope, decoding: MDBListListCollection.self, operationName: "listTopMDBListLists"
        )
    }

    func collectionOrder(_ scope: ProfileScope) async throws -> (order: CollectionOrder, etag: String?) {
        let url = collectionURL("/api/v2/collections/order", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let result = try await sendAuthenticated(request, scope: scope, decoding: CollectionOrder.self,
                                                 operationName: "getCollectionOrder")
        return (order: result.value, etag: result.etag)
    }

    // MARK: Writes

    func create(_ body: PersonalCollectionCreate, _ scope: ProfileScope) async throws -> PersonalCollection {
        let url = collectionURL("/api/v2/collections", baseURL: scope.baseURL)
        return try await sendJSON(url: url, method: "POST", body: body, scope: scope,
                                  decoding: PersonalCollection.self, operationName: "createCollection").value
    }

    func update(
        id: String, body: PersonalCollectionUpdate, ifMatch: String, _ scope: ProfileScope
    ) async throws -> (collection: PersonalCollection, etag: String?) {
        let url = collectionURL("/api/v2/collections/\(encodedCollectionID(id))", baseURL: scope.baseURL)
        let result = try await sendJSON(url: url, method: "PATCH", body: body, scope: scope,
                                        decoding: PersonalCollection.self, operationName: "updateCollection",
                                        ifMatch: ifMatch)
        return (collection: result.value, etag: result.etag)
    }

    func delete(id: String, ifMatch: String, _ scope: ProfileScope) async throws {
        let url = collectionURL("/api/v2/collections/\(encodedCollectionID(id))", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(ifMatch, forHTTPHeaderField: "If-Match")
        _ = try await sendWithoutResponseReturningETag(request, scope: scope, operationName: "deleteCollection")
    }

    /// `addCollectionItem` (`PUT .../items/{item_id}`): answers 204 No
    /// Content. The caller re-reads the collection for its new ETag.
    func addItem(
        collectionID: String, itemID: String, position: Int, _ scope: ProfileScope
    ) async throws {
        let url = collectionURL(
            "/api/v2/collections/\(encodedCollectionID(collectionID))/items/\(encodedCollectionID(itemID))", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let body = CollectionAddItemBody(position: max(0, position))
        request.httpBody = try diagnostics.encodeBody(
            body, method: "PUT", url: url, context: .profile(scope), operationName: "addCollectionItem"
        )
        _ = try await sendWithoutResponseReturningETag(request, scope: scope, operationName: "addCollectionItem")
    }

    func removeItem(collectionID: String, itemID: String, _ scope: ProfileScope) async throws {
        let url = collectionURL(
            "/api/v2/collections/\(encodedCollectionID(collectionID))/items/\(encodedCollectionID(itemID))", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        _ = try await sendWithoutResponseReturningETag(request, scope: scope, operationName: "removeCollectionItem")
    }

    func reorderItems(
        collectionID: String, orderedIDs: [String], ifMatch: String, _ scope: ProfileScope
    ) async throws -> (order: CollectionItemsOrder, etag: String?) {
        let url = collectionURL("/api/v2/collections/\(encodedCollectionID(collectionID))/items/order", baseURL: scope.baseURL)
        let result = try await sendJSON(url: url, method: "PUT", body: CollectionItemsOrderBody(orderedIDs: orderedIDs),
                                        scope: scope, decoding: CollectionItemsOrder.self,
                                        operationName: "reorderCollectionItems", ifMatch: ifMatch)
        return (order: result.value, etag: result.etag)
    }

    func reorderCollections(
        orderedIDs: [String], ifMatch: String, _ scope: ProfileScope
    ) async throws -> (order: CollectionOrder, etag: String?) {
        let url = collectionURL("/api/v2/collections/order", baseURL: scope.baseURL)
        let result = try await sendJSON(url: url, method: "PUT", body: CollectionOrder(orderedIDs: orderedIDs),
                                        scope: scope, decoding: CollectionOrder.self,
                                        operationName: "reorderCollections", ifMatch: ifMatch)
        return (order: result.value, etag: result.etag)
    }

    /// `PUT /api/v2/collections/{id}/poster`: multipart form, part `poster`.
    func uploadPoster(
        collectionID: String, data: Data, filename: String, contentType: String, _ scope: ProfileScope
    ) async throws -> (collection: PersonalCollection, etag: String?) {
        let boundary = "astrid-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data(
            "Content-Disposition: form-data; name=\"poster\"; filename=\"\(filename.replacingOccurrences(of: "\"", with: ""))\"\r\n".utf8))
        body.append(Data("Content-Type: \(contentType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let url = collectionURL("/api/v2/collections/\(encodedCollectionID(collectionID))/poster", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = body
        let result = try await sendAuthenticated(request, scope: scope, decoding: PersonalCollection.self,
                                                 operationName: "uploadCollectionPoster")
        return (collection: result.value, etag: result.etag)
    }

    func removePoster(collectionID: String, _ scope: ProfileScope) async throws {
        var components = URLComponents(
            url: collectionURL("/api/v2/collections/\(encodedCollectionID(collectionID))/image", baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "type", value: "poster")]
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        _ = try await sendWithoutResponseReturningETag(request, scope: scope, operationName: "deleteCollectionImage")
    }

    func sync(collectionID: String, _ scope: ProfileScope) async throws -> CollectionSyncResult {
        let url = collectionURL("/api/v2/collections/\(encodedCollectionID(collectionID))/sync", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await sendAuthenticated(request, scope: scope, decoding: CollectionSyncResult.self,
                                           operationName: "syncCollection").value
    }

    func importCollection(
        source: String, body: CollectionImportBody, _ scope: ProfileScope
    ) async throws -> CollectionImportResult {
        let path: String
        let operation: String
        switch source {
        case "mdblist": path = "/api/v2/collections/import/mdblist"; operation = "importMDBListCollection"
        case "tmdb": path = "/api/v2/collections/import/tmdb"; operation = "importTMDBCollection"
        default: path = "/api/v2/collections/import/tmdb-list"; operation = "importTMDBListCollection"
        }
        let url = collectionURL(path, baseURL: scope.baseURL)
        return try await sendJSON(url: url, method: "POST", body: body, scope: scope,
                                  decoding: CollectionImportResult.self, operationName: operation).value
    }

    // MARK: Request helpers

    // A JSON write that answers a decoded body and its ETag.
    // swiftlint:disable:next function_parameter_count
    private func sendJSON<Body: Encodable, Value: Decodable>(
        url: URL, method: String, body: Body, scope: ProfileScope,
        decoding: Value.Type, operationName: String, ifMatch: String? = nil
    ) async throws -> (value: Value, etag: String?) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let ifMatch { request.setValue(ifMatch, forHTTPHeaderField: "If-Match") }
        request.httpBody = try diagnostics.encodeBody(
            body, method: method, url: url, context: .profile(scope), operationName: operationName
        )
        return try await sendAuthenticated(request, scope: scope, decoding: Value.self, operationName: operationName)
    }

    /// Sends a request through the same profiling/diagnostics path as the
    /// other HomeClient requests, keeping the response ETag.
    private func sendAuthenticated<Value: Decodable>(
        _ request: URLRequest, scope: ProfileScope, decoding: Value.Type, operationName: String
    ) async throws -> (value: Value, etag: String?) {
        // `sendRespondingWithETag` reapplies the profile headers and Accept;
        // the caller sets method, content type and If-Match.
        try await sendRespondingWithETag(request, scope: scope, decoding: Value.self, operationName: operationName)
    }
}
