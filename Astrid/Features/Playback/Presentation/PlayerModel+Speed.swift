//
//  PlayerModel+Speed.swift
//  Astrid
//

import Foundation

@MainActor
extension PlayerModel {
    /// The six rates the speed menu offers, slowest first.
    var speedChoices: [Double] { PlayerSpeedStore.supportedSpeeds }

    /// Whether a rate is the one currently in force.
    func isCurrentSpeed(_ rate: Double) -> Bool {
        abs(speed - rate) < 0.0001
    }

    /// The current speed written for the menu label, e.g. "1.25×".
    var speedLabel: String { PlayerSpeedStore.label(for: speed) }

    /// Sets the playback speed. The value is one of the offered rates; it is
    /// applied immediately and remembered for the next session.
    func setSpeed(_ newSpeed: Double) {
        let normalized = PlayerSpeedStore.normalize(newSpeed)
        speed = normalized
        onSpeedChange(normalized)
    }

    func update(speed: Double) {
        self.speed = PlayerSpeedStore.normalize(speed)
    }
}
