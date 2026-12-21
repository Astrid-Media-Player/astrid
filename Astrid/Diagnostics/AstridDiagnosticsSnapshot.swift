//
//  AstridDiagnosticsSnapshot.swift
//  Astrid
//
//  The strictly typed, allowlisted shape of a diagnostics snapshot. Every
//  field here is either a fixed enum, a bounded validated value supplied by a
//  native provider, or omitted. Raw errors, URLs, identifiers and messages
//  have no field to travel in.
//

import Foundation

nonisolated struct AstridDiagnosticSnapshot: Equatable, Sendable {
    var environment = AstridDiagnosticsEnvironment()
    var server = AstridDiagnosticsServerState()
    var playback: AstridDiagnosticsPlaybackState?
    var client = AstridDiagnosticsClientState()
    var issues: [AstridDiagnosticIssueSummary] = []
}

nonisolated struct AstridDiagnosticsEnvironment: Equatable, Sendable {
    var appVersion: String?
    var appBuild: String?
    var osVersion: String?
    var architecture: AstridDiagnosticsArchitecture?
}

nonisolated struct AstridDiagnosticsServerState: Equatable, Sendable {
    var connection: AstridDiagnosticsConnection?
    var authentication: AstridDiagnosticsAuthentication?
    var apiCompatibility: AstridDiagnosticsAPICompatibility?
    var serverVersion: String?
}

nonisolated struct AstridDiagnosticsPlaybackState: Equatable, Sendable {
    var engine: AstridDiagnosticsPlaybackEngine?
    var state: AstridDiagnosticsPlaybackStateKind?
    var method: AstridDiagnosticsPlaybackMethod?
    var container: String?
    var videoCodec: String?
    var audioCodec: String?
    var hardwareDecoding: AstridDiagnosticsHardwareDecoding?
}

nonisolated struct AstridDiagnosticsClientState: Equatable, Sendable {
    var nativeBridge: AstridDiagnosticsBridgeState?
    var webView: AstridDiagnosticsWebViewState?
    var persistence: AstridDiagnosticsPersistenceState?
    var frontend: AstridDiagnosticsFrontend?
}

nonisolated enum AstridDiagnosticsArchitecture: String, Equatable, Sendable {
    case arm64
    case x86

    var label: String {
        switch self {
        case .arm64: "arm64"
        case .x86: "x86_64"
        }
    }
}

nonisolated enum AstridDiagnosticsFrontend: String, Equatable, Sendable {
    case bundled
    case developmentServer

    var label: String {
        switch self {
        case .bundled: "Bundled"
        case .developmentServer: "Development server"
        }
    }
}

nonisolated enum AstridDiagnosticsConnection: String, Equatable, Sendable {
    case connected
    case disconnected
    case connecting
    case notConfigured

    var label: String {
        switch self {
        case .connected: "Connected"
        case .disconnected: "Disconnected"
        case .connecting: "Connecting"
        case .notConfigured: "Not configured"
        }
    }
}

nonisolated enum AstridDiagnosticsAuthentication: String, Equatable, Sendable {
    case valid
    case unauthenticated
    case signingIn
    case expired

    var label: String {
        switch self {
        case .valid: "Valid"
        case .unauthenticated: "Unauthenticated"
        case .signingIn: "Signing in"
        case .expired: "Expired"
        }
    }
}

nonisolated enum AstridDiagnosticsAPICompatibility: Equatable, Sendable {
    case compatible(major: Int)
    case unsupported(major: Int)
    case unknown

    var label: String {
        switch self {
        case .compatible(let major): "Compatible (API v\(major))"
        case .unsupported(let major): "Unsupported (API \(major))"
        case .unknown: "Unknown"
        }
    }
}

nonisolated enum AstridDiagnosticsPlaybackEngine: String, Equatable, Sendable {
    case aetherEngine
    case avPlayer

    var label: String {
        switch self {
        case .aetherEngine: "AetherEngine"
        case .avPlayer: "AVPlayer"
        }
    }
}

nonisolated enum AstridDiagnosticsPlaybackStateKind: String, Equatable, Sendable {
    case connecting
    case preparing
    case buffering
    case ready
    case playing
    case paused
    case seeking
    case rebuffering
    case reconnecting
    case recovering
    case ended
    case failed

    var label: String {
        switch self {
        case .connecting: "Connecting"
        case .preparing: "Preparing"
        case .buffering: "Buffering"
        case .ready: "Ready"
        case .playing: "Playing"
        case .paused: "Paused"
        case .seeking: "Seeking"
        case .rebuffering: "Rebuffering"
        case .reconnecting: "Reconnecting"
        case .recovering: "Recovering"
        case .ended: "Ended"
        case .failed: "Failed"
        }
    }
}

nonisolated enum AstridDiagnosticsPlaybackMethod: String, Equatable, Sendable {
    case directPlay
    case remux
    case transcode
    case unknown

    var label: String {
        switch self {
        case .directPlay: "Direct Play"
        case .remux: "Remux"
        case .transcode: "Server transcode"
        case .unknown: "Unknown"
        }
    }
}

nonisolated enum AstridDiagnosticsHardwareDecoding: String, Equatable, Sendable {
    case active
    case software

    var label: String {
        switch self {
        case .active: "Active"
        case .software: "Software"
        }
    }
}

nonisolated enum AstridDiagnosticsBridgeState: String, Equatable, Sendable {
    case operational
    case installed
    case unavailable

    var label: String {
        switch self {
        case .operational: "Operational"
        case .installed: "Waiting for interface"
        case .unavailable: "Unavailable"
        }
    }
}

nonisolated enum AstridDiagnosticsWebViewState: String, Equatable, Sendable {
    case operational
    case loading
    case failed
    case unavailable

    var label: String {
        switch self {
        case .operational: "Operational"
        case .loading: "Loading"
        case .failed: "Failed"
        case .unavailable: "Unavailable"
        }
    }
}

nonisolated enum AstridDiagnosticsPersistenceState: String, Equatable, Sendable {
    case operational
    case unavailable

    var label: String {
        switch self {
        case .operational: "Operational"
        case .unavailable: "Unavailable"
        }
    }
}

nonisolated struct WebRuntimeDiagnosticStatus: Equatable, Sendable {
    var nativeBridge: AstridDiagnosticsBridgeState? = .unavailable
    var webView: AstridDiagnosticsWebViewState? = .unavailable
    var frontend: AstridDiagnosticsFrontend?
}

// MARK: - Issues

nonisolated enum AstridDiagnosticIssueCategory: String, Equatable, Sendable, CaseIterable {
    case networking
    case playback
    case artwork
    case persistence
    case authentication
    case client

    var title: String {
        switch self {
        case .networking: "Networking"
        case .playback: "Playback"
        case .artwork: "Artwork"
        case .persistence: "Persistence"
        case .authentication: "Authentication"
        case .client: "Client"
        }
    }

    var sortOrder: Int {
        Self.allCases.firstIndex(of: self) ?? 0
    }
}

nonisolated enum AstridDiagnosticIssueCode: String, Equatable, Sendable, CaseIterable {
    case httpFailure
    case networkTimeout
    case networkConnection
    case networkTLS
    case networkCancelled
    case networkOther
    case responseDecodeFailure
    case requestEncodingFailure
    case invalidURL
    case playbackLoadFailure
    case playbackStreamLost
    case playbackUnavailable
    case playbackReplanFailure
    case playbackSubtitleFailure
    case playbackProgressFailure
    case playbackPreparationFailure
    case playbackEngineUnavailable
    case persistenceUnavailable
    case persistenceSaveFailure
    case authenticationFailure
    case sessionExpired
    case credentialStorageFailure
    case webViewLoadFailure

    var category: AstridDiagnosticIssueCategory {
        switch self {
        case .httpFailure, .networkTimeout, .networkConnection, .networkTLS,
             .networkCancelled, .networkOther, .responseDecodeFailure, .requestEncodingFailure:
            .networking
        case .invalidURL:
            .artwork
        case .playbackLoadFailure, .playbackStreamLost, .playbackUnavailable, .playbackReplanFailure,
             .playbackSubtitleFailure, .playbackProgressFailure, .playbackPreparationFailure,
             .playbackEngineUnavailable:
            .playback
        case .persistenceUnavailable, .persistenceSaveFailure:
            .persistence
        case .authenticationFailure, .sessionExpired, .credentialStorageFailure:
            .authentication
        case .webViewLoadFailure:
            .client
        }
    }

    var label: String {
        switch self {
        case .httpFailure: "HTTP failure"
        case .networkTimeout: "Request timeout"
        case .networkConnection: "Connection failed"
        case .networkTLS: "TLS failure"
        case .networkCancelled: "Request cancelled"
        case .networkOther: "Network error"
        case .responseDecodeFailure: "Response decode failed"
        case .requestEncodingFailure: "Request encoding failed"
        case .invalidURL: "Invalid image URL"
        case .playbackLoadFailure: "Playback load failed"
        case .playbackStreamLost: "Stream lost"
        case .playbackUnavailable: "Playback unavailable"
        case .playbackReplanFailure: "Replan failed"
        case .playbackSubtitleFailure: "Subtitle failed"
        case .playbackProgressFailure: "Progress reporting failed"
        case .playbackPreparationFailure: "Preparation failed"
        case .playbackEngineUnavailable: "Playback engine unavailable"
        case .persistenceUnavailable: "Storage unavailable"
        case .persistenceSaveFailure: "Save failed"
        case .authenticationFailure: "Authentication failed"
        case .sessionExpired: "Session expired"
        case .credentialStorageFailure: "Credential storage failed"
        case .webViewLoadFailure: "Interface load failed"
        }
    }
}

nonisolated struct AstridDiagnosticIssueSummary: Hashable, Sendable {
    struct Key: Hashable, Sendable {
        let code: AstridDiagnosticIssueCode
        let operation: String?
        let status: Int?
        let urlErrorCode: Int?
    }

    let code: AstridDiagnosticIssueCode
    let operation: String?
    let status: Int?
    let urlErrorCode: Int?
    var count: Int

    var category: AstridDiagnosticIssueCategory { code.category }

    var key: Key {
        Key(code: code, operation: operation, status: status, urlErrorCode: urlErrorCode)
    }

    init(
        code: AstridDiagnosticIssueCode,
        operation: String? = nil,
        status: Int? = nil,
        urlErrorCode: Int? = nil,
        count: Int = 1
    ) {
        self.code = code
        self.operation = operation
        self.status = status
        self.urlErrorCode = urlErrorCode
        self.count = count
    }

    func normalized() -> Self {
        Self(
            code: code,
            operation: AstridDiagnosticsSanitizer.safeOperation(operation),
            status: AstridDiagnosticsSanitizer.safeStatus(status),
            urlErrorCode: AstridDiagnosticsSanitizer.safeURLErrorCode(urlErrorCode),
            count: min(max(count, 1), AstridDiagnosticsLimits.maximumDisplayedCount)
        )
    }

    /// Normalises, merges repeated keys and keeps a deterministic, bounded
    /// list. Counts saturate at the display limit.
    static func merged(_ issues: [AstridDiagnosticIssueSummary]) -> [AstridDiagnosticIssueSummary] {
        var order: [Key] = []
        var byKey: [Key: AstridDiagnosticIssueSummary] = [:]
        for raw in issues {
            let normalized = raw.normalized()
            let key = normalized.key
            if var existing = byKey[key] {
                existing.count = min(
                    AstridDiagnosticsLimits.maximumDisplayedCount,
                    existing.count + normalized.count)
                byKey[key] = existing
            } else {
                order.append(key)
                byKey[key] = normalized
            }
        }
        return order.compactMap { byKey[$0] }.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            if lhs.category.sortOrder != rhs.category.sortOrder {
                return lhs.category.sortOrder < rhs.category.sortOrder
            }
            if lhs.code.rawValue != rhs.code.rawValue { return lhs.code.rawValue < rhs.code.rawValue }
            if (lhs.operation ?? "") != (rhs.operation ?? "") {
                return (lhs.operation ?? "") < (rhs.operation ?? "")
            }
            return (lhs.status ?? 0) < (rhs.status ?? 0)
        }
    }
}
