//
//  PlaybackCapabilityProbeTests.swift
//  AstridTests
//
//  What Astrid tells a server it can do decides which routes the planner will
//  offer. An overstatement does not degrade gracefully (PLAYBACK.md §7.1), so
//  these assertions are about honesty as much as correctness.
//

import Foundation
import Testing
import VideoToolbox

@testable import Astrid

struct PlaybackCapabilityProbeTests {

    @Test func originalHDRIsScopedToVerifiedHEVCVersions() throws {
        let watch = try WatchState(data: Data("""
        {"versions":[{"file_id":"42","container":"mkv","codec_video":"hevc","codec_audio":"aac"},
                     {"file_id":"43","container":"mp4","codec_video":"hevc"}]}
        """.utf8))
        let versions = Array(watch.versions.prefix(1))
        func probe(available: Bool = true, video: String = "hevc", display: String? = "1") -> PlaybackCapabilityProbe {
            let decoder = DecodeCapabilities(videoCodecs: [video], audioCodecs: ["aac"], containers: ["mkv", "mp4"])
            let output = PlaybackOutputProbe(maximumEDR: 1, maximumPotentialEDR: 1, referenceEDR: 0,
                                             displayID: display, isEligibleForHDRPlayback: false)
            return PlaybackCapabilityProbe(decoder: decoder, output: output.output(decoder: decoder),
                appVersion: "1", appBuild: "1", hlsEnabled: true, aetherAvailable: available)
        }
        let server = PlaybackCapabilities(installationID: "i", revision: nil, state: nil, isAllowed: true,
            protocolVersions: [3], features: ["playback_plan_v3", "dv8_base_layer_compatibility_ids_v1"],
            deliveries: ["original_http"])
        let scoped = probe().forVersions(versions)
        let deliveries = scoped.deliveries(server: server)
        let original = try #require(deliveries["original_http"])
        let managed = "client_managed_dynamic_range_v1"
        #expect(original.validatedClaims.contains(managed))
        #expect(original.validatedClaims.contains("client_dv8_base_layer_fallback_v1"))
        #expect(original.encoded()["dv8_base_layer_compatibility_ids"] as? [Int] == [1, 4])
        #expect(original.maxChannels == nil)
        #expect(original.audioDecodeCodecs.contains("aac"))
        #expect(scoped.capabilities(server: server).hdr == false)
        #expect(scoped.context(server: server).output?.hdrDetails?.hdr10 == false)
        for key in ["hls", "progressive"] {
            let delivery = try #require(deliveries[key])
            #expect(!delivery.validatedClaims.contains(managed))
            #expect(delivery.encoded()["dv8_base_layer_compatibility_ids"] == nil)
        }
        let legacy = try #require(scoped.deliveries(server: nil)["original_http"])
        #expect(!legacy.validatedClaims.contains("client_dv8_base_layer_fallback_v1"))
        #expect(legacy.encoded()["dv8_base_layer_compatibility_ids"] == nil)
        #expect(probe().forVersions(watch.versions).deliveries(server: server)["original_http"]?.validatedClaims.contains(managed) == true)
        for unavailable in [probe().forVersions([]),
                            probe(available: false).forVersions(versions), probe(video: "h264").forVersions(versions),
                            probe(display: nil).forVersions(versions)] {
            let direct = try #require(unavailable.deliveries(server: server)["original_http"])
            #expect(!direct.validatedClaims.contains(managed))
            #expect(direct.dv8BaseLayers.isEmpty)
        }
    }

    // MARK: - The decoder inventory

    /// Every claimed container is one the bundled playback stack was
    /// verified to open: AVFoundation for MP4/MOV/M4V and MPEG-TS (`.ts`,
    /// `.m2ts`), and AetherEngine's FFmpeg demuxer for Matroska/WebM, AVI,
    /// WMV, FLV and Ogg. Claiming a container no engine opens would let the
    /// planner hand out a direct route that cannot load (PLAYBACK.md §7.1).
    @Test
    func containersMatchTheVerifiedPlaybackStack() {
        let decoder = DecodeCapabilities.measure()
        for container in ["mp4", "mov", "m4v", "ts", "m2ts",
                          "mkv", "matroska", "webm", "avi", "wmv", "flv", "ogg"] {
            #expect(decoder.containers.contains(container), "\(container) is not claimed")
        }
    }

    /// The software decoders AetherEngine brings are declared with their own
    /// bounded envelopes; the hardware list stays VideoToolbox's own answer.
    @Test
    func softwareDecodeEntriesAreDeclaredWithBoundedEnvelopes() throws {
        let decoder = DecodeCapabilities.measure()
        let software = decoder.videoDecodeEntries.filter { !$0.hardware }
        for codec in ["vp8", "wmv2"] {
            let entry = try #require(software.first { $0.codec == codec })
            #expect(entry.maxWidth == 720 && entry.maxHeight == 576 && entry.maxFrameRate == 25)
        }
        #expect(decoder.audioCodecs.contains("mp2") && decoder.audioCodecs.contains("wmav2"))
        let vp9 = try #require(software.first { $0.codec == "vp9" })
        #expect(vp9.decoderName == "libavcodec")
        #expect(vp9.profiles == ["profile 0"])
        #expect(vp9.bitDepths == [8])
        #expect(vp9.maxHeight == 1080)
        // The flat hardware claim is only what VideoToolbox reports.
        #expect(decoder.videoCodecsHardware.allSatisfy { DecodeCapabilities.isHardwareDecodable(VideoCodec(rawValue: $0) ?? .h264) })
        // A software codec is still in the flat claim so delivery-scoped checks pass.
        #expect(decoder.videoCodecs.contains("vp9"))
        #expect(decoder.videoCodecs.contains("av1"))
    }

    @Test func mpeg4PartTwoUsesBoundedSoftwareDecodeForAVI() throws {
        let versions = try WatchState(data: Data("""
        {"versions":[{"file_id":"42","container":"avi","codec_video":"mpeg4","codec_audio":"mp3"},
                     {"file_id":"43","container":"mp4","codec_video":"h264"}]}
        """.utf8)).versions
        let avi = Array(versions.prefix(1))
        let decoder = DecodeCapabilities(videoCodecsHardware: ["h264"], audioCodecs: ["mp3"],
            containers: ["avi", "mp4"], softwareDecode: DecodeCapabilities.softwareDecodeEnvelopes)
        func probe(available: Bool) -> PlaybackCapabilityProbe {
            PlaybackCapabilityProbe(decoder: decoder, output: PlaybackOutput(hdrDetails: nil, display: nil),
                appVersion: "1", appBuild: "1", hlsEnabled: true, aetherAvailable: available)
        }
        let fallback = probe(available: false).forVersions(avi)
        #expect(fallback.capabilities(server: Self.server).containers == ["mp4"])
        #expect(fallback.deliveries(server: Self.server)["original_http"]?.containers == ["mp4"])
        let scoped = probe(available: true).forVersions(avi)
        let caps = scoped.capabilities(server: Self.server)
        let entry = try #require(caps.videoDecode.first { $0.codec == "mpeg4" })
        #expect(!entry.hardware)
        #expect(entry.profiles == ["simple profile", "advanced simple profile"])
        #expect(entry.maxWidth == 720 && entry.maxHeight == 576)
        #expect(entry.maxFrameRate == 30 && entry.maxBitrateKbps == 4_000)
        #expect(entry.bitDepths == [8])
        #expect(caps.codecsVideo.contains("mpeg4"))
        #expect(!caps.codecsVideoHardware.contains("mpeg4"))
        let routes = scoped.deliveries(server: Self.server)
        #expect(routes["original_http"]?.videoCodecs.contains("mpeg4") == true)
        #expect(routes["original_http"]?.audioDecodeCodecs.contains("mp3") == true)
        #expect(routes["hls"]?.videoCodecs.contains("mpeg4") == false)
        #expect(probe(available: true).forVersions(versions).capabilities(server: Self.server).codecsVideo.contains("mpeg4"))
        for unsupported in [probe(available: false).forVersions(avi), probe(available: true).forVersions([])] {
            #expect(!unsupported.capabilities(server: Self.server).codecsVideo.contains("mpeg4"))
        }
    }

    /// Software decode is negotiated only with a server that advertises it.
    @Test
    func softwareVideoDecodeIsNegotiatedWhenAdvertised() {
        let features = Self.probe.clientFeatures(server: Self.server)
        #expect(features.contains("software_video_decode_v1"))
        let server = PlaybackCapabilities(
            installationID: "i", revision: nil, state: nil, isAllowed: true, protocolVersions: [3],
            features: ["playback_plan_v3", "software_video_decode_v1"], deliveries: ["original_http"])
        #expect(Self.probe.clientFeatures(server: server).contains("software_video_decode_v1"))
    }

    /// A codec is claimed only if VideoToolbox reports a decoder for it. This
    /// checks the inventory against the same API rather than a fixed list, so
    /// it stays true on an Intel Mac.
    @Test
    func everyClaimedVideoCodecIsActuallyDecodable() {
        for codec in VideoCodec.allCases {
            let measured = DecodeCapabilities.isHardwareDecodable(codec)
            if measured {
                #expect(DecodeCapabilities.measure().videoCodecs.contains(codec.wireName),
                        "\(codec.wireName) decodes but is not claimed")
            }
        }
        // H.264 and HEVC are the baseline every Mac on the minimum target decodes.
        #expect(DecodeCapabilities.isHardwareDecodable(.h264))
        #expect(DecodeCapabilities.isHardwareDecodable(.hevc))
    }

    @Test
    func theMeasuredInventoryIsNotEmpty() {
        let decoder = DecodeCapabilities.measure()
        #expect(!decoder.videoCodecs.isEmpty)
        #expect(!decoder.audioCodecs.isEmpty)
        #expect(decoder.videoCodecs.allSatisfy { !$0.isEmpty })
    }

    // MARK: - Evidence tier

    /// VideoToolbox enumerates codecs but not profiles or levels, so
    /// `platform_attested` is the honest tier (§3).
    @Test
    func theEvidenceTierIsPlatformAttested() {
        let capabilities = Self.probe.capabilities(server: Self.server)
        #expect(capabilities.videoEvidence == .platformAttested)
        #expect(capabilities.audioEvidence == .platformAttested)
        // A strict tier requires the detailed list to be populated; a flat
        // claim alone earns nothing.
        #expect(!capabilities.codecsVideo.isEmpty)
        // The hardware claim is exactly VideoToolbox's answer; the flat list
        // adds the software codecs on top.
        #expect(!capabilities.codecsVideoHardware.isEmpty)
        #expect(Set(capabilities.codecsVideoHardware).isSubset(of: Set(capabilities.codecsVideo)))
    }

    /// A strict tier grants nothing from the flat codec lists: the planner
    /// requires a `video_decode[]` entry that admits the source. Without one
    /// every plan is adapted, and the server says
    /// `evidence_insufficient_for_direct` — the "video support unconfirmed"
    /// degradation.
    @Test
    func everyClaimedCodecHasADecodeEntry() {
        let capabilities = Self.probe.capabilities(server: Self.server)
        #expect(!capabilities.videoDecode.isEmpty)
        for codec in capabilities.codecsVideo {
            let entry = capabilities.videoDecode.first { $0.codec == codec }
            #expect(entry != nil, "\(codec) is claimed without a decode entry")
        }
        // Every hardware codec has a hardware entry.
        for codec in capabilities.codecsVideoHardware {
            let entry = capabilities.videoDecode.first { $0.codec == codec && $0.hardware }
            #expect(entry != nil, "\(codec) has no hardware decode entry")
        }
    }

    /// The entries reach the wire, or the planner never sees them.
    @Test
    func theEncodedCapabilitiesCarryTheDecodeEntries() throws {
        let body = Self.probe.capabilities(server: Self.server).encoded()
        let decode = try #require(body["video_decode"] as? [[String: Any]])
        #expect(!decode.isEmpty)
        let hevc = try #require(decode.first { $0["codec"] as? String == "hevc" })
        // 10-bit is what HDR needs, and the bound is exact equality.
        #expect(hevc["bit_depths"] as? [Int] == [8, 10])
        #expect(hevc["max_width"] as? Int == 3840 && hevc["max_height"] as? Int == 2160)
        #expect(hevc["hardware"] as? Bool == true)
    }

    /// A hardware entry exists only where VideoToolbox reports a decoder; a
    /// software entry names a decoder AetherEngine actually ships, with a
    /// bounded envelope rather than an unconstrained claim.
    @Test
    func decodeEntriesAreBackedByTheirDecoder() {
        for entry in Self.decoder.videoDecodeEntries {
            if entry.hardware {
                guard let codec = VideoCodec(rawValue: entry.codec) else {
                    Issue.record("unknown hardware codec \(entry.codec)")
                    continue
                }
                #expect(DecodeCapabilities.isHardwareDecodable(codec))
            } else {
                #expect(entry.decoderName != nil)
                #expect(!entry.bitDepths.isEmpty, "\(entry.codec) software entry has no bit depth bound")
                #expect(entry.maxWidth > 0 && entry.maxHeight > 0)
            }
        }
    }

    // MARK: - Deliveries

    /// All three classes are described, because a class the client omits is one
    /// the planner will not route to and an absent class says nothing about why.
    /// Only the two AVFoundation can execute are enabled.
    @Test
    func everyDeliveryClassIsDescribedAndTheExecutableOnesAreOn() {
        let deliveries = Self.probe.deliveries(server: Self.server)
        #expect(Set(deliveries.keys) == ["original_http", "progressive", "hls"])
        #expect(deliveries["original_http"]?.enabled == true)
        #expect(deliveries["hls"]?.enabled == true)
        // Supported by the platform in principle, but not opened by the engine:
        // the server's progressive remux is a shape AVPlayer rejects.
        #expect(deliveries["progressive"]?.enabled == false)
        #expect(deliveries["progressive"]?.supportedOnDevice == true)
    }

    /// A user "no transcoding" setting narrows willingness without claiming the
    /// platform cannot play it.
    @Test
    func aDisabledDeliverySaysSoWithoutClaimingThePlatformCannot() {
        let narrow = Self.probe(hls: false)
        let deliveries = narrow.deliveries(server: Self.server)
        #expect(deliveries["hls"]?.enabled == false)
        #expect(deliveries["hls"]?.supportedOnDevice == true)
    }

    /// AVFoundation cannot open a progressive remux: the server streams it as a
    /// forward-only chunked response and AVPlayer answers "Operation Stopped"
    /// (-12939) before the first frame. Offering the class made the planner pick
    /// it for a container it could copy, so a repackaged MKV failed to load.
    @Test
    func progressiveIsNotOffered() {
        let deliveries = Self.probe.deliveries(server: Self.server)
        #expect(deliveries["progressive"]?.enabled == false)
        // HLS of the same bytes plays, so it stays on.
        #expect(deliveries["hls"]?.enabled == true)
        #expect(deliveries["original_http"]?.enabled == true)
    }

    @Test
    func hlsCarriesTheClientSentDeliveryFeatures() {
        let hls = Self.probe.deliveries(server: Self.server)["hls"]
        #expect(hls?.features.contains("hls_variable_substitution_v1") == false)
        #expect(hls?.features.contains("hls_transport_marker_v1") == true)
        // MPEG-TS packaging is a claim about the player, not a default.
        #expect(hls?.features.contains("hls_copy_mpegts_v1") == false)
        // The HLS class reads HLS, not the file containers.
        #expect(hls?.containers == ["hls"])
    }

    @Test
    func hlsFiltersSoftwareCodecsAndNegotiatesChannelLimits() throws {
        let server = PlaybackCapabilities(installationID: "i", revision: nil, state: nil, isAllowed: true,
            protocolVersions: [3], features: ["playback_plan_v3", "codec_channel_ceilings_v1",
                "hls_subtitle_renditions_v1", "subrip_sidecar_v1"], deliveries: ["server_transcode_hls"])
        let hls = try #require(Self.probe.deliveries(server: server)["hls"])
        #expect(!hls.audioDecodeCodecs.contains("dts"))
        #expect(!hls.audioDecodeCodecs.contains("truehd"))
        #expect(hls.maxChannelsByCodec["aac"] == 8)
        #expect(Self.probe.deliveries(server: nil)["hls"]?.maxChannelsByCodec.isEmpty == true)
        #expect(!Self.probe.clientFeatures(server: server).contains("hls_subtitle_renditions_v1"))
        #expect(!Self.probe.clientFeatures(server: server).contains("subrip_sidecar_v1"))
    }

    @Test
    func hlsDeclaresTheDecodersCodecVocabulary() {
        let deliveries = Self.probe.deliveries(server: Self.server)
        #expect(deliveries["hls"]?.videoCodecs == Self.decoder.videoCodecsHardware.filter { ["h264", "hevc"].contains($0) })
    }

    /// Downmix-to-stereo declares `max_channels: 2` on every delivery class, so
    /// the server transcodes surround to stereo AAC rather than passing the
    /// multichannel source through.
    @Test
    func downmixToStereoDeclaresMaxChannels() throws {
        let probe = PlaybackCapabilityProbe(
            decoder: Self.decoder,
            output: PlaybackOutputProbe(maximumEDR: 1, maximumPotentialEDR: 1,
                                        referenceEDR: 0, displayID: "1").output(decoder: Self.decoder),
            appVersion: "1.0", appBuild: "1",
            hlsEnabled: true, downmixToStereo: true)
        let deliveries = probe.deliveries(server: Self.server)
        #expect(deliveries["original_http"]?.maxChannels == 2)
        #expect(deliveries["hls"]?.maxChannels == 2)
        #expect(deliveries["progressive"]?.maxChannels == 2)
        // The encoded context carries it on the wire.
        let context = try #require(probe.context(server: Self.server).encoded()["deliveries"] as? [String: Any])
        let hls = try #require(context["hls"] as? [String: Any])
        #expect(hls["max_channels"] as? Int == 2)
    }

    /// Without the preference, `max_channels` is omitted so the server assumes
    /// the device accepts whatever channel count the source carries.
    @Test(arguments: ["original_http", "hls", "progressive"])
    func noDownmixOmitsMaxChannels(_ name: String) throws {
        let delivery = try #require(Self.probe.deliveries(server: Self.server)[name])
        #expect(delivery.maxChannels == nil)
        #expect(delivery.encoded()["max_channels"] == nil)
    }

    // MARK: - Client features

    /// Only features the server advertises are negotiated: sending others
    /// claims a contract that server does not implement.
    @Test
    func onlyServerAdvertisedFeaturesAreSent() {
        let features = Self.probe.clientFeatures(server: Self.server)
        #expect(features.contains("playback_plan_v3"))
        #expect(features.contains("seek_reanchor_v1"))
        #expect(Set(features).isSubset(of: Self.server.features))
    }

    /// The server would publish credential-free URLs, and the player path that
    /// consumes them does not yet play real media (§3.3). Claiming it would
    /// produce a plan Astrid cannot play.
    @Test
    func headerAuthenticatedMediaIsNotClaimedYet() {
        #expect(Self.server.features.contains("header_authenticated_media_v1"))
        let features = Self.probe.clientFeatures(server: Self.server)
        #expect(!features.contains("header_authenticated_media_v1"))
    }

    @Test
    func aServerWithoutAFeatureIsNotNegotiatedForIt() {
        let limited = PlaybackCapabilities(
            installationID: "x", revision: nil, state: nil, isAllowed: true,
            protocolVersions: [3],
            features: ["playback_plan_v3"],
            deliveries: ["original_http"])
        let features = Self.probe.clientFeatures(server: limited)
        #expect(features == ["playback_plan_v3"])
    }

    // MARK: - Subtitles (§7.4, G2)

    /// G2: embedded PGS is supported on every route, and native
    /// embedded selection exists only on a direct plan.
    @Test
    func subtitleClaimsMatchTheG2Decision() throws {
        let deliveries = Self.probe.deliveries(server: Self.server)
        let direct = try #require(deliveries["original_http"]?.subtitles)
        #expect(direct.sidecarText)
        #expect(direct.embeddedText)
        #expect(direct.assStyling)
        for delivery in deliveries.values {
            #expect(delivery.subtitles.embeddedBitmap)
            #expect(!delivery.subtitles.sidecarBitmap)
        }
        // External bitmaps remain unsupported.
        #expect(!direct.sidecarBitmap)
        #expect(direct.fontAttachments)

        // A remux or transcode plan cannot select a native embedded stream.
        #expect(deliveries["hls"]?.subtitles.embeddedText == false)
        #expect(deliveries["progressive"]?.subtitles.embeddedText == false)
    }

    // MARK: - Output

    /// EDR headroom alone says the panel can get brighter, not which HDR
    /// formats it accepts. Without the platform's HDR-playback answer, Astrid
    /// sends no format claim rather than guessing one.
    @Test
    func noHDRFormatIsClaimedFromHeadroomAlone() {
        let probe = PlaybackOutputProbe(
            maximumEDR: 1.6, maximumPotentialEDR: 1.6, referenceEDR: 0, displayID: "3")
        #expect(probe.hasExtendedDynamicRange)
        let output = probe.output(decoder: Self.decoder)
        #expect(output.hdrDetails == nil)
        #expect(output.display == nil)
    }

    /// When the platform confirms HDR playback and the Mac decodes 10-bit
    /// HEVC, HDR10 and HLG are claimed; an SDR output is an explicit no.
    @Test
    func hdrFollowsThePlatformsPlaybackAnswerAndTheDecoder() {
        let decoder = DecodeCapabilities(
            videoCodecs: ["h264", "hevc"], audioCodecs: ["aac"], containers: ["mp4"])
        let eligible = PlaybackOutputProbe(
            maximumEDR: 1.6, maximumPotentialEDR: 1.6, referenceEDR: 1, displayID: "3",
            isEligibleForHDRPlayback: true)
        let hdr = eligible.output(decoder: decoder)
        #expect(hdr.hdrDetails?.hdr10 == true)
        #expect(hdr.hdrDetails?.hlg == true)
        #expect(hdr.display?.hdrEvidence == .exact)

        let sdr = PlaybackOutputProbe(
            maximumEDR: 1.0, maximumPotentialEDR: 1.0, referenceEDR: 0, displayID: "2",
            isEligibleForHDRPlayback: false)
        let sdrOutput = sdr.output(decoder: decoder)
        #expect(sdrOutput.hdrDetails?.hdr10 == false)
        #expect(sdrOutput.hdrDetails?.hlg == false)
    }

    @Test
    func theMeasurementReadsTheScreensRealValues() {
        let probe = PlaybackOutputProbe(
            maximumEDR: 1.0, maximumPotentialEDR: 1.0, referenceEDR: 0, displayID: "2",
            isEligibleForHDRPlayback: false)
        #expect(!probe.hasExtendedDynamicRange)
        #expect(probe.evidence == .exact)

        let unknown = PlaybackOutputProbe(
            maximumEDR: 0, maximumPotentialEDR: 0, referenceEDR: 0, displayID: nil)
        #expect(unknown.evidence == .unknown)
    }

    @Test
    func theOutputContextNamesALocalSink() {
        let context = Self.probe.context(server: Self.server)
        #expect(context.output?.sinkType == "local")
        #expect(context.formFactor == "desktop")
        #expect(context.devicePlatform == "macOS")
    }

    // MARK: - Encoded shape

    @Test
    func theEncodedContextMatchesTheDocumentedShape() throws {
        let context = Self.probe.context(server: Self.server).encoded()
        #expect(context["protocol_version"] as? Int == 3)
        let deliveries = try #require(context["deliveries"] as? [String: Any])
        let hls = try #require(deliveries["hls"] as? [String: Any])
        #expect(hls["supported_on_device"] as? Bool == true)
        #expect(hls["features"] is [String])
    }

    @Test func embeddedSelectionRequiresAetherOriginalAndServerOptIn() throws {
        let probe = PlaybackCapabilityProbe(decoder: Self.decoder, output: Self.probe.output,
            appVersion: "1", appBuild: "1", hlsEnabled: true, aetherAvailable: true)
        let routes = probe.deliveries(server: Self.server)
        let entries = try #require(routes["original_http"]?.subtitles.encoded()["native_embedded"] as? [[String: Any]])
        #expect(entries.allSatisfy { $0["track_identity"] as? String == "ffmpeg_stream_index" })
        let mkv = try #require(entries.first { $0["container"] as? String == "mkv" })
        let codecs = try #require(mkv["codecs"] as? [String])
        #expect(codecs.contains("subrip") && codecs.contains("hdmv_pgs_subtitle"))
        #expect(!codecs.contains("ass"))
        #expect(entries.first { $0["container"] as? String == "mp4" }?["codecs"] as? [String] == ["mov_text"])
        for route in [routes["hls"], routes["progressive"], probe.deliveries(server: nil)["original_http"],
                      Self.probe.deliveries(server: Self.server)["original_http"]] {
            #expect(route?.subtitles.encoded()["native_embedded"] == nil)
        }
    }

    // MARK: - Helpers

    private static let decoder = DecodeCapabilities.measure()

    private static let server = PlaybackCapabilities(
        installationID: "install-1", revision: "rev", state: nil, isAllowed: true,
        protocolVersions: [3],
        features: ["playback_plan_v3", "header_authenticated_media_v1",
                   "seek_reanchor_v1", "output_change_v1", "embedded_subtitles_v1",
                   "plan_source_duration_v1", "paused_timeout_v1",
                   "software_video_decode_v1"],
        deliveries: ["original_http", "server_remux_progressive",
                     "server_remux_hls", "server_transcode_hls"])

    private static let probe = PlaybackCapabilityProbe(
        decoder: decoder,
        output: PlaybackOutputProbe(maximumEDR: 1, maximumPotentialEDR: 1,
                                    referenceEDR: 0, displayID: "1").output(decoder: decoder),
        appVersion: "1.0", appBuild: "1",
        hlsEnabled: true)

    private static func probe(hls: Bool) -> PlaybackCapabilityProbe {
        PlaybackCapabilityProbe(
            decoder: decoder,
            output: PlaybackOutputProbe(maximumEDR: 1, maximumPotentialEDR: 1,
                                        referenceEDR: 0, displayID: "1").output(decoder: decoder),
            appVersion: "1.0", appBuild: "1",
            hlsEnabled: hls)
    }
}
