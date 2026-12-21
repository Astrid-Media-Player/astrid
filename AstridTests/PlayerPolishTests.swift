//
//  PlayerPolishTests.swift
//  AstridTests
//
//  The player polish pass: auto-hiding controls, the persistent volume and
//  mute state, the bandwidth probe arithmetic and read meter, and the seek
//  tick filter. No player, window or server is started.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Controls visibility

@MainActor
struct PlayerControlsVisibilityTests {
    @Test
    func stationaryPointerOverControlsEventuallyHidesThem() async throws {
        let controls = PlayerControlsVisibility(delay: .seconds(5), hoverDelay: .milliseconds(20))
        controls.setPlaying(true)
        controls.setPointerOverControls(true)
        #expect(controls.isHideScheduled)
        try await Task.sleep(for: .milliseconds(80))
        #expect(!controls.isShown)
        controls.pointerLeftPlayer()
        #expect(!controls.isShown)
        controls.reveal()
        #expect(controls.isShown)
    }

    @Test
    func controlsHideWhilePlayingOnlyAfterAQuietPeriod() async throws {
        let controls = PlayerControlsVisibility(delay: .milliseconds(40))
        controls.setPlaying(true)
        #expect(controls.isShown)
        #expect(controls.isHideScheduled)
        try await Task.sleep(for: .milliseconds(90))
        #expect(!controls.isShown)
    }

    @Test
    func movingThePointerBringsHiddenControlsBack() async throws {
        let controls = PlayerControlsVisibility(delay: .milliseconds(20))
        controls.setPlaying(true)
        try await Task.sleep(for: .milliseconds(60))
        #expect(!controls.isShown)
        controls.reveal()
        #expect(controls.isShown)
        #expect(controls.isHideScheduled)
    }

    @Test
    func pausedPlaybackAlwaysKeepsTheControls() async throws {
        let controls = PlayerControlsVisibility(delay: .milliseconds(20))
        controls.setPlaying(false)
        #expect(controls.isShown)
        #expect(!controls.isHideScheduled)
        // A pause while the timer is running cancels it and brings the
        // controls back: the viewer must be able to resume.
        controls.setPlaying(true)
        #expect(controls.isHideScheduled)
        controls.setPlaying(false)
        try await Task.sleep(for: .milliseconds(60))
        #expect(controls.isShown)
        #expect(!controls.isHideScheduled)
    }

    @Test
    func openMenusKeepTheChromeUp() async throws {
        let controls = PlayerControlsVisibility(delay: .milliseconds(20))
        controls.setPlaying(true)
        controls.setMenuOpen(true)
        try await Task.sleep(for: .milliseconds(60))
        #expect(controls.isShown)
        controls.setMenuOpen(false)
        // Closing the menu restarts the quiet period.
        #expect(controls.isHideScheduled)
        try await Task.sleep(for: .milliseconds(60))
        #expect(!controls.isShown)
    }

    @Test
    func scrubbingKeepsTheControlsUpUntilItEnds() async throws {
        let controls = PlayerControlsVisibility(delay: .milliseconds(20))
        controls.setPlaying(true)
        controls.setScrubbing(true)
        try await Task.sleep(for: .milliseconds(60))
        #expect(controls.isShown)
        controls.setScrubbing(false)
        #expect(controls.isHideScheduled)
        try await Task.sleep(for: .milliseconds(60))
        #expect(!controls.isShown)
    }

    @Test
    func theHideRuleIsPureAndMatchesTheModel() {
        #expect(PlayerControlsVisibility.shouldHide(
            isShown: true, isPlaying: true,
            isMenuOpen: false, isScrubbing: false))
        #expect(!PlayerControlsVisibility.shouldHide(
            isShown: true, isPlaying: false,
            isMenuOpen: false, isScrubbing: false))
        #expect(!PlayerControlsVisibility.shouldHide(
            isShown: true, isPlaying: true,
            isMenuOpen: true, isScrubbing: false))
        #expect(!PlayerControlsVisibility.shouldHide(
            isShown: true, isPlaying: true,
            isMenuOpen: false, isScrubbing: true))
    }
}

// MARK: - Volume and mute

@MainActor
struct PlayerVolumeTests {
    @Test
    func firstLaunchDefaultsToFullUnmutedVolume() {
        let name = "astrid.tests.volume.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PlayerVolumeStore(defaults: defaults)
        #expect(store.volume == 1.0)
        #expect(store.isMuted == false)
        #expect(store.effectiveVolume == 1.0)
    }

    @Test
    func volumeAndMuteArePersistedAndRestoredAcrossLaunches() {
        let name = "astrid.tests.volume.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let first = PlayerVolumeStore(defaults: defaults)
        first.save(volume: 0.35, isMuted: true)
        // A new store over the same defaults is the next app launch.
        let next = PlayerVolumeStore(defaults: defaults)
        #expect(abs(next.volume - 0.35) < 0.0001)
        #expect(next.isMuted)
        #expect(next.effectiveVolume == 0)
    }

    @Test
    func theModelAppliesTheEffectiveGainAndUnmutesOnVolumeUp() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var volumes: [Double] = []
        model.onVolumeChange = { volumes.append($0) }
        var muteToggles = 0
        model.onToggleMute = { muteToggles += 1 }

        model.update(volume: 0.6, isMuted: true)
        #expect(model.audibleVolume == 0)
        #expect(model.effectiveVolume == 0)
        // Moving the slider up (or stepping the volume) is a request to hear
        // it: the mute flag clears at the same time.
        model.setVolume(0.8)
        #expect(model.isMuted == false)
        #expect(abs(model.audibleVolume - 0.8) < 0.0001)
        #expect(volumes == [0.8])
        // A zero volume is silent and reads as muted.
        model.setVolume(0)
        #expect(model.audibleVolume == 0)
        #expect(model.volume == 0)
        // A step up from silence restores sound.
        model.stepVolume(by: 0.1)
        #expect(abs(model.audibleVolume - 0.1) < 0.0001)
        #expect(model.isMuted == false)
        model.toggleMute()
        #expect(muteToggles == 1)
        model.update(volume: 0.5, isMuted: true)
        #expect(model.isMuted)
        #expect(model.audibleVolume == 0)
    }
}

// MARK: - Speed

@MainActor
struct PlayerSpeedTests {
    @Test
    func firstLaunchDefaultsToNormalSpeed() {
        let name = "astrid.tests.speed.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PlayerSpeedStore(defaults: defaults)
        #expect(store.speed == 1.0)
    }

    @Test
    func speedIsPersistedAndRestoredAcrossLaunches() {
        let name = "astrid.tests.speed.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let first = PlayerSpeedStore(defaults: defaults)
        first.save(speed: 1.5)
        let next = PlayerSpeedStore(defaults: defaults)
        #expect(abs(next.speed - 1.5) < 0.0001)
    }

    @Test
    func aRawValueSnapsToTheNearestOfferedRate() {
        // Values the menu never wrote are clamped and snapped so no rate is
        // left unmarked.
        #expect(PlayerSpeedStore.normalize(0.1) == 0.5)
        #expect(PlayerSpeedStore.normalize(3.0) == 2.0)
        #expect(PlayerSpeedStore.normalize(1.3) == 1.25)
        #expect(PlayerSpeedStore.normalize(.nan) == 1.0)
    }

    @Test
    func theModelForwardsTheChosenSpeed() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var speeds: [Double] = []
        model.onSpeedChange = { speeds.append($0) }

        model.setSpeed(1.5)
        #expect(abs(model.speed - 1.5) < 0.0001)
        #expect(speeds == [1.5])
        // A value outside the offered set is snapped before it is applied.
        model.setSpeed(3.0)
        #expect(model.speed == 2.0)
        #expect(speeds == [1.5, 2.0])
    }

    @Test
    func theMenuListsTheSixRates() {
        let model = PlayerModel(title: "T", subtitle: nil)
        #expect(model.speedChoices == [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
        #expect(PlayerSpeedStore.label(for: 1.0) == "1×")
        #expect(PlayerSpeedStore.label(for: 1.25) == "1.25×")
        #expect(PlayerSpeedStore.label(for: 0.5) == "0.5×")
    }
}

// MARK: - Subtitle appearance

@MainActor
struct PlayerSubtitleTests {
    @Test
    func firstLaunchDefaultsToTheCurrent28ptFullOpacityLook() {
        let name = "astrid.tests.subtitle.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PlayerSubtitleStore(defaults: defaults)
        #expect(store.size == 28)
        #expect(store.opacity == 1.0)
    }

    @Test
    func sizeAndOpacityArePersistedAndRestoredAcrossLaunches() {
        let name = "astrid.tests.subtitle.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let first = PlayerSubtitleStore(defaults: defaults)
        first.save(size: 36, opacity: 0.7)
        // A new store over the same defaults is the next app launch.
        let next = PlayerSubtitleStore(defaults: defaults)
        #expect(abs(next.size - 36) < 0.0001)
        #expect(abs(next.opacity - 0.7) < 0.0001)
    }

    @Test
    func outOfRangeValuesAreClampedOnSaveAndRead() {
        let name = "astrid.tests.subtitle.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let store = PlayerSubtitleStore(defaults: defaults)
        store.save(size: 999, opacity: 1.5)
        #expect(store.size == PlayerSubtitleStore.sizeRange.upperBound)
        #expect(store.opacity == 1.0)

        // A value the app did not write (e.g. an old defaults entry) is also
        // clamped on read, so a bad stored number can never break the overlay.
        defaults.set(-20, forKey: PlayerSubtitleStore.sizeKey)
        defaults.set(-0.3, forKey: PlayerSubtitleStore.opacityKey)
        #expect(store.size == PlayerSubtitleStore.sizeRange.lowerBound)
        #expect(store.opacity == 0)
    }
}

// MARK: - Bandwidth probe arithmetic

struct BandwidthProbeMeterTests {
    @Test
    func aQuickProbeStopsAtTheFirstWindowThatReachesTheTarget() {
        var meter = BandwidthProbeMeter(mode: .quick(targetKbps: 13_500))
        // Window 0 is ramp-up: even a huge burst there proves nothing.
        meter.receive(10_000_000, at: 100)
        #expect(meter.stoppedAtMilliseconds == nil)
        // Window 1 (0.5–1.0 s): 1 MB in 500 ms = 16 Mbps, over the target.
        meter.receive(1_000_000, at: 600)
        // The tick closes window 1 at its end.
        let stopped = meter.advance(to: 1_000)
        #expect(stopped)
        #expect(meter.stoppedAtMilliseconds == 1_000)
        let result = meter.result
        #expect(result?.kbps == 13_500)
        #expect(result?.lowerBound == true)
        #expect(result?.bytes == 1_000_000)
        #expect(result?.durationMilliseconds == 500)
    }

    @Test
    func aSettledQuickProbeUsesTheLastTwoCompleteWindowsAfterRampUp() {
        var meter = BandwidthProbeMeter(mode: .quick(targetKbps: nil))
        // Window 0: 500 KB (ramp-up, never counts); window 1: 250 KB;
        // window 2: 300 KB; window 3: 400 KB; window 4: 350 KB; window 5: 450 KB.
        meter.receive(500_000, at: 10)
        meter.receive(250_000, at: 550)
        meter.receive(300_000, at: 1_050)
        meter.receive(400_000, at: 1_550)
        meter.receive(350_000, at: 2_050)
        meter.receive(450_000, at: 2_550)
        // The clock reaches the quick budget (3 s).
        let stopped = meter.advance(to: 3_000)
        #expect(stopped)
        let result = meter.result
        // Last two complete windows after window 0: 350 KB + 450 KB = 800 KB
        // over 1000 ms = 6.4 Mbps, a settled (not lower-bound) reading.
        #expect(result?.kbps == 6_400)
        #expect(result?.lowerBound == false)
        #expect(result?.durationMilliseconds == 1_000)
    }

    @Test
    func aStalledTransferLowersTheSettledResult() {
        var meter = BandwidthProbeMeter(mode: .quick(targetKbps: nil))
        meter.receive(500_000, at: 10)
        meter.receive(250_000, at: 550)
        meter.receive(300_000, at: 1_050)
        meter.receive(400_000, at: 1_550)
        // The clock reaches the quick budget (3 s) with no more data: windows
        // 4 and 5 are empty, so nothing is measured.
        let stopped = meter.advance(to: 3_000)
        #expect(stopped)
        #expect(meter.result == nil)
    }

    @Test
    func aFastTransferBeforeTheSecondWindowIsALowerBoundOverTheWholeTransfer() {
        var meter = BandwidthProbeMeter(mode: .quick(targetKbps: 13_500))
        meter.receive(100_000_000, at: 100)
        meter.transferEnded(at: 300)
        let result = meter.result
        #expect(result?.lowerBound == true)
        #expect(result?.kbps == 13_500)
    }

    @Test
    func aWholeTransferInUnderASecondIsMeasuredOverTheWholeTransfer() {
        var meter = BandwidthProbeMeter(mode: .quick(targetKbps: nil))
        // Every requested byte (100 MB) arrives in the first 900 ms, before
        // window 1 completes: the whole transfer, ramp included.
        meter.receive(100_000_000, at: 300)
        meter.transferEnded(at: 900)
        let result = meter.result
        #expect(result?.lowerBound == true)
        #expect(result?.kbps == 888_888)
    }

    @Test
    func theAccurateTestSettlesOverTheFinalSixWindows() {
        var meter = BandwidthProbeMeter(mode: .accurate)
        for window in 0..<20 {
            meter.receive(125_000, at: window * 500 + 10) // 2 Mbps per window
        }
        let stopped = meter.advance(to: 10_000)
        #expect(stopped)
        let result = meter.result
        #expect(result?.kbps == 2_000)
        #expect(result?.lowerBound == false)
        #expect(result?.durationMilliseconds == 3_000)
    }
}

// MARK: - Upstream read meter

struct UpstreamReadMeterTests {
    @Test
    func theRateIsBytesOverTimeReceivingWithEachTickChargedItsWholeInterval() {
        var meter = UpstreamReadMeter()
        meter.note(totalBytes: 0, atMilliseconds: 0)
        // 1 MB in the first second = 8 Mbps: one second of receiving is enough.
        meter.note(totalBytes: 1_000_000, atMilliseconds: 1_000)
        #expect(meter.throughputKbps == 8_000)
        meter.note(totalBytes: 2_000_000, atMilliseconds: 2_000)
        // 2 MB over 2 s = 8 Mbps.
        #expect(meter.throughputKbps == 8_000)
    }

    @Test
    func aTickWithNoDataIsNotReceivingTimeAndAGapDoesNotCount() {
        var meter = UpstreamReadMeter()
        meter.note(totalBytes: 0, atMilliseconds: 0)
        meter.note(totalBytes: 125_000, atMilliseconds: 1_000) // 1 Mbps over 1 s
        // No bytes for 10 s: the reader is parked.
        meter.note(totalBytes: 125_000, atMilliseconds: 11_000)
        meter.note(totalBytes: 250_000, atMilliseconds: 12_000)
        // Only the seconds that saw data count: 1 Mbps.
        #expect(meter.throughputKbps == 1_000)
        // A tick 5 s later is outside the tick limit and stays out.
        meter.note(totalBytes: 500_000, atMilliseconds: 17_000)
        #expect(meter.throughputKbps == 1_000)
    }

    @Test
    func theLinkRateVetoesASlowReaderShare() {
        var meter = UpstreamReadMeter()
        meter.note(totalBytes: 0, atMilliseconds: 0, deviceBytes: 0)
        // Another reader shares the link: the pump sees a small share, the
        // device received plenty.
        meter.note(totalBytes: 500_000, atMilliseconds: 1_000, shared: true, deviceBytes: 5_000_000)
        meter.note(totalBytes: 1_000_000, atMilliseconds: 2_000, shared: true, deviceBytes: 10_000_000)
        #expect(meter.throughputKbps == nil)
        #expect(meter.linkThroughputKbps == 40_000)
    }

    @Test
    func adoptionAndCleanWindowResetStartNewBooks() {
        var meter = UpstreamReadMeter()
        meter.note(totalBytes: 0, atMilliseconds: 0)
        meter.note(totalBytes: 1_000_000, atMilliseconds: 1_000)
        #expect(meter.throughputKbps == 8_000)
        meter.planAdopted()
        #expect(meter.throughputKbps == nil)
        #expect(meter.headroomKbps == nil)
        meter.note(totalBytes: 0, atMilliseconds: 0)
        meter.note(totalBytes: 2_000_000, atMilliseconds: 2_000)
        #expect(meter.headroomKbps == 8_000)
        meter.resetRecovery()
        #expect(meter.headroomKbps == nil)
    }
}

// MARK: - Slow-link evidence

@MainActor
struct SlowLinkEvidenceTests {
    private func facts(
        delivered: Int,
        measured: Int?,
        link: Int?,
        isAuto: Bool = true,
        lowerRung: Bool = true
    ) -> PlaybackStallAccounting.TriggerFacts {
        PlaybackStallAccounting.TriggerFacts(
            deliveredKbps: delivered,
            measuredThroughputKbps: measured,
            linkThroughputKbps: link,
            isAuto: isAuto,
            qualityReductionUnavailable: false,
            lowerRungAvailable: lowerRung)
    }

    @Test
    func aReaderPacedUnderReadWithAFastLinkDoesNotRecordALearnedLimit() {
        var accounting = PlaybackStallAccounting(planStartedAt: 0)
        accounting.planAdopted(at: 0)
        // The pump read 6.75 Mbps (media pace) but the link carried 200 Mbps:
        // the device's own receive count shows the link is not the problem.
        accounting.waitBegan(at: 0, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 0)
        accounting.waitBegan(at: 20, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        let lowering = accounting.reviewTrigger(
            now: 26, facts: facts(delivered: 10_800, measured: 6_750, link: 200_000))
        // The stall still lowers Auto (a smaller stream also helps a slow
        // server), but with no link evidence: no observed throughput, so the
        // server records no learned limit.
        #expect(lowering?.estimateKbps == 7_560)
        #expect(lowering?.observedThroughputKbps == nil)
        #expect(lowering?.hasSlowLinkEvidence == false)
    }

    @Test
    func aGenuinelySlowLinkCarriesTheObservedThroughput() {
        var accounting = PlaybackStallAccounting(planStartedAt: 0)
        accounting.planAdopted(at: 0)
        accounting.waitBegan(at: 0, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        accounting.playbackResumed(at: 0)
        accounting.waitBegan(at: 20, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        let lowering = accounting.reviewTrigger(
            now: 26, facts: facts(delivered: 10_800, measured: 6_750, link: 6_750))
        #expect(lowering?.observedThroughputKbps == 6_750)
        #expect(lowering?.hasSlowLinkEvidence == true)
    }

    @Test
    func theCleanWindowResetTellsTheHostToRestartItsMeter() {
        var accounting = PlaybackStallAccounting(planStartedAt: 0)
        accounting.newAttempt(at: 0)
        let first = accounting.consumeCleanWindowReset()
        let second = accounting.consumeCleanWindowReset()
        #expect(first)
        #expect(!second)
        accounting.paused(at: 10)
        let afterPause = accounting.consumeCleanWindowReset()
        #expect(afterPause)
    }
}
