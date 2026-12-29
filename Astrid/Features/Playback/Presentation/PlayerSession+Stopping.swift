//
//  PlayerSession+Stopping.swift
//  Astrid
//

import Foundation

@MainActor
extension PlayerSession {
    // MARK: - Stopping

    func stopReconnectCycle() {
        reconnectGeneration &+= 1
        reconnectTask?.cancel()
        reconnectTask = nil
        reconnecting = false
        accounting.outageEnded(at: nowSeconds())
    }

    /// Holds the display awake while a title is playing. The activity is
    /// released on pause, end, failure and teardown so nothing keeps the
    /// screen lit once playback stops.
    func acquireDisplaySleepAssertion() {
        guard originalWatch?.isAudiobook != true else { return }
        displaySleep.hold()
    }

    func releaseDisplaySleepAssertion() {
        displaySleep.release()
    }

    /// Silo said this session no longer exists, so there is nothing to stop.
    func noteSessionLost(_ error: PlaybackTransportError) {
        switch error {
        case .sessionGone, .installationChanged:
            release.lostSessionID = coordinator.currentPlan?.sessionID
        default:
            break
        }
    }

    /// Lets go of the session: the summary, a final progress sample and one
    /// DELETE with the session's stable stop id. Every way a session ends comes
    /// through here, and only the first call sends anything.
    func releaseSession() {
        controlTask?.cancel()
        heartbeat?.cancel()
        heartbeat = nil
        guard !release.isReleased, let plan = coordinator.currentPlan else { return }
        release.isReleased = true
        var sample: ProgressSample?
        if started {
            reportPlanSummary(for: plan)
            if let position = coordinator.sourcePosition() {
                let length = plan.sourceDurationSeconds ?? model.scrubbableDuration
                if originalWatch?.isAudiobook != true || position != lastBookSample || model.stage == .ended {
                    let point = originalWatch?.isAudiobook == true && model.stage == .ended ? length ?? position : position
                    onProgressSample?(point, length ?? position)
                }
                sample = progress.allocate(sourcePosition: position, isPaused: true)
            }
        }
        guard release.lostSessionID != plan.sessionID else { return }
        let request = StopRequest(installationID: installationID, stopID: stopID, finalSample: sample)
        let transport = self.transport
        release.pendingStops += 1
        // The server's own expiry covers a stop that never lands.
        Task {
            await transport.sendStop(request, sessionID: plan.sessionID)
            release.pendingStops -= 1
        }
    }

    /// The media ended or the server ended the session: releases it while the
    /// player stays open, and forgets the plan once the stop has settled.
    func endSessionOnServer() {
        guard started, coordinator.currentPlan != nil else { return }
        releaseSession()
        let attemptID = coordinator.attemptID
        Task {
            await awaitPendingStops()
            guard coordinator.attemptID == attemptID else { return }
            coordinator.clearSession()
        }
    }

    /// Ends the session. Called when the player goes away.
    ///
    /// `onStopSettled` runs once the session's stop request has settled (the
    /// server answered it, or it failed / the session had no plan to stop).
    /// The viewer is already back on the browsing page when this fires, and
    /// that page's watch state was read before the stop's final sample was
    /// written — the shell re-reads Continue Watching when the callback runs
    /// (mirrors Silo Web's `onSessionStopped`). The wait is bounded, so an
    /// unreachable server cannot hold that re-read back forever.
    func finish(onStopSettled: (@MainActor @Sendable () -> Void)? = nil) {
        finished = true
        startupTask?.cancel()
        attemptTask?.cancel()
        stallTask?.cancel()
        audioSwitch?.task.cancel()
        clearSubtitleArtifact()
        countdownTask?.cancel()
        playingNextTask?.cancel()
        playingNextTask = nil
        bufferingPromptTask?.cancel()
        bufferingPromptTask = nil
        // The player is closing: the subtitle browser goes with it, and any
        // subtitle download/upload still in flight cannot touch playback
        // (its completion is refused by the session check) — its task is
        // cancelled so it stops waiting on a session that no longer exists.
        model.subtitleBrowser?.dismiss()
        model.attachSubtitleBrowser(nil)
        model.hidePlayingNext()
        stopReconnectCycle()
        replanTask?.cancel()
        replanTask = nil
        queuedReplans = []
        releaseDisplaySleepAssertion()
        nowPlaying.stop()
        releaseSession()
        // Nothing more may be reported against the session, and a start still
        // in flight is stopped when it answers instead of being played.
        coordinator.close()
        guard release.pendingStops > 0 else {
            onStopSettled?()
            return
        }
        Task {
            await awaitPendingStops()
            onStopSettled?()
        }
    }

    /// How long a stop may take to settle before the rest of the app moves on:
    /// a lost connection can take the request's full timeout to fail.
    static let stopSettleTimeoutSeconds: Double = 5

    private func awaitPendingStops() async {
        let deadline = nowSeconds() + Self.stopSettleTimeoutSeconds
        while release.pendingStops > 0, nowSeconds() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
