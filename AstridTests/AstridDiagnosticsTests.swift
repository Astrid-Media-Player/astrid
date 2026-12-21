//
//  AstridDiagnosticsTests.swift
//  AstridTests
//
//  Normal, disconnected, unauthenticated and partially initialised snapshot
//  generation, report limits and clipboard output for Astrid Diagnostics.
//

import AppKit
import Foundation
import SwiftData
import Testing

@testable import Astrid

@Suite("Astrid diagnostics")
struct AstridDiagnosticsTests {
    @Test
    func normalSnapshotProducesCompactLabelledReport() {
        let report = AstridDiagnosticReport.format(AstridDiagnosticsTestSupport.normalSnapshot())
        let lines = report.split(separator: "\n", omittingEmptySubsequences: false)

        #expect(lines.first == "Astrid Diagnostics")
        #expect(report.contains("Schema: 1"))
        #expect(report.contains("[Environment]"))
        #expect(report.contains("Astrid: 0.3.2 (5)"))
        #expect(report.contains("macOS: 26.2"))
        #expect(report.contains("Architecture: arm64"))
        #expect(report.contains("[Server]"))
        #expect(report.contains("Connection: Connected"))
        #expect(report.contains("Authentication: Valid"))
        #expect(report.contains("API compatibility: Compatible (API v2)"))
        #expect(report.contains("Server version: 0.9.0"))
        #expect(report.contains("[Playback]"))
        #expect(report.contains("Engine: AetherEngine"))
        #expect(report.contains("State: Playing"))
        #expect(report.contains("Method: Direct Play"))
        #expect(report.contains("Container: MKV"))
        #expect(report.contains("Video: HEVC"))
        #expect(report.contains("Audio: AAC"))
        #expect(report.contains("Hardware decoding: Active"))
        #expect(report.contains("[Client]"))
        #expect(report.contains("Native bridge: Operational"))
        #expect(report.contains("WebView: Operational"))
        #expect(report.contains("Persistence: Operational"))
        #expect(report.contains("Interface: Bundled"))
        #expect(!report.contains("[Recent Errors]"))
        #expect((20...50).contains(lines.count))
        AstridDiagnosticsTestSupport.assertReportLimits(report)
    }

    @Test
    @MainActor
    func runtimeCollectionReadsControllerStateWithoutNetworkOrPlaybackChanges() throws {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        defer { controller.stop() }
        let profile = AccountProfile(
            id: "p1", name: "Alice", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
        )
        controller.profileModel = ProfilePickerModel(
            client: EmptyProfileListing(),
            baseURL: URL(string: "https://example.test")!,
            accountName: "alice",
            accessToken: { nil },
            endSession: { _ in }
        )
        controller.profileModel?.stage = .selected(profile)
        controller.webRuntimeStatus = WebRuntimeDiagnosticStatus(
            nativeBridge: .operational, webView: .operational, frontend: .bundled)

        let network = SiloDiagnostics()
        let failure = SiloDiagnosticFailure(
            kind: .transportFailure, httpStatus: nil, code: "URLError -1001", problemType: nil,
            title: nil, detail: "timed out for https://alice:secret@example.test", message: nil,
            fieldErrors: [], transport: .timeout, underlyingDomain: NSURLErrorDomain, underlyingCode: -1001)
        network.record(AstridDiagnosticsTestSupport.record(
            operation: "getHomeLayout", kind: .transportFailure, status: nil, failure: failure))
        let snapshot = AstridDiagnosticsRuntime.makeSnapshot(
            controller: controller,
            environment: AstridDiagnosticsEnvironment(
                appVersion: "0.3.2", appBuild: "5", osVersion: "26.2", architecture: .arm64),
            serverInfo: AstridServerDiagnosticInfo(apiMajor: 2, serverVersion: "0.9.0"),
            networkDiagnostics: network,
            issueLog: AstridDiagnosticIssueLog(),
            now: Date()
        )
        let report = AstridDiagnosticReport.format(snapshot)

        #expect(report.contains("Connection: Connected"))
        #expect(report.contains("API compatibility: Compatible (API v2)"))
        #expect(report.contains("Server version: 0.9.0"))
        #expect(report.contains("Native bridge: Operational"))
        #expect(report.contains("WebView: Operational"))
        #expect(report.contains("Persistence: Operational"))
        #expect(report.contains("Networking: Request timeout (URLError -1001) [getHomeLayout] (x1)"))
        #expect(!report.contains("alice"))
        #expect(!report.contains("secret"))
        #expect(!report.contains("example.test"))
    }

    @Test
    func disconnectedAndUnauthenticatedSnapshotStillReportsUsefulDiagnostics() {
        let snapshot = AstridDiagnosticSnapshot(
            environment: AstridDiagnosticsEnvironment(
                appVersion: "0.3.2", appBuild: "5", osVersion: "26.2", architecture: .arm64),
            server: AstridDiagnosticsServerState(
                connection: .disconnected,
                authentication: .unauthenticated,
                apiCompatibility: .unknown,
                serverVersion: nil),
            playback: nil,
            client: AstridDiagnosticsClientState(
                nativeBridge: .unavailable, webView: .failed, persistence: .operational, frontend: .bundled),
            issues: [
                AstridDiagnosticIssueSummary(
                    code: .networkTimeout, operation: "getHomeLayout", urlErrorCode: -1001, count: 3)
            ]
        )
        let report = AstridDiagnosticReport.format(snapshot)
        #expect(report.contains("Connection: Disconnected"))
        #expect(report.contains("Authentication: Unauthenticated"))
        #expect(report.contains("API compatibility: Unknown"))
        #expect(!report.contains("[Playback]"))
        #expect(report.contains("WebView: Failed"))
        #expect(report.contains("Networking: Request timeout (URLError -1001) [getHomeLayout] (x3)"))
        AstridDiagnosticsTestSupport.assertReportLimits(report)
    }

    @Test
    @MainActor
    func freshControllerWithNoServerOrPlaybackGeneratesReportGracefully() throws {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        defer { controller.stop() }
        let snapshot = AstridDiagnosticsRuntime.makeSnapshot(
            controller: controller,
            environment: AstridDiagnosticsEnvironment(
                appVersion: "0.3.2", appBuild: "5", osVersion: "26.2", architecture: .arm64),
            serverInfo: AstridServerDiagnosticInfo(apiMajor: nil, serverVersion: nil),
            networkDiagnostics: SiloDiagnostics(),
            issueLog: AstridDiagnosticIssueLog(),
            now: Date()
        )
        let report = AstridDiagnosticReport.format(snapshot)
        #expect(report.contains("Connection: Not configured"))
        #expect(report.contains("Authentication: Unauthenticated"))
        #expect(report.contains("API compatibility: Unknown"))
        #expect(report.contains("Persistence: Operational"))
        #expect(!report.contains("[Playback]"))
        #expect(!report.contains("[Recent Errors]"))
    }

    @Test
    @MainActor
    func runtimePlaybackSnapshotReportsSafePlanFactsOnly() throws {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        defer { controller.stop() }
        let watch = try WatchState(data: Data("{}".utf8))
        let model = controller.playback.prepare(watch: watch, itemID: "secret-item-id")
        model.update(plan: AstridDiagnosticsTestSupport.playbackPlan())
        let snapshot = AstridDiagnosticsRuntime.makeSnapshot(
            controller: controller,
            environment: AstridDiagnosticsEnvironment(
                appVersion: "0.3.2", appBuild: "5", osVersion: "26.2", architecture: .arm64),
            serverInfo: AstridServerDiagnosticInfo(apiMajor: 2, serverVersion: "0.9.0"),
            networkDiagnostics: SiloDiagnostics(),
            issueLog: AstridDiagnosticIssueLog(),
            now: Date()
        )
        let report = AstridDiagnosticReport.format(snapshot)
        #expect(report.contains("[Playback]"))
        #expect(report.contains("State: Connecting"))
        #expect(report.contains("Method: Direct Play"))
        #expect(report.contains("Container: MP4"))
        #expect(report.contains("Video: H264"))
        #expect(report.contains("Audio: AAC"))
        for secret in ["secret", "alice", "password", "example.test", "plan-secret", "session-secret"] {
            #expect(!report.contains(secret), "leaked: \(secret)")
        }
    }

    @Test
    func completelyUnavailableSnapshotStillReturnsValidHeader() {
        let report = AstridDiagnosticReport.format(AstridDiagnosticSnapshot())
        #expect(report == "Astrid Diagnostics\nSchema: 1")
        #expect(!report.contains("nil"))
        #expect(!report.contains("Optional"))
        #expect(!report.contains("[]"))
    }

    @Test
    func fieldLengthsAndTotalReportSizeAreStrictlyBounded() {
        #expect(
            AstridDiagnosticsSanitizer.boundedField(String(repeating: "x", count: 5000)).count
                == AstridDiagnosticsLimits.maximumFieldLength)
        #expect(AstridDiagnosticsSanitizer.safeVersion("1." + String(repeating: "a", count: 5000)) == nil)
        #expect(AstridDiagnosticsSanitizer.safeOperation(String(repeating: "a", count: 5000)) == nil)
        #expect(AstridDiagnosticsSanitizer.safeContainer(String(repeating: "m", count: 5000)) == nil)

        var snapshot = AstridDiagnosticSnapshot()
        snapshot.environment.appVersion = "1." + String(repeating: "1", count: 5000)
        snapshot.environment.appBuild = String(repeating: "5", count: 5000)
        snapshot.environment.osVersion = "26." + String(repeating: "2", count: 5000)
        snapshot.environment.architecture = .arm64
        snapshot.server.connection = .connected
        snapshot.server.authentication = .valid
        snapshot.server.apiCompatibility = .compatible(major: 2)
        snapshot.server.serverVersion = "1." + String(repeating: "2", count: 5000)
        snapshot.playback = AstridDiagnosticsPlaybackState(
            engine: .aetherEngine, state: .playing, method: .directPlay,
            container: String(repeating: "m", count: 5000),
            videoCodec: String(repeating: "v", count: 5000),
            audioCodec: String(repeating: "a", count: 5000),
            hardwareDecoding: .software)
        snapshot.client = AstridDiagnosticsClientState(
            nativeBridge: .operational, webView: .loading, persistence: .unavailable)
        var issues: [AstridDiagnosticIssueSummary] = (100...599).map { status in
            AstridDiagnosticIssueSummary(
                code: .httpFailure, operation: "home.dismiss", status: status, count: 1000)
        }
        issues.append(AstridDiagnosticIssueSummary(
            code: .networkOther,
            operation: String(repeating: "s", count: 5000),
            urlErrorCode: -1001,
            count: 1000))
        snapshot.issues = issues

        let report = AstridDiagnosticReport.format(snapshot)
        AstridDiagnosticsTestSupport.assertReportLimits(report)
        #expect(!report.contains(String(repeating: "m", count: 100)))
        #expect(!report.contains(String(repeating: "s", count: 100)))
    }

    @Test
    @MainActor
    func clipboardCopyMatchesFreshReportOutput() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("AstridDiagnosticsTests.\(UUID().uuidString)"))
        defer { pasteboard.clearContents() }
        pasteboard.clearContents()
        pasteboard.setString("old contents", forType: .string)

        let first = AstridDiagnosticsTestSupport.normalSnapshot()
        #expect(AstridDiagnosticsClipboard.copy(snapshot: first, to: pasteboard))
        #expect(pasteboard.string(forType: .string) == AstridDiagnosticReport.format(first))
        #expect(pasteboard.string(forType: .string) != "old contents")

        var second = first
        second.server.connection = .disconnected
        second.server.serverVersion = "1.0.0"
        #expect(AstridDiagnosticsClipboard.copy(snapshot: second, to: pasteboard))
        let copied = pasteboard.string(forType: .string)
        #expect(copied == AstridDiagnosticReport.format(second))
        #expect(copied?.contains("Connection: Disconnected") == true)
        #expect(copied?.contains("Server version: 1.0.0") == true)
    }
}
