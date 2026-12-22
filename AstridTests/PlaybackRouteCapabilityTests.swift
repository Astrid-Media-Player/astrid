//
//  PlaybackRouteCapabilityTests.swift
//  AstridTests
//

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
            features: ["playback_plan_v3", "explicit_codec_lists_v1"],
            deliveries: ["original_http", "server_transcode_hls"])

        let routes = probe.deliveries(server: server)
        for name in ["original_http", "progressive", "hls"] {
            let route = try #require(routes[name])
            #expect(route.features.contains("explicit_codec_lists_v1"))
        }
        let hls = try #require(routes["hls"])
        #expect(hls.videoCodecs.isEmpty)
        #expect(hls.audioDecodeCodecs.isEmpty)
        let context = try #require(probe.context(server: server).encoded()["deliveries"] as? [String: Any])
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
