//
//  PlayerControlsVisibilityTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct PlayerControlsVisibilityTests {
    @Test
    func focusKeepsControlsVisibleUntilItLeavesTheControlGroup() {
        let timer = ManualControlsTimer()
        let controls = PlayerControlsVisibility(scheduleTimer: timer.schedule)
        controls.setPlaying(true)
        controls.setControlFocus(true)
        controls.revealForKeyboard()
        timer.advance(by: PlayerControlsVisibility.keyboardDelay + .seconds(1))
        #expect(controls.isShown)
        #expect(!controls.isHideScheduled)

        controls.setControlFocus(false)
        timer.advance(by: PlayerControlsVisibility.autoHideDelay)
        #expect(!controls.isShown)
    }

    @Test
    func timingAndFocusOverrideTheQuietPeriod() {
        let timer = ManualControlsTimer()
        let controls = PlayerControlsVisibility(scheduleTimer: timer.schedule)
        controls.setPlaying(true)
        controls.setTiming(.extended)
        timer.advance(by: .seconds(7))
        #expect(controls.isShown)
        timer.advance(by: .seconds(1))
        #expect(!controls.isShown)
        controls.setControlFocus(true)
        controls.revealForKeyboard()
        timer.advance(by: .seconds(15))
        #expect(controls.isShown)
        #expect(!controls.isHideScheduled)
        controls.setControlFocus(false)
        #expect(controls.isHideScheduled)
        controls.setTiming(.always)
        timer.advance(by: .seconds(60))
        #expect(controls.isShown)
        #expect(!controls.isHideScheduled)
        controls.setTiming(.normal)
        timer.advance(by: .seconds(1))
        #expect(!controls.isShown)
    }

    @Test
    func pointerOverControlsKeepsThemUntilItLeaves() {
        let timer = ManualControlsTimer()
        let controls = PlayerControlsVisibility(
            delay: .milliseconds(40), scheduleTimer: timer.schedule)
        controls.setPlaying(true)
        timer.advance(by: .milliseconds(20))
        controls.setPointerOverControls(true)
        #expect(!controls.isHideScheduled)
        timer.advance(by: .seconds(60))
        #expect(controls.isShown)

        // Leaving, or the player going away under the pointer, starts the quiet period.
        controls.pointerLeftPlayer()
        #expect(controls.isHideScheduled)
        timer.advance(by: .milliseconds(40))
        #expect(!controls.isShown)
        controls.reveal()
        #expect(controls.isShown)
    }

    @Test
    func controlsHideWhilePlayingOnlyAfterAQuietPeriod() {
        let timer = ManualControlsTimer()
        let controls = PlayerControlsVisibility(delay: .milliseconds(40), scheduleTimer: timer.schedule)
        controls.setPlaying(true)
        #expect(controls.isHideScheduled)

        timer.advance(by: .milliseconds(39))
        #expect(controls.isShown)
        timer.advance(by: .milliseconds(1))
        #expect(!controls.isShown)
        #expect(!controls.isHideScheduled)
    }

    /// Each control takes another press of Tab, so half a second is not enough.
    @Test
    func tabBringsTheControlsUpForLongEnoughToUseThem() {
        let timer = ManualControlsTimer()
        let controls = PlayerControlsVisibility(delay: .milliseconds(20), scheduleTimer: timer.schedule)
        controls.setPlaying(true)
        timer.advance(by: .milliseconds(20))
        #expect(!controls.isShown)

        controls.revealForKeyboard()
        #expect(controls.isShown)
        timer.advance(by: .milliseconds(4999))
        #expect(controls.isShown)
        timer.advance(by: .milliseconds(1))
        #expect(!controls.isShown)
    }

    /// VoiceOver never moves the pointer, so controls that hid could not return.
    @Test
    func controlsStayUpForAssistiveNavigation() {
        let timer = ManualControlsTimer()
        let controls = PlayerControlsVisibility(delay: .milliseconds(20), scheduleTimer: timer.schedule)
        controls.setPlaying(true)
        timer.advance(by: .milliseconds(20))
        #expect(!controls.isShown)

        controls.setAssistiveNavigation(true)
        #expect(controls.isShown)
        #expect(!controls.isHideScheduled)

        controls.setAssistiveNavigation(false)
        timer.advance(by: .milliseconds(20))
        #expect(!controls.isShown)
    }

    @Test
    func movingThePointerBringsHiddenControlsBack() {
        let timer = ManualControlsTimer()
        let controls = PlayerControlsVisibility(delay: .milliseconds(20), scheduleTimer: timer.schedule)
        controls.setPlaying(true)
        timer.advance(by: .milliseconds(20))
        #expect(!controls.isShown)

        controls.reveal()
        #expect(controls.isShown)
        #expect(controls.isHideScheduled)
        timer.advance(by: .milliseconds(19))
        #expect(controls.isShown)
        timer.advance(by: .milliseconds(1))
        #expect(!controls.isShown)
    }

    @Test
    func revealingVisibleControlsRestartsTheQuietPeriod() {
        let timer = ManualControlsTimer()
        let controls = PlayerControlsVisibility(delay: .milliseconds(20), scheduleTimer: timer.schedule)
        controls.setPlaying(true)
        timer.advance(by: .milliseconds(10))
        controls.reveal()

        timer.advance(by: .milliseconds(10))
        #expect(controls.isShown)
        timer.advance(by: .milliseconds(10))
        #expect(!controls.isShown)
    }

    @Test
    func pausedPlaybackAlwaysKeepsTheControls() {
        let timer = ManualControlsTimer()
        let controls = PlayerControlsVisibility(delay: .milliseconds(20), scheduleTimer: timer.schedule)
        #expect(controls.isShown)
        #expect(!controls.isHideScheduled)
        // A pause while the timer is running cancels it and brings the
        // controls back: the viewer must be able to resume.
        controls.setPlaying(true)
        #expect(controls.isHideScheduled)
        controls.setPlaying(false)
        timer.advance(by: .milliseconds(60))
        #expect(controls.isShown)
        #expect(!controls.isHideScheduled)
    }

    @Test
    func openMenusKeepTheChromeUp() {
        let timer = ManualControlsTimer()
        let controls = PlayerControlsVisibility(delay: .milliseconds(20), scheduleTimer: timer.schedule)
        controls.setPlaying(true)
        controls.setMenuOpen(true)
        #expect(!controls.isHideScheduled)
        timer.advance(by: .milliseconds(60))
        #expect(controls.isShown)

        controls.setMenuOpen(false)
        #expect(controls.isHideScheduled)
        timer.advance(by: .milliseconds(10))
        controls.setMenuOpen(true)
        controls.setMenuOpen(false)
        timer.advance(by: .milliseconds(10))
        #expect(controls.isShown)
        timer.advance(by: .milliseconds(10))
        #expect(!controls.isShown)
    }

    @Test
    func scrubbingKeepsTheControlsUpUntilItEnds() {
        let timer = ManualControlsTimer()
        let controls = PlayerControlsVisibility(delay: .milliseconds(20), scheduleTimer: timer.schedule)
        controls.setPlaying(true)
        controls.setScrubbing(true)
        #expect(!controls.isHideScheduled)
        timer.advance(by: .milliseconds(60))
        #expect(controls.isShown)

        controls.setScrubbing(false)
        #expect(controls.isHideScheduled)
        timer.advance(by: .milliseconds(19))
        #expect(controls.isShown)
        timer.advance(by: .milliseconds(1))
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

@MainActor
private final class ManualControlsTimer {
    private struct Entry {
        let id: Int
        let deadline: Duration
        let action: @MainActor () -> Void
    }

    private var elapsed: Duration = .zero
    private var nextID = 0
    private var entries: [Entry] = []

    func schedule(
        after delay: Duration, action: @escaping @MainActor () -> Void
    ) -> PlayerControlsVisibility.CancelTimer {
        let id = nextID
        nextID += 1
        entries.append(Entry(id: id, deadline: elapsed + delay, action: action))
        return { [weak self] in
            self?.entries.removeAll { $0.id == id }
        }
    }

    func advance(by interval: Duration) {
        elapsed += interval
        while let next = entries.min(by: { $0.deadline < $1.deadline }), next.deadline <= elapsed {
            entries.removeAll { $0.id == next.id }
            next.action()
        }
    }
}
