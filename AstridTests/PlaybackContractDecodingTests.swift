//
//  PlaybackContractDecodingTests.swift
//  AstridTests
//
//  Decodes Silo Server's own playback protocol v3 golden fixtures. They are
//  normative: playback-protocol-v3.md says "where this document and a client
//  implementation disagree, the client is wrong."
//

import Foundation
import Testing

@testable import Astrid

struct PlaybackContractDecodingTests {

    @Test func localRangeRequiresACompatibleSource() throws {
        func resolve(_ range: String, profile: Int = 8, id: Int = 1, proven: Bool = true,
                     reason: String = "client_managed_dynamic_range") throws -> LocalHDRPlayback {
            var root = try object(.decision)
            var plan = try #require(root["playback_plan"] as? [String: Any])
            plan["source"] = ["media_file_id": "42", "video_codec": "hevc", "container": "mkv",
                              "dynamic_range": range, "dolby_vision_profile": profile, "dv_bl_compat_id": id,
                              "dv_base_layer_proven": proven, "dv_enhancement_layer": "none"]
            plan["decision_reason"] = reason
            root["playback_plan"] = plan
            let decision = try PlaybackContractDecoder.decodeDecision(JSONSerialization.data(withJSONObject: root))
            return try #require(decision.plan).localHDRPlayback
        }
        for range in ["hdr10", "hdr10_plus", "hlg"] {
            #expect(try resolve(range) == .automaticToneMapping)
        }
        #expect(try resolve("dolby_vision") == .baseLayer)
        #expect(try resolve("dolby_vision", id: 4, reason: "client_dv8_base_layer") == .baseLayer)
        #expect(try resolve("dolby_vision", profile: 5) == .unsupported)
        #expect(try resolve("dolby_vision", proven: false) == .unsupported)
        #expect(try resolve("dolby_vision", id: 2) == .unsupported)
        #expect(try resolve("hdr_unknown") == .unsupported)
        #expect(try resolve("sdr", reason: "validated_original_playback") == .standard)
    }

    // MARK: - Every decision decodes

    @Test(arguments: PlaybackContractFixture.decisions)
    func everyDecisionFixtureDecodes(_ fixture: PlaybackContractFixture) throws {
        let decision = try PlaybackContractDecoder.decodeDecision(try fixture.data())
        guard let plan = decision.plan else {
            Issue.record("\(fixture.rawValue) should be playable, not terminal")
            return
        }
        #expect(!plan.planID.isEmpty)
        #expect(!plan.planAttemptKey.isEmpty)
        #expect(!plan.sessionID.isEmpty)
        #expect(plan.delivery != .unrecognised(""))
        #expect(plan.subtitle.inventory.count >= 1 || plan.subtitle.isOff)
    }

    /// Plan identity is server-owned and opaque: the client echoes it, never
    /// recomputes it (§9).
    @Test(arguments: PlaybackContractFixture.decisions)
    func planIdentityIsCarriedVerbatim(_ fixture: PlaybackContractFixture) throws {
        let plan = try #require(PlaybackContractDecoder.decodeDecision(try fixture.data()).plan)
        #expect(plan.planAttemptKey.hasPrefix("v3:"))
        #expect(plan.planID.hasPrefix("plan:"))
    }

    // MARK: - Timeline (§5)

    @Test
    func directPlanUsesThePlayerClockThroughout() throws {
        let plan = try plan(.decision)
        // Direct and transcoded routes hand the player a complete timeline.
        #expect(plan.timeline.streamOriginSeconds == 0)
        #expect(plan.timeline.timelineOffsetSeconds == 0)
        #expect(plan.timeline.playerStartSeconds == plan.timeline.sourceStartSeconds)
        #expect(plan.timeline.seekRestoration == .playerPosition)
        #expect(plan.timeline.canSeekAnywhere)
        #expect(plan.timeline.canSeekLocally(toSourcePosition: 4000))
    }

    @Test
    func aPlayerPositionMapsToASourcePositionByOffset() throws {
        let plan = try plan(.decision)
        #expect(plan.timeline.sourcePosition(forPlayerPosition: 100) == 100 + plan.timeline.timelineOffsetSeconds)
        #expect(plan.timeline.playerPosition(forSourcePosition: 100) == 100 - plan.timeline.timelineOffsetSeconds)
    }

    /// A copy remux starts on a keyframe before the requested position: the
    /// offset is non-zero and the window is open, so every seek goes back
    /// through the server as a reanchor.
    @Test
    func aServerAnchoredTimelineRefusesLocalSeeks() {
        let timeline = PlaybackTimeline(
            sourceStartSeconds: 600, streamOriginSeconds: 588.2,
            playerStartSeconds: 11.8, timelineOffsetSeconds: 588.2,
            canSeekAnywhere: false, seekRestoration: .sourcePosition,
            seekWindowStartSeconds: 588.2, seekWindowEndSeconds: nil)
        #expect(!timeline.canSeekLocally(toSourcePosition: 700))
        #expect(timeline.sourcePosition(forPlayerPosition: 11.8) == 600)
    }

    @Test
    func aClosedWindowStillRestrictsSeeks() {
        let timeline = PlaybackTimeline(
            sourceStartSeconds: 10, streamOriginSeconds: 5,
            playerStartSeconds: 5, timelineOffsetSeconds: 5,
            canSeekAnywhere: false, seekRestoration: .sourcePosition,
            seekWindowStartSeconds: 5, seekWindowEndSeconds: 60)
        #expect(timeline.canSeekLocally(toSourcePosition: 30))
        #expect(!timeline.canSeekLocally(toSourcePosition: 90))
        #expect(!timeline.canSeekLocally(toSourcePosition: 2))
    }

    /// The full runtime is not reduced by a mid-file start and not adjusted by
    /// the offset (§5). The fixture starts at 12.5 s of a 7200 s title.
    @Test
    func sourceDurationIsTheFullRuntimeNotTheRemainder() throws {
        let plan = try plan(.decision)
        #expect(plan.sourceDurationSeconds == 7200)
        #expect(plan.timeline.sourceStartSeconds == 12.5)
        #expect(plan.sourceDurationSeconds != 7200 - plan.timeline.sourceStartSeconds)
    }

    @Test
    func anUnknownDurationIsAbsentRatherThanZero() throws {
        var root = try object(.decision)
        var planRoot = try #require(root["playback_plan"] as? [String: Any])
        var source = try #require(planRoot["source"] as? [String: Any])
        source.removeValue(forKey: "duration_seconds")
        planRoot["source"] = source
        root["playback_plan"] = planRoot

        let plan = try #require(PlaybackContractDecoder.decodeDecision(
            try JSONSerialization.data(withJSONObject: root)).plan)
        #expect(plan.sourceDurationSeconds == nil)
    }

    // MARK: - Delivery and stream (§4, §4.2)

    @Test
    func directPlanReportsOriginalHTTPServedOverHTTP() throws {
        let plan = try plan(.decision)
        #expect(plan.delivery == .originalHTTP)
        #expect(!plan.delivery.isHLS)
        #expect(plan.stream.protocolName == "http_progressive")
        #expect(plan.stream.headerRefresh == .none)
        // Relative and credential-free: Astrid adds the header itself (§4.1).
        #expect(plan.stream.url.hasPrefix("/stream/"))
        #expect(!plan.stream.url.contains("st="))
    }

    @Test(arguments: [PlaybackContractFixture.hlsRenditionDecision,
                      PlaybackContractFixture.hlsRenditionsAllDecision,
                      PlaybackContractFixture.learnedLimitDecision])
    func hlsPlansPointAtAManifest(_ fixture: PlaybackContractFixture) throws {
        let plan = try plan(fixture)
        #expect(plan.delivery.isHLS)
        #expect(plan.stream.protocolName == "hls")
        #expect(plan.stream.url.hasSuffix("master.m3u8"))
    }

    // MARK: - Subtitles (§8)

    /// The combined ordinal space is dense and gap-free. A burn-in-only track
    /// keeps its ordinal rather than being omitted, so counting URLs to find the
    /// next track would misaddress it.
    @Test
    func theSubtitleOrdinalSpaceIsDenseAndKeepsBurnInOnlyTracks() throws {
        let inventory = try plan(.decision).subtitle.inventory
        #expect(inventory.map(\.combinedIndex) == Array(0..<inventory.count))

        let french = try #require(inventory.first { $0.language == "fre" })
        #expect(french.delivery == .burnInOnly)
        #expect(french.url == nil)
        // Its ordinal is still occupied and later downloaded tracks follow it.
        #expect(french.combinedIndex == 3)
        #expect(inventory.map(\.combinedIndex).max() == 4)
    }

    /// With subtitles off there is no selection and no artifact. Inventory URLs
    /// are independent of that: a start that resolves to `off` still publishes
    /// every sidecar entry, so a client can build its whole menu without asking
    /// for a selection it does not want.
    @Test
    func subtitlesOffCarriesNoSelection() throws {
        let plan = try plan(.learnedLimitDecision)
        #expect(plan.subtitle.mode == .off)
        #expect(plan.subtitle.isOff)
        #expect(plan.subtitle.trackID == nil)
        #expect(plan.subtitle.artifact == nil)
        #expect(plan.subtitle.embedded == nil)
    }

    @Test
    func aPlanPublishesFetchableSubtitleURLsWhicheverTrackIsSelected() throws {
        let plan = try plan(.decision)
        // Off is not what this fixture says; the point is that every sidecar
        // entry has a URL regardless of which one the plan selected.
        let sidecars = plan.subtitle.inventory.filter { $0.delivery == .sidecar }
        #expect(!sidecars.isEmpty)
        #expect(sidecars.allSatisfy { $0.url != nil })
        for track in plan.subtitle.inventory where track.delivery != .sidecar {
            #expect(track.url == nil)
        }
    }

    @Test
    func anUnrenderableTrackKeepsItsOrdinal() throws {
        var root = try object(.decision)
        var planRoot = try #require(root["playback_plan"] as? [String: Any])
        var subtitle = try #require(planRoot["subtitle"] as? [String: Any])
        var inventory = try #require(subtitle["inventory"] as? [[String: Any]])
        inventory[3]["unplayable"] = true
        subtitle["inventory"] = inventory
        planRoot["subtitle"] = subtitle
        root["playback_plan"] = planRoot

        let decoded = try #require(PlaybackContractDecoder.decodeDecision(
            try JSONSerialization.data(withJSONObject: root)).plan)
        #expect(decoded.subtitle.inventory[3].isUnplayable)
        #expect(decoded.subtitle.inventory[3].combinedIndex == 3)
        #expect(decoded.subtitle.inventory.map(\.combinedIndex) == Array(0..<5))
    }

    @Test
    func nativeEmbeddedSelectionCarriesExactIdentity() throws {
        let plan = try plan(.nativeDecision)
        #expect(plan.delivery == .originalHTTP)
        let embedded = try #require(plan.subtitle.embedded)
        #expect(embedded.streamIndex == 3)
        #expect(embedded.containerTrackID == "4")
        #expect(plan.subtitle.trackID == "file:42:subtitle:1")

        let native = try #require(plan.subtitle.inventory.first { $0.isNativelySelectable })
        #expect(native.containerTrackID == "4")
    }

    @Test
    func anHLSRenditionNamesItsGroupAndPosition() throws {
        let plan = try plan(.hlsRenditionsAllDecision)
        let rendition = try #require(plan.subtitle.hlsRendition)
        #expect(rendition.groupID == "subs")
        #expect(!rendition.name.isEmpty)

        let listed = plan.subtitle.inventory.compactMap(\.hlsRendition)
        #expect(listed.count == 2)
        #expect(listed.map(\.index) == [1, 2])
    }

    @Test
    func trackIdentitiesUseTheDocumentedCombinedForm() throws {
        let plan = try plan(.decision)
        let audio = try #require(plan.selectedTracks.audio)
        #expect(audio.id == "file:42:audio:0")
        #expect(audio.index == 0)
    }

    @Test
    func realtimeSubtitleInventoryFixtureMatchesThePlanShape() throws {
        let root = try JSONSerialization.jsonObject(
            with: try PlaybackContractFixture.subtitleInventory.data()) as? [String: Any]
        let inventory = try #require(root?["inventory"] as? [Any])
        let tracks = inventory.compactMap { PlaybackContractDecoder.decodeSubtitleTrack($0) }
        #expect(tracks.count == inventory.count)
        #expect(tracks.map(\.combinedIndex) == Array(0..<tracks.count))
    }

    // MARK: - Quality (§10)

    @Test
    func theQualityMenuIsRenderedVerbatim() throws {
        let plan = try plan(.hlsRenditionsAllDecision)
        #expect(!plan.availableQualities.isEmpty)
        let source = try #require(plan.availableQualities.first { $0.preservesSource })
        #expect(source.label == "original")
        #expect(plan.activeQuality != nil)
    }

    @Test
    func aPlanWithoutActiveQualitySaysNothing() throws {
        // Absent means no entry, not an older server (§10, plan_active_quality_v1).
        let plan = try plan(.decision)
        #expect(plan.activeQuality == nil)
    }

    // MARK: - Terminals (§2.2, §7.3)

    @Test
    func aTerminalIsADecisionNotATransportError() throws {
        let body: [String: Any] = [
            "protocol_version": 3,
            "outcome": "adaptation_unavailable",
            "terminal": ["reason": "source_unreadable",
                         "message": "The file could not be read.",
                         "retryable": false]
        ]
        let decision = try PlaybackContractDecoder.decodeDecision(
            try JSONSerialization.data(withJSONObject: body))
        #expect(decision.plan == nil)
        let terminal = try #require(decision.terminal)
        #expect(terminal.reason == "source_unreadable")
        #expect(!terminal.isRetryable)
    }

    @Test
    func aRetryableTerminalSaysRetryingCouldHelp() throws {
        let body: [String: Any] = [
            "outcome": "adaptation_unavailable",
            "terminal": ["reason": "source_metadata_incomplete", "message": "Not probed yet.", "retryable": true]
        ]
        let decision = try PlaybackContractDecoder.decodeDecision(
            try JSONSerialization.data(withJSONObject: body))
        #expect(decision.terminal?.isRetryable == true)
    }

    @Test
    func anUnknownOutcomeIsRejected() throws {
        let body = try JSONSerialization.data(withJSONObject: ["outcome": "who_knows"])
        #expect(throws: PlaybackContractError.unknownOutcome("who_knows")) {
            _ = try PlaybackContractDecoder.decodeDecision(body)
        }
    }

    @Test
    func aPlayableOutcomeWithoutAPlanIsMalformed() throws {
        let body = try JSONSerialization.data(withJSONObject: ["outcome": "playable"])
        #expect(throws: PlaybackContractError.self) {
            _ = try PlaybackContractDecoder.decodeDecision(body)
        }
    }

    // MARK: - Forward compatibility

    /// Clients must not branch on values they do not know (§7.2), and a newer
    /// server adding a warning must not stop playback.
    @Test
    func anUnknownDegradationWarningDoesNotStopPlayback() throws {
        var root = try object(.decision)
        var planRoot = try #require(root["playback_plan"] as? [String: Any])
        planRoot["degradation_warnings"] = [
            ["code": "some_future_warning", "message": "Added later."]
        ]
        root["playback_plan"] = planRoot

        let plan = try #require(PlaybackContractDecoder.decodeDecision(
            try JSONSerialization.data(withJSONObject: root)).plan)
        #expect(plan.degradationWarnings == [.other("some_future_warning")])
    }

    @Test
    func warningsCarryTheirMessage() throws {
        var root = try object(.directDecision)
        var planRoot = try #require(root["playback_plan"] as? [String: Any])
        planRoot["degradation_warnings"] = [
            ["code": "subtitle_track_unavailable", "message": "Japanese is not on this version."]
        ]
        root["playback_plan"] = planRoot

        let plan = try #require(PlaybackContractDecoder.decodeDecision(
            try JSONSerialization.data(withJSONObject: root)).plan)
        #expect(plan.degradationWarnings == [
            .subtitleTrackUnavailable(message: "Japanese is not on this version.")
        ])
    }

    @Test
    func anUnknownDeliveryIsNotMistakenForAKnownOne() throws {
        let delivery = PlaybackDelivery(rawValue: "server_future_hls")
        #expect(delivery == .unrecognised("server_future_hls"))
        #expect(!delivery.isHLS)
    }

    // MARK: - Capabilities

    @Test
    func capabilityFixtureDecodesNegotiationFacts() throws {
        let capabilities = try PlaybackContractDecoder.decodeCapabilities(
            try PlaybackContractFixture.capabilities.data())
        #expect(capabilities.supportsProtocolV3)
        #expect(capabilities.isAvailable)
        #expect(capabilities.has(.headerAuthenticatedMedia))
        #expect(capabilities.has(.seekReanchor))
        #expect(capabilities.canDeliver(.originalHTTP))
    }

    @Test
    func aServerWithoutPlaybackIsNotTreatedAsAvailable() throws {
        // The v2 envelope answers `not_configured` with `allowed: false` when a
        // server has no playback wired (playback-api.md, "Capabilities").
        let body: [String: Any] = [
            "installation_id": "x", "state": "not_configured",
            "allowed": false, "protocol_versions": [3],
            "features": [], "deliveries": []
        ]
        let capabilities = try PlaybackContractDecoder.decodeCapabilities(
            try JSONSerialization.data(withJSONObject: body))
        #expect(!capabilities.isAvailable)
    }

    // MARK: - Helpers

    private func plan(_ fixture: PlaybackContractFixture) throws -> PlaybackPlan {
        try #require(PlaybackContractDecoder.decodeDecision(try fixture.data()).plan)
    }

    private func object(_ fixture: PlaybackContractFixture) throws -> [String: Any] {
        let root = try #require(JSONSerialization.jsonObject(with: try fixture.data()) as? [String: Any])
        _ = root.count
        return root
    }
}
