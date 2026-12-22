//
//  EpisodeSpoilers.swift
//  Astrid
//
//  The acting profile's episode-spoiler settings (`catalog.hide_unwatched_episode_images`
//  and `catalog.hide_unwatched_episode_overviews`) and the shared rule for when
//  they apply. The server leaves episode payloads untouched so cached catalogue
//  data stays shared across profiles; clients apply the rule themselves.
//

import Foundation

nonisolated struct EpisodeSpoilerSettings: Equatable, Sendable {
    static let imagesKey = "catalog.hide_unwatched_episode_images"
    static let overviewsKey = "catalog.hide_unwatched_episode_overviews"
    static let keys: Set<String> = [imagesKey, overviewsKey]

    let hideImages: Bool
    let hideOverviews: Bool

    static let off = EpisodeSpoilerSettings()

    init(hideImages: Bool = false, hideOverviews: Bool = false) {
        self.hideImages = hideImages
        self.hideOverviews = hideOverviews
    }

    init(effective: EffectiveSettings) {
        func flag(_ key: String) -> Bool {
            effective.items.first { $0.key == key }?.value?.boolValue() == true
        }
        hideImages = flag(Self.imagesKey)
        hideOverviews = flag(Self.overviewsKey)
    }

    /// An episode counts as unwatched while it is neither played nor in progress.
    /// Missing watch state counts as unwatched so a payload without it can never
    /// reveal a spoiler.
    static func isUnwatched(
        played: Bool?,
        isInProgress: Bool? = nil,
        positionSeconds: Double? = nil
    ) -> Bool {
        if played == true || isInProgress == true { return false }
        return (positionSeconds ?? 0) <= 0
    }

    /// Whether an episode still should be blurred. Older payloads leave the
    /// provenance unknown; protect them conservatively. Only `false` (series or
    /// season artwork) stays visible.
    func hidesImage(unwatched: Bool, isEpisodeStill: Bool?) -> Bool {
        hideImages && unwatched && isEpisodeStill != false
    }

    func hidesOverview(unwatched: Bool) -> Bool {
        hideOverviews && unwatched
    }
}

extension EffectiveSettings {
    var episodeSpoilers: EpisodeSpoilerSettings {
        EpisodeSpoilerSettings(effective: self)
    }
}
