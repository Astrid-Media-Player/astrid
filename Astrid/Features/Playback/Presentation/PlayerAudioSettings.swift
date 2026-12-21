//
//  PlayerAudioSettings.swift
//  Astrid
//
//  Mac-local audio preferences for the player, remembered across app launches.
//  Unlike the profile settings these do not roam: they describe this Mac's own
//  playback behaviour, so they are `UserDefaults`-backed value types following
//  the `PlayerVolumeStore` / `PlayerSubtitleStore` pattern.
//

import Foundation

// MARK: - Downmix to stereo

/// Whether multichannel audio should be downmixed to stereo on this Mac.
///
/// Aether can mix Matroska audio locally. Other routes request stereo
/// from the server by declaring a two-channel delivery ceiling.
/// Changing it requires a fresh start/replan: it is read when a playback plan's
/// capabilities are built, not mid-stream.
nonisolated struct PlayerDownmixStore: Equatable, Sendable {
    static let key = "player.downmixToStereo"
    static let defaultEnabled = false

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var enabled: Bool {
        guard defaults.object(forKey: Self.key) != nil else { return Self.defaultEnabled }
        return defaults.bool(forKey: Self.key)
    }

    func save(enabled: Bool) {
        defaults.set(enabled, forKey: Self.key)
    }
}

// MARK: - Audio source filter

/// Whether commentary and audio-description tracks are hidden from the player's
/// audio menu. A presentation preference: it filters which tracks are listed,
/// never which track actually plays.
nonisolated struct PlayerAudioSourceFilterStore: Equatable, Sendable {
    static let key = "player.audioSourceFilter"
    static let defaultEnabled = false

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var enabled: Bool {
        guard defaults.object(forKey: Self.key) != nil else { return Self.defaultEnabled }
        return defaults.bool(forKey: Self.key)
    }

    func save(enabled: Bool) {
        defaults.set(enabled, forKey: Self.key)
    }
}
