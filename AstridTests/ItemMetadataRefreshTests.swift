//
//  ItemMetadataRefreshTests.swift
//  AstridTests
//
//  The per-item "Refresh Metadata" action: the documented per-item operation
//  `refreshAdminItemMetadata` (`POST /api/v2/admin/items/{id}/refresh-metadata`)
//  followed by `getAdminJob` (`GET /api/v2/admin/jobs/{id}`) monitoring. Wire
//  tests check the exact requests and headers against the v2 contract; model
//  tests cover duplicate prevention, the already-running / no-files `409`,
//  permission refusals, job monitoring to a terminal state and once-only
//  terminal announcements; bridge tests cover the per-item command, events and
//  item-specific reconciliation.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

// MARK: - Wire shapes

struct ItemMetadataRefreshWireTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope(_ baseURL: URL, profileToken: String? = nil) -> ProfileScope {
        ProfileScope(baseURL: baseURL, accessToken: "tok", profileID: "p-owner", profileToken: profileToken)
    }

    @Test
    func startItemRefreshPostsItsModeToThePerItemRouteAndKeepsTheJobHeaders() async throws {
        let host = SiloStubHost([
            SiloStubResponse(
                status: 202,
                headers: [
                    "Content-Type": "application/json",
                    "Location": "/api/v2/admin/jobs/job-7",
                    "Retry-After": "5"
                ],
                body: Data(itemRefreshJobJSON(id: "job-7", state: "queued").utf8)
            )
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        let accepted = try await client.startItemRefresh(
            itemID: "movie:heat", libraryID: "3", mode: .reset, scope(host.baseURL, profileToken: "pvt_pin")
        )

        #expect(accepted.job.id == "job-7")
        #expect(accepted.job.kind == "item_refresh")
        #expect(!accepted.job.terminal)
        #expect(accepted.location == "/api/v2/admin/jobs/job-7")
        #expect(accepted.retryAfter == 5)
        let request = try #require(host.captured.first)
        #expect(request.method == "POST")
        #expect(request.url.path == "/api/v2/admin/items/movie:heat/refresh-metadata")
        #expect(request.header("Authorization") == "Bearer tok")
        #expect(request.header("X-Profile-Id") == "p-owner")
        #expect(request.header("X-Profile-Token") == "pvt_pin")
        #expect(request.header("Content-Type") == "application/json")
        let json = try #require(request.bodyJSON)
        #expect(json["mode"] as? String == "reset")
        #expect(json["library_id"] as? String == "3")
    }

    @Test
    func startItemRefreshOmitsLibraryIDWhenNoneIsKnownAndEscapesTheItemSegment() async throws {
        let host = SiloStubHost([
            .json(202, itemRefreshJobJSON(id: "job-1", state: "queued"))
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        _ = try await client.startItemRefresh(itemID: "series:a/b", libraryID: nil, mode: .quick, scope(host.baseURL))

        let request = try #require(host.captured.first)
        let components = URLComponents(url: request.url, resolvingAgainstBaseURL: false)
        #expect(components?.percentEncodedPath == "/api/v2/admin/items/series:a%2Fb/refresh-metadata")
        let json = try #require(request.bodyJSON)
        #expect(json["library_id"] == nil)
        #expect(json["mode"] as? String == "quick")
    }

    @Test
    func adminJobSendsIfNoneMatchAndKeepsTheValidatorAndRetryAfter() async throws {
        let host = SiloStubHost([
            SiloStubResponse(
                status: 200,
                headers: ["Content-Type": "application/json", "ETag": "\"abc\"", "Retry-After": "5"],
                body: Data(itemRefreshJobJSON(id: "job-7", state: "running").utf8)
            ),
            SiloStubResponse(status: 304, headers: ["ETag": "\"abc\"", "Retry-After": "7"], body: Data())
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        let first = try await client.adminJob(jobID: "job-7", ifNoneMatch: "\"old\"", scope(host.baseURL))
        #expect(first.job?.id == "job-7")
        #expect(first.job?.state == "running")
        #expect(first.etag == "\"abc\"")
        #expect(first.retryAfter == 5)

        let second = try await client.adminJob(jobID: "job-7", ifNoneMatch: "\"abc\"", scope(host.baseURL))
        #expect(second.notModified)
        #expect(second.job == nil)
        #expect(second.retryAfter == 7)

        let requests = host.captured
        #expect(requests.count == 2)
        #expect(requests[0].method == "GET")
        #expect(requests[0].url.path == "/api/v2/admin/jobs/job-7")
        #expect(requests[0].header("If-None-Match") == "\"old\"")
        #expect(requests[1].header("If-None-Match") == "\"abc\"")
    }

    @Test
    func aTerminalItemRefreshJobDecodesTheNamedItemResultAndFailure() throws {
        let succeeded = Data(succeededItemRefreshJobJSON().utf8)
        let job = try JSONDecoder().decode(AdminJob.self, from: succeeded)
        #expect(job.didSucceed)
        #expect(job.itemResult?.requestedContentID == "movie:heat")
        #expect(job.itemResult?.refreshContentID == "movie:tmdb-949")
        #expect(job.itemResult?.newFiles == 2)
        #expect(job.itemResult?.artworkCacheIncomplete == false)

        let failed = Data(failedItemRefreshJobJSON().utf8)
        let failedJob = try JSONDecoder().decode(AdminJob.self, from: failed)
        #expect(failedJob.didFail)
        #expect(failedJob.failureMessage == "Provider unavailable")
    }

    @Test
    func itemAndJobIdentifiersAreEscapedAsOnePathSegment() {
        let itemURL = URLComponents(
            url: TitleRequestURL.metadataAdminRefresh(itemID: "movie:a/b", baseURL: base), resolvingAgainstBaseURL: false
        )
        #expect(itemURL?.percentEncodedPath == "/api/v2/admin/items/movie:a%2Fb/refresh-metadata")
        let jobURL = URLComponents(
            url: TitleRequestURL.adminJob(jobID: "job 1/x", baseURL: base), resolvingAgainstBaseURL: false
        )
        #expect(jobURL?.percentEncodedPath == "/api/v2/admin/jobs/job%201%2Fx")
        #expect(SiloAPIEntryPoint.adminJob.path == "/api/v2/admin/jobs/{id}")
        #expect(SiloAPIEntryPoint.adminItemRefreshMetadata.path == "/api/v2/admin/items/{id}/refresh-metadata")
    }
}

// MARK: - Model

@MainActor
struct ItemMetadataRefreshModelTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let fastSleep: @Sendable (Duration) async throws -> Void = { _ in try await Task.sleep(for: .milliseconds(2)) }

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "tok", profileID: "p-owner", profileToken: nil)
    }

    private func makeModel(_ client: ItemRefreshClientStub) -> ItemMetadataRefreshModel {
        ItemMetadataRefreshModel(client: client, scope: { self.scope() }, sleep: fastSleep)
    }

    @Test
    func aRefreshQueuesTheItemsJobAndMonitorsItToCompletion() async {
        let client = ItemRefreshClientStub(jobResults: [
            .success(AdminJobPollResult(
                job: AdminJob(
                    id: "job-7", kind: "item_refresh", state: "running", terminal: false,
                    progress: JobProgress(current: 1, total: 4, unit: "steps")
                ),
                etag: "e1", retryAfter: 5
            )),
            .success(AdminJobPollResult(
                job: AdminJob(
                    id: "job-7", kind: "item_refresh", state: "succeeded", terminal: true, progress: nil,
                    itemResult: ItemRefreshResult(
                        requestedContentID: "movie:heat", refreshContentID: "movie:heat", newFiles: 0
                    )
                ),
                etag: "e2", retryAfter: nil
            ))
        ])
        let model = makeModel(client)
        defer { model.reset() }
        var updates: [ItemMetadataRefreshUpdate] = []
        model.onChange = { updates.append($0) }

        let outcome = await model.refresh("movie:heat")

        #expect(outcome == .accepted(jobID: "job-7"))
        // Only the one item was asked for, in quick mode by default (no library).
        #expect(client.startCalls.map(\.itemID) == ["movie:heat"])
        #expect(client.startCalls.first?.libraryID == nil)
        #expect(model.isActive("movie:heat"))
        #expect(model.state(for: "movie:heat").phase == "running")
        // Submission alone is never completion.
        #expect(updates.contains { $0.terminal != nil } == false)

        await waitForItemRefresh { model.state(for: "movie:heat").phase == "succeeded" }

        #expect(model.state(for: "movie:heat").phase == "succeeded")
        #expect(!model.isActive("movie:heat"))
        // Another item is untouched.
        #expect(model.state(for: "movie:other") == .idle)
        #expect(!model.isActive("movie:other"))
        // The second poll sent the first poll's ETag as If-None-Match.
        let jobCalls = client.jobCalls
        #expect(jobCalls.map(\.jobID) == ["job-7", "job-7"])
        #expect(jobCalls.first?.ifNoneMatch == nil)
        #expect(jobCalls.last?.ifNoneMatch == "e1")
        // The terminal outcome was announced exactly once.
        let terminals = updates.filter { $0.terminal != nil }
        #expect(terminals.count == 1)
        #expect(terminals.first?.terminal == .succeeded(detail: nil))
        #expect(terminals.first?.refreshedContentID == "movie:heat")
    }

    @Test
    func aRepeatedPressWhileRunningDoesNotSubmitTwice() async {
        let client = ItemRefreshClientStub()
        let model = makeModel(client)
        defer { model.reset() }

        let first = await model.refresh("movie:heat")
        let second = await model.refresh("movie:heat")

        #expect(first == .accepted(jobID: "job-7"))
        #expect(second == .alreadyInProgress)
        #expect(client.startCalls.count == 1)
        // A different item is never blocked by another item's refresh.
        let other = await model.refresh("movie:other")
        #expect(other == .accepted(jobID: "job-7"))
        #expect(client.startCalls.map(\.itemID) == ["movie:heat", "movie:other"])
    }

    @Test
    func anAlreadyRunningConflictIsReportedGracefully() async {
        let client = ItemRefreshClientStub(startResults: [
            .failure(itemProblem(409, "A metadata refresh is already queued or running for this item"))
        ])
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.refresh("movie:heat")

        guard case .failed(let message) = outcome else {
            Issue.record("expected failure, got \(outcome)")
            return
        }
        #expect(message.contains("already running"))
        #expect(client.startCalls.count == 1)
        #expect(client.jobCalls.isEmpty)
        #expect(!model.isActive("movie:heat"))
        #expect(model.state(for: "movie:heat").phase == "failed")
    }

    @Test
    func aConflictSayingTheItemHasNoFilesIsReportedAsTheServersExplanation() async {
        let client = ItemRefreshClientStub(startResults: [
            .failure(itemProblem(409, "cannot determine scan scope because this item has no indexed files"))
        ])
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.refresh("movie:heat")

        guard case .failed(let message) = outcome else {
            Issue.record("expected failure, got \(outcome)")
            return
        }
        #expect(message.contains("no indexed files"))
    }

    /// `docs/admin-catalog-api.md`: one code names the case a person can act
    /// on; any other 422 means the server predates reset.
    @Test(arguments: [("reordered_series", "Reset the whole title"), ("enum", "Update Silo")])
    func aRefusedResetSaysWhy(code: String, expected: String) async {
        let refusal = SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/validation_failed", title: "Validation failed",
            status: 422, detail: "", instance: "",
            errors: [ProblemError(location: "body.mode", code: code, detail: "")]))
        let client = ItemRefreshClientStub(startResults: [.failure(refusal)])
        let model = makeModel(client)
        guard case .failed(let message) = await model.refresh("season:1", mode: .reset) else {
            Issue.record("expected a refusal")
            return
        }
        #expect(message.contains(expected))
        #expect(client.modes == [.reset])
        #expect(model.state(for: "season:1").mode == "reset")
        #expect(!model.state(for: "season:1").isBusy)
    }

    @Test
    func aForbiddenRefreshIsReportedAsPermissionAndNeverRetried() async {
        let client = ItemRefreshClientStub(startResults: [.failure(itemProblem(403))])
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.refresh("movie:heat")

        guard case .failed(let message) = outcome else {
            Issue.record("expected failure, got \(outcome)")
            return
        }
        #expect(message.contains("can't refresh metadata"))
        #expect(client.startCalls.count == 1)
        #expect(client.jobCalls.isEmpty)
        #expect(!model.isActive("movie:heat"))
    }

    @Test
    func aFailedJobReportsTheServersFailureOnce() async {
        let client = ItemRefreshClientStub(jobResults: [
            .success(AdminJobPollResult(
                job: AdminJob(
                    id: "job-7", kind: "item_refresh", state: "failed", terminal: true, progress: nil,
                    failure: JobFailureSummary(type: "x", title: "Job failed", detail: "Provider unavailable", retryable: false)
                ),
                etag: "e1", retryAfter: nil
            ))
        ])
        let model = makeModel(client)
        defer { model.reset() }
        var updates: [ItemMetadataRefreshUpdate] = []
        model.onChange = { updates.append($0) }

        _ = await model.refresh("movie:heat")
        await waitForItemRefresh { model.state(for: "movie:heat").phase == "failed" }

        #expect(model.state(for: "movie:heat").phase == "failed")
        #expect(model.state(for: "movie:heat").message == "Provider unavailable")
        #expect(!model.isActive("movie:heat"))
        let terminals = updates.filter { $0.terminal != nil }
        #expect(terminals.count == 1)
        #expect(terminals.first?.terminal == .failed(message: "Provider unavailable"))
    }

    @Test
    func aCanceledJobReadsAsCanceled() async {
        let client = ItemRefreshClientStub(jobResults: [
            .success(AdminJobPollResult(
                job: AdminJob(id: "job-7", kind: "item_refresh", state: "canceled", terminal: true, progress: nil),
                etag: "e1", retryAfter: nil
            ))
        ])
        let model = makeModel(client)
        defer { model.reset() }
        var updates: [ItemMetadataRefreshUpdate] = []
        model.onChange = { updates.append($0) }

        _ = await model.refresh("movie:heat")
        await waitForItemRefresh { model.state(for: "movie:heat").phase == "canceled" }

        #expect(model.state(for: "movie:heat").phase == "canceled")
        #expect(!model.isActive("movie:heat"))
        #expect(updates.filter { $0.terminal == .canceled }.count == 1)
    }

    @Test
    func aConditionalPollThatIsNotModifiedKeepsWaitingWithoutReapplyingTheJob() async {
        let client = ItemRefreshClientStub(jobResults: [
            .success(AdminJobPollResult(job: nil, etag: "e1", retryAfter: 1)), // 304
            .success(AdminJobPollResult(
                job: AdminJob(id: "job-7", kind: "item_refresh", state: "succeeded", terminal: true, progress: nil),
                etag: "e2", retryAfter: nil
            ))
        ])
        let model = makeModel(client)
        defer { model.reset() }

        _ = await model.refresh("movie:heat")
        await waitForItemRefresh { model.state(for: "movie:heat").phase == "succeeded" }

        #expect(model.state(for: "movie:heat").phase == "succeeded")
        let jobCalls = client.jobCalls
        #expect(jobCalls.count == 2)
        #expect(jobCalls.last?.ifNoneMatch == "e1")
    }

    @Test
    func aJobThatBecameHiddenStopsPollingAndDoesNotClaimSuccess() async {
        let client = ItemRefreshClientStub(jobResults: [.failure(itemProblem(404))])
        let model = makeModel(client)
        defer { model.reset() }

        _ = await model.refresh("movie:heat")
        await waitForItemRefresh { model.state(for: "movie:heat").phase == "failed" }

        #expect(model.state(for: "movie:heat").phase == "failed")
        #expect(!model.isActive("movie:heat"))
        #expect(client.jobCalls.count == 1)
    }

    @Test
    func resetStopsPollingAndForgetsState() async {
        let client = ItemRefreshClientStub(jobResults: [
            .success(AdminJobPollResult(
                job: AdminJob(id: "job-7", kind: "item_refresh", state: "running", terminal: false, progress: nil),
                etag: "e1", retryAfter: 60
            ))
        ])
        let model = makeModel(client)

        _ = await model.refresh("movie:heat")
        #expect(model.isActive("movie:heat"))
        model.reset()

        #expect(!model.isActive("movie:heat"))
        #expect(model.state(for: "movie:heat") == .idle)
    }
}
