//
//  LibraryAdminModelTests.swift
//  AstridTests
//
//  Model tests for the library management state machine: scan submission,
//  duplicate prevention, capability checks and permission refusals, plus the
//  scripted client they drive.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Model

/// A scripted library-management client counting every call.
actor LibraryAdminStub: LibraryAdminClientProtocol {
    private(set) var scanCalls: [String] = []
    private(set) var refreshCalls: [(libraryID: String, mode: LibraryRefreshBody.Mode)] = []
    private(set) var jobCalls: [(jobID: String, ifNoneMatch: String?)] = []
    private(set) var cancelCalls: [String] = []
    private(set) var capabilityCalls = 0
    private(set) var libraryCalls = 0
    private(set) var refreshJobListCalls = 0

    var capability: Result<ScanCapabilities, SiloAPIError>
    /// One scripted scan answer per call (last repeats).
    var scanResults: [Result<LibraryScanStartResponse, SiloAPIError>]
    var refreshResults: [Result<LibraryJob, SiloAPIError>]
    /// Job poll answers in order (last repeats).
    var jobResults: [Result<LibraryJobPollResult, SiloAPIError>]
    var cancelResult: Result<LibraryJob, SiloAPIError>
    /// `listLibraries` answers in order (last repeats); each is a snapshot of
    /// the libraries with their `last_scanned_at`.
    var librarySnapshots: [[Library]]
    /// When set, `listLibraries` calls after `librarySuccessCount` fail with
    /// this transport error (a server that went away mid-monitor).
    var libraryFailureAfter: Int?
    var libraryFailure: SiloAPIError = .network(URLError(.cannotConnectToHost))
    private var libraryCallCount = 0
    /// `listAdminJobs?kind=library_refresh` answer.
    var refreshJobs: Result<[AdminJob], SiloAPIError>

    init(
        capability: Result<ScanCapabilities, SiloAPIError> = .success(ScanCapabilities(state: "available", allowed: true, revision: "r1")),
        scanResults: [Result<LibraryScanStartResponse, SiloAPIError>] = [
            .success(LibraryScanStartResponse(status: "accepted", mode: "library", libraryID: "1"))
        ],
        refreshResults: [Result<LibraryJob, SiloAPIError>] = [
            .success(LibraryJob(id: "job-2", kind: "library_refresh", state: "queued", terminal: false, cancelable: true))
        ],
        jobResults: [Result<LibraryJobPollResult, SiloAPIError>] = [],
        cancelResult: Result<LibraryJob, SiloAPIError> = .success(
            LibraryJob(id: "job-2", kind: "library_refresh", state: "canceling", terminal: false, cancelable: true)
        ),
        librarySnapshots: [[Library]] = [[
            Library(id: "1", name: "Movies", kind: .movies, lastScannedAt: "2026-01-01T00:00:00.000Z"),
            Library(id: "2", name: "Shows", kind: .tvShows, lastScannedAt: "2026-01-01T00:00:00.000Z")
        ]],
        refreshJobs: Result<[AdminJob], SiloAPIError> = .success([])
    ) {
        self.capability = capability
        self.scanResults = scanResults
        self.refreshResults = refreshResults
        self.jobResults = jobResults
        self.cancelResult = cancelResult
        self.librarySnapshots = librarySnapshots
        self.refreshJobs = refreshJobs
    }

    func scanCapabilities(_ scope: ProfileScope) async throws -> ScanCapabilities {
        capabilityCalls += 1
        return try capability.get()
    }

    func adminLibraries(_ scope: ProfileScope) async throws -> [Library] {
        libraryCalls += 1
        libraryCallCount += 1
        if let libraryFailureAfter, libraryCallCount > libraryFailureAfter {
            throw libraryFailure
        }
        if librarySnapshots.count > 1 { return librarySnapshots.removeFirst() }
        return librarySnapshots[0]
    }

    func setLibrarySnapshots(_ snapshots: [[Library]]) {
        librarySnapshots = snapshots
    }

    func setLibraryFailureAfter(_ count: Int?) {
        libraryFailureAfter = count
    }

    func libraryRefreshJobs(_ scope: ProfileScope) async throws -> [AdminJob] {
        refreshJobListCalls += 1
        return try refreshJobs.get()
    }

    func startLibraryScan(libraryID: String, _ scope: ProfileScope) async throws -> LibraryScanStartResponse {
        scanCalls.append(libraryID)
        await scanGate?.pause()
        return try nextScan().get()
    }

    private var scanGate: SuspendedRead?

    func holdScan(_ gate: SuspendedRead) {
        scanGate = gate
    }

    func refreshLibraryMetadata(
        libraryID: String, mode: LibraryRefreshBody.Mode, _ scope: ProfileScope
    ) async throws -> LibraryJob {
        refreshCalls.append((libraryID, mode))
        return try nextRefresh().get()
    }

    private var jobGate: SuspendedRead?

    func holdJobRead(_ gate: SuspendedRead) {
        jobGate = gate
    }

    func libraryJob(jobID: String, ifNoneMatch: String?, _ scope: ProfileScope) async throws -> LibraryJobPollResult {
        jobCalls.append((jobID, ifNoneMatch))
        await jobGate?.pause()
        return try nextJob().get()
    }

    func cancelLibraryJob(jobID: String, _ scope: ProfileScope) async throws -> LibraryJob {
        cancelCalls.append(jobID)
        return try cancelResult.get()
    }

    /// The next scripted answer; once the script is down to its last entry
    /// that entry repeats, so a poll loop never runs past the script.
    private func nextScan() -> Result<LibraryScanStartResponse, SiloAPIError> {
        if scanResults.count > 1 { return scanResults.removeFirst() }
        return scanResults[0]
    }

    private func nextRefresh() -> Result<LibraryJob, SiloAPIError> {
        if refreshResults.count > 1 { return refreshResults.removeFirst() }
        return refreshResults[0]
    }

    private func nextJob() -> Result<LibraryJobPollResult, SiloAPIError> {
        if jobResults.isEmpty {
            // No script: the job stays queued, so a poll loop in a test that
            // ends before completion never runs past the script.
            return .success(LibraryJobPollResult(
                job: LibraryJob(id: "job-2", kind: "library_refresh", state: "queued", terminal: false, cancelable: true),
                etag: "e1", retryAfter: 1
            ))
        }
        if jobResults.count > 1 { return jobResults.removeFirst() }
        return jobResults[0]
    }
}

func problem(_ status: Int, _ detail: String = "") -> SiloAPIError {
    .problem(SiloProblem(
        type: "https://siloserver.org/docs/api/v2/problems/\(status == 409 ? "conflict" : "permission_denied")",
        title: status == 409 ? "Conflict" : "Permission denied",
        status: status,
        detail: detail,
        instance: ""
    ))
}

/// Waits (briefly) until `condition` holds, so a poll task started by the
/// model can settle without sleeping a real poll interval.
@MainActor
func waitUntil(_ condition: @MainActor () -> Bool, timeout: Duration = .seconds(3)) async {
    let deadline = ContinuousClock.now + timeout
    while !condition() && ContinuousClock.now < deadline {
        try? await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor
struct LibraryAdminModelTests {
    let base = URL(string: "http://10.10.0.2:8090")!
    let fastSleep: @Sendable (Duration) async throws -> Void = { _ in try await Task.sleep(for: .milliseconds(2)) }

    func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "tok", profileID: "p-parent", profileToken: nil)
    }

    func makeModel(
        _ client: LibraryAdminStub, actingAdmin: Bool = true
    ) -> LibraryAdminModel {
        LibraryAdminModel(
            client: client,
            isActingAdministrator: { actingAdmin },
            scope: { self.scope() },
            sleep: fastSleep
        )
    }

    // MARK: Scan

    @Test
    func aScanIsAcceptedForTheSelectedLibraryAndReportsRunning() async {
        let client = LibraryAdminStub()
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.scan("1")

        #expect(outcome == .accepted)
        #expect(await client.scanCalls == ["1"])
        #expect(model.isScanActive("1"))
        #expect(!model.isScanActive("2"))
        let snapshot = model.snapshot()
        let library = snapshot.libraries.first(where: { $0.libraryID == "1" })
        #expect(library?.scan.phase == "running")
        #expect(library?.scan.isBusy == true)
        // The scan never touches the metadata refresh route.
        #expect(await client.refreshCalls.isEmpty)
    }

    @Test
    func aRepeatedScanPressWhileRunningDoesNotSubmitTwice() async {
        let client = LibraryAdminStub()
        let model = makeModel(client)
        defer { model.reset() }

        let first = await model.scan("1")
        let second = await model.scan("1")

        #expect(first == .accepted)
        #expect(second == .alreadyInProgress)
        #expect(await client.scanCalls == ["1"])
    }

    @Test
    func aScanRefusalIsReportedAndNotRetried() async {
        let client = LibraryAdminStub(scanResults: [.failure(problem(403))])
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.scan("1")

        guard case .failed(let message) = outcome else {
            Issue.record("expected failure, got \(outcome)")
            return
        }
        #expect(!message.isEmpty)
        #expect(await client.scanCalls == ["1"])
        let library = model.snapshot().libraries.first(where: { $0.libraryID == "1" })
        #expect(library?.scan.phase == "failed")
        #expect(!model.isScanActive("1"))
    }

    @Test
    func aNonActingAdministratorNeverScans() async {
        let client = LibraryAdminStub()
        let model = makeModel(client, actingAdmin: false)
        defer { model.reset() }

        let outcome = await model.scan("1")

        guard case .failed = outcome else {
            Issue.record("expected refusal, got \(outcome)")
            return
        }
        #expect(await client.scanCalls.isEmpty)
        #expect(await client.capabilityCalls == 0)
        #expect(!model.snapshot().available)
    }

    @Test
    func aServerWithoutScanCapabilityIsReportedAsUnavailable() async {
        let client = LibraryAdminStub(
            capability: .success(ScanCapabilities(state: "not_configured", allowed: true, revision: "r1"))
        )
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.scan("1")

        guard case .failed(let message) = outcome else {
            Issue.record("expected failure, got \(outcome)")
            return
        }
        #expect(message.contains("scanning"))
        #expect(await client.scanCalls.isEmpty)
        #expect(await client.capabilityCalls == 1)
        // A second press should not re-ask the capability.
        _ = await model.scan("1")
        #expect(await client.capabilityCalls == 1)
    }

    @Test
    func anOlderServerWithoutTheCapabilityDocumentStillGetsTheScanRequest() async {
        let client = LibraryAdminStub(capability: .failure(.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/not_found",
            title: "Not Found", status: 404, detail: "", instance: ""
        ))))
        let model = makeModel(client)
        defer { model.reset() }

        let outcome = await model.scan("1")

        #expect(outcome == .accepted)
        #expect(await client.scanCalls == ["1"])
    }
}
