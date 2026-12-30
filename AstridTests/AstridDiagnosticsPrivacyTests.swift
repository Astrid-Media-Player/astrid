//
//  AstridDiagnosticsPrivacyTests.swift
//  AstridTests
//
//  Synthetic sensitive values across every diagnostic source must never reach
//  the formatted report, including encoded values, URLs, raw errors and
//  nested exceptions.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Astrid diagnostics privacy")
struct AstridDiagnosticsPrivacyTests {
    @Test
    func sensitiveValuesInEverySnapshotFieldAreOmitted() {
        var snapshot = AstridDiagnosticsTestSupport.normalSnapshot()
        snapshot.environment.appVersion = "0.3.2?token=secret-app"
        snapshot.environment.appBuild = "5-secret-build"
        snapshot.environment.osVersion = "26.2 secret-os"
        snapshot.server.serverVersion = "1.0.0 user:password@example.test/secret-server"
        snapshot.playback?.container = "mkv?token=secret-container"
        snapshot.playback?.videoCodec = "hevc secret-video"
        snapshot.playback?.audioCodec = "aac\nAuthorization: Bearer secret-audio"
        snapshot.issues = [
            AstridDiagnosticIssueSummary(
                code: .networkTimeout,
                operation: "https://alice:password@example.test/secret-operation?token=secret",
                urlErrorCode: -1001),
            AstridDiagnosticIssueSummary(
                code: .httpFailure,
                operation: "home.dismiss%3Ftoken%3Dsecret-operation",
                status: 404)
        ]
        let report = AstridDiagnosticReport.format(snapshot)
        let secrets = [
            "secret", "alice", "password", "token", "https://", "example.test",
            "/Users", "Authorization", "Bearer", "c2VjcmV0", "home.dismiss%3F"
        ]
        for secret in secrets {
            #expect(!report.contains(secret), "leaked: \(secret)")
        }
        #expect(report.contains("Architecture: arm64"))
        #expect(report.contains("Engine: AetherEngine"))
        #expect(report.contains("State: Playing"))
        #expect(report.contains("Hardware decoding: Active"))
        #expect(report.contains("Native bridge: Operational"))
        AstridDiagnosticsTestSupport.assertReportLimits(report)
    }

    @Test
    func sensitiveSiloRecordFieldsAndEncodedValuesNeverReachTheReport() {
        let sensitive = AstridDiagnosticsTestSupport.sensitiveRecord()
        let failure = sensitive.failure
        let old = AstridDiagnosticsTestSupport.record(
            operation: "getHomeLayout",
            timestamp: SiloDiagnostics.timestamp(Date().addingTimeInterval(-1)),
            failure: failure)
        let issues = AstridDiagnosticIssueMapper.issues(from: [sensitive, old])
        let report = AstridDiagnosticReport.format(AstridDiagnosticSnapshot(issues: issues))
        let secrets = [
            "secret", "alice", "password", "token", "example.test", "/Users",
            "Authorization", "Bearer", "Cookie", "session", "profile-secret-id",
            "Secret Movie Title", "movie:secret-title", "secret-response",
            "secret-password", "secret-cookie", "secret-title.mkv", "req-secret-id",
            "op-secret-id", "secret query", "image/webp", "secret-error"
        ]
        for secret in secrets {
            #expect(!report.contains(secret), "leaked: \(secret)")
        }
        #expect(report.contains("Networking: HTTP 404 [getHomeLayout] (x1)"))
        #expect(report.contains("Networking: HTTP 404 (x1)"))
        AstridDiagnosticsTestSupport.assertReportLimits(report)
    }

    @Test
    func encodedAndUnexpectedValuesAreRejectedByAllowlists() {
        let encoded = [
            "aGVsbG8%3D", "c2VjcmV0", "aGVsbG8gd29ybGQ=", "alice%40example.com",
            "https%3A%2F%2Fexample.test", "secret\u{200B}", "secret\r\nInjected",
            "mkv\nHidden: secret", "0x736563726574", "se\\u0063ret"
        ]
        var snapshot = AstridDiagnosticSnapshot()
        snapshot.environment.appVersion = encoded[0]
        snapshot.environment.appBuild = encoded[1]
        snapshot.environment.osVersion = encoded[2]
        snapshot.server.serverVersion = encoded[3]
        snapshot.playback = AstridDiagnosticsPlaybackState(
            container: encoded[4], videoCodec: encoded[5], audioCodec: encoded[6])
        snapshot.issues = encoded.map { value in
            AstridDiagnosticIssueSummary(
                code: .networkTimeout, operation: value, urlErrorCode: -1001, count: 1)
        }
        let report = AstridDiagnosticReport.format(snapshot)
        for value in encoded {
            #expect(!report.contains(value))
            #expect(!report.contains(value.replacingOccurrences(of: "\n", with: "")))
        }
        #expect(!report.contains("Hidden"))
        #expect(!report.contains("Injected"))
        #expect(report.contains("Networking: Request timeout (URLError -1001) (x10)"))
        AstridDiagnosticsTestSupport.assertReportLimits(report)
    }

    @Test
    func nestedExceptionDetailsAndCredentialsNeverEnterDiagnostics() {
        let log = AstridDiagnosticIssueLog.shared
        log.clear()
        defer { log.clear() }
        let nested = NSError(
            domain: "SecretDomain",
            code: 42,
            userInfo: [
                NSLocalizedDescriptionKey: "https://alice:password@example.test/path?token=secret-token",
                NSUnderlyingErrorKey: NSError(
                    domain: NSPOSIXErrorDomain, code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Deep nested secret-password"]) as Error
            ]
        )
        PlaybackLog.engineLoadFailed(nested)
        let report = AstridDiagnosticReport.format(AstridDiagnosticSnapshot(issues: log.snapshot()))
        for secret in ["secret", "alice", "password", "token", "example.test", "Deep nested", "SecretDomain"] {
            #expect(!report.contains(secret), "leaked: \(secret)")
        }
        #expect(report.contains("Playback: Playback load failed (x1)"))
        AstridDiagnosticsTestSupport.assertReportLimits(report)
    }

    @Test(arguments: [
        "ce6a0f53+secret", "ce6a0f53+dirty\ntoken", "unavailable+dirty", "1.0.0+dirty+dirty",
        "962f0f1ba3db1026dc4c98e097dcc87d2d8bf74b"
    ])
    func unknownBuildDetailsStayOutOfDiagnostics(version: String) {
        let store = ServerDiagnosticStore()
        store.record(serverVersion: version)
        #expect(store.current().serverVersion == nil)

        var snapshot = AstridDiagnosticsTestSupport.normalSnapshot()
        snapshot.server.serverVersion = version
        #expect(!AstridDiagnosticReport.format(snapshot).contains("Server version:"))
    }

    @Test
    func serverDiagnosticStoreSanitisesAndResets() {
        let store = ServerDiagnosticStore()
        store.record(apiMajor: 2, serverVersion: "1.2.3")
        #expect(store.current() == AstridServerDiagnosticInfo(apiMajor: 2, serverVersion: "1.2.3"))
        #expect(store.current().apiCompatibility == .compatible(major: 2))

        store.record(serverVersion: "1.2.3 user:password@example.test?token=secret")
        #expect(store.current().serverVersion == nil)
        store.record(serverVersion: "1.2.3-secret")
        #expect(store.current().serverVersion == nil)
        #expect(store.current().apiCompatibility == .compatible(major: 2))

        store.record(apiMajor: 1)
        #expect(store.current().apiCompatibility == .unsupported(major: 1))
        store.reset()
        #expect(store.current() == AstridServerDiagnosticInfo(apiMajor: nil, serverVersion: nil))
        #expect(store.current().apiCompatibility == .unknown)
    }
}
