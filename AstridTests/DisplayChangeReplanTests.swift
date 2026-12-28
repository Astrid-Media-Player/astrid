//
//  DisplayChangeReplanTests.swift
//  AstridTests
//
//  Display changes and output_change replans: one replan per measured output,
//  no duplicate replans, feature gating and refusal handling.
//

import AppKit
import Foundation
import Testing

@testable import Astrid

// MARK: - Display changes and output_change replans

@MainActor
struct DisplayChangeReplanTests {
    private let baseURL = URL(string: "https://silo.example.com")!

    private static let capabilities = ClientCapabilities(
        videoEvidence: .platformAttested, audioEvidence: .platformAttested,
        codecsVideo: ["h264"], codecsVideoHardware: ["h264"],
        codecsAudio: ["aac"], containers: ["mp4"], maxResolution: nil,
        hdr: false, hdrDetails: nil, videoDecode: [])

    /// A context whose measured output differs from `PlaybackOutputProbe`'s
    /// answer for every screen, so `noteDisplayChanged` sees a change: the
    /// probe only emits a nil or an exact panel record.
    private static let mismatchedContext = ClientPlaybackContext(
        formFactor: "desktop", appVersion: "1", appBuild: "1",
        devicePlatform: "macOS", deviceOSVersion: "15.8",
        output: nil, deliveries: [:])

    private func makeSession(
        transport: ReacquireTransport,
        engine: SessionEngine,
        serverFeatures: Set<String>
    ) -> SessionHarness {
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = PlaybackCoordinator(transport: transport, engine: router, mediaBaseURL: baseURL)
        let model = PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1")
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator, nowPlaying: PlayerNowPlaying(),
            installationID: "install-1", transport: transport,
            capabilities: Self.capabilities, playbackContext: Self.mismatchedContext,
            clientFeatures: [], serverFeatures: serverFeatures)
        return SessionHarness(session: session, model: model, coordinator: coordinator, engine: engine)
    }

    private func startWatching(
        serverFeatures: Set<String> = ["output_change_v1"]
    ) async -> (SessionHarness, ReacquireTransport) {
        let transport = ReacquireTransport()
        let engine = SessionEngine()
        let harness = makeSession(transport: transport, engine: engine, serverFeatures: serverFeatures)
        let plan = ReacquireTransport.plan(position: 500)
        harness.coordinator.beginNewAttempt(attemptID: "attempt-aaaaaaaa")
        _ = try? await harness.coordinator.adopt(.playable(plan))
        harness.model.update(plan: plan)
        harness.model.update(positionSeconds: 500)
        harness.coordinator.notePlayerPosition(500)
        harness.model.update(wantsToPlay: true)
        harness.model.update(stage: .playing)
        return (harness, transport)
    }

    /// `eligibleForHDRPlayback` is true for a Mac with an HDR display attached,
    /// even while the player is on an SDR one beside it.
    @Test
    func anSDRDisplayBesideAnHDROneClaimsNoHDR() {
        let decoder = DecodeCapabilities(
            videoCodecs: ["h264", "hevc"], audioCodecs: ["aac"], containers: ["mp4"])
        let output = PlaybackOutputProbe(
            maximumEDR: 1, maximumPotentialEDR: 1, referenceEDR: 0, displayID: "2",
            isEligibleForHDRPlayback: true).output(decoder: decoder)
        #expect(output.hdrDetails?.hdr10 == false)
        #expect(output.hdrDetails?.hlg == false)
        #expect(output.display?.hdrEvidence == .exact)
    }

    /// A display move whose measured output differs from the negotiated one
    /// sends one `output_change` replan. Further notifications that measure the
    /// same output (a full-screen transition fires several) do not queue
    /// duplicates.
    @Test
    func aDisplayMoveSendsOneOutputChangeReplanPerOutput() async {
        let (harness, transport) = await startWatching()
        defer { harness.session.finish() }

        harness.session.noteDisplayChanged(screen: NSScreen.main)
        harness.session.noteDisplayChanged(screen: NSScreen.main)
        harness.session.noteDisplayChanged(screen: NSScreen.main)
        await waitUntil { transport.replans.count >= 1 }
        try? await Task.sleep(for: .milliseconds(60))

        #expect(transport.replans.count == 1)
        #expect(transport.replans.first?.operation == .outputChange)
        #expect(harness.coordinator.currentPlan != nil)
    }

    /// The output the session has already measured is not renegotiated: a
    /// screen-change notification that measures the same output does nothing.
    @Test
    func theSameOutputSendsNoSecondReplan() async {
        let (harness, transport) = await startWatching()
        defer { harness.session.finish() }

        harness.session.noteDisplayChanged(screen: NSScreen.main)
        await waitUntil { transport.replans.count == 1 }
        try? await Task.sleep(for: .milliseconds(40))
        harness.session.noteDisplayChanged(screen: NSScreen.main)
        try? await Task.sleep(for: .milliseconds(60))

        #expect(transport.replans.count == 1)
    }

    /// A server without `output_change_v1` keeps its route whatever the output
    /// says: no replan is attempted (protocol §2.1).
    @Test
    func aServerWithoutOutputChangeKeepsTheActiveRoute() async {
        let (harness, transport) = await startWatching(serverFeatures: [])
        defer { harness.session.finish() }

        harness.session.noteDisplayChanged(screen: NSScreen.main)
        try? await Task.sleep(for: .milliseconds(60))

        #expect(transport.replans.isEmpty)
    }

    /// A refused `output_change` replan (a validation refusal after a display
    /// move) keeps the playing plan and does not end the session with
    /// "Playback was stopped on the server."
    @Test
    func aRefusedOutputChangeKeepsPlaybackInsteadOfLeavingTheSession() async {
        let (harness, transport) = await startWatching()
        defer { harness.session.finish() }
        transport.replanError = PlaybackTransportError.validation(message: "Request refused.")
        let plan = harness.coordinator.currentPlan

        harness.session.noteDisplayChanged(screen: NSScreen.main)
        await waitUntil { transport.replans.count >= 1 }
        try? await Task.sleep(for: .milliseconds(80))

        #expect(harness.coordinator.currentPlan == plan)
        #expect(harness.model.notice != .endedByAdministrator)
        if case .ended = harness.model.stage {
            Issue.record("a refused output refresh ended the session")
        }
        // A later display move can try the refresh again.
        #expect(harness.session.lastOutputChangeContext == nil)
    }

    /// Buffered media keeps playing when a display move cannot reach the
    /// server. Media already waiting on the link still reconnects.
    @Test
    func anUnreachableOutputRefreshOnlyReconnectsWaitingMedia() async {
        let (harness, transport) = await startWatching()
        defer { harness.session.finish() }
        transport.replanError = .network(URLError(.notConnectedToInternet))
        for stage in [PlayerModel.Stage.playing, .paused] {
            harness.model.update(stage: stage)
            harness.session.requestReplan(operation: .outputChange)
            await harness.session.replanTask?.value
            #expect(harness.model.stage == stage)
            #expect(!harness.session.reconnecting)
        }
        harness.model.update(stage: .rebuffering)
        harness.session.requestReplan(operation: .outputChange)
        await harness.session.replanTask?.value
        #expect(harness.session.reconnecting)
        harness.session.stopReconnectCycle()
    }

    @Test
    func pausedTimeoutDuringOutputRefreshClosesPlayback() async {
        let (harness, transport) = await startWatching()
        transport.replanError = .sessionPausedTimeout
        harness.session.requestReplan(operation: .outputChange)
        await harness.session.replanTask?.value
        #expect(harness.session.finished)
        #expect(harness.coordinator.currentPlan == nil)
        #expect(harness.model.notice == nil)
    }

    /// A session the server ended (410) during an output refresh still leaves:
    /// the policy decision for a stopped session is not changed.
    @Test
    func aStoppedSessionDuringAnOutputRefreshStillLeaves() async {
        let (harness, transport) = await startWatching()
        defer { harness.session.finish() }
        transport.replanError = PlaybackTransportError.sessionEnded

        harness.session.noteDisplayChanged(screen: NSScreen.main)
        await waitUntil { transport.replans.count >= 1 }
        try? await Task.sleep(for: .milliseconds(80))

        #expect(harness.model.notice == .endedByAdministrator)
        if case .ended = harness.model.stage {
            // expected
        } else {
            Issue.record("expected the ended stage after a 410, got \(harness.model.stage)")
        }
    }
}
