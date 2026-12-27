//
//  PlayerOutputControls.swift
//  Astrid
//
//  What every kind of playback does with this Mac's output: the remembered
//  volume, and keeping the display awake while a picture moves.
//

import Foundation

/// Applies volume changes to the model, the engine and the remembered level.
@MainActor
struct PlayerVolumeControls {
    let model: PlayerModel
    let engine: PlaybackEngineRouter
    let store: PlayerVolumeStore

    /// Applies the remembered level before any media is loaded.
    func restore() {
        let saved = store.restored()
        model.update(volume: saved.volume, isMuted: saved.isMuted)
        engine.setVolume(model.effectiveVolume)
    }

    func set(_ volume: Double) {
        let clamped = min(max(volume, 0), 1)
        apply(volume: clamped, isMuted: clamped == 0 ? model.isMuted : false)
    }

    /// Mutes, or brings back the last level (full when it was zero).
    func toggleMute() {
        if model.effectiveVolume == 0 {
            apply(volume: model.volume == 0 ? 1 : model.volume, isMuted: false)
        } else {
            apply(volume: model.volume, isMuted: true)
        }
    }

    private func apply(volume: Double, isMuted: Bool) {
        model.update(volume: volume, isMuted: isMuted)
        engine.setVolume(model.effectiveVolume)
        store.save(volume: volume, isMuted: isMuted)
    }
}

/// Keeps the display, and the Mac, awake while video plays.
@MainActor
final class DisplaySleepAssertion {
    private var token: NSObjectProtocol?

    func hold() {
        guard token == nil else { return }
        token = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleDisplaySleepDisabled],
            reason: "Video is playing")
    }

    func release() {
        guard let token else { return }
        ProcessInfo.processInfo.endActivity(token)
        self.token = nil
    }
}
