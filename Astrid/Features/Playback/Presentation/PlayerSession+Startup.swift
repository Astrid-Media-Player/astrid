import Foundation

/// A ready item, a decoded still and a running transport can all coexist
/// with a stationary clock. Only forward progress confirms startup.
nonisolated struct PlaybackStartup {
    enum Action { case wait, resume, recover }
    private var baseline: Double?
    private var bufferedSeconds = 0
    private var waitingSeconds = 0
    private var resumed = false

    mutating func observe(position: Double, hasFrame: Bool, playing: Bool) -> Bool {
        guard hasFrame, playing, position.isFinite else {
            baseline = nil
            return false
        }
        defer { baseline = position }
        guard let baseline else { return false }
        let delta = position - baseline
        return delta > 0.01 && delta < 2
    }

    /// Count only uninterrupted seconds with play intent. Give slow sources
    /// time to wake up. A full buffer with no movement needs earlier recovery.
    mutating func tick(wantsPlay: Bool, ahead: Double?) -> Action {
        guard wantsPlay else {
            waitingSeconds = 0
            bufferedSeconds = 0
            resumed = false
            return .wait
        }
        waitingSeconds += 1
        bufferedSeconds = (ahead ?? 0) >= 2 ? bufferedSeconds + 1 : 0
        if bufferedSeconds >= 12 || waitingSeconds >= 90 { return .recover }
        if bufferedSeconds >= 5 && !resumed {
            resumed = true
            return .resume
        }
        return .wait
    }
}

@MainActor
extension PlayerSession {
    func resetStartup() {
        startupTask?.cancel()
        startup = PlaybackStartup()
        seeking = false
        shownFirstFrame = false
        reportedFirstFrame = false
        model.startupFraction = nil
        model.update(hasVideo: false)
        model.update(bufferedAheadSeconds: nil)
        model.update(isPlaying: false)
    }

    func monitorStartup() {
        startupTask?.cancel()
        guard !finished, !model.hasVideo else { return }
        startupTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, !self.finished, !self.model.hasVideo,
                      self.coordinator.currentPlan != nil else { return }
                if self.reconnecting || self.replanTask != nil { continue }
                switch self.startup.tick(wantsPlay: self.model.wantsToPlay,
                                         ahead: self.model.bufferedAheadSeconds) {
                case .wait: continue
                case .resume:
                    self.engine.resumeBufferedStart()
                case .recover:
                    self.handleEngineFault(.failedToLoad, message: nil, beforeFirstFrame: true)
                    return
                }
            }
        }
    }

    func confirmStartup(at position: Double) {
        guard !model.hasVideo,
              startup.observe(position: position, hasFrame: shownFirstFrame || originalWatch?.isAudiobook == true,
                              playing: model.wantsToPlay && !seeking) else { return }
        startupTask?.cancel()
        coordinator.noteFirstFrame()
        model.startupFraction = nil
        model.update(hasVideo: true)
        model.update(isPlaying: true)
        model.update(stage: .playing)
        noteFirstFrame()
        reportFirstFrameIfNeeded()
        endReconnectCycleOnPlayback()
        acquireDisplaySleepAssertion()
        notePlaybackRunning()
        syncControlsVisibility()
    }
}
