//
//  PlaybackCapabilities.swift
//  Astrid
//

import Foundation

/// What the connected server can do for playback, from
/// `GET /api/v2/playback/capabilities` (playback-api.md, "Capabilities").
///
/// Read once per installation and cached; a different `installation_id` in a
/// mutation body is `409 installation_changed` and means the cache is stale.
nonisolated struct PlaybackCapabilities: Equatable, Sendable {
    /// The server instance UUID. Every mutation body carries it.
    let installationID: String
    /// A digest of the rest, usable as an ETag-style validator.
    let revision: String?
    /// `available`, or `not_configured` when the server has no playback wired.
    ///
    /// Only the v2 envelope carries `state`; the protocol-v3 capability document
    /// expresses the same fact as `enabled: true`. Both are optional here so one
    /// decoder serves either shape.
    let state: String?
    let isAllowed: Bool
    /// `[3]` when the server speaks the protocol this document targets.
    let protocolVersions: [Int]
    let features: Set<String>
    /// The server-side delivery values it can produce.
    let deliveries: Set<String>
    /// `connection_speed_v1`: the speed probe on the path this client's media
    /// takes (a URL, possibly with a `media_path` query).
    let bandwidthProbeURL: String?
    /// The rate a quick test has to prove: the highest bitrate the server
    /// would plan for this viewer plus 25%. Absent when there is no target.
    let bandwidthProbeTargetKbps: Int?
    /// `false` when the administrator turned automatic tests off.
    let bandwidthProbeAutomatic: Bool
    /// How long a speed reading stays current, in seconds.
    let bandwidthProbeMaxAgeSeconds: Int?

    init(
        installationID: String,
        revision: String?,
        state: String?,
        isAllowed: Bool,
        protocolVersions: [Int],
        features: Set<String>,
        deliveries: Set<String>,
        bandwidthProbeURL: String? = nil,
        bandwidthProbeTargetKbps: Int? = nil,
        bandwidthProbeAutomatic: Bool = true,
        bandwidthProbeMaxAgeSeconds: Int? = nil
    ) {
        self.installationID = installationID
        self.revision = revision
        self.state = state
        self.isAllowed = isAllowed
        self.protocolVersions = protocolVersions
        self.features = features
        self.deliveries = deliveries
        self.bandwidthProbeURL = bandwidthProbeURL
        self.bandwidthProbeTargetKbps = bandwidthProbeTargetKbps
        self.bandwidthProbeAutomatic = bandwidthProbeAutomatic
        self.bandwidthProbeMaxAgeSeconds = bandwidthProbeMaxAgeSeconds
    }

    var supportsProtocolV3: Bool { protocolVersions.contains(3) }
    /// The protocol-v3 document can omit state. When supplied, only an
    /// explicit available state permits playback.
    var isAvailable: Bool { isAllowed && (state == nil || state == "available") }

    func has(_ feature: PlaybackCapabilities.Feature) -> Bool {
        features.contains(feature.rawValue)
    }
}

nonisolated extension PlaybackCapabilities {
    /// The protocol-v3 feature strings Astrid negotiates on.
    ///
    /// Only the ones this subsystem acts on are listed. Values are the exact
    /// wire strings from playback-protocol-v3.md §2.1.
    enum Feature: String, Sendable, CaseIterable {
        /// The three plan endpoints exist and behave as specified.
        case playbackPlanV3 = "playback_plan_v3"
        /// Media URLs carry no credential; every request authenticates with the
        /// normal Authorization header.
        case headerAuthenticatedMedia = "header_authenticated_media_v1"
        /// The `seek_reanchor` replan operation is available.
        case seekReanchor = "seek_reanchor_v1"
        /// The `output_change` intent replan is available.
        case outputChange = "output_change_v1"
        /// The server honours `output.display` and its evidence tier.
        case outputDisplayEvidence = "output_display_evidence_v1"
        /// Exact native embedded subtitle selection on `original_http`.
        case embeddedSubtitles = "embedded_subtitles_v1"
        /// `source.duration_seconds` is populated when known, so its absence
        /// means "unknown" rather than "unsupported".
        case planSourceDuration = "plan_source_duration_v1"
        /// The buffering fields on start and replan are accepted.
        case bufferingQuality = "buffering_quality_v1"
        /// `POST /route-events` accepts the `plan_summary` event.
        case planSummary = "playback_plan_summary_v1"
        /// `GET /playback/connection` and the speed-probe endpoints exist.
        case connectionSpeed = "connection_speed_v1"
        /// `plan_summary` may clear a first-strike learned limit with
        /// `clean_played_ms` and `headroom_kbps`.
        case connectionRecovery = "connection_recovery_v1"
        /// The plan names the delivered `available_qualities` entry.
        case activeQuality = "plan_active_quality_v1"
        /// A transcode's embedded text subtitle arrives as an HLS rendition.
        case hlsSubtitleRenditions = "hls_subtitle_renditions_v1"
        /// A copy remux's embedded text subtitle arrives as an HLS rendition.
        case hlsRemuxSubtitleRenditions = "hls_remux_subtitle_renditions_v1"
        /// Every embedded text track becomes its own on-demand rendition.
        case hlsSubtitleRenditionsAll = "hls_subtitle_renditions_all_v1"
        /// A direct plan's audio selection is applied by the client, so
        /// changing audio does not by itself remux the file.
        case clientSelectedAudioTrack = "client_selected_audio_track_v1"
        /// Route diagnostics accepted by `POST /playback/route-events`.
        case playbackRouteDiagnostics = "playback_route_diagnostics"
        /// The server honours a native entry's `limitations`.
        case nativeEmbeddedLimitations = "native_embedded_limitations_v1"
        /// The server tells a paused-too-long end apart from an administrator's.
        case pausedTimeout = "paused_timeout_v1"
        /// The client can be told mid-session that its plan was withdrawn.
        case planInvalidated = "plan_invalidated_v1"
        /// External and downloaded SRT arrive as the original `.srt`.
        case subripSidecar = "subrip_sidecar_v1"
        /// Audio passthrough is decided from channel layouts.
        case layoutAwarePassthrough = "layout_aware_passthrough"
        /// Plans may carry `applied_quirks` and `runtime_corrections`.
        case deviceQuirks = "device_quirks_v1"
        /// Exact/platform-attested clients may qualify bounded software entries.
        case codecChannelCeilings = "codec_channel_ceilings_v1"
        case softwareVideoDecode = "software_video_decode_v1"
        /// A delivery's video and audio codec lists are authoritative: an
        /// empty list excludes that stream type instead of inheriting the
        /// device-wide list.
        case explicitCodecLists = "explicit_codec_lists_v1"
        /// The server accepts codec-scoped
        /// `client_managed_dynamic_range_<codec>_v1` claims on `original_http`.
        case codecManagedDynamicRange = "codec_managed_dynamic_range_v1"
        /// The server opens the right part of a split movie or episode and
        /// saves one position for the whole title.
        case multipartItemTimeline = "multipart_item_timeline_v1"
        /// A start can insist on the file it names.
        case fixedMediaFile = "fixed_media_file_v1"
    }

    /// Delivery feature carried inside `deliveries.hls.features`, not
    /// `client_features` (protocol §2.1).
    enum HLSDeliveryFeature: String, Sendable {
        /// A copy of H.264 or HEVC may be packaged as MPEG-TS segments.
        case copyMPEGTS = "hls_copy_mpegts_v1"
        /// HLS URLs carry `silo_transport` to tell superseded transports apart.
        case transportMarker = "hls_transport_marker_v1"
    }

    /// The `deliveries` values the server reports, which name what it can
    /// produce rather than what the client can play.
    enum ServerDelivery: String, Sendable {
        case originalHTTP = "original_http"
        case remuxProgressive = "server_remux_progressive"
        case remuxHLS = "server_remux_hls"
        case transcodeHLS = "server_transcode_hls"
    }

    func canDeliver(_ delivery: ServerDelivery) -> Bool {
        deliveries.contains(delivery.rawValue)
    }
}
