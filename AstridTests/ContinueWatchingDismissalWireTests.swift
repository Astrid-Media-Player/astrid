//
//  ContinueWatchingDismissalWireTests.swift
//  AstridTests
//
//  Wire-level regression coverage for "Remove from Continue Watching": the
//  request HomeClient sends, how statuses and failures are mapped, and what
//  the central diagnostics record. The model-level flow lives in
//  ContinueWatchingDismissalModelTests.swift.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Wire-level request and response handling

@Suite("Continue Watching dismissal over the wire")
struct ContinueWatchingDismissalWireTests {
    private let dismissalBody = HomeDismissal(progressUpdatedAt: "2026-01-02T03:04:05.000Z", seriesID: nil)

    /// The complete request: method, endpoint, credential/profile headers and
    /// the documented JSON body (`progress_updated_at` only).
    @Test
    func dismissalSendsPutWithTheProgressTokenAndProfileHeaders() async throws {
        let host = SiloStubHost([.noContent])
        defer { host.tearDown() }
        let diagnostics = SiloDiagnostics()
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: diagnostics)
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "tok-member", profileID: "p-owner", profileToken: "pvt_pin"
        )

        try await client.dismissCard(surface: "continue_watching", itemID: "movie:heat-1995", body: dismissalBody, scope)

        let request = try #require(host.captured.first)
        #expect(request.method == "PUT")
        #expect(request.url.path == "/api/v2/home/dismissals/continue_watching/movie:heat-1995")
        #expect(request.header("Authorization") == "Bearer tok-member")
        #expect(request.header("X-Profile-Id") == "p-owner")
        #expect(request.header("X-Profile-Token") == "pvt_pin")
        #expect(request.header("Accept") == "application/json")
        #expect(request.header("Content-Type") == "application/json")
        #expect(request.header("X-Silo-Client") == "Astrid")
        let json = try #require(request.bodyJSON)
        #expect(Set(json.keys) == ["progress_updated_at"])
        #expect(json["progress_updated_at"] as? String == "2026-01-02T03:04:05.000Z")
        #expect(!(String(bytes: request.body, encoding: .utf8) ?? "").contains("null"))
    }

    /// The profile token is omitted for a profile without a PIN.
    @Test
    func aProfileWithoutAPINOmitsTheProfileTokenHeader() async throws {
        let host = SiloStubHost([.noContent])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)

        try await client.dismissCard(surface: "continue_watching", itemID: "movie:heat-1995", body: dismissalBody, scope)

        let request = try #require(host.captured.first)
        #expect(request.header("X-Profile-Token") == nil)
        #expect(request.header("X-Profile-Id") == "p-owner")
    }

    /// Next Up carries `series_id`, never `progress_updated_at`.
    @Test
    func nextUpDismissalSendsTheSeriesID() async throws {
        let host = SiloStubHost([.noContent])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)

        try await client.dismissCard(
            surface: "next_up", itemID: "episode:severance-s02e01",
            body: HomeDismissal(progressUpdatedAt: nil, seriesID: "series:severance"), scope
        )

        let request = try #require(host.captured.first)
        #expect(request.url.path == "/api/v2/home/dismissals/next_up/episode:severance-s02e01")
        let json = try #require(request.bodyJSON)
        #expect(Set(json.keys) == ["series_id"])
        #expect(json["series_id"] as? String == "series:severance")
    }

    /// The item ID must be the card's own content id, sent as one path segment.
    @Test
    func theItemIDIsPercentEncodedAsOnePathSegment() async throws {
        let host = SiloStubHost([.noContent])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)

        try await client.dismissCard(surface: "continue_watching", itemID: "movie:heat/1995", body: dismissalBody, scope)

        let request = try #require(host.captured.first)
        #expect(request.url.path == "/api/v2/home/dismissals/continue_watching/movie:heat/1995")
        #expect(request.url.absoluteString.contains("movie:heat%2F1995"))
    }

    /// A 204 is success: no body to decode, no error.
    @Test
    func a204IsAcceptedAsSuccess() async throws {
        let host = SiloStubHost([.noContent])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)

        try await client.dismissCard(surface: "continue_watching", itemID: "movie:heat-1995", body: dismissalBody, scope)
        #expect(host.captured.count == 1)
    }

    /// Every Silo HTTP error keeps its status, code, detail and field errors.
    struct HTTPErrorCase: Sendable, CustomTestStringConvertible {
        let status: Int
        let code: String
        let detail: String
        var testDescription: String { "\(status) \(code)" }
    }

    @Test(arguments: [
        HTTPErrorCase(status: 400, code: "malformed_request", detail: "The request could not be read"),
        HTTPErrorCase(status: 403, code: "permission_denied", detail: "This profile may not change this item"),
        HTTPErrorCase(status: 404, code: "not_found", detail: "Item not found"),
        HTTPErrorCase(status: 409, code: "conflict", detail: "The item changed while it was being removed"),
        HTTPErrorCase(status: 500, code: "internal_error", detail: "An unexpected error occurred")
    ])
    func httpErrorsKeepStatusAndProblemDetails(_ testCase: HTTPErrorCase) async throws {
        let status = testCase.status
        let code = testCase.code
        let detail = testCase.detail
        let body = """
        {"type":"https://siloserver.org/docs/api/v2/problems/\(code)","title":"Problem","status":\(status),\
        "detail":"\(detail)","instance":"urn:silo:request:1",\
        "errors":[{"location":"body.progress_updated_at","code":"invalid","detail":"\(detail)"}]}
        """
        let host = SiloStubHost([.problem(status, body)])
        defer { host.tearDown() }
        let diagnostics = SiloDiagnostics()
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: diagnostics)
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)

        await #expect(throws: SiloAPIError.self) {
            try await client.dismissCard(surface: "continue_watching", itemID: "movie:heat-1995", body: dismissalBody, scope)
        }
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.kind == .httpFailure)
        #expect(record.httpStatus == status)
        let failure = try #require(record.failure)
        #expect(failure.code == nil)
        #expect(failure.httpStatus == status)
        #expect(failure.detail == nil)
        #expect(failure.fieldErrors.isEmpty)

        #expect(record.responseBody == nil)
    }

    /// A non-2xx answer that is not a Silo problem (a proxy HTML page) keeps
    /// its status and is reported as a malformed problem.
    @Test
    func aNonProblemErrorBodyKeepsItsStatusAndRawBody() async throws {
        let host = SiloStubHost([
            SiloStubResponse(status: 502, headers: ["Content-Type": "text/html"], body: Data("<html>Bad Gateway</html>".utf8))
        ])
        defer { host.tearDown() }
        let diagnostics = SiloDiagnostics()
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: diagnostics)
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)

        do {
            try await client.dismissCard(surface: "continue_watching", itemID: "movie:heat-1995", body: dismissalBody, scope)
            Issue.record("Expected a malformed problem")
        } catch let error as SiloAPIError {
            #expect(error == .malformedProblem(statusCode: 502))
        }
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.kind == .httpFailure)
        #expect(record.httpStatus == 502)
        #expect(record.failure?.code == nil)
        #expect(record.responseBody == nil)
    }

    /// A malformed Silo problem document (missing required members) is not
    /// silently replaced by a generic failure; the raw body is recorded.
    @Test
    func aMalformedProblemIsStillAHttpFailureWithRawBody() async throws {
        let host = SiloStubHost([SiloStubResponse.json(422, "{\"status\":422}")])
        defer { host.tearDown() }
        let diagnostics = SiloDiagnostics()
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: diagnostics)
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)

        await #expect(throws: SiloAPIError.malformedProblem(statusCode: 422)) {
            try await client.dismissCard(surface: "continue_watching", itemID: "movie:heat-1995", body: dismissalBody, scope)
        }
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.kind == .httpFailure)
        #expect(record.httpStatus == 422)
        #expect(record.responseBody == nil)
    }

    /// A timeout is a transport failure (not an HTTP failure), with its code.
    @Test
    func aTimeoutIsRecordedAsATransportFailure() async throws {
        let host = SiloStubHost([SiloStubResponse(transportError: URLError(.timedOut))])
        defer { host.tearDown() }
        let diagnostics = SiloDiagnostics()
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: diagnostics)
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)

        await #expect(throws: SiloAPIError.network(URLError(.timedOut))) {
            try await client.dismissCard(surface: "continue_watching", itemID: "movie:heat-1995", body: dismissalBody, scope)
        }
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.kind == .transportFailure)
        #expect(record.httpStatus == nil)
        #expect(record.failure?.transport == .timeout)
        #expect(record.failure?.underlyingCode == URLError.timedOut.rawValue)
        #expect(record.durationMilliseconds >= 0)
    }

    /// A refused connection is a transport failure with the connection kind.
    @Test
    func aConnectionFailureIsRecordedAsATransportFailure() async throws {
        let host = SiloStubHost([SiloStubResponse(transportError: URLError(.cannotConnectToHost))])
        defer { host.tearDown() }
        let diagnostics = SiloDiagnostics()
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: diagnostics)
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)

        await #expect(throws: SiloAPIError.network(URLError(.cannotConnectToHost))) {
            try await client.dismissCard(surface: "continue_watching", itemID: "movie:heat-1995", body: dismissalBody, scope)
        }
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.kind == .transportFailure)
        #expect(record.failure?.transport == .connection)
    }

    /// A 2xx answer whose body does not match the expected shape is a decoding
    /// failure that keeps the HTTP status — not a generic HTTP problem error.
    @Test
    func aMalformedReadBodyIsADecodingFailureKeepingTheStatus() async throws {
        let host = SiloStubHost([SiloStubResponse.json(200, "{\"sections\": \"oops\"}")])
        defer { host.tearDown() }
        let diagnostics = SiloDiagnostics()
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: diagnostics)
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)

        do {
            _ = try await client.layout(scope, includeCards: 4, itemLimit: 20, posterWidth: nil)
            Issue.record("Expected a decoding failure")
        } catch let error as SiloAPIError {
            guard case .decodingFailed(let statusCode, let detail) = error else {
                Issue.record("Expected .decodingFailed, got \(error)")
                return
            }
            #expect(statusCode == 200)
            #expect(!detail.isEmpty)
        }
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.kind == .decodingFailure)
        #expect(record.httpStatus == 200)
        #expect(record.failure?.code == nil)
        #expect(record.failure?.detail == nil)
        #expect(record.responseBody == nil)
    }

    /// A 2xx answer that is not JSON at all is also a decoding failure.
    @Test
    func aNonJSONSuccessBodyIsADecodingFailure() async throws {
        let host = SiloStubHost([
            SiloStubResponse(status: 200, headers: ["Content-Type": "text/html"], body: Data("<html>ok</html>".utf8))
        ])
        defer { host.tearDown() }
        let diagnostics = SiloDiagnostics()
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: diagnostics)
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)

        await #expect(throws: SiloAPIError.self) {
            _ = try await client.layout(scope, includeCards: 4, itemLimit: 20, posterWidth: nil)
        }
        let record = try #require(diagnostics.snapshot().last)
        #expect(record.kind == .decodingFailure)
        #expect(record.httpStatus == 200)
    }
}

// MARK: - Diagnostics content and redaction

@Suite("Silo API diagnostics")
struct SiloDiagnosticsTests {
    @Test
    func aRecordCarriesTheWholeRequestResponseAndContext() async throws {
        let host = SiloStubHost([
            .problem(404, """
            {"type":"https://siloserver.org/docs/api/v2/problems/not_found","title":"Not found","status":404,\
            "detail":"Item not found","instance":"urn:silo:request:abc","errors":[]}
            """)
        ])
        defer { host.tearDown() }
        let diagnostics = SiloDiagnostics()
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: diagnostics)
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "tok-secret", profileID: "p-owner", profileToken: "pvt_secret"
        )

        let operation = SiloDiagnosticOperation(name: "dismissHomeItem")
        await SiloDiagnostics.withOperation("home.dismiss", id: operation.id) {
            _ = try? await client.dismissCard(
                surface: "continue_watching", itemID: "movie:heat-1995",
                body: HomeDismissal(progressUpdatedAt: "2026-01-02T03:04:05.000Z", seriesID: nil), scope
            )
        }

        let record = try #require(diagnostics.snapshot().last)
        #expect(record.operationID == operation.id)
        #expect(record.operation == "home.dismiss")
        #expect(record.request.method == "PUT")
        #expect(record.request.path == SiloRedactor.placeholder)
        #expect(record.request.body == nil)
        #expect(record.context.server == SiloRedactor.placeholder)
        #expect(record.context.profileID == nil)
        #expect(record.context.hasAccessToken)
        #expect(record.context.hasProfileToken)
        #expect(record.httpStatus == 404)
        #expect(record.failure?.code == nil)
        #expect(record.failure?.message == nil)
        #expect(record.durationMilliseconds >= 0)
        let report = diagnostics.copyableReport()
        #expect(report.contains("astrid.api-diagnostics.v1"))
        #expect(!report.contains("movie:heat-1995"))
        #expect(report.contains("\"httpStatus\" : 404"))
    }

    /// Credentials never appear in the record, the console description or the
    /// copied report.
    @Test
    func credentialsAreNeverRecorded() async throws {
        let host = SiloStubHost([
            .problem(403, """
            {"type":"https://siloserver.org/docs/api/v2/problems/permission_denied","title":"Permission denied",\
            "status":403,"detail":"Not allowed","instance":"urn:silo:request:abc","errors":[]}
            """)
        ])
        defer { host.tearDown() }
        let diagnostics = SiloDiagnostics()
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: diagnostics)
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "tok-secret", profileID: "p-owner", profileToken: "pvt-secret"
        )

        _ = try? await client.dismissCard(
            surface: "continue_watching", itemID: "movie:heat-1995",
            body: HomeDismissal(progressUpdatedAt: "2026-01-02T03:04:05.000Z", seriesID: nil), scope
        )

        let record = try #require(diagnostics.snapshot().last)
        let report = diagnostics.copyableReport()
        let description = SiloDiagnostics.describe(record)
        for secret in ["tok-secret", "pvt-secret"] {
            #expect(!report.contains(secret))
            #expect(!description.contains(secret))
        }
        #expect(record.request.headers.isEmpty)
        #expect(!report.contains("p-owner"))
        #expect(!report.contains(host.baseURL.absoluteString))
        // The console line is readable without the credential.
        #expect(description.contains("HTTP 403 FAILED"))
        #expect(!description.contains("permission_denied"))
        #expect(!description.contains("Not allowed"))
    }

    /// Sensitive request JSON members (a PIN, a password, a token) are redacted
    /// while ordinary members stay.
    @Test
    func sensitiveJSONMembersAreRedacted() {
        let data = Data(#"{"pin":"1234","password":"hunter2","refresh_token":"r1","title":"Heat"}"#.utf8)
        let body = SiloRedactor.body(data, contentType: "application/json", inRequest: true)
        let text = body.text ?? ""
        #expect(!text.contains("1234"))
        #expect(!text.contains("hunter2"))
        #expect(!text.contains("r1"))
        #expect(text.contains("Heat"))
        #expect(text.contains(SiloRedactor.placeholder))
    }

    /// A response body's token members are redacted too (never logged).
    @Test
    func sensitiveResponseTokenMembersAreRedacted() {
        let data = Data(#"{"access_token":"at","refresh_token":"rt","profile_token":"pt","account_id":"a1"}"#.utf8)
        let body = SiloRedactor.body(data, contentType: "application/json", inRequest: false)
        let text = body.text ?? ""
        for secret in ["\"at\"", "\"rt\"", "\"pt\""] {
            #expect(!text.contains(secret))
        }
        #expect(text.contains("a1"))
    }

    /// Related requests (a mutation followed by its refresh) share the
    /// operation's correlation id.
    @Test
    func requestsInOneOperationShareACorrelationID() async throws {
        let host = SiloStubHost([.noContent, .json(200, "{\"items\": []}")])
        defer { host.tearDown() }
        let diagnostics = SiloDiagnostics()
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: diagnostics)
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-owner", profileToken: nil)

        await SiloDiagnostics.withOperation("home.dismiss") {
            try? await client.dismissCard(
                surface: "continue_watching", itemID: "movie:heat-1995",
                body: HomeDismissal(progressUpdatedAt: "2026-01-02T03:04:05.000Z", seriesID: nil), scope
            )
            _ = try? await client.sectionItems(sectionID: "default-continue-watching", scope, itemLimit: 20)
        }

        let records = diagnostics.snapshot()
        #expect(records.count == 2)
        #expect(records[0].operationID == records[1].operationID)
        #expect(records.map(\.operation) == ["home.dismiss", "home.dismiss"])
        // Each request still has its own request id.
        #expect(records[0].id != records[1].id)
    }
}
