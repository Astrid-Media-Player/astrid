//
//  PlayerSpeedStore.swift
//  Astrid
//

import Foundation

/// The viewer's playback speed, remembered across app launches.
///
/// Speed is the player's own rate, chosen from a fixed set and applied to
/// whichever engine plays (AetherEngine's `setRate` or AVPlayer's `rate`), as
/// the viewer's volume is. The level is restored when the app launches and
/// whenever a new playback session or route starts, exactly like volume.
nonisolated struct PlayerSpeedStore: Equatable, Sendable {
    /// The six rates the speed menu offers, slowest first. 1.0 is normal.
    static let supportedSpeeds: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
    static let defaultSpeed: Double = 1.0
    static let minSpeed: Double = 0.5
    static let maxSpeed: Double = 2.0

    static let speedKey = "player.speed"

    let defaults: UserDefaults

    private let key: String

    init(defaults: UserDefaults = .standard, audiobook: Bool = false) {
        key = audiobook ? "player.audiobook.speed" : Self.speedKey
        self.defaults = defaults
    }

    /// The saved speed, snapped to the nearest offered rate, or 1.0 on a first
    /// launch.
    var speed: Double {
        guard defaults.object(forKey: key) != nil else { return Self.defaultSpeed }
        return Self.normalize(defaults.double(forKey: key))
    }

    func save(speed: Double) {
        defaults.set(Self.normalize(speed), forKey: key)
    }

    /// The speed a player starts with, applied to the engine before any media
    /// is loaded.
    func restored() -> Double { speed }

    /// Clamps a raw value to the supported range and snaps it to the nearest
    /// offered rate, so a value the menu never wrote cannot leave no rate
    /// marked.
    static func normalize(_ value: Double) -> Double {
        guard value.isFinite else { return defaultSpeed }
        let clamped = min(max(value, minSpeed), maxSpeed)
        return supportedSpeeds.min(by: { abs($0 - clamped) < abs($1 - clamped) }) ?? defaultSpeed
    }

    /// A "1.25×" style label for a rate; a whole number reads "1×" or "2×".
    static func label(for speed: Double) -> String {
        String(format: "%g×", speed)
    }
}
