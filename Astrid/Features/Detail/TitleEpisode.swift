//
//  TitleEpisode.swift
//  Astrid
//

import Foundation

/// One episode as the title page needs it: its place in the series, its own
/// playback state, and whether it has been played.
///
/// The series page reads episodes a season at a time, so this is the smallest
/// thing that can answer "has the whole series been watched" and feed the
/// shared `PlaybackResolver` for the series Play button.
nonisolated struct TitleEpisode: Equatable, Sendable {
    let id: String
    let seasonNumber: Int
    let episodeNumber: Int
    /// The last episode number this row's video plays (a multi-episode file).
    let episodeNumberEnd: Int?
    let isPlayed: Bool
    let hasReadableFile: Bool
    let isInProgress: Bool
    let positionSeconds: Double?
    let durationSeconds: Double?
    let seasonID: String
    /// When the profile last played this episode, when known (from the
    /// profile's progress list). Ranks several incomplete episodes.
    var lastActivity: Date?

    init(
        id: String = "",
        seasonNumber: Int,
        episodeNumber: Int,
        episodeNumberEnd: Int? = nil,
        isPlayed: Bool,
        isInProgress: Bool = false,
        hasReadableFile: Bool = true,
        positionSeconds: Double? = nil,
        durationSeconds: Double? = nil,
        seasonID: String,
        lastActivity: Date? = nil
    ) {
        self.id = id
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.episodeNumberEnd = episodeNumberEnd
        self.isPlayed = isPlayed
        self.hasReadableFile = hasReadableFile
        self.isInProgress = isInProgress
        self.positionSeconds = positionSeconds
        self.durationSeconds = durationSeconds
        self.seasonID = seasonID
        self.lastActivity = lastActivity
    }

    /// What the shared resolver needs from this episode.
    var candidate: PlaybackEpisodeCandidate {
        PlaybackEpisodeCandidate(
            id: id,
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber,
            episodeNumberEnd: episodeNumberEnd,
            isPlayed: isPlayed,
            hasReadableFile: hasReadableFile,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds,
            lastActivity: lastActivity)
    }
}

/// The viewer's own flags for an item, from `CatalogItemUserState`.
nonisolated struct ViewerFlags: Equatable, Sendable {
    var played: Bool
    var isFavorite: Bool
    var inWatchlist: Bool
    /// The profile asked not to be recommended this film or series.
    var isNotInterested = false

    init(played: Bool = false, isFavorite: Bool = false, inWatchlist: Bool = false) {
        self.played = played
        self.isFavorite = isFavorite
        self.inWatchlist = inWatchlist
    }
}

extension ViewerFlags: Decodable {
    private enum CodingKeys: String, CodingKey {
        case played
        case isFavorite = "is_favorite"
        case inWatchlist = "in_watchlist"
        case isNotInterested = "not_interested"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        played = try container.decodeIfPresent(Bool.self, forKey: .played) ?? false
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        isNotInterested = try container.decodeIfPresent(Bool.self, forKey: .isNotInterested) ?? false
        inWatchlist = try container.decodeIfPresent(Bool.self, forKey: .inWatchlist) ?? false
    }
}

/// `WatchRollup.played` for a season: whether every episode the viewer can see
/// in it has been played. `unplayed_count` is the server's own count, so the
/// rollup answers for a season without reading its episodes.
nonisolated struct SeasonWatchState: Equatable, Sendable {
    let played: Bool
}

extension SeasonWatchState: Decodable {
    private enum CodingKeys: String, CodingKey {
        case played
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        played = try container.decodeIfPresent(Bool.self, forKey: .played) ?? false
    }
}
