//
//  LibraryAdminRefreshModelTests.swift
//  AstridTests
//
//  Model tests for metadata refresh: marking, cancellation, duplicate
//  prevention, permission refusals and job monitoring.
//

import Foundation
import Testing

@testable import Astrid

extension LibraryAdminModelTests {
    // MARK: Refresh

    @Test(arguments: [true, false])
    func resetDiscardsAnInFlightPollEvenWhenTheClientIgnoresCancellation(forbidden: Bool) async throws {
        let client = LibraryAdminStub(jobResults: forbidden ? [.failure(problem(403))] : [])
        let gate = SuspendedRead()
        await client.holdJobRead(gate)
        let model = makeModel(client)
        _ = await model.refreshMetadata("1")
        let poll = try #require(model.pollTasks["1"])
        await gate.waitForRead()
        model.reset()
        await gate.release()
        await poll.value

        #expect(model.snapshot().libraries.isEmpty)
        #expect(model.pollTasks.isEmpty)
        #expect(await client.jobCalls.count == 1)
    }

    @Test
    func aRefreshQueuesQuickModeAndMonitorsTheJobToCompletion() async {
        let client = LibraryAdminStub(
            refreshResults: [.success(LibraryJob(
                id: "job-2", kind: "library_refresh", state: "queued", terminal: false, cancelable: true))],
            jobResults: [
                .success(LibraryJobPollResult(
                    job: LibraryJob(id: "job-2", kind: "library_refresh", state: "running", terminal: false, cancelable: true,
                                    progress: JobProgress(current: 3, total: 12, unit: "items")),
                    etag: "e1", retryAfter: 5
                )),
                .success(LibraryJobPollResult(
                    job: LibraryJob(id: "job-2", kind: "library_refresh", state: "succeeded", terminal: true, cancelable: false,
                                    refreshResult: LibraryRefreshJobResult(libraryID: "1", refreshed: 12, failed: 0)),
                    etag: "e2", retryAfter: nil
                ))
            ]
        )
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.refreshMetadata("1", mode: .quick)

        #expect(outcome == .accepted)
        #expect(await client.refreshCalls.map(\.libraryID) == ["1"])
        #expect(await client.refreshCalls.map(\.mode) == [.quick])
        #expect(model.isRefreshActive("1"))
        #expect(model.snapshot().libraries.first?.refresh.phase == "running")

        await waitUntil { model.snapshot().libraries.first?.refresh.phase == "succeeded" }

        let refresh = model.snapshot().libraries.first(where: { $0.libraryID == "1" })?.refresh
        #expect(refresh?.phase == "succeeded")
        #expect(refresh?.detail == "12 items were refreshed.")
        #expect(!model.isRefreshActive("1"))
        // The second poll sent the first poll's ETag as If-None-Match.
        let jobCalls = await client.jobCalls
        #expect(jobCalls.map(\.jobID) == ["job-2", "job-2"])
        #expect(jobCalls.first?.ifNoneMatch == nil)
        #expect(jobCalls.last?.ifNoneMatch == "e1")
        // Only the metadata refresh ran; no scan was started.
        #expect(await client.scanCalls.isEmpty)
    }

    @Test
    func aRefreshJobThatFailsReportsTheServersFailure() async {
        let client = LibraryAdminStub(jobResults: [
            .success(LibraryJobPollResult(
                job: LibraryJob(id: "job-2", kind: "library_refresh", state: "failed", terminal: true, cancelable: false,
                                failure: JobFailureSummary(
                                    type: "x", title: "Job failed", detail: "Provider unavailable", retryable: false)),
                etag: "e1", retryAfter: nil
            ))
        ])
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.refreshMetadata("1")

        #expect(outcome == .accepted)
        await waitUntil { model.snapshot().libraries.first?.refresh.phase == "failed" }
        let refresh = model.snapshot().libraries.first(where: { $0.libraryID == "1" })?.refresh
        #expect(refresh?.phase == "failed")
        #expect(refresh?.message == "Provider unavailable")
        #expect(!model.isRefreshActive("1"))
    }

    @Test
    func aRefreshJobCanceledElsewhereReadsAsCanceled() async {
        let client = LibraryAdminStub(jobResults: [
            .success(LibraryJobPollResult(
                job: LibraryJob(id: "job-2", kind: "library_refresh", state: "canceled", terminal: true, cancelable: false),
                etag: "e1", retryAfter: nil
            ))
        ])
        let model = makeModel(client)
        defer { model.reset() }

        _ = await model.refreshMetadata("1")
        await waitUntil { model.snapshot().libraries.first?.refresh.phase == "canceled" }

        let refresh = model.snapshot().libraries.first(where: { $0.libraryID == "1" })?.refresh
        #expect(refresh?.phase == "canceled")
        #expect(!model.isRefreshActive("1"))
    }

    @Test
    func aConditionalPollThatIsNotModifiedKeepsWaitingWithoutReapplyingTheJob() async {
        let client = LibraryAdminStub(jobResults: [
            .success(LibraryJobPollResult(job: nil, etag: "e1", retryAfter: 1)), // 304
            .success(LibraryJobPollResult(
                job: LibraryJob(id: "job-2", kind: "library_refresh", state: "succeeded", terminal: true, cancelable: false),
                etag: "e2", retryAfter: nil
            ))
        ])
        let model = makeModel(client)
        defer { model.reset() }

        _ = await model.refreshMetadata("1")
        await waitUntil { model.snapshot().libraries.first?.refresh.phase == "succeeded" }

        #expect(model.snapshot().libraries.first?.refresh.phase == "succeeded")
        let jobCalls = await client.jobCalls
        #expect(jobCalls.count == 2)
        #expect(jobCalls.last?.ifNoneMatch == "e1")
    }

    @Test
    func aRefreshPressWhileRunningDoesNotSubmitTwice() async {
        let client = LibraryAdminStub()
        let model = makeModel(client)
        defer { model.reset() }

        let first = await model.refreshMetadata("1")
        let second = await model.refreshMetadata("1")

        #expect(first == .accepted)
        #expect(second == .alreadyInProgress)
        #expect(await client.refreshCalls.count == 1)
    }

    @Test
    func aConflictFromThePerLibraryRefreshLockIsReportedAsAlreadyRunning() async {
        let client = LibraryAdminStub(refreshResults: [
            .failure(problem(409, "A metadata refresh is already queued or running for this library"))
        ])
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.refreshMetadata("1")

        guard case .failed(let message) = outcome else {
            Issue.record("expected failure, got \(outcome)")
            return
        }
        #expect(message.contains("already in progress"))
        #expect(await client.refreshCalls.count == 1)
        #expect(await client.jobCalls.isEmpty)
        let refresh = model.snapshot().libraries.first(where: { $0.libraryID == "1" })?.refresh
        #expect(refresh?.phase == "failed")
        #expect(!model.isRefreshActive("1"))
    }

    @Test
    func aForbiddenRefreshIsReportedAsPermission() async {
        let client = LibraryAdminStub(refreshResults: [.failure(problem(403))])
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.refreshMetadata("1")

        guard case .failed(let message) = outcome else {
            Issue.record("expected failure, got \(outcome)")
            return
        }
        #expect(message.contains("administrator"))
    }

    @Test
    func aNonActingAdministratorNeverRefreshes() async {
        let client = LibraryAdminStub()
        let model = makeModel(client, actingAdmin: false)
        defer { model.reset() }

        let outcome = await model.refreshMetadata("1")

        guard case .failed = outcome else {
            Issue.record("expected refusal, got \(outcome)")
            return
        }
        #expect(await client.refreshCalls.isEmpty)
    }

    @Test
    func cancellingARunningRefreshRequestsCancellationThenFollowsTheJob() async {
        let client = LibraryAdminStub(
            jobResults: [
                .success(LibraryJobPollResult(
                    job: LibraryJob(id: "job-2", kind: "library_refresh", state: "running", terminal: false, cancelable: true),
                    etag: "e1", retryAfter: 1
                )),
                .success(LibraryJobPollResult(
                    job: LibraryJob(id: "job-2", kind: "library_refresh", state: "canceled", terminal: true, cancelable: false),
                    etag: "e2", retryAfter: nil
                ))
            ]
        )
        let model = makeModel(client)
        defer { model.reset() }

        _ = await model.refreshMetadata("1")
        await waitUntil { model.snapshot().libraries.first?.refresh.phase == "running" }
        let outcome = await model.cancelRefresh("1")

        #expect(outcome == .accepted)
        #expect(await client.cancelCalls == ["job-2"])
        await waitUntil { model.snapshot().libraries.first?.refresh.phase == "canceled" }
        #expect(model.snapshot().libraries.first?.refresh.phase == "canceled")
    }

    @Test
    func aJobThatBecameHiddenStopsPollingAndDoesNotClaimSuccess() async {
        let client = LibraryAdminStub(jobResults: [
            .failure(problem(403))
        ])
        let model = makeModel(client)
        defer { model.reset() }

        _ = await model.refreshMetadata("1")
        await waitUntil { model.snapshot().libraries.first?.refresh.phase == "failed" }

        #expect(model.snapshot().libraries.first?.refresh.phase == "failed")
        #expect(!model.isRefreshActive("1"))
        #expect(await client.jobCalls.count == 1)
    }

    @Test
    func resetStopsPollingAndForgetsState() async {
        let client = LibraryAdminStub(jobResults: [
            .success(LibraryJobPollResult(
                job: LibraryJob(id: "job-2", kind: "library_refresh", state: "running", terminal: false, cancelable: true),
                etag: "e1", retryAfter: 60
            ))
        ])
        let model = makeModel(client)
        defer { model.reset() }

        _ = await model.refreshMetadata("1")
        #expect(model.isRefreshActive("1"))
        model.reset()

        #expect(!model.isRefreshActive("1"))
        #expect(model.snapshot().libraries.isEmpty)
    }

    @Test
    func snapshotIsUnavailableForANonActingAdministrator() {
        let model = makeModel(LibraryAdminStub(), actingAdmin: false)
        let snapshot = model.snapshot()
        #expect(!snapshot.available)
        #expect(snapshot.libraries.isEmpty)
    }

    // MARK: Scan completion through last_scanned_at

    @Test
    func theScanIndicatorStopsWhenTheLibrarysLastScannedAtAdvances() async {
        let before = Library(id: "1", name: "Movies", kind: .movies, lastScannedAt: "2026-01-01T00:00:00.000Z")
        let after = Library(id: "1", name: "Movies", kind: .movies, lastScannedAt: "2026-01-01T00:05:00.000Z")
        let client = LibraryAdminStub(librarySnapshots: [[before], [before], [after]])
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.scan("1")
        #expect(outcome == .accepted)
        #expect(model.isScanActive("1"))

        await waitUntil { !model.isScanActive("1") }
        #expect(!model.isScanActive("1"))
        let library = model.snapshot().libraries.first(where: { $0.libraryID == "1" })
        #expect(library?.scan.phase == "idle")
        // The monitor read the library list (not a per-card loop).
        #expect(await client.libraryCalls >= 2)
    }

    @Test
    func aScanIndicatorDoesNotStayUpWhenTheMonitorCannotReadTheLibrary() async {
        let base = Library(id: "1", name: "Movies", kind: .movies, lastScannedAt: "2026-01-01T00:00:00.000Z")
        let client = LibraryAdminStub(librarySnapshots: [[base]])
        let model = makeModel(client)
        defer { model.reset() }

        // The baseline read succeeds; then the server goes away and the
        // monitor's reads fail. The indicator stops after the bounded retries
        // rather than staying up indefinitely.
        let outcome = await model.scan("1")
        #expect(outcome == .accepted)
        #expect(model.isScanActive("1"))
        await client.setLibraryFailureAfter(1)
        await waitUntil({ !model.isScanActive("1") }, timeout: .seconds(5))

        #expect(!model.isScanActive("1"))
        #expect(model.snapshot().libraries.first?.scan.phase == "idle")
    }

    @Test
    func aScanMonitorStopsWhenTheLibraryIsGone() async {
        let base = Library(id: "1", name: "Movies", kind: .movies, lastScannedAt: "2026-01-01T00:00:00.000Z")
        let client = LibraryAdminStub(librarySnapshots: [[base]])
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.scan("1")
        #expect(outcome == .accepted)
        // The library was deleted (no longer listed): the monitor stops.
        await client.setLibrarySnapshots([[]])
        await waitUntil { !model.isScanActive("1") }

        #expect(!model.isScanActive("1"))
    }

    // MARK: Restoring from listAdminJobs

    @Test
    func restoringAdoptsActiveLibraryRefreshJobsAndPollsThem() async {
        let activeJob = AdminJob(
            id: "job-9", kind: "library_refresh", state: "running", terminal: false,
            progress: JobProgress(current: 2, total: 10, unit: "items"),
            libraryID: "2"
        )
        let finishedJob = AdminJob(
            id: "job-8", kind: "library_refresh", state: "succeeded", terminal: true,
            progress: nil, libraryID: "1",
            refreshResult: LibraryRefreshJobResult(libraryID: "1", refreshed: 4, failed: 0)
        )
        let otherKind = AdminJob(
            id: "job-7", kind: "delete_library", state: "running", terminal: false,
            progress: nil, libraryID: "1"
        )
        let client = LibraryAdminStub(
            jobResults: [
                .success(LibraryJobPollResult(
                    job: LibraryJob(id: "job-9", kind: "library_refresh", state: "succeeded", terminal: true,
                                    refreshResult: LibraryRefreshJobResult(libraryID: "2", refreshed: 10, failed: 0)),
                    etag: "e1", retryAfter: nil
                ))
            ],
            refreshJobs: .success([activeJob, finishedJob, otherKind])
        )
        let model = makeModel(client)
        defer { model.reset() }

        await model.restoreActiveJobs()

        // The running refresh is adopted for library 2; the finished job and
        // the deletion job are not.
        let libraries = model.snapshot().libraries
        #expect(libraries.map(\.libraryID) == ["2"])
        #expect(libraries.first?.refresh.phase == "running")
        #expect(libraries.first?.refresh.progress == 0.2)
        #expect(await client.refreshJobListCalls == 1)
        #expect(await client.refreshCalls.isEmpty) // restoring never subscribes a new refresh
        #expect(await client.scanCalls.isEmpty)

        // The monitor follows the restored job to its terminal state.
        await waitUntil { model.snapshot().libraries.first?.refresh.phase == "succeeded" }
        #expect(model.snapshot().libraries.first?.refresh.phase == "succeeded")
        #expect(model.snapshot().libraries.first?.refresh.detail == "10 items were refreshed.")
        #expect(await client.jobCalls.map(\.jobID) == ["job-9"])
    }

    @Test
    func restoringDoesNotDuplicateAPollForAJobAlreadyTracked() async {
        let activeJob = AdminJob(
            id: "job-9", kind: "library_refresh", state: "running", terminal: false,
            progress: nil, libraryID: "1"
        )
        let client = LibraryAdminStub(
            jobResults: [
                .success(LibraryJobPollResult(
                    job: LibraryJob(id: "job-2", kind: "library_refresh", state: "running", terminal: false, cancelable: true),
                    etag: "e1", retryAfter: 1
                ))
            ],
            refreshJobs: .success([activeJob])
        )
        let model = makeModel(client)
        defer { model.reset() }

        _ = await model.refreshMetadata("1")
        await model.restoreActiveJobs()

        // Library 1 already has its own running job; the list read does not
        // start a second poll for it.
        #expect(model.snapshot().libraries.first?.refresh.phase == "running")
        #expect(await client.refreshCalls.count == 1)
    }

    @Test
    func restoringIsSkippedForANonActingAdministrator() async {
        let client = LibraryAdminStub()
        let model = makeModel(client, actingAdmin: false)
        defer { model.reset() }

        await model.restoreActiveJobs()

        #expect(await client.refreshJobListCalls == 0)
    }

    @Test
    func aRefreshPollThatLosesTheServerStopsTheIndicatorAndRestoresLater() async {
        let client = LibraryAdminStub(jobResults: [.failure(.network(URLError(.cannotConnectToHost)))])
        let model = makeModel(client)
        defer { model.reset() }

        _ = await model.refreshMetadata("1")
        await waitUntil { model.snapshot().libraries.first?.refresh.phase == "idle" }
        #expect(model.snapshot().libraries.first?.refresh.phase == "idle")
        #expect(!model.isRefreshActive("1"))
        // The poll stopped after the bounded retries.
        let calls = await client.jobCalls.count
        #expect(calls == LibraryAdminModel.maxConsecutivePollFailures)
    }
}
