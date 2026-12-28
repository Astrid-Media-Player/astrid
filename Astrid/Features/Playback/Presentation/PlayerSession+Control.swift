import Foundation

extension PlayerSession {
    func connectControl() {
        controlTask?.cancel()
        controlReconnecting = false
        guard let client = transport as? PlaybackAPIClient, let sessionID = coordinator.currentPlan?.sessionID else { return }
        controlTask = Task { [weak self, installationID] in
            await PlaybackControl.run(client: client, sessionID: sessionID, installationID: installationID,
                onState: { [weak self] state in
                    guard !Task.isCancelled, let self, coordinator.currentPlan?.sessionID == sessionID else { return }
                    switch state {
                    case .connected: controlReconnecting = false
                    case .reconnecting: controlReconnecting = true
                    case .ended(let reason): await leave(reason: reason)
                    }
                }, handle: { [weak self] frame in
                    await self?.handleControl(frame) ?? false
                })
            guard !Task.isCancelled, self?.coordinator.currentPlan?.sessionID == sessionID else { return }
            self?.controlReconnecting = false
        }
    }

    func handleControl(_ frame: PlaybackControl.Frame) async -> Bool {
        guard !finished, !Task.isCancelled, let plan = coordinator.currentPlan, plan.sessionID == frame.session_id else { return false }
        switch (frame.type, frame.name) {
        case ("event", "subtitle_timing_changed"):
            // A corrected sidecar has the same URL. A missing track on the
            // event still invalidates the currently cached document.
            guard frame.payload?.file_id == plan.effectiveMediaFileID,
                  overlaySubtitleActive, let track = model.selectedSubtitle else { return false }
            clearSubtitleArtifact()
            applySubtitleLocally(track, plan: plan)
        case ("command", "plan_invalidated"):
            return await replaceInvalidatedPlan(frame)
        case ("command", _):
            return await handleRemoteCommand(frame)
        default: return false
        }
        return true
    }

    private func handleRemoteCommand(_ frame: PlaybackControl.Frame) async -> Bool {
        if frame.endsSession {
            // Let the socket send its final result even though finish cancels session tasks.
            controlTask = nil
            await leave(reason: .administrator, serverReason: frame.reason)
            return true
        }
        switch frame.name {
        case "pause":
            if model.wantsToPlay { pause() }
        case "unpause":
            if !model.wantsToPlay { model.onPlay() }
        case "play_pause":
            toggle()
        default:
            guard let notice = PlayerServerNotice(frame: frame), let onServerNotice else { return false }
            onServerNotice(notice)
        }
        return true
    }

    private func replaceInvalidatedPlan(_ frame: PlaybackControl.Frame) async -> Bool {
        guard let id = frame.payload?.plan_id, !id.isEmpty else { return false }
        await replanTask?.value
        guard !Task.isCancelled, let current = coordinator.currentPlan,
              current.sessionID == frame.session_id else { return false }
        guard current.planID == id else { return true }
        guard coordinator.attemptCount < PlaybackRecoveryPolicy.maximumAttemptCount else { return false }
        coordinator.excludeCurrentPlan()
        requestReplan(operation: .failureRecovery, failure: PlaybackFailureReport(
            classification: "load_failed", message: nil, decoderName: nil))
        await replanTask?.value
        guard !Task.isCancelled, let replacement = coordinator.currentPlan,
              replacement.sessionID == frame.session_id, replacement.planID != id,
              replacement.planAttemptKey != current.planAttemptKey else { return false }
        if case .failed = model.stage { return false }
        return model.stage != .ended
    }
}
