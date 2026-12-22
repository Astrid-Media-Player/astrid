//
//  PlaybackQualityLimitsTests.swift
//  AstridTests
//
//  Silo's native playback planner fits Auto and manual H.264 encodes to the
//  client's decoder limits (shared with Silo Server #6529), including the
//  advertised H.264 level and odd-sized sources. The client renders the
//  selected preset separately from the dimensions and bitrate the plan
//  actually delivers.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct PlaybackQualityLimitsTests {
    /// A decoder-limited plan keeps the manual preset selected while its
    /// recipe reports the smaller frame and lower bitrate the server actually
    /// encodes. The UI shows both, never the nominal preset values as output.
    @Test
    func aDecoderHeldManualPresetKeepsItsNameButShowsTheDeliveredOutput() {
        let plan = PlaybackQualityFixtures.plan(
            sourceWidth: 3840, sourceHeight: 1608,
            recipe: .init(width: 1920, height: 804, bitrateKbps: 10_000),
            activeQuality: "1080p-high")
        let model = PlayerModel(title: "Film", subtitle: nil)
        model.update(qualityPreference: "1080p-high")
        model.update(plan: plan)

        #expect(model.selectedQualityTitle == "1080p High")
        #expect(model.selectedQualityOptionID == "1080p-high")
        #expect(model.activeQuality == "1080p-high")
        #expect(model.deliveredQualitySummary == "1920×804 · 10 Mbps")
        #expect(model.deliveredQualitySummary != "1920×1080 · 10 Mbps")
    }

    /// A manual rung whose resolution was held down to another menu entry
    /// keeps the viewer's preset as the selection label, while the delivered
    /// entry the server named is the row the menu lights (§10).
    @Test
    func aHeldManualRungLightsTheDeliveredEntryWithoutRenamingTheSelection() {
        let plan = PlaybackQualityFixtures.plan(
            sourceWidth: 3840, sourceHeight: 2160,
            recipe: .init(width: 1280, height: 720, bitrateKbps: 2000),
            activeQuality: "720p-medium")
        let model = PlayerModel(title: "Film", subtitle: nil)
        model.update(qualityPreference: "1080p-high")
        model.update(plan: plan)

        #expect(model.selectedQualityTitle == "1080p High")
        #expect(model.selectedQualityOptionID == "720p-medium")
        #expect(model.activeQuality == "720p-medium")
        #expect(model.deliveredQualitySummary == "1280×720 · 2 Mbps")
    }

    /// Auto marks itself even when `active_quality` names the rung the server
    /// chose, and still shows the delivered dimensions and bitrate.
    @Test
    func autoStaysSelectedWhenTheServerNamesTheDeliveredRung() {
        let plan = PlaybackQualityFixtures.plan(
            sourceWidth: 1920, sourceHeight: 1080,
            recipe: .init(width: 1280, height: 720, bitrateKbps: 2000),
            activeQuality: "720p-medium")
        let model = PlayerModel(title: "Film", subtitle: nil)
        model.update(plan: plan)

        #expect(model.qualityPreference == "auto")
        #expect(model.selectedQualityTitle == "Auto")
        #expect(model.selectedQualityOptionID == "auto")
        #expect(model.deliveredQualitySummary == "1280×720 · 2 Mbps")

        model.update(qualityPreference: "original")
        #expect(model.selectedQualityTitle == "Auto")
        #expect(model.selectedQualityOptionID == "auto")
    }

    /// Odd-sized sources decode from the server's response and display the
    /// even-sized output the planner actually encodes, including a rate below
    /// 1,000 kbps.
    @Test
    func anOddSizedSourceDisplaysTheServersEvenSizedOutput() throws {
        let json = PlaybackQualityFixtures.oddSourceDecisionJSON
        let decision = try PlaybackContractDecoder.decodeDecision(Data(json.utf8))
        let plan = try #require(decision.plan)
        #expect(plan.source?.width == 1919 && plan.source?.height == 1079)
        #expect(plan.effectiveRecipe?.width == 850 && plan.effectiveRecipe?.height == 478)
        #expect((plan.effectiveRecipe?.width ?? 1) % 2 == 0)
        #expect((plan.effectiveRecipe?.height ?? 1) % 2 == 0)
        #expect(plan.activeQuality == "480p-low")

        let model = PlayerModel(title: "Film", subtitle: nil)
        model.update(qualityPreference: "480p-low")
        model.update(plan: plan)
        #expect(model.selectedQualityTitle == "480p Low")
        #expect(model.selectedQualityOptionID == "480p-low")
        #expect(model.deliveredQualitySummary == "850×478 · 600 kbps")
    }

    @Test
    func qualityBitratesUseMbpsAtThousandKbpsAndKbpsBelow() {
        #expect(PlayerModel.qualityBitrateLabel(nil) == nil)
        #expect(PlayerModel.qualityBitrateLabel(0) == nil)
        #expect(PlayerModel.qualityBitrateLabel(800) == "800 kbps")
        #expect(PlayerModel.qualityBitrateLabel(1500) == "1.5 Mbps")
        #expect(PlayerModel.qualityBitrateLabel(10_000) == "10 Mbps")
    }

    // MARK: - Session preference

    /// Choosing a quality updates the menu's selected preset immediately, and
    /// restoring quality returns the session to Auto.
    @Test
    func sessionSelectionUpdatesTheMenuPreference() async {
        let transport = ReacquireTransport()
        let engine = SessionEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = PlaybackCoordinator(
            transport: transport, engine: router,
            mediaBaseURL: URL(string: "https://silo.example.com")!)
        let model = PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1")
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator,
            nowPlaying: PlayerNowPlaying(), installationID: "install-1",
            transport: transport,
            capabilities: PlaybackConnectionInterruptionTests.capabilities,
            playbackContext: PlaybackConnectionInterruptionTests.context,
            clientFeatures: [], serverFeatures: [])
        defer { session.finish() }
        let request = StartRequest(
            installationID: "install-1", fileID: 42, profileID: "p",
            playbackAttemptID: "attempt-aaaaaaaa", clientFeatures: [],
            qualityPreference: nil, subtitleFidelityPreference: .compatible,
            startPositionSeconds: nil, progressPersistence: .server,
            audioTrack: nil, subtitleTrack: nil, metered: nil,
            bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
            capabilities: PlaybackConnectionInterruptionTests.capabilities,
            playbackContext: PlaybackConnectionInterruptionTests.context)

        await session.begin(request: request)
        #expect(model.qualityPreference == "auto")
        #expect(model.selectedQualityTitle == "Auto")

        session.select(quality: "1080p-high")
        #expect(model.qualityPreference == "1080p-high")
        await waitUntil { transport.replans.count >= 1 }
        #expect(transport.replans.last?.qualityPreference == "1080p-high")

        session.restoreQuality()
        #expect(model.qualityPreference == "auto")
        await waitUntil { transport.replans.count >= 2 }
        #expect(transport.replans.last?.qualityPreference == "auto")
    }
}

private enum PlaybackQualityFixtures {
    static let qualities: [QualityRung] = [
        QualityRung(label: "original", displayName: nil, height: 1080, bitrateKbps: 8000,
                    preservesSource: true),
        QualityRung(label: "1080p-high", displayName: "1080p High", height: 1080,
                    bitrateKbps: 10_000, preservesSource: false),
        QualityRung(label: "1080p-medium", displayName: "1080p Medium", height: 1080,
                    bitrateKbps: 6000, preservesSource: false),
        QualityRung(label: "720p-medium", displayName: "720p Medium", height: 720,
                    bitrateKbps: 2000, preservesSource: false),
        QualityRung(label: "480p-low", displayName: "480p Low", height: 480,
                    bitrateKbps: 800, preservesSource: false)
    ]

    static let oddSourceDecisionJSON = """
    {
      "outcome": "playable",
      "playback_plan": {
        "plan_id": "plan:odd",
        "plan_attempt_key": "v3:odd",
        "session_id": "session-1",
        "expires_at": "2030-01-01T00:00:00Z",
        "delivery": "server_transcode_hls",
        "stream": {
          "url": "/playback/transcode/session-1/master.m3u8",
          "protocol": "hls",
          "container": "hls",
          "mime_type": "application/vnd.apple.mpegurl",
          "headers": {},
          "header_refresh": "none"
        },
        "timeline": {
          "source_start_seconds": 0,
          "stream_origin_seconds": 0,
          "player_start_seconds": 0,
          "timeline_offset_seconds": 0,
          "can_seek_anywhere": true,
          "seek_restoration": "player_position"
        },
        "selected_tracks": {},
        "effective_recipe": {
          "video_codec": "h264",
          "audio_codec": "aac",
          "width": 850,
          "height": 478,
          "frame_rate": 24,
          "bitrate_kbps": 600,
          "dynamic_range": "sdr"
        },
        "available_qualities": [
          {"label": "original", "height": 1080, "bitrate_kbps": 30000, "preserves_source": true},
          {"label": "480p-low", "display_name": "480p Low", "height": 480, "bitrate_kbps": 800, "preserves_source": false}
        ],
        "active_quality": "480p-low",
        "degradation_warnings": [],
        "decision_reason": "quality_fixed_rung",
        "source": {
          "media_file_id": 42,
          "container": "mkv",
          "video_codec": "hevc",
          "width": 1919,
          "height": 1079,
          "bitrate_kbps": 30000,
          "dynamic_range": "sdr"
        }
      }
    }
    """

    struct RecipeSpec {
        let width: Int?
        let height: Int?
        let bitrateKbps: Int?
    }

    static func plan(
        sourceWidth: Int,
        sourceHeight: Int,
        recipe: RecipeSpec,
        activeQuality: String?
    ) -> PlaybackPlan {
        PlaybackPlan(
            planID: "plan:1", planAttemptKey: "v3:k", sessionID: "session-1",
            expiresAt: "2030-01-01T00:00:00Z", delivery: .transcodeHLS,
            stream: PlaybackStream(
                url: "/playback/transcode/session-1/master.m3u8",
                protocolName: "hls", container: "hls",
                mimeType: "application/vnd.apple.mpegurl",
                headers: [:], headerRefresh: .none),
            timeline: PlaybackTimeline(
                sourceStartSeconds: 0, streamOriginSeconds: 0, playerStartSeconds: 0,
                timelineOffsetSeconds: 0, canSeekAnywhere: true,
                seekRestoration: .playerPosition, seekWindowStartSeconds: nil,
                seekWindowEndSeconds: nil),
            selectedTracks: SelectedTracks(audio: nil, subtitle: nil),
            effectiveRecipe: EffectiveRecipe(
                videoCodec: "h264", audioCodec: "aac",
                width: recipe.width, height: recipe.height, frameRate: 24,
                bitrateKbps: recipe.bitrateKbps, dynamicRange: "sdr",
                audioChannels: 2, audioLayout: "stereo"),
            claims: nil,
            subtitle: SubtitleDecision(
                mode: .off, trackID: nil, artifact: nil, embedded: nil,
                hlsRendition: nil, inventory: []),
            subtitleFidelityPolicy: .allowSimplifiedRendering,
            availableQualities: Self.qualities,
            activeQuality: activeQuality,
            degradationWarnings: [],
            decisionReason: "quality_fixed_rung",
            requestedMediaFileID: 42, effectiveMediaFileID: 42,
            source: MediaSource(
                mediaFileID: 42, container: "mkv", videoCodec: "hevc",
                width: sourceWidth, height: sourceHeight, bitrateKbps: 30_000,
                dynamicRange: "sdr", durationSeconds: 3600),
            bandwidthLimit: nil, mediaTransport: .regular,
            playbackMethod: nil, adaptationReasons: [])
    }
}
