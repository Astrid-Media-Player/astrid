//
//  PlaybackStallAccountingTests.swift
//  AstridTests
//

import Testing

@testable import Astrid

// MARK: - Buffering quality classification and trigger

/// The client half of Silo's buffering-quality contract (`docs/design/
/// 2026-10-17-buffering-quality.md`). Reporting a startup wait, a seek, a
/// renderer wait or an outage as network rebuffering invents a slow link the
/// server remembers for the device and connection, so every rule is tested.
private enum StallFixture {
    /// A plan that has played for a while and then hits a genuine network
    /// wait (buffer starved, no buffered media past the playhead).
    static func playedPlan(at start: Double = 0) -> PlaybackStallAccounting {
        var accounting = PlaybackStallAccounting(planStartedAt: start)
        accounting.planAdopted(at: start)
        accounting.waitBegan(at: start, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: start + 0.5)
        return accounting
    }

    /// Advances playback from `from` to `to` in one-second ticks so played
    /// time and the clean window accumulate.
    static func advance(
        _ accounting: inout PlaybackStallAccounting,
        from start: Double, to end: Double, delivered: Int? = 8000,
        measured: Int? = nil, isAuto: Bool = true, reductionUnavailable: Bool = false,
        lowerRung: Bool = true
    ) -> PlaybackStallAccounting.Lowering? {
        var lowering: PlaybackStallAccounting.Lowering?
        var second = start
        while second < end {
            let next = min(second + 1, end)
            if let result = accounting.tick(
                at: next, position: next - start + 0.5, playing: true,
                facts: .init(
                    deliveredKbps: delivered, measuredThroughputKbps: measured,
                    isAuto: isAuto, qualityReductionUnavailable: reductionUnavailable,
                    lowerRungAvailable: lowerRung)) {
                lowering = result
            }
            second = next
        }
        return lowering
    }
    }

struct PlaybackStallAccountingTests {
    // MARK: Startup grace

    @Test
    func bufferingInTheFirstTenSecondsIsStartupNotAStall() {
        var accounting = PlaybackStallAccounting(planStartedAt: 0)
        accounting.planAdopted(at: 0)
        accounting.waitBegan(at: 2, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 5)
        // The wait was inside the grace: no stall recorded even with evidence.
        accounting.waitBegan(at: 6, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 7)
        #expect(accounting.stallCount == 0)
        #expect(accounting.reviewTrigger(
            now: 8, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: 1000,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true)) == nil)
    }

    @Test
    func aStartWaitPastTheGraceCountsOnlyWithSlowLinkEvidence() {
        // No measurement: the first frame ends the start wait without evidence
        // that the link was slow, so it does not count as a stall.
        var noEvidence = PlaybackStallAccounting(planStartedAt: 0)
        noEvidence.planAdopted(at: 0)
        noEvidence.waitBegan(at: 0, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        noEvidence.playbackResumed(at: 14)
        #expect(noEvidence.stallCount == 0)
        #expect(noEvidence.reviewTrigger(
            now: 15, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true)) == nil)

        // Measured throughput below the delivered bitrate: the 4 s past the
        // grace counts and triggers a lowering naming the link.
        var slow = PlaybackStallAccounting(planStartedAt: 0)
        slow.planAdopted(at: 0)
        slow.waitBegan(at: 0, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        slow.playbackResumed(at: 17, measuredThroughputKbps: 1200, deliveredKbps: 8000)
        #expect(slow.stallCount == 1)
        let lowering = slow.reviewTrigger(
            now: 18, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: 1200,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true))
        #expect(lowering?.observedThroughputKbps == 1200)
        #expect(lowering?.estimateKbps == 5600)
    }

    @Test
    func aLongStallStillInProgressTriggersBeforeItEnds() {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        // Still waiting at 36 (6 s counted): the in-progress long-stall
        // trigger fires without waiting for playback to resume.
        let lowering = accounting.reviewTrigger(
            now: 36, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true))
        #expect(lowering?.estimateKbps == 5600)
        // Before the start, the in-progress trigger needs slow-link evidence.
        var slow = PlaybackStallAccounting(planStartedAt: 0)
        slow.planAdopted(at: 0)
        slow.waitBegan(at: 0, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        #expect(slow.reviewTrigger(
            now: 17, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true)) == nil)
        let tooSlow = slow.reviewTrigger(
            now: 17, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: 1200,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true))
        #expect(tooSlow?.observedThroughputKbps == 1200)
    }

    // MARK: Trigger thresholds

    @Test
    func oneShortStallIsNotEnough() throws {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 20, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 22)
        #expect(accounting.stallCount == 1)
        #expect(accounting.reviewTrigger(
            now: 23, facts: .init(
                deliveredKbps: 4000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true)) == nil)
    }

    @Test
    func oneLongStallLowersToSeventyPercentWithoutRecordingTheLink() throws {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 37)
        let result = accounting.reviewTrigger(
            now: 38, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true))
        let lowering = try #require(result)
        #expect(lowering.estimateKbps == 5600)
        // No measured throughput: the estimate goes with no source, so the
        // server plans under it and records no learned limit.
        #expect(lowering.observedThroughputKbps == nil)
        #expect(lowering.hasSlowLinkEvidence == false)
    }

    @Test
    func aLongStallWithSlowLinkEvidenceNamesTheLink() throws {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 37)
        let result = accounting.reviewTrigger(
            now: 38, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: 2500,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true))
        let lowering = try #require(result)
        #expect(lowering.estimateKbps == 5600)
        // 2500 kbps is below the delivered 8000: observed_rebuffer evidence.
        #expect(lowering.observedThroughputKbps == 2500)
        #expect(lowering.hasSlowLinkEvidence)
    }

    /// Throughput at or above the delivered bitrate: the link is not the
    /// cause, so the lowering carries no source.
    @Test
    func throughputAtOrAboveDeliveredIsNotSlowLinkEvidence() throws {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 37)
        let result = accounting.reviewTrigger(
            now: 38, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: 9000,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true))
        let lowering = try #require(result)
        #expect(lowering.observedThroughputKbps == nil)
    }

    @Test
    func twoShortStallsWithinTwoMinutesLowerQuality() throws {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 20, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 21.5)
        accounting.waitBegan(at: 60, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 62)
        #expect(accounting.stallCount == 2)
        let result = accounting.reviewTrigger(
            now: 63, facts: .init(
                deliveredKbps: 4000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true))
        let lowering = try #require(result)
        #expect(lowering.estimateKbps == 2800)
    }

    @Test
    func stallsOutsideTheWindowAreForgotten() {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 20, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 22)
        accounting.waitBegan(at: 200, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 202)
        // The first ended more than two minutes before the second.
        #expect(accounting.reviewTrigger(
            now: 203, facts: .init(
                deliveredKbps: 4000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true)) == nil)
    }

    @Test
    func stallsShorterThanASecondAreIgnored() {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 20, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 20.4)
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 30.4)
        #expect(accounting.stallCount == 0)
        #expect(accounting.reviewTrigger(
            now: 31, facts: .init(
                deliveredKbps: 4000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true)) == nil)
    }

    /// One plan lowers at most once; the lowered plan gets a fresh plan
    /// period and lowers again from its own delivered bitrate if it still
    /// stalls.
    @Test
    func aLoweredPlanLowersOnceAndItsReplacementLowersAgain() throws {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 37)
        let first = accounting.reviewTrigger(
            now: 38, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true))
        #expect(first?.estimateKbps == 5600)
        accounting.noteLowering(at: 38, action: "lowered")
        // The same plan does not lower twice.
        accounting.waitBegan(at: 60, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 68)
        #expect(accounting.reviewTrigger(
            now: 70, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true)) == nil)

        // The replacement plan (adopted by the replan) has its own grace and
        // lowers from its own delivered bitrate once that grace is over.
        var lowerPlan = accounting
        lowerPlan.planAdopted(at: 72)
        lowerPlan.waitBegan(at: 72, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        lowerPlan.playbackResumed(at: 73)
        lowerPlan.waitBegan(at: 90, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        lowerPlan.playbackResumed(at: 97)
        let second = lowerPlan.reviewTrigger(
            now: 98, facts: .init(
                deliveredKbps: 5600, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true))
        #expect(second?.estimateKbps == 3920)
    }

    // MARK: What a trigger offers

    /// The session asks before it lowers a quality the viewer picked, so the
    /// trigger has to reach it.
    @Test
    func aPickedQualityIsOfferedALowering() {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 37)
        #expect(accounting.reviewTrigger(
            now: 38, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: 500,
                isAuto: false, qualityReductionUnavailable: false,
                lowerRungAvailable: true)) != nil)
    }

    /// A trigger that was held back fires again, a sent one waits a minute for
    /// its plan, and starting over times a stall in progress from that moment.
    @Test
    func aLoweringIsConsumedOnlyWhenItIsSent() {
        var accounting = StallFixture.playedPlan()
        let facts = PlaybackStallAccounting.TriggerFacts(
            deliveredKbps: 8000, measuredThroughputKbps: nil,
            isAuto: true, qualityReductionUnavailable: false, lowerRungAvailable: true)
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        #expect(accounting.reviewTrigger(now: 36, facts: facts) != nil)
        #expect(accounting.reviewTrigger(now: 37, facts: facts) != nil)

        accounting.noteLowering(at: 37, action: "lowered")
        #expect(accounting.reviewTrigger(now: 96, facts: facts) == nil)
        #expect(accounting.reviewTrigger(now: 97, facts: facts) == nil)
        #expect(accounting.reviewTrigger(now: 102, facts: facts) == nil)
        #expect(accounting.reviewTrigger(now: 103, facts: facts) != nil)
    }

    @Test
    func noLowerRungOrUnavailableReductionMeansNoLowering() {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 37)
        #expect(accounting.reviewTrigger(
            now: 38, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: false)) == nil)
        #expect(accounting.reviewTrigger(
            now: 38, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: true,
                lowerRungAvailable: true)) == nil)
    }
}

struct PlaybackStallClassificationTests {
    // MARK: What is not a network stall

    /// Buffered media past the playhead means the decoder/renderer is behind,
    /// not the link: a renderer wait does not count unless the buffer falls.
    @Test
    func aRendererWaitWithBufferedMediaDoesNotCount() {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 5, onSoftwareRoute: false)
        accounting.playbackResumed(at: 40)
        #expect(accounting.stallCount == 0)
        #expect(accounting.reviewTrigger(
            now: 41, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: 500,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true)) == nil)
    }

    @Test
    func aRendererWaitCountsFromWhenTheBufferFalls() {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 5, onSoftwareRoute: false)
        // Buffer drains to the threshold at 34: the stall clock starts there.
        accounting.bufferChanged(at: 34, aheadSeconds: 0.5, onSoftwareRoute: false)
        accounting.playbackResumed(at: 36)
        #expect(accounting.stallCount == 1)
        #expect(Int(accounting.longestStallSeconds) == 2)
    }

    @Test
    func softwareRouteRendererWaitWithAmpleBufferStaysTheRenderers() {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 6, onSoftwareRoute: true)
        // On the software route the ample threshold is 5 s and a wait that
        // began above it stays the renderer's until it ends.
        accounting.bufferChanged(at: 33, aheadSeconds: 7, onSoftwareRoute: true)
        accounting.playbackResumed(at: 39)
        #expect(accounting.stallCount == 0)
    }

    /// A wait after a seek belongs to the seek until playback runs.
    @Test
    func aSeekWaitIsNotANetworkStall() {
        var accounting = StallFixture.playedPlan()
        accounting.seekBegan(at: 30)
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 34)
        #expect(accounting.stallCount == 0)
    }

    @Test
    func anOutageWaitIsNotANetworkStall() {
        var accounting = StallFixture.playedPlan()
        accounting.outageBegan(at: 30)
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 50)
        accounting.outageEnded(at: 50)
        #expect(accounting.stallCount == 0)
    }

    @Test
    func aPauseAndResumeIsNotAStall() {
        var accounting = StallFixture.playedPlan()
        accounting.paused(at: 30)
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 40)
        #expect(accounting.stallCount == 0)
    }
}

struct PlaybackStallSummaryTests {
    // MARK: Summary accounting

    @Test
    func playedTimeCountsPlaybackRatherThanElapsedTime() {
        var accounting = StallFixture.playedPlan()
        // 0→10 and 10→20 are playback; 20→900 is a seek and is skipped.
        _ = StallFixture.advance(&accounting, from: 0.5, to: 20.5)
        accounting.tick(
            at: 21, position: 900, playing: true,
            facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: nil, isAuto: true,
                qualityReductionUnavailable: false, lowerRungAvailable: true))
        let diagnostics = accounting.diagnostics(deliveredKbps: 8000)
        let playedMs = Int(diagnostics["played_ms"] ?? "0") ?? 0
        #expect(playedMs >= 19_000 && playedMs <= 21_000)
    }

    @Test
    func theSummaryCarriesTheContractsOwnKeys() {
        var accounting = StallFixture.playedPlan()
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 36)
        _ = accounting.reviewTrigger(
            now: 37, facts: .init(
                deliveredKbps: 8000, measuredThroughputKbps: nil,
                isAuto: true, qualityReductionUnavailable: false,
                lowerRungAvailable: true))
        accounting.noteLowering(at: 37, action: "lowered")
        let diagnostics = accounting.diagnostics(deliveredKbps: 8000, throughputKbps: 4200)
        #expect(diagnostics["stall_count"] == "1")
        #expect(diagnostics["stall_total_ms"] == "6000")
        #expect(diagnostics["delivered_kbps"] == "8000")
        #expect(diagnostics["played_ms"] != nil)
        #expect(diagnostics["stall_longest_ms"] == "6000")
        #expect(diagnostics["buffering_mode"] == "always")
        #expect(diagnostics["buffering_action"] == "lowered")
        #expect(diagnostics["stall_basis"] == "playing")
        #expect(diagnostics["throughput_kbps"] == "4200")
        // The clean window restarted at the stall, so it is under two minutes.
        #expect(diagnostics["clean_played_ms"] == nil)
        #expect(diagnostics["headroom_kbps"] == nil)
    }

    @Test
    func headroomNeedsACleanWindowOfTwoMinutes() {
        var accounting = StallFixture.playedPlan(at: 0)
        // No stalls for 130 s: clean window reaches 2 minutes.
        _ = StallFixture.advance(&accounting, from: 0.5, to: 130.5)
        let withHeadroom = accounting.diagnostics(deliveredKbps: 8000, throughputKbps: 12000, headroomKbps: 5000)
        #expect(withHeadroom["clean_played_ms"] != nil)
        #expect(withHeadroom["headroom_kbps"] == "5000")

        // A stall resets the clean window.
        accounting.waitBegan(at: 131, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 133)
        let reset = accounting.diagnostics(deliveredKbps: 8000, throughputKbps: 4000, headroomKbps: 5000)
        #expect(reset["clean_played_ms"] == nil)
        #expect(reset["headroom_kbps"] == nil)
    }
}

extension PlaybackStallAccountingTests {
    @Test
    func repeatedSkipsAndTrackSwitchesDoNotSuggestLowerQuality() {
        var accounting = StallFixture.playedPlan()
        for time in [30.0, 40, 50, 60] {
            if time < 50 {
                accounting.seekBegan(at: time)
                accounting.playbackResumed(at: time + 0.2)
            } else {
                accounting.allowMediaToSettle(at: time)
            }
            accounting.waitBegan(at: time + 0.3, bufferedAheadSeconds: 0, onSoftwareRoute: false)
            accounting.playbackResumed(at: time + 2.1)
            #expect(StallFixture.advance(&accounting, from: time + 3, to: time + 4) == nil)
        }
        #expect(accounting.stallCount == 0)
    }

    @Test
    func sustainedStarvationAfterTrackChangeStillTriggers() {
        var accounting = StallFixture.playedPlan()
        accounting.allowMediaToSettle(at: 30)
        accounting.waitBegan(at: 30, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        #expect(StallFixture.advance(&accounting, from: 30, to: 37) == nil)
        #expect(StallFixture.advance(&accounting, from: 37, to: 38) != nil)
        accounting.playbackResumed(at: 39)
        #expect(accounting.totalStalledSeconds == 7)
    }
}
