//
//  PlayerSession+Speed.swift
//  Astrid
//

import Foundation

@MainActor
extension PlayerSession {
    // MARK: - Speed

    /// Loads the remembered playback speed and applies it to the engine before
    /// any media is loaded, so the first playback is already at the viewer's
    /// speed.
    func restoreSpeed() {
        let saved = speedStore.speed
        model.update(speed: saved)
        coordinator.setRate(Float(saved))
        engine.setRate(Float(saved))
    }

    /// The viewer changed the speed. It takes effect on the active engine
    /// immediately, is recorded by the coordinator so the next plan load keeps
    /// it, and is remembered for the next launch.
    func setSpeed(_ speed: Double) {
        let normalized = PlayerSpeedStore.normalize(speed)
        model.update(speed: normalized)
        coordinator.setRate(Float(normalized))
        engine.setRate(Float(normalized))
        speedStore.save(speed: normalized)
    }
}
