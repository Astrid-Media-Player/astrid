//
//  PlayerSubtitleStore.swift
//  Astrid
//

import Foundation

/// The viewer's subtitle appearance — text size and opacity — remembered across
/// app launches.
///
/// These apply to the sidecar/converted subtitle overlay the app draws itself
/// (`SubtitleOverlay`): the cue's point size and whole-cue opacity. They follow
/// the `PlayerVolumeStore` pattern — a `UserDefaults`-backed value type with
/// clamped bounds — and default to the current 28 pt full-opacity look on first
/// launch. Native-rendered subtitles (HLS renditions, embedded text) are drawn
/// by AVPlayer, whose legibility is the system's own caption setting, not these.
nonisolated struct PlayerSubtitleStore: Equatable, Sendable {
    /// The overlay's current size, matching the previous fixed look.
    static let defaultSize: Double = 28
    /// Full opacity: the cue shows exactly as it did before.
    static let defaultOpacity: Double = 1.0

    static let sizeKey = "player.subtitle.size"
    static let opacityKey = "player.subtitle.opacity"

    /// The point size a cue may be set to: legible at the low end, not absurd
    /// at the high end.
    static let sizeRange: ClosedRange<Double> = 16...56
    /// Opacity is a 0...1 fraction.
    static let opacityRange: ClosedRange<Double> = 0...1

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The saved size in points, clamped, or 28 on a first launch.
    var size: Double {
        guard defaults.object(forKey: Self.sizeKey) != nil else { return Self.defaultSize }
        return Self.clampSize(defaults.double(forKey: Self.sizeKey))
    }

    /// The saved opacity, clamped to 0...1, or fully opaque on a first launch.
    var opacity: Double {
        guard defaults.object(forKey: Self.opacityKey) != nil else { return Self.defaultOpacity }
        return Self.clampOpacity(defaults.double(forKey: Self.opacityKey))
    }

    func save(size: Double, opacity: Double) {
        defaults.set(Self.clampSize(size), forKey: Self.sizeKey)
        defaults.set(Self.clampOpacity(opacity), forKey: Self.opacityKey)
    }

    /// The state an overlay starts with.
    func restored() -> (size: Double, opacity: Double) {
        (size, opacity)
    }

    static func clampSize(_ value: Double) -> Double {
        min(max(value, sizeRange.lowerBound), sizeRange.upperBound)
    }

    static func clampOpacity(_ value: Double) -> Double {
        min(max(value, opacityRange.lowerBound), opacityRange.upperBound)
    }
}
