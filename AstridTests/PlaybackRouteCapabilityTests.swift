//
//  PlaybackRouteCapabilityTests.swift
//  AstridTests
//

import AppKit
import Foundation
import Testing

@testable import Astrid

/// Negotiation for Silo PR 6510's per-route codec lists and codec-scoped
/// dynamic-range claims (issue #16).
struct PlaybackRouteCapabilityTests {

    @Test func codecScopedHDRClaimReplacesTheGenericClaimWhenAdvertised() throws {
        let watch = try WatchState(data: Data("""
        {"versions":[{"file_id":"42","container":"mkv","codec_video":"hevc","codec_audio":"aac"}]}
        """.utf8))
        let av1Watch = try WatchState(data: Data("""
        {"versions":[{"file_id":"43","container":"mp4","codec_video":"av1","codec_audio":"aac"}]}
        """.utf8))
        let decoder = DecodeCapabilities(
            videoCodecs: ["hevc", "av1"], audioCodecs: ["aac"], containers: ["mkv", "mp4"])
        let output = PlaybackOutputProbe(
            maximumEDR: 1, maximumPotentialEDR: 1, referenceEDR: 0, displayID: "1",
            isEligibleForHDRPlayback: false)
        let probe = PlaybackCapabilityProbe(
            decoder: decoder, output: output.output(decoder: decoder),
            appVersion: "1", appBuild: "1", hlsEnabled: true, aetherAvailable: true)

        let newer = PlaybackCapabilities(
            installationID: "i", revision: nil, state: nil, isAllowed: true, protocolVersions: [3],
            features: ["playback_plan_v3", "codec_managed_dynamic_range_v1",
                       "dv8_base_layer_compatibility_ids_v1"],
            deliveries: ["original_http"])
        let older = PlaybackCapabilities(
            installationID: "i", revision: nil, state: nil, isAllowed: true, protocolVersions: [3],
            features: ["playback_plan_v3", "dv8_base_layer_compatibility_ids_v1"],
            deliveries: ["original_http"])
        let claims = try #require(
            probe.forVersions(watch.versions).deliveries(server: newer)["original_http"]
        ).validatedClaims
        #expect(claims.contains("client_managed_dynamic_range_hevc_v1"))
        #expect(!claims.contains("client_managed_dynamic_range_v1"))
        #expect(!claims.contains("client_managed_dynamic_range_av1_v1"))
        #expect(claims.contains("client_dv8_base_layer_fallback_v1"))

        // A codec-scoped claim stays valid when another version uses an
        // unverified codec: the server only applies it to the named codec.
        let mixedVersions = watch.versions + av1Watch.versions
        let mixedClaims = try #require(
            probe.forVersions(mixedVersions).deliveries(server: newer)["original_http"]
        ).validatedClaims
        #expect(mixedClaims.contains("client_managed_dynamic_range_hevc_v1"))
        #expect(!mixedClaims.contains("client_managed_dynamic_range_av1_v1"))
        #expect(!mixedClaims.contains("client_managed_dynamic_range_v1"))
        let mixedLegacyClaims = try #require(
            probe.forVersions(mixedVersions).deliveries(server: older)["original_http"]
        ).validatedClaims
        #expect(!mixedLegacyClaims.contains("client_managed_dynamic_range_v1"))

        // AV1 decodes in hardware at 10 bits, but Astrid has not verified HDR
        // presentation for it, so no claim is made for that codec.
        let av1Claims = try #require(
            probe.forVersions(av1Watch.versions).deliveries(server: newer)["original_http"]
        ).validatedClaims
        #expect(!av1Claims.contains("client_managed_dynamic_range_av1_v1"))
        #expect(!av1Claims.contains("client_managed_dynamic_range_v1"))

        let legacyClaims = try #require(
            probe.forVersions(watch.versions).deliveries(server: older)["original_http"]
        ).validatedClaims
        #expect(legacyClaims.contains("client_managed_dynamic_range_v1"))
        #expect(!legacyClaims.contains("client_managed_dynamic_range_hevc_v1"))
    }

    /// An HDR Mac with hardware AV1 is where Silo would grant the Profile 10
    /// base-layer route. The claim stays out until that presentation has been
    /// verified (PLAYBACK.md §7.1), and the HEVC claims must not stand in for it.
    @Test(arguments: [false, true])
    func dolbyVisionProfile10IsNotClaimedForAV1(hdrOutput: Bool) throws {
        let watch = try WatchState(data: Data("""
        {"versions":[{"file_id":"43","container":"mkv","codec_video":"av1","codec_audio":"aac"}]}
        """.utf8))
        let decoder = DecodeCapabilities(
            videoCodecs: ["hevc", "av1"], audioCodecs: ["aac"], containers: ["mkv", "mp4"])
        let output = PlaybackOutputProbe(
            maximumEDR: 1, maximumPotentialEDR: hdrOutput ? 16 : 1, referenceEDR: 0,
            displayID: "1", isEligibleForHDRPlayback: hdrOutput).output(decoder: decoder)
        #expect(output.hdrDetails?.hdr10 == hdrOutput)
        let server = PlaybackCapabilities(
            installationID: "i", revision: nil, state: nil, isAllowed: true, protocolVersions: [3],
            features: ["playback_plan_v3", "codec_managed_dynamic_range_v1",
                       "dv8_base_layer_compatibility_ids_v1"],
            deliveries: ["original_http"])
        let original = try #require(PlaybackCapabilityProbe(
            decoder: decoder, output: output, appVersion: "1", appBuild: "1",
            hlsEnabled: true, aetherAvailable: true)
            .forVersions(watch.versions).deliveries(server: server)["original_http"])
        #expect(original.validatedClaims == ["client_selected_audio_track_v1"])
        #expect(original.dv8BaseLayers.isEmpty)
    }

    @Test func explicitCodecListsAreNegotiatedPerDelivery() throws {
        // Only AV1/Opus are claimed at the device level. HLS accepts only
        // hardware H.264/HEVC and AAC/AC-3/E-AC-3/MP3, so its route lists are
        // deliberately empty.
        let decoder = DecodeCapabilities(
            videoCodecs: ["av1"], audioCodecs: ["opus"], containers: ["mp4"])
        let probe = PlaybackCapabilityProbe(
            decoder: decoder, output: PlaybackOutput(hdrDetails: nil, display: nil),
            appVersion: "1", appBuild: "1", hlsEnabled: true)
        let server = PlaybackCapabilities(
            installationID: "i", revision: nil, state: nil, isAllowed: true, protocolVersions: [3],
            features: ["playback_plan_v3", "explicit_codec_lists_v1",
                       "codec_managed_dynamic_range_v1"],
            deliveries: ["original_http", "server_transcode_hls"])

        let routes = probe.deliveries(server: server)
        let original = try #require(routes["original_http"])
        #expect(original.videoCodecs == ["av1"])
        #expect(original.audioDecodeCodecs == ["opus"])
        let progressive = try #require(routes["progressive"])
        #expect(progressive.videoCodecs == ["av1"])
        #expect(progressive.audioDecodeCodecs == ["opus"])
        for name in ["original_http", "progressive", "hls"] {
            let route = try #require(routes[name])
            #expect(route.features.contains("explicit_codec_lists_v1"))
        }
        let hls = try #require(routes["hls"])
        #expect(hls.videoCodecs.isEmpty)
        #expect(hls.audioDecodeCodecs.isEmpty)
        let clientFeatures = probe.clientFeatures(server: server)
        #expect(clientFeatures.contains("playback_plan_v3"))
        #expect(!clientFeatures.contains("explicit_codec_lists_v1"))
        #expect(!clientFeatures.contains("codec_managed_dynamic_range_v1"))
        let context = try #require(probe.context(server: server).encoded()["deliveries"] as? [String: Any])
        let encodedOriginal = try #require(context["original_http"] as? [String: Any])
        #expect(encodedOriginal["video_codecs"] as? [String] == ["av1"])
        #expect(encodedOriginal["audio_decode_codecs"] as? [String] == ["opus"])
        let encodedProgressive = try #require(context["progressive"] as? [String: Any])
        #expect(encodedProgressive["video_codecs"] as? [String] == ["av1"])
        #expect(encodedProgressive["audio_decode_codecs"] as? [String] == ["opus"])
        let encodedHLS = try #require(context["hls"] as? [String: Any])
        #expect(encodedHLS["video_codecs"] as? [String] == [])
        #expect(encodedHLS["audio_decode_codecs"] as? [String] == [])
        #expect(encodedHLS["features"] as? [String] == hls.features)

        let older = PlaybackCapabilities(
            installationID: "i", revision: nil, state: nil, isAllowed: true, protocolVersions: [3],
            features: ["playback_plan_v3"], deliveries: ["original_http", "server_transcode_hls"])
        for route in probe.deliveries(server: older).values {
            #expect(!route.features.contains("explicit_codec_lists_v1"))
        }
    }
}

/// Capability feature flags decoded from the v2 envelope.
struct PlaybackRouteCapabilityDecodingTests {

    @Test func capabilityFeatureFlagsDecodePerRouteCodecsAndCodecManagedRange() throws {
        var root = try #require(
            try JSONSerialization.jsonObject(with: try PlaybackContractFixture.capabilities.data())
                as? [String: Any])
        var features = try #require(root["features"] as? [String])
        features.append(contentsOf: ["explicit_codec_lists_v1", "codec_managed_dynamic_range_v1"])
        root["features"] = features
        let capabilities = try PlaybackContractDecoder.decodeCapabilities(
            try JSONSerialization.data(withJSONObject: root))
        #expect(capabilities.has(.explicitCodecLists))
        #expect(capabilities.has(.codecManagedDynamicRange))
    }
}

/// Fresh attempts and display changes rebuild the negotiated request instead
/// of replaying stale opt-ins.
@MainActor
struct PlaybackNegotiationRefreshTests {

    private static let clientCapabilities = ClientCapabilities(
        videoEvidence: .platformAttested, audioEvidence: .platformAttested,
        codecsVideo: ["hevc", "av1"], codecsVideoHardware: ["hevc", "av1"],
        codecsAudio: ["aac"], containers: ["mkv", "mp4"], maxResolution: nil,
        hdr: false, hdrDetails: nil, videoDecode: [])

    private func makeProbe(watch: WatchState) -> PlaybackCapabilityProbe {
        let decoder = DecodeCapabilities(
            videoCodecs: ["hevc", "av1"], audioCodecs: ["aac"], containers: ["mkv", "mp4"])
        let display = PlaybackOutputProbe(
            maximumEDR: 1, maximumPotentialEDR: 1, referenceEDR: 0, displayID: "1",
            isEligibleForHDRPlayback: false)
        return PlaybackCapabilityProbe(
            decoder: decoder, output: display.output(decoder: decoder),
            appVersion: "1", appBuild: "1", hlsEnabled: true, aetherAvailable: true)
            .forVersions(watch.versions)
    }

    @Test func freshAttemptRefreshesNegotiationAfterServerRollback() async throws {
        let watch = try WatchState(data: Data("""
        {"versions":[{"file_id":"42","container":"mkv","codec_video":"hevc","codec_audio":"aac"}]}
        """.utf8))
        let probe = makeProbe(watch: watch)
        let currentFeatures: Set<String> = [
            "playback_plan_v3", "explicit_codec_lists_v1", "codec_managed_dynamic_range_v1"
        ]
        let current = PlaybackCapabilities(
            installationID: "install-1", revision: nil, state: nil, isAllowed: true,
            protocolVersions: [3], features: currentFeatures, deliveries: ["original_http"])
        let start = StartRequest(
            installationID: "install-1", fileID: 42, profileID: "p",
            playbackAttemptID: "attempt-aaaaaaaa",
            clientFeatures: probe.clientFeatures(server: current), qualityPreference: nil,
            subtitleFidelityPreference: .compatible, startPositionSeconds: nil,
            progressPersistence: .server, audioTrack: nil, subtitleTrack: nil, metered: nil,
            bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
            capabilities: probe.capabilities(server: current),
            playbackContext: probe.context(server: current))

        let transport = ReacquireTransport()
        transport.capabilityFeatures = currentFeatures
        let engine = SessionEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = PlaybackCoordinator(
            transport: transport, engine: router,
            mediaBaseURL: URL(string: "https://silo.example.com")!)
        let session = PlayerSession(
            model: PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1"),
            engine: router, coordinator: coordinator, nowPlaying: PlayerNowPlaying(),
            installationID: "install-1", transport: transport,
            capabilities: start.capabilities, playbackContext: start.playbackContext,
            clientFeatures: start.clientFeatures, serverFeatures: current.features,
            capabilityProbe: probe)
        defer { session.finish() }
        session.originalRequest = start
        // The server rolled back before the fresh attempt.
        transport.capabilityFeatures = ["playback_plan_v3"]

        await session.runFreshAttempt(at: 10)

        let request = try #require(transport.starts.first)
        #expect(request.clientFeatures == ["playback_plan_v3"])
        let deliveries = request.playbackContext.deliveries
        #expect(deliveries.values.allSatisfy {
            !$0.features.contains("explicit_codec_lists_v1")
        })
        let direct = try #require(deliveries["original_http"])
        #expect(direct.validatedClaims.contains("client_managed_dynamic_range_v1"))
        #expect(!direct.validatedClaims.contains("client_managed_dynamic_range_hevc_v1"))
        #expect(session.serverFeatures == ["playback_plan_v3"])
    }

    @Test func displayChangeRebuildsDeliveriesForTheNewOutput() async throws {
        let staleDelivery = DeliveryCapability(
            enabled: true, supportedOnDevice: true, containers: ["mp4"],
            videoCodecs: ["hevc"], audioDecodeCodecs: ["aac"],
            audioPassthroughCodecs: [],
            subtitles: SubtitleCapabilities(
                sidecarText: true, embeddedText: true, assStyling: false,
                embeddedBitmap: false, sidecarBitmap: false, fontAttachments: false),
            features: ["explicit_codec_lists_v1"],
            authHeaderRefresh: false,
            validatedClaims: ["client_managed_dynamic_range_hevc_v1"],
            transformations: [])
        let context = ClientPlaybackContext(
            formFactor: "desktop", appVersion: "1", appBuild: "1",
            devicePlatform: "macOS", deviceOSVersion: "15.8",
            output: nil,
            deliveries: ["original_http": staleDelivery, "progressive": staleDelivery,
                         "hls": staleDelivery])
        let transport = ReacquireTransport()
        let engine = SessionEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = PlaybackCoordinator(
            transport: transport, engine: router,
            mediaBaseURL: URL(string: "https://silo.example.com")!)
        let serverFeatures: Set<String> = [
            "output_change_v1", "explicit_codec_lists_v1", "codec_managed_dynamic_range_v1"
        ]
        let session = PlayerSession(
            model: PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1"),
            engine: router, coordinator: coordinator, nowPlaying: PlayerNowPlaying(),
            installationID: "install-1", transport: transport,
            capabilities: Self.clientCapabilities, playbackContext: context,
            clientFeatures: [], serverFeatures: serverFeatures)
        defer { session.finish() }
        let plan = ReacquireTransport.plan(position: 100)
        coordinator.beginNewAttempt(attemptID: "attempt-aaaaaaaa")
        _ = try? await coordinator.adopt(.playable(plan))

        session.noteDisplayChanged(screen: NSScreen.main)
        await waitUntil { transport.replans.count >= 1 }

        let replan = try #require(transport.replans.first)
        let deliveries = replan.playbackContext.deliveries
        #expect(deliveries.values.allSatisfy {
            $0.features.contains("explicit_codec_lists_v1")
        })
        let direct = try #require(deliveries["original_http"])
        #expect(!direct.validatedClaims.contains("client_managed_dynamic_range_hevc_v1"))
        #expect(!direct.validatedClaims.contains("client_managed_dynamic_range_v1"))
    }
}
