//
//  PlayerSession+Recovery.swift
//  Astrid
//

import AppKit
import AVFoundation
import Foundation
import Observation

@MainActor
extension PlayerSession {
    // MARK: - Replanning and recovery

    /// A queued intent: an operation plus the fields that describe it.
    struct ReplanIntent {
        let operation: ReplanOperation
        let positionSeconds: Double?
        let qualityPreference: String?
        let failure: PlaybackFailureReport?
        let subtitle: SubtitleTrack??
        let rememberSubtitle: Bool
        let audio: TrackIdentity?
        let bandwidthEstimateKbps: Int?
        let bandwidthEstimateSource: BandwidthEstimateSource?
        let observedThroughputKbps: Int?
        /// `clear` removes the device's learned limit on this connection before
        /// planning (the Restore action).
        let learnedLimit: String?
    }

    func requestReplan(
        operation: ReplanOperation,
        subtitle: SubtitleTrack?? = nil,
        rememberSubtitle: Bool = false,
        audio: TrackIdentity? = nil,
        qualityPreference: String? = nil,
        positionSeconds: Double? = nil,
        failure: PlaybackFailureReport? = nil,
        bandwidthEstimateKbps: Int? = nil,
        bandwidthEstimateSource: BandwidthEstimateSource? = nil,
        observedThroughputKbps: Int? = nil,
        learnedLimit: String? = nil
    ) {
        if isOffline { return }
        guard coordinator.currentPlan != nil else {
            if operation == .qualityChange, let requested = qualityPreference {
                self.qualityPreference = requested
                qualityPreferenceOmitted = false
                model.update(qualityPreference: requested)
                pendingQualityChange = PendingQualityChange(
                    preference: requested, learnedLimit: learnedLimit)
            }
            return
        }
        enqueue(ReplanIntent(
            operation: operation,
            positionSeconds: positionSeconds,
            qualityPreference: qualityPreference,
            failure: failure,
            subtitle: subtitle,
            rememberSubtitle: rememberSubtitle,
            audio: audio,
            bandwidthEstimateKbps: bandwidthEstimateKbps,
            bandwidthEstimateSource: bandwidthEstimateSource,
            observedThroughputKbps: observedThroughputKbps,
            learnedLimit: learnedLimit))
        // One replan in flight: it finishes first so the server never sees a
        // `failed_plan_id` that is not the session's current plan.
        guard replanTask == nil else { return }
        replanTask = Task { [weak self] in
            await self?.drainReplans()
        }
    }

    func drainReplans() async {
        defer { replanTask = nil }
        while !queuedReplans.isEmpty {
            guard coordinator.currentPlan != nil else {
                queuedReplans = []
                return
            }
            await performReplan(queuedReplans.removeFirst())
        }
    }

    /// Adds an intent to the queue. A newer intent replaces a waiting one of
    /// the same operation, except that an audio and a subtitle choice travel
    /// together. Recovery runs first, then a seek, so whatever follows is
    /// planned from the position the viewer asked for.
    private func enqueue(_ intent: ReplanIntent) {
        if let index = queuedReplans.firstIndex(where: { $0.operation == intent.operation }) {
            queuedReplans[index] = intent.merged(over: queuedReplans[index])
            return
        }
        let index = queuedReplans.firstIndex { $0.priority > intent.priority } ?? queuedReplans.endIndex
        queuedReplans.insert(intent, at: index)
    }

    /// Applies a quality choice made while a fresh start was in flight, now
    /// that its plan exists to replan against.
    func applyPendingQualityChangeIfNeeded() {
        guard let pending = pendingQualityChange, coordinator.currentPlan != nil else { return }
        pendingQualityChange = nil
        requestReplan(
            operation: .qualityChange,
            qualityPreference: pending.preference,
            learnedLimit: pending.learnedLimit)
    }

    /// A fresh attempt or a different plan can supersede this request while
    /// Silo asks us to wait or before it answers. Never replay against the
    /// replacement, and never apply a late answer or refusal to it.
    func requestReplanDecision(_ request: ReplanRequest) async throws -> PlaybackDecision {
        let decision: PlaybackDecision
        do {
            decision = try await transport.replanWithRetry(request) { [self] delay in
                try await Task.sleep(for: delay)
                guard await isCurrentReplan(request) else { throw CancellationError() }
            }
        } catch {
            guard isCurrentReplan(request) else { throw CancellationError() }
            throw error
        }
        guard isCurrentReplan(request) else {
            // A replan normally answers with the session it was sent for,
            // which whoever replaced this plan has already released.
            if decision.plan?.sessionID != request.sessionID {
                coordinator.releaseUnadopted(decision, installationID: request.installationID)
            }
            throw CancellationError()
        }
        return decision
    }

    private func isCurrentReplan(_ request: ReplanRequest) -> Bool {
        !finished && coordinator.attemptID == request.playbackAttemptID
            && coordinator.currentPlan?.sessionID == request.sessionID
            && coordinator.currentPlan?.planID == request.failedPlanID
    }

    func performReplan(_ intent: ReplanIntent) async {
        guard let plan = coordinator.currentPlan, let attemptID = coordinator.attemptID else { return }
        // After a buffering lowering, later replans repeat its step-down
        // estimate with no source until a quality change, a Restore or a fresh
        // attempt; the server plans under it and records nothing from it.
        let isAutoLowering = intent.operation == .qualityChange
            && (intent.qualityPreference.map(PlaybackQualityPreference.isAuto) ?? true)
        let estimate: Int? = intent.operation == .qualityChange
            ? intent.bandwidthEstimateKbps
            : (intent.bandwidthEstimateKbps ?? keptEstimateKbps)
        let source: BandwidthEstimateSource? = intent.operation == .qualityChange
            ? intent.bandwidthEstimateSource
            : nil
        if intent.operation == .qualityChange, !isAutoLowering {
            // A pick from the menu is a deliberate change of intent.
            keptEstimateKbps = nil
        }
        if intent.operation == .qualityChange, let requested = intent.qualityPreference {
            // Auto lowerings and recovery downshifts move the session to Auto
            // as well; the menu marks Auto from the preference, not from
            // `active_quality` (§10).
            qualityPreference = requested
            qualityPreferenceOmitted = false
            model.update(qualityPreference: requested)
        }
        let request = ReplanRequest(
            installationID: installationID,
            sessionID: plan.sessionID,
            operation: intent.operation,
            playbackAttemptID: attemptID,
            replanRequestID: UUID().uuidString,
            failedPlanID: plan.planID,
            planAttemptID: plan.planID,
            planAttemptKey: plan.planAttemptKey,
            attemptedPlanKeys: coordinator.attemptKeyHistory(),
            attemptCount: max(1, coordinator.attemptCount),
            qualityPreference: intent.qualityPreference ?? qualityPreference,
            positionSeconds: intent.positionSeconds ?? coordinator.sourcePosition(),
            clientFeatures: clientFeatures,
            failure: intent.failure,
            selectedTracks: replanTracks(for: plan, intent: intent),
            capabilities: capabilities,
            playbackContext: playbackContext,
            bandwidthEstimateKbps: estimate,
            bandwidthEstimateSource: source,
            observedThroughputKbps: source == nil ? nil : intent.observedThroughputKbps,
            learnedLimit: intent.learnedLimit)
        PlaybackLog.replanRequested(intent.operation, quality: intent.qualityPreference)
        do {
            let decision = try await requestReplanDecision(request)
            switch decision {
            case .playable(let newPlan):
                await adoptReplan(newPlan, intent: intent)
            case .unavailable(let terminal):
                await handleTerminal(terminal, wasStart: false)
            }
        } catch is CancellationError {
            return
        } catch let error as PlaybackTransportError where error.isCancellation {
            return
        } catch let error as PlaybackTransportError {
            await handleReplanFailure(error, intent: intent)
        } catch {
            PlaybackLog.replanFailed(error)
        }
    }

    /// The track identities a replan carries. The server requires
    /// `selected_tracks` on every replan; an explicit subtitle choice (including
    /// off) comes from the intent, otherwise the plan's current audio and
    /// subtitle are echoed so the server keeps them. Only `track_change` gives
    /// an omitted subtitle the meaning "subtitles off", so an audio-only track
    /// change must still name the subtitle that is showing.
    func replanTracks(for plan: PlaybackPlan, intent: ReplanIntent) -> SelectedTracksSelection {
        // A queued click may belong to a version the server just replaced.
        let audioIdentity = intent.audio.flatMap {
            $0.id == "file:\(plan.effectiveMediaFileID):audio:\($0.index)" ? $0 : nil
        } ?? plan.selectedTracks.audio
        let audio = audioIdentity.map { TrackSelection(id: $0.id, index: $0.index) }
        let currentSubtitle = plan.subtitle.mode == .off
            ? nil
            : plan.subtitle.inventory.first(where: { $0.trackID == plan.subtitle.trackID })
                .map { TrackSelection(id: $0.trackID, index: $0.combinedIndex) }
        let subtitle: TrackSelection? = intent.subtitle.map { selection in
            selection.map { TrackSelection(id: $0.trackID, index: $0.combinedIndex) }
        } ?? currentSubtitle
        return SelectedTracksSelection(audio: audio, subtitle: subtitle)
    }

    /// Records a replacement plan. When it needs a new transport, the plan it
    /// replaces has stopped playing and its summary goes out.
    func adoptReplacement(_ plan: PlaybackPlan, allowReuse: Bool = false) -> Bool {
        let replaced = coordinator.currentPlan
        let keptTransport = coordinator.adoptReplan(plan, allowReuse: allowReuse)
        if !keptTransport, let replaced { reportPlanSummary(for: replaced) }
        return keptTransport
    }

    /// Adopts a replan's answer. A new plan that names the same transport
    /// (a subtitle switch among the stream's own renditions, or off) is applied
    /// in place; anything else is loaded into the player, resuming at the
    /// plan's own `player_start_seconds` (§6, §8).
    func adoptReplan(_ plan: PlaybackPlan, intent: ReplanIntent) async {
        let priorAudio = coordinator.currentPlan?.selectedTracks.audio
        let keptTransport = adoptReplacement(plan, allowReuse: intent.operation != .failureRecovery
            && intent.operation != .seekFailureRecovery)
        if intent.operation != .outputChange { lastOutputChangeContext = nil }
        if keptTransport {
            // In-place: the stream, timeline and recipe are unchanged. Only
            // the model's plan and the subtitle selection move.
            PlaybackLog.replanAdoptedInPlace(intent.operation)
            if model.notice?.kind == .failure { model.show(nil) }
            model.update(plan: plan)
            showBandwidthLimitNoticeIfNeeded(plan)
            if intent.audio != nil || priorAudio != plan.selectedTracks.audio {
                await applyAudioTracks(for: plan, requested: intent.audio)
                guard coordinator.currentPlan?.planID == plan.planID else { return }
            }
            if plan.subtitle.mode == .off {
                overlaySubtitleActive = false
                model.update(isOverlaySubtitleActive: false)
                clearSubtitleArtifact()
            } else if let track = plan.subtitle.inventory.first(where: { $0.trackID == plan.subtitle.trackID }) {
                accounting.allowMediaToSettle(at: nowSeconds())
                applySubtitleLocally(track, plan: plan)
            }
        } else {
            guard await replaceLoadedPlan(plan, requestedAudio: intent.audio) else { return }
        }
        // A playable fallback can still have dropped the requested subtitle.
        guard intent.rememberSubtitle, let requested = intent.subtitle,
              coordinator.currentPlan?.planID == plan.planID else { return }
        if let requested {
            guard !plan.subtitle.isOff, plan.subtitle.trackID == requested.trackID else { return }
        } else if !plan.subtitle.isOff {
            return
        }
        rememberSubtitle(requested)
    }

    /// Loads a replacement plan into the engine and resumes if the viewer
    /// still wants to watch once it is ready. The plan's own timeline carries the start position (a seek
    /// reanchor's `player_start_seconds` skips copied pre-roll, §5), so no
    /// extra seek is issued here. The engine's startup path reports readiness
    /// and the first frame asynchronously; nothing waits on it here.
    @discardableResult
    func replaceLoadedPlan(_ plan: PlaybackPlan, requestedAudio: TrackIdentity? = nil) async -> Bool {
        adoptPlanAccounting()
        model.update(plan: plan)
        if plan.subtitle.mode == .off {
            overlaySubtitleActive = false
            model.update(isOverlaySubtitleActive: false)
            clearSubtitleArtifact()
        }
        resetStartup()
        model.update(stage: .preparing)
        clearSeekFilter()
        syncControlsVisibility()
        if model.notice?.kind == .failure { model.show(nil) }
        PlaybackLog.sessionPlan(plan, stage: "replan")
        showBandwidthLimitNoticeIfNeeded(plan)
        do {
            _ = try await coordinator.loadAndPlay(plan)
        } catch is CancellationError {
            return false
        } catch {
            PlaybackLog.engineLoadFailed(error)
            // The fault handler ignores events during a replan. A thrown
            // failure here belongs to the replacement itself.
            if !finished, coordinator.currentPlan?.planID == plan.planID {
                fail(PlaybackNotice(kind: .failure, message: L10n.string("Playback could not start. Try again.")))
            }
            return false
        }
        guard !finished, coordinator.currentPlan?.planID == plan.planID else { return false }
        // An original rejected during load never reached begin's session
        // setup. The replacement is the first playable plan in that case.
        if !started {
            started = true
            publishNowPlaying(duration: plan.sourceDurationSeconds)
            startHeartbeat()
            applyInitialSubtitles(for: plan)
        }
        monitorStartup()
        showPausedIfNeeded()
        await applyAudioTracks(for: plan, requested: requestedAudio)
        if plan.subtitle.mode != .off,
           let track = plan.subtitle.inventory.first(where: { $0.trackID == plan.subtitle.trackID }) {
            applySubtitleLocally(track, plan: plan)
        }
        return true
    }

    func handleReplanFailure(_ error: PlaybackTransportError, intent: ReplanIntent) async {
        PlaybackLog.replanFailed(error)
        noteSessionLost(error)
        if case .dependencyUnavailable = error,
           intent.operation == .failureRecovery || intent.operation == .seekFailureRecovery {
            // There is no healthy stream to keep playing after an engine fault.
            fail(.from(transportError: error))
            return
        }
        // An `output_change` replan is a refresh of the negotiated output, not
        // a route failure: when the server refuses it (a validation refusal
        // after a display move, an outdated session, a changed installation)
        // the plan playing is still the right one for this screen, so the
        // player keeps it and forgets the refresh. Leaving the session here
        // showed "Playback was stopped on the server" during a display
        // change such as entering full screen. A session the server ended
        // (410) is still honoured: it leaves through the policy.
        if intent.operation == .outputChange {
            switch error {
            case .sessionEnded, .sessionPausedTimeout:
                // 410: the session is gone.
                break
            case .unavailable where model.stage.showsActivity, .network where model.stage.showsActivity:
                // The link dropped and the media is already waiting for it:
                // the reconnect cycle handles it below.
                break
            default:
                lastOutputChangeContext = nil
                return
            }
        }
        let action = coordinator.action(for: .transport(error))
        await handleReplanAction(action, intent: intent)
    }

    /// Performs the recovery policy's action after a failed replan request.
    private func handleReplanAction(_ action: PlaybackRecoveryAction, intent: ReplanIntent) async {
        switch action {
        case .leave(let reason):
            await leave(reason: reason)
        case .reconnect:
            // The route did not fail; the link did. Reconnect on the same
            // route rather than excluding it.
            if intent.operation == .seekReanchor {
                // A failed reanchor falls back to the reconnect cycle at the target.
                pendingSeekSourcePosition = intent.positionSeconds
            }
            startReconnectCycle()
        case .startNewAttempt(let position):
            await startNewAttempt(at: position ?? intent.positionSeconds)
        case .recoverRoute(let classification):
            requestReplan(
                operation: intent.operation == .seekReanchor ? .seekFailureRecovery : .failureRecovery,
                positionSeconds: intent.positionSeconds,
                failure: PlaybackFailureReport(classification: classification, message: nil, decoderName: nil))
        case .reanchor(let target):
            requestReplan(operation: .seekReanchor, positionSeconds: target)
        case .downshift(let kbps, let observed):
            // No measured throughput here, so the estimate goes without a
            // source: planned under, never recorded as a learned limit.
            _ = observed
            requestReplan(operation: .qualityChange, qualityPreference: "auto", bandwidthEstimateKbps: kbps)
        case .replanInvalidatedPlan:
            break
        case .ignore:
            break
        case .gaveUp:
            failConnectionLost()
        }
    }

    // MARK: - Engine faults

    private func giveUpOnMedia(_ fault: EngineFault, timedOut: Bool) {
        if isOffline {
            fail(offlineFailureNotice())
        } else if model.isServerUnavailable || (fault == .lostStream && coordinator.phase == .playing) {
            failConnectionLost()
        } else {
            let message = timedOut
                ? L10n.string("Playback timed out. Try again.")
                : L10n.string("Playback could not start. Try again.")
            fail(PlaybackNotice(kind: .failure, message: message))
        }
    }

    func handleEngineFault(_ fault: EngineFault, message: String?, beforeFirstFrame: Bool, timedOut: Bool = false) {
        // A fault that arrives while a replan or replacement load is in flight
        // belongs to the plan being replaced: the replan's answer decides.
        if replanTask != nil || reconnecting { return }
        coordinator.savePositionForRecovery()
        let policyFault: PlaybackFault = .engine(fault)
        // Offline there is no server to ask for another route. Retry reopens
        // the file at the position reached.
        let action = isOffline ? .gaveUp : coordinator.action(for: policyFault)
        PlaybackLog.engineFault(fault, message: message, beforeFirstFrame: beforeFirstFrame, action: action)
        switch action {
        case .recoverRoute(let classification):
            coordinator.excludeCurrentPlan()
            requestReplan(
                operation: .failureRecovery,
                positionSeconds: coordinator.sourcePosition() ?? model.positionSeconds,
                failure: PlaybackFailureReport(
                    classification: classification, message: message, decoderName: nil))
        case .reconnect:
            if fault == .lostStream, model.wantsToPlay {
                model.update(stage: .rebuffering)
            }
            startReconnectCycle()
        case .gaveUp:
            giveUpOnMedia(fault, timedOut: timedOut)
        case .leave(let reason):
            Task { await leave(reason: reason) }
        case .startNewAttempt(let position):
            Task { await startNewAttempt(at: position) }
        case .reanchor(let target):
            requestReplan(operation: .seekReanchor, positionSeconds: target)
        case .downshift(let kbps, let observed):
            _ = observed
            requestReplan(operation: .qualityChange, qualityPreference: "auto", bandwidthEstimateKbps: kbps)
        case .replanInvalidatedPlan, .ignore:
            break
        }
    }
}

extension PlayerSession.ReplanIntent {
    /// Recovery comes before a seek, and a seek before everything else.
    var priority: Int {
        switch operation {
        case .failureRecovery, .seekFailureRecovery: 0
        case .seekReanchor: 1
        default: 2
        }
    }

    /// This intent with the track choices of the one it replaces, where it
    /// makes none of its own.
    func merged(over older: Self) -> Self {
        guard operation == .trackChange else { return self }
        let namesSubtitle = if case .some = subtitle { true } else { false }
        return Self(
            operation: operation, positionSeconds: positionSeconds,
            qualityPreference: qualityPreference, failure: failure,
            subtitle: namesSubtitle ? subtitle : older.subtitle,
            rememberSubtitle: namesSubtitle ? rememberSubtitle : older.rememberSubtitle,
            audio: audio ?? older.audio,
            bandwidthEstimateKbps: bandwidthEstimateKbps,
            bandwidthEstimateSource: bandwidthEstimateSource,
            observedThroughputKbps: observedThroughputKbps, learnedLimit: learnedLimit)
    }
}
