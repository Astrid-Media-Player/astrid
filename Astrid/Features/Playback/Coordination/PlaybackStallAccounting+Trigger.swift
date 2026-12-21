//
//  PlaybackStallAccounting+Trigger.swift
//  Astrid
//

import Foundation

extension PlaybackStallAccounting {
    // MARK: Trigger

    /// Evaluates the trigger at `now`: on a stall ending, and on each
    /// playback tick while a stall is in progress (the long-stall trigger acts
    /// while the stall is still going).
    ///
    /// - Returns: the lowering to send, once per plan, and only when the
    ///   contract says the link is the cause.
    mutating func reviewTrigger(now: Double, facts: TriggerFacts) -> Lowering? {
        guard facts.isAuto, !facts.qualityReductionUnavailable, facts.lowerRungAvailable,
              !loweredThisPlan else { return nil }
        guard let deliveredKbps = facts.deliveredKbps, deliveredKbps > 0 else { return nil }

        let inProgress = inProgressStallSeconds(at: now)
        let recent = stalls.filter { now - $0.endedAt <= Self.stallWindowSeconds }
        let triggered = inProgress >= Self.longStallSeconds
            || recent.contains { $0.duration >= Self.longStallSeconds }
            || recent.count >= Self.stallsBeforeTrigger
        guard triggered else { return nil }

        // Evidence that the plan's media arrived more slowly than its
        // delivered bitrate. Before the attempt has played, a trigger needs it;
        // after, it only decides whether the lowering names the link. A link
        // rate at or above the delivered bitrate vetoes the evidence: the
        // reader's share was low, the link was not.
        let slowArrival: Bool = {
            guard let measured = facts.measuredThroughputKbps else { return false }
            return measured < deliveredKbps
        }()
        let slowLink: Bool = {
            guard slowArrival else { return false }
            guard let link = facts.linkThroughputKbps else { return true }
            return link < deliveredKbps
        }()
        if !attemptHasPlayed, !slowLink { return nil }

        let estimate = (deliveredKbps * 7) / 10
        guard estimate >= Self.minimumEstimateKbps else { return nil }
        loweredThisPlan = true
        action = "lowered"
        let observed: Int? = {
            guard slowLink else { return nil }
            let figure = facts.linkThroughputKbps ?? facts.measuredThroughputKbps
            guard let figure, figure < deliveredKbps else { return nil }
            return figure
        }()
        return Lowering(estimateKbps: estimate, observedThroughputKbps: observed)
    }

    /// Seconds the wait in progress has been a counted stall.
    func inProgressStallSeconds(at now: Double) -> Double {
        guard let wait, wait.kind == .network || wait.kind == .start,
              let from = wait.countedFrom, !wait.recorded else { return 0 }
        return max(0, now - from)
    }

    /// A transport tick (e.g. a position sample). Counts playback time, the
    /// clean window, and evaluates the in-progress long-stall trigger.
    mutating func tick(at time: Double, position: Double, playing: Bool, facts: TriggerFacts) -> Lowering? {
        if playing, wasPlaying {
            let elapsed = position - lastPosition
            if elapsed > 0, elapsed < Self.maximumPlaybackStep {
                playedSeconds += elapsed
                cleanPlayedSeconds += elapsed
            }
        }
        lastPosition = position
        lastTickAt = time
        return reviewTrigger(now: time, facts: facts)
    }
}
