//
//  PlayerModel+Volume.swift
//  Astrid
//

import Foundation

@MainActor
extension PlayerModel {
    /// What is heard right now: zero while muted.
    var audibleVolume: Double { isMuted ? 0 : volume }

    /// What the engine's output gain should be: zero while muted.
    var effectiveVolume: Float {
        PlayerVolumeStore.effectiveVolume(volume: volume, isMuted: isMuted)
    }

    /// A symbol-aware level for the speaker icon: zero when muted, the volume
    /// otherwise. `speaker.wave.3.fill` with `variableValue` fills only the
    /// waves the level reaches, so low volume reads low and mute reads none.
    var volumeIconLevel: Double { audibleVolume }

    /// Sets the player volume. A nonzero level also unmutes, as in the
    /// official macOS client: moving the slider is a request to hear it.
    func setVolume(_ newValue: Double) {
        let clamped = min(max(newValue, 0), 1)
        volume = clamped
        if clamped > 0, isMuted { isMuted = false }
        onVolumeChange(clamped)
    }

    /// Mutes, or brings back the last level (full when it was zero).
    func toggleMute() {
        onToggleMute()
    }

    /// Moves the volume by `step` from what is heard; a step up unmutes.
    func stepVolume(by step: Double) {
        let next = min(max(audibleVolume + step, 0), 1)
        if next == audibleVolume, next > 0 { return }
        setVolume(next)
    }

    func update(volume: Double, isMuted: Bool) {
        self.volume = min(max(volume, 0), 1)
        self.isMuted = isMuted
    }

    func update(controlsPlaying playing: Bool) {
        controls.setPlaying(playing)
    }
}
