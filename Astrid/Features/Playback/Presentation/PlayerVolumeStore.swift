//
//  PlayerVolumeStore.swift
//  Astrid
//

import Foundation

/// The viewer's player volume and mute state, remembered across app launches.
///
/// The player's own gain sits under the system volume, as in the official Silo
/// client: the level the viewer sets here is applied to whichever engine plays
/// (AetherEngine's `volume` or AVPlayer's `volume`), and restored when the app
/// launches and whenever a new playback session or route starts.
nonisolated struct PlayerVolumeStore: Equatable, Sendable {
    /// The level before mute was chosen, as the official client remembers: a
    /// first launch starts at full volume, unmuted.
    static let defaultVolume: Double = 1.0

    static let volumeKey = "player.volume"
    static let mutedKey = "player.muted"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The saved volume, clamped to 0...1, or full volume on a first launch.
    var volume: Double {
        guard defaults.object(forKey: Self.volumeKey) != nil else { return Self.defaultVolume }
        return min(max(defaults.double(forKey: Self.volumeKey), 0), 1)
    }

    var isMuted: Bool {
        defaults.bool(forKey: Self.mutedKey)
    }

    /// What is heard right now: zero while muted.
    var effectiveVolume: Float {
        Float(isMuted ? 0 : volume)
    }

    func save(volume: Double, isMuted: Bool) {
        defaults.set(min(max(volume, 0), 1), forKey: Self.volumeKey)
        defaults.set(isMuted, forKey: Self.mutedKey)
    }

    /// The state a player starts with, applied to the engine before any media
    /// is loaded.
    func restored() -> (volume: Double, isMuted: Bool) {
        (volume, isMuted)
    }

    /// The effective gain for a volume/mute pair.
    static func effectiveVolume(volume: Double, isMuted: Bool) -> Float {
        Float(isMuted ? 0 : min(max(volume, 0), 1))
    }
}
