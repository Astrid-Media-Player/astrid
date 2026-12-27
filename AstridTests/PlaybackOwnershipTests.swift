//
//  PlaybackOwnershipTests.swift
//  AstridTests
//
//  Closing, retrying and replacing a player while answers are still on their way.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct PlaybackOwnershipTests {
    @Test
    func closingDuringAStartStopsTheSessionItCreatesAndNeverPlaysIt() async {
        let transport = HeldTransport()
        transport.hold(.start)
        let harness = LifecycleHarness(transport)
        let begin = Task { await harness.session.begin(request: LifecycleHarness.request()) }
        await waitUntil { transport.starts.count == 1 }
        harness.session.finish()
        begin.cancel()
        transport.release(.start)
        await begin.value
        await waitUntil { !transport.stops.isEmpty }

        #expect(transport.stops.map(\.sessionID) == ["session-1"])
        #expect(transport.stops.first?.request.finalSample == nil)
        #expect(harness.engine.loaded.isEmpty)
        #expect(harness.engine.playCalls == 0)
    }

    @Test
    func closingDuringALoadNeverStartsPlaying() async {
        let transport = HeldTransport()
        let harness = LifecycleHarness(transport)
        harness.engine.holdNextLoad()
        let begin = Task { await harness.session.begin(request: LifecycleHarness.request()) }
        await waitUntil { harness.engine.loaded.count == 1 }
        harness.session.finish()
        harness.engine.releaseLoad()
        await begin.value
        await waitUntil { !transport.stops.isEmpty }

        #expect(harness.engine.playCalls == 0)
        #expect(transport.stops.map(\.sessionID) == ["session-1"])
    }

    @Test
    func retryStopsTheOldSessionOnceAndCarriesOnFromThere() async {
        let transport = HeldTransport()
        let harness = LifecycleHarness(transport)
        let session = harness.session
        defer { session.finish() }
        await session.begin(request: LifecycleHarness.request())
        harness.showPicture(at: 1500)
        session.applySubtitleLocally(PlaybackPlan.lifecycleSubtitle, plan: .lifecycle("session-1", position: 0))
        transport.installationID = "install-2"

        session.fail(.connectionLost)
        #expect(!harness.engine.playing)
        session.retry()
        await session.attemptTask?.value

        #expect(transport.stops.map(\.sessionID) == ["session-1"])
        #expect(transport.stops.first?.request.installationID == "install-1")
        #expect(transport.stops.first?.request.finalSample?.positionSeconds == 1500.5)
        #expect(transport.starts.last?.installationID == "install-2")
        #expect(transport.starts.last?.startPositionSeconds == 1500.5)
        #expect(transport.starts.last?.audioTrack?.index == 0)
        await session.replanTask?.value
        #expect(transport.replans.last?.installationID == "install-2")
        #expect(transport.replans.last?.selectedTracks?.subtitle?.id == PlaybackPlan.lifecycleSubtitle.trackID)
        #expect(harness.engine.playing)

        session.finish()
        await waitUntil { transport.stops.count == 2 }
        #expect(transport.stops.map(\.sessionID) == ["session-1", "session-2"])
        #expect(Set(transport.stops.map(\.request.stopID)).count == 2)
    }

    @Test
    func aSessionSiloAlreadyForgotIsNotStopped() async {
        let transport = HeldTransport()
        let harness = LifecycleHarness(transport)
        defer { harness.session.finish() }
        await harness.session.begin(request: LifecycleHarness.request())
        await harness.session.handleProgressFailure(.sessionGone)

        #expect(transport.starts.count == 2)
        #expect(transport.stops.isEmpty)
        #expect(harness.session.coordinator.currentPlan?.sessionID == "session-2")
    }

    @Test
    func aStartRefusedAsExpiredKeepsTheResumePoint() async {
        let transport = HeldTransport()
        transport.startAnswers = [.success(.unavailable(
            PlaybackTerminal(reason: "session_expired", message: nil, isRetryable: true)))]
        let harness = LifecycleHarness(transport)
        defer { harness.session.finish() }
        await harness.session.begin(request: LifecycleHarness.request(at: 600))
        #expect(transport.starts.map(\.startPositionSeconds) == [600, 600])
    }

    /// Silo asks for a new attempt ID when it could not start a transcode. The
    /// repeated start still belongs to the same viewing.
    @Test
    func aRepeatedStartIsStillThisPlayers() async {
        let transport = HeldTransport()
        transport.startAnswers = [.success(.unavailable(
            PlaybackTerminal(reason: "transcode_start_failed", message: nil, isRetryable: true)))]
        let harness = LifecycleHarness(transport)
        await harness.session.begin(request: LifecycleHarness.request())
        #expect(Set(transport.starts.map(\.playbackAttemptID)).count == 2)
        #expect(harness.session.started)
        #expect(harness.session.heartbeat != nil)
        harness.session.finish()
        await waitUntil { !transport.stops.isEmpty }
        #expect(transport.stops.map(\.sessionID) == ["session-2"])
    }

    @Test(arguments: [true, false])
    func aLateReplanAnswerLeavesTheNewAttemptAlone(refused: Bool) async {
        let transport = HeldTransport()
        if refused { transport.replanAnswers = [.failure(.sessionEnded)] }
        let harness = LifecycleHarness(transport)
        let session = harness.session
        defer { session.finish() }
        await session.begin(request: LifecycleHarness.request())
        transport.hold(.replan)
        session.requestReplan(operation: .qualityChange, qualityPreference: "720p")
        await waitUntil { transport.replans.count == 1 }
        let replan = session.replanTask
        await session.startNewAttempt(at: 900)
        transport.release(.replan)
        await replan?.value

        #expect(session.coordinator.currentPlan?.planID == "plan-session-2")
        #expect(harness.engine.loaded.map(\.planID) == ["plan-session-1", "plan-session-2"])
        #expect(harness.model.stage != .ended)
        #expect(harness.model.notice?.kind != .failure)
    }

    @Test
    func aReplacementThatWillNotLoadIsNotReportedAsReconnected() async {
        let transport = HeldTransport()
        let harness = LifecycleHarness(transport)
        defer { harness.session.finish() }
        await harness.session.begin(request: LifecycleHarness.request())
        harness.engine.loadError = URLError(.badServerResponse)
        let outcome = await harness.session.reconnectOnce()
        #expect(outcome == .stop)
        #expect(harness.model.canRetry)
    }

    @Test
    func stoppingMirrorsTheFinalPositionOnce() async {
        let transport = HeldTransport()
        let harness = LifecycleHarness(transport)
        var mirrored: [Double] = []
        await harness.session.begin(request: LifecycleHarness.request())
        harness.session.onProgressSample = { position, _ in mirrored.append(position) }
        harness.session.coordinator.notePlayerPosition(2400)
        harness.session.endSessionOnServer()
        harness.session.finish()
        await waitUntil { !transport.stops.isEmpty }

        #expect(mirrored == [2400])
        #expect(transport.stops.map(\.request.finalSample?.positionSeconds) == [2400])
    }

    @Test
    func theNewestPlayRequestWins() {
        var claim = PlaybackClaim()
        let first = claim.claimResolution(isAutomatic: false)
        let second = claim.claimResolution(isAutomatic: false)
        #expect(first != second)
        #expect(claim.current == second)
        // The next episode waits its turn while a chosen title resolves.
        #expect(claim.claimResolution(isAutomatic: true) == nil)
        #expect(claim.current == second)
        if let second { claim.resolved(second) }
        #expect(claim.claimResolution(isAutomatic: true) == claim.current)
    }
}
