//
//  PlaybackAPIClient.swift
//  Astrid
//

import Foundation
import OSLog

// Off the main actor: playback requests must not wait behind interface work.

/// One playback session's control plane: start, replan, progress, stop and
/// route events.
///
/// Deliberately narrow. It builds requests from documented paths, attaches the
/// credential and profile, decodes the decision, and maps statuses to outcomes
/// the coordinator can act on. It knows nothing about AVPlayer.
nonisolated protocol PlaybackTransport: Sendable {
    func capabilities() async throws -> PlaybackCapabilities
    func start(_ request: StartRequest) async throws -> PlaybackDecision
    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision
    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt
    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt
    func reportRouteEvent(_ event: RouteEvent) async throws
    /// Fetches a subtitle sidecar or converted artifact, which is authenticated
    /// with the account credential like every other API request. The URL is the
    /// plan's own URL, replayed as issued.
    func fetchSubtitle(artifactURL: String) async throws -> Data
    func saveSubtitlePreference(seriesID: String, track: SubtitleTrack?) async throws
    /// Reads this device's learned limit, probe and playback sample on the
    /// connection the request arrives on (`GET /playback/connection`).
    func playbackConnection() async throws -> PlaybackConnection
    /// Clears this device's learned limit on the current connection.
    func resetLearnedLimit() async throws
    /// Reports a measured connection speed for this device.
    func reportBandwidthProbe(_ result: BandwidthProbeResult) async throws
    /// Runs the speed test on the advertised probe URL: quick (automatic) or
    /// accurate (`manual`).
    func probe(probeURL: String, targetKbps: Int?, manual: Bool) async throws -> BandwidthProbeOutcome
}

extension PlaybackTransport {
    func saveSubtitlePreference(seriesID: String, track: SubtitleTrack?) async throws {
        throw PlaybackTransportError.unavailable
    }

    /// Transports that do not implement the connection endpoints (test
    /// doubles) report nothing.
    func playbackConnection() async throws -> PlaybackConnection {
        throw PlaybackTransportError.unavailable
    }
    func resetLearnedLimit() async throws {}
    func reportBandwidthProbe(_ result: BandwidthProbeResult) async throws {}
    func probe(probeURL: String, targetKbps: Int?, manual: Bool) async throws -> BandwidthProbeOutcome {
        throw BandwidthProbeError.noMeasurement
    }
}

/// A progress sample's outcome (§2.6).
nonisolated enum ProgressReceipt: Equatable, Sendable {
    /// Committed.
    case applied
    /// A higher sequence landed first; `accepted` is what the server holds.
    case staleSample(accepted: ProgressSample)
    /// An identical resend. Safe.
    case replayed
}

/// A stop's receipt. Every later DELETE replays the stored one (§2.6).
nonisolated struct StopReceipt: Equatable, Sendable {
    let outcome: String
    let stopID: String
}

/// Why a playback request failed, in the terms the recovery policy needs.
///
/// This is the classification protocol §6.2 and §2.8 depend on: the same HTTP
/// status means different things, and `404` and `410` are not interchangeable.
nonisolated enum PlaybackTransportError: Error, Equatable {
    /// The session no longer exists: expired, stopped, or a server restart.
    /// A client may start a new attempt at the saved position.
    case sessionGone
    /// An administrator ended the session, or the paused timeout did.
    /// The client leaves playback and does not restart at the same position.
    case sessionEnded
    /// The session stayed paused past the administrator's timeout.
    case sessionPausedTimeout
    /// The credential or profile was refused.
    case unauthorised(code: String?)
    /// The profile needs PIN verification for this request.
    case profileVerificationRequired
    /// The plan's stored decision is served by a proxy and the device is now
    /// direct-only. Stop and start a new attempt with a fresh id.
    case replacementRequired
    /// A stored attempt exists with a different request.
    case idempotencyConflict
    /// The installation id is stale; refresh capabilities.
    case installationChanged
    /// A replan or progress post left an unexpired lease or newer replan.
    case conflict
    /// The body was refused. A client bug, not a media problem.
    case validation(message: String)
    /// The requested media file cannot be found or reached at start, for
    /// example because its storage is offline. Retrying can succeed later.
    case mediaUnavailable
    /// The route or its file cannot play. `retryable` says whether retrying helps.
    case refused(reason: String, message: String?, retryable: Bool)
    /// A decision request the server explicitly asked us to replay.
    case dependencyUnavailable(retryAfter: Int)
    /// Temporary: a store or dependency outage, rate limiting.
    case unavailable
    /// The network could not carry the request.
    case network(URLError)
}

extension PlaybackTransportError {
    /// Whether the exchange was stopped on purpose rather than refused.
    var isCancellation: Bool {
        if case .network(let error) = self { return error.code == .cancelled }
        return false
    }
}

/// The playback endpoints over URLSession.
///
/// Redirects are refused, like every other client in the app, so the credential
/// never leaves the configured address. A resource timeout covers a slow
/// planning pass rather than a stream.
nonisolated final class PlaybackAPIClient: PlaybackTransport, @unchecked Sendable {
    let baseURL: URL
    let profileID: String
    let accessToken: String
    /// Present only for a PIN-protected profile. Playback gates on it (§2).
    let profileToken: String?
    let session: URLSession
    let diagnostics: SiloDiagnostics

    init(
        baseURL: URL,
        profileID: String,
        accessToken: String,
        profileToken: String? = nil,
        timeoutSeconds: TimeInterval = 60,
        diagnostics: SiloDiagnostics = .shared
    ) {
        self.baseURL = baseURL
        self.profileID = profileID
        self.accessToken = accessToken
        self.profileToken = profileToken
        self.diagnostics = diagnostics
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeoutSeconds
        // A start may wait out a 45–60 second planning pass (§2.2); a replan is
        // bounded by its 15-second lease. Neither may be cut short.
        configuration.timeoutIntervalForResource = timeoutSeconds * 2
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: RedirectRefusal(), delegateQueue: nil)
    }

    var diagnosticContext: SiloDiagnosticContext {
        SiloDiagnosticContext(
            baseURL: baseURL,
            profileID: profileID.isEmpty ? nil : profileID,
            hasAccessToken: !accessToken.isEmpty,
            hasProfileToken: profileToken != nil,
            client: "playback"
        )
    }

    deinit {
        session.finishTasksAndInvalidate()
    }

    // MARK: - Operations

    func capabilities() async throws -> PlaybackCapabilities {
        let response = try await send(method: "GET", path: "/api/v2/playback/capabilities", operationName: "getPlaybackCapabilities")
        let capabilities = try decode(response, operationName: "getPlaybackCapabilities") {
            try PlaybackContractDecoder.decodeCapabilities($0)
        }
        PlaybackLog.capabilities(capabilities)
        return capabilities
    }

    func start(_ request: StartRequest) async throws -> PlaybackDecision {
        let body = request.encoded()
        let response = try await send(
            method: "POST", path: "/api/v2/playback/start", body: body, operationName: "startPlayback",
            isStart: true
        )
        let decision = try decode(response, operationName: "startPlayback") {
            try PlaybackContractDecoder.decodeDecision($0)
        }
        switch decision {
        case .playable: PlaybackLog.request("POST", path: "start -> playable")
        case .unavailable(let terminal): PlaybackLog.terminal(terminal)
        }
        return decision
    }

    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision {
        let path = "/api/v2/playback/\(request.sessionID)/replan"
        let response = try await send(
            method: "POST", path: path, body: request.encoded(), operationName: "replanPlayback"
        )
        return try decode(response, operationName: "replanPlayback") {
            try PlaybackContractDecoder.decodeDecision($0)
        }
    }

    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt {
        let path = "/api/v2/playback/\(sessionID)/progress"
        let response = try await send(
            method: "POST", path: path, body: sample.encoded(), operationName: "reportPlaybackProgress"
        )
        let receipt = try decode(response, operationName: "reportPlaybackProgress") {
            try ProgressReceiptDecoder.decode($0, sent: sample)
        }
        PlaybackLog.progress(receipt, sequence: sample.sequence, paused: sample.isPaused)
        return receipt
    }

    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        let path = "/api/v2/playback/\(sessionID)"
        let response = try await send(
            method: "DELETE", path: path, body: request.encoded(), operationName: "stopPlayback"
        )
        let receipt = try decode(response, operationName: "stopPlayback") {
            try StopReceiptDecoder.decode($0)
        }
        PlaybackLog.stop(receipt)
        return receipt
    }

    /// Diagnostics only. A `429` means drop it, never retry (§2.4).
    func reportRouteEvent(_ event: RouteEvent) async throws {
        _ = try await send(
            method: "POST", path: "/api/v2/playback/route-events", body: event.encoded(),
            operationName: "reportRouteEvent", expectsBody: false
        )
    }

    /// Reads the device's learned limit and speed reading for the connection
    /// this request arrives on. Profile-scoped; needs no installation id.
    func playbackConnection() async throws -> PlaybackConnection {
        let response = try await send(
            method: "GET", path: "/api/v2/playback/connection", operationName: "getPlaybackConnection"
        )
        let connection = try decode(response, operationName: "getPlaybackConnection") {
            try PlaybackConnectionDecoder.decode($0)
        }
        PlaybackLog.connection(connection)
        return connection
    }

    func saveSubtitlePreference(seriesID: String, track: SubtitleTrack?) async throws {
        let id = ProfileRequestURL.escapedSegment(seriesID)
        guard !id.isEmpty, id != ".", id != ".." else { throw PlaybackTransportError.unavailable }
        _ = try await send(
            method: "PUT", path: "/api/v2/subtitle-prefs/\(id)",
            body: Self.subtitlePreferenceBody(track), operationName: "updateSubtitlePreference",
            expectsBody: false)
    }

    static func subtitlePreferenceBody(_ track: SubtitleTrack?) -> [String: Any] {
        guard let track else { return ["subtitle_track_index": -1, "subtitle_mode": "off"] }
        var signature: [String: Any] = [
            "source": track.source.rawValue,
            "forced": track.isForced,
            "hearing_impaired": track.isHearingImpaired
        ]
        signature["label"] = track.label
        signature["language"] = track.language
        signature["codec"] = track.codec
        var body: [String: Any] = [
            "subtitle_track_index": track.combinedIndex,
            "subtitle_mode": "always",
            "track_signature": signature
        ]
        body["subtitle_language"] = track.language
        return body
    }

    /// Clears the learned limit on this connection (the server-supported
    /// "Restore quality" reset). Returns 204.
    func resetLearnedLimit() async throws {
        _ = try await send(
            method: "DELETE", path: "/api/v2/playback/connection/learned-limit",
            operationName: "resetLearnedLimit", expectsBody: false
        )
        PlaybackLog.learnedLimitReset()
    }

    /// Reports a measured speed test result (204).
    func reportBandwidthProbe(_ result: BandwidthProbeResult) async throws {
        _ = try await send(
            method: "POST", path: "/api/v2/playback/bandwidth-probe/results", body: result.encoded(),
            operationName: "reportBandwidthProbe", expectsBody: false
        )
        PlaybackLog.probeReported(result)
    }

    /// Fetches a subtitle artifact with the account credential attached.
    ///
    /// The artifact URL is session-scoped and carries its own query
    /// parameters. It is resolved against the server like a media URL and
    /// replayed as issued; a URL outside this server or the documented
    /// subtitle route family is refused, so a plan cannot point the credential
    /// elsewhere.
    func fetchSubtitle(artifactURL: String) async throws -> Data {
        guard let url = Self.resolveArtifact(artifactURL, baseURL: baseURL) else {
            throw PlaybackTransportError.validation(message: L10n.string("Your server sent a subtitle address Astrid can't use."))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(profileID, forHTTPHeaderField: "X-Profile-Id")
        if let profileToken {
            request.setValue(profileToken, forHTTPHeaderField: "X-Profile-Token")
        }
        SiloClientIdentity.apply(to: &request)
        let diagnostic = try await diagnostics.send(
            request, session: session, context: diagnosticContext, operationName: "getSubtitleArtifact",
            maximumBytes: ResponseLimit.subtitle
        )
        guard (200..<300).contains(diagnostic.status) else {
            let problem = try? JSONDecoder().decode(SiloProblem.self, from: diagnostic.data)
            diagnostic.exchange.completeHTTPFailure(
                status: diagnostic.status, body: diagnostic.data, problem: problem,
                contentType: diagnostic.contentType
            )
            PlaybackLog.refusal("GET", path: PlaybackLog.describe(url: url),
                                status: diagnostic.status, problemType: problem?.type, detail: problem?.explanation)
            throw Self.mapFailure(status: diagnostic.status, body: diagnostic.data)
        }
        diagnostic.exchange.complete(status: diagnostic.status, body: diagnostic.data, contentType: diagnostic.contentType)
        return diagnostic.data
    }

    /// Resolves and validates a subtitle artifact URL: same origin, and only
    /// the documented `{/api/v2}/stream/{session}/subtitles/...` family.
    static func resolveArtifact(_ raw: String, baseURL: URL) -> URL? {
        guard let components = URLComponents(string: raw) else { return nil }
        let resolved: URL?
        if components.scheme != nil {
            guard let base = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
                  components.scheme?.lowercased() == base.scheme?.lowercased(),
                  components.host?.lowercased() == base.host?.lowercased(),
                  components.port == base.port else { return nil }
            resolved = components.url
        } else if let base = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
                  base.path.count > 1,
                  components.path.hasPrefix(base.path.hasSuffix("/") ? base.path : base.path + "/") {
            // A URL the server published already carrying the reverse-proxy
            // prefix: resolve it against the origin without adding the prefix
            // a second time.
            resolved = URL(string: "\(base.scheme ?? "")://\(base.host ?? "")\(base.port.map { ":\($0)" } ?? "")\(raw)")
        } else {
            resolved = URL(string: SiloRequestURL.make(path: raw, baseURL: baseURL).absoluteString)
        }
        guard let url = resolved else { return nil }
        var path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.path ?? ""
        // A server behind a reverse-proxy prefix carries it in the path; strip
        // the configured base path before matching the documented family.
        let basePath = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)?.path ?? ""
        let prefix = basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        if !prefix.isEmpty, path.hasPrefix(prefix + "/") {
            path = String(path.dropFirst(prefix.count))
        }
        let segments = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        // Protocol §4.2 also publishes /stream/... without the API prefix.
        // Validate either spelling without rewriting the issued URL or pins.
        let route = segments.starts(with: ["api", "v2"]) ? segments.dropFirst(2) : segments[...]
        guard route.count >= 4, route.first == "stream", route.dropFirst(2).first == "subtitles",
              !segments.contains(".."), !segments.contains(".") else { return nil }
        return url
    }

    /// Use the status, problem type and retry delay. Keep the text in the log.
    static func mapFailure(
        status: Int, body: Data, isStart: Bool = false, retryAfter: Int? = nil
    ) -> PlaybackTransportError {
        let problem = try? JSONDecoder().decode(SiloProblem.self, from: body)
        let code = problem?.code ?? ""
        switch status {
        case 401, 403:
            return credentialFailure(code: code)
        case 404:
            // A start's documented `404 not_found` reports the requested
            // media file missing, hidden or out of reach, not a vanished
            // session. A 404 without that Silo problem (for example an
            // unavailable route) is not treated as missing media. In other
            // operations `404` is the restart/expiry case; a replay of a
            // stored decision served by a proxy answers a terminal instead,
            // which the decoder turns into `.replacementRequired`.
            if isStart {
                if let problem, problem.isSiloContractProblem, code == "not_found" {
                    return .mediaUnavailable
                }
                return .refused(reason: "http_404", message: nil, retryable: false)
            }
            return .sessionGone
        case 409:
            return conflictFailure(code: code)
        case 410:
            return code == "playback_session_paused_timeout" ? .sessionPausedTimeout : .sessionEnded
        case 400, 422:
            // `detail` is only "see errors" on a validation failure; the field
            // errors carry the reason a client can act on.
            let reason = problem?.explanation ?? ""
            return .validation(message: reason.isEmpty ? L10n.string("Request refused.") : reason)
        case 408, 429, 503:
            if status == 503, let retryAfter, retryAfter >= 0, let problem, problem.isSiloContractProblem,
               problem.status == status, code == "dependency_unavailable" {
                return .dependencyUnavailable(retryAfter: retryAfter)
            }
            return .unavailable
        default:
            // Older servers may report a store outage as 500. Keep the
            // existing recovery path without assuming the session vanished.
            return (500..<600).contains(status) ? .unavailable : .sessionGone
        }
    }

    private static func credentialFailure(code: String) -> PlaybackTransportError {
        code == ProfileVerificationRefusal.problemCode
            ? .profileVerificationRequired
            : .unauthorised(code: code.isEmpty ? nil : code)
    }

    private static func conflictFailure(code: String) -> PlaybackTransportError {
        switch code {
        case "installation_changed": return .installationChanged
        case "idempotency_conflict": return .idempotencyConflict
        default: return .conflict
        }
    }
}

// MARK: - Receipts

nonisolated private enum ProgressReceiptDecoder {
    static func decode(_ data: Data, sent: ProgressSample) throws -> ProgressReceipt {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let outcome = root["outcome"] as? String else {
            throw PlaybackTransportError.sessionGone
        }
        switch outcome {
        case "applied": return .applied
        case "replayed": return .replayed
        case "stale_sample":
            let accepted = root["accepted"] as? [String: Any]
            let sequence = Self.integer(accepted?["sequence"]) ?? sent.sequence
            let position = Self.number(accepted?["position"]) ?? sent.positionSeconds
            let paused = accepted?["is_paused"] as? Bool ?? sent.isPaused
            return .staleSample(accepted: ProgressSample(
                installationID: sent.installationID,
                sequence: sequence,
                positionSeconds: position,
                isPaused: paused))
        default:
            throw PlaybackTransportError.sessionGone
        }
    }

    /// JSON numbers arrive as `NSNumber`; read through it so an `Int64`
    /// sequence survives without a failed cast.
    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }

    private static func integer(_ value: Any?) -> Int64? {
        (value as? NSNumber)?.int64Value
    }
}

nonisolated private enum StopReceiptDecoder {
    static func decode(_ data: Data) throws -> StopReceipt {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let outcome = root["outcome"] as? String,
              let stopID = root["stop_id"] as? String else {
            throw PlaybackTransportError.sessionGone
        }
        return StopReceipt(outcome: outcome, stopID: stopID)
    }
}
