//
//  CatalogItemsBatch.swift
//  Astrid
//

import Foundation

/// `getCatalogItemsBatch` (`POST /api/v2/catalog/items/batch`): up to 100
/// catalog cards per request, returned in request order.
///
/// The server rejects more than 100 ids in one body, so the client splits
/// larger loads into chunks. Requested ids the viewer cannot access or that do
/// not exist are returned in `missing_ids` instead of failing the request.
nonisolated struct CatalogItemsBatchResult: Decodable, Equatable, Sendable {
    /// Accessible cards in request order.
    let items: [CatalogCard]
    /// Requested ids that do not exist or that the viewer cannot access, in
    /// request order.
    let missingIDs: [String]
    /// Requested ids whose chunk failed after another chunk succeeded. These
    /// are local bookkeeping, not part of the server contract: callers can
    /// fall back individually only for this subset without discarding the
    /// successful chunks.
    let failedIDs: [String]

    private enum CodingKeys: String, CodingKey {
        case items
        case missingIDs = "missing_ids"
    }

    init(
        items: [CatalogCard] = [], missingIDs: [String] = [], failedIDs: [String] = []
    ) {
        self.items = items
        self.missingIDs = missingIDs
        self.failedIDs = failedIDs
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([CatalogCard].self, forKey: .items) ?? []
        missingIDs = try container.decodeIfPresent([String].self, forKey: .missingIDs) ?? []
        failedIDs = []
    }

    /// The card for a requested id, when it was accessible.
    func card(for id: String) -> CatalogCard? {
        items.first { $0.id == id }
    }
}

/// `CatalogItemsBatchBody`: `ids` in request order and an optional
/// presentation library. Absent fields are omitted rather than sent as null.
nonisolated struct CatalogItemsBatchRequest: Encodable, Equatable, Sendable {
    let ids: [String]
    let libraryID: String?

    private enum CodingKeys: String, CodingKey {
        case ids
        case libraryID = "library_id"
    }

    init(ids: [String], libraryID: String? = nil) {
        self.ids = ids
        self.libraryID = libraryID
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ids, forKey: .ids)
        if let libraryID, !libraryID.isEmpty {
            try container.encode(libraryID, forKey: .libraryID)
        }
    }
}

/// The catalog capabilities that gate batching, and the batch read itself.
///
/// A profile-scoped `catalog:read` operation: the ordinary bearer and profile
/// headers are used, never an administrator credential.
nonisolated protocol CatalogBatchReading: Sendable {
    /// `getCatalogSearchCapabilities`: advertises `items_batch` when
    /// `POST /api/v2/catalog/items/batch` is served.
    func catalogSearchCapabilities(_ scope: ProfileScope) async throws -> SearchCapabilities
    /// `getCatalogItemsBatch`: fetches the accessible cards in request order,
    /// splitting `ids` into bodies of at most 100.
    func catalogItemsBatch(
        _ ids: [String], libraryID: String?, _ scope: ProfileScope
    ) async throws -> CatalogItemsBatchResult
}

/// Per-page sharing of the capability check and in-flight batch read, so
/// overlapping title-page refreshes do not repeat either request.
@MainActor
final class CatalogBatchReadState {
    struct InFlightBatch {
        let ids: [String]
        let task: Task<CatalogItemsBatchResult, Error>
    }

    /// Cached `items_batch` answer. Nil until a successful capability read.
    var supported: Bool?
    var capabilityTask: Task<Bool?, Never>?
    var batchTask: InFlightBatch?
}

nonisolated func isCatalogBatchCancellation(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    guard let apiError = error as? SiloAPIError,
          case .network(let urlError) = apiError
    else { return false }
    return urlError.code == .cancelled
}

extension HomeClient: CatalogBatchReading {
    /// The catalog item batch contract caps one request at 100 ids.
    static let catalogItemsBatchLimit = 100

    func catalogSearchCapabilities(_ scope: ProfileScope) async throws -> SearchCapabilities {
        try await get(
            SiloRequestURL.make(entryPoint: .catalogSearchCapabilities, baseURL: scope.baseURL),
            scope: scope,
            decoding: SearchCapabilities.self,
            operationName: "getCatalogSearchCapabilities"
        )
    }

    func catalogItemsBatch(
        _ ids: [String], libraryID: String?, _ scope: ProfileScope
    ) async throws -> CatalogItemsBatchResult {
        let unique = Self.uniqueIDsInOrder(ids)
        guard !unique.isEmpty else { return CatalogItemsBatchResult() }
        let library = libraryID.flatMap { $0.isEmpty ? nil : $0 }
        var items: [CatalogCard] = []
        var missing: [String] = []
        var failed: [String] = []
        var firstError: Error?
        for start in stride(from: 0, to: unique.count, by: Self.catalogItemsBatchLimit) {
            try Task.checkCancellation()
            let chunk = Array(unique[start..<min(start + Self.catalogItemsBatchLimit, unique.count)])
            do {
                let page = try await catalogItemsBatchChunk(chunk, libraryID: library, scope: scope)
                items += page.items
                missing += page.missingIDs
            } catch {
                if isCatalogBatchCancellation(error) || Task.isCancelled { throw error }
                failed += chunk
                if firstError == nil { firstError = error }
            }
        }
        // A total failure stays an error; a partial failure returns the
        // successful chunks plus the ids the caller may retry individually.
        if items.isEmpty && missing.isEmpty && failed.count == unique.count, let firstError {
            throw firstError
        }
        return CatalogItemsBatchResult(items: items, missingIDs: missing, failedIDs: failed)
    }

    private static func uniqueIDsInOrder(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func catalogItemsBatchChunk(
        _ ids: [String], libraryID: String?, scope: ProfileScope
    ) async throws -> CatalogItemsBatchResult {
        let url = SiloRequestURL.make(entryPoint: .catalogItemsBatch, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            CatalogItemsBatchRequest(ids: ids, libraryID: libraryID),
            method: "POST", url: url,
            context: .profile(scope),
            operationName: "getCatalogItemsBatch"
        )
        return try await sendJSONRequest(
            request, scope: scope,
            decoding: CatalogItemsBatchResult.self,
            operationName: "getCatalogItemsBatch"
        )
    }
}
