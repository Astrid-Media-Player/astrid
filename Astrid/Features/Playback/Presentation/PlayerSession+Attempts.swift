//
//  PlayerSession+Attempts.swift
//  Astrid
//

import AppKit
import AVFoundation
import Foundation

@MainActor
extension PlayerSession {
    // MARK: - New attempts and terminal states

    /// Starts a fresh attempt at a saved source position after the session is
    /// gone (expired, stopped server-side, or a server restart). A new attempt
    /// means a new `playback_attempt_id` and an explicit `start_position`
    /// (§2.5, §6.2). The attempt keeps the file and the profile the viewer
    /// started with; the current tracks are re-resolved on the new file.
    ///
    /// The attempt runs in its own task. The caller is often a task the attempt
    /// has to end, such as the heartbeat or the reconnect cycle.
    func startNewAttempt(at sourcePosition: Double?) async {
        // Recovery after playback began is not a start the viewer asked for.
        if started { playRequestedAt = nil }
        let task = Task { await runFreshAttempt(at: sourcePosition) }
        attemptTask = task
        await task.value
    }

    func retry() {
        guard model.canRetry, !finished else { return }
        clearChannelFailureIfReacquiring()
        model.update(canRetry: false)
        playRequestedAt = nowSeconds()
        attemptTask = Task { await runFreshAttempt(at: nil) }
    }

    /// Re-acquires the stream once the Silo server answers again, after a
    /// connection outage terminated it. Called by the session controller when
    /// the connection is restored and this session had to give up its stream.
    ///
    /// Uses the documented fresh-attempt path (`POST /playback/start` with a
    /// new `playback_attempt_id` and `start_position_seconds` at the last
    /// confirmed source position), so the session neither restarts from the
    /// beginning nor replays the invalid stream. The viewer's pause state and
    /// track selections are carried across.
    func reestablishAfterReconnection() {
        guard playbackReacquired else { return }
        clearChannelFailureIfReacquiring()
        // An unknown position stays unknown: the request falls back to the
        // last position watched, or to the original resume point when the
        // stream never started.
        if started { playRequestedAt = nil }
        attemptTask = Task { await runFreshAttempt(at: nil) }
    }

    /// The connection came back after a connection interruption (reported by
    /// the availability monitor, which confirms the server answers again).
    ///
    /// - A stream that was lost waits for re-acquisition: `reestablishAfterReconnection`
    ///   runs the fresh attempt at the last confirmed position.
    /// - A stream whose reconnect cycle is still running retries at once
    ///   instead of waiting out the next backoff step (up to 15 s).
    /// - A preserved stream (playing from its buffer, or paused) is untouched.
    func connectionRestored() {
        outageEnded()
        if playbackReacquired {
            reestablishAfterReconnection()
        } else if reconnecting {
            retryReconnectNow()
        }
    }

    /// Clears the connection-lost failure the outage left on the model before
    /// re-acquiring, so the player returns to its waiting state with the last
    /// confirmed position and the viewer's intent (play or paused) intact.
    private func clearChannelFailureIfReacquiring() {
        playbackReacquired = false
        if case .failed = model.stage {
            model.show(nil)
            model.update(canRetry: false)
            model.update(stage: model.wantsToPlay ? .connecting : .paused)
        }
    }

    func runFreshAttempt(at sourcePosition: Double?) async {
        controlTask?.cancel()
        guard !finished, let original = originalRequest else { return }
        model.show(nil)
        let position = keepViewingForRecovery(at: sourcePosition)
        // The session may still be alive on the server, so it is stopped
        // before another one starts for the same viewing. The new attempt
        // owns the player from here: an answer to the old one is ignored.
        if let plan = coordinator.currentPlan { reportPlanSummary(for: plan) }
        releaseSession()
        let attemptID = UUID().uuidString
        coordinator.beginNewAttempt(attemptID: attemptID)
        let owner = coordinator.ownerID
        stopID = UUID().uuidString.lowercased()
        release.isReleased = false
        release.lostSessionID = nil
        engine.pause()
        resetStartup()
        stopReconnectCycle()
        // The start waits briefly for the ending plan's reports: the server
        // plans the new attempt from what it holds.
        await awaitPendingReports()
        await refreshNegotiationForFreshAttempt(for: owner)
        guard !Task.isCancelled, coordinator.ownerID == owner else { return }
        // A quality picked meanwhile is in the request. Only a limit to clear
        // still needs its own replan.
        if pendingQualityChange?.learnedLimit == nil { pendingQualityChange = nil }
        let request = makeFreshAttemptRequest(
            original: original, sourcePosition: position, attemptID: attemptID)
        accounting.newAttempt(at: nowSeconds())
        keptEstimateKbps = nil
        model.update(stage: .connecting)
        model.update(canRetry: false)
        clearSeekFilter()
        syncControlsVisibility()
        // A fresh attempt gets its own progress sequence space on the server.
        progress = PlaybackProgressReporter(installationID: installationID)
        do {
            let decision = try await coordinator.requestStart(request)
            try await coordinatorAdopt(decision)
        } catch is CancellationError {
            return
        } catch let error as PlaybackTerminalError {
            await handleTerminal(error.terminal, wasStart: true)
        } catch let error as PlaybackTransportError where error.isCancellation {
            return
        } catch let error as PlaybackTransportError {
            guard coordinator.ownerID == owner else { return }
            await handleFreshAttemptFailure(error, attemptID: attemptID, sourcePosition: sourcePosition)
        } catch {
            // A load failure that already started a recovery replan leaves the
            // replacement plan to the recovery path.
            guard coordinator.ownerID == owner else { return }
            if coordinator.currentPlan != nil, replanTask != nil || reconnecting {
                return
            }
            fail(isOffline ? offlineFailureNotice() : .connectionLost)
        }
    }

    /// Remembers what the viewer was watching before the plan is let go: the
    /// position, and the audio and subtitle on now rather than the ones the
    /// title opened with. Returns nil while no session has confirmed a
    /// position, so the original resume rules still apply.
    private func keepViewingForRecovery(at sourcePosition: Double?) -> Double? {
        let seek = queuedReplans.first { $0.operation == .seekReanchor }?.positionSeconds
        recoveryPosition = sourcePosition ?? seek ?? pendingSeekSourcePosition
            ?? coordinator.sourcePosition() ?? recoveryPosition
        // Choices no plan has applied yet are still the ones to keep.
        if started, titleTracks == nil, let plan = coordinator.currentPlan {
            titleTracks = currentTracks(on: plan)
        }
        queuedReplans = []
        pendingSeekSourcePosition = nil
        return recoveryPosition
    }

    /// The audio and subtitle on now, with any choice still waiting its turn.
    func currentTracks(on plan: PlaybackPlan) -> TitleTrackChoice {
        let waiting = queuedReplans.first { $0.operation == .trackChange }
        // Offline, the player switches audio without a new plan.
        let playing = isOffline
            ? model.selectedAudio?.index ?? plan.selectedTracks.audio?.index
            : plan.selectedTracks.audio?.index ?? model.selectedAudio?.index
        let subtitle = waiting?.subtitle ?? model.selectedSubtitle
        return TitleTrackChoice(
            fileID: plan.effectiveMediaFileID, audio: waiting?.audio?.index ?? playing,
            subtitle: subtitle.map { .playbackID($0.trackID) } ?? .off)
    }

    /// A plan loaded for a viewer who paused stays paused at its position.
    func showPausedIfNeeded() {
        guard !model.wantsToPlay else { return }
        model.update(stage: .paused)
        syncControlsVisibility()
    }

    private func makeFreshAttemptRequest(
        original: StartRequest,
        sourcePosition: Double?,
        attemptID: String
    ) -> StartRequest {
        let fileID = requestedFile(of: original)
        return StartRequest(
            installationID: installationID,
            fileID: fileID,
            profileID: original.profileID,
            playbackAttemptID: attemptID,
            clientFeatures: clientFeatures,
            qualityPreference: qualityPreferenceOmitted ? nil : qualityPreference,
            subtitleFidelityPreference: original.subtitleFidelityPreference,
            startPositionSeconds: sourcePosition == nil && !started
                ? original.startPositionSeconds : startPosition(at: requestedFilePosition(
                    sourcePosition ?? model.positionSeconds, of: original)),
            progressPersistence: original.progressPersistence,
            audioTrack: freshAttemptAudio(on: fileID, original: original),
            subtitleTrack: original.subtitleTrack,
            metered: original.metered,
            bandwidthEstimateKbps: original.bandwidthEstimateKbps,
            bandwidthEstimateSource: original.bandwidthEstimateSource,
            capabilities: capabilities,
            playbackContext: playbackContext,
            isBroadcast: original.isBroadcast,
            allowsAlternateVersions: original.allowsAlternateVersions)
    }

    /// The audio on now, or the one first asked for when nothing has played.
    private func freshAttemptAudio(on fileID: Int, original: StartRequest) -> TrackSelection? {
        let current = titleTracks?.fileID == fileID ? titleTracks : originalWatch?.trackChoice(titleTracks, on: fileID)
        if started, let index = current?.audio { return TrackSelection(id: nil, index: index) }
        guard fileID != original.fileID else { return original.audioTrack }
        let asked = TitleTrackChoice(fileID: original.fileID, audio: original.audioTrack?.index, subtitle: nil)
        return originalWatch?.trackChoice(asked, on: fileID)?.audio.map { TrackSelection(id: nil, index: $0) }
    }

    /// The file a fresh attempt names. The position held is inside the part on
    /// screen, which Silo may have opened instead of the one asked for.
    private func requestedFile(of request: StartRequest) -> Int {
        guard !request.isBroadcast, let playing = model.plan?.effectiveMediaFileID,
              originalWatch?.areDifferentParts(playing, request.fileID) == true else { return request.fileID }
        return playing
    }

    /// The part that follows the one playing, when Silo saves the whole title.
    var nextPart: NextPart? {
        if let book = originalWatch?.audiobookTimeline,
           let playing = model.plan?.effectiveMediaFileID ?? originalRequest?.fileID,
           let part = book.next(after: playing) {
            return NextPart(fileID: part.fileID, tracks: nil)
        }
        guard originalRequest?.usesItemTimeline == true, let watch = originalWatch,
              let playing = model.plan?.effectiveMediaFileID,
              let fileID = watch.part(after: playing)?.fileID else { return nil }
        let choice = TitleTrackChoice(
            fileID: playing, audio: model.selectedAudio?.index, subtitle: model.selectedSubtitle == nil ? .off : nil)
        return NextPart(fileID: fileID, tracks: watch.trackChoice(choice, on: fileID))
    }

    /// The server places a channel's version from the position in the file asked
    /// for, so one held in the version on screen is moved back first.
    func requestedFilePosition(_ position: Double, of request: StartRequest) -> Double {
        guard request.isBroadcast, let plan = model.plan, let watch = originalWatch else { return position }
        return max(0, position - watch.lengthDifference(of: watch.length(of: plan), from: request.fileID))
    }

    /// Re-reads the server advertisement before a fresh attempt. A restart or
    /// rollback may have removed the flags behind the start negotiation; the
    /// rebuilt request then restores the legacy delivery features and claims
    /// instead of replaying opt-ins the receiving server does not advertise.
    ///
    /// A server that was restored or replaced has a new installation identity
    /// and refuses the old one, so every request of the attempt uses this one.
    private func refreshNegotiationForFreshAttempt(for owner: UInt64) async {
        guard !finished, !Task.isCancelled,
              let refreshed = try? await transport.capabilities(),
              !Task.isCancelled, coordinator.ownerID == owner else { return }
        if !refreshed.installationID.isEmpty { installationID = refreshed.installationID }
        serverFeatures = refreshed.features
        if let probe = capabilityProbe {
            clientFeatures = probe.clientFeatures(server: refreshed)
            capabilities = probe.capabilities(server: refreshed)
            playbackContext = probe.context(server: refreshed)
        } else {
            clientFeatures = clientFeatures.filter(refreshed.features.contains)
        }
    }

    /// What a fresh attempt's start refusal means, per the recovery policy:
    /// leave, chain one more fresh attempt, or stop with a notice.
    func handleFreshAttemptFailure(
        _ error: PlaybackTransportError,
        attemptID: String,
        sourcePosition: Double?
    ) async {
        startFailure = .transport(error)
        switch coordinator.action(for: .transport(error)) {
        case .leave(let reason):
            await leave(reason: reason)
        case .reconnect:
            // The connection dropped again during acquisition. Keep the
            // player eligible for the next verified restoration.
            failConnectionLost()
        case .startNewAttempt(let position):
            // Only one fresh attempt is chained automatically; a second
            // refusal leaves with a notice rather than looping.
            if coordinator.attemptID != attemptID {
                await startNewAttempt(at: position ?? sourcePosition)
            } else {
                fail(.from(transportError: error))
            }
        default:
            fail(.from(transportError: error))
        }
    }

    /// An explicit start position for a fresh attempt: the saved position
    /// when one is known, clamped, and `0` otherwise (never the saved-resume
    /// omission, because this is a continuation, not a first Play press).
    func startPosition(at source: Double?) -> Double? {
        guard let source, source.isFinite, source > 0 else { return 0 }
        return source
    }

    func coordinatorAdopt(_ decision: PlaybackDecision) async throws {
        switch decision {
        case .playable(let plan):
            try await coordinator.adopt(decision)
            guard !finished, coordinator.currentPlan?.planID == plan.planID else { return }
            if !started {
                publishNowPlaying(duration: plan.sourceDurationSeconds)
            }
            started = true
            lastOutputChangeContext = nil
            adoptPlanAccounting()
            model.update(plan: plan)
            monitorStartup()
            overlaySubtitleActive = false
            model.update(isOverlaySubtitleActive: false)
            clearSubtitleArtifact()
            showPlanWarnings(plan)
            PlaybackLog.sessionPlan(plan, stage: "new attempt")
            if !model.hasVideo { model.update(stage: .preparing) }
            showPausedIfNeeded()
            showBandwidthLimitNoticeIfNeeded(plan)
            startHeartbeat()
            Task { [weak self] in await self?.readConnectionState() }
            applyInitialSubtitles(for: plan)
            await applyAudioTracks(for: plan)
            applyPendingQualityChangeIfNeeded()
        case .unavailable(let terminal):
            throw PlaybackTerminalError(terminal: terminal)
        }
    }

    func showPlanWarnings(_ plan: PlaybackPlan) {
        if let warning = plan.degradationWarnings.compactMap(PlaybackNotice.from).first {
            model.show(warning)
        }
    }

    func handleTerminal(_ terminal: PlaybackTerminal, wasStart: Bool) async {
        guard !finished else { return }
        PlaybackLog.terminal(terminal)
        if wasStart { startFailure = .refused(terminal) }
        // A stored decision replayed after its session ended, or one served by
        // a proxy when the device became direct-only, is retried with a fresh
        // attempt (§2.2, §7.3).
        if terminal.isRetryable,
           ["session_expired", "replacement_required"].contains(terminal.reason) {
            if terminal.reason == "session_expired" { release.lostSessionID = coordinator.currentPlan?.sessionID }
            await startNewAttempt(at: nil)
            return
        }
        if terminal.reason == "subtitle_conversion_unsupported"
            || terminal.reason == "subtitle_codec_unsupported"
            || terminal.reason == "subtitle_burn_in_source_unsupported",
           !forceSubtitlesOff {
            // The subtitle caused the refusal while a plan was playing:
            // retry once with subtitles off (only a replan can deselect).
            forceSubtitlesOff = true
            if coordinator.currentPlan != nil {
                requestReplan(operation: .trackChange, subtitle: .some(nil))
                return
            }
        }
        fail(.from(terminal: terminal), canRetry: terminal.isRetryable)
    }

    /// Leaves playback for good, with the reason the viewer can understand.
    func leave(reason: SessionEndReason, serverReason: String? = nil) async {
        guard !finished else { return }
        stopReconnectCycle()
        switch reason {
        case .administrator:
            if let onServerNotice {
                model.onStop()
                onServerNotice(PlayerServerNotice(reason: serverReason))
                return
            }
            model.show(.endedByAdministrator)
            model.update(stage: .ended)
            endSessionOnServer()
        case .pausedTimeout:
            let position = startPosition(at: coordinator.sourcePosition() ?? model.positionSeconds) ?? 0
            let tracks = coordinator.currentPlan.map(currentTracks(on:))
            // The stage owns teardown, including cancellation of the heartbeat and replans.
            if let onPausedTimeout {
                onPausedTimeout(position, tracks)
            } else {
                finish()
            }
            return
        }
    }

    func fail(_ notice: PlaybackNotice, canRetry: Bool = true) {
        startupTask?.cancel()
        stopReconnectCycle()
        releaseDisplaySleepAssertion()
        model.show(notice)
        model.update(stage: .failed(notice))
        model.update(canRetry: canRetry)
        model.update(isPlaying: false)
        // Nothing may play or report behind the failure screen.
        heartbeat?.cancel()
        heartbeat = nil
        engine.pause()
        syncControlsVisibility()
    }

    /// Why a downloaded file stopped, from what is on the disk now.
    func offlineFailureNotice() -> PlaybackNotice {
        let message: String
        if let plan = coordinator.currentPlan ?? model.plan, let url = URL(string: plan.stream.url), url.isFileURL {
            let files = FileManager.default
            if files.isReadableFile(atPath: url.path) {
                message = L10n.string("The downloaded file could not be played.")
            } else if files.fileExists(atPath: url.deletingLastPathComponent().path) {
                message = L10n.string("The downloaded file is missing. Download it again.")
            } else {
                message = L10n.string("The download folder isn't available.")
            }
        } else {
            message = L10n.string("The downloaded file could not be played.")
        }
        return PlaybackNotice(kind: .failure, message: message)
    }

    /// The connection outage outlasted the reconnect budget and the stream is
    /// gone. The player is left restored with the last confirmed position,
    /// the media identity and the viewer's pause state, so the controller can
    /// re-acquire it with a fresh attempt (at the same position) as soon as
    /// the server answers again — never from the beginning, and without
    /// replaying the invalid stream. The player also offers its own Retry.
    func failConnectionLost() {
        startupTask?.cancel()
        stopReconnectCycle()
        releaseDisplaySleepAssertion()
        // `playbackReacquired` is what tells the controller the stream was
        // lost and must be re-acquired after restoration.
        playbackReacquired = true
        model.show(.connectionLost)
        model.update(stage: .failed(.connectionLost))
        model.update(canRetry: true)
        model.update(isPlaying: false)
        engine.pause()
        syncControlsVisibility()
    }

    func handleEndOfMedia() {
        startupTask?.cancel()
        model.update(stage: .ended)
        model.update(isPlaying: false)
        releaseDisplaySleepAssertion()
        reportFirstFrameIfNeeded()
        syncControlsVisibility()
        PlaybackLog.ended()
        if let nextPart, let onPartEnded {
            // The title goes on, so nothing is announced and nothing counts down.
            playingNextTask?.cancel()
            model.hidePlayingNext()
            endSessionOnServer()
            onPartEnded(nextPart)
            return
        }
        countdownTask = Task { [weak self] in
            // Do not wait for artwork when a queue already identifies the successor.
            if self?.model.playingNext == nil { await self?.playingNextTask?.value }
            guard !Task.isCancelled, let model = self?.model else { return }
            await model.finishEpisode()
        }
        endSessionOnServer()
    }
}

extension PlayerSession {
    /// The advertised feature set in the shape the capability probe consumes.
    var serverCapabilityView: PlaybackCapabilities {
        PlaybackCapabilities(
            installationID: installationID, revision: nil, state: nil, isAllowed: true,
            protocolVersions: [3], features: serverFeatures, deliveries: [])
    }
}
