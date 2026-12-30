//
//  PlayerModel+Notice.swift
//  Astrid
//

import Foundation
import Observation

@MainActor
extension PlayerModel {
    // MARK: - Playing next

    /// Sets the item playing next, as resolved from Silo's data.
    ///
    /// A nil answer clears the announcement: nothing follows this item, so the
    /// card has nothing to say. A card that is up for a different item is
    /// taken down when the item changes, and the viewer's dismissal of an
    /// earlier announcement does not carry over to it.
    func update(playingNext: PlayingNextItem?) {
        if self.playingNext != playingNext {
            let changedItem = self.playingNext?.id != playingNext?.id
            self.playingNext = playingNext
            if changedItem { isPlayingNextDismissed = false }
            if playingNext == nil { hidePlayingNext() }
        }
    }

    func applyTiming(_ timing: PlayerTiming) {
        controls.setTiming(timing.controls)
        if countdown != timing.countdown, timing.countdown == .manual {
            update(playingNextCountdown: 0)
        }
        countdown = timing.countdown
    }

    /// Give the viewer a full countdown even with the "At end" setting.
    func finishEpisode(wait: () async throws -> Void = { try await Task.sleep(for: .seconds(1)) }) async {
        guard !isStartingNext else { return }
        guard !isPlayingNextDismissed, automaticEpisodeID != nil else {
            onEnded()
            return
        }
        showPlayingNext()
        guard !asksStillWatching, let duration = countdown.seconds else { return }
        countdownLength = duration
        var seconds = duration
        while seconds > 0 {
            update(playingNextCountdown: seconds)
            do { try await wait() } catch { return }
            guard !Task.isCancelled, showsPlayingNext, stage == .ended,
                  !isPlayingNextDismissed, playingNextCountdownSeconds == seconds,
                  let currentDuration = countdown.seconds else { return }
            if currentDuration != countdownLength {
                countdownLength = currentDuration
                seconds = currentDuration
            } else {
                seconds -= 1
            }
        }
        update(playingNextCountdown: 0)
        hidePlayingNext()
        onEnded()
    }

    func update(playingNextCountdown seconds: Int) {
        let clamped = max(0, seconds)
        if playingNextCountdownSeconds != clamped { playingNextCountdownSeconds = clamped }
    }

    /// Shows the playing-next card, when Silo named an item and the viewer has
    /// not dismissed it. Called by the session when the playhead is inside
    /// Silo's prompt window (`playback.next_up_prompt_seconds`) or when the
    /// item ends.
    func showPlayingNext() {
        guard playingNext != nil, !isPlayingNextDismissed, !showsPlayingNext else { return }
        showsPlayingNext = true
    }

    /// Puts the card away without latching: the playhead moved back before
    /// the prompt window, so the window can raise the card again later.
    func hidePlayingNext() {
        if showsPlayingNext { showsPlayingNext = false }
    }

    /// The viewer dismissed the card. Latches the dismissal for the announced
    /// item so the prompt window does not raise it again.
    func dismissPlayingNext() {
        guard !isPlayingNextDismissed else { return }
        isPlayingNextDismissed = true
        hidePlayingNext()
        // Still Watching may have held the ended player open for a choice.
        if stage == .ended { onEnded() }
    }

    /// The viewer asked to play the announced item now.
    func playNext() {
        guard !isPlayingNextDismissed, showsPlayingNext else { return }
        isStartingNext = true
        isPlayingNextDismissed = true
        hidePlayingNext()
        onPlayNext()
    }

    /// A failed handoff leaves the viewer a manual retry or a way out.
    func restorePlayingNext() {
        isStartingNext = false
        isPlayingNextDismissed = false
        update(playingNextCountdown: 0)
        showPlayingNext()
    }

    // MARK: - Notice actions

    /// The viewer chose the notice bar's primary action ("Lower quality",
    /// "Restore quality").
    func performNoticeAction() {
        onNoticeAction()
    }

    /// The viewer chose the notice bar's secondary action ("Keep quality").
    func performNoticeSecondaryAction() {
        onNoticeSecondaryAction()
    }

    /// The next episode's line above the title on the card: "S2 E5".
    var playingNextSeriesTitle: String? {
        let title = nowPlayingSeriesTitle ?? seriesTitle
        return (title?.isEmpty ?? true) ? nil : title
    }

    /// Whether the full player should show the artwork backdrop behind its
    /// spinner: the media has not produced a picture yet, so an empty black
    /// surface would say nothing about what is loading.
    var showsArtworkBackdrop: Bool { backdropURL != nil && isWaitingForPlayback }

    var isWaitingForPlayback: Bool {
        guard !hasPresentedVideo, wantsToPlay, stage != .ended, channel?.message == nil else { return false }
        if case .failed = stage { return false }
        return true
    }

    /// When the title finishes, in the Mac's own clock, from where the playhead
    /// is now.
    ///
    /// `nil` when the runtime is unknown: the server may not say how long a
    /// title is, and a guessed finish time is worse than none.
    func finishTime(now: Date = Date(), previewPosition: Double? = nil) -> Date? {
        let position = previewPosition ?? positionSeconds
        guard let duration = scrubbableDuration, duration.isFinite, position.isFinite,
              speed.isFinite, speed > 0 else { return nil }
        let remaining = max(0, duration - max(0, position)) / speed
        guard remaining.isFinite else { return nil }
        return now.addingTimeInterval(remaining)
    }
}

/// Something the viewer should be told, in their terms rather than the API's.
nonisolated struct PlaybackNotice: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case information
        case success
        case warning
        case failure
    }

    let kind: Kind
    let message: String
    /// An optional action the viewer can take from the notice bar (e.g.
    /// "Restore quality" after a learned bandwidth limit lowered the plan).
    var actionLabel: String?
    /// An optional secondary action beside the primary one (the buffering
    /// prompt's "Keep quality" next to "Lower quality").
    var secondaryActionLabel: String?
    var isSubtitleFeedback = false

    static func subtitleFailure(title: String, language: String?) -> String {
        if let language, !language.isEmpty {
            return L10n.string("Could not turn on {language} subtitles for “{title}”.",
                               arguments: ["language": SubtitleLanguageName.displayName(for: language), "title": title])
        }
        return L10n.string("Could not turn on subtitles for “{title}”.", arguments: ["title": title])
    }

    /// Server messages can contain encoder diagnostics. Keep them out of the player.
    static func from(terminal: PlaybackTerminal) -> PlaybackNotice {
        PlaybackNotice(kind: .failure, message: terminal.isRetryable
                       ? L10n.string("Playback could not start. Try again.") : refusal(terminal.reason))
    }

    private static func refusal(_ reason: String) -> String {
        switch reason {
        case "no_alternate_version":
            L10n.string("This Mac can't play the 4K version. Converting 4K is turned off on your server, and no other version plays.")
        case "transcoding_disabled", "audio_transcoding_disabled":
            L10n.string("Your server would need to convert it first, and that's turned off.")
        case "source_unreadable":
            L10n.string("Your server can't read the file.")
        default:
            L10n.string("This title cannot be played right now.")
        }
    }

    /// A degradation warning the plan carried: it will play, but something was
    /// given up (§7.2).
    static func from(warning: DegradationWarning) -> PlaybackNotice? {
        switch warning {
        case .subtitleTrackUnavailable:
            PlaybackNotice(kind: .warning, message: L10n.string("Subtitles were turned off for this version."))
        case .audioTrackUnavailable:
            PlaybackNotice(kind: .information, message: L10n.string("The chosen audio track is not in this version."))
        default:
            // A warning whose meaning Astrid does not know is not shown: it
            // would say nothing useful to a person (§7.2).
            nil
        }
    }

    static var reconnecting: PlaybackNotice {
        PlaybackNotice(kind: .information, message: L10n.string("The connection was lost. Reconnecting…"))
    }

    static var connectionLost: PlaybackNotice {
        PlaybackNotice(
            kind: .failure,
            message: L10n.string("The connection to the server was lost and could not be restored."))
    }

    /// The server ended the session because an administrator stopped it.
    static var endedByAdministrator: PlaybackNotice {
        PlaybackNotice(kind: .failure, message: L10n.string("Playback was stopped on the server."))
    }

    /// The viewer's account or profile could not continue playback.
    static var authorisationEnded: PlaybackNotice {
        PlaybackNotice(kind: .failure, message: L10n.string("Playback stopped because this profile can no longer watch."))
    }

    /// A control-plane refusal that stopped an attempt, worded for a person.
    static func from(transportError: PlaybackTransportError) -> PlaybackNotice {
        switch transportError {
        case .unauthorised, .profileVerificationRequired:
            .authorisationEnded
        case .mediaUnavailable:
            PlaybackNotice(
                kind: .failure,
                message: L10n.string("This title's media file is unavailable right now. Its storage may be offline."))
        case .refused(_, _, let retryable):
            PlaybackNotice(
                kind: .failure,
                message: L10n.string(retryable ? "Playback could not start. Try again." : "This title cannot be played."))
        case .validation:
            PlaybackNotice(kind: .failure, message: L10n.string("The server refused the playback request."))
        default:
            .connectionLost
        }
    }
}
