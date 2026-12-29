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
              let attemptID = coordinator.attemptID,
              let sessionID = coordinator.currentPlan?.sessionID else { return }
        let paused = !model.wantsToPlay
        let duration = coordinator.currentPlan?.sourceDurationSeconds ?? model.scrubbableDuration ?? 0
        if originalWatch?.isAudiobook != true || lastBookSample != position {
            if originalWatch?.isAudiobook == true { lastBookSample = position }
            onProgressSample?(position, duration)
        }
        let sample = progress.allocate(sourcePosition: position, isPaused: paused)
        do {
            // Allocate and report are separate statements so the struct is not
            // mutated across the await that does the network call.
            let receipt = try await transport.reportProgress(sample, sessionID: sessionID)
            // A late receipt says nothing about a newer session's sequence.
            guard !finished, coordinator.attemptID == attemptID else { return }
            progress.note(receipt)
        } catch let error as PlaybackTransportError where error.isCancellation {
            return
        } catch let error as PlaybackTransportError {
            guard !finished, coordinator.attemptID == attemptID,
                  coordinator.currentPlan?.sessionID == sessionID else { return }
            await handleProgressFailure(error)
        } catch {
            // A lost report is retried on the next beat with the same sequence.
        }
    }

    func handleProgressFailure(_ error: PlaybackTransportError) async {
        PlaybackLog.progressFailed(error)
        // A stopped attempt can answer progress with 404 while the next
        // control ticket will say 410. Let that retry settle before starting
        // another play. The heartbeat keeps running on the original session.
        if error == .sessionGone, controlReconnecting { return }
        noteSessionLost(error)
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
            await startNewAttempt(at: position)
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
        var diagnostics: [String: String] = [
            "effective_quality": plan.activeQuality ?? "auto",
            "delivery": plan.delivery.rawValue
        ]
        if !qualityPreferenceOmitted { diagnostics["requested_quality"] = qualityPreference }
        // Only the start the viewer asked for has a request to time. Later
        // plans and automatic starts leave the key out (protocol §7.5).
        if let requestedAt = playRequestedAt {
            diagnostics["first_frame_ms"] = String(max(0, Int((nowSeconds() - requestedAt) * 1000)))
            playRequestedAt = nil
        }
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
    /// (a replacement is adopted, end of media, stop) and before a fresh start.
    /// A replan that is refused, or changes only the subtitle in place, leaves
    /// the plan playing, so its summary waits.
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
            headroomKbps: headroom,
            mode: bufferingQualityMode)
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

    /// Waits for the plan summaries and stops in flight, for at most a second
    /// in total, before a connection read or a fresh start: the server plans
    /// from what it holds, the summary of the ending plan may be what teaches
    /// it the link's throughput or that the link recovered, and a session still
    /// open there counts against the viewer's limits.
    func awaitPendingReports(timeout: TimeInterval = 1.0) async {
        let deadline = nowSeconds() + timeout
        while pendingSummaries + release.pendingStops > 0, nowSeconds() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    /// Reads this device's connection state for the connection this session's
    /// requests arrive on (after any summary in flight has landed) and logs
    /// it: the learned limit, probe, playback sample and Auto budget. It
    /// never clears or alters server-side history.
    func readConnectionState() async {
        guard serverFeatures.contains("buffering_quality_v1") else { return }
        await awaitPendingReports()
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
}
