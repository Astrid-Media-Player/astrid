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
        #expect(PlayerLoadingPhase.waiting.delay == .milliseconds(500))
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
        #expect(!PlayerModel.Stage.seeking.showsActivity)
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
        // Replacing a plan resets readiness, but this is still the same title.
        model.update(hasVideo: false)
        model.update(stage: .preparing)
        #expect(!model.showsArtworkBackdrop)
        #expect(model.loadingPhase == .waiting)
    }

    @Test
    func startupStaysStableThroughEveryStageEvenWithoutArtwork() {
        let model = PlayerModel(title: "The Crossing", subtitle: "Show · S1E3")
        for stage in [PlayerModel.Stage.connecting, .preparing, .ready, .buffering, .seeking, .ready] {
            model.update(stage: stage)
            #expect(!model.showsArtworkBackdrop)
            #expect(model.loadingPhase == .startup)
            #expect(model.loadingPhase?.delay == .milliseconds(250))
        }
        model.update(hasVideo: true)
        model.update(stage: .playing)
        #expect(model.loadingPhase == nil)
    }

    @Test
    func slowSeeksStallsAndEpisodeSwitchesShareOneDelayedIndicator() {
        let model = PlayerModel(title: "Heat", subtitle: nil)
        model.update(hasVideo: true)
        for stage in [PlayerModel.Stage.seeking, .rebuffering, .buffering, .recovering, .reconnecting] {
            model.update(stage: stage)
            #expect(model.loadingPhase == .waiting)
            #expect(model.loadingPhase?.delay == .milliseconds(500))
        }
        model.update(stage: .playing)
        model.update(isChangingEpisode: true)
        #expect(model.loadingPhase == .waiting)
        model.openMenu = .episodes
        #expect(model.loadingPhase == nil)
        model.openMenu = nil
        model.update(isChangingEpisode: false)
        #expect(model.loadingPhase == nil)
    }

    @Test
    func playbackIntentAndOutagesTakePrecedenceOverLoading() {
        let model = PlayerModel(title: "Heat", subtitle: nil)
        model.update(stage: .reconnecting)
        model.show(.reconnecting)
        #expect(PlayerOutageNotice.message(for: model) == PlaybackNotice.reconnecting.message)
        model.isServerUnavailable = true
        #expect(model.loadingPhase == nil)
        #expect(PlayerOutageNotice.message(for: model) == "Connection lost")
        for stage in [PlayerModel.Stage.playing, .paused] {
            model.update(stage: stage)
            #expect(PlayerOutageNotice.message(for: model) == "Connection lost · Buffered playback")
        }
        model.update(stage: .reconnecting)
        model.isServerUnavailable = false
        model.update(wantsToPlay: false)
        #expect(model.loadingPhase == nil)
        model.update(wantsToPlay: true)
        model.update(stage: .ended)
        #expect(model.loadingPhase == nil)
        model.update(stage: .failed(.connectionLost))
        #expect(model.loadingPhase == nil)
        #expect(PlayerOutageNotice.message(for: model) == nil)
    }

    @Test(arguments: [(EngineFault.failedToLoad, true), (.failedToLoad, false), (.lostStream, false)])
    func exhaustedStartupOffersRetryWithoutReportingAnOutage(fault: EngineFault, timedOut: Bool) async {
        let harness = await PlaybackConnectionInterruptionTests().startWatching(at: 0)
        defer { harness.session.finish() }
        harness.session.resetStartup()
        harness.model.update(stage: .buffering)
        for attempt in 0..<PlaybackRecoveryPolicy.maximumAttemptCount {
            harness.coordinator.adoptReplan(PlaybackCoordinatorTests.plan(position: 0, key: "route-\(attempt)"))
            harness.coordinator.excludeCurrentPlan()
        }
        harness.session.handleEngineFault(fault, message: nil, beforeFirstFrame: true, timedOut: timedOut)
        let expected = timedOut ? "Playback timed out. Try again." : "Playback could not start. Try again."
        #expect(harness.model.notice?.message == expected)
        #expect(harness.model.loadingPhase == nil)
        #expect(harness.model.canRetry)
        #expect(!harness.session.playbackReacquired)
    }

    @Test
    func aReplacementPlanKeepsThePictureLayerInUse() async {
        let harness = await PlaybackConnectionInterruptionTests().startWatching()
        defer { harness.session.finish() }
        harness.model.update(hasVideo: true)
        harness.session.apply(.seeking)
        #expect(harness.model.loadingPhase == .waiting)
        harness.session.apply(.rebuffering(reason: nil))
        #expect(harness.model.loadingPhase == .waiting)
        harness.session.resetStartup()
        harness.session.apply(.preparing)
        #expect(!harness.model.hasVideo)
        #expect(!harness.model.isWaitingForPlayback)
        #expect(harness.model.loadingPhase == .waiting)
        harness.session.apply(.firstFrame)
        harness.session.apply(.position(500))
        harness.session.apply(.position(500.25))
        #expect(harness.model.hasVideo)
        #expect(harness.model.loadingPhase == nil)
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
