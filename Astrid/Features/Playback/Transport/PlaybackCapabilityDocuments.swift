//
//  PlaybackCapabilityDocuments.swift
//  Astrid
//

import Foundation

// The documents a start and a replan carry: what this Mac can play, and the
// device and output the plan is being made for. Every member the server
// requires is filled, because its API layer validates against its own structs
// and is stricter than the published JSON Schema (see PlaybackRequests).

// MARK: - Capability documents

/// What the Mac can play, declared with an evidence tier (§3).
///
/// Astrid declares `platform_attested`: VideoToolbox is a platform-backed
/// decoder stack that can be enumerated per codec but does not expose
/// profiles or levels. An omitted bound inside an entry means *unconstrained*,
/// so entries are populated deliberately rather than left open.
nonisolated struct ClientCapabilities: Equatable, Sendable {
    let videoEvidence: EvidenceTier
    let audioEvidence: EvidenceTier
    let codecsVideo: [String]
    let codecsVideoHardware: [String]
    let codecsAudio: [String]
    let containers: [String]
    let maxResolution: String?
    /// Required by the server. False is the honest answer while Astrid makes no
    /// verified HDR format claim (§7.1).
    let hdr: Bool
    let hdrDetails: HDRDetails?
    /// The bounds of each hardware decoder.
    ///
    /// A strict evidence tier grants nothing from the flat codec lists alone: the
    /// planner walks this array and requires an entry that admits the source.
    /// Without it every plan is adapted, and the degradation reads
    /// `evidence_insufficient_for_direct` — "the app could not confirm the device
    /// decodes this video" (protocol §3, and `videoEligibleV3`).
    let videoDecode: [VideoDecodeCapability]

    func encoded() -> [String: Any] {
        var body: [String: Any] = [
            "video_evidence": videoEvidence.rawValue,
            "audio_evidence": audioEvidence.rawValue,
            "codecs_video": codecsVideo,
            "codecs_video_hardware": codecsVideoHardware,
            "codecs_audio": codecsAudio,
            "containers": containers,
            "hdr": hdr
        ]
        if let maxResolution { body["max_resolution"] = maxResolution }
        if let hdrDetails { body["hdr_details"] = hdrDetails.encoded() }
        if !videoDecode.isEmpty { body["video_decode"] = videoDecode.map { $0.encoded() } }
        return body
    }
}

/// One hardware decoder's tested envelope.
///
/// Omitting a bound means *unconstrained*, not *unknown* (protocol §3), so every
/// bound here is a real claim and is populated deliberately. At
/// `platform_attested` the server skips profile and level for a hardware entry —
/// VideoToolbox cannot enumerate them — and applies the rest.
nonisolated struct VideoDecodeCapability: Equatable, Sendable {
    let codec: String
    /// The decoder's own name: `VideoToolbox` for hardware entries,
    /// `libavcodec` or `dav1d` for the software ones. Diagnostics only.
    let decoderName: String?
    /// Profiles the decoder is attested for. Empty means unconstrained; on a
    /// hardware entry at `platform_attested` the server skips profile matching,
    /// while a software entry's profiles are enforced (protocol §3).
    let profiles: [String]
    /// Levels the decoder accepts. Empty means unconstrained (unlisted); the
    /// server reads an empty list as *not bounded*, exactly as an omitted one.
    let levels: [Int]
    /// The largest frame this decoder handles, and the rate it sustains there.
    let maxWidth: Int
    let maxHeight: Int
    let maxFrameRate: Double
    /// The bit depths the decoder accepts. Exact equality: a decoder that handles
    /// 8- and 10-bit lists both.
    let bitDepths: [Int]
    /// A ceiling on the source's bitrate, when the decoder has one worth stating.
    let maxBitrateKbps: Int?
    let hardware: Bool

    func encoded() -> [String: Any] {
        var body: [String: Any] = [
            "codec": codec,
            "profiles": profiles,
            "bit_depths": bitDepths,
            "max_width": maxWidth,
            "max_height": maxHeight,
            "max_frame_rate": maxFrameRate,
            "hardware": hardware
        ]
        if let decoderName { body["decoder_name"] = decoderName }
        if !levels.isEmpty { body["levels"] = levels }
        if let maxBitrateKbps { body["max_bitrate_kbps"] = maxBitrateKbps }
        return body
    }
}

nonisolated enum EvidenceTier: String, Sendable {
    case exact
    case platformAttested = "platform_attested"
    case declared
}

nonisolated struct HDRDetails: Equatable, Sendable {
    let hdr10: Bool
    let hlg: Bool

    /// Every non-`omitempty` member of the contract's `HDRCapabilitiesV3` is
    /// sent, even when false or empty: the server's request validation
    /// requires `hdr10_plus` and `dolby_vision_profiles` to be present
    /// whenever `hdr_details` (or a display's `hdr_types`) is. Omitting them
    /// made a replan that re-measured the output — a display change, for
    /// instance entering full screen — fail validation with 422.
    func encoded() -> [String: Any] {
        [
            "hdr10": hdr10,
            "hdr10_plus": false,
            "hlg": hlg,
            "dolby_vision_profiles": [Int]()
        ]
    }
}

/// The device and output the plan is being made for.
nonisolated struct ClientPlaybackContext: Equatable, Sendable {
    let formFactor: String?
    let appVersion: String?
    let appBuild: String?
    let devicePlatform: String?
    let deviceOSVersion: String?
    let output: OutputContext?
    /// Keyed by delivery class: `original_http`, `progressive`, `hls`.
    let deliveries: [String: DeliveryCapability]

    func encoded() -> [String: Any] {
        var body: [String: Any] = ["protocol_version": 3]
        if let formFactor { body["form_factor"] = formFactor }
        if let appVersion { body["app_version"] = appVersion }
        if let appBuild { body["app_build"] = appBuild }
        var device: [String: Any] = [:]
        if let devicePlatform { device["platform"] = devicePlatform }
        if let deviceOSVersion { device["os_version"] = deviceOSVersion }
        if !device.isEmpty { body["device"] = device }
        if let output { body["output"] = output.encoded() }
        if !deliveries.isEmpty {
            body["deliveries"] = deliveries.reduce(into: [String: Any]()) { result, entry in
                result[entry.key] = entry.value.encoded()
            }
        }
        return body
    }
}

nonisolated struct OutputContext: Equatable, Sendable {
    /// Native-output authority: decoder ∩ display (§3).
    let hdrDetails: HDRDetails?
    let sinkType: String?
    /// Raw active-display facts with their evidence tier. When present, the
    /// server never falls back from a missing `hdr_details` to the device's.
    let display: DisplayEvidence?

    func encoded() -> [String: Any] {
        var body: [String: Any] = [:]
        if let hdrDetails { body["hdr_details"] = hdrDetails.encoded() }
        if let sinkType { body["sink_type"] = sinkType }
        if let display { body["display"] = display.encoded() }
        return body
    }
}

/// One delivery class the client can execute.
///
/// Every member except the optional ones the contract marks `omitempty` is
/// required by the server, whether or not the published JSON Schema says so: the
/// API layer validates the request against its own Go struct, which is
/// stricter. Sending a partially filled class is a `422` naming each absent
/// member.
nonisolated struct DeliveryCapability: Equatable, Sendable {
    /// The client is willing to use this class right now.
    let enabled: Bool
    /// The platform has a player for it at all. Both must be true.
    let supportedOnDevice: Bool
    let containers: [String]
    let videoCodecs: [String]
    let audioDecodeCodecs: [String]
    /// Bitstream-out candidates. Only honoured under the `exact` tier, so this
    /// is empty for a `platform_attested` client.
    let audioPassthroughCodecs: [String]
    let subtitles: SubtitleCapabilities
    let features: [String]
    /// Whether the client can re-fetch stream auth headers without restarting.
    let authHeaderRefresh: Bool
    let validatedClaims: [String]
    let transformations: [Transformation]
    /// A ceiling on the audio channel count this device wants, when a
    /// Mac-local preference narrows it (downmix to stereo sends `2`). Omitted
    /// when the device accepts whatever the source carries.
    let maxChannels: Int?
    let maxChannelsByCodec: [String: Int]
    let dv8BaseLayers: [Int]

    init(
        enabled: Bool,
        supportedOnDevice: Bool,
        containers: [String],
        videoCodecs: [String],
        audioDecodeCodecs: [String],
        audioPassthroughCodecs: [String],
        subtitles: SubtitleCapabilities,
        features: [String],
        authHeaderRefresh: Bool,
        validatedClaims: [String],
        transformations: [Transformation],
        dv8BaseLayers: [Int] = [],
        maxChannels: Int? = nil,
        maxChannelsByCodec: [String: Int] = [:]
    ) {
        self.enabled = enabled
        self.supportedOnDevice = supportedOnDevice
        self.containers = containers
        self.videoCodecs = videoCodecs
        self.audioDecodeCodecs = audioDecodeCodecs
        self.audioPassthroughCodecs = audioPassthroughCodecs
        self.subtitles = subtitles
        self.features = features
        self.authHeaderRefresh = authHeaderRefresh
        self.validatedClaims = validatedClaims
        self.transformations = transformations
        self.dv8BaseLayers = dv8BaseLayers
        self.maxChannels = maxChannels
        self.maxChannelsByCodec = maxChannelsByCodec
    }

    func encoded() -> [String: Any] {
        var body: [String: Any] = [
            "enabled": enabled,
            "supported_on_device": supportedOnDevice,
            "containers": containers,
            "video_codecs": videoCodecs,
            "audio_decode_codecs": audioDecodeCodecs,
            "audio_passthrough_codecs": audioPassthroughCodecs,
            "subtitles": subtitles.encoded(),
            "features": features,
            "auth_header_refresh": authHeaderRefresh,
            "validated_claims": validatedClaims,
            "transformations": transformations.map { $0.encoded() }
        ]
        if !dv8BaseLayers.isEmpty { body["dv8_base_layer_compatibility_ids"] = dv8BaseLayers }
        if !maxChannelsByCodec.isEmpty { body["max_channels_by_codec"] = maxChannelsByCodec }
        if let maxChannels { body["max_channels"] = maxChannels }
        return body
    }
}

/// A client-executed transformation. None are offered today; the field is still
/// required, so an empty list is what an honest client sends.
nonisolated struct Transformation: Equatable, Sendable {
    let name: String
    let executor: String
    let recipeVersion: String
    let validatedClaims: [String]

    func encoded() -> [String: Any] {
        [
            "name": name,
            "executor": executor,
            "recipe_version": recipeVersion,
            "validated_claims": validatedClaims
        ]
    }
}

/// What a delivery class can show, by subtitle form.
///
/// All six flags are required by the server. Astrid claims text it renders
/// itself and refuses styling it cannot honour (§7.4, G2).
nonisolated struct SubtitleCapabilities: Equatable, Sendable {
    let sidecarText: Bool
    let embeddedText: Bool
    let assStyling: Bool
    let embeddedBitmap: Bool
    let sidecarBitmap: Bool
    let fontAttachments: Bool

    var nativeContainers: [String] = []

    func encoded() -> [String: Any] {
        var result: [String: Any] = [
            "sidecar_text": sidecarText,
            "embedded_text": embeddedText,
            "ass_styling": assStyling,
            "embedded_bitmap": embeddedBitmap,
            "sidecar_bitmap": sidecarBitmap,
            "font_attachments": fontAttachments
        ]
        if !nativeContainers.isEmpty {
            result["native_embedded"] = nativeContainers.map { container -> [String: Any] in
                let codecs = ["mkv", "matroska"].contains(container)
                    ? ["subrip", "webvtt", "hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle"]
                    : ["mov_text"]
                return ["container": container, "codecs": codecs,
                        "track_identity": "ffmpeg_stream_index",
                        "ass_styling": false, "font_attachments": false]
            }
        }
        return result
    }
}
