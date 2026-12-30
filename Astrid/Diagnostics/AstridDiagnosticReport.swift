//
//  AstridDiagnosticReport.swift
//  Astrid
//
//  Formats a validated snapshot into a compact, public-issue-safe report.
//  Every dynamic value is sanitised again here, and the final line, byte and
//  field limits are enforced in one place.
//

import Foundation

nonisolated enum AstridDiagnosticReport {
    static func format(_ snapshot: AstridDiagnosticSnapshot) -> String {
        var lines: [String] = [
            "Astrid Diagnostics",
            "Schema: \(AstridDiagnosticsLimits.schemaVersion)"
        ]
        lines.append(contentsOf: sections(snapshot))
        return bounded(lines)
    }

    // MARK: - Sections

    private static func sections(_ snapshot: AstridDiagnosticSnapshot) -> [String] {
        var result: [String] = []
        appendEnvironment(snapshot.environment, to: &result)
        appendServer(snapshot.server, to: &result)
        if let playback = snapshot.playback {
            appendPlayback(playback, to: &result)
        }
        appendClient(snapshot.client, to: &result)
        appendIssues(snapshot.issues, to: &result)
        return result
    }

    private static func appendEnvironment(
        _ environment: AstridDiagnosticsEnvironment,
        to lines: inout [String]
    ) {
        var rows: [String] = []
        let version = AstridDiagnosticsSanitizer.safeVersion(environment.appVersion)
        let build = AstridDiagnosticsSanitizer.safeBuild(environment.appBuild)
        if let version, let build {
            rows.append(row("Astrid", "\(version) (\(build))"))
        } else if let version {
            rows.append(row("Astrid", version))
        } else if let build {
            rows.append(row("Astrid build", build))
        }
        if let macOSVersion = AstridDiagnosticsSanitizer.safeOSVersion(environment.osVersion) {
            rows.append(row("macOS", macOSVersion))
        }
        if let architecture = environment.architecture {
            rows.append(row("Architecture", architecture.label))
        }
        appendSection("Environment", rows: rows, to: &lines)
    }

    private static func appendServer(_ server: AstridDiagnosticsServerState, to lines: inout [String]) {
        var rows: [String] = []
        if let connection = server.connection {
            rows.append(row("Connection", connection.label))
        }
        if let authentication = server.authentication {
            rows.append(row("Authentication", authentication.label))
        }
        if let compatibility = server.apiCompatibility {
            rows.append(row("API compatibility", compatibility.label))
        }
        if let version = AstridDiagnosticsSanitizer.safeServerVersion(server.serverVersion) {
            rows.append(row("Server version", version))
        }
        appendSection("Server", rows: rows, to: &lines)
    }

    private static func appendPlayback(
        _ playback: AstridDiagnosticsPlaybackState,
        to lines: inout [String]
    ) {
        var rows: [String] = []
        if let engine = playback.engine {
            rows.append(row("Engine", engine.label))
        }
        if let state = playback.state {
            rows.append(row("State", state.label))
        }
        if let method = playback.method {
            rows.append(row("Method", method.label))
        }
        if let container = AstridDiagnosticsSanitizer.safeContainer(playback.container) {
            rows.append(row("Container", container))
        }
        if let video = AstridDiagnosticsSanitizer.safeVideoCodec(playback.videoCodec) {
            rows.append(row("Video", video))
        }
        if let audio = AstridDiagnosticsSanitizer.safeAudioCodec(playback.audioCodec) {
            rows.append(row("Audio", audio))
        }
        if let hardware = playback.hardwareDecoding {
            rows.append(row("Hardware decoding", hardware.label))
        }
        appendSection("Playback", rows: rows, to: &lines)
    }

    private static func appendClient(_ client: AstridDiagnosticsClientState, to lines: inout [String]) {
        var rows: [String] = []
        if let bridge = client.nativeBridge {
            rows.append(row("Native bridge", bridge.label))
        }
        if let webView = client.webView {
            rows.append(row("WebView", webView.label))
        }
        if let persistence = client.persistence {
            rows.append(row("Persistence", persistence.label))
        }
        if let frontend = client.frontend {
            rows.append(row("Interface", frontend.label))
        }
        appendSection("Client", rows: rows, to: &lines)
    }

    private static func appendIssues(
        _ rawIssues: [AstridDiagnosticIssueSummary],
        to lines: inout [String]
    ) {
        let merged = AstridDiagnosticIssueSummary.merged(rawIssues)
            .prefix(AstridDiagnosticsLimits.maximumErrorEntries)
        guard !merged.isEmpty else { return }
        var rows: [String] = []
        for issue in merged {
            rows.append(row(issue.category.title, issueText(issue)))
        }
        if !lines.isEmpty, lines.last?.isEmpty == false {
            lines.append("")
        }
        lines.append("[Recent Errors]")
        lines.append(contentsOf: rows)
    }

    private static func issueText(_ issue: AstridDiagnosticIssueSummary) -> String {
        var text = issue.code.label
        if issue.code == .httpFailure, let status = issue.status {
            text = "HTTP \(status)"
        }
        var details: [String] = []
        if let code = issue.urlErrorCode {
            details.append("URLError \(code)")
        }
        if let item = details.first {
            text += " (\(item))"
        }
        if let operation = issue.operation {
            text += " [\(operation)]"
        }
        text += " (x\(issue.count))"
        return text
    }

    // MARK: - Lines and limits

    private static func appendSection(_ title: String, rows: [String], to lines: inout [String]) {
        guard !rows.isEmpty else { return }
        if !lines.isEmpty, lines.last?.isEmpty == false {
            lines.append("")
        }
        lines.append("[\(title)]")
        lines.append(contentsOf: rows)
    }

    private static func row(_ label: String, _ value: String) -> String {
        "\(label): \(AstridDiagnosticsSanitizer.boundedField(value))"
    }

    private static func bounded(_ rawLines: [String]) -> String {
        var result: [String] = []
        var byteCount = 0
        for rawLine in rawLines {
            guard result.count < AstridDiagnosticsLimits.maximumReportLines else { break }
            let line = String(rawLine.prefix(AstridDiagnosticsLimits.maximumLineLength))
            let addition = line.utf8.count + (result.isEmpty ? 0 : 1)
            guard byteCount + addition <= AstridDiagnosticsLimits.maximumReportBytes else { break }
            result.append(line)
            byteCount += addition
        }
        return result.joined(separator: "\n")
    }
}
