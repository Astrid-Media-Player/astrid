//
//  PlaybackPlayerImprovementsTests.swift
//  AstridTests
//
//  The player improvements: the WebVTT overlay for sidecar subtitles, the
//  transport identity rules that keep a subtitle switch from reloading the
//  stream, the route facts reported by the plan, capability honesty about HDR
//  and audio track selection, and the presentation model's distinct states.
//

import AVFoundation
import Foundation
import Testing

@testable import Astrid

// MARK: - WebVTT

struct WebVTTParserTests {
    @Test
    func parsesTimedCuesWithHourAndMinuteTimestamps() {
        let vtt = """
        WEBVTT

        00:00:01.000 --> 00:00:03.500
        Hello there

        00:01:00.000 --> 00:01:02.250 align:start position:10%
        Second line
        """
        let cues = WebVTTParser.parse(vtt)
        #expect(cues.count == 2)
        #expect(cues[0].start == 1.0)
        #expect(cues[0].end == 3.5)
        #expect(cues[0].lines == ["Hello there"])
        #expect(cues[1].start == 60.0)
        #expect(cues[1].end == 62.25)
        #expect(cues[1].lines == ["Second line"])
    }

    @Test
    func stripsInlineMarkupAndDecodesEntities() {
        let line = "<v Speaker>Tom &amp; <i>Jerry</i> <00:00:02.000>go</v>"
        #expect(WebVTTParser.clean(line) == "Tom & Jerry go")
    }

    @Test
    func cueSettingsPlaceTopCuesAtTheTop() {
        let vtt = """
        WEBVTT

        00:00:01.000 --> 00:00:02.000 line:0%
        Top caption

        00:00:03.000 --> 00:00:04.000
        Bottom caption
        """
        let cues = WebVTTParser.parse(vtt)
        #expect(cues[0].anchor == .top)
        #expect(cues[1].anchor == .bottom)
    }

    @Test
    func malformedCuesAreSkippedWithoutLosingTheTrack() {
        let vtt = """
        WEBVTT

        not a cue

        00:00:01.000 --> nope
        Broken timing

        00:00:02.000 --> 00:00:03.000
        Kept
        """
        let cues = WebVTTParser.parse(vtt)
        #expect(cues.count == 1)
        #expect(cues[0].lines == ["Kept"])
    }

    @Test
    func lookupReturnsTheCueOnScreen() {
        let timeline = SubtitleTimeline(cues: [
            SubtitleCue(start: 1, end: 3, lines: ["A"], anchor: .bottom),
            SubtitleCue(start: 5, end: 7, lines: ["B"], anchor: .bottom)
        ])
        #expect(timeline.cue(at: 2)?.lines == ["A"])
        #expect(timeline.cue(at: 4) == nil)
        #expect(timeline.cue(at: 6)?.lines == ["B"])
        #expect(timeline.cue(at: 0) == nil)
    }

    @Test
    func timestampsHandleMillisecondsAndMinutes() {
        #expect(WebVTTParser.parseTimestamp("01:02.500") == 62.5)
        #expect(WebVTTParser.parseTimestamp("01:02:03.250") == 3723.25)
        #expect(WebVTTParser.parseTimestamp("bad") == nil)
    }

    /// The server publishes external and downloaded SRT as the original
    /// SubRip bytes when the client negotiates `subrip_sidecar_v1`, so the
    /// overlay's parser reads SubRip timing (comma milliseconds) too.
    @Test
    func subripSidecarTimingParses() {
        #expect(WebVTTParser.parseTimestamp("01:02,500") == 62.5)
        #expect(WebVTTParser.parseTimestamp("01:02:03,250") == 3723.25)
        let srt = """
        1
        00:00:01,000 --> 00:00:05,000
        Hello from the sidecar

        2
        00:00:10,000 --> 00:00:20,500
        Second cue
        """
        let cues = WebVTTParser.parse(srt)
        #expect(cues.count == 2)
        #expect(cues.first?.start == 1)
        #expect(cues.first?.end == 5)
        #expect(cues.first?.lines == ["Hello from the sidecar"])
        #expect(cues.last?.end == 20.5)
    }
}

// MARK: - Plan route facts

struct PlaybackPlanRouteTests {
    @Test
    func playbackModeReadsTheDeliveryClass() {
        #expect(Self.plan(delivery: .originalHTTP).playbackMode == .direct)
        #expect(Self.plan(delivery: .remuxHLS).playbackMode == .remux)
        #expect(Self.plan(delivery: .transcodeHLS).playbackMode == .transcode)
        #expect(Self.plan(delivery: .unrecognised("future")).playbackMode == .unknown)
    }

    /// A subtitle switch that answers with the very same stream, timeline,
    /// recipe and audio keeps the transport: the player must not reload it.
    @Test
    func aSameStreamPlanKeepsTheTransport() {
        let base = Self.plan(delivery: .originalHTTP)
        #expect(base.keepsTransport(from: base))
        let other = Self.plan(delivery: .originalHTTP, url: "/stream/session-2")
        #expect(!base.keepsTransport(from: other))
    }

    /// The server signs a fresh credential into every direct stream URL it
    /// answers (`st=` in the query): a replan that re-signs the URL streams
    /// exactly what is already playing and must keep the transport in place
    /// (the reference rule compares address paths, not whole URLs).
    @Test
    func aResignedStreamTokenKeepsTheTransport() {
        let base = Self.plan(delivery: .originalHTTP, url: "/api/v2/stream/session-1?st=token-one")
        let resigned = Self.plan(delivery: .originalHTTP, url: "/api/v2/stream/session-1?st=token-two")
        #expect(base.keepsTransport(from: resigned))
        #expect(resigned.keepsTransport(from: base))
    }

    /// An HLS URL carries its token in the path, so a re-signed playlist has a
    /// new path. Another session or transport marker is still a new transport.
    @Test
    func aResignedHLSPathTokenKeepsTheTransport() {
        func plan(_ session: String, _ token: String, _ marker: String) -> PlaybackPlan {
            Self.plan(delivery: .transcodeHLS,
                      url: "/playback/transcode/\(session)/st/\(token)/master.m3u8?silo_transport=\(marker)")
        }
        let base = plan("session-1", "token-one", "gen-a")
        #expect(base.keepsTransport(from: plan("session-1", "token-two", "gen-a")))
        #expect(!base.keepsTransport(from: plan("session-1", "token-two", "gen-b")))
        #expect(!base.keepsTransport(from: plan("session-2", "token-one", "gen-a")))
    }

    /// An HLS URL's `silo_transport` marker names the transport generation:
    /// a different marker (or a marker only on one side) is a new transport,
    /// even when the playlist path is the same.
    @Test
    func theHLSTransportMarkerTellsTransportsApart() {
        let base = Self.plan(delivery: .remuxHLS, url: "/playback/transcode/session-1/master.m3u8?silo_transport=gen-a")
        let same = Self.plan(delivery: .remuxHLS, url: "/playback/transcode/session-1/master.m3u8?silo_transport=gen-a&st=resigned")
        let moved = Self.plan(delivery: .remuxHLS, url: "/playback/transcode/session-1/master.m3u8?silo_transport=gen-b")
        let unmarked = Self.plan(delivery: .remuxHLS, url: "/playback/transcode/session-1/master.m3u8")
        #expect(base.keepsTransport(from: same))
        #expect(!base.keepsTransport(from: moved))
        #expect(!base.keepsTransport(from: unmarked))
    }

    /// A burned-in subtitle lives in the video stream: only a new transport
    /// carries it, even if a plan somehow reported the same address.
    @Test
    func aBurnInSubtitleIsNeverTheSameTransport() {
        let base = Self.plan(delivery: .transcodeHLS)
        let burned = Self.plan(delivery: .transcodeHLS, subtitleMode: .burnIn)
        #expect(!base.keepsTransport(from: burned))
    }

    /// The adaptation facts a server publishes are decoded when present and
    /// absent cleanly when an older server omits them.
    @Test
    func theDecoderReadsTheReportedPlaybackMethodWhenPresent() throws {
        let data = try PlaybackContractFixture.decision.data()
        var root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var plan = try #require(root["playback_plan"] as? [String: Any])
        plan["effective_play_method"] = "direct_play"
        plan["output_container"] = "mp4"
        plan["output_protocol"] = "http_progressive"
        plan["adaptation_reasons"] = ["direct_play"]
        root["playback_plan"] = plan
        let encoded = try JSONSerialization.data(withJSONObject: root)
        let decision = try PlaybackContractDecoder.decodeDecision(encoded)
        let decoded = try #require(decision.plan)
        #expect(decoded.playbackMethod?.effective == "direct_play")
        #expect(decoded.playbackMethod?.outputContainer == "mp4")
        #expect(decoded.playbackMethod?.outputProtocol == "http_progressive")
        #expect(decoded.adaptationReasons == ["direct_play"])
        // A plan without them still decodes, with no method claim.
        let plain = try #require(try PlaybackContractDecoder.decodeDecision(data).plan)
        #expect(plain.playbackMethod == nil)
        #expect(plain.adaptationReasons.isEmpty)
    }

    private static func plan(
        delivery: PlaybackDelivery,
        url: String = "/stream/session-1",
        subtitleMode: SubtitleMode = .off
    ) -> PlaybackPlan {
        PlaybackPlan(
            planID: "plan:1", planAttemptKey: "v3:k", sessionID: "session-1",
            expiresAt: "2030-01-01T00:00:00Z", delivery: delivery,
            stream: PlaybackStream(url: url, protocolName: "http_progressive", container: "mp4",
                                   mimeType: "video/mp4", headers: [:], headerRefresh: .none),
            timeline: PlaybackTimeline(
                sourceStartSeconds: 0, streamOriginSeconds: 0, playerStartSeconds: 0,
                timelineOffsetSeconds: 0, canSeekAnywhere: true,
                seekRestoration: .playerPosition, seekWindowStartSeconds: nil,
                seekWindowEndSeconds: nil),
            selectedTracks: SelectedTracks(audio: TrackIdentity(id: "file:1:audio:0", index: 0), subtitle: nil),
            effectiveRecipe: EffectiveRecipe(videoCodec: "h264", audioCodec: "aac", width: 1920, height: 1080,
                                             frameRate: 24, bitrateKbps: 8000, dynamicRange: "sdr",
                                             audioChannels: 2, audioLayout: "stereo"),
            claims: nil,
            subtitle: SubtitleDecision(mode: subtitleMode, trackID: nil, artifact: nil, embedded: nil,
                                       hlsRendition: nil, inventory: []),
            subtitleFidelityPolicy: .allowSimplifiedRendering,
            availableQualities: [], activeQuality: nil, degradationWarnings: [],
            decisionReason: "validated_original_playback",
            requestedMediaFileID: 1, effectiveMediaFileID: 1,
            source: MediaSource(mediaFileID: 1, container: "mp4", videoCodec: "h264", width: 3840,
                                height: 2160, bitrateKbps: 20000, dynamicRange: "hdr10", durationSeconds: 7200),
            bandwidthLimit: nil, mediaTransport: .regular,
            playbackMethod: nil, adaptationReasons: [])
    }
}

// MARK: - Capability honesty

struct PlaybackCapabilityHonestyTests {
    private static let decoder = DecodeCapabilities.measure()

    private static func probe(eligibleForHDR: Bool?) -> PlaybackCapabilityProbe {
        let output = PlaybackOutputProbe(
            maximumEDR: 1.6, maximumPotentialEDR: 1.6, referenceEDR: 1,
            displayID: "1", isEligibleForHDRPlayback: eligibleForHDR)
        return PlaybackCapabilityProbe(
            decoder: decoder,
            output: output.output(decoder: decoder),
            appVersion: "1", appBuild: "1", hlsEnabled: true)
    }

    /// The direct-play class claims client-selected audio so a non-default
    /// audio track does not by itself force a remux.
    @Test
    func directDeliveryClaimsClientSelectedAudioTrack() throws {
        let deliveries = Self.probe(eligibleForHDR: false).deliveries(server: nil)
        let direct = try #require(deliveries["original_http"])
        #expect(direct.validatedClaims.contains("client_selected_audio_track_v1"))
    }

    /// Features Astrid cannot honour are never negotiated even when the server
    /// advertises them. Software video decode now is honoured: AetherEngine's
    /// FFmpeg decoders back the bounded software entries, so the strict tier
    /// accepts them for direct play.
    @Test
    func softwareDecodeAndInvalidationAreNegotiatedButHeaderAuthIsNot() {
        let server = PlaybackCapabilities(
            installationID: "i", revision: nil, state: nil, isAllowed: true, protocolVersions: [3],
            features: ["playback_plan_v3", "software_video_decode_v1", "plan_invalidated_v1",
                       "header_authenticated_media_v1", "paused_timeout_v1"],
            deliveries: ["original_http"])
        let features = Self.probe(eligibleForHDR: false).clientFeatures(server: server)
        #expect(features.contains("playback_plan_v3"))
        #expect(features.contains("paused_timeout_v1"))
        #expect(features.contains("software_video_decode_v1"))
        #expect(features.contains("plan_invalidated_v1"))
        #expect(!features.contains("header_authenticated_media_v1"))
    }

    /// HDR is claimed only when the platform says this Mac can present HDR
    /// and the decoder handles 10-bit HEVC.
    @Test
    func hdrClaimMatchesTheOutputAndDecoder() {
        let capable = Self.probe(eligibleForHDR: true).capabilities(server: nil)
        #expect(capable.hdr == capable.hdrDetails?.hdr10)
        let sdr = Self.probe(eligibleForHDR: false).capabilities(server: nil)
        #expect(sdr.hdr == false)
        #expect(sdr.hdrDetails?.hdr10 == false)
        let unknown = Self.probe(eligibleForHDR: nil).capabilities(server: nil)
        #expect(unknown.hdrDetails == nil)
    }

    /// DTS and TrueHD are in the audio vocabulary so an audio-only
    /// incompatibility does not drag the video into a transcode.
    @Test
    func theAudioInventoryIncludesSurroundAndPCMCodecs() {
        let decoder = DecodeCapabilities.measure()
        #expect(decoder.audioCodecs.contains("dts"))
        #expect(decoder.audioCodecs.contains("truehd"))
        #expect(decoder.audioCodecs.contains("eac3"))
    }
}

// MARK: - Subtitle artifact scoping

struct PlaybackArtifactScopeTests {
    private static let base = URL(string: "https://silo.example.com")!

    @Test
    func aSubtitleArtifactOnTheServerIsAccepted() {
        let url = PlaybackAPIClient.resolveArtifact(
            "/api/v2/stream/session-1/subtitles/1.vtt?file_id=42&embedded_stream_index=3",
            baseURL: Self.base)
        #expect(url?.path == "/api/v2/stream/session-1/subtitles/1.vtt")
        #expect(url?.query?.contains("file_id=42") == true)
    }

    @Test
    func embeddedASSRoutePreservesTheIssuedPathAndQuery() {
        let path = "/stream/session-1/subtitles/0.ass?file_id=42&embedded_stream_index=3"
        let url = PlaybackAPIClient.resolveArtifact(path, baseURL: Self.base)
        #expect(url?.absoluteString == Self.base.absoluteString + path)
        #expect(PlaybackAPIClient.resolveArtifact("https://evil.example.net" + path, baseURL: Self.base) == nil)
    }

    @Test
    func aSubtitleArtifactUnderAProxyPrefixIsAcceptedOnce() {
        let prefixed = URL(string: "https://example.com/silo")!
        #expect(PlaybackAPIClient.resolveArtifact(
            "/api/v2/stream/session-1/subtitles/0.vtt?file_id=1", baseURL: prefixed)?.path
            == "/silo/api/v2/stream/session-1/subtitles/0.vtt")
        #expect(PlaybackAPIClient.resolveArtifact(
            "/silo/api/v2/stream/session-1/subtitles/0.vtt?file_id=1", baseURL: prefixed)?.path
            == "/silo/api/v2/stream/session-1/subtitles/0.vtt")
    }

    @Test(arguments: [
        "https://evil.example.net/api/v2/stream/session-1/subtitles/0.vtt",
        "http://silo.example.com/api/v2/stream/session-1/subtitles/0.vtt",
        "/api/v2/watch/42",
        "/api/v2/stream/session-1"
    ])
    func aURLOutsideTheSubtitleRouteFamilyIsRefused(_ raw: String) {
        #expect(PlaybackAPIClient.resolveArtifact(raw, baseURL: Self.base) == nil)
    }
}

// MARK: - Engine routing

@MainActor
struct PlaybackEngineRouterTests {
    @Test func fallbackPlayerIsCreatedOnlyWhenNeeded() async throws {
        let router = PlaybackEngineRouter(aetherEngine: AetherPlaybackEngine(engine: nil))
        defer { router.stop() }
        router.setRate(1.5)
        router.setVolume(0.5)
        #expect(router.avEngine == nil)
        let plan = Self.plan(delivery: .originalHTTP, container: "mp4")
        try await router.load(plan, mediaURL: URL(fileURLWithPath: "/dev/null"))
        let fallback = try #require(router.avEngine)
        #expect(router.surface == .avPlayer)
        #expect(fallback.desiredRate == 1.5)
        #expect(fallback.player.volume == 0.5)
    }

    @Test func legacyRenditionsStaySelectable() throws {
        for fixture in [PlaybackContractFixture.hlsRenditionDecision, .hlsRenditionsAllDecision] {
            let decoded = try #require(PlaybackContractDecoder.decodeDecision(fixture.data()).plan)
            #expect(decoded.requiresRenditionSelection)
            #expect(!PlaybackEngineRouter.usesAether(for: decoded))
        }
    }

    @Test
    func theRouteFollowsTheContainerAndDelivery() {
        for container in DecodeCapabilities.containerInventory {
            let plan = Self.plan(delivery: .originalHTTP, container: container)
            #expect(PlaybackEngineRouter.usesAether(for: plan) == !["m2ts", "mts"].contains(container))
        }
        #expect(!PlaybackEngineRouter.usesAether(for: Self.plan(delivery: .originalHTTP, container: "unknown")))
        for codec in ["aac", "ac3", "eac3"] {
            #expect(PlaybackEngineRouter.usesAether(for: Self.plan(delivery: .originalHTTP, container: "mts", audio: codec)))
        }
        #expect(!PlaybackEngineRouter.usesAether(for: Self.plan(delivery: .originalHTTP, container: "m2ts", audio: "dts")))
        #expect(PlaybackEngineRouter.usesAether(for: Self.plan(delivery: .remuxHLS, container: "mkv")))
        #expect(PlaybackEngineRouter.usesAether(for: Self.plan(delivery: .transcodeHLS, container: "mkv")))
    }

    /// The container token is matched without regard to case or whitespace,
    /// as the server's own `containsFold` does.
    @Test
    func theContainerMatchIsCaseInsensitive() {
        #expect(PlaybackEngineRouter.usesAether(for: Self.plan(delivery: .originalHTTP, container: "MKV")))
        #expect(PlaybackEngineRouter.usesAether(for: Self.plan(delivery: .originalHTTP, container: " Matroska ")))
    }

    private static func plan(delivery: PlaybackDelivery, container: String, audio: String? = nil) -> PlaybackPlan {
        PlaybackPlan(
            planID: "plan:1", planAttemptKey: "v3:k", sessionID: "session-1",
            expiresAt: "2030-01-01T00:00:00Z", delivery: delivery,
            stream: PlaybackStream(url: "/stream/session-1", protocolName: "http_progressive",
                                   container: container, mimeType: "video/x-matroska",
                                   headers: [:], headerRefresh: .none),
            timeline: PlaybackTimeline(
                sourceStartSeconds: 0, streamOriginSeconds: 0, playerStartSeconds: 0,
                timelineOffsetSeconds: 0, canSeekAnywhere: true,
                seekRestoration: .playerPosition, seekWindowStartSeconds: nil,
                seekWindowEndSeconds: nil),
            selectedTracks: SelectedTracks(audio: nil, subtitle: nil),
            effectiveRecipe: audio.map { EffectiveRecipe(videoCodec: "h264", audioCodec: $0, width: nil,
                height: nil, frameRate: nil, bitrateKbps: nil, dynamicRange: nil, audioChannels: 2, audioLayout: nil) },
            claims: nil,
            subtitle: SubtitleDecision(mode: .off, trackID: nil, artifact: nil, embedded: nil,
                                       hlsRendition: nil, inventory: []),
            subtitleFidelityPolicy: .allowSimplifiedRendering,
            availableQualities: [], activeQuality: nil, degradationWarnings: [],
            decisionReason: "validated_original_playback",
            requestedMediaFileID: 1, effectiveMediaFileID: 1,
            source: MediaSource(mediaFileID: 1, container: container, videoCodec: "h264",
                                width: 1920, height: 1080, bitrateKbps: 10_800,
                                dynamicRange: "sdr", durationSeconds: 7200),
            bandwidthLimit: nil, mediaTransport: .regular,
            playbackMethod: nil, adaptationReasons: [])
    }
}
