//
//  PlayerSession+Progress.swift
//  Astrid
//

import AppKit
import AVFoundation
import Foundation
import Observation

@MainActor
extension PlayerSession {
    // MARK: - Progress

    func startHeartbeat() {
        connectControl()
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            var lastReportAt: Double?
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                let now = nowSeconds()
                guard PlaybackProgressReporter.isHeartbeatDue(now: now, lastReportAt: lastReportAt) else { continue }
                guard self.coordinator.currentPlan != nil else { continue }
                lastReportAt = now
                await self.report()
            }
        }
    }

    /// Sends one sample now (on pause, resume or seek), outside the 10 s beat.
    func reportProgressNow() {
        guard coordinator.currentPlan != nil else { return }
        Task { [weak self] in
            await self?.report()
        }
    }

    /// Sends one sample. A session with no progress for 45 s may be ended, so
    /// this runs while playing and while paused (§2.5).
    func report() async {
        guard let position = coordinator.sourcePosition(),
              let sessionID = coordinator.currentPlan?.sessionID else { return }
        let paused = !model.wantsToPlay
        let duration = coordinator.currentPlan?.sourceDurationSeconds ?? model.scrubbableDuration ?? 0
        onProgressSample?(position, duration)
        let sample = progress.allocate(sourcePosition: position, isPaused: paused)
        do {
            // Allocate and report are separate statements so the struct is not
            // mutated across the await that does the network call.
            let receipt = try await transport.reportProgress(sample, sessionID: sessionID)
            progress.note(receipt)
        } catch let error as PlaybackTransportError where error.isCancellation {
            return
        } catch let error as PlaybackTransportError {
            guard !finished, coordinator.currentPlan?.sessionID == sessionID else { return }
            await handleProgressFailure(error)
        } catch {
            // A lost report is retried on the next beat with the same sequence.
        }
    }

    func handleProgressFailure(_ error: PlaybackTransportError) async {
        PlaybackLog.progressFailed(error)
        let action = coordinator.action(for: .transport(error))
        if action == .reconnect { outage.onServerUnreachable?() }
        switch action {
        case .leave(let reason):
            await leave(reason: reason)
        case .reconnect:
            // A lost heartbeat while the stream still plays is not a failure:
            // the next beat retries the same sequence. If the player is
            // stalled, recover the media link. A paused item may still be valid.
            if model.stage == .buffering || model.stage == .rebuffering, isClockStopped {
                startReconnectCycle()
            }
        case .startNewAttempt(let position):
            await startNewAttempt(at: position ?? coordinator.sourcePosition())
        case .ignore:
            break
        case .gaveUp:
            failConnectionLost()
        case .recoverRoute, .reanchor, .downshift, .replanInvalidatedPlan:
            break
        }
    }

    func reportFirstFrameIfNeeded() {
        guard !reportedFirstFrame, let plan = coordinator.currentPlan, let attemptID = coordinator.attemptID,
              serverFeatures.contains("playback_route_diagnostics") else { return }
        reportedFirstFrame = true
        let elapsedMs = Int((nowSeconds() - requestStartedAt) * 1000)
        var diagnostics: [String: String] = [
            "first_frame_ms": String(max(0, elapsedMs)),
            "effective_quality": plan.activeQuality ?? "auto",
            "requested_quality": "auto",
            "delivery": plan.delivery.rawValue
        ]
        if engine.surface == .aether {
            diagnostics.merge(engine.aetherEngine.decoderDiagnostics) { _, measured in measured }
        }
        if let recipe = plan.effectiveRecipe {
            if let codec = recipe.videoCodec { diagnostics["video_codecs"] = codec }
            if let width = recipe.width { diagnostics["video_width"] = String(width) }
            if let height = recipe.height { diagnostics["video_height"] = String(height) }
            if let audio = recipe.audioCodec { diagnostics["audio_mime"] = audio }
        }
        let event = RouteEvent(
            installationID: installationID,
            eventID: UUID().uuidString.lowercased(),
            sessionID: plan.sessionID,
            planID: plan.planID,
            planAttemptID: attemptID,
            planAttemptKey: plan.planAttemptKey,
            event: "first_frame",
            outputContextID: nil,
            diagnostics: diagnostics)
        let transport = self.transport
        Task {
            // Diagnostics only: a refused or lost event is dropped, never retried.
            try? await transport.reportRouteEvent(event)
        }
    }

    /// What the plan that just ended actually did, for the server to learn
    /// from: played and stalled time, the buffering action, the plan's
    /// measured throughput (`throughput_kbps`), and — when a clean window of
    /// at least two minutes is measurable — `clean_played_ms` with
    /// `headroom_kbps`, the evidence that clears a stale first-strike learned
    /// limit.
    ///
    /// Sent once per adopted plan: when the plan stops being the playing plan
    /// (a replan, a reconnect, end of media, stop) and before a fresh start.
    /// The result is tracked so a start or connection read waits for it
    /// (at most a second), because the next plan is made from what the
    /// server holds.
    func reportPlanSummary(for plan: PlaybackPlan) {
        guard let attemptID = coordinator.attemptID,
              serverFeatures.contains("playback_plan_summary_v1") else { return }
        guard lastSummarizedAdoption != planAdoption else { return }
        lastSummarizedAdoption = planAdoption
        let delivered = deliveredBitrate(of: plan)
        let throughput = engine.measuredThroughputKbps()
        let cleanMs = Int(accounting.cleanPlayedSeconds * 1000)
        let headroom = engine.headroomKbps(cleanPlayedMs: cleanMs)
        let diagnostics = accounting.diagnostics(
            deliveredKbps: delivered,
            throughputKbps: throughput,
            headroomKbps: headroom)
        PlaybackLog.planSummary(
            diagnostics: diagnostics, adoption: planAdoption)
        let event = RouteEvent(
            installationID: installationID,
            eventID: UUID().uuidString.lowercased(),
            sessionID: plan.sessionID,
            planID: plan.planID,
            planAttemptID: attemptID,
            planAttemptKey: plan.planAttemptKey,
            event: "plan_summary",
            outputContextID: nil,
            diagnostics: diagnostics)
        let transport = self.transport
        pendingSummaries += 1
        summaryTasks.append(Task { [weak self] in
            defer { Task { @MainActor [weak self] in self?.summaryFinished() } }
            // Diagnostics only: a refused or lost summary is dropped, never
            // retried.
            try? await transport.reportRouteEvent(event)
        })
    }

    private func summaryFinished() {
        pendingSummaries = max(0, pendingSummaries - 1)
    }

    /// Waits for the plan summaries in flight, for at most a second in total,
    /// before a connection read or a fresh start: the server plans from what
    /// it holds, and the summary of the ending plan may be what teaches it
    /// the link's throughput or that the link recovered.
    func awaitPendingSummaries(timeout: TimeInterval = 1.0) async {
        let deadline = nowSeconds() + timeout
        while pendingSummaries > 0, nowSeconds() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    /// Reads this device's connection state for the connection this session's
    /// requests arrive on (after any summary in flight has landed) and logs
    /// it: the learned limit, probe, playback sample and Auto budget. It
    /// never clears or alters server-side history.
    func readConnectionState() async {
        guard serverFeatures.contains("buffering_quality_v1") else { return }
        await awaitPendingSummaries()
        do {
            let state = try await transport.playbackConnection()
            connection = state
            PlaybackLog.connection(state)
            if let limit = state.learnedLimit {
                PlaybackLog.learnedLimitPresent(kbps: limit.kbps, expiresAt: limit.expiresAt)
            }
        } catch {
            PlaybackLog.connectionFailed(error)
        }
    }

    /// Shows the notice that explains a plan lowered by a learned bandwidth
    /// limit, with the server-supported "Restore quality" action. Nothing is
    /// reset without the viewer asking: the action sends `learned_limit:
    /// "clear"` on a `quality_change` replan.
    func showBandwidthLimitNoticeIfNeeded(_ plan: PlaybackPlan) {
        if let limit = plan.bandwidthLimit {
            PlaybackLog.bandwidthLimitApplied(
                kbps: limit.kbps,
                source: limit.source ?? "unknown",
                expiresAt: limit.expiresAt ?? "unknown")
            model.show(PlaybackNotice(
                kind: .information,
                message: L10n.string(
                    "Quality was lowered because of earlier buffering on this device and connection (limited to {limit} kbps).",
                    arguments: ["limit": L10nFormat.count(limit.kbps)]),
                actionLabel: L10n.string("Restore quality")))
            return
        }
        // A plan that was lowered by this play's buffering carries the
        // adaptation reason. Explain it without an action unless a limit is
        // still behind it.
        if plan.adaptationReasons.contains("buffering"), !isAutoQuality {
            model.show(PlaybackNotice(
                kind: .information,
                message: L10n.string("Quality was lowered because playback was buffering.")))
        }
    }

    /// The viewer asked to restore the original quality: clears the learning
    /// limit on this connection with the documented `learned_limit: "clear"`
    /// on a `quality_change` replan and plans Auto again.
    func restoreQuality() {
        keptEstimateKbps = nil
        qualityPreference = "auto"
        qualityPreferenceOmitted = false
        model.update(qualityPreference: "auto")
        bufferingQualityAnswered = true
        bufferingReofferNotBefore = 0
        pendingBufferingLowering = nil
        bufferingPromptTask?.cancel()
        bufferingPromptTask = nil
        if let notice = model.notice, notice.actionLabel != nil { model.show(nil) }
        requestReplan(operation: .qualityChange, qualityPreference: "auto", learnedLimit: "clear")
    }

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
        guard activityToken == nil else { return }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleDisplaySleepDisabled],
            reason: "Video is playing")
    }

    func releaseDisplaySleepAssertion() {
        guard let activityToken else { return }
        ProcessInfo.processInfo.endActivity(activityToken)
        self.activityToken = nil
    }

    /// Ends the session on the server: a final progress sample and a DELETE
    /// carrying the stable stop id, retried once on a transport error.
    func endSessionOnServer(finalSample: Bool) async {
        controlTask?.cancel()
        heartbeat?.cancel()
        heartbeat = nil
        guard started, let plan = coordinator.currentPlan else { return }
        reportPlanSummary(for: plan)
        let position = coordinator.sourcePosition()
        if finalSample, let position {
            let duration = plan.sourceDurationSeconds ?? model.scrubbableDuration ?? position
            onProgressSample?(position, duration)
        }
        let sample: ProgressSample? = finalSample && position != nil
            ? progress.allocate(sourcePosition: position ?? 0, isPaused: true)
            : nil
        let identifier = stopID
        let installation = installationID
        let coordinator = self.coordinator
        let transport = self.transport
        Task { [weak self] in
            // Best effort, with one replay of the identical body: the stop_id
            // makes a repeated DELETE return the stored receipt (§2.6).
            for attempt in 0..<2 {
                do {
                    _ = try await transport.stop(
                        StopRequest(installationID: installation, stopID: identifier, finalSample: sample),
                        sessionID: plan.sessionID)
                    break
                } catch let error as PlaybackTransportError {
                    if case .sessionGone = error { break }
                    if attempt == 1 { _ = error; break }
                    try? await Task.sleep(for: .seconds(1))
                } catch {
                    break
                }
            }
            _ = coordinator
            await MainActor.run { self?.coordinator.clearSession() }
        }
    }

    /// Ends the session. Called when the player goes away.
    ///
    /// A `plan_summary` is sent first: it is what teaches the server how fast
    /// this plan's media actually arrived, and the next start plans from it
    /// (§"Buffering quality"). It is best effort — a summary that fails costs
    /// only memory about the link.
    ///
    /// `onStopSettled` runs once the session's stop request has settled (the
    /// server answered it, or it failed / the session had no plan to stop).
    /// The viewer is already back on the browsing page when this fires, and
    /// that page's watch state was read before the stop's final sample was
    /// written — the shell re-reads Continue Watching when the callback runs
    /// (mirrors Silo Web's `onSessionStopped`).
    func finish(onStopSettled: (@MainActor @Sendable () -> Void)? = nil) {
        finished = true
        startupTask?.cancel()
        attemptTask?.cancel()
        controlTask?.cancel()
        clearSubtitleArtifact()
        heartbeat?.cancel()
        heartbeat = nil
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
        queuedReplan = nil
        releaseDisplaySleepAssertion()
        nowPlaying.stop()
        guard coordinator.currentPlan != nil else {
            coordinator.clearSession()
            onStopSettled?()
            return
        }
        let plan = coordinator.currentPlan
        let position = coordinator.sourcePosition()
        let sample = started ? position.map {
            progress.allocate(sourcePosition: $0, isPaused: true)
        } : nil
        if started, let plan { reportPlanSummary(for: plan) }
        let identifier = stopID
        let installation = installationID
        let transport = self.transport
        // The session is over: nothing more may be reported against it.
        coordinator.clearSession()
        guard let sessionID = plan?.sessionID else {
            onStopSettled?()
            return
        }
        // Fire and forget: the window is already closing, and the server's own
        // expiry covers a stop that never lands. One retry with the same
        // stop_id replays the identical request; the settled callback runs
        // after the stop has settled (or after a bounded wait, so an
        // unreachable server cannot hold the Continue Watching re-read back
        // forever) so the page can re-read once the final sample has been
        // written — the same moment Silo Web's `onSessionStopped` fires.
        Task { [transport] in
            let settled: Void = await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    await Self.sendStop(
                        transport: transport,
                        request: StopRequest(
                            installationID: installation, stopID: identifier, finalSample: sample),
                        sessionID: sessionID)
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(Self.stopSettleTimeoutSeconds))
                }
                await group.next()
                group.cancelAll()
            }
            _ = settled
            await MainActor.run {
                onStopSettled?()
            }
        }
    }

    /// How long `finish` waits for the stop's `DELETE` to settle before it
    /// reports the stop settled anyway: a lost connection can take the
    /// request's full timeout to fail, and the browsing page should not wait
    /// that long to re-read its watch state (the server's own expiry covers a
    /// stop that never lands).
    static let stopSettleTimeoutSeconds: Double = 5

    /// Sends the stop request; one retry with the same `stop_id` replays the
    /// identical request, and a session the server already forgot needs no
    /// retry (§2.6).
    nonisolated static func sendStop(
        transport: any PlaybackTransport, request: StopRequest, sessionID: String
    ) async {
        for attempt in 0..<2 {
            do {
                _ = try await transport.stop(request, sessionID: sessionID)
                return
            } catch let error as PlaybackTransportError {
                if case .sessionGone = error { return }
                if attempt == 1 { return }
                try? await Task.sleep(for: .seconds(1))
            } catch {
                return
            }
        }
    }
}
