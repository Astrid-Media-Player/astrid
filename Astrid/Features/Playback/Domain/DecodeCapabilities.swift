//
//  DecodeCapabilities.swift
//  Astrid
//

import AppKit
import Foundation
import VideoToolbox

/// What this Mac can decode, measured rather than assumed.
///
/// This is the single decoder inventory in the app. The playback request is
/// built from it, so an optimistic entry here does not fail gracefully: the
/// planner would hand out a direct-play route the player cannot open, and
/// Astrid would burn a recovery step before falling back (PLAYBACK.md §7.1).
///
/// `platform_attested` is the honest evidence tier: VideoToolbox can be
/// enumerated per codec through `VTIsHardwareDecodeSupported`, but does not
/// expose profiles or levels. Hardware entries therefore name no profile,
/// while the H.264 hardware entry states the verified level whose frame,
/// macroblock-rate and bitrate limits its tested 4K60 8-bit envelope fits.
/// The protocol reads an omitted bound as *unconstrained* (§3), so the other
/// hardware envelopes stay bounded by their dimensions, rate and bit depth.
///
/// Two decoders stand behind the entries:
///
/// - **VideoToolbox** (hardware) for H.264, HEVC, ProRes and, where the Mac
///   reports it, AV1.
/// - **AetherEngine's FFmpeg decoders** (software) for formats AVFoundation
///   cannot open or decode on its own: VP9 and AV1 through dav1d/libavcodec,
///   MPEG-2 and VC-1, and 10-bit H.264. The envelopes below mirror the official
///   Silo Apple client's validated Aether attestation, which runs the same
///   engine build (PLAYBACK.md §7.1, §16).
///
/// Software entries are sent only with the `software_video_decode_v1` feature,
/// as the protocol requires; without it the server ignores them.
nonisolated struct DecodeCapabilities: Equatable, Sendable {
    /// Hardware (VideoToolbox) video codecs, as `VTIsHardwareDecodeSupported`
    /// reports them.
    let videoCodecsHardware: [String]
    let audioCodecs: [String]
    let containers: [String]
    /// Software decoder entries (AetherEngine's FFmpeg/dav1d decoders).
    /// Empty when constructed by a test that only names hardware codecs.
    let softwareDecode: [VideoDecodeCapability]

    /// A test-shaped inventory with hardware codecs only.
    init(
        videoCodecs: [String],
        audioCodecs: [String],
        containers: [String]
    ) {
        self.videoCodecsHardware = videoCodecs
        self.audioCodecs = audioCodecs
        self.containers = containers
        self.softwareDecode = []
    }

    init(
        videoCodecsHardware: [String],
        audioCodecs: [String],
        containers: [String],
        softwareDecode: [VideoDecodeCapability]
    ) {
        self.videoCodecsHardware = videoCodecsHardware
        self.audioCodecs = audioCodecs
        self.containers = containers
        self.softwareDecode = softwareDecode
    }

    /// Measured on this machine.
    static func measure() -> DecodeCapabilities {
        DecodeCapabilities(
            videoCodecsHardware: hardwareDecodableVideoCodecs(),
            audioCodecs: audioCodecInventory,
            containers: containerInventory,
            softwareDecode: softwareDecodeEnvelopes)
    }

    /// The flat video codec claim: hardware codecs plus the software codecs
    /// the engine can decode.
    var videoCodecs: [String] {
        var seen = Set<String>()
        return (videoCodecsHardware + softwareDecode.map(\.codec)).filter { seen.insert($0).inserted }
    }

    /// Each hardware decoder's tested envelope, for `video_decode[]`.
    ///
    /// The planner grants a direct route only from an entry that admits the
    /// source (protocol §3). These bounds are the decoder classes every Mac on
    /// the minimum target ships: UHD 4K, 8- and 10-bit where the codec carries
    /// it. A decoder that VideoToolbox does not report is left out entirely, so
    /// no entry exists to be over-claimed. The envelopes keep their dimensions
    /// and rates inside the codec's attested limits: H.264's 3840×2160 at
    /// 60 fps and 120 Mbps fit level 5.2, while ProRes is bounded to its tested
    /// 4K30 envelope.
    ///
    /// Bounds rather than source-specific probing: VideoToolbox can only be
    /// asked about a stream it has a header for, and a capability document is
    /// sent before any media arrives.
    var videoDecodeEntries: [VideoDecodeCapability] {
        hardwareDecodeEntries + softwareDecode
    }

    private var hardwareDecodeEntries: [VideoDecodeCapability] {
        videoCodecsHardware.compactMap { name in
            guard let codec = VideoCodec(rawValue: name) else { return nil }
            switch codec {
            case .h264:
                // H.264 hardware decode is UHD 4K60 8-bit on the Apple silicon
                // and recent Intel Macs this targets. Those bounds fit H.264
                // level 5.2 (36,864 macroblocks/frame, 2,073,600 MB/s and
                // 150 Mbps with a two-times buffer): 3840×2160 at 60 fps is
                // 32,400 macroblocks and 1,944,000 MB/s. Silo's planner fits
                // H.264 encodes to this advertised envelope.
                return VideoDecodeCapability(
                    codec: name, decoderName: "VideoToolbox", profiles: [], levels: [52],
                    maxWidth: 3840, maxHeight: 2160, maxFrameRate: 60,
                    bitDepths: [8], maxBitrateKbps: 120_000, hardware: true)
            case .hevc:
                // HEVC is UHD 4K60 and carries 10-bit, which is what HDR needs.
                // Level stays omitted: Apple's stack cannot enumerate HEVC
                // levels and listing one would also withhold HEVC transcoding.
                return VideoDecodeCapability(
                    codec: name, decoderName: "VideoToolbox", profiles: [], levels: [],
                    maxWidth: 3840, maxHeight: 2160, maxFrameRate: 60,
                    bitDepths: [8, 10], maxBitrateKbps: 120_000, hardware: true)
            case .proRes:
                return VideoDecodeCapability(
                    codec: name, decoderName: "VideoToolbox", profiles: [], levels: [],
                    maxWidth: 3840, maxHeight: 2160, maxFrameRate: 30,
                    bitDepths: [10], maxBitrateKbps: nil, hardware: true)
            case .av1:
                // AV1 only appears when VideoToolbox reports a hardware decoder
                // (the M3/A17 families and later); those handle 4K60 10-bit.
                return VideoDecodeCapability(
                    codec: name, decoderName: "VideoToolbox", profiles: [], levels: [],
                    maxWidth: 3840, maxHeight: 2160, maxFrameRate: 60,
                    bitDepths: [8, 10], maxBitrateKbps: 120_000, hardware: true)
            default:
                // Hardware MPEG-2 and MPEG-4 entries are independent of
                // Aether's software decoders below.
                return VideoDecodeCapability(
                    codec: name, decoderName: "VideoToolbox", profiles: [], levels: [],
                    maxWidth: 1920, maxHeight: 1080, maxFrameRate: 30,
                    bitDepths: [8], maxBitrateKbps: nil, hardware: true)
            }
        }
    }

    /// The software decoder envelopes validated with AetherEngine. These
    /// extend the official Silo Apple client's Aether attestation
    /// (`AppleDecodeCapabilities.videoDecodeAttestation`) for the same engine
    /// build: profiles are enforced on software entries at `platform_attested`,
    /// while levels stay omitted (unconstrained) except where an entry's tested
    /// envelope fits a known H.264 level: the H.264 High 10 entry states level
    /// 4.0 for its 1080p30 10 Mbps envelope even though the FFmpeg stack does
    /// not enumerate levels itself.
    ///
    /// - `h264` "high 10": 10-bit H.264 that VideoToolbox does not decode in
    ///   hardware, through libavcodec.
    /// - `av1` "main": dav1d, 8- and 10-bit, when there is no hardware AV1
    ///   decoder (a hardware entry is sent alongside on AV1-capable Macs).
    /// - `vp9` "profile 0": libavcodec, 8-bit (the profile WebM typically carries).
    /// - `mpeg4` Part 2: SD AVI, including Xvid with B-frames. Silo
    ///   compares the full FFmpeg profile name, including "Profile".
    /// - `mpeg2video` "main" and `vc1` "advanced": libavcodec, the legacy
    ///   formats AetherEngine decodes in software.
    static let softwareDecodeEnvelopes: [VideoDecodeCapability] = [
        // SD 8-bit streams tested with Aether's software renderer.
        VideoDecodeCapability(
            codec: "vp8", decoderName: "libavcodec", profiles: [], levels: [],
            maxWidth: 720, maxHeight: 576, maxFrameRate: 25,
            bitDepths: [8], maxBitrateKbps: 3_000, hardware: false),
        VideoDecodeCapability(
            codec: "wmv2", decoderName: "libavcodec", profiles: [], levels: [],
            maxWidth: 720, maxHeight: 576, maxFrameRate: 25,
            bitDepths: [8], maxBitrateKbps: 3_000, hardware: false),
        VideoDecodeCapability(
            codec: "h264", decoderName: "libavcodec", profiles: ["high 10"], levels: [40],
            maxWidth: 1920, maxHeight: 1080, maxFrameRate: 30,
            bitDepths: [10], maxBitrateKbps: 10_000, hardware: false),
        VideoDecodeCapability(
            codec: "av1", decoderName: "dav1d", profiles: ["main"], levels: [],
            maxWidth: 1920, maxHeight: 1080, maxFrameRate: 30,
            bitDepths: [8, 10], maxBitrateKbps: 3_000, hardware: false),
        VideoDecodeCapability(
            codec: "vp9", decoderName: "libavcodec", profiles: ["profile 0"], levels: [],
            maxWidth: 1920, maxHeight: 1080, maxFrameRate: 30,
            bitDepths: [8], maxBitrateKbps: 3_000, hardware: false),
        VideoDecodeCapability(
            codec: "mpeg4", decoderName: "libavcodec",
            profiles: ["simple profile", "advanced simple profile"], levels: [],
            maxWidth: 720, maxHeight: 576, maxFrameRate: 30,
            bitDepths: [8], maxBitrateKbps: 4_000, hardware: false),
        VideoDecodeCapability(
            codec: "mpeg2video", decoderName: "libavcodec", profiles: ["main"], levels: [],
            maxWidth: 1920, maxHeight: 1080, maxFrameRate: 31,
            bitDepths: [8], maxBitrateKbps: 40_000, hardware: false),
        VideoDecodeCapability(
            codec: "vc1", decoderName: "libavcodec", profiles: ["advanced"], levels: [],
            maxWidth: 1920, maxHeight: 1080, maxFrameRate: 30,
            bitDepths: [8], maxBitrateKbps: 32_000, hardware: false)
    ]

    /// Whether VideoToolbox reports a hardware decoder for a codec.
    static func isHardwareDecodable(_ codec: VideoCodec) -> Bool {
        VTIsHardwareDecodeSupported(codec.codecType)
    }

    private static func hardwareDecodableVideoCodecs() -> [String] {
        VideoCodec.allCases.filter { VTIsHardwareDecodeSupported($0.codecType) }.map(\.wireName)
    }

    /// Audio codecs the player's decoders handle: AVFoundation's AudioToolbox
    /// for the container playback, and AetherEngine's FFmpeg decoders for the
    /// containers AVFoundation cannot open.
    ///
    /// Not probed: AVFoundation has no synchronous equivalent of
    /// `VTIsHardwareDecodeSupported` for audio. This list is the vocabulary
    /// Astrid validates by playing a sample of each before shipping a claim
    /// (PLAYBACK.md §9.4), not something read from the system at runtime.
    ///
    /// DTS and TrueHD are included because macOS's AudioToolbox and
    /// AetherEngine decode them, and listing them is what lets a file whose
    /// only problem is its audio track stay on direct play instead of the
    /// planner remuxing the video as well. Vorbis arrives with WebM/OGG, and
    /// the PCM variants cover the WAV/CAF tracks some movie containers carry.
    static let audioCodecInventory = [
        "aac", "ac3", "eac3", "alac", "mp3", "opus", "flac", "vorbis",
        "dts", "truehd", "mp2", "wmav2", "pcm", "pcm_s16le", "pcm_s24le"
    ]

    /// Containers the playback stack demuxes as a file.
    ///
    /// Verified on macOS 27 (arm64) against real files and ranged HTTP:
    ///
    /// - **AVFoundation** opens MP4/MOV/M4V and standalone MPEG-TS (both
    ///   188-byte `.ts` and Blu-ray 192-byte `.m2ts`): H.264 + E-AC-3 5.1
    ///   loaded and rendered a frame in every one. It has no Matroska, WebM,
    ///   AVI, FLV, WMV or Ogg demuxer — those fail with `-11828 Cannot Open`
    ///   before a track is read, whatever the codecs inside.
    /// - **AetherEngine** (FFmpeg demux + VideoToolbox, bundled for exactly
    ///   these containers) opened MKV, WebM, AVI, FLV and WMV from files and
    ///   over ranged HTTP, including H.264 + E-AC-3 5.1 MKV on the
    ///   native loopback route and the real 955 MB reference MKV.
    ///
    /// The wire names are the scanner's own tokens (`mkv` for Matroska/WebM,
    /// `mp4` for the QuickTime family, `avi`, `wmv`, `flv`, `ogg`, `ts`,
    /// `m2ts`, and `matroska`/`webm` aliases), so both the capability-level
    /// list and the `original_http` delivery list match `source.container`.
    static let nativeContainers = ["mp4", "mov", "m4v", "ts", "m2ts", "mpegts", "mts"]
    // Silo reports M4B/M4A as mp4 and Opus as ogg. Standalone audio
    // files also need their demuxer advertised alongside the audio codec.
    static let containerInventory = nativeContainers + [
        "mkv", "matroska", "webm", "avi", "wmv", "flv", "ogg", "mp3", "flac", "aac", "wav"
    ]
}

/// The video codecs Astrid may claim, with their AVFoundation identities.
nonisolated enum VideoCodec: String, CaseIterable, Sendable {
    case h264
    case hevc
    case av1
    case proRes = "prores"
    case mpeg4
    case mpeg2video

    var wireName: String { rawValue }

    var codecType: CMVideoCodecType {
        switch self {
        case .h264: kCMVideoCodecType_H264
        case .hevc: kCMVideoCodecType_HEVC
        case .av1: kCMVideoCodecType_AV1
        case .proRes: kCMVideoCodecType_AppleProRes422
        case .mpeg4: kCMVideoCodecType_MPEG4Video
        case .mpeg2video: kCMVideoCodecType_MPEG2Video
        }
    }
}
