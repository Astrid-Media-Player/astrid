//
//  DownloadsClient.swift
//  Astrid
//
//  The managed downloads operations Astrid calls: registry reads and writes,
//  manifests, assets, series monitors and offline progress reconciliation. All
//  are profile-scoped; the device headers come from `HomeClient`, so every
//  request is a managed device entry.
//

import Foundation

/// A manifest with the exact bytes the server sent, stored verbatim on disk.
nonisolated struct DownloadManifestResponse: Equatable, Sendable {
    let manifest: DownloadManifest
    let raw: Data
}

/// The downloads operations the manager uses. A protocol so tests script the
/// server without a network.
nonisolated protocol DownloadService: Sendable {
    func listDownloads(scope: ProfileScope, cursor: String?) async throws -> DownloadListResponse
    func createDownloads(
        _ body: DownloadCreateRequest, cursor: String?, scope: ProfileScope
    ) async throws -> DownloadCreateResponse
    func reportDownloadStatus(
        id: String, report: DownloadStatusReport, scope: ProfileScope
    ) async throws -> DownloadEntry
    func deleteDownload(id: String, scope: ProfileScope) async throws
    func downloadManifest(id: String, scope: ProfileScope) async throws -> DownloadManifestResponse
    func prepareDownload(id: String, scope: ProfileScope) async throws -> DownloadEntry
    func fetchDownloadAsset(path: String, scope: ProfileScope) async throws -> Data

    func listDownloadSubscriptions(scope: ProfileScope, cursor: String?) async throws -> DownloadSubscriptionList
    func getDownloadSubscription(id: String, scope: ProfileScope) async throws -> DownloadSubscription
    func createDownloadSubscription(
        _ body: DownloadSubscriptionCreate, scope: ProfileScope
    ) async throws -> DownloadSubscription
    func updateDownloadSubscription(
        id: String, body: DownloadSubscriptionPatch, etag: String, scope: ProfileScope
    ) async throws -> DownloadSubscription
    func deleteDownloadSubscription(id: String, etag: String, scope: ProfileScope) async throws
    func syncDownloadSubscription(
        id: String, etag: String, cursor: String?, scope: ProfileScope
    ) async throws -> DownloadSubscriptionSyncResponse
    func syncDownloadProgress(
        _ items: [DownloadProgressSyncItem], scope: ProfileScope
    ) async throws -> DownloadProgressSyncResponse
}

extension HomeClient: DownloadService {
    func listDownloads(scope: ProfileScope, cursor: String?) async throws -> DownloadListResponse {
        let url = DownloadRequestURL.withCursor(DownloadRequestURL.downloads(baseURL: scope.baseURL), cursor: cursor)
        return try await get(url, scope: scope, decoding: DownloadListResponse.self, operationName: "listDownloads")
    }

    func createDownloads(
        _ body: DownloadCreateRequest, cursor: String?, scope: ProfileScope
    ) async throws -> DownloadCreateResponse {
        let url = DownloadRequestURL.withCursor(DownloadRequestURL.downloads(baseURL: scope.baseURL), cursor: cursor)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            body, method: "POST", url: url, context: .profile(scope), operationName: "createDownloads")
        return try await sendJSONRequest(
            request, scope: scope, decoding: DownloadCreateResponse.self, operationName: "createDownloads",
            mapHTTPFailure: DownloadRateLimit.from(status:retryAfter:))
    }

    func reportDownloadStatus(
        id: String, report: DownloadStatusReport, scope: ProfileScope
    ) async throws -> DownloadEntry {
        let url = DownloadRequestURL.download(id: id, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            report, method: "PATCH", url: url, context: .profile(scope),
            operationName: "reportDownloadStatus")
        return try await sendJSONRequest(
            request, scope: scope, decoding: DownloadEntry.self, operationName: "reportDownloadStatus")
    }

    func deleteDownload(id: String, scope: ProfileScope) async throws {
        var request = URLRequest(url: DownloadRequestURL.download(id: id, baseURL: scope.baseURL))
        request.httpMethod = "DELETE"
        try await sendWithoutResponse(request, scope: scope, operationName: "deleteDownload")
    }

    func downloadManifest(id: String, scope: ProfileScope) async throws -> DownloadManifestResponse {
        let data = try await rawGet(
            DownloadRequestURL.manifest(id: id, baseURL: scope.baseURL),
            scope: scope, operationName: "getDownloadManifest")
        do {
            return DownloadManifestResponse(
                manifest: try JSONDecoder().decode(DownloadManifest.self, from: data), raw: data)
        } catch {
            throw SiloAPIError.decodingFailed(
                statusCode: 200, detail: SiloDiagnosticExchange.describe(decodingError: error))
        }
    }

    func prepareDownload(id: String, scope: ProfileScope) async throws -> DownloadEntry {
        let url = DownloadRequestURL.prepare(id: id, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        return try await sendJSONRequest(
            request, scope: scope, decoding: DownloadEntry.self, operationName: "prepareDownloadAgain",
            mapHTTPFailure: DownloadRateLimit.from(status:retryAfter:))
    }

    func fetchDownloadAsset(path: String, scope: ProfileScope) async throws -> Data {
        guard let url = DownloadRequestURL.asset(path, baseURL: scope.baseURL) else {
            throw SiloAPIError.malformedProblem(statusCode: 0)
        }
        let isSubtitle = path.contains("/subtitles/")
        return try await rawGet(
            url, scope: scope,
            operationName: isSubtitle ? "getDownloadSubtitle" : "getDownloadArtwork",
            maximumBytes: isSubtitle ? ResponseLimit.subtitle : ResponseLimit.document)
    }

    func listDownloadSubscriptions(
        scope: ProfileScope, cursor: String?
    ) async throws -> DownloadSubscriptionList {
        let url = DownloadRequestURL.withCursor(
            DownloadRequestURL.subscriptions(baseURL: scope.baseURL), cursor: cursor)
        return try await get(
            url, scope: scope, decoding: DownloadSubscriptionList.self,
            operationName: "listDownloadSubscriptions")
    }

    func getDownloadSubscription(id: String, scope: ProfileScope) async throws -> DownloadSubscription {
        try await get(
            DownloadRequestURL.subscription(id: id, baseURL: scope.baseURL),
            scope: scope, decoding: DownloadSubscription.self, operationName: "getDownloadSubscription")
    }

    func createDownloadSubscription(
        _ body: DownloadSubscriptionCreate, scope: ProfileScope
    ) async throws -> DownloadSubscription {
        let url = DownloadRequestURL.subscriptions(baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            body, method: "POST", url: url, context: .profile(scope),
            operationName: "createDownloadSubscription")
        return try await sendJSONRequest(
            request, scope: scope, decoding: DownloadSubscription.self,
            operationName: "createDownloadSubscription")
    }

    func updateDownloadSubscription(
        id: String, body: DownloadSubscriptionPatch, etag: String, scope: ProfileScope
    ) async throws -> DownloadSubscription {
        let url = DownloadRequestURL.subscription(id: id, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(etag, forHTTPHeaderField: "If-Match")
        request.httpBody = try diagnostics.encodeBody(
            body, method: "PATCH", url: url, context: .profile(scope),
            operationName: "updateDownloadSubscription")
        return try await sendJSONRequest(
            request, scope: scope, decoding: DownloadSubscription.self,
            operationName: "updateDownloadSubscription")
    }

    func deleteDownloadSubscription(id: String, etag: String, scope: ProfileScope) async throws {
        var request = URLRequest(
            url: DownloadRequestURL.subscription(id: id, baseURL: scope.baseURL))
        request.httpMethod = "DELETE"
        request.setValue(etag, forHTTPHeaderField: "If-Match")
        try await sendWithoutResponse(
            request, scope: scope, operationName: "deleteDownloadSubscription")
    }

    func syncDownloadSubscription(
        id: String, etag: String, cursor: String?, scope: ProfileScope
    ) async throws -> DownloadSubscriptionSyncResponse {
        let url = DownloadRequestURL.withCursor(
            DownloadRequestURL.subscriptionSync(baseURL: scope.baseURL), cursor: cursor)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            DownloadSubscriptionSyncBody(subscriptionID: id, etag: etag),
            method: "POST", url: url, context: .profile(scope),
            operationName: "syncDownloadSubscription")
        return try await sendJSONRequest(
            request, scope: scope, decoding: DownloadSubscriptionSyncResponse.self,
            operationName: "syncDownloadSubscription")
    }

    func syncDownloadProgress(
        _ items: [DownloadProgressSyncItem], scope: ProfileScope
    ) async throws -> DownloadProgressSyncResponse {
        let url = DownloadRequestURL.progressSync(baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            DownloadProgressSyncBody(items: items),
            method: "POST", url: url, context: .profile(scope), operationName: "syncProgress")
        return try await sendJSONRequest(
            request, scope: scope, decoding: DownloadProgressSyncResponse.self,
            operationName: "syncProgress")
    }
}
