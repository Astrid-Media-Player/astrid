//
//  LibraryAdminClient.swift
//  Astrid
//
//  The two library-level management operations Plex places on a library's own
//  menu, over Silo's documented v2 contract (inspected against
//  contracts/api/v2/openapi.json, docs/scan-api.md and docs/libraries-api.md
//  of https://github.com/Silo-Server/silo-server, revision 3f5ff7e):
//
//  * Filesystem scan: `startLibraryScan` (`POST /api/v2/scan`), body
//    `{ "library_id": "<id>" }` — acting-admin, non-retryable, `202`
//    `{ status: "accepted", mode, library_id }`. It scans the library's
//    folders through the server's normal scan queue, asynchronously, and has
//    no job resource; its progress is observable only through the realtime
//    socket, which Astrid does not open. Acceptance therefore never means the
//    scan finished.
//  * Metadata refresh: `refreshLibraryMetadata`
//    (`POST /api/v2/libraries/{id}/refresh-metadata`), body `{ "mode": "quick" }`
//    (the default; `full` is a different, heavier operation) — acting-admin,
//    coalescing, `202` with the canonical `AdminJob`, `Location:
//    /api/v2/library-jobs/{job_id}` and `Retry-After: 5`. `409 conflict` means
//    a refresh of that library is already queued or running.
//
//  Polling uses the canonical `getLibraryJob`
//  (`GET /api/v2/library-jobs/{job_id}`), which carries an `ETag` for
//  `If-None-Match` conditional reads and a `Retry-After` while nonterminal.
//  Cancellation uses `cancelLibraryJob` (`POST /api/v2/library-jobs/{job_id}/cancel`).
//
//  Neither operation is a substrate for the other: a metadata refresh is not
//  a filesystem scan, and the Autoscan poll
//  (`POST /api/v2/admin/autoscan/trigger`) is not a manual library scan.
//

import Foundation

// MARK: - Wire shapes

/// `startLibraryScan` body: the library to scan.
nonisolated struct LibraryScanStartBody: Encodable, Equatable, Sendable {
    let libraryID: String

    private enum CodingKeys: String, CodingKey {
        case libraryID = "library_id"
    }
}

/// `startLibraryScan` answer: `202 Accepted`, `{ status, mode, library_id }`.
/// `mode` is `library`, `subtree` or `file`; the scan's progress is not
/// carried here — acceptance only.
nonisolated struct LibraryScanStartResponse: Decodable, Equatable, Sendable {
    let status: String
    let mode: String
    let libraryID: String

    private enum CodingKeys: String, CodingKey {
        case status, mode
        case libraryID = "library_id"
    }
}

/// `refreshLibraryMetadata` body: `mode` picks the refresh's depth. `quick`
/// (the default) refreshes matched items that need metadata attention; `full`
/// refreshes every matched item and rescans items without provider IDs.
nonisolated struct LibraryRefreshBody: Encodable, Equatable, Sendable {
    enum Mode: String, Encodable, Sendable {
        case quick
        case full
    }

    let mode: Mode
}

/// The library metadata refresh job as `AdminJob` describes it — the canonical
/// `library-jobs` resource. Only the members the library menu reads are kept,
/// and decoding tolerates any future members the contract adds.
nonisolated struct LibraryJob: Decodable, Equatable, Sendable {
    let id: String
    /// `library_refresh` (or `delete_library`, which the menu never queues).
    let kind: String
    /// `queued`, `running`, `succeeded`, `failed`, `canceled`, `canceling`.
    let state: String
    /// The server's own terminal flag: clients use this rather than an
    /// exhaustive state list.
    let terminal: Bool
    /// Whether the server accepts a cancellation request right now.
    let cancelable: Bool
    let progress: JobProgress?
    /// Named result of a succeeded refresh (`refreshed`, `failed` items).
    let refreshResult: LibraryRefreshJobResult?
    /// The safe failure summary of a failed job.
    let failure: JobFailureSummary?

    private enum CodingKeys: String, CodingKey {
        case id, kind, state, terminal, cancelable, progress, failure
        case refreshResult = "refresh_result"
    }

    init(
        id: String,
        kind: String,
        state: String,
        terminal: Bool,
        cancelable: Bool = false,
        progress: JobProgress? = nil,
        refreshResult: LibraryRefreshJobResult? = nil,
        failure: JobFailureSummary? = nil
    ) {
        self.id = id
        self.kind = kind
        self.state = state
        self.terminal = terminal
        self.cancelable = cancelable
        self.progress = progress
        self.refreshResult = refreshResult
        self.failure = failure
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? ""
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? ""
        terminal = try container.decodeIfPresent(Bool.self, forKey: .terminal) ?? true
        cancelable = try container.decodeIfPresent(Bool.self, forKey: .cancelable) ?? false
        progress = try container.decodeIfPresent(JobProgress.self, forKey: .progress)
        refreshResult = try container.decodeIfPresent(LibraryRefreshJobResult.self, forKey: .refreshResult)
        failure = try container.decodeIfPresent(JobFailureSummary.self, forKey: .failure)
    }

    /// A refresh that finished without being canceled or failed.
    var didSucceed: Bool { terminal && state == "succeeded" }
    /// A job the server reports as failed.
    var didFail: Bool { terminal && state == "failed" }
    /// A job the server reports as canceled.
    var wasCanceled: Bool { terminal && (state == "canceled" || state == "cancelled") }
}

/// `LibraryRefreshJobResult`: the named outcome of a succeeded refresh.
nonisolated struct LibraryRefreshJobResult: Decodable, Equatable, Sendable {
    let libraryID: String
    let refreshed: Int
    let failed: Int

    private enum CodingKeys: String, CodingKey {
        case libraryID = "library_id"
        case refreshed, failed
    }
}

/// `JobFailure`: safe terminal failure data on a failed job.
nonisolated struct JobFailureSummary: Decodable, Equatable, Sendable {
    let type: String
    let title: String
    let detail: String
    let retryable: Bool
}

/// `getScanCapabilities` (`GET /api/v2/scan/capabilities`) — the common
/// `Capability` document. `state` is `available` when a scan queue or local
/// ingester exists and `not_configured` otherwise; read it before offering
/// scan controls rather than sniffing a server version.
nonisolated struct ScanCapabilities: Decodable, Equatable, Sendable {
    let state: String
    let allowed: Bool?
    let revision: String?

    /// Controls may be offered: the scanner exists and this caller may use it.
    var isAvailable: Bool { state == "available" && allowed != false }
}

// MARK: - Client

/// The library-management operations the sidebar menu needs.
nonisolated protocol LibraryAdminClientProtocol: Sendable {
    /// `getScanCapabilities`: whether scan controls are offered.
    func scanCapabilities(_ scope: ProfileScope) async throws -> ScanCapabilities
    /// `listLibraries`: the admin scan snapshot. `last_scanned_at` is the documented completion time of a full
    /// library scan, which tells a client a scan it accepted finished.
    func adminLibraries(_ scope: ProfileScope) async throws -> [Library]
    /// `listAdminJobs` filtered to `library_refresh` (`GET /api/v2/admin/jobs`
    /// with `kind=library_refresh`): the retained refresh jobs, each naming the
    /// library it works on. Used to restore active refresh state from Silo's
    /// own job information when the app opens or reconnects.
    func libraryRefreshJobs(_ scope: ProfileScope) async throws -> [AdminJob]
    /// `startLibraryScan`: `202 Accepted` with `{ status, mode, library_id }`.
    func startLibraryScan(libraryID: String, _ scope: ProfileScope) async throws -> LibraryScanStartResponse
    /// `refreshLibraryMetadata`: `202 Accepted` with the canonical `AdminJob`.
    /// The accepted job's id is read from the body, or — when a server answers
    /// only headers — from the `Location` header.
    func refreshLibraryMetadata(
        libraryID: String, mode: LibraryRefreshBody.Mode, _ scope: ProfileScope
    ) async throws -> LibraryJob
    /// `getLibraryJob`: polls a refresh job, sending `If-None-Match` when an
    /// ETag is known. A `304` answers `notModified` with the server's
    /// `Retry-After`, so polling stays conditional and quiet.
    func libraryJob(
        jobID: String, ifNoneMatch: String?, _ scope: ProfileScope
    ) async throws -> LibraryJobPollResult
    /// `cancelLibraryJob`: requests best-effort cancellation of a refresh.
    func cancelLibraryJob(jobID: String, _ scope: ProfileScope) async throws -> LibraryJob
}

/// One conditional poll of a library job.
nonisolated struct LibraryJobPollResult: Equatable, Sendable {
    let job: LibraryJob?
    /// The strong validator for the next conditional read.
    let etag: String?
    /// The server's `Retry-After`, in seconds, when it sent one.
    let retryAfter: Int?

    /// The server answered `304 Not Modified`: nothing changed since the last
    /// read; wait `retryAfter` and ask again.
    var notModified: Bool { job == nil }
}

extension HomeClient: LibraryAdminClientProtocol {
    func adminLibraries(_ scope: ProfileScope) async throws -> [Library] {
        let list = try await get(
            SiloRequestURL.make(entryPoint: .listLibraries, baseURL: scope.baseURL),
            scope: scope,
            decoding: LibraryList.self,
            operationName: "listLibraries"
        )
        return list.items
    }

    func scanCapabilities(_ scope: ProfileScope) async throws -> ScanCapabilities {
        try await get(
            SiloRequestURL.make(entryPoint: .scanCapabilities, baseURL: scope.baseURL),
            scope: scope,
            decoding: ScanCapabilities.self,
            operationName: "getScanCapabilities"
        )
    }

    func libraryRefreshJobs(_ scope: ProfileScope) async throws -> [AdminJob] {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .adminJobs, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "kind", value: "library_refresh"),
            URLQueryItem(name: "limit", value: "50")
        ]
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let page = try await get(
            url, scope: scope, decoding: AdminJobsPage.self, operationName: "listAdminJobs"
        )
        return page.items
    }

    func startLibraryScan(libraryID: String, _ scope: ProfileScope) async throws -> LibraryScanStartResponse {
        let url = LibraryAdminRequestURL.scan(baseURL: scope.baseURL)
        let request = try profilePost(
            url,
            body: LibraryScanStartBody(libraryID: libraryID),
            scope: scope,
            operationName: "startLibraryScan"
        )
        return try await sendJSONRequest(request, scope: scope, decoding: LibraryScanStartResponse.self)
    }

    func refreshLibraryMetadata(
        libraryID: String, mode: LibraryRefreshBody.Mode, _ scope: ProfileScope
    ) async throws -> LibraryJob {
        let request = try profilePost(
            LibraryAdminRequestURL.refreshMetadata(libraryID: libraryID, baseURL: scope.baseURL),
            body: LibraryRefreshBody(mode: mode),
            scope: scope,
            operationName: "refreshLibraryMetadata"
        )
        let accepted = try await sendRespondingWithETag(
            request, scope: scope, decoding: LibraryJob.self, operationName: "refreshLibraryMetadata"
        )
        return accepted.value
    }

    func libraryJob(
        jobID: String, ifNoneMatch: String?, _ scope: ProfileScope
    ) async throws -> LibraryJobPollResult {
        var request = URLRequest(url: LibraryAdminRequestURL.libraryJob(jobID: jobID, baseURL: scope.baseURL))
        request.httpMethod = "GET"
        if let ifNoneMatch {
            request.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match")
        }
        let response = try await respondAllowingNotModified(
            request, scope: scope, operationName: "getLibraryJob"
        )
        let etag = response.etag
        let retryAfter = response.retryAfter
        if response.status == 304 {
            return LibraryJobPollResult(job: nil, etag: etag ?? ifNoneMatch, retryAfter: retryAfter)
        }
        let job: LibraryJob
        do {
            job = try JSONDecoder().decode(LibraryJob.self, from: response.data)
            response.exchange.complete(status: response.status, body: response.data, contentType: response.contentType)
        } catch {
            response.exchange.completeDecodingFailure(
                status: response.status, body: response.data, error: error, contentType: response.contentType
            )
            throw SiloAPIError.decodingFailed(
                statusCode: response.status,
                detail: SiloDiagnosticExchange.describe(decodingError: error)
            )
        }
        return LibraryJobPollResult(job: job, etag: etag, retryAfter: retryAfter)
    }

    func cancelLibraryJob(jobID: String, _ scope: ProfileScope) async throws -> LibraryJob {
        var request = URLRequest(url: LibraryAdminRequestURL.cancelLibraryJob(jobID: jobID, baseURL: scope.baseURL))
        request.httpMethod = "POST"
        return try await sendJSONRequest(request, scope: scope, decoding: LibraryJob.self)
    }

    /// A profile-scoped JSON POST whose response is decoded and whose `ETag`
    /// is kept.
    private func profilePost<Body: Encodable>(
        _ url: URL, body: Body, scope: ProfileScope, operationName: String
    ) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try SiloDiagnostics.shared.encodeBody(
            body, method: "POST", url: url, context: .profile(scope), operationName: operationName
        )
        return request
    }
}
