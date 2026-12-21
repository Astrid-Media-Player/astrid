//
//  PlayerSession+PlaybackState.swift
//  Astrid
//

import Foundation

@MainActor
extension PlayerSession {
    /// The source position a player tick corresponds to, or nil when there is
    /// no plan to anchor it to.
    func sourcePosition(forPlayerSeconds seconds: Double) -> Double? {
        guard let plan = coordinator.currentPlan else { return nil }
        return plan.timeline.sourcePosition(forPlayerPosition: seconds)
    }

    /// A tick is stale while it is still closer to where the seek started
    /// (`origin`) than to the requested `target`: the player is draining the
    /// old position. The moment it passes the midpoint the seek has landed and
    /// ticks are the truth again. The same rule the official macOS player uses
    /// (`PlayerViewModel.isStaleSeekTick`).
    nonisolated static func isStaleSeekTick(_ time: Double, origin: Double, target: Double) -> Bool {
        abs(time - origin) < abs(time - target)
    }

    /// Arms the stale-tick filter for a seek the viewer asked for, and sets a
    /// bounded timeout so a seek that never reports anything cannot leave the
    /// filter up forever.
    func armSeekFilter(origin: Double, target: Double) {
        seekFilter = (origin, target)
        seekFilterTask?.cancel()
        seekFilterTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.clearSeekFilter()
            if self?.seeking == true {
                self?.seeking = false
                if self?.model.wantsToPlay == true, self?.model.isPlaying == true {
                    self?.model.update(stage: .playing)
                }
            }
        }
    }

    func clearSeekFilter() {
        seekFilter = nil
        seekFilterTask?.cancel()
        seekFilterTask = nil
    }

    // MARK: - Volume

    /// Loads the remembered volume and mute state and applies it to the engine
    /// before any media is loaded, so the first playback is already at the
    /// viewer's level.
    func restoreVolume() {
        let saved = volumeStore.restored()
        model.update(volume: saved.volume, isMuted: saved.isMuted)
        engine.setVolume(model.effectiveVolume)
    }

    /// The viewer changed the volume. It takes effect on the active engine
    /// immediately and is remembered for the next launch.
    func setVolume(_ volume: Double) {
        let clamped = min(max(volume, 0), 1)
        let muted = clamped == 0 ? model.isMuted : false
        model.update(volume: clamped, isMuted: muted)
        engine.setVolume(model.effectiveVolume)
        volumeStore.save(volume: clamped, isMuted: muted)
    }

    /// Mutes, or brings back the last level (full when it was zero).
    func toggleMute() {
        if model.effectiveVolume == 0 {
            let restored = model.volume == 0 ? 1 : model.volume
            model.update(volume: restored, isMuted: false)
        } else {
            model.update(volume: model.volume, isMuted: true)
        }
        engine.setVolume(model.effectiveVolume)
        volumeStore.save(volume: model.volume, isMuted: model.isMuted)
    }

    /// Keeps the chrome's "playing" state in step with the stage: the controls
    /// may hide only while playback is actually running.
    func syncControlsVisibility() {
        let running: Bool
        switch model.stage {
        case .playing, .seeking, .buffering, .rebuffering, .reconnecting, .recovering, .preparing, .ready:
            running = model.wantsToPlay
        default:
            running = false
        }
        model.update(controlsPlaying: running)
    }
}
