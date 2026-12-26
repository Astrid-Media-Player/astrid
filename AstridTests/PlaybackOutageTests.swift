//
//  PlaybackOutageTests.swift
//  AstridTests
//
//  The player during a confirmed server outage: loaded video plays on, and a
//  stream that runs dry says so and reconnects.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct PlaybackOutageTests {
    private func startWatching() async -> SessionHarness {
        let harness = await PlaybackConnectionInterruptionTests().startWatching()
        harness.model.update(hasVideo: true)
        harness.session.outage.pollInterval = .milliseconds(5)
        harness.session.outage.drainedAfterSeconds = 0.05
        return harness
    }

    /// The engine still says "playing" here: only the clock shows the freeze.
    @Test
    func aStreamThatRunsDrySaysSoAndReconnects() async {
        let harness = await startWatching()
        defer { harness.session.finish() }

        harness.session.connectionLost()
        #expect(harness.model.stage == .playing)
        #expect(PlayerOutageNotice.message(for: harness.model) != nil)
        await waitUntil { harness.session.reconnecting }
        #expect(harness.model.stage == .reconnecting)

        harness.session.connectionRestored()
        #expect(PlayerOutageNotice.message(for: harness.model) == nil)
    }

    @Test
    func loadedVideoPlaysOnWhenTheReaderReportsAStall() async {
        let harness = await startWatching()
        defer { harness.session.finish() }
        harness.session.outage.drainedAfterSeconds = 60

        harness.session.connectionLost()
        harness.session.apply(.rebuffering(reason: "reconnecting"))
        harness.session.apply(.position(501))
        #expect(harness.model.stage == .playing)

        harness.session.apply(.rebuffering(reason: "reconnecting"))
        await harness.session.handleProgressFailure(.network(URLError(.notConnectedToInternet)))
        #expect(!harness.session.reconnecting)
    }

    @Test
    func aPausedStreamDoesNotReconnect() async {
        let harness = await startWatching()
        defer { harness.session.finish() }
        harness.model.update(wantsToPlay: false)
        harness.model.update(stage: .paused)

        harness.session.connectionLost()
        try? await Task.sleep(for: .milliseconds(120))
        #expect(harness.model.stage == .paused)
        #expect(!harness.session.reconnecting)
    }

    @Test
    func aMissedHeartbeatAsksTheMonitorToCheck() async {
        let harness = await startWatching()
        defer { harness.session.finish() }
        var asked = 0
        harness.session.outage.onServerUnreachable = { asked += 1 }
        await harness.session.handleProgressFailure(.network(URLError(.timedOut)))
        #expect(asked == 1)
        #expect(harness.model.stage == .playing)
    }
}
