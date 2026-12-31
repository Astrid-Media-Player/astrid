//
//  PlayerControlsVisibility.swift
//  Astrid
//

import Foundation
import Observation

/// When the player's chrome is on screen.
///
/// The video is the focus: the controls reveal when the pointer moves over
/// the player, stay while the viewer is using them
/// (a menu open, a scrub in progress), and fade out after a quiet period while
/// playback runs. Paused playback keeps them: the viewer must always have a
/// way to resume. This is the official macOS player's rule — a timer that
/// hides only while playing and is re-armed by every reveal.
@MainActor
@Observable
final class PlayerControlsVisibility {
    /// Quiet time before the controls fade while playing.
    nonisolated static let autoHideDelay: Duration = .milliseconds(500)
    /// Quiet time after Tab if no control takes focus.
    static let keyboardDelay: Duration = .seconds(5)

    typealias CancelTimer = @MainActor () -> Void
    typealias ScheduleTimer = @MainActor (Duration, @escaping @MainActor () -> Void) -> CancelTimer

    /// Whether the chrome is shown.
    private(set) var isShown = true
    private var timing: PlayerTiming.Controls = .normal
    private var hasControlFocus = false

    func setTiming(_ value: PlayerTiming.Controls) {
        guard timing != value else { return }
        timing = value
        reveal()
    }

    func setControlFocus(_ focused: Bool) {
        guard hasControlFocus != focused else { return }
        hasControlFocus = focused
        reveal()
    }

    /// Allow extra time to click when the pointer stops over a control.
    private(set) var isPointerOverControls = false
    /// A menu (NSMenu / SwiftUI Menu) is open, which keeps them up.
    private(set) var isMenuOpen = false
    /// A scrub drag is in progress, which keeps them up.
    private(set) var isScrubbing = false
    /// Playback is running and the viewer wants it to; only then may the
    /// controls hide. Paused, ended or failed playback keeps them.
    private(set) var isPlaying = false

    /// VoiceOver or Switch Control is on. Neither moves the pointer, so hidden
    /// controls would have no way back.
    private(set) var usesAssistiveNavigation = false

    @ObservationIgnored private var cancelTimer: CancelTimer?
    @ObservationIgnored private let delay: Duration
    @ObservationIgnored private let hoverDelay: Duration
    @ObservationIgnored private let scheduleTimer: ScheduleTimer

    init(
        delay: Duration = PlayerControlsVisibility.autoHideDelay,
        hoverDelay: Duration = .milliseconds(1500),
        scheduleTimer: @escaping ScheduleTimer = PlayerControlsVisibility.scheduleTask
    ) {
        self.hoverDelay = hoverDelay
        self.delay = delay
        self.scheduleTimer = scheduleTimer
    }

    /// Whether the hide timer is armed.
    var isHideScheduled: Bool { cancelTimer != nil }

    /// Whether the controls may hide right now: playing, and the viewer is
    /// not holding a menu or scrub open.
    var canHide: Bool {
        timing != .always && !hasControlFocus && Self.shouldHide(isShown: isShown, isPlaying: isPlaying,
                        isMenuOpen: isMenuOpen, isScrubbing: isScrubbing,
                        usesAssistiveNavigation: usesAssistiveNavigation)
    }

    /// Movement over the player (or any interaction) brings the controls up
    /// and restarts the quiet period.
    func reveal() {
        if !isShown { isShown = true }
        scheduleHide()
    }

    /// Tab is moving through the controls, so they stay long enough to use one.
    func revealForKeyboard() {
        if !isShown { isShown = true }
        scheduleHide(after: Self.keyboardDelay)
    }

    /// Return to the shorter delay when the pointer leaves the player.
    func pointerLeftPlayer() {
        setPointerOverControls(false)
    }

    func setPlaying(_ playing: Bool) {
        guard isPlaying != playing else { return }
        isPlaying = playing
        if playing {
            scheduleHide()
        } else {
            // Paused, ended or failed: the controls stay, always reachable.
            cancelHide()
            if !isShown { isShown = true }
        }
    }

    func setPointerOverControls(_ over: Bool) {
        guard isPointerOverControls != over else { return }
        isPointerOverControls = over
        scheduleHide()
    }

    func setMenuOpen(_ open: Bool) {
        guard isMenuOpen != open else { return }
        isMenuOpen = open
        if open { cancelHide() } else { scheduleHide() }
    }

    func setScrubbing(_ scrubbing: Bool) {
        guard isScrubbing != scrubbing else { return }
        isScrubbing = scrubbing
        if scrubbing { cancelHide() } else { scheduleHide() }
    }

    func setAssistiveNavigation(_ isOn: Bool) {
        guard usesAssistiveNavigation != isOn else { return }
        usesAssistiveNavigation = isOn
        reveal()
    }

    /// Keeps the controls up without a timer (for example, while the player is
    /// being presented).
    func pin() {
        cancelHide()
        if !isShown { isShown = true }
    }

    /// Recomputes the hide timer from the current state.
    func scheduleHide() {
        scheduleHide(after: isPointerOverControls ? hoverDelay : delay)
    }

    private func scheduleHide(after quietPeriod: Duration) {
        cancelHide()
        guard canHide else { return }
        cancelTimer = scheduleTimer(timing == .extended ? .seconds(8) : quietPeriod) { [weak self] in
            self?.hideIfAllowed()
        }
    }

    private static func scheduleTask(
        after delay: Duration, action: @escaping @MainActor () -> Void
    ) -> CancelTimer {
        let task = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            action()
        }
        return { task.cancel() }
    }

    private func hideIfAllowed() {
        cancelTimer = nil
        // A pause, menu or drag may have interrupted the quiet period.
        guard canHide else { return }
        isShown = false
    }

    private func cancelHide() {
        cancelTimer?()
        cancelTimer = nil
    }

    /// Hover changes the delay, never eligibility.
    static func shouldHide(
        isShown: Bool,
        isPlaying: Bool,
        isMenuOpen: Bool,
        isScrubbing: Bool,
        usesAssistiveNavigation: Bool = false
    ) -> Bool {
        isShown && isPlaying && !isMenuOpen && !isScrubbing && !usesAssistiveNavigation
    }
}
