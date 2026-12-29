//
//  PlayerSession+Outage.swift
//  Astrid
//
//  What a player does while the availability monitor reports the server down.
//

import Foundation

/// The session's view of a server outage.
struct PlaybackOutage {
    /// Asks the availability monitor to confirm a failure the player saw.
    var onServerUnreachable: (() -> Void)?
    var task: Task<Void, Never>?
    /// When the playback clock last moved, or had no reason to.
    var clockMovedAt: Double?
    var pollInterval: Duration = .seconds(1)
    /// How long the clock may stand still before the buffer counts as empty.
    var drainedAfterSeconds: Double = 2
}

@MainActor
extension PlayerSession {
    /// The monitor confirmed the server is down. Loaded video keeps playing.
    /// The reconnect cycle starts once the clock stops, because an engine can
    /// run dry without reporting it.
    func connectionLost() {
        guard !isOffline, !finished else { return }
        model.isServerUnavailable = true
        outage.clockMovedAt = nowSeconds()
        outage.task?.cancel()
        outage.task = Task { [weak self] in
            while let interval = self?.outage.pollInterval {
                do { try await Task.sleep(for: interval) } catch { return }
                guard let self, !self.finished, self.model.isServerUnavailable else { return }
                self.reconnectIfDrained()
            }
        }
    }

    func outageEnded() {
        model.isServerUnavailable = false
        outage.task?.cancel()
        outage.task = nil
    }

    /// Whether the playback clock has stopped. The engine reports a stall as
    /// soon as its reader loses the link, while loaded video still plays.
    var isClockStopped: Bool {
        guard let movedAt = outage.clockMovedAt else { return true }
        return nowSeconds() - movedAt >= outage.drainedAfterSeconds
    }

    private func reconnectIfDrained() {
        switch model.stage {
        case .failed, .ended: return
        default: break
        }
        guard model.wantsToPlay, model.hasVideo, coordinator.currentPlan != nil else {
            outage.clockMovedAt = nowSeconds()
            return
        }
        guard !reconnecting, replanTask == nil, isClockStopped else { return }
        startReconnectCycle()
    }

    /// The window shows source time, which is what the plan's timeline is
    /// anchored to (§5), so the scrubber does not drift by the plan's offset.
    func applyPosition(_ playerSeconds: Double) {
        let source = coordinator.sourcePosition() ?? playerSeconds
        if source != model.positionSeconds { noteClockMoved() }
        model.update(positionSeconds: source)
        nowPlaying.update(positionSeconds: model.bookOffset + source, isPlaying: model.isPlaying, rate: model.speed)
        notePlaybackTick(position: source, playing: model.isPlaying)
        updateSubtitleCue(at: source)
        evaluatePlayingNext(at: source)
        evaluateMarkers(at: source)
    }

    private func noteClockMoved() {
        outage.clockMovedAt = nowSeconds()
        // Moving video is not waiting, whatever the reader reported.
        if model.isServerUnavailable, model.stage == .rebuffering, model.wantsToPlay {
            model.update(stage: .playing)
            syncControlsVisibility()
        }
    }
}
