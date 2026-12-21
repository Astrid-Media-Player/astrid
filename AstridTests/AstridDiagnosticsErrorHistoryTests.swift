//
//  AstridDiagnosticsErrorHistoryTests.swift
//  AstridTests
//
//  Error deduplication, aggregation, caps and graceful handling of malformed
//  or missing diagnostic history.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Astrid diagnostics error history")
struct AstridDiagnosticsErrorHistoryTests {
    @Test
    func repeatedErrorsAreDeduplicatedAndCounted() {
        let now = Date()
        let log = AstridDiagnosticIssueLog()
        for _ in 0..<3 {
            log.record(.networkTimeout, operation: "getHomeLayout", urlErrorCode: -1001, at: now)
        }
        for _ in 0..<2 {
            log.record(.playbackLoadFailure, at: now)
        }
        log.record(.httpFailure, operation: "home.dismiss", status: 404, at: now)
        // A second source with the same key must merge rather than duplicate.
        log.record(.networkTimeout, operation: "getHomeLayout", urlErrorCode: -1001, at: now)
        let issues = log.snapshot(since: now.addingTimeInterval(-60))
        let report = AstridDiagnosticReport.format(AstridDiagnosticSnapshot(issues: issues))

        #expect(report.contains("Networking: Request timeout (URLError -1001) [getHomeLayout] (x4)"))
        #expect(report.contains("Networking: HTTP 404 [home.dismiss] (x1)"))
        #expect(report.contains("Playback: Playback load failed (x2)"))
        #expect(report.components(separatedBy: "Request timeout").count - 1 == 1)
        #expect(report.components(separatedBy: "Playback load failed").count - 1 == 1)
    }

    @Test
    func duplicateSummariesAndCountsAreMergedAndSaturated() {
        let duplicate = AstridDiagnosticIssueSummary(
            code: .httpFailure, operation: "home.dismiss", status: 404, count: 5000)
        let report = AstridDiagnosticReport.format(AstridDiagnosticSnapshot(issues: [
            duplicate,
            AstridDiagnosticIssueSummary(
                code: .httpFailure, operation: "home.dismiss", status: 404, count: 5000)
        ]))
        #expect(report.contains("Networking: HTTP 404 [home.dismiss] (x999)"))
        #expect(report.components(separatedBy: "HTTP 404").count - 1 == 1)
    }

    @Test
    func errorHistoryCapsStoredEntriesAndDisplayedEntries() {
        let now = Date()
        let log = AstridDiagnosticIssueLog(maximumStoredEntries: 3)
        log.record(.networkTimeout, operation: "getHomeLayout", urlErrorCode: -1001, at: now)
        log.record(.networkConnection, operation: "getHomeLayout", urlErrorCode: -1004, at: now)
        log.record(.networkTLS, operation: "getHomeLayout", urlErrorCode: -1202, at: now)
        log.record(.networkOther, operation: "getHomeLayout", urlErrorCode: -1, at: now)
        #expect(log.snapshot().count == 3)
        #expect(!log.snapshot().contains { $0.code == .networkTimeout })

        let many = (400...415).map { status in
            AstridDiagnosticIssueSummary(
                code: .httpFailure, operation: "home.dismiss", status: status, count: 1)
        }
        let report = AstridDiagnosticReport.format(AstridDiagnosticSnapshot(issues: many))
        let recentSection = report.components(separatedBy: "[Recent Errors]").last ?? ""
        let errorLines = recentSection.split(separator: "\n").filter { !$0.isEmpty }
        #expect(errorLines.count == AstridDiagnosticsLimits.maximumErrorEntries)
    }

    @Test
    func malformedTimestampsOldRecordsAndMissingFailureDetailsAreHandled() {
        let now = Date()
        let malformed = AstridDiagnosticsTestSupport.record(
            operation: "getHomeLayout",
            timestamp: "not-a-timestamp",
            failure: nil)
        let old = AstridDiagnosticsTestSupport.record(
            operation: "getHomeLayout",
            kind: .transportFailure,
            status: nil,
            timestamp: SiloDiagnostics.timestamp(now.addingTimeInterval(-3600)),
            failure: SiloDiagnosticFailure(
                kind: .transportFailure, httpStatus: nil, code: nil, problemType: nil,
                title: nil, detail: nil, message: nil, fieldErrors: [], transport: nil,
                underlyingDomain: nil, underlyingCode: nil))
        let missingStatus = AstridDiagnosticsTestSupport.record(
            operation: "home.dismiss",
            kind: .httpFailure,
            status: nil,
            timestamp: SiloDiagnostics.timestamp(now),
            failure: nil)
        let issues = AstridDiagnosticIssueMapper.issues(from: [malformed, old, missingStatus], now: now)
        #expect(issues.count == 1)
        let report = AstridDiagnosticReport.format(AstridDiagnosticSnapshot(issues: issues))
        #expect(report.contains("Networking: HTTP failure [home.dismiss] (x1)"))
        #expect(!report.contains("not-a-timestamp"))
        #expect(report.contains("[Recent Errors]"))

        let unavailable = AstridDiagnosticReport.format(AstridDiagnosticSnapshot(
            client: AstridDiagnosticsClientState(
                nativeBridge: nil, webView: nil, persistence: .unavailable, frontend: nil)))
        #expect(unavailable.contains("Persistence: Unavailable"))
        #expect(!unavailable.contains("Native bridge"))
        #expect(!unavailable.contains("WebView"))
    }
}
