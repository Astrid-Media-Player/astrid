//
//  PlaybackPlan+Route.swift
//  Astrid
//

import Foundation

nonisolated extension PlaybackPlan {
    var requiresRenditionSelection: Bool {
        delivery.isHLS && (subtitle.hlsRendition != nil || subtitle.inventory.contains { $0.hlsRendition != nil })
    }

    /// Whether the plan is genuinely playing the original file, remixing it
    /// into another container without re-encoding, or having the server encode.
    /// The server owns the decision; this is a reading of it for the UI and log.
    var playbackMode: PlaybackMode {
        switch delivery {
        case .originalHTTP: .direct
        case .remuxHLS, .remuxProgressive: .remux
        case .transcodeHLS: .transcode
        case .unrecognised: .unknown
        }
    }

    /// Whether the plan starts mid-file and therefore begins at a keyframe
    /// before the requested position (`player_start_seconds` is how far in to
    /// skip).
    var startsMidFile: Bool { timeline.streamOriginSeconds > 0 }

    /// A stable equality for "is this the same transport already loaded?".
    ///
    /// Follows Silo's own rule (`keepsOriginalStream` in the web client): the
    /// media addresses are compared by *path*, not as strings. A direct
    /// stream's URL carries a freshly signed credential in its query (`st`),
    /// and the server signs a new one into every plan it answers — including
    /// a plan that streams exactly what is already playing. Comparing whole
    /// URLs therefore called every replan a new transport and made the player
    /// reopen the media for a subtitle change or a display refresh, stopping
    /// the picture while the same stream loaded again.
    ///
    /// For an HLS transport the `silo_transport` marker names the transport
    /// generation (§6): a replan that reuses the running transport returns
    /// the same marker, and one that starts a new transport a new marker.
    /// Every other fact the stream is built from must match too.
    func keepsTransport(from other: PlaybackPlan) -> Bool {
        guard sessionID == other.sessionID,
              delivery == other.delivery,
              effectiveMediaFileID == other.effectiveMediaFileID,
              stream.protocolName == other.stream.protocolName,
              stream.container == other.stream.container,
              stream.mimeType == other.stream.mimeType,
              stream.headerRefresh == other.stream.headerRefresh,
              stream.headers == other.stream.headers,
              timeline.streamOriginSeconds == other.timeline.streamOriginSeconds,
              timeline.timelineOffsetSeconds == other.timeline.timelineOffsetSeconds,
              timeline.canSeekAnywhere == other.timeline.canSeekAnywhere,
              (delivery == .originalHTTP || (effectiveRecipe == other.effectiveRecipe
                  && selectedTracks.audio == other.selectedTracks.audio))
        else { return false }
        // A burned-in subtitle lives in the video stream: only a new
        // transport carries it.
        if subtitle.mode == .burnIn || other.subtitle.mode == .burnIn { return false }
        guard Self.transportPath(stream.url) == Self.transportPath(other.stream.url) else { return false }
        // An HLS URL's transport marker distinguishes the transports of one
        // session that share the same playlist path.
        if delivery.isHLS {
            guard requiresRenditionSelection == other.requiresRenditionSelection else { return false }
            let marker = Self.queryValue(stream.url, name: "silo_transport")
            let otherMarker = Self.queryValue(other.stream.url, name: "silo_transport")
            // A marker on only one side, or two different markers, is a
            // different transport; two unmarked URLs compare by path alone.
            if marker != otherMarker { return false }
        }
        return true
    }

    /// The address without its query or its signed token. A replan can answer
    /// the same transport with a new token, and an HLS one is in the path:
    /// `/playback/transcode/{session_id}/st/{st}/master.m3u8` (§4.2).
    static func transportPath(_ url: String) -> String {
        let path = url.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        var segments = path.split(separator: "/", omittingEmptySubsequences: false)
        let marker = segments.count - 3
        if marker >= 2, segments[marker - 2] == "transcode", segments[marker] == "st",
           segments[marker + 2] == "master.m3u8" {
            segments.removeSubrange(marker...marker + 1)
        }
        return segments.joined(separator: "/")
    }

    /// One query parameter's value, if present.
    static func queryValue(_ url: String, name: String) -> String? {
        guard let query = url.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).dropFirst().first else {
            return nil
        }
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.first.map(String.init) == name else { continue }
            return parts.count > 1 ? String(parts[1]) : ""
        }
        return nil
    }
}

/// How the server chose to deliver the media (protocol §4).
nonisolated enum PlaybackMode: String, Equatable, Sendable {
    /// The original file, byte for byte (`original_http`).
    case direct
    /// Repackaged without re-encoding (`server_remux_hls` / `_progressive`).
    case remux
    /// Re-encoded on the server (`server_transcode_hls`).
    case transcode
    /// A delivery this build does not know.
    case unknown

    var label: String {
        switch self {
        case .direct: L10n.string("Direct Play")
        case .remux: L10n.string("Remux")
        case .transcode: L10n.string("Server transcode")
        case .unknown: L10n.string("Unknown route")
        }
    }
}

/// The wire name some servers publish for the playback decision, separate from
/// the delivery class (`effective_play_method` / `output_protocol`).
nonisolated struct PlaybackMethod: Equatable, Sendable {
    let effective: String?
    let outputContainer: String?
    let outputProtocol: String?
}
