//
//  PlaybackRequests.swift
//  Astrid
//

import Foundation

/// The bodies Astrid sends on the playback endpoints.
///
/// Encoding is pure and separate from sending so the shape can be checked
/// against Silo's own `start_request` and `replan_request` fixtures without a
/// server.
///
/// Every body carries `protocol_version: 3`, and the nested
/// `client_playback_context` carries its own, because the server validates each
/// independently (protocol §1). There is no negotiation and no fallback.
nonisolated struct StartRequest: Equatable, Sendable {
    /// The server instance the client read from capabilities. Every mutation
    /// body carries it; a different value is `409 installation_changed` (§2).
    let installationID: String
    /// A string on the wire: the v2 envelope declares `file_id` as an `ID`, and
    /// sends an integer as `invalid_type`. The protocol's own description calls
    /// it an integer, but the API layer that validates the request is the
    /// authority.
    let fileID: Int
    let profileID: String
    /// Minted once per user-initiated playback and reused only to retry a
    /// request whose response was not received (§2.2).
    var playbackAttemptID: String
    let clientFeatures: [String]
    let qualityPreference: String?
    let subtitleFidelityPreference: SubtitleFidelityPreference
    /// Omitting asks the server for the profile's saved resume point; `0` means
    /// start over. Required when `progressPersistence` is `.client`.
    let startPositionSeconds: Double?
    let progressPersistence: ProgressPersistence
    let audioTrack: TrackSelection?
    let subtitleTrack: TrackSelection?
    let metered: Bool?
    let bandwidthEstimateKbps: Int?
    let bandwidthEstimateSource: BandwidthEstimateSource?
    let capabilities: ClientCapabilities
    let playbackContext: ClientPlaybackContext
    /// The start plays what a TV channel has on air (`origin: "tv"`).
    var isBroadcast = false
    /// Whether the server may play another version when this Mac cannot play
    /// the one asked for, now or on a replan.
    var allowsAlternateVersions = true
}

nonisolated enum ProgressPersistence: String, Sendable {
    case server
    case client
}

nonisolated enum BandwidthEstimateSource: String, Sendable {
    case probe
    case observedRebuffer = "observed_rebuffer"
}

nonisolated enum SubtitleFidelityPreference: String, Sendable {
    /// The client renders authored ASS faithfully.
    case preserve
    /// The client is content with simplified rendering.
    case compatible
}

/// A track chosen by its combined ordinal, and optionally its full identity.
///
/// When both are sent the server rebuilds the identity and compares it byte for
/// byte, so they must agree (§8).
nonisolated struct TrackSelection: Equatable, Sendable {
    let id: String?
    let index: Int?
}

// MARK: - Start

nonisolated extension StartRequest {
    /// Encodes the body exactly as the server reads it.
    func encoded() -> [String: Any] {
        var body: [String: Any] = [
            "protocol_version": 3,
            "installation_id": installationID,
            "file_id": String(fileID),
            "profile_id": profileID,
            "playback_attempt_id": playbackAttemptID,
            "subtitle_fidelity_preference": subtitleFidelityPreference.rawValue,
            "client_capabilities": capabilities.encoded(),
            "client_playback_context": playbackContext.encoded()
        ]
        if !clientFeatures.isEmpty { body["client_features"] = clientFeatures }
        // Required by the server, and `auto` is the documented meaning of a
        // press that expresses no preference.
        body["quality_preference"] = qualityPreference ?? "auto"
        if let startPositionSeconds { body["start_position"] = startPositionSeconds }
        if progressPersistence != .server { body["progress_persistence"] = progressPersistence.rawValue }
        if let audioTrack { Self.applyTrack(audioTrack, kind: "audio", to: &body) }
        if let subtitleTrack { Self.applyTrack(subtitleTrack, kind: "subtitle", to: &body) }
        if let metered { body["metered"] = metered }
        if let bandwidthEstimateKbps { body["bandwidth_estimate_kbps"] = bandwidthEstimateKbps }
        if let bandwidthEstimateSource { body["bandwidth_estimate_source"] = bandwidthEstimateSource.rawValue }
        if isBroadcast { body["origin"] = "tv" }
        if !allowsAlternateVersions { body["allow_alternate_versions"] = false }
        return body
    }

    private static func applyTrack(_ track: TrackSelection, kind: String, to body: inout [String: Any]) {
        if let id = track.id { body["\(kind)_track_id"] = id }
        if let index = track.index { body["\(kind)_track_index"] = index }
    }
}

// MARK: - Replan

nonisolated enum ReplanOperation: String, Sendable {
    case failureRecovery = "failure_recovery"
    case seekReanchor = "seek_reanchor"
    case seekFailureRecovery = "seek_failure_recovery"
    case trackChange = "track_change"
    case qualityChange = "quality_change"
    case outputChange = "output_change"
}

/// How a route failed on this device. Required by the two recovery operations.
nonisolated struct PlaybackFailureReport: Equatable, Sendable {
    let classification: String
    let message: String?
    let decoderName: String?
}

nonisolated struct ReplanRequest: Equatable, Sendable {
    let installationID: String
    let sessionID: String
    let operation: ReplanOperation
    let playbackAttemptID: String
    /// Stable across retries of the same replan, which is what makes
    /// retry-on-timeout safe (§2.3).
    let replanRequestID: String
    let failedPlanID: String
    let planAttemptID: String
    /// Echoed unchanged: opaque, never parsed or recomputed (§9).
    let planAttemptKey: String
    /// Every key already tried, so the server will not hand one back again.
    let attemptedPlanKeys: [String]
    let attemptCount: Int
    let qualityPreference: String?
    let positionSeconds: Double?
    let clientFeatures: [String]
    let failure: PlaybackFailureReport?
    let selectedTracks: SelectedTracksSelection?
    /// The measured estimate a downshift plans against. Requires
    /// `bandwidthEstimateSource`, and records a learned limit only with
    /// `observed_rebuffer`.
    let capabilities: ClientCapabilities
    let playbackContext: ClientPlaybackContext
    var bandwidthEstimateKbps: Int?
    var bandwidthEstimateSource: BandwidthEstimateSource?
    /// What the stalled plan actually delivered, which the server takes as a
    /// lower bound and plans with the lower of it and the estimate.
    var observedThroughputKbps: Int?
    /// `buffering_quality_v1`: `clear` removes this device's learned limit on
    /// the connection before planning (the "Restore quality" action); `ignore`
    /// plans without applying it and leaves it stored. Nil leaves it as it is.
    var learnedLimit: String?
}

nonisolated struct SelectedTracksSelection: Equatable, Sendable {
    let audio: TrackSelection?
    let subtitle: TrackSelection?
}

nonisolated extension ReplanRequest {
    func encoded() -> [String: Any] {
        // The server decodes the body into Go structs whose `quality_preference`,
        // `position_seconds`, `metered` and `selected_tracks` members are not
        // pointers and not `omitempty`: every replan must carry them, or the
        // request is rejected with `422 validation_failed` ("expected required
        // property … to be present"). `"auto"` is the documented meaning of no
        // quality preference, `0` the start of the timeline, and `{}` no track
        // identities to overlay (failure, seek and quality replans keep the
        // session's current tracks when they omit them).
        var body: [String: Any] = [
            "protocol_version": 3,
            "installation_id": installationID,
            "operation": operation.rawValue,
            "playback_attempt_id": playbackAttemptID,
            "replan_request_id": replanRequestID,
            "failed_plan_id": failedPlanID,
            "plan_attempt_id": planAttemptID,
            "plan_attempt_key": planAttemptKey,
            "attempted_plan_keys": attemptedPlanKeys,
            "attempt_count": attemptCount,
            "quality_preference": qualityPreference ?? "auto",
            "position_seconds": positionSeconds ?? 0,
            "metered": false,
            "selected_tracks": Self.encodedTracks(selectedTracks ?? SelectedTracksSelection(audio: nil, subtitle: nil)),
            "client_capabilities": capabilities.encoded(),
            "client_playback_context": playbackContext.encoded()
        ]
        if !clientFeatures.isEmpty { body["client_features"] = clientFeatures }
        if let failure { body["failure"] = Self.encodedFailure(failure) }
        Self.applyBandwidth(
            to: &body, estimateKbps: bandwidthEstimateKbps,
            source: bandwidthEstimateSource, observedKbps: observedThroughputKbps)
        if let learnedLimit { body["learned_limit"] = learnedLimit }
        return body
    }

    private static func encodedFailure(_ failure: PlaybackFailureReport) -> [String: Any] {
        var encoded: [String: Any] = ["classification": failure.classification]
        if let message = failure.message { encoded["message"] = message }
        if let decoderName = failure.decoderName { encoded["decoder_name"] = decoderName }
        return encoded
    }

    private static func encodedTracks(_ tracks: SelectedTracksSelection) -> [String: Any] {
        var encoded: [String: Any] = [:]
        if let audio = tracks.audio { encoded["audio"] = encodedTrack(audio) }
        if let subtitle = tracks.subtitle { encoded["subtitle"] = encodedTrack(subtitle) }
        return encoded
    }

    /// The bandwidth fields, which only travel together in the ways the
    /// contract allows: a source needs an estimate, and an observed throughput
    /// belongs only to `observed_rebuffer` (§"Buffering quality").
    private static func applyBandwidth(
        to body: inout [String: Any],
        estimateKbps: Int?,
        source: BandwidthEstimateSource?,
        observedKbps: Int?
    ) {
        if let estimateKbps { body["bandwidth_estimate_kbps"] = estimateKbps }
        if let source { body["bandwidth_estimate_source"] = source.rawValue }
        if let observedKbps { body["observed_throughput_kbps"] = observedKbps }
    }

    private static func encodedTrack(_ track: TrackSelection) -> [String: Any] {
        var encoded: [String: Any] = [:]
        if let id = track.id { encoded["id"] = id }
        if let index = track.index { encoded["index"] = index }
        return encoded
    }
}

// MARK: - Progress and stop (§2.6)

nonisolated struct ProgressSample: Equatable, Sendable {
    let installationID: String
    /// Positive and monotonic per session; the server applies compare-and-set,
    /// so a higher sequence wins even when the position moves backwards.
    let sequence: Int64
    /// A *source* position: player position plus `timeline_offset_seconds`.
    let positionSeconds: Double
    let isPaused: Bool

    func encoded() -> [String: Any] {
        [
            "installation_id": installationID,
            "sequence": sequence,
            "position": positionSeconds,
            "is_paused": isPaused
        ]
    }
}

nonisolated struct StopRequest: Equatable, Sendable {
    let installationID: String
    /// Canonical UUID, minted once and kept on every retry.
    let stopID: String
    /// Optional final sample. Sequence and position travel together or not at all.
    let finalSample: ProgressSample?

    func encoded() -> [String: Any] {
        var body: [String: Any] = [
            "installation_id": installationID,
            "stop_id": stopID
        ]
        if let finalSample {
            body["sequence"] = finalSample.sequence
            body["position"] = finalSample.positionSeconds
            body["is_paused"] = finalSample.isPaused
        }
        return body
    }
}

// MARK: - Route events (§2.4)

nonisolated struct RouteEvent: Equatable, Sendable {
    let installationID: String
    let eventID: String
    let sessionID: String
    let planID: String
    let planAttemptID: String
    let planAttemptKey: String
    let event: String
    let outputContextID: String?
    let diagnostics: [String: String]

    func encoded() -> [String: Any] {
        var body: [String: Any] = [
            "protocol_version": 3,
            "playback_attempt_id": planAttemptID,
            "session_id": sessionID,
            "plan_id": planID,
            "plan_attempt_id": planAttemptID,
            "plan_attempt_key": planAttemptKey,
            "event": event,
            "installation_id": installationID,
            "event_id": eventID,
            "diagnostics": diagnostics
        ]
        if let outputContextID { body["output_context_id"] = outputContextID }
        return body
    }
}
