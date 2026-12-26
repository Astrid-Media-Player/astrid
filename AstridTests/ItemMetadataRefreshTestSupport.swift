//
//  ItemMetadataRefreshTestSupport.swift
//  AstridTests
//
//  Shared scripted client and helpers for the per-item "Refresh Metadata"
//  tests (wire, model and bridge).
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Scripted client

/// A scripted metadata client for the per-item refresh: answers the per-item
/// start and the admin-job poll, and records every request it received.
final class ItemRefreshClientStub: ItemMetadataRefreshClientProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var _startCalls: [(itemID: String, libraryID: String?)] = []
    private var _modes: [MetadataRefreshBody.Mode] = []
    private var _jobCalls: [(jobID: String, ifNoneMatch: String?)] = []
    private var startResults: [Result<ItemRefreshAccepted, SiloAPIError>]
    private var jobResults: [Result<AdminJobPollResult, SiloAPIError>]

    init(
        startResults: [Result<ItemRefreshAccepted, SiloAPIError>] = [
            .success(ItemRefreshAccepted(
                job: AdminJob(id: "job-7", kind: "item_refresh", state: "queued", terminal: false, progress: nil),
                location: "/api/v2/admin/jobs/job-7",
                retryAfter: 5
            ))
        ],
        jobResults: [Result<AdminJobPollResult, SiloAPIError>] = []
    ) {
        self.startResults = startResults
        self.jobResults = jobResults
    }

    var modes: [MetadataRefreshBody.Mode] { lock.withLock { _modes } }

    var startCalls: [(itemID: String, libraryID: String?)] {
        lock.withLock { _startCalls }
    }

    var jobCalls: [(jobID: String, ifNoneMatch: String?)] {
        lock.withLock { _jobCalls }
    }

    func startItemRefresh(
        itemID: String, libraryID: String?, mode: MetadataRefreshBody.Mode, _ scope: ProfileScope
    ) async throws -> ItemRefreshAccepted {
        let result: Result<ItemRefreshAccepted, SiloAPIError> = lock.withLock {
            _startCalls.append((itemID, libraryID))
            _modes.append(mode)
            if startResults.count > 1 { return startResults.removeFirst() }
            return startResults[0]
        }
        return try result.get()
    }

    func adminJob(jobID: String, ifNoneMatch: String?, _ scope: ProfileScope) async throws -> AdminJobPollResult {
        let result: Result<AdminJobPollResult, SiloAPIError> = lock.withLock {
            _jobCalls.append((jobID, ifNoneMatch))
            if jobResults.isEmpty {
                return .success(AdminJobPollResult(
                    job: AdminJob(id: "job-7", kind: "item_refresh", state: "queued", terminal: false, progress: nil),
                    etag: "e1", retryAfter: 1
                ))
            }
            if jobResults.count > 1 { return jobResults.removeFirst() }
            return jobResults[0]
        }
        return try result.get()
    }
}

func itemProblem(_ status: Int, _ detail: String = "") -> SiloAPIError {
    let code: String
    switch status {
    case 409: code = "conflict"
    case 403: code = "permission_denied"
    default: code = "not_found"
    }
    return .problem(SiloProblem(
        type: "https://siloserver.org/docs/api/v2/problems/\(code)",
        title: status == 409 ? "Conflict" : status == 403 ? "Permission Denied" : "Not Found",
        status: status,
        detail: detail,
        instance: ""
    ))
}

/// Waits (briefly) until `condition` holds, so a poll task started by the
/// model can settle without sleeping a real poll interval.
@MainActor
func waitForItemRefresh(_ condition: @MainActor () -> Bool, timeout: Duration = .seconds(3)) async {
    let deadline = ContinuousClock.now + timeout
    while !condition() && ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

// MARK: - Contract JSON builders

/// A queued/running `item_refresh` `AdminTaskJob` as the contract sends it.
func itemRefreshJobJSON(id: String, state: String, terminal: Bool = false) -> String {
    "{\"id\":\"\(id)\",\"kind\":\"item_refresh\",\"state\":\"\(state)\","
        + "\"terminal\":\(terminal),\"cancelable\":false,"
        + "\"created_at\":\"2026-01-02T03:04:05.678Z\",\"library_ids\":[],"
        + "\"artifact_size_bytes\":0,\"public_link_supported\":false}"
}

/// A succeeded `item_refresh` job carrying the named `item_result`.
func succeededItemRefreshJobJSON() -> String {
    "{\"id\":\"job-7\",\"kind\":\"item_refresh\",\"state\":\"succeeded\",\"terminal\":true,"
        + "\"cancelable\":false,\"created_at\":\"2026-01-02T03:04:05.678Z\",\"library_ids\":[],"
        + "\"item_result\":{\"new_files\":2,\"artwork_cache_incomplete\":false,"
        + "\"requested_content_id\":\"movie:heat\",\"refresh_content_id\":\"movie:tmdb-949\","
        + "\"detail_content_id\":\"movie:tmdb-949\",\"matched_files\":1},"
        + "\"artifact_size_bytes\":0,\"public_link_supported\":false}"
}

/// A failed `item_refresh` job carrying the safe `failure` summary.
func failedItemRefreshJobJSON() -> String {
    "{\"id\":\"job-8\",\"kind\":\"item_refresh\",\"state\":\"failed\",\"terminal\":true,"
        + "\"cancelable\":false,\"created_at\":\"2026-01-02T03:04:05.678Z\",\"library_ids\":[],"
        + "\"failure\":{\"type\":\"https://siloserver.org/docs/api/v2/problems/job_failed\","
        + "\"title\":\"Job failed\",\"detail\":\"Provider unavailable\",\"retryable\":false},"
        + "\"artifact_size_bytes\":0,\"public_link_supported\":false}"
}
