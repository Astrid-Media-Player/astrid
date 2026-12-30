//
//  TVLiveContract.swift
//  Astrid
//
//  The live-session half of the TV API (`docs/tv-api.md`, "Live channels").
//

import Foundation

nonisolated struct TVDirectCapabilities: Encodable, Equatable, Sendable {
    let videoCodecs: [String]
    let audioCodecs: [String]
    let dynamicRanges: [String]?

    private enum CodingKeys: String, CodingKey {
        case videoCodecs = "video_codecs", audioCodecs = "audio_codecs", dynamicRanges = "dynamic_ranges"
    }
}

/// What this player takes beyond H.264, AAC-LC and transport stream segments.
nonisolated struct TVClientCapabilities: Encodable, Equatable, Sendable {
    var direct: TVDirectCapabilities?
    var videoCodecs: [String]?
    var dynamicRanges: [String]?
    var maxWidth: Int?
    var maxHeight: Int?

    static let baseline = TVClientCapabilities()
    var takesHEVC: Bool { videoCodecs?.contains("hevc") == true }

    private enum CodingKeys: String, CodingKey {
        case direct
        case videoCodecs = "video_codecs", dynamicRanges = "dynamic_ranges"
        case maxWidth = "max_width", maxHeight = "max_height"
    }
}

nonisolated struct TVLiveStart: Encodable, Equatable, Sendable {
    let installationID: String
    let playerInstanceID: String
    let attemptID: String
    var replaceSessionID: String?
    let clientCapabilities: TVClientCapabilities

    private enum CodingKeys: String, CodingKey {
        case installationID = "installation_id", playerInstanceID = "player_instance_id"
        case attemptID = "attempt_id", replaceSessionID = "replace_session_id"
        case clientCapabilities = "client_capabilities"
    }
}

/// How often the picture stopped to wait, in total since the session began.
nonisolated struct TVLiveStalls: Equatable, Sendable {
    var count = 0
    var milliseconds = 0
}

nonisolated struct TVLiveHeartbeat: Encodable, Equatable, Sendable {
    let isPaused: Bool
    /// Sent only to a server that reports `live_stall_reports`.
    var stallCount: Int?
    var stalledMilliseconds: Int?

    private enum CodingKeys: String, CodingKey {
        case isPaused = "is_paused", stallCount = "stall_count", stalledMilliseconds = "stalled_ms"
    }
}

nonisolated struct TVLiveSession: Decodable, Equatable, Sendable {
    struct Inventory: Decodable, Equatable, Sendable {
        let captions: [String]
    }

    struct RefusalReason: Decodable, Equatable, Sendable {
        let type: String
        var code: String?
        var retryAfterSeconds: Double?
    }

    let id: String
    let channelID: String
    /// `starting`, `ready`, `reconnecting` or `ended`.
    var state: String
    var endReason: String?
    let heartbeatIntervalSeconds: Double
    /// A bearer address: it carries the session's grant and is never logged.
    let playlistURL: String
    var delivery: String?
    var quickStart: Bool?
    var streamURL: String?
    var isDirect: Bool { delivery == "direct" }

    func mediaURL(baseURL: URL) -> URL? {
        guard let path = isDirect ? streamURL : playlistURL,
              path.hasPrefix("/api/v2/tv/live/"),
              let components = URLComponents(string: path), components.fragment == nil,
              !components.path.split(separator: "/").contains(".."),
              !components.path.contains("\\") else { return nil }
        let url = SiloRequestURL.make(path: path, baseURL: baseURL)
        return url == baseURL ? nil : url
    }

    let timeshiftWindowSeconds: Double
    var inventory: Inventory?
    var refusal: RefusalReason?

    var isEnded: Bool { state == "ended" }

    private enum CodingKeys: String, CodingKey {
        case id, state, inventory, refusal, delivery, streamURL = "stream_url", quickStart = "quick_start"
        case channelID = "channel_id", endReason = "end_reason"
        case heartbeatIntervalSeconds = "heartbeat_interval_seconds", playlistURL = "master_url"
        case timeshiftWindowSeconds = "timeshift_window_seconds"
    }
}

/// `tv.session_ended` on the events socket.
nonisolated struct TVSessionEndedEvent: Decodable, Equatable, Sendable {
    let sessionID: String
    let reason: String
    private enum CodingKeys: String, CodingKey { case reason, sessionID = "session_id" }
}

/// A `tv` channel frame, reduced to what the session does with it.
nonisolated enum TVRealtimeEvent: Equatable, Sendable {
    /// The subscribe snapshot, sent on every reconnect too: anything may have
    /// changed while the client was away, whatever the revision says.
    case snapshot(lineupRevision: String?)
    case guideChanged(lineupRevision: String?)
    case collectionsChanged(lineupRevision: String?)
    case sessionEnded(TVSessionEndedEvent)
}

/// A refused request that said when to come back.
nonisolated struct TVRequestRefusal: Error, Equatable, Sendable {
    let problem: SiloProblem
    let retryAfterSeconds: Double?
}

nonisolated extension TVLiveSession.RefusalReason {
    fileprivate enum CodingKeys: String, CodingKey {
        case type, code, retryAfterSeconds = "retry_after_seconds"
    }
}
