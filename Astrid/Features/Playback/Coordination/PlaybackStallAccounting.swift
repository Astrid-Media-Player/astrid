//
//  PlaybackStallAccounting.swift
//  Astrid
//

import Foundation

/// What a plan did, measured for the server to learn from — the client half of
/// Silo's buffering-quality contract (`docs/design/2026-10-17-buffering-quality.md`,
/// `playback-protocol-v3.md` §"Buffering quality").
///
/// The server learns a learned limit only from evidence the client sends: a
/// `quality_change` replan with `bandwidth_estimate_source: "observed_rebuffer"`,
/// and the `throughput_kbps` / `clean_played_ms` / `headroom_kbps` keys of a
/// `plan_summary` route event. Getting the classification right is therefore a
/// correctness rule, not presentation: reporting startup latency, a seek or a
/// renderer/decoder wait as network rebuffering invents a slow link the server
/// then remembers for the device and connection.
///
/// Kept apart from the session so the state machine can be reasoned about and
/// tested without a player.
nonisolated struct PlaybackStallAccounting: Equatable, Sendable {
    // MARK: Constants (the contract's names)

    /// `STARTUP_GRACE_MS`: the first ten seconds of a plan, counted from
    /// whichever comes first after adoption: its first wait, or its first run.
    static let startupGraceSeconds: Double = 10
    /// `STALL_MIN_MS`: a shorter stall is not a counted stall.
    static let minimumStallSeconds: Double = 1
    /// `LONG_STALL_MS`: one stall this long triggers on its own.
    static let longStallSeconds: Double = 6
    /// `STALL_WINDOW_MS`: counted stalls ended within this window trigger.
    static let stallWindowSeconds: Double = 120
    /// `STALLS_BEFORE_TRIGGER`.
    static let stallsBeforeTrigger = 2
    /// `NO_LOWER_COOLDOWN_MS`: a plan adopted after a lowering came back no
    /// lower (or with `quality_reduction_unavailable`) is left alone this long.
    static let noLowerCooldownSeconds: Double = 300
    /// `RENDERER_WAIT_BUFFER_MS`: a wait that begins with more than this
    /// buffered past the playhead is the renderer's, not the network's.
    static let rendererWaitBufferedSeconds: Double = 1
    /// `RENDERER_WAIT_AMPLE_MS` on AetherEngine's software route, which resumes
    /// at a 2 s lead: a wait that comes to hold more than this is the
    /// renderer's until it ends.
    static let rendererAmpleSoftwareSeconds: Double = 5
    /// `REARM_AFTER_UNADOPTED_MS`: a lowering whose plan was never adopted is
    /// watched again after this.
    static let rearmAfterUnadoptedSeconds: Double = 60
    /// `MIN_ESTIMATE_KBPS`.
    static let minimumEstimateKbps = 100
    /// `clean_played_ms` has to reach this before headroom is evidence.
    static let minimumCleanPlayedMs = 120_000
    /// The largest position change that still counts as playback, not a seek.
    static let maximumPlaybackStep: Double = 30

    // MARK: What a wait is

    enum WaitKind: Equatable, Sendable {
        /// Waiting for media before the plan has run: the start's wait, which
        /// counts as a stall only after the startup grace (and, for a
        /// trigger, only with slow-link evidence).
        case start
        /// Waiting for media with the buffer starved: a stall candidate.
        case network
        /// Waiting with media buffered: the decoder/renderer is behind. Not a
        /// stall unless the buffer falls to the renderer threshold while it
        /// continues.
        case renderer
        /// Waiting after a seek, until playback next runs.
        case seek
        /// Waiting in an outage (connection loss, failed media request): the
        /// reconnect path owns it and it never counts.
        case outage
        /// Waiting while the viewer paused: never a stall.
        case pause
    }

    struct Wait: Equatable, Sendable {
        let begunAt: Double
        var kind: WaitKind
        /// The moment the wait became a counted stall's clock start.
        var countedFrom: Double?
        /// Whether this wait has already produced a counted stall.
        var recorded: Bool = false
    }

    struct Stall: Equatable, Sendable {
        let endedAt: Double
        let duration: Double
    }

    /// What the trigger needs to know about the plan it is judging.
    struct TriggerFacts: Equatable, Sendable {
        /// The plan's delivered bitrate (`effective_recipe.bitrate_kbps`,
        /// else `source.bitrate_kbps`).
        let deliveredKbps: Int?
        /// The plan's measured media throughput, when the engine can measure
        /// it. Never the plan's bitrate.
        let measuredThroughputKbps: Int?
        /// What the link delivered while the plan's media arrived, including
        /// any other reader that shared it (the device's own receive count).
        /// A link rate at or above the delivered bitrate vetoes slow-link
        /// evidence: a reader that got less shared a fast link, and no learned
        /// limit helps. Nil when the device cannot count.
        var linkThroughputKbps: Int?
        /// The session's quality preference is `auto`. A quality the viewer
        /// picked steps down one named rung instead of using an estimate.
        let isAuto: Bool
        /// The plan carries `quality_reduction_unavailable`.
        let qualityReductionUnavailable: Bool
        /// The plan names a lower quality rung the step-down can reach.
        let lowerRungAvailable: Bool
    }

    /// The lowering a trigger offers. The session decides whether to send it.
    struct Lowering: Equatable, Sendable {
        /// `floor(delivered × 7 / 10)` in integer arithmetic.
        let estimateKbps: Int
        /// Present only with evidence that the plan's media arrived below its
        /// delivered bitrate (the link is the cause). A lowering without it
        /// carries the estimate with no source, which the server plans under
        /// and never records as a learned limit.
        let observedThroughputKbps: Int?
        var hasSlowLinkEvidence: Bool { observedThroughputKbps != nil }
    }

    // MARK: State

    /// Attempt-level: an attempt has started once one of its plans first
    /// plays. Before that, a trigger needs slow-link evidence.
    private(set) var attemptHasPlayed = false
    /// Grace for the attempt's start, kept across replacements adopted before
    /// any plan of the attempt has played.
    private var attemptGraceStartAt: Double?
    /// Grace of a plan adopted after the attempt has played.
    private var planGraceStartAt: Double?
    private var planStartedAt: Double

    var wait: Wait?
    /// A seek since playback last ran: buffering after it belongs to the seek.
    private var seekSincePlaying = false
    /// A track switch or a seek landing can briefly drain the decoder even
    /// after the engine reports playing. Count only starvation beyond this grace.
    private var settlingUntil: Double?
    private var inPause = false
    private var inOutage = false
    var wasPlaying = false
    var lastTickAt: Double?

    var stalls: [Stall] = []
    /// When a lowering was sent for this plan. Its replacement's adoption
    /// clears it; without one the plan is watched again after a minute.
    var loweringSentAt: Double?
    /// When the stall history last started over on this plan.
    var historyStartedAt: Double?

    // Plan statistics for `plan_summary`.
    var playedSeconds: Double = 0
    var lastPosition: Double = 0
    private(set) var stallCount = 0
    private(set) var totalStalledSeconds: Double = 0
    private(set) var longestStallSeconds: Double = 0
    /// Continuous playing time since the latest of adoption, counted stall,
    /// pause/resume, outage or silent-link wait: the `clean_played_ms` window.
    var cleanPlayedSeconds: Double = 0
    /// `buffering_action` of the current plan: what was done about its stalls.
    var action = "none"
    /// The clean window restarted since last consumed, so the host can reset
    /// its headroom meter's tallies to the same point.
    private var cleanWindowResetPending = false

    init(planStartedAt: Double) {
        self.planStartedAt = planStartedAt
    }

    /// True once after the clean window restarted (adoption, a counted stall,
    /// a pause, the start of an outage or a silent-link wait), so the host
    /// restarts its headroom meter's tallies.
    mutating func consumeCleanWindowReset() -> Bool {
        defer { cleanWindowResetPending = false }
        return cleanWindowResetPending
    }

    // MARK: Plan lifecycle

    /// A brand new playback attempt (new start, fresh `playback_attempt_id`).
    mutating func newAttempt(at time: Double) {
        attemptHasPlayed = false
        attemptGraceStartAt = nil
        planGraceStartAt = nil
        stalls.removeAll()
        resetWaitState()
        resetPlanStats(at: time)
    }

    /// A plan was adopted (the first plan, a replan's plan, or a replacement
    /// after a failure). A replacement adopted before any plan of the attempt
    /// has played continues the attempt's start wait under the same grace.
    mutating func planAdopted(at time: Double) {
        planStartedAt = time
        resetWaitState()
        if attemptHasPlayed { planGraceStartAt = nil }
        resetPlanStats(at: time)
    }

    private mutating func resetWaitState() {
        wait = nil
        seekSincePlaying = false
        settlingUntil = nil
        inPause = false
        inOutage = false
        wasPlaying = false
    }

    private mutating func resetPlanStats(at time: Double) {
        stalls.removeAll()
        playedSeconds = 0
        lastPosition = 0
        stallCount = 0
        totalStalledSeconds = 0
        longestStallSeconds = 0
        cleanPlayedSeconds = 0
        cleanWindowResetPending = true
        action = "none"
        loweringSentAt = nil
        historyStartedAt = nil
        lastTickAt = time
    }

    // MARK: Waits

    /// The player began waiting for media.
    ///
    /// - Parameters:
    ///   - bufferedAheadSeconds: media buffered past the playhead when the
    ///     wait began, when the engine knows it.
    ///   - onSoftwareRoute: AetherEngine's software route, whose ample
    ///     renderer threshold is 5 s rather than none.
    mutating func waitBegan(
        at time: Double,
        bufferedAheadSeconds: Double?,
        onSoftwareRoute: Bool
    ) {
        // A wait already in progress is not restarted; only a renderer wait
        // whose buffer has fallen is reclassified as network starvation.
        if var existing = wait {
            if existing.kind == .renderer,
               !onSoftwareRoute,
               (bufferedAheadSeconds ?? 0) <= Self.rendererWaitBufferedSeconds {
                existing.kind = attemptHasPlayed ? .network : .start
                existing.countedFrom = countedFrom(at: time, for: existing.kind)
                wait = existing
            }
            return
        }
        if inPause {
            wait = Wait(begunAt: time, kind: .pause, countedFrom: nil)
            return
        }
        let timestamp = time
        let kind: WaitKind
        if inOutage {
            kind = .outage
        } else if seekSincePlaying && attemptHasPlayed {
            kind = .seek
        } else {
            // Before a plan first runs, a seek does not end the start's wait:
            // the buffering belongs to the start.
            let buffered = bufferedAheadSeconds ?? 0
            let isRenderer = onSoftwareRoute
                ? buffered > Self.rendererAmpleSoftwareSeconds
                : buffered > Self.rendererWaitBufferedSeconds
            kind = isRenderer ? .renderer : (attemptHasPlayed ? .network : .start)
        }
        armGrace(at: timestamp)
        wasPlaying = false
        if attemptHasPlayed && (kind == .network || kind == .renderer) {
            cleanPlayedSeconds = 0
            cleanWindowResetPending = true
        }
        wait = Wait(
            begunAt: timestamp,
            kind: kind,
            countedFrom: kind == .network || kind == .start ? countedFrom(at: timestamp, for: kind) : nil)
    }

    /// Buffered media ahead of the playhead changed while waiting. A renderer
    /// wait becomes a counted stall once the buffer falls to the threshold,
    /// counted from that moment; a software-route wait that held ample buffer
    /// stays the renderer's until it ends.
    mutating func bufferChanged(at time: Double, aheadSeconds: Double?, onSoftwareRoute: Bool) {
        guard onSoftwareRoute == false, var current = wait, current.kind == .renderer else { return }
        guard (aheadSeconds ?? 0) <= Self.rendererWaitBufferedSeconds else { return }
        armGrace(at: time)
        current.kind = attemptHasPlayed ? .network : .start
        current.countedFrom = countedFrom(at: time, for: current.kind)
        wait = current
        if attemptHasPlayed { cleanPlayedSeconds = 0 }
    }

    /// A seek began: a wait in progress ends uncounted, and wait time after
    /// the seek belongs to the seek until playback next runs.
    mutating func seekBegan(at time: Double) {
        if var current = wait {
            current.kind = attemptHasPlayed ? .seek : .start
            current.countedFrom = countedFrom(at: time, for: current.kind)
            wait = current
        }
        seekSincePlaying = true
    }

    /// Protect new waits only. A switch that needs no buffering must not
    /// exempt an unrelated stall later or erase one already in progress.
    mutating func allowMediaToSettle(at time: Double) {
        guard attemptHasPlayed else { return }
        settlingUntil = time + 2
    }

    mutating func paused(at time: Double) {
        inPause = true
        seekSincePlaying = false
        endWaitUncounted()
        if wasPlaying { cleanPlayedSeconds = 0 }
        wasPlaying = false
        cleanPlayedSeconds = 0
        cleanWindowResetPending = true
        wait = Wait(begunAt: time, kind: .pause, countedFrom: nil)
    }

    mutating func outageBegan(at time: Double) {
        guard !inOutage else { return }
        inOutage = true
        cleanPlayedSeconds = 0
        cleanWindowResetPending = true
        wasPlaying = false
        if var current = wait {
            current.kind = .outage
            current.countedFrom = nil
            wait = current
        } else {
            wait = Wait(begunAt: time, kind: .outage, countedFrom: nil)
        }
    }

    mutating func outageEnded(at time: Double) {
        guard inOutage else { return }
        inOutage = false
        if wait?.kind == .outage { wait = nil }
    }

    /// Playback is running (`playing`, or a first frame reached the screen).
    /// Ends a wait in progress, recording a counted stall when the wait was
    /// starved for at least a second, and marks the attempt as having played.
    ///
    /// - Parameters:
    ///   - measuredThroughputKbps: the plan's measured media throughput, when
    ///     the engine can measure it.
    ///   - deliveredKbps: the plan's delivered bitrate.
    mutating func playbackResumed(
        at time: Double,
        measuredThroughputKbps: Int? = nil,
        deliveredKbps: Int? = nil
    ) {
        inPause = false
        // A wait's counted clock was fixed when it began; the plan's grace
        // runs from whichever came first: its first wait or its first run.
        armGrace(at: time)
        if seekSincePlaying {
            allowMediaToSettle(at: time)
            seekSincePlaying = false
        }
        if wasPlaying {
            if wait?.kind == .pause { wait = nil }
            return
        }
        wasPlaying = true
        defer { wait = nil }
        let firstRun = !attemptHasPlayed
        if firstRun {
            // The attempt has started. From now on the plan's own grace runs
            // from its adoption (or its first wait / first run, whichever
            // came first, which is the attempt's start grace for the first
            // plan).
            attemptHasPlayed = true
            if planGraceStartAt == nil { planGraceStartAt = attemptGraceStartAt ?? planStartedAt }
        }
        guard let current = wait, let from = current.countedFrom, !current.recorded else { return }
        let duration = max(0, time - from)
        guard duration >= Self.minimumStallSeconds else { return }
        // A first frame that ends a start wait without evidence that the
        // plan's media arrived below its delivered bitrate does not count as
        // a stall, so a slow start does not lower at its first frame and a
        // version that cannot start for another reason does not drive Auto
        // down.
        let isStartWait = current.kind == .start
        if isStartWait {
            let slowLink: Bool = {
                guard let measuredThroughputKbps, let deliveredKbps else { return false }
                return measuredThroughputKbps < deliveredKbps
            }()
            guard slowLink else { return }
        }
        stalls.append(Stall(endedAt: time, duration: duration))
        stallCount += 1
        totalStalledSeconds += duration
        longestStallSeconds = max(longestStallSeconds, duration)
        cleanPlayedSeconds = 0
        cleanWindowResetPending = true
    }

    /// A frame reached the screen: the attempt has produced a picture, which
    /// the contract treats as the plan first running.
    mutating func firstFrame(
        at time: Double,
        measuredThroughputKbps: Int? = nil,
        deliveredKbps: Int? = nil
    ) {
        if !wasPlaying {
            playbackResumed(
                at: time,
                measuredThroughputKbps: measuredThroughputKbps,
                deliveredKbps: deliveredKbps)
        } else {
            armGrace(at: time)
        }
    }

    /// Whether a wait is in progress and being waited on by the viewer.
    var isWaiting: Bool {
        guard let kind = wait?.kind else { return false }
        return kind != .pause
    }

    func countedFrom(at time: Double, for kind: WaitKind) -> Double? {
        switch kind {
        case .network:
            let afterSettling = max(time, settlingUntil ?? time)
            guard let start = planGraceStartAt else { return afterSettling }
            return max(afterSettling, start + Self.startupGraceSeconds)
        case .start:
            if let start = attemptGraceStartAt {
                return max(time, start + Self.startupGraceSeconds)
            }
            return time + Self.startupGraceSeconds
        default:
            return nil
        }
    }

    mutating func armGrace(at time: Double) {
        if attemptHasPlayed {
            if planGraceStartAt == nil { planGraceStartAt = time }
        } else if attemptGraceStartAt == nil {
            attemptGraceStartAt = time
        }
    }

    mutating func endWaitUncounted() {
        guard var current = wait else { return }
        current.countedFrom = nil
        wait = current
    }
}
