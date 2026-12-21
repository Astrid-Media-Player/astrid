//
//  PlaybackReplanRequestTests.swift
//  AstridTests
//
//  The replan body against the server's validator: fields the Go struct
//  requires on every replan, and the track identities it carries.
//

import Foundation
import Testing

@testable import Astrid

struct PlaybackReplanRequestTests {
    @Test
    func everyReplanCarriesTheRequiredMembers() throws {
        let body = Self.replan(operation: .failureRecovery, qualityPreference: nil).encoded()
        #expect(body["quality_preference"] as? String == "auto")
        let position = try #require(body["position_seconds"] as? Double)
        #expect(position >= 0)
        #expect(body["metered"] as? Bool == false)
        let tracks = try #require(body["selected_tracks"] as? [String: Any])
        #expect(tracks.isEmpty)
    }

    @Test
    func theReplanBodyCarriesTheChosenTracks() throws {
        let request = ReplanRequest(
            installationID: "install-1", sessionID: "session", operation: .trackChange,
            playbackAttemptID: "attempt-abcdefgh", replanRequestID: "replan-abcdefgh",
            failedPlanID: "plan:abc", planAttemptID: "plan-attempt-1", planAttemptKey: "v3:k",
            attemptedPlanKeys: [], attemptCount: 1, qualityPreference: nil, positionSeconds: 42,
            clientFeatures: [], failure: nil,
            selectedTracks: SelectedTracksSelection(
                audio: TrackSelection(id: "file:42:audio:1", index: 1),
                subtitle: TrackSelection(id: "file:42:subtitle:2", index: 2)),
            capabilities: Self.capabilities, playbackContext: Self.context)
        let tracks = try #require(request.encoded()["selected_tracks"] as? [String: Any])
        let audio = try #require(tracks["audio"] as? [String: Any])
        let subtitle = try #require(tracks["subtitle"] as? [String: Any])
        #expect(audio["id"] as? String == "file:42:audio:1")
        #expect(audio["index"] as? Int == 1)
        #expect(subtitle["id"] as? String == "file:42:subtitle:2")
        #expect(subtitle["index"] as? Int == 2)
    }

    private static func replan(operation: ReplanOperation, qualityPreference: String?) -> ReplanRequest {
        ReplanRequest(
            installationID: "install-1", sessionID: "session", operation: operation,
            playbackAttemptID: "attempt-abcdefgh", replanRequestID: "replan-abcdefgh",
            failedPlanID: "plan:abc", planAttemptID: "plan-attempt-1", planAttemptKey: "v3:k",
            attemptedPlanKeys: [], attemptCount: 1, qualityPreference: qualityPreference,
            positionSeconds: 12, clientFeatures: [], failure: nil, selectedTracks: nil,
            capabilities: Self.capabilities, playbackContext: Self.context)
    }

    private static let capabilities = ClientCapabilities(
        videoEvidence: .platformAttested, audioEvidence: .platformAttested,
        codecsVideo: ["h264"], codecsVideoHardware: ["h264"],
        codecsAudio: ["aac"], containers: ["mp4"], maxResolution: nil,
        hdr: false, hdrDetails: nil, videoDecode: [])

    private static let context = ClientPlaybackContext(
        formFactor: "desktop", appVersion: "1", appBuild: "1",
        devicePlatform: "macOS", deviceOSVersion: "15.8",
        output: nil, deliveries: [:])
}
