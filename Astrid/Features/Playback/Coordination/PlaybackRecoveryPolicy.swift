//
//  PlaybackRecoveryPolicy.swift
//  Astrid
//

import Foundation

/// What the coordinator should do about a fault.
///
/// A pure decision, so every rule in PLAYBACK.md §6 can be exercised without a
/// player, a clock or a server. The single most important judgement in the
/// subsystem lives here: whether a fault is a *route* problem, a *connection*
/// problem, or the *end of the session*.
nonisolated enum PlaybackRecoveryAction: Equatable, Sendable {
    /// The session is gone (expired, stopped, server restart). Start a new
    /// attempt at the saved position, but only if the viewer is still watching.
    case startNewAttempt(atSourcePosition: Double?)
    /// An administrator ended it, or the paused timeout did. Leave playback.
    case leave(reason: SessionEndReason)
    /// The connection failed but the route did not. Keep playing what is
    /// buffered, retry with backoff.
    case reconnect
    /// The route failed on this device. Ask for another with `failure_recovery`.
    case recoverRoute(classification: String)
    /// Move a server-anchored timeline to a new position.
    case reanchor(toSourcePosition: Double)
    /// Lower the quality against a measured estimate.
    case downshift(toKbps: Int, observedThroughputKbps: Int?)
    /// The attempt's plan was withdrawn by the server.
    case replanInvalidatedPlan(planAttemptKey: String)
    /// Nothing to do: the fault is not actionable.
    case ignore
    /// The recovery budget is spent. Tell the viewer and offer a manual retry.
    case gaveUp
}

nonisolated enum SessionEndReason: Equatable, Sendable {
    /// An administrator ended the session. The client must not restart at the
    /// same position.
    case administrator
    /// The session stayed paused past the administrator's timeout.
    case pausedTimeout
}

/// When a fault happened, which decides how it is classified.
nonisolated enum PlaybackPhase: Equatable, Sendable {
    /// The current plan has not put a frame on screen yet.
    case loading
    /// A frame is on screen.
    case playing
}

/// A fault the coordinator observed.
nonisolated enum PlaybackFault: Equatable, Sendable {
    /// A control-plane request failed.
    case transport(PlaybackTransportError)
    /// The player could not open or lost the route.
    case engine(EngineFault)
    /// The viewer asked to seek outside the served window.
    case seekOutsideWindow(toSourcePosition: Double)
    /// That same remux dropped at the same point again after a reconnect.
    case repeatedProgressiveDrop(atSourcePosition: Double)
    /// The server withdrew the playing plan.
    case planInvalidated(planAttemptKey: String)
}

nonisolated enum EngineFault: Equatable, Sendable {
    /// The item could not be prepared at all.
    case failedToLoad
    /// The stream errored after it had been playing.
    case lostStream
}

/// The state a decision is made against. Everything the policy needs, and
/// nothing that requires a player.
nonisolated struct PlaybackRecoveryContext: Equatable, Sendable {
    let phase: PlaybackPhase
    let delivery: PlaybackDelivery
    /// How many recovery replans this attempt has used (`attempt_count`).
    let attemptCount: Int
    /// Whether a reconnect was already adopted for this outage.
    let reconnecting: Bool
    /// A remux that dropped within 30 s of its own reconnect, at the same point.
    let progressiveDropRepeated: Bool
}

/// PLAYBACK.md §6, as code.
nonisolated enum PlaybackRecoveryPolicy {
    /// The most recovery steps one attempt may take (`attempt_count` is 1–8).
    static let maximumAttemptCount = 8
    /// How long the reconnect cycle runs before giving up.
    static let reconnectBudgetSeconds: Double = 120
    /// How long a start is replayed while its answer is uncertain.
    static let startBudget = Duration.seconds(60)
    /// The longest pause between reconnect attempts.
    static let reconnectBackoffCapSeconds: Double = 15

    /// Decides what to do about a fault.
    ///
    /// `policy` is settled by the order of the checks, which is the order in
    /// PLAYBACK.md §6 lists them. The distinction that matters most: a `404`
    /// restarts and a `410` leaves, and a network error does neither.
    static func action(for fault: PlaybackFault, in context: PlaybackRecoveryContext) -> PlaybackRecoveryAction {
        switch fault {
        case .transport(let error):
            return transportAction(error, in: context)

        case .engine(let engineFault):
            return engineAction(engineFault, in: context)

        case .seekOutsideWindow(let position):
            // Not a failure: a server-anchored window simply has to move.
            return .reanchor(toSourcePosition: position)

        case .repeatedProgressiveDrop:
            // The remux writes the same bytes for the same origin, so a second
            // drop at the same place means the route failed, not the network.
            // The position travels in the replan's own `position_seconds`, so
            // this fault does not need to carry it here.
            guard context.attemptCount < maximumAttemptCount else { return .reconnect }
            return .recoverRoute(classification: "progressive_drop_repeated")

        case .planInvalidated(let planAttemptKey):
            // Ack, run the ordinary recovery so the withdrawn route is excluded,
            // then report completion (§6.1).
            guard context.attemptCount < maximumAttemptCount else { return .gaveUp }
            return .replanInvalidatedPlan(planAttemptKey: planAttemptKey)
        }
    }

    private static func transportAction(
        _ error: PlaybackTransportError,
        in context: PlaybackRecoveryContext
    ) -> PlaybackRecoveryAction {
        switch error {
        case .sessionEnded:
            // An administrator ended it. Never restart at the same position.
            return .leave(reason: .administrator)

        case .sessionPausedTimeout:
            return .leave(reason: .pausedTimeout)

        case .sessionGone:
            // Expired, stopped, or a server restart. A new attempt at the saved
            // position is the documented recovery (§2.8).
            return .startNewAttempt(atSourcePosition: nil)

        case .unavailable, .network:
            // The route did not fail; the server or the link is unreachable.
            // A failure recovery here would exclude a healthy direct route, so
            // the reconnect cycle is the only answer.
            return .reconnect

        case .replacementRequired:
            // A stored decision served by a proxy, with the device now
            // direct-only. Stop and start fresh.
            return .startNewAttempt(atSourcePosition: nil)

        case .installationChanged:
            // The session is unrecoverable, but this is not a route failure:
            // start again against refreshed capabilities.
            return .startNewAttempt(atSourcePosition: nil)

        case .conflict, .idempotencyConflict, .dependencyUnavailable:
            // A superseded replan, reused ID or exhausted dependency retry
            // leaves the current stream intact unless the player says otherwise.
            return .ignore

        case .unauthorised, .profileVerificationRequired, .validation:
            // The viewer changed under the player or the body was refused.
            // Re-authenticating or fixing the request is outside playback;
            // leave rather than loop.
            return .leave(reason: .administrator)

        case .mediaUnavailable:
            // There is no session or route to recover. Tell the viewer and
            // offer a manual retry for when the media is reachable again.
            return .gaveUp

        case .refused:
            // A terminal decision is not reported here; it arrives as a decision.
            return .recoverRoute(classification: "route_refused")
        }
    }

    private static func engineAction(
        _ fault: EngineFault,
        in context: PlaybackRecoveryContext
    ) -> PlaybackRecoveryAction {
        switch fault {
        case .failedToLoad:
            // A route that never showed a frame is a route failure.
            guard context.attemptCount < maximumAttemptCount else { return .gaveUp }
            return .recoverRoute(classification: "load_failed")

        case .lostStream:
            // A stream that stopped before its first frame (a progressive
            // remux aborted, a route that could not deliver) never proved
            // itself: exclude it and let the planner offer another.
            guard context.phase == .playing else {
                guard context.attemptCount < maximumAttemptCount else { return .gaveUp }
                return .recoverRoute(classification: "load_failed")
            }
            // A stream that played and then stopped is not a failed route unless
            // it is a remux repeating the same drop (§6.2).
            guard context.delivery == .remuxProgressive, context.progressiveDropRepeated else {
                return .reconnect
            }
            guard context.attemptCount < maximumAttemptCount else { return .gaveUp }
            // A remux writes the same bytes for the same origin, so a second
            // drop at the same point is the route failing, not the network.
            return .recoverRoute(classification: "progressive_drop_repeated")
        }
    }

    /// The pause before a reconnect attempt: 1 s doubling to a 15 s cap.
    static func backoffSeconds(attempt: Int) -> Double {
        guard attempt > 0 else { return 1 }
        let power = min(Double(attempt - 1), 10)
        return min(pow(2, power), reconnectBackoffCapSeconds)
    }

    /// Whether the reconnect budget is spent.
    static func reconnectBudgetExhausted(elapsedSeconds: Double) -> Bool {
        elapsedSeconds >= reconnectBudgetSeconds
    }
}

extension PlaybackTransportError {
    /// The wait before replaying a start, within the minute Silo Web allows
    /// storage or the network to come back. A server that says when to return
    /// is asked no sooner, and not at all past that minute.
    func startRetryDelay(after retries: Int, waited: Duration) -> Duration? {
        let left = PlaybackRecoveryPolicy.startBudget - waited
        guard left > .zero else { return nil }
        switch self {
        case .dependencyUnavailable(let seconds):
            guard seconds >= 0 else { return nil }
            // Without a floor a server answering "now" would be hammered.
            let delay = max(.seconds(seconds), Self.startBackoff(after: retries))
            return .seconds(seconds) <= left ? min(delay, left) : nil
        case .network, .unavailable:
            guard !isCancellation else { return nil }
            return min(Self.startBackoff(after: retries), left)
        default:
            return nil
        }
    }

    private static func startBackoff(after retries: Int) -> Duration {
        .milliseconds(min(5000, 500 << min(retries, 4)))
    }

    /// Only a documented dependency outage permits a replan replay. Never
    /// shorten a long server delay to fit the player's wait budget.
    func replanRetryDelay(after retries: Int) -> Duration? {
        guard retries < 2, case .dependencyUnavailable(let seconds) = self, (0 ... 60).contains(seconds) else {
            return nil
        }
        return .seconds(seconds)
    }
}
