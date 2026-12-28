//
//  PlayerModelStateTests.swift
//  AstridTests
//
//  The player presentation model's distinct states: toggle behaviour, stage
//  indicators, subtitle cue replacement, audio selection, artwork backdrop
//  and retry gating.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Presentation model

@MainActor
struct PlayerModelStateTests {
    @Test func spinnerMetricsMatchBrowsingInterface() {
        let sizes: [LoadingSpinner.Size] = [.inline, .section, .page]
        #expect(sizes.map(\.rawValue) == [14, 20, 28])
        #expect(sizes.map(\.stroke) == [1.75, 2, 2.5])
        #expect(LoadingSpinner().delay == .milliseconds(200))
        #expect(PlayerBufferingIndicator.showDelay == .milliseconds(500))
    }

    @Test func subtitleFeedbackPreservesPlaybackDecisions() {
        let model = PlayerModel(title: "Heat", subtitle: nil)
        let message = PlaybackNotice.subtitleFailure(title: model.title, language: "en")
        #expect(message == "Could not turn on English subtitles for “Heat”.")
        model.show(subtitleToast: .init(kind: .failure, message: message))
        #expect(model.notice?.isSubtitleFeedback == true)
        for protected in [PlaybackNotice.connectionLost, PlaybackNotice(
            kind: .warning, message: "Buffering", actionLabel: "Lower quality")] {
            model.show(protected)
            model.show(subtitleToast: .init(kind: .success, message: "Added."))
            #expect(model.notice == protected)
        }
    }

    @Test
    func theToggleFollowsTheViewersIntentNotTheMomentaryTransport() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var plays = 0
        var pauses = 0
        model.onPlay = { plays += 1 }
        model.onPause = { pauses += 1 }
        // Buffering while the viewer wants to play: the toggle still pauses.
        model.update(wantsToPlay: true)
        model.update(isPlaying: false)
        model.update(stage: .rebuffering)
        model.togglePlayback()
        #expect(pauses == 1)
        // Explicitly paused: the toggle plays.
        model.update(wantsToPlay: false)
        model.update(stage: .paused)
        model.togglePlayback()
        #expect(plays == 1)
    }

    @Test
    func theStageIndicatorsOnlyShowWhileSomethingIsBeingWaitedFor() {
        #expect(PlayerModel.Stage.connecting.showsActivity)
        #expect(PlayerModel.Stage.preparing.showsActivity)
        #expect(PlayerModel.Stage.buffering.showsActivity)
        #expect(PlayerModel.Stage.rebuffering.showsActivity)
        #expect(PlayerModel.Stage.reconnecting.showsActivity)
        #expect(PlayerModel.Stage.recovering.showsActivity)
        #expect(!PlayerModel.Stage.playing.showsActivity)
        #expect(!PlayerModel.Stage.paused.showsActivity)
        #expect(!PlayerModel.Stage.ended.showsActivity)
        #expect(!PlayerModel.Stage.failed(.connectionLost).showsActivity)
        // Buffering is internal state: it never carries a "Buffering…" toast
        // or any other text label; only a quiet spinner (PlayerBufferingIndicator).
        #expect(PlayerStateIndicator.label(for: .buffering) == nil)
        #expect(PlayerStateIndicator.label(for: .rebuffering) == nil)
        #expect(PlayerModel.Stage.buffering.spinnerLabel == nil)
        #expect(PlayerModel.Stage.rebuffering.spinnerLabel == nil)
        // A seek is not a waiting state for the play button or an indicator.
        #expect(!PlayerModel.Stage.seeking.showsActivity)
        #expect(PlayerStateIndicator.label(for: .seeking) == nil)
        #expect(PlayerStateIndicator.label(for: .playing) == nil)
    }

    @Test
    func theSubtitleCueIsOnlyReplacedWhenItChanges() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(subtitleCue: "Hello", anchor: .top)
        #expect(model.subtitleCueText == "Hello")
        #expect(model.subtitleCueAnchor == .top)
        model.update(subtitleCue: "Hello", anchor: .top)
        #expect(model.subtitleCueText == "Hello")
        model.update(subtitleCue: nil)
        #expect(model.subtitleCueText == nil)
    }

    @Test
    func choosingAnAudioTrackForwardsTheSelection() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var selected: [TrackIdentity] = []
        model.onSelectAudio = { selected.append($0) }
        let options = [
            AudioTrackOption(index: 0, id: "English", name: "English", language: "en", isSelected: true),
            AudioTrackOption(index: 1, id: "French", name: "French", language: "fr", isSelected: false)
        ]
        model.update(audioOptions: options)
        #expect(model.audioChoices.count == 2)
        #expect(model.selectedAudio == TrackIdentity(id: "English", index: 0))
        model.select(audio: TrackIdentity(id: "French", index: 1))
        #expect(selected == [TrackIdentity(id: "French", index: 1)])
    }

    /// The artwork backdrop stands in for the picture only until the first
    /// frame is on screen, and never frames a failure.
    @Test
    func theArtworkBackdropShowsOnlyUntilVideoArrives() {
        let url = URL(string: "https://silo.example/api/v2/artwork/backdrop.jpg")!
        let model = PlayerModel(title: "Heat", subtitle: nil, backdropURL: url)
        model.update(stage: .connecting)
        #expect(model.showsArtworkBackdrop)
        model.update(stage: .preparing)
        #expect(model.showsArtworkBackdrop)
        model.update(stage: .buffering)
        #expect(model.showsArtworkBackdrop)
        // The first frame arrives: the backdrop gives way to the picture.
        model.update(stage: .playing)
        model.update(hasVideo: true)
        #expect(!model.showsArtworkBackdrop)
        // A later rebuffer keeps the video frame, not the artwork.
        model.update(stage: .rebuffering)
        #expect(!model.showsArtworkBackdrop)
        // A replacement load (route change) starts without video again.
        model.update(hasVideo: false)
        model.update(stage: .preparing)
        #expect(model.showsArtworkBackdrop)
    }

    @Test
    func startupUsesSteadyCopyAndSeeksStayQuietOverVideo() {
        let startup = PlayerModel.Stage.connecting.spinnerLabel
        #expect(startup == L10n.string("Getting ready to play…"))
        #expect(PlayerModel.Stage.preparing.spinnerLabel == startup)
        #expect(PlayerModel.Stage.ready.spinnerLabel == startup)
        #expect(PlayerModel.Stage.seeking.spinnerLabel == L10n.string("Finding your place…"))
        #expect(PlayerStateIndicator.label(for: .seeking) == nil)
        #expect(PlayerStateIndicator.label(for: .recovering) == L10n.string("Trying again…"))
    }

    @Test
    func startupProgressReplacesTheSpinnerInsideTheStatusCard() {
        // No measured progress, or a non-finite one, leaves the spinner.
        #expect(PlayerLoadingProgress(nil) == nil)
        #expect(PlayerLoadingProgress(.nan) == nil)
        // Any finite fraction, including zero, draws the bar and hides the
        // spinner. Out-of-range values stay on the track.
        #expect(PlayerLoadingProgress(0)?.fraction == 0)
        #expect(PlayerLoadingProgress(0.42)?.fraction == 0.42)
        #expect(PlayerLoadingProgress(-0.3)?.fraction == 0)
        #expect(PlayerLoadingProgress(1.5)?.fraction == 1)
    }

    @Test
    func aTitleWithoutArtworkNeverShowsTheBackdrop() {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(stage: .preparing)
        #expect(!model.showsArtworkBackdrop)
        // Connecting and preparing say what the player is doing; buffering
        // does not (it is a quiet spinner), and playing says nothing.
        #expect(PlayerModel.Stage.preparing.spinnerLabel == L10n.string("Getting ready to play…"))
        #expect(PlayerModel.Stage.buffering.spinnerLabel == nil)
        #expect(PlayerModel.Stage.playing.spinnerLabel == nil)
    }

    @Test
    func theBackdropGivesWayToAFailureNotice() {
        let url = URL(string: "https://silo.example/api/v2/artwork/backdrop.jpg")!
        let model = PlayerModel(title: "Heat", subtitle: nil, backdropURL: url)
        model.update(stage: .failed(.connectionLost))
        #expect(!model.showsArtworkBackdrop)
    }

    @Test
    func aFailureOffersRetryOnlyWhenTheCallerAllowsIt() {
        let model = PlayerModel(title: "T", subtitle: nil)
        var retries = 0
        model.onRetry = { retries += 1 }
        #expect(!model.canRetry)
        model.update(canRetry: true)
        model.retry()
        #expect(retries == 1)
    }
}
