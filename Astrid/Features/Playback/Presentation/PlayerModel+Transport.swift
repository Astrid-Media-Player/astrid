//
//  PlayerModel+Transport.swift
//  Astrid
//

import Foundation

@MainActor
extension PlayerModel {
    var canGoToPreviousEpisode: Bool {
        previousEpisode != nil && !isChangingEpisode
    }

    var canGoToNextEpisode: Bool {
        nextEpisode != nil && !isChangingEpisode
    }

    /// False while a live channel plays that may not be paused. Play is always offered.
    var canTogglePlayback: Bool {
        !wantsToPlay || channel?.allowsTimeshift != false
    }

    /// Whether Play is to pick a paused channel up at live. A place the viewer
    /// chose during the pause is kept.
    var playReturnsToLive: Bool {
        guard !wantsToPlay, let channel else { return false }
        return channel.resumesAtLive() && !channel.hasSoughtWhilePaused
    }

    /// What the play button does, for its tooltip and for VoiceOver.
    var playbackToggleLabel: String {
        guard canTogglePlayback else { return L10n.string("This channel can't be paused") }
        return wantsToPlay ? L10n.string("Pause") : L10n.string("Play")
    }

    /// What the scrubber covers: the whole title, or a live channel's rewind
    /// window. Nil when there is nothing to scrub.
    var scrubbableRange: ClosedRange<Double>? {
        if let duration = scrubbableDuration, duration > 0 { return 0...duration }
        guard let window = channel?.window, window.canRewind else { return nil }
        return window.start...window.end
    }

    /// Whether there is anything to skip through. An unknown runtime does not
    /// prevent a skip, as in Silo's own player: the seek stops at zero and the
    /// server places the rest. A live channel needs a rewind window.
    var canSkipBack: Bool {
        guard channel?.message == nil else { return false }
        return scrubbableRange != nil || plan != nil
    }

    /// Nothing follows the live edge, so a live session playing there stays
    /// put. Only a title or a scheduled programme has a plan.
    var canSkipForward: Bool {
        canSkipBack && (plan != nil || channel?.window?.isAtEdge != true)
    }

    /// Where playback is, as VoiceOver reads it from the scrubber.
    var spokenPosition: String {
        Self.spokenPosition(positionSeconds, duration: scrubbableDuration)
    }

    nonisolated static func spokenPosition(_ seconds: Double, duration: Double?) -> String {
        let position = spokenTime(seconds)
        guard let duration, duration > 0 else { return position }
        return L10n.string(
            "{position} of {duration}",
            arguments: ["position": position, "duration": Self.spokenTime(duration)])
    }

    /// How loud playback is, as VoiceOver reads it.
    var spokenVolume: String {
        audibleVolume == 0 ? L10n.string("Muted")
            : audibleVolume.formatted(.percent.precision(.fractionLength(0)).locale(L10nFormat.locale))
    }

    private nonisolated static func spokenTime(_ seconds: Double) -> String {
        Duration.seconds(Int(saturating: max(0, seconds).rounded()))
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(L10nFormat.locale))
    }

    /// The Skip Back label/tooltip for the configured interval.
    var skipBackLabel: String {
        L10n.string("Back {seconds} seconds", arguments: ["seconds": Self.skipSecondsText(skipBackSeconds)])
    }

    /// The Skip Forward label/tooltip for the configured interval.
    var skipForwardLabel: String {
        L10n.string("Forward {seconds} seconds", arguments: ["seconds": Self.skipSecondsText(skipForwardSeconds)])
    }

    /// The interval as written in skip labels: "15" for a whole number of
    /// seconds, with one decimal only if a server ever sends a fraction.
    nonisolated static func skipSecondsText(_ seconds: Double) -> String {
        seconds.rounded() == seconds
            ? String(Int(saturating: seconds))
            : seconds.formatted(.number.precision(.fractionLength(0...1)).locale(L10nFormat.locale))
    }

    /// Seeks backwards by the configured Silo interval, clamped to the start.
    func skipBack() {
        guard canSkipBack else { return }
        skip(by: -skipBackSeconds)
    }

    /// Seeks forwards by the configured Silo interval, clamped to the end
    /// when the server knows the runtime.
    func skipForward() {
        guard canSkipForward else { return }
        skip(by: skipForwardSeconds)
    }

    /// Follows the skip button on screen.
    func takeMarkerOffer() {
        guard let target = skipper.take() else { return }
        seek(toSourcePosition: target)
    }

    var currentChapter: PlaybackChapter? { chapters.last { $0.start <= positionSeconds } }

    /// Moves to the previous episode within the current season. The stage
    /// resolves and starts the target; the model latches the transition so
    /// rapid repeated presses cannot start overlapping sessions.
    func goToPreviousEpisode() {
        guard previousEpisode != nil, canGoToPreviousEpisode else { return }
        isChangingEpisode = true
        onPreviousEpisode()
    }

    /// Moves to the next episode within the current season, with the same
    /// transition guard as `goToPreviousEpisode`.
    func goToNextEpisode() {
        guard nextEpisode != nil, canGoToNextEpisode else { return }
        isChangingEpisode = true
        onNextEpisode()
    }

    func update(episodeNavigation: EpisodeNavigation) {
        if previousEpisode != episodeNavigation.previous {
            previousEpisode = episodeNavigation.previous
        }
        if nextEpisode != episodeNavigation.next {
            nextEpisode = episodeNavigation.next
        }
    }

    func update(isChangingEpisode: Bool) {
        if self.isChangingEpisode != isChangingEpisode {
            self.isChangingEpisode = isChangingEpisode
        }
    }

    func update(skipIntervals: PlaybackSkipIntervals) {
        if skipBackSeconds != skipIntervals.backSeconds {
            skipBackSeconds = skipIntervals.backSeconds
        }
        if skipForwardSeconds != skipIntervals.forwardSeconds {
            skipForwardSeconds = skipIntervals.forwardSeconds
        }
    }
}

extension PlayerModel {
    /// Moves the playhead. The value is source time, which is what every other
    /// number the window shows is in (§5).
    func seek(toSourcePosition position: Double) {
        onSeek(clampedToTitle(position))
    }

    func skip(by seconds: Double) {
        if let onBookSeek {
            onBookSeek(bookOffset + positionSeconds + seconds)
        } else {
            onSkip(clampedToTitle(positionSeconds + seconds))
        }
    }

    private func clampedToTitle(_ position: Double) -> Double {
        // The lower bound always holds: a position before the media starts is
        // never valid. The upper bound only exists when the server said how
        // long the title is.
        let lower = max(0, position)
        // A channel can be paused and rewound, but never run ahead of what is on.
        return [scrubbableDuration, channel?.livePosition?()].compactMap { $0 }.reduce(lower, min)
    }
}
