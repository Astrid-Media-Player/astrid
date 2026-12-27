//
//  PlaybackStallAccounting+Trigger.swift
//  Astrid
//

import Foundation

extension PlaybackStallAccounting {
    // MARK: Trigger

    /// Evaluates the trigger at `now`: on a stall ending, and while a long
    /// stall is still going.
    ///
    /// Returning a lowering consumes nothing, so one the session holds back
    /// (an open prompt, the re-offer wait) is offered again later.
    /// `noteLowering` records the one that is sent.
    ///
    /// - Returns: the lowering to offer, and only when the contract says the
    ///   link is the cause.
    mutating func reviewTrigger(now: Double, facts: TriggerFacts) -> Lowering? {
        guard !isAwaitingLowering(at: now),
              !facts.qualityReductionUnavailable, facts.lowerRungAvailable,
              let deliveredKbps = facts.deliveredKbps, deliveredKbps > 0,
              isTriggered(at: now) else { return nil }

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
        guard !facts.isAuto || estimate >= Self.minimumEstimateKbps else { return nil }
        let observed: Int? = {
            guard slowLink else { return nil }
            let figure = facts.linkThroughputKbps ?? facts.measuredThroughputKbps
            guard let figure, figure < deliveredKbps else { return nil }
            return figure
        }()
        return Lowering(estimateKbps: estimate, observedThroughputKbps: observed)
    }

    /// Whether a sent lowering still holds the trigger. One whose plan never
    /// came lets go after a minute, with a fresh history.
    private mutating func isAwaitingLowering(at now: Double) -> Bool {
        guard let sentAt = loweringSentAt else { return false }
        if now - sentAt >= Self.rearmAfterUnadoptedSeconds {
            loweringSentAt = nil
            restartHistory(at: now)
        }
        return true
    }

    private func isTriggered(at now: Double) -> Bool {
        let recent = stalls.filter { now - $0.endedAt <= Self.stallWindowSeconds }
        return inProgressStallSeconds(at: now) >= Self.longStallSeconds
            || recent.contains { $0.duration >= Self.longStallSeconds }
            || recent.count >= Self.stallsBeforeTrigger
    }

    /// The session sent a lowering for this plan.
    mutating func noteLowering(at now: Double, action: String) {
        loweringSentAt = now
        self.action = action
    }

    /// Forgets the stalls so far. One still in progress is timed from now.
    mutating func restartHistory(at now: Double) {
        stalls.removeAll()
        historyStartedAt = now
    }

    /// Seconds the wait in progress has been a counted stall.
    func inProgressStallSeconds(at now: Double) -> Double {
        guard let wait, wait.kind == .network || wait.kind == .start,
              let from = wait.countedFrom, !wait.recorded else { return 0 }
        return max(0, now - max(from, historyStartedAt ?? from))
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
        guard inProgressStallSeconds(at: time) >= Self.longStallSeconds else { return nil }
        return reviewTrigger(now: time, facts: facts)
    }
}
