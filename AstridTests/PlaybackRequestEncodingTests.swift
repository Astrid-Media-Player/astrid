//
//  PlaybackRequestEncodingTests.swift
//  AstridTests
//
//  The bodies Astrid sends must match what Silo's own fixtures say a request
//  looks like, and its failure classification must match the status tables in
//  playback-protocol-v3.md §2.
//

import Foundation
import Testing

@testable import Astrid

struct PlaybackRequestEncodingTests {

    // MARK: - Start

    @Test
    func startBodyCarriesEveryRequiredMember() throws {
        let request = StartRequest(
            installationID: "install-1",
            fileID: 42, profileID: "profile-1",
            playbackAttemptID: "attempt-abcdefgh",
            clientFeatures: ["playback_plan_v3"],
            qualityPreference: "auto",
            subtitleFidelityPreference: .compatible,
            startPositionSeconds: 12.5,
            progressPersistence: .server,
            audioTrack: nil, subtitleTrack: nil,
            metered: false,
            bandwidthEstimateKbps: nil,
            bandwidthEstimateSource: nil,
            capabilities: Self.capabilities,
            playbackContext: Self.context)

        let body = request.encoded()
        #expect(body["protocol_version"] as? Int == 3)
        // A string on the wire: the v2 envelope refuses an integer.
        #expect(body["file_id"] as? String == "42")
        #expect(body["profile_id"] as? String == "profile-1")
        #expect(body["playback_attempt_id"] as? String == "attempt-abcdefgh")
        // Astrid chose `compatible` (PLAYBACK.md §7.4): it keeps ASS eligible
        // for HLS renditions, which `preserve` would not.
        #expect(body["subtitle_fidelity_preference"] as? String == "compatible")
        #expect(body["start_position"] as? Double == 12.5)
        // `server` is the default, so it is omitted rather than echoed.
        #expect(body["progress_persistence"] == nil)

        let capabilities = try #require(body["client_capabilities"] as? [String: Any])
        #expect(capabilities["video_evidence"] as? String == "platform_attested")
        let context = try #require(body["client_playback_context"] as? [String: Any])
        #expect(context["protocol_version"] as? Int == 3)
        #expect(context["app_version"] as? String == Self.context.appVersion)
        #expect(context["app_build"] as? String == Self.context.appBuild)
    }

    /// A start whose body the decoder can also read back is self-consistent;
    /// a shape mismatch here would surface as a 422 against a real server.
    @Test(arguments: [PlaybackContractFixture.startRequest, .directStartRequest, .bufferingStartRequest])
    func astridsClientBlocksMatchTheUpstreamRequestShape(_ fixture: PlaybackContractFixture) throws {
        let upstream = try Self.object(fixture)
        let upstreamContext = try #require(upstream["client_playback_context"] as? [String: Any])
        let upstreamDeliveries = try #require(upstreamContext["deliveries"] as? [String: Any])

        let context = Self.context.encoded()
        let deliveries = try #require(context["deliveries"] as? [String: Any])

        // Astrid negotiates the same delivery classes the contract keys on.
        for name in upstreamDeliveries.keys {
            #expect(deliveries[name] != nil, "Astrid omits the \(name) delivery class")
        }
    }

    /// Every mutation body carries the installation id the client read from
    /// capabilities. Without it the server cannot tell a stale client from a
    /// current one (§2).
    @Test
    func bothMutationsCarryTheInstallationID() {
        let start = StartRequest(
            installationID: "install-abc", fileID: 42, profileID: "p",
            playbackAttemptID: "attempt-abcdefgh", clientFeatures: [], qualityPreference: nil,
            subtitleFidelityPreference: .compatible, startPositionSeconds: nil,
            progressPersistence: .server, audioTrack: nil, subtitleTrack: nil, metered: nil,
            bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
            capabilities: Self.capabilities, playbackContext: Self.context)
        #expect(start.encoded()["installation_id"] as? String == "install-abc")

        let replan = Self.replan(operation: .trackChange, failure: nil, qualityPreference: nil)
        #expect(replan.encoded()["installation_id"] as? String == "install-abc")
    }

    @Test
    func aClientSelectedTrackSendsBothIdentityAndIndex() {
        let request = StartRequest(
            installationID: "install-1",
            fileID: 42, profileID: "p", playbackAttemptID: "attempt-abcdefgh",
            clientFeatures: [], qualityPreference: nil,
            subtitleFidelityPreference: .compatible, startPositionSeconds: 0,
            progressPersistence: .server,
            audioTrack: TrackSelection(id: "file:42:audio:1", index: 1),
            subtitleTrack: nil, metered: nil,
            bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
            capabilities: Self.capabilities, playbackContext: Self.context)
        let body = request.encoded()
        #expect(body["audio_track_id"] as? String == "file:42:audio:1")
        #expect(body["audio_track_index"] as? Int == 1)
    }

    /// Omission is a request, not a default: the server then resolves the
    /// profile's saved resume point (§2.2).
    @Test
    func anOmittedStartPositionAsksForTheSavedResumePoint() {
        let request = StartRequest(
            installationID: "install-1",
            fileID: 42, profileID: "p", playbackAttemptID: "attempt-abcdefgh",
            clientFeatures: [], qualityPreference: nil,
            subtitleFidelityPreference: .compatible, startPositionSeconds: nil,
            progressPersistence: .server, audioTrack: nil, subtitleTrack: nil,
            metered: nil, bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
            capabilities: Self.capabilities, playbackContext: Self.context)
        #expect(request.encoded()["start_position"] == nil)
    }

    /// The server validated a real start and answered with this list. Each of
    /// these is a member it requires that the published JSON Schema calls
    /// optional, so the only reliable account of the shape is the server's own.
    @Test
    func aStartBodyCarriesEveryMemberTheServerRequires() throws {
        let body = StartRequest(
            installationID: "install-1", fileID: 2044, profileID: "p",
            playbackAttemptID: "attempt-abcdefgh", clientFeatures: ["playback_plan_v3"],
            qualityPreference: nil, subtitleFidelityPreference: .compatible,
            startPositionSeconds: nil, progressPersistence: .server,
            audioTrack: nil, subtitleTrack: nil, metered: nil,
            bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
            capabilities: Self.capabilities, playbackContext: Self.context).encoded()

        // `file_id` is a string on the wire; an integer is `invalid_type`.
        #expect(body["file_id"] as? String == "2044")
        // Required, with `auto` as the documented meaning of no preference.
        #expect(body["quality_preference"] as? String == "auto")

        let capabilities = try #require(body["client_capabilities"] as? [String: Any])
        #expect(capabilities["hdr"] as? Bool == false)

        let context = try #require(body["client_playback_context"] as? [String: Any])
        let deliveries = try #require(context["deliveries"] as? [String: Any])
        for name in ["original_http", "progressive", "hls"] {
            let delivery = try #require(deliveries[name] as? [String: Any], "missing \(name)")
            for member in ["audio_passthrough_codecs", "features", "auth_header_refresh",
                           "validated_claims", "transformations"] {
                #expect(delivery[member] != nil, "\(name).\(member) is required")
            }
            let subtitles = try #require(delivery["subtitles"] as? [String: Any])
            for member in ["sidecar_text", "embedded_text", "ass_styling",
                           "embedded_bitmap", "sidecar_bitmap", "font_attachments"] {
                #expect(subtitles[member] != nil, "\(name).subtitles.\(member) is required")
            }
        }
    }

    // MARK: - Replan

    @Test(arguments: [PlaybackContractFixture.replanRequest, .bufferingReplanRequest])
    func replanBodyCarriesTheLoopGuard(_ fixture: PlaybackContractFixture) throws {
        let upstream = try Self.object(fixture)
        let keys = try #require(upstream["attempted_plan_keys"] as? [String])
        let count = try #require(upstream["attempt_count"] as? Int)

        let request = ReplanRequest(
            installationID: "install-1",
            sessionID: "session", operation: .failureRecovery,
            playbackAttemptID: "attempt-abcdefgh",
            replanRequestID: "replan-abcdefgh",
            failedPlanID: "plan:abc", planAttemptID: "plan-attempt-1",
            planAttemptKey: "v3:f0144c47fa349e3e",
            attemptedPlanKeys: keys, attemptCount: count,
            qualityPreference: nil, positionSeconds: 641.0,
            clientFeatures: [], failure: nil, selectedTracks: nil,
            capabilities: Self.capabilities, playbackContext: Self.context)

        let body = request.encoded()
        #expect(body["protocol_version"] as? Int == 3)
        #expect(body["operation"] as? String == "failure_recovery")
        #expect(body["attempted_plan_keys"] as? [String] == keys)
        #expect(body["attempt_count"] as? Int == count)
        #expect(body["replan_request_id"] as? String == "replan-abcdefgh")
        // The attempt key is echoed, never recomputed (§9).
        #expect(body["plan_attempt_key"] as? String == "v3:f0144c47fa349e3e")
    }

    /// A failure recovery must say how it failed; an intent operation must not
    /// carry a failure at all (§6).
    @Test
    func recoveryCarriesAClassificationAndIntentChangesDoNot() {
        let failure = PlaybackFailureReport(
            classification: "progressive_drop_repeated", message: "dropped twice", decoderName: nil)
        let recovery = Self.replan(operation: .failureRecovery, failure: failure, qualityPreference: nil)
        let failureBody = recovery.encoded()["failure"] as? [String: Any]
        #expect(failureBody?["classification"] as? String == "progressive_drop_repeated")
        #expect(failureBody?["message"] as? String == "dropped twice")

        let trackChange = Self.replan(operation: .trackChange, failure: nil, qualityPreference: nil)
        #expect(trackChange.encoded()["failure"] == nil)
    }

    @Test
    func aQualityChangeNamesItsRung() {
        let change = Self.replan(operation: .qualityChange, failure: nil, qualityPreference: "1080p-medium")
        #expect(change.encoded()["quality_preference"] as? String == "1080p-medium")
    }

    // MARK: - Progress and stop

    /// Progress position is a source position, and the sequence is what makes
    /// compare-and-set safe when samples cross on the wire.
    @Test
    func progressCarriesItsSequenceAndSourcePosition() {
        let sample = ProgressSample(
            installationID: "install-1", sequence: 17, positionSeconds: 641.0, isPaused: false)
        let body = sample.encoded()
        #expect(body["sequence"] as? Int64 == 17)
        #expect(body["position"] as? Double == 641.0)
        #expect(body["is_paused"] as? Bool == false)
        #expect(body["installation_id"] as? String == "install-1")
    }

    @Test
    func aStopWithoutAFinalSampleSendsNeitherHalfOfIt() {
        let stop = StopRequest(installationID: "install-1", stopID: "uuid", finalSample: nil)
        let body = stop.encoded()
        #expect(body["stop_id"] as? String == "uuid")
        #expect(body["sequence"] == nil)
        #expect(body["position"] == nil)
    }

    @Test
    func aStopWithAFinalSampleSendsBoth() {
        let sample = ProgressSample(
            installationID: "install-1", sequence: 3, positionSeconds: 90, isPaused: true)
        let body = StopRequest(installationID: "install-1", stopID: "uuid", finalSample: sample).encoded()
        #expect(body["sequence"] as? Int64 == 3)
        #expect(body["position"] as? Double == 90)
    }

    /// The server requires `stop_id` to be a canonical (lowercase) UUID; it
    /// answers `422 validation_failed` ("Expected a canonical UUID.") to
    /// Swift's uppercase `UUID().uuidString`, so the stop was rejected and
    /// the session never finalized on the server.
    @MainActor
    @Test
    func theStopIDIsACanonicalLowercaseUUID() {
        let model = PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1")
        let router = PlaybackEngineRouter(scriptedEngine: SessionIdentityEngine())
        let coordinator = PlaybackCoordinator(transport: SessionIdentityTransport(), engine: router,
                                              mediaBaseURL: URL(string: "https://silo.example.com")!)
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator, nowPlaying: PlayerNowPlaying(),
            installationID: "install-1", transport: SessionIdentityTransport(),
            capabilities: Self.capabilities, playbackContext: Self.context)
        #expect(session.stopID == session.stopID.lowercased())
        #expect(UUID(uuidString: session.stopID) != nil)
        #expect(session.stopID == UUID(uuidString: session.stopID)?.uuidString.lowercased())
    }

    /// Every `HDRCapabilitiesV3` member the server's request validation marks
    /// required is sent, even when false or empty: a replan that re-measured
    /// the output (a display change) was refused with `422 validation_failed`
    /// ("expected required property hdr10_plus / dolby_vision_profiles to be
    /// present") while the start sent no `hdr_details` at all.
    @Test
    func everyHDRDetailCarriesTheRequiredMembers() throws {
        let details = HDRDetails(hdr10: false, hlg: false).encoded()
        #expect(details["hdr10"] as? Bool == false)
        #expect(details["hdr10_plus"] as? Bool == false)
        #expect(details["hlg"] as? Bool == false)
        #expect(details["dolby_vision_profiles"] as? [Int] == [])

        // And the same members appear wherever the document embeds hdr_details:
        // the capability block and the context's output (with and without a
        // display record).
        let probe = PlaybackCapabilityProbe(
            decoder: DecodeCapabilities(videoCodecs: ["h264"], audioCodecs: ["aac"], containers: ["mp4"]),
            output: PlaybackOutput(hdrDetails: HDRDetails(hdr10: false, hlg: false),
                                   display: DisplayEvidence(hdrEvidence: .exact,
                                                            hdrTypes: HDRDetails(hdr10: false, hlg: false),
                                                            displayID: "1")),
            appVersion: "1", appBuild: "1", hlsEnabled: true)
        let capabilities = probe.capabilities(server: nil).encoded()
        let capabilityHDR = try #require(capabilities["hdr_details"] as? [String: Any])
        #expect(capabilityHDR["hdr10_plus"] as? Bool == false)
        #expect((capabilityHDR["dolby_vision_profiles"] as? [Int]) == [])
        let context = probe.context(server: nil).encoded()
        let output = try #require(context["output"] as? [String: Any])
        let outputHDR = try #require(output["hdr_details"] as? [String: Any])
        #expect(outputHDR["hdr10_plus"] as? Bool == false)
        #expect((outputHDR["dolby_vision_profiles"] as? [Int]) == [])
        let display = try #require(output["display"] as? [String: Any])
        let hdrTypes = try #require(display["hdr_types"] as? [String: Any])
        #expect(hdrTypes["hdr10_plus"] as? Bool == false)
        #expect((hdrTypes["dolby_vision_profiles"] as? [Int]) == [])
    }

    // MARK: - Failure classification (§2, §6.2)

    @Test
    func aMissingSessionStartsANewAttemptAndAnEndedOneDoesNot() {
        // 404: expired, stopped, or a server restart. Restart at the saved position.
        #expect(PlaybackAPIClient.mapFailure(status: 404, body: Data()) == .sessionGone)
        // 410: an administrator ended it. Leave playback.
        #expect(PlaybackAPIClient.mapFailure(status: 410, body: Data()) == .sessionEnded)
        // 410 with the paused-timeout type: leave, with a different notice.
        let paused = Self.problem("playback_session_paused_timeout", status: 410)
        #expect(PlaybackAPIClient.mapFailure(status: 410, body: paused) == .sessionPausedTimeout)
    }

    @Test
    func aStoreOutageIsRetryableRatherThanASessionEnd() {
        // A store outage during replan is 500 or 503, never 404 (§2.3).
        #expect(PlaybackAPIClient.mapFailure(status: 503, body: Data()) == .unavailable)
        #expect(PlaybackAPIClient.mapFailure(status: 500, body: Data()) == .unavailable)
        #expect(PlaybackAPIClient.mapFailure(status: 429, body: Data()) == .unavailable)
    }

    @Test
    func ownershipAndCredentialFailuresAreDistinct() {
        #expect(PlaybackAPIClient.mapFailure(status: 401, body: Data()) == .unauthorised(code: nil))
        let pin = Self.problem("profile_verification_required", status: 403)
        #expect(PlaybackAPIClient.mapFailure(status: 403, body: pin) == .profileVerificationRequired)
    }

    @Test
    func conflictingStateIsNotTreatedAsASessionEnd() {
        let changed = Self.problem("installation_changed", status: 409)
        #expect(PlaybackAPIClient.mapFailure(status: 409, body: changed) == .installationChanged)
        let idempotency = Self.problem("idempotency_conflict", status: 409)
        #expect(PlaybackAPIClient.mapFailure(status: 409, body: idempotency) == .idempotencyConflict)
    }

    @Test
    func aRefusedBodyIsAValidationFailure() {
        let failed = Self.problem("validation_failed", status: 422)
        guard case .validation = PlaybackAPIClient.mapFailure(status: 422, body: failed) else {
            Issue.record("422 should be a validation failure")
            return
        }
    }

}

// MARK: - Session identity helpers

/// Minimal stubs for the `PlayerSession` identity checks: the session needs a
/// transport and an engine to exist, and never starts anything here.
@MainActor
private final class SessionIdentityEngine: PlaybackEngine {
    func load(_ plan: PlaybackPlan, mediaURL: URL) async throws {}
    func seek(toPlayerPosition seconds: Double) async {}
    func play() {}
    func pause() {}
    func currentPlayerPosition() -> Double { 0 }
    func audioTrackOptions() async -> [AudioTrackOption] { [] }
    func selectSubtitle(_ track: SubtitleTrack?) async {}
    func selectAudio(_ track: TrackIdentity?) async {}
    func observe(_ handler: @escaping @Sendable (PlaybackEngineEvent) -> Void) {}
}

private final class SessionIdentityTransport: PlaybackTransport, @unchecked Sendable {
    func capabilities() async throws -> PlaybackCapabilities { throw PlaybackTransportError.unavailable }
    func start(_ request: StartRequest) async throws -> PlaybackDecision { throw PlaybackTransportError.unavailable }
    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision { throw PlaybackTransportError.unavailable }
    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt {
        throw PlaybackTransportError.unavailable
    }
    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        throw PlaybackTransportError.unavailable
    }
    func reportRouteEvent(_ event: RouteEvent) async throws { throw PlaybackTransportError.unavailable }
    func fetchSubtitle(artifactURL: String) async throws -> Data { throw PlaybackTransportError.unavailable }
}

// MARK: - Fixtures

extension PlaybackRequestEncodingTests {

    private static func replan(
        operation: ReplanOperation,
        failure: PlaybackFailureReport?,
        qualityPreference: String?
    ) -> ReplanRequest {
        ReplanRequest(
            installationID: "install-abc",
            sessionID: "session", operation: operation,
            playbackAttemptID: "attempt-abcdefgh", replanRequestID: "replan-abcdefgh",
            failedPlanID: "plan:abc", planAttemptID: "plan-attempt-1",
            planAttemptKey: "v3:f0144c47fa349e3e",
            attemptedPlanKeys: [], attemptCount: 1,
            qualityPreference: qualityPreference, positionSeconds: 100,
            clientFeatures: [], failure: failure, selectedTracks: nil,
            capabilities: capabilities, playbackContext: context)
    }

    private static func problem(_ code: String, status: Int) -> Data {
        let document: [String: Any] = [
            "type": "https://siloserver.org/docs/api/v2/problems/\(code)",
            "title": "Refused",
            "status": status,
            "detail": "detail",
            "instance": "/api/v2/playback"
        ]
        return (try? JSONSerialization.data(withJSONObject: document)) ?? Data()
    }

    private static func object(_ fixture: PlaybackContractFixture) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: try fixture.data()) as? [String: Any])
    }

    static let capabilities = ClientCapabilities(
        videoEvidence: .platformAttested,
        audioEvidence: .platformAttested,
        codecsVideo: ["h264", "hevc"],
        codecsVideoHardware: ["h264", "hevc"],
        codecsAudio: ["aac", "ac3", "eac3", "flac", "alac", "mp3"],
        containers: ["mp4", "mov", "m4v"],
        maxResolution: "2160p",
        hdr: false,
        hdrDetails: nil,
        videoDecode: [
            VideoDecodeCapability(codec: "h264", decoderName: "VideoToolbox", profiles: [], levels: [],
                                  maxWidth: 4096, maxHeight: 2304,
                                  maxFrameRate: 30, bitDepths: [8],
                                  maxBitrateKbps: nil, hardware: true),
            VideoDecodeCapability(codec: "hevc", decoderName: "VideoToolbox", profiles: [], levels: [],
                                  maxWidth: 4096, maxHeight: 2304,
                                  maxFrameRate: 60, bitDepths: [8, 10],
                                  maxBitrateKbps: nil, hardware: true)
        ])

    /// One delivery class with every member the server requires.
    static func delivery(
        containers: [String],
        embeddedText: Bool,
        features: [String]
    ) -> DeliveryCapability {
        DeliveryCapability(
            enabled: true, supportedOnDevice: true, containers: containers,
            videoCodecs: ["h264", "hevc"], audioDecodeCodecs: ["aac", "ac3", "eac3"],
            audioPassthroughCodecs: [],
            subtitles: SubtitleCapabilities(
                sidecarText: true, embeddedText: embeddedText, assStyling: false,
                embeddedBitmap: false, sidecarBitmap: false, fontAttachments: false),
            features: features, authHeaderRefresh: false,
            validatedClaims: [], transformations: [])
    }

    static let context = ClientPlaybackContext(
        formFactor: "desktop",
        appVersion: "1.0",
        appBuild: "007-beta",
        devicePlatform: "macOS",
        deviceOSVersion: "15.8",
        output: nil,
        deliveries: [
            "original_http": Self.delivery(
                containers: ["mp4", "mov", "m4v"], embeddedText: true, features: []),
            "progressive": Self.delivery(containers: ["mp4"], embeddedText: false, features: []),
            "hls": Self.delivery(
                containers: ["hls"], embeddedText: false,
                features: ["hls_variable_substitution_v1", "hls_transport_marker_v1"])
        ])
}
