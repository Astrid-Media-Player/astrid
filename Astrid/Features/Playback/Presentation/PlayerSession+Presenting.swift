//
//  PlayerSession+Presenting.swift
//  Astrid
//

import AppKit
import AVFoundation
import Foundation
import Observation

@MainActor
extension PlayerSession {
    /// Silo's `playback.next_up_enabled` and `playback.next_up_prompt_seconds`
    /// for this playback: the Next Up card and automatic advance are off, or
    /// the prompt lead in seconds.
    var playingNextPromptSettings: PlaybackPromptSettings {
        playingNext?.request.prompts ?? .standard
    }

    /// Resolves the item playing next from Silo's own data once the playback
    /// has started, without holding up the start itself. A failure or a server
    /// with no next item simply leaves the announcement off.
    func startPlayingNextLookup() {
        guard let (loader, request) = playingNext, request.prompts.nextUpEnabled else { return }
        // A queued continuation must remain actionable even when the
        // catalogue is slow or the next episode belongs to another season.
        let queued = request.nextInQueue()
        if let queued {
            model.update(playingNext: PlayingNextPlanner.resolveItem(
                episodeID: queued, episodes: [], isEpisode: true))
        }
        playingNextTask?.cancel()
        playingNextTask = Task { [weak self] in
            let next = await loader.load(request: request, scope: request.scope)
            guard !Task.isCancelled, let self else { return }
            if queued == nil || next?.item.id == queued {
                model.update(playingNext: next?.item)
                model.hasAutomaticContinuation = request.autoPlayNext && (queued != nil || next?.isEpisode == true)
            }
            if model.stage != .ended { evaluatePlayingNext(at: model.positionSeconds) }
        }
    }

    /// Evaluates Silo's Next Up card for the current playhead:
    ///
    /// - `playback.next_up_prompt_seconds` defines the window before the end
    ///   (`0` = at end only); the card shows whenever the playhead is inside
    ///   that window, whether forward playback entered it or a seek landed
    ///   there, and hides again when a seek moves back before it;
    /// - a dismissed card stays down for the announced item
    ///   (`PlayerModel.isPlayingNextDismissed`), and
    ///   `playback.next_up_enabled` false keeps it, the countdown and
    ///   automatic advance off;
    /// - a part that another part follows is not the end of the title.
    func evaluatePlayingNext(at position: Double) {
        guard model.stage != .ended, let duration = model.scrubbableDuration else { return }
        let settings = playingNextPromptSettings
        guard settings.nextUpEnabled else { return }
        if PlayingNextTrigger.isInWindow(
            position: position, duration: duration,
            promptSeconds: settings.nextUpPromptSeconds), nextPart == nil {
            model.showPlayingNext()
        } else {
            // Back before the prompt window: the card closes so it can open
            // again when the window is reached again.
            model.hidePlayingNext()
        }
    }

    /// The viewer seeked (the scrubber, skip buttons, arrow keys, remote
    /// command or a Now Playing scrub): the countdown and the window are
    /// re-evaluated at the seek target at once, so the card appears if the
    /// target is inside the prompt window and closes if it is before it.
    func noteSeekForPlayingNext(to target: Double) {
        evaluatePlayingNext(at: target)
    }

    // Animation and karaoke need a faster clock than the progress reporter.
    func startStyledSubtitles(_ renderer: StyledSubtitleRenderer) {
        styledRenderer = renderer
        styledTask = Task { [weak self] in
            var previous: Double?
            while !Task.isCancelled {
                if let self, let plan = self.coordinator.currentPlan {
                    let source = self.model.isPlaying
                        ? plan.timeline.sourcePosition(forPlayerPosition: self.engine.currentPlayerPosition())
                        : self.model.positionSeconds
                    let time = source - self.subtitleSyncSeconds - self.subtitleDelaySeconds
                    if time != previous {
                        previous = time
                        let update = await renderer.render(seconds: time)
                        guard !Task.isCancelled else { return }
                        if case .display(let frame) = update { self.model.pgsFrame = frame }
                    }
                } else { return }
                try? await Task.sleep(for: .milliseconds(self?.model.isPlaying == true ? 33 : 100))
            }
        }
    }

    func updateSubtitleCue(at source: Double) {
        guard overlaySubtitleActive else {
            if model.subtitleCueText != nil { model.update(subtitleCue: nil) }
            return
        }
        // Delay shifts the cue lookup, never the cue timestamps themselves:
        // the parsed document stays as delivered.
        if engine.surface == .aether, engine.aetherEngine.embeddedIndex != nil {
            engine.aetherEngine.renderEmbeddedSubtitle(on: model, offset: subtitleSyncSeconds + subtitleDelaySeconds)
            return
        }
        if styledRenderer != nil { return }
        let time = source - subtitleSyncSeconds - subtitleDelaySeconds
        if let pgsTimeline {
            let index = pgsTimeline.index(at: time)
            guard pgsIndex != index else { return }
            pgsIndex = index
            pgsRenderTask?.cancel()
            model.pgsFrame = nil
            guard let index else { return }
            pgsRenderTask = Task { [weak self] in
                do {
                    let frame = try await pgsTimeline.render(index)
                    try Task.checkCancellation()
                    self?.model.pgsFrame = frame
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.reportSubtitleFailure()
                    PlaybackLog.subtitleFailed(error)
                }
            }
            return
        }
        model.update(cues: subtitleTimeline.activeCues(at: time))
    }

    func applySubtitleSync(_ seconds: Double) {
        guard seconds != subtitleSyncSeconds else { return }
        subtitleSyncSeconds = seconds
        updateSubtitleCue(at: coordinator.sourcePosition() ?? model.positionSeconds)
    }

    /// Changes the viewer's subtitle delay for this playback and redraws the
    /// cue on screen immediately. Works for the overlay-rendered subtitles;
    /// ignored (reported as unavailable in the menu) for native tracks.
    func setSubtitleDelay(_ seconds: Double) {
        let clamped = max(-30, min(30, seconds))
        guard clamped != subtitleDelaySeconds else { return }
        subtitleDelaySeconds = clamped
        subtitleDelayStore?.save(clamped)
        model.update(subtitleDelaySeconds: clamped, supportsDelay: overlaySubtitleActive)
        updateSubtitleCue(at: coordinator.sourcePosition() ?? model.positionSeconds)
    }

    // MARK: - Start

    private func connectNowPlayingControls() {
        nowPlaying.onPlay = { [weak self] in self?.model.onPlay() }
        nowPlaying.onPause = { [weak self] in self?.pause() }
        nowPlaying.onToggle = { [weak self] in self?.toggle() }
        nowPlaying.onSeek = { [weak self] position in
            if let seek = self?.model.onBookSeek { seek(position) } else { self?.seek(toSourcePosition: position) }
        }
        nowPlaying.onPrevious = { [weak self] in self?.model.goToPreviousEpisode() }
        nowPlaying.onNext = { [weak self] in self?.model.goToNextEpisode() }
        nowPlaying.onSkip = { [weak self] in self?.model.skip(by: $0) }
        nowPlaying.onSpeed = { [weak self] in self?.model.setSpeed($0) }
        offerMediaCommands()
    }

    private func connectSeekControls() {
        model.onSeek = { [weak self] in self?.seek(toSourcePosition: $0) }
        model.onSkip = { [weak self] in self?.skip(toSourcePosition: $0) }
    }

    func publishNowPlaying(duration: Double?) {
        nowPlaying.start(
            title: model.title, subtitle: model.subtitle, duration: originalWatch?.audiobookTimeline?.duration ?? duration,
            artwork: nowPlayingArtworkRequest())
    }

    private func nowPlayingArtworkRequest() -> ArtworkImageRequest? {
        guard let playbackArtwork else { return nil }
        return ArtworkImageRequest(
            url: playbackArtwork.url, kind: playbackArtwork.kind,
            mediaID: model.itemID, server: model.artworkServer)
    }

    private func connectControls() {
        connectNowPlayingControls()

        // The controls forward here; the session owns the engine and the
        // coordinator, so the window never touches either.
        model.onPlay = { [weak self] in self?.play() }
        model.onPause = { [weak self] in self?.pause() }
        connectSeekControls()
        model.onSelectSubtitle = { [weak self] in self?.select(subtitle: $0) }
        model.onSubtitleDelayChange = { [weak self] in self?.setSubtitleDelay($0) }
        // The subtitle browser is built from the live plan (its media file)
        // and the watch state the playback was prepared from. It opens as a
        // dialog over the player; playback is never interrupted.
        let sessionRef = self
        model.subtitleBrowserFactory = { [weak sessionRef] model in
            sessionRef?.makeSubtitleBrowser(model: model)
        }
        model.onSelectQuality = { [weak self] in self?.select(quality: $0) }
        model.onSelectAudio = { [weak self] in self?.select(audio: $0) }
        model.onRetry = { [weak self] in self?.retry() }
        model.onVolumeChange = { [weak self] in self?.setVolume($0) }
        model.onToggleMute = { [weak self] in self?.toggleMute() }
        model.onSpeedChange = { [weak self] in self?.setSpeed($0) }
        model.onNoticeAction = { [weak self] in self?.handleNoticePrimaryAction() }
        model.onNoticeSecondaryAction = { [weak self] in self?.handleNoticeSecondaryAction() }
        model.onRestoreQuality = { [weak self] in self?.restoreQuality() }
    }

    func begin(request: StartRequest) async {
        // The coordinator tracks phase for the policy; the window observes the
        // same facts for display. `observe` replaces the handler, so the engine
        // gets one handler that feeds both.
        observeEngine()
        originalRequest = request
        clientFeatures = request.clientFeatures
        applyStartQualityPreference(request)
        connectControls()
        restoreVolume()
        restoreSpeed()
        startPlayingNextLookup()
        model.update(stage: .connecting)
        syncControlsVisibility()
        accounting.newAttempt(at: nowSeconds())
        let owner = coordinator.ownerID
        do {
            let decision = try await coordinator.start(request)
            guard coordinator.ownerID == owner, let plan = decision.plan else { return }
            started = true
            adoptPlanAccounting()
            model.update(plan: plan)
            publishNowPlaying(duration: plan.sourceDurationSeconds)
            if !model.hasVideo { model.update(stage: .preparing) }
            showPausedIfNeeded()
            monitorStartup()
            showBandwidthLimitNoticeIfNeeded(plan)
            Task { [weak self] in await self?.readConnectionState() }
            PlaybackLog.sessionPlan(plan, stage: "start")
            if model.notice == nil {
                model.show(plan.degradationWarnings.compactMap(PlaybackNotice.from).first)
            }
            startHeartbeat()
            let opened = originalWatch?.areDifferentParts(plan.effectiveMediaFileID, request.fileID) == true
                ? plan.effectiveMediaFileID : request.fileID
            let requested = titleTracks?.audio.map { TrackIdentity(id: "file:\(opened):audio:\($0)", index: $0) }
            applyInitialSubtitles(for: plan)
            await applyAudioTracks(for: plan, requested: requested)
            applyPendingQualityChangeIfNeeded()
        } catch is CancellationError {
            return
        } catch let error as PlaybackTerminalError {
            await handleTerminal(error.terminal, wasStart: true)
        } catch {
            guard coordinator.ownerID == owner else { return }
            noteStartFailure(error)
            // A load failure the engine reported through its event stream has
            // already started recovery (the policy chose `failure_recovery`
            // and a replan is in flight); a terminal notice here would cover
            // the player while the replacement plan is on its way.
            if coordinator.currentPlan != nil, replanTask != nil || reconnecting {
                return
            }
            fail(isOffline ? offlineFailureNotice() : startFailureNotice(for: error))
        }
    }

    private func noteStartFailure(_ error: any Error) {
        PlaybackLog.prepareFailed(error)
        startFailure = (error as? PlaybackTransportError).map(PlaybackStartFailure.transport)
    }

    /// The notice for a start that failed before a plan arrived. A media file
    /// that cannot be reached says so on the first attempt as well as on retry;
    /// other preparation failures keep the generic message.
    private func startFailureNotice(for error: Error) -> PlaybackNotice {
        if let transportError = error as? PlaybackTransportError {
            switch transportError {
            case .mediaUnavailable, .refused:
                return PlaybackNotice.from(transportError: transportError)
            default:
                break
            }
        }
        return PlaybackNotice(kind: .failure, message: L10n.string("Playback could not start."))
    }

    func applyStartQualityPreference(_ request: StartRequest) {
        qualityPreferenceOmitted = request.qualityPreference == nil
        qualityPreference = request.qualityPreference ?? "auto"
        pendingQualityChange = nil
        model.update(qualityPreference: qualityPreference)
    }

    func applyInitialSubtitles(for plan: PlaybackPlan) {
        let preference = initialSubtitlePreference
        initialSubtitlePreference = nil
        let inventory = plan.subtitle.inventory
        let current = plan.subtitle.isOff ? nil : inventory.first { $0.trackID == plan.subtitle.trackID }
        // Only the negotiated inventory can supply a playback track ID.
        let choice = originalWatch?.trackChoice(titleTracks, on: plan.effectiveMediaFileID) ?? titleTracks
        titleTracks = nil
        if let choice, choice.fileID == plan.effectiveMediaFileID, !forceSubtitlesOff,
           let subtitle = choice.subtitle {
            let track = subtitle.match(in: inventory)
            if case .off = subtitle {
                if current != nil { select(subtitle: nil, remember: false) }
                return
            }
            guard let track else {
                model.show(subtitleToast: .init(kind: .failure, message: PlaybackNotice.subtitleFailure(
                    title: model.title, language: nil)))
                return
            }
            if track.trackID != current?.trackID {
                select(subtitle: track, remember: false)
                return
            }
        } else if let preference, !forceSubtitlesOff {
            let track = preference.track(in: inventory, audioLanguage: originalWatch?.audioLanguage(for: plan))
            if track?.trackID != current?.trackID {
                select(subtitle: track, remember: false)
                return
            }
        }
        if let current { applySubtitleLocally(current, plan: plan) }
    }
}
