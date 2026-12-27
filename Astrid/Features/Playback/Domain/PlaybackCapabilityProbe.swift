//
//  PlaybackCapabilityProbe.swift
//  Astrid
//

import AppKit
import Foundation

/// Builds the client half of playback negotiation: what this Mac can play, and
/// which delivery classes it is willing to use.
///
/// Pure and synchronous once its inputs are measured, so the document a start
/// request carries can be asserted in tests without a device, a server or
/// AVFoundation.
nonisolated struct PlaybackCapabilityProbe: Equatable, Sendable {
    let decoder: DecodeCapabilities
    let output: PlaybackOutput
    let appVersion: String
    let appBuild: String
    /// Whether HLS play was turned off by a user setting.
    let hlsEnabled: Bool
    /// Whether multichannel audio should be downmixed to stereo on this Mac:
    /// server-packaged routes need stereo delivered, Aether can mix locally.
    let downmixToStereo: Bool
    private let aetherAvailable: Bool
    private var managesOriginalRange = false
    private var managedRangeCodecs: [String] = []
    private(set) var mixesOriginalToStereo = false

    init(
        decoder: DecodeCapabilities,
        output: PlaybackOutput,
        appVersion: String,
        appBuild: String,
        hlsEnabled: Bool,
        downmixToStereo: Bool = false,
        aetherAvailable: Bool = false
    ) {
        self.aetherAvailable = aetherAvailable
        self.decoder = decoder
        self.output = output
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.hlsEnabled = hlsEnabled
        self.downmixToStereo = downmixToStereo
    }

    /// The probe for this machine, as the app sees it.
    ///
    /// The decoder is measured; the output is the display the player will be on;
    /// the versions come from the bundle.
    @MainActor
    static func forThisMac(screen: NSScreen? = nil) -> PlaybackCapabilityProbe {
        let decoder = DecodeCapabilities.measure()
        return PlaybackCapabilityProbe(
            decoder: decoder,
            output: PlaybackOutputProbe.measure(screen).output(decoder: decoder),
            appVersion: SiloClientIdentity.version,
            appBuild: SiloClientIdentity.build,
            hlsEnabled: true,
            downmixToStereo: PlayerDownmixStore().enabled,
            aetherAvailable: AetherPlaybackEngine.shared != nil)
    }

    /// The OS version as a server expects it: "15.8.0", not a build description.
    static var operatingSystemVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// The features Astrid supports and this server advertised.
    ///
    /// Only negotiated features are sent. A feature the server does not list
    /// would be a claim about a contract that server does not implement, and a
    /// feature Astrid cannot actually honour must not be claimed either.
    func clientFeatures(server: PlaybackCapabilities?) -> [String] {
        guard let server else {
            // A start before capabilities were read is a client bug; sending
            // the core feature is the least harmful honest answer.
            return [PlaybackCapabilities.Feature.playbackPlanV3.rawValue]
        }
        return PlaybackCapabilities.Feature.allCases
            .filter {
                server.has($0) && !Self.unhonourable.contains($0) && !Self.serverOnly.contains($0)
            }
            .map(\.rawValue)
            .sorted()
    }

    /// Prefer Silo's UTF-8 sidecars on every route. AVPlayer renditions
    /// bypass the player's delay, overlap handling and ASS renderer.
    static let unhonourable: Set<PlaybackCapabilities.Feature> = [
        .headerAuthenticatedMedia, .subripSidecar, .hlsSubtitleRenditions,
        .hlsRemuxSubtitleRenditions, .hlsSubtitleRenditionsAll, .layoutAwarePassthrough
    ]

    /// Server advertisements that belong only in delivery capabilities or
    /// `validated_claims`, never in the top-level `client_features` list.
    static let serverOnly: Set<PlaybackCapabilities.Feature> = [
        .explicitCodecLists, .codecManagedDynamicRange
    ]

    /// A direct plan may switch versions. Only attest Aether's extra
    /// decoders when all candidate files will actually be routed to it.
    func forVersions(_ versions: [PlayableVersion]) -> Self {
        if aetherAvailable, !versions.isEmpty, versions.allSatisfy({
            AetherPlaybackEngine.supports($0.container)
        }) {
            var scoped = self
            // A stereo output preference is not a two-channel decoder limit.
            scoped.mixesOriginalToStereo = downmixToStereo
            // Silo may switch files. A verified codec can only be claimed when
            // every version carrying it uses a container and executor this app
            // can present locally.
            let presentCodecs = Set(versions.compactMap {
                LocalHDRPlayback.managedRangeCodec(for: $0.codecVideo)
            })
            let verifiedCodecs = output.display?.hdrEvidence == .exact
                ? LocalHDRPlayback.managedRangeCodecs.filter { codec in
                    guard presentCodecs.contains(codec),
                          decoder.videoDecodeEntries.contains(where: {
                              $0.hardware && LocalHDRPlayback.managedRangeCodec(for: $0.codec) == codec
                                  && $0.bitDepths.contains(10)
                          }) else { return false }
                    return versions.allSatisfy { version in
                        LocalHDRPlayback.managedRangeCodec(for: version.codecVideo) != codec
                            || LocalHDRPlayback.supports(
                                container: version.container, codec: version.codecVideo)
                    }
                }
                : []
            scoped.managedRangeCodecs = verifiedCodecs.sorted()
            // The generic claim covers every codec the delivery advertises, so
            // an older server only gets it when every version is verified.
            scoped.managesOriginalRange = !verifiedCodecs.isEmpty && versions.allSatisfy { version in
                guard let codec = LocalHDRPlayback.managedRangeCodec(for: version.codecVideo),
                      verifiedCodecs.contains(codec) else { return false }
                return LocalHDRPlayback.supports(container: version.container, codec: version.codecVideo)
            }
            return scoped
        }
        let native = DecodeCapabilities(videoCodecs: decoder.videoCodecsHardware,
            audioCodecs: decoder.audioCodecs.filter { !["dts", "truehd", "vorbis", "mp2", "wmav2"].contains($0) },
            containers: aetherAvailable ? decoder.containers : decoder.containers.filter {
                DecodeCapabilities.nativeContainers.contains($0)
            })
        return Self(decoder: native, output: output, appVersion: appVersion, appBuild: appBuild,
                    hlsEnabled: hlsEnabled, downmixToStereo: downmixToStereo)
    }

    /// `deliveries.hls.features`: capabilities the *client* sends rather than
    /// features the server advertises (protocol §2.1, "Sent by the client in
    /// `deliveries.hls.features` rather than `client_features`").
    ///
    /// - `hls_transport_marker_v1`: the player follows playlist URIs as given,
    ///   which is what makes a superseded transport fail cleanly instead of
    ///   driving a generation a replan replaced (§6).
    ///
    /// `hls_variable_substitution_v1` is deliberately omitted. AVPlayer resolves
    /// `EXT-X-DEFINE`, but when it refuses the media Aether reads the playlist
    /// with its own parser, which does not, and every segment answers 401.
    ///
    /// `hls_copy_mpegts_v1` is deliberately omitted: it makes a copy remux
    /// package H.264/HEVC as MPEG-TS, which is a claim that AVPlayer handles
    /// that packaging for this source. That belongs to the §9.4 matrix.
    static let hlsDeliveryFeatures = [
        PlaybackCapabilities.HLSDeliveryFeature.transportMarker.rawValue
    ]

    /// The full `client_playback_context`.
    func context(server: PlaybackCapabilities?) -> ClientPlaybackContext {
        ClientPlaybackContext(
            formFactor: "desktop",
            appVersion: appVersion,
            appBuild: appBuild,
            devicePlatform: "macOS",
            // The process's own description is "Version 27.2.1 (Build 26B131)",
            // which says nothing a server can use reliably and can exceed the
            // contract's bound. The marketing version is what belongs there.
            deviceOSVersion: Self.operatingSystemVersion,
            output: OutputContext(hdrDetails: output.hdrDetails, sinkType: "local", display: output.display),
            deliveries: deliveries(server: server))
    }

    /// The three delivery classes, each saying what this client can execute in it.
    func deliveries(server: PlaybackCapabilities?) -> [String: DeliveryCapability] {
        var originalClaims = ["client_selected_audio_track_v1"]
        var baseLayers: [Int] = []
        if server?.has(.codecManagedDynamicRange) == true {
            originalClaims.append(contentsOf: managedRangeCodecs.compactMap {
                LocalHDRPlayback.managedRangeClaim(for: $0)
            })
        } else if managesOriginalRange {
            originalClaims.append("client_managed_dynamic_range_v1")
        }
        if managesOriginalRange {
            if server?.features.contains("dv8_base_layer_compatibility_ids_v1") == true {
                originalClaims.append("client_dv8_base_layer_fallback_v1")
                baseLayers = LocalHDRPlayback.compatibilityIDs
            }
        }
        let explicitCodecLists = server?.has(.explicitCodecLists) == true
            ? [PlaybackCapabilities.Feature.explicitCodecLists.rawValue] : []
        return [
            // The source file byte for byte. Preferred: no server work at all.
            //
            // `client_selected_audio_track_v1` says the client maps the plan's
            // chosen audio ordinal onto AVPlayer's own audible selection, so
            // changing audio on a direct plan does not force the server to
            // remux the file.
            "original_http": delivery(
                enabled: true, containers: decoder.containers,
                subtitles: subtitles(native: true, server: server), features: explicitCodecLists,
                validatedClaims: originalClaims, baseLayers: baseLayers, localStereo: mixesOriginalToStereo),

            // Disabled: AVFoundation cannot open a progressive remux.
            //
            // The server streams it as one forward-only chunked response with no
            // range support, and AVPlayer rejects exactly that shape — it answers
            // "Operation Stopped" (-12939) before the first frame, for any
            // container. HLS of the same bytes plays. Declaring the class
            // supported made the planner prefer it for a container it can copy,
            // which is how an MKV whose video and audio were only repackaged
            // failed to load at all.
            "progressive": delivery(
                enabled: false, containers: decoder.containers,
                subtitles: subtitles(native: false), features: explicitCodecLists),

            // AVPlayer's strongest asset. Codec vocabulary stays the decoder's:
            // server-packaged HLS is not a different player.
            "hls": delivery(
                enabled: hlsEnabled, containers: ["hls"],
                subtitles: subtitles(native: false),
                features: Self.hlsDeliveryFeatures + explicitCodecLists, hls: true,
                channelLimits: server?.has(.codecChannelCeilings) == true)
        ]
    }

    /// One delivery class, with every member the server requires filled.
    private func delivery(
        enabled: Bool,
        containers: [String],
        subtitles: SubtitleCapabilities,
        features: [String],
        validatedClaims: [String] = [], baseLayers: [Int] = [],
        localStereo: Bool = false, hls: Bool = false, channelLimits: Bool = false
    ) -> DeliveryCapability {
        let audio = hls ? decoder.audioCodecs.filter { ["aac", "ac3", "eac3", "mp3"].contains($0) } : decoder.audioCodecs
        let limits = ["aac": 8, "ac3": 6, "eac3": 8, "mp3": 2].filter { audio.contains($0.key) }
        return DeliveryCapability(
            enabled: enabled,
            supportedOnDevice: true,
            containers: containers,
            videoCodecs: hls ? decoder.videoCodecsHardware.filter { ["h264", "hevc"].contains($0) } : decoder.videoCodecs,
            audioDecodeCodecs: audio,
            // Passthrough needs `exact` evidence, which Astrid does not claim, so
            // listing codecs here would promise something the server must ignore.
            audioPassthroughCodecs: [],
            subtitles: subtitles,
            features: features,
            // Astrid opens media URLs directly and adds no header, so there is
            // nothing to refresh mid-stream (§3.3).
            authHeaderRefresh: false,
            validatedClaims: validatedClaims,
            transformations: [],
            dv8BaseLayers: baseLayers,
            maxChannels: downmixToStereo && !localStereo ? 2 : nil,
            maxChannelsByCodec: channelLimits && !downmixToStereo ? limits : [:])
    }

    /// `client_capabilities`.
    func capabilities(server: PlaybackCapabilities?) -> ClientCapabilities {
        ClientCapabilities(
            // VideoToolbox is a platform-backed stack that enumerates codecs but
            // not profiles; entries state only verified bounds (§3).
            videoEvidence: .platformAttested,
            audioEvidence: .platformAttested,
            codecsVideo: decoder.videoCodecs,
            codecsVideoHardware: decoder.videoCodecsHardware,
            codecsAudio: decoder.audioCodecs,
            containers: decoder.containers,
            maxResolution: nil,
            // Native HDR output remains independent of local tone mapping.
            hdr: output.hdrDetails?.hdr10 ?? false,
            hdrDetails: output.hdrDetails,
            // Without these the strict tier grants no direct route at all, and
            // every plan is adapted as "evidence insufficient" (§7.1).
            videoDecode: decoder.videoDecodeEntries)
    }

    /// Subtitle support per delivery class (§7.4, G2).
    ///
    /// Native embedded selection only exists on `original_http`, so the other
    /// classes declare no `native_embedded`. Astrid draws embedded PGS from SUP
    /// on every route. External bitmap files remain unsupported.
    private func subtitles(native: Bool, server: PlaybackCapabilities? = nil) -> SubtitleCapabilities {
        let embedded = native && aetherAvailable && server?.has(.embeddedSubtitles) == true
        return SubtitleCapabilities(
            sidecarText: true,
            embeddedText: native,
            assStyling: true,
            embeddedBitmap: true,
            sidecarBitmap: false,
            fontAttachments: true,
            nativeContainers: embedded ? decoder.containers.filter {
                ["mkv", "matroska", "mp4", "mov", "m4v"].contains($0)
            } : [])
    }
}
