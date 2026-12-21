//
//  ItemMetadataRefreshClient.swift
//  Astrid
//
//  The Silo v2 operations behind the per-item "Refresh Metadata" menu action:
//  the item-scoped refresh (`refreshAdminItemMetadata`,
//  `POST /api/v2/admin/items/{id}/refresh-metadata`) and monitoring the
//  retained job it queues (`getAdminJob`, `GET /api/v2/admin/jobs/{id}`).
//
//  Every shape follows `contracts/api/v2/openapi.json` and
//  `docs/admin-catalog-api.md` / `docs/admin-tasks-api.md`: the refresh is
//  `permission_gated` with `metadata_curation` and answers `202 Accepted` with
//  the canonical `AdminTaskJob`, a `Location` (`/api/v2/admin/jobs/{job_id}`)
//  and `Retry-After: 5`. It is the per-item operation, never the library-wide
//  `refreshLibraryMetadata` (`POST /api/v2/libraries/{id}/refresh-metadata`).
//

import Foundation

// MARK: - Wire shapes

/// The named outcome of a succeeded per-item metadata refresh
/// (`AdminTaskJobItemResult`): which identity was refreshed and how many files
/// the scan matched or found new.
nonisolated struct ItemRefreshResult: Decodable, Equatable, Sendable {
    let requestedContentID: String
    let refreshContentID: String
    let detailContentID: String?
    let matchedFiles: Int
    let newFiles: Int
    /// The refresh committed but its artwork cache did not finish: a warning
    /// on a succeeded job, never a failure.
    let artworkCacheIncomplete: Bool

    private enum CodingKeys: String, CodingKey {
        case requestedContentID = "requested_content_id"
        case refreshContentID = "refresh_content_id"
        case detailContentID = "detail_content_id"
        case matchedFiles = "matched_files"
        case newFiles = "new_files"
        case artworkCacheIncomplete = "artwork_cache_incomplete"
    }

    init(
        requestedContentID: String,
        refreshContentID: String,
        detailContentID: String? = nil,
        matchedFiles: Int = 0,
        newFiles: Int = 0,
        artworkCacheIncomplete: Bool = false
    ) {
        self.requestedContentID = requestedContentID
        self.refreshContentID = refreshContentID
        self.detailContentID = detailContentID
        self.matchedFiles = matchedFiles
        self.newFiles = newFiles
        self.artworkCacheIncomplete = artworkCacheIncomplete
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requestedContentID = try container.decodeIfPresent(String.self, forKey: .requestedContentID) ?? ""
        refreshContentID = try container.decodeIfPresent(String.self, forKey: .refreshContentID) ?? ""
        detailContentID = try container.decodeIfPresent(String.self, forKey: .detailContentID)
        matchedFiles = try container.decodeIfPresent(Int.self, forKey: .matchedFiles) ?? 0
        newFiles = try container.decodeIfPresent(Int.self, forKey: .newFiles) ?? 0
        artworkCacheIncomplete = try container.decodeIfPresent(Bool.self, forKey: .artworkCacheIncomplete) ?? false
    }
}

/// The answer to `refreshAdminItemMetadata`: `202 Accepted` with the queued
/// `AdminTaskJob` body, the job's `Location` header and its `Retry-After`.
nonisolated struct ItemRefreshAccepted: Equatable, Sendable {
    let job: AdminJob
    /// The `Location` header (`/api/v2/admin/jobs/{job_id}`), when the server
    /// sent one. The job id the server named in the body is used to monitor.
    let location: String?
    /// The `Retry-After` header in seconds, when the server sent a numeric one.
    let retryAfter: Int?

    /// The job id to monitor: the canonical job body's id.
    var jobID: String { job.id }
}

/// One conditional poll of a retained job (`getAdminJob`).
nonisolated struct AdminJobPollResult: Equatable, Sendable {
    let job: AdminJob?
    /// The strong validator for the next conditional read, when the server
    /// sent an `ETag`.
    let etag: String?
    /// The server's `Retry-After`, in seconds, when it sent one.
    let retryAfter: Int?

    /// The server answered `304 Not Modified`: nothing changed since the last
    /// read; wait `retryAfter` and ask again.
    var notModified: Bool { job == nil }
}

// MARK: - Protocol

/// The per-item refresh operations the card/title "Refresh Metadata" action
/// needs: queue one item's refresh and poll its retained job.
nonisolated protocol ItemMetadataRefreshClientProtocol: Sendable {
    /// `refreshAdminItemMetadata`: `202 Accepted` with the queued job plus the
    /// response's `Location` and `Retry-After` headers.
    func startItemRefresh(
        itemID: String, libraryID: String?, _ scope: ProfileScope
    ) async throws -> ItemRefreshAccepted
    /// `getAdminJob`: polls one retained job, sending `If-None-Match` when an
    /// `ETag` is known. A `304` answers `notModified` with the server's
    /// `Retry-After`, so polling stays conditional and quiet.
    func adminJob(
        jobID: String, ifNoneMatch: String?, _ scope: ProfileScope
    ) async throws -> AdminJobPollResult
}

// MARK: - Client

extension HomeClient: ItemMetadataRefreshClientProtocol {
    func startItemRefresh(
        itemID: String, libraryID: String?, _ scope: ProfileScope
    ) async throws -> ItemRefreshAccepted {
        let url = TitleRequestURL.metadataAdminRefresh(itemID: itemID, baseURL: scope.baseURL)
        // `quick` is the default mode: it rescans the item's folder and
        // refreshes its metadata. A `library_id` is sent only when the caller
        // knows which library holds the item; omitting it lets the resolver
        // choose across libraries (the documented default).
        let trimmedLibrary = libraryID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = MetadataRefreshBody(
            libraryID: trimmedLibrary?.isEmpty == false ? trimmedLibrary : nil,
            mode: .quick
        )
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try SiloDiagnostics.shared.encodeBody(
            body, method: "POST", url: url, context: .profile(scope)
        )
        let accepted = try await sendRespondingKeepingHeaders(
            request, scope: scope, decoding: AdminJob.self, operationName: "refreshAdminItemMetadata"
        )
        return ItemRefreshAccepted(
            job: accepted.value,
            location: accepted.location,
            retryAfter: accepted.retryAfter
        )
    }

    func adminJob(
        jobID: String, ifNoneMatch: String?, _ scope: ProfileScope
    ) async throws -> AdminJobPollResult {
        var request = URLRequest(url: TitleRequestURL.adminJob(jobID: jobID, baseURL: scope.baseURL))
        request.httpMethod = "GET"
        if let ifNoneMatch {
            request.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match")
        }
        let response = try await respondAllowingNotModified(
            request, scope: scope, operationName: "getAdminJob"
        )
        let etag = response.etag
        let retryAfter = response.retryAfter
        if response.status == 304 {
            return AdminJobPollResult(job: nil, etag: etag ?? ifNoneMatch, retryAfter: retryAfter)
        }
        let job: AdminJob
        do {
            job = try JSONDecoder().decode(AdminJob.self, from: response.data)
            response.exchange.complete(
                status: response.status, body: response.data, contentType: response.contentType
            )
        } catch {
            response.exchange.completeDecodingFailure(
                status: response.status, body: response.data, error: error, contentType: response.contentType
            )
            throw SiloAPIError.decodingFailed(
                statusCode: response.status,
                detail: SiloDiagnosticExchange.describe(decodingError: error)
            )
        }
        return AdminJobPollResult(job: job, etag: etag, retryAfter: retryAfter)
    }
}
