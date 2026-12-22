//
//  PlaybackPlan.swift
//  Astrid
//

import Foundation

/// Silo playback protocol v3: the server's decision about how a file plays.
///
/// Decoded from `POST /api/v2/playback/start` and `.../replan`, per
/// `docs/architecture/playback-protocol-v3.md` and
/// `docs/design/schemas/playback-v3/v3/decision-response.schema.json`.
///
/// The client executes this decision. It never chooses a route, bitrate or
/// transcode recipe of its own (protocol v3 §1, "The server owns the decision").
///
/// Unknown enum values decode to an "unrecognised" case rather than failing:
/// the protocol says clients must not branch on values they do not know
/// (§7.1, §7.2), and a newer server adding a warning must not stop playback.
nonisolated enum PlaybackDecision: Equatable, Sendable {
    /// `outcome: "playable"`.
    case playable(PlaybackPlan)
    /// `outcome: "adaptation_unavailable"`: a decision, not a transport error.
    /// Always a `201`, never a 4xx (§2.2).
    case unavailable(PlaybackTerminal)

    var plan: PlaybackPlan? {
        if case let .playable(plan) = self { return plan }
        return nil
    }

    var terminal: PlaybackTerminal? {
        if case let .unavailable(terminal) = self { return terminal }
        return nil
    }
}

// MARK: - Plan

nonisolated struct PlaybackPlan: Equatable, Sendable {
    /// Opaque: clients never parse or synthesise either identifier (§9).
    let planID: String
    /// Opaque loop guard. Echoed unchanged; never parsed or compared (§9).
    let planAttemptKey: String
    let sessionID: String
    let expiresAt: String
    let delivery: PlaybackDelivery
    let stream: PlaybackStream
    let timeline: PlaybackTimeline
    let selectedTracks: SelectedTracks
    let effectiveRecipe: EffectiveRecipe?
    let claims: PlanClaims?
    let subtitle: SubtitleDecision
    let subtitleFidelityPolicy: SubtitleFidelityPolicy
    let availableQualities: [QualityRung]
    let activeQuality: String?
    let degradationWarnings: [DegradationWarning]
    let decisionReason: String
    let requestedMediaFileID: Int
    let effectiveMediaFileID: Int
    let source: MediaSource?
    let bandwidthLimit: BandwidthLimit?
    let mediaTransport: MediaTransport
    /// What the plan says it delivers beyond the delivery class, when the
    /// server names it. Used for diagnostics and for the playback notification.
    let playbackMethod: PlaybackMethod?
    let adaptationReasons: [String]

    /// The title's full runtime, and nothing else (protocol §5).
    ///
    /// Not reduced by a mid-file start, not adjusted by the timeline offset, and
    /// absent when the server does not know it. Never substitute the engine's
    /// reported duration: on an HLS copy that is only what has been produced so
    /// far, so a scrubber built on it grows while the person watches.
    var sourceDurationSeconds: Double? { source?.durationSeconds }

}

/// How bytes reach the player (§4). The client negotiates three classes; the
/// plan reports the specific one the server chose.
nonisolated enum PlaybackDelivery: Equatable, Sendable {
    /// The source file, byte for byte, over HTTP with range support.
    case originalHTTP
    /// Repackaged into a new container, streamed as one chunked response.
    case remuxProgressive
    /// Repackaged into HLS segments, codecs untouched.
    case remuxHLS
    /// Re-encoded and segmented.
    case transcodeHLS
    /// A delivery this build does not know.
    case unrecognised(String)

    init(rawValue: String) {
        switch rawValue {
        case "original_http": self = .originalHTTP
        case "server_remux_progressive": self = .remuxProgressive
        case "server_remux_hls": self = .remuxHLS
        case "server_transcode_hls": self = .transcodeHLS
        default: self = .unrecognised(rawValue)
        }
    }

    var rawValue: String {
        switch self {
        case .originalHTTP: "original_http"
        case .remuxProgressive: "server_remux_progressive"
        case .remuxHLS: "server_remux_hls"
        case .transcodeHLS: "server_transcode_hls"
        case let .unrecognised(value): value
        }
    }

    /// Whether the player reads HLS, which changes how seeking works (§4.2, §6).
    var isHLS: Bool {
        self == .remuxHLS || self == .transcodeHLS
    }
}

nonisolated struct PlaybackStream: Equatable, Sendable {
    /// Replayed byte for byte. Never compose, strip or add a query parameter
    /// (§4.2); with `header_authenticated_media_v1` it is relative and carries
    /// no credential.
    let url: String
    let protocolName: String?
    let container: String?
    let mimeType: String?
    let headers: [String: String]
    /// `none` means the URL is stable for the session; `session` means re-request
    /// headers from `header_refresh_url` rather than restarting playback (§4).
    let headerRefresh: HeaderRefresh
}

nonisolated enum HeaderRefresh: Equatable, Sendable {
    case none
    case session
    case unrecognised(String)

    init(rawValue: String?) {
        switch rawValue {
        case "none", nil: self = .none
        case "session": self = .session
        case let value?: self = .unrecognised(value)
        }
    }
}

// MARK: - Timeline

/// Four numbers a client must keep distinct (protocol §5).
///
/// Conflating the player's zero with the source's zero is described upstream as
/// the most common client bug: it silently corrupts resume, seeking and subtitle
/// alignment.
nonisolated struct PlaybackTimeline: Equatable, Sendable {
    /// Where in the media this plan begins.
    let sourceStartSeconds: Double
    /// The source position that byte zero of the transport corresponds to.
    let streamOriginSeconds: Double
    /// Where to seek the player after load.
    let playerStartSeconds: Double
    /// What to add to a player position to get a source position.
    let timelineOffsetSeconds: Double
    let canSeekAnywhere: Bool
    let seekRestoration: SeekRestoration
    let seekWindowStartSeconds: Double?
    /// Deliberately absent when the window is open-ended: combined with
    /// `canSeekAnywhere == false` it routes every seek back through the server
    /// as a reanchor (§5).
    let seekWindowEndSeconds: Double?
}

nonisolated extension PlaybackTimeline {
    /// Converts a player position to a source position for progress reporting
    /// (protocol §2.5: "position is the source position").
    func sourcePosition(forPlayerPosition playerSeconds: Double) -> Double {
        playerSeconds + timelineOffsetSeconds
    }

    /// Converts a source position back to a player position, for seeking.
    func playerPosition(forSourcePosition sourceSeconds: Double) -> Double {
        sourceSeconds - timelineOffsetSeconds
    }

    /// Whether a seek can be served by the player, or must go back to the
    /// server as `seek_reanchor` (§6).
    func canSeekLocally(toSourcePosition sourceSeconds: Double) -> Bool {
        guard canSeekAnywhere else {
            // An open window (`seekWindowEndSeconds == nil`) is never locally
            // seekable, however far the position appears to be.
            guard let start = seekWindowStartSeconds, let end = seekWindowEndSeconds else {
                return false
            }
            return sourceSeconds >= start && sourceSeconds <= end
        }
        return true
    }
}

nonisolated enum SeekRestoration: Equatable, Sendable {
    /// The client seeks locally.
    case playerPosition
    /// The player position includes copied pre-roll; the source is authoritative.
    case sourcePosition
    case unrecognised(String)

    init(rawValue: String) {
        switch rawValue {
        case "player_position": self = .playerPosition
        case "source_position": self = .sourcePosition
        default: self = .unrecognised(rawValue)
        }
    }
}

// MARK: - Tracks

nonisolated struct TrackIdentity: Equatable, Sendable {
    /// `file:{media_file_id}:{kind}:{ordinal}`. Opaque to the client; sent back
    /// unchanged (§8).
    let id: String
    let index: Int
}

nonisolated struct SelectedTracks: Equatable, Sendable {
    let audio: TrackIdentity?
    let subtitle: TrackIdentity?
}

/// One selectable audio track, for the player's audio menu. Produced by the
/// engine from the opened asset's own audible selection group — it is not
/// published by the server's plan, which names only the selected track.
nonisolated struct AudioTrackOption: Identifiable, Equatable, Sendable {
    /// The source ordinal, matching `TrackIdentity.index`.
    let index: Int
    let id: String
    let name: String
    let language: String?
    let isSelected: Bool
    /// Whether the track is commentary or audio description, so the
    /// audio-source filter can hide it from the menu.
    let isAuxiliary: Bool

    init(
        index: Int,
        id: String,
        name: String,
        language: String?,
        isSelected: Bool,
        isAuxiliary: Bool = false
    ) {
        self.index = index
        self.id = id
        self.name = name
        self.language = language
        self.isSelected = isSelected
        self.isAuxiliary = isAuxiliary
    }

    /// A name-based heuristic for commentary / audio-description tracks, used
    /// where the engine does not expose AVFoundation's media characteristics
    /// (AetherEngine tracks, and the server's `WatchAudioTrack` list).
    static func nameLooksAuxiliary(_ name: String) -> Bool {
        let lower = name.lowercased()
        let markers = [
            "commentary", "commentaire", "kommentar",
            "audio description", "described", "audiodeskription"
        ]
        return markers.contains { lower.contains($0) }
    }
}

nonisolated struct EffectiveRecipe: Equatable, Sendable {
    let videoCodec: String?
    let audioCodec: String?
    let width: Int?
    let height: Int?
    let frameRate: Double?
    let bitrateKbps: Int?
    let dynamicRange: String?
    let audioChannels: Int?
    let audioLayout: String?
}

nonisolated struct MediaSource: Equatable, Sendable {
    let mediaFileID: Int
    let container: String?
    let videoCodec: String?
    let width: Int?
    let height: Int?
    let bitrateKbps: Int?
    let dynamicRange: String?
    let durationSeconds: Double?
    var dolbyVisionProfile: Int?
    var baseLayerCompatibilityID: Int?
    var baseLayerProven = false
    var enhancementLayer: String?
}

nonisolated struct PlanClaims: Equatable, Sendable {
    let video: VideoClaims
    let audio: AudioClaims
    let subtitles: SubtitleClaims?
}

nonisolated struct VideoClaims: Equatable, Sendable {
    let hdr10: Bool
    let hlg: Bool
    let dolbyVision: Bool
}

nonisolated struct AudioClaims: Equatable, Sendable {
    let codec: String?
    let passthrough: Bool
}

nonisolated struct SubtitleClaims: Equatable, Sendable {
    let assStylingPreserved: Bool
    let bitmapOverlay: Bool
    let bitmapSidecar: Bool
}

// MARK: - Quality (§10)

/// Quality preference vocabulary shared by the session and its menus.
nonisolated enum PlaybackQualityPreference {
    /// `original` is the legacy alias of `auto` (protocol §10).
    static func normalized(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty || trimmed == "original" ? "auto" : trimmed
    }

    static func isAuto(_ value: String) -> Bool {
        normalized(value) == "auto"
    }
}

/// One entry of the server's quality menu. The client renders this list and
/// sends `label` back on a `quality_change` replan; it computes no rungs itself.
nonisolated struct QualityRung: Equatable, Sendable {
    let label: String
    let displayName: String?
    let height: Int?
    let bitrateKbps: Int?
    let preservesSource: Bool
}

// MARK: - Diagnostics

nonisolated enum DegradationWarning: Equatable, Sendable {
    case hdrRangeAssumedHDR10
    case dolbyVisionRemoved
    case hdrToneMapped
    case audioConverted
    case subtitleBurnIn
    case evidenceInsufficientForDirect
    case audioTrackUnavailable
    case subtitleTrackUnavailable(message: String?)
    case other(String)

    init(code: String, message: String?) {
        switch code {
        case "hdr_range_assumed_hdr10": self = .hdrRangeAssumedHDR10
        case "dolby_vision_removed": self = .dolbyVisionRemoved
        case "hdr_tone_mapped": self = .hdrToneMapped
        case "audio_converted": self = .audioConverted
        case "subtitle_burn_in": self = .subtitleBurnIn
        case "evidence_insufficient_for_direct": self = .evidenceInsufficientForDirect
        case "audio_track_unavailable": self = .audioTrackUnavailable
        case "subtitle_track_unavailable": self = .subtitleTrackUnavailable(message: message)
        default: self = .other(code)
        }
    }
}

nonisolated struct BandwidthLimit: Equatable, Sendable {
    let kbps: Int
    let source: String?
    let expiresAt: String?
}

nonisolated enum MediaTransport: String, Equatable, Sendable {
    case regular
    case direct

    init(rawValue: String?) {
        self = rawValue.flatMap(MediaTransport.init(rawValue:)) ?? .regular
    }
}

// MARK: - Terminal (§7.3)

/// Playback will not proceed. `retryable` says whether trying again could help;
/// a retry always uses a fresh `playback_attempt_id`, because the server replays
/// a stored terminal for the same attempt id.
nonisolated struct PlaybackTerminal: Equatable, Sendable {
    let reason: String
    let message: String?
    /// When `retryable` is false, retrying cannot help until something changes
    /// (a new scan, a replaced file, the viewer picking another track). A
    /// retry always uses a fresh `playback_attempt_id`.
    let isRetryable: Bool
}
