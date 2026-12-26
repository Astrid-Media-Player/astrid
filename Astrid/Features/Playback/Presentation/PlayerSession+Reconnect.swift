//
//  PlayerSession+Reconnect.swift
//  Astrid
//

import AppKit
import AVFoundation
import Foundation
import Observation

@MainActor
extension PlayerSession {
    // MARK: - Reconnect cycle (§6.2)

    func startReconnectCycle() {
        guard reconnectTask == nil else { return }
        reconnecting = true
        coordinator.markReconnecting()
        model.update(stage: .reconnecting)
        syncControlsVisibility()
        // The outage message already says why.
        if !model.isServerUnavailable { model.show(.reconnecting) }
        reconnectAttempts = 0
        reconnectStartedAt = nowSeconds()
        // An outage is the reconnect path's: waits during it never count as
        // stalls, so a dropout does not teach the server a slow link.
        accounting.outageBegan(at: reconnectStartedAt ?? nowSeconds())
        syncHeadroomMeterWithAccounting()
        PlaybackLog.reconnectStarted(position: coordinator.sourcePosition())
        startReconnectTask(immediateFirstAttempt: false)
    }

    /// Retries the running reconnect cycle at once when the server is
    /// confirmed back, keeping its attempt budget and saved position.
    func retryReconnectNow() {
        guard reconnecting, reconnectTask != nil else { return }
        reconnectTask?.cancel()
        startReconnectTask(immediateFirstAttempt: true)
    }

    /// Starts the reconnect loop as the next generation, so a cancelled
    /// cycle's deferred cleanup leaves the replacement's state alone.
    func startReconnectTask(immediateFirstAttempt: Bool) {
        reconnectGeneration &+= 1
        let generation = reconnectGeneration
        reconnectTask = Task { [weak self] in
            await self?.runReconnectCycle(generation: generation, immediateFirstAttempt: immediateFirstAttempt)
        }
    }

    func runReconnectCycle(generation: UInt64, immediateFirstAttempt: Bool) async {
        defer {
            if reconnectGeneration == generation {
                reconnectTask = nil
                reconnecting = false
                accounting.outageEnded(at: nowSeconds())
            }
        }
        var first = immediateFirstAttempt
        while !Task.isCancelled {
            guard coordinator.currentPlan != nil else { return }
            let elapsed = nowSeconds() - (reconnectStartedAt ?? nowSeconds())
            guard !PlaybackRecoveryPolicy.reconnectBudgetExhausted(elapsedSeconds: elapsed) else {
                failConnectionLost()
                return
            }
            if first {
                first = false
                reconnectAttempts += 1
            } else {
                let delay = PlaybackRecoveryPolicy.backoffSeconds(attempt: reconnectAttempts)
                reconnectAttempts += 1
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
            }
            // One reconnect attempt: a no-op `track_change` at the saved
            // position keeps the current route eligible; a progressive remux
            // reopens with `seek_reanchor` (protocol §6.2).
            let result = await reconnectOnce()
            switch result {
            case .adopted:
                // The cycle ends; the adopted plan's first frame resumes UI.
                reconnecting = false
                coordinator.markReconnectAdopted()
                model.show(nil)
                return
            case .retry:
                continue
            case .stop:
                return
            }
        }
    }

    enum ReconnectOutcome {
        case adopted
        case retry
        case stop
    }

    func reconnectOnce() async -> ReconnectOutcome {
        guard let plan = coordinator.currentPlan, let attemptID = coordinator.attemptID else {
            return .stop
        }
        let position = pendingSeekSourcePosition ?? coordinator.sourcePosition()
        let operation: ReplanOperation = plan.delivery == .remuxProgressive ? .seekReanchor : .trackChange
        reportPlanSummary(for: plan)
        let request = ReplanRequest(
            installationID: installationID,
            sessionID: plan.sessionID,
            operation: operation,
            playbackAttemptID: attemptID,
            replanRequestID: UUID().uuidString,
            failedPlanID: plan.planID,
            planAttemptID: plan.planID,
            planAttemptKey: plan.planAttemptKey,
            attemptedPlanKeys: coordinator.attemptKeyHistory(),
            attemptCount: max(1, coordinator.attemptCount),
            qualityPreference: qualityPreference,
            positionSeconds: position,
            clientFeatures: clientFeatures,
            failure: nil,
            selectedTracks: reconnectTracks(for: plan),
            capabilities: capabilities,
            playbackContext: playbackContext)
        PlaybackLog.reconnectAttempt(reconnectAttempts, operation: operation, position: position)
        do {
            let decision = try await requestReplanDecision(request)
            return await handleReconnectDecision(decision)
        } catch is CancellationError {
            return .stop
        } catch PlaybackTransportError.dependencyUnavailable {
            failConnectionLost()
            return .stop
        } catch let error as PlaybackTransportError {
            return await handleReconnectError(error)
        } catch {
            return .retry
        }
    }

    /// The tracks a reconnect replan repeats: the plan's own audio and the
    /// current subtitle intent, so the reconnected plan matches what the
    /// viewer was watching (§6.2).
    func reconnectTracks(for plan: PlaybackPlan) -> SelectedTracksSelection {
        let audio = plan.selectedTracks.audio.map { TrackSelection(id: $0.id, index: $0.index) }
        let subtitle = plan.subtitle.mode == .off
            ? nil
            : plan.subtitle.inventory.first(where: { $0.trackID == plan.subtitle.trackID })
                .map { TrackSelection(id: $0.trackID, index: $0.combinedIndex) }
        return SelectedTracksSelection(audio: audio, subtitle: subtitle)
    }

    func handleReconnectDecision(_ decision: PlaybackDecision) async -> ReconnectOutcome {
        switch decision {
        case .playable(let newPlan):
            let wanted = model.wantsToPlay
            coordinator.adoptReplan(newPlan)
            await replaceLoadedPlan(newPlan, resumePlayback: wanted)
            return .adopted
        case .unavailable(let terminal):
            await handleTerminal(terminal, wasStart: false)
            return .stop
        }
    }

    func handleReconnectError(_ error: PlaybackTransportError) async -> ReconnectOutcome {
        switch coordinator.action(for: .transport(error)) {
        case .leave(let reason):
            await leave(reason: reason)
            return .stop
        case .startNewAttempt(let position):
            // The session is gone: a fresh attempt replaces the reconnect
            // cycle. Detach the cycle first so starting the attempt does not
            // cancel the task it is running in.
            reconnecting = false
            reconnectTask = nil
            await startNewAttempt(at: pendingSeekSourcePosition ?? position ?? coordinator.sourcePosition())
            return .stop
        case .reconnect, .ignore:
            return .retry
        case .recoverRoute, .gaveUp:
            return .stop
        default:
            return .retry
        }
    }

    func endReconnectCycleOnPlayback() {
        // The adopted plan began playing: the cycle's work is done.
        if reconnecting {
            reconnecting = false
            coordinator.markReconnectAdopted()
            model.show(nil)
        }
        accounting.outageEnded(at: nowSeconds())
    }
}
