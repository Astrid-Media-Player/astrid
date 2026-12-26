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
        // A channel runs at its own pace: faster would run past what is on air.
        let saved = originalRequest?.isBroadcast == true ? PlayerSpeedStore.defaultSpeed : speedStore.speed
        model.update(speed: saved)
        coordinator.setRate(Float(saved))
        engine.setRate(Float(saved))
    }

    /// The viewer changed the speed. It takes effect on the active engine
    /// immediately, is recorded by the coordinator so the next plan load keeps
    /// it, and is remembered for the next launch.
    func setSpeed(_ speed: Double) {
        guard originalRequest?.isBroadcast != true else { return }
        let normalized = PlayerSpeedStore.normalize(speed)
        model.update(speed: normalized)
        coordinator.setRate(Float(normalized))
        engine.setRate(Float(normalized))
        speedStore.save(speed: normalized)
    }
}
