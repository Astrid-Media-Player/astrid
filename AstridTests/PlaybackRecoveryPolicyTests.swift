//
//  PlaybackRecoveryPolicyTests.swift
//  AstridTests
//
//  PLAYBACK.md §6 as executable expectations. This is the distinction that
//  matters most in the subsystem: a 404 restarts, a 410 leaves, and a network
//  error does neither.
//

import Foundation
import Testing

@testable import Astrid

struct PlaybackRecoveryPolicyTests {

    // MARK: - The 404 / 410 distinction (§2.8)

    /// A session that expired, was stopped, or was lost to a restart is
    /// recoverable: start again at the saved position.
    @Test
    func aGoneSessionStartsANewAttempt() {
        let action = Self.action(.transport(.sessionGone))
        #expect(action == .startNewAttempt(atSourcePosition: nil))
    }

    /// An administrator ended it. Restarting at the same position would fight
    /// the administrator, so the client leaves.
    @Test
    func anAdministratorEndedSessionIsLeftAlone() {
        let action = Self.action(.transport(.sessionEnded))
        #expect(action == .leave(reason: .administrator))
    }

    @Test
    func aPausedTimeoutIsLeftWithItsOwnReason() {
        let action = Self.action(.transport(.sessionPausedTimeout))
        #expect(action == .leave(reason: .pausedTimeout))
    }

    // MARK: - A lost connection is not a failed route (§6.2)

    /// Reporting a network failure as a route failure would exclude a healthy
    /// direct route and come back on a transcode.
    @Test
    func aNetworkFailureReconnectsRatherThanExcludingTheRoute() {
        let action = Self.action(.transport(.network(URLError(.notConnectedToInternet))))
        #expect(action == .reconnect)
    }

    @Test
    func aServerOutageReconnectsRatherThanEnding() {
        #expect(Self.action(.transport(.unavailable)) == .reconnect)
    }

    /// A stream that played and then errored is a connection problem.
    @Test
    func aStreamLostAfterPlayingReconnects() {
        let context = Self.context(phase: .playing, delivery: .originalHTTP)
        let action = PlaybackRecoveryPolicy.action(for: .engine(.lostStream), in: context)
        #expect(action == .reconnect)
    }

    /// A route that never showed a frame is a route failure.
    @Test
    func aRouteThatNeverLoadedIsAFailureRecovery() {
        let action = Self.action(.engine(.failedToLoad))
        #expect(action == .recoverRoute(classification: "load_failed"))
    }

    /// A remux writes the same bytes for the same origin, so a second drop at
    /// the same point is the route, not the link.
    @Test
    func aRepeatedProgressiveDropExcludesTheRoute() {
        let context = Self.context(phase: .playing, delivery: .remuxProgressive,
                                   progressiveDropRepeated: true)
        let action = PlaybackRecoveryPolicy.action(for: .engine(.lostStream), in: context)
        #expect(action == .recoverRoute(classification: "progressive_drop_repeated"))
    }

    /// The same drop on a stream that is not a remux stays a reconnect: an
    /// original file is range-read and does not have the remux's problem.
    @Test
    func aRepeatedDropOnADirectPlanStillReconnects() {
        let context = Self.context(phase: .playing, delivery: .originalHTTP,
                                   progressiveDropRepeated: true)
        let action = PlaybackRecoveryPolicy.action(for: .engine(.lostStream), in: context)
        #expect(action == .reconnect)
    }

    // MARK: - Seek (§5, §6)

    @Test
    func aSeekOutsideTheWindowReanchorsRatherThanFailing() {
        let action = Self.action(.seekOutsideWindow(toSourcePosition: 900))
        #expect(action == .reanchor(toSourcePosition: 900))
    }

    // MARK: - The loop guard (§6)

    /// The attempt budget bounds the whole recovery chain, so a device that
    /// fails every route reaches a terminal instead of cycling.
    @Test
    func recoveryStopsAtTheAttemptBudget() {
        let spent = Self.context(phase: .loading, attemptCount: PlaybackRecoveryPolicy.maximumAttemptCount)
        let action = PlaybackRecoveryPolicy.action(for: .engine(.failedToLoad), in: spent)
        #expect(action == .gaveUp)
    }

    @Test
    func aFailureInsideTheBudgetStillRecovers() {
        let context = Self.context(phase: .loading, attemptCount: 3)
        let action = PlaybackRecoveryPolicy.action(for: .engine(.failedToLoad), in: context)
        #expect(action == .recoverRoute(classification: "load_failed"))
    }

    // MARK: - Plan withdrawal (§6.1)

    @Test
    func aWithdrawnPlanIsReplannedAgainstItsOwnKey() {
        let action = Self.action(.planInvalidated(planAttemptKey: "v3:abc"))
        #expect(action == .replanInvalidatedPlan(planAttemptKey: "v3:abc"))
    }

    // MARK: - Contradictory state

    /// A superseded replan or a reused request id says nothing about the plan
    /// on screen, so nothing is done.
    @Test
    func aConflictDoesNotDisturbPlayback() {
        #expect(Self.action(.transport(.conflict)) == .ignore)
        #expect(Self.action(.transport(.idempotencyConflict)) == .ignore)
    }

    /// A stale installation or a proxy-served decision must be replaced with a
    /// whole new attempt, not repaired in place.
    @Test
    func aStaleInstallationOrProxyDecisionStartsFresh() {
        #expect(Self.action(.transport(.installationChanged)) == .startNewAttempt(atSourcePosition: nil))
        #expect(Self.action(.transport(.replacementRequired)) == .startNewAttempt(atSourcePosition: nil))
    }

    // MARK: - Backoff (§6.2)

    @Test
    func reconnectBackoffDoublesAndCaps() {
        #expect(PlaybackRecoveryPolicy.backoffSeconds(attempt: 0) == 1)
        #expect(PlaybackRecoveryPolicy.backoffSeconds(attempt: 1) == 1)
        #expect(PlaybackRecoveryPolicy.backoffSeconds(attempt: 2) == 2)
        #expect(PlaybackRecoveryPolicy.backoffSeconds(attempt: 3) == 4)
        #expect(PlaybackRecoveryPolicy.backoffSeconds(attempt: 4) == 8)
        #expect(PlaybackRecoveryPolicy.backoffSeconds(attempt: 5) == 15)
        #expect(PlaybackRecoveryPolicy.backoffSeconds(attempt: 40) == 15)
    }

    @Test
    func theReconnectBudgetRunsAboutTwoMinutes() {
        #expect(!PlaybackRecoveryPolicy.reconnectBudgetExhausted(elapsedSeconds: 119))
        #expect(PlaybackRecoveryPolicy.reconnectBudgetExhausted(elapsedSeconds: 120))
    }

    // MARK: - Helpers

    private static func action(_ fault: PlaybackFault) -> PlaybackRecoveryAction {
        PlaybackRecoveryPolicy.action(for: fault, in: context(phase: .playing, delivery: .originalHTTP))
    }

    private static func context(
        phase: PlaybackPhase,
        delivery: PlaybackDelivery = .originalHTTP,
        attemptCount: Int = 0,
        progressiveDropRepeated: Bool = false
    ) -> PlaybackRecoveryContext {
        PlaybackRecoveryContext(
            phase: phase, delivery: delivery, attemptCount: attemptCount,
            reconnecting: false, progressiveDropRepeated: progressiveDropRepeated)
    }
}
