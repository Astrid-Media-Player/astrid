//
//  LibraryAdminTests.swift
//  AstridTests
//
//  The library management actions on a library's sidebar menu: Scan Library
//  Files (`startLibraryScan`) and Refresh All Metadata
//  (`refreshLibraryMetadata` + `getLibraryJob`). Wire-level tests check the
//  exact requests against the documented v2 contract; model tests cover the
//  state machine, duplicate prevention, the per-library refresh lock (409),
//  permission refusals and job monitoring to a terminal state.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Wire shapes

struct LibraryAdminWireTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope(_ baseURL: URL, profileToken: String? = nil) -> ProfileScope {
        ProfileScope(baseURL: baseURL, accessToken: "tok", profileID: "p-parent", profileToken: profileToken)
    }

    @Test
    func startLibraryScanPostsTheLibraryIDToTheScanRoute() async throws {
        let host = SiloStubHost([
            .json(202, #"{"status":"accepted","mode":"library","library_id":"1"}"#)
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        let result = try await client.startLibraryScan(libraryID: "1", scope(host.baseURL, profileToken: "pvt_pin"))

        #expect(result.status == "accepted")
        #expect(result.mode == "library")
        #expect(result.libraryID == "1")
        let request = try #require(host.captured.first)
        #expect(request.method == "POST")
        #expect(request.url.path == "/api/v2/scan")
        #expect(request.header("Authorization") == "Bearer tok")
        #expect(request.header("X-Profile-Id") == "p-parent")
        #expect(request.header("X-Profile-Token") == "pvt_pin")
        #expect(request.header("Content-Type") == "application/json")
        let json = try #require(request.bodyJSON)
        #expect(Set(json.keys) == ["library_id"])
        #expect(json["library_id"] as? String == "1")
    }

    @Test
    func refreshLibraryMetadataPostsQuickModeToTheLibraryRoute() async throws {
        let host = SiloStubHost([
            .json(202, (#"{"id":"job-2","kind":"library_refresh","state":"queued","terminal":false,"cancelable":true,"# +
                  #""created_at":"2026-01-02T03:04:05.678Z"}"#))
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        let job = try await client.refreshLibraryMetadata(libraryID: "1", mode: .quick, scope(host.baseURL))

        #expect(job.id == "job-2")
        #expect(job.kind == "library_refresh")
        #expect(job.state == "queued")
        #expect(!job.terminal)
        #expect(job.cancelable)
        let request = try #require(host.captured.first)
        #expect(request.method == "POST")
        #expect(request.url.path == "/api/v2/libraries/1/refresh-metadata")
        #expect(request.header("X-Profile-Id") == "p-parent")
        let json = try #require(request.bodyJSON)
        #expect(Set(json.keys) == ["mode"])
        #expect(json["mode"] as? String == "quick")
    }

    @Test
    func aFullRefreshSendsFullMode() async throws {
        let host = SiloStubHost([
            .json(202, (#"{"id":"job-3","kind":"library_refresh","state":"queued","terminal":false,"cancelable":true,"# +
                  #""created_at":"2026-01-02T03:04:05.678Z"}"#))
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        _ = try await client.refreshLibraryMetadata(libraryID: "1", mode: .full, scope(host.baseURL))

        let request = try #require(host.captured.first)
        #expect(request.bodyJSON?["mode"] as? String == "full")
    }

    @Test
    func aConflictOnRefreshSurfacesAsAProblem() async throws {
        let host = SiloStubHost([
            .problem(409, (#"{"type":"https://siloserver.org/docs/api/v2/problems/conflict","title":"Conflict","status":409,"# +
                     #""detail":"A metadata refresh is already queued or running for this library","instance":""}"#))
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        await #expect(throws: SiloAPIError.self) {
            _ = try await client.refreshLibraryMetadata(libraryID: "1", mode: .quick, scope(host.baseURL))
        }
    }

    @Test
    func libraryJobSendsIfNoneMatchAndKeepsTheValidatorAndRetryAfter() async throws {
        let host = SiloStubHost([
            SiloStubResponse(
                status: 200,
                headers: [
                    "Content-Type": "application/json",
                    "ETag": "\"abc\"",
                    "Retry-After": "5"
                ],
                body: Data((#"{"id":"job-2","kind":"library_refresh","state":"running","terminal":false,"cancelable":true,"# +
                            #""created_at":"2026-01-02T03:04:05.678Z","progress":{"current":3,"total":12,"unit":"items"}}"#).utf8)
            ),
            SiloStubResponse(status: 304, headers: ["ETag": "\"abc\"", "Retry-After": "7"], body: Data())
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        let first = try await client.libraryJob(jobID: "job-2", ifNoneMatch: "\"old\"", scope(host.baseURL))
        #expect(first.job?.state == "running")
        #expect(first.job?.progress?.current == 3)
        #expect(first.job?.progress?.total == 12)
        #expect(first.etag == "\"abc\"")
        #expect(first.retryAfter == 5)
        #expect(first.notModified == false)

        let second = try await client.libraryJob(jobID: "job-2", ifNoneMatch: "\"abc\"", scope(host.baseURL))
        #expect(second.notModified)
        #expect(second.job == nil)
        #expect(second.retryAfter == 7)

        let requests = host.captured
        #expect(requests.count == 2)
        #expect(requests[0].method == "GET")
        #expect(requests[0].url.path == "/api/v2/library-jobs/job-2")
        #expect(requests[0].header("If-None-Match") == "\"old\"")
        #expect(requests[1].header("If-None-Match") == "\"abc\"")
    }

    @Test
    func aTerminalJobDecodesTheNamedResultAndFailure() throws {
        let succeeded = Data((#"{"id":"job-2","kind":"library_refresh","state":"succeeded","terminal":true,"cancelable":false,"# +
            #""created_at":"2026-01-02T03:04:05.678Z","refresh_result":{"library_id":"1","refreshed":12,"failed":1}}"#).utf8)
        let job = try JSONDecoder().decode(LibraryJob.self, from: succeeded)
        #expect(job.didSucceed)
        #expect(job.refreshResult?.refreshed == 12)
        #expect(job.refreshResult?.failed == 1)

        let failed = Data((#"{"id":"job-2","kind":"library_refresh","state":"failed","terminal":true,"cancelable":false,"# +
            #""created_at":"2026-01-02T03:04:05.678Z","failure":{"type":"https://siloserver.org/docs/api/v2/problems/job_failed","# +
            #""title":"Job failed","detail":"The operation could not finish.","retryable":false}}"#).utf8)
        let failedJob = try JSONDecoder().decode(LibraryJob.self, from: failed)
        #expect(failedJob.didFail)
        #expect(failedJob.failure?.detail == "The operation could not finish.")
    }

    @Test
    func cancelLibraryJobPostsToTheCancelRoute() async throws {
        let host = SiloStubHost([
            .json(202, (#"{"id":"job-2","kind":"library_refresh","state":"canceling","terminal":false,"cancelable":true,"# +
                  #""created_at":"2026-01-02T03:04:05.678Z"}"#))
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        let job = try await client.cancelLibraryJob(jobID: "job-2", scope(host.baseURL))

        #expect(job.state == "canceling")
        let request = try #require(host.captured.first)
        #expect(request.method == "POST")
        #expect(request.url.path == "/api/v2/library-jobs/job-2/cancel")
    }

    @Test
    func scanCapabilitiesReadsTheCapabilityDocument() async throws {
        let host = SiloStubHost([
            .json(200, #"{"state":"available","revision":"r1"}"#),
            .json(200, #"{"state":"not_configured","revision":"r2"}"#)
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        let available = try await client.scanCapabilities(scope(host.baseURL))
        #expect(available.isAvailable)
        let missing = try await client.scanCapabilities(scope(host.baseURL))
        #expect(!missing.isAvailable)

        let request = try #require(host.captured.first)
        #expect(request.method == "GET")
        #expect(request.url.path == "/api/v2/scan/capabilities")
    }

    @Test
    func libraryRefreshJobsListsOnlyLibraryRefreshJobsWithTheirLibrary() async throws {
        let host = SiloStubHost([
            .json(200, (#"{"items":[{"id":"job-9","kind":"library_refresh","state":"running","terminal":false,"cancelable":true,"# +
             #""created_at":"2026-01-02T03:04:05.678Z","library_id":"2","library_name":"Shows","# +
             #""progress":{"current":2,"total":10,"unit":"items"}},"# +
             #"{"id":"job-8","kind":"library_refresh","state":"succeeded","terminal":true,"cancelable":false,"# +
             #""created_at":"2026-01-02T03:04:05.678Z","library_id":"1","# +
             #""refresh_result":{"library_id":"1","refreshed":4,"failed":0}}]}"#))
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        let jobs = try await client.libraryRefreshJobs(scope(host.baseURL))

        #expect(jobs.count == 2)
        #expect(jobs[0].kind == "library_refresh")
        #expect(jobs[0].libraryID == "2")
        #expect(jobs[0].isActive)
        #expect(jobs[0].progress?.current == 2)
        #expect(jobs[1].terminal)
        #expect(jobs[1].refreshResult?.refreshed == 4)
        let request = try #require(host.captured.first)
        #expect(request.method == "GET")
        #expect(request.url.path == "/api/v2/admin/jobs")
        let query = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.contains { $0.name == "kind" && $0.value == "library_refresh" })
        #expect(query.contains { $0.name == "limit" && $0.value == "50" })
    }

    @Test
    func listLibrariesKeepsLastScannedAt() async throws {
        let host = SiloStubHost([
            .json(200, (#"{"items":[{"id":"1","name":"Movies","type":"movies","last_scanned_at":"2026-01-02T03:04:05.678Z"},"# +
                  #"{"id":"2","name":"Shows","type":"series"}]}"#))
        ])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        let libraries = try await client.adminLibraries(scope(host.baseURL))

        #expect(host.captured.first?.url.path == "/api/v2/libraries")
        #expect(libraries.first?.lastScannedAt == "2026-01-02T03:04:05.678Z")
        #expect(libraries.last?.lastScannedAt == nil)
    }

    @Test
    func libraryIdentifiersAreEscapedAsOnePathSegment() {
        let url = URLComponents(
            url: LibraryAdminRequestURL.refreshMetadata(libraryID: "a/b", baseURL: base),
            resolvingAgainstBaseURL: false)
        #expect(url?.percentEncodedPath == "/api/v2/libraries/a%2Fb/refresh-metadata")
        let jobURL = URLComponents(url: LibraryAdminRequestURL.libraryJob(jobID: "job 1/x", baseURL: base), resolvingAgainstBaseURL: false)
        #expect(jobURL?.percentEncodedPath == "/api/v2/library-jobs/job%201%2Fx")
        let cancelURL = LibraryAdminRequestURL.cancelLibraryJob(jobID: "job-2", baseURL: base)
        #expect(cancelURL.path == "/api/v2/library-jobs/job-2/cancel")
    }
}
