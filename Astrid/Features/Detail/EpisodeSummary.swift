//
//  EpisodeSummary.swift
//  Astrid
//

import Foundation

/// One episode of a season, from `listSeasonEpisodes`.
///
/// Only what an episode row shows is kept. `runtime` and the numbering are
/// required by the contract, so they are the row's spine; everything else is
/// shown when the server sends it.
nonisolated struct EpisodeSummary: Identifiable, Equatable, Sendable {
    let id: String
    let seasonNumber: Int
    /// The first episode number this row plays.
    let episodeNumber: Int
    /// The last episode number, when one video holds several episodes. Absent
    /// otherwise.
    let episodeNumberEnd: Int?
    let title: String
    let overview: String
    /// Minutes.
    let runtimeMinutes: Int
    /// `YYYY-MM-DD`, as the contract sends dates.
    let airDate: String
    /// Presigned episode still, short-lived.
    let stillURL: URL?
    let hasReadableFile: Bool
    /// The viewer's state for this episode.
    var progress: EpisodeProgress?
    /// The series this episode belongs to, when the read supplies it. The
    /// episode list knows only the series it was asked about, so the caller
    /// fills this in from the page it is on.
    var seriesTitle: String = ""
    /// Whether `stillURL` is the episode's own still. Absent when provenance is
    /// unavailable; `false` when series artwork is used as a fallback.
    var stillIsEpisodeStill: Bool?
    /// Resolution heights of this episode's readable files, when the listing
    /// reported resolutions. Used to aggregate batch download quality limits.
    var readableFileHeights: [Int] = []

    /// How the episode is numbered: `S1 E2`, or `S1 E2–E3` for a row that plays
    /// more than one.
    var numbering: String {
        guard let end = episodeNumberEnd, end > episodeNumber else {
            return "S\(seasonNumber) E\(episodeNumber)"
        }
        return "S\(seasonNumber) E\(episodeNumber)–E\(end)"
    }

    var runtimeLabel: String {
        guard runtimeMinutes >= 60 else {
            return L10n.string("{minutes} min", arguments: ["minutes": runtimeMinutes.formatted()])
        }
        let hours = (runtimeMinutes / 60).formatted()
        let minutes = runtimeMinutes % 60
        if minutes == 0 {
            return L10n.string("{hours}h", arguments: ["hours": hours])
        }
        return L10n.string("{hours}h {minutes}m", arguments: ["hours": hours, "minutes": minutes.formatted()])
    }

    /// Whether the episode has been played to the end (`user_data.played`).
    var isPlayed: Bool { progress?.played ?? false }

    /// The same row with a replaced viewer state, for a local watched change
    /// while the server write lands.
    func replacingProgress(_ progress: EpisodeProgress?) -> EpisodeSummary {
        var episode = self
        episode.progress = progress
        return episode
    }

    /// Bulk Mark Watched completes first viewings and leaves rewatches alone.
    func applyingContainerWatched(_ watched: Bool) -> EpisodeSummary {
        if watched, isPlayed { return self }
        return replacingProgress(EpisodeProgress(
            played: watched, isInProgress: false, positionSeconds: nil,
            durationSeconds: progress?.durationSeconds))
    }

    /// What the shared resolver needs from this episode.
    ///
    /// - Parameter lastActivity: when the profile last played it, from the
    ///   profile's progress list, when that list was read.
    func candidate(lastActivity: Date? = nil) -> PlaybackEpisodeCandidate {
        PlaybackEpisodeCandidate(
            id: id,
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber,
            episodeNumberEnd: episodeNumberEnd,
            isPlayed: isPlayed,
            hasReadableFile: hasReadableFile,
            positionSeconds: progress?.positionSeconds,
            durationSeconds: progress?.durationSeconds,
            lastActivity: lastActivity)
    }

    /// The compact form the title page keeps for series-wide decisions.
    func titleEpisode(seasonID: String, lastActivity: Date? = nil) -> TitleEpisode {
        TitleEpisode(
            id: id,
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber,
            episodeNumberEnd: episodeNumberEnd,
            isPlayed: isPlayed,
            isInProgress: progress?.isInProgress ?? false,
            hasReadableFile: hasReadableFile,
            positionSeconds: progress?.positionSeconds,
            durationSeconds: progress?.durationSeconds,
            seasonID: seasonID,
            lastActivity: lastActivity)
    }
}

/// The parts of `WatchRollup` an episode row shows.
///
/// `position_seconds` is the resume point and `duration_seconds` its length, so
/// the row can draw progress without asking for the item again.
nonisolated struct EpisodeProgress: Equatable, Sendable {
    let played: Bool
    let isInProgress: Bool
    let positionSeconds: Double?
    let durationSeconds: Double?

    /// Fraction watched, strictly between 0 and 1, when the server sent both a
    /// position and a length. A completed episode shows no partial bar: it is
    /// finished; a fully-watched position (fraction 1) is not partial progress.
    /// The same rule as `CatalogCard.progress` and the poster's `detailProgress`.
    var fraction: Double? {
        guard !played, let positionSeconds, let durationSeconds,
              positionSeconds > 0, durationSeconds > 0 else { return nil }
        let fraction = positionSeconds / durationSeconds
        guard fraction < 1 else { return nil }
        return fraction
    }

    /// A previous completion can coexist with a new resume point.
    var resumePosition: Double? {
        PlaybackResumePoint.position(positionSeconds, duration: durationSeconds)
    }

    var isUnfinished: Bool { resumePosition != nil }
}

extension EpisodeSummary: Decodable {
    private struct EpisodeFile: Decodable {
        let unreadable: Bool?
        let resolution: String?
    }

    private enum CodingKeys: String, CodingKey {
        case id = "content_id"
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
        case episodeNumberEnd = "episode_number_end"
        case title
        case overview
        case runtimeMinutes = "runtime"
        case airDate = "air_date"
        case stillURL = "still_url"
        case stillIsEpisodeStill = "still_is_episode_still"
        case files
        case progress = "user_data"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        seasonNumber = try container.decodeIfPresent(Int.self, forKey: .seasonNumber) ?? 0
        episodeNumber = try container.decodeIfPresent(Int.self, forKey: .episodeNumber) ?? 0
        episodeNumberEnd = try container.decodeIfPresent(Int.self, forKey: .episodeNumberEnd)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        overview = try container.decodeIfPresent(String.self, forKey: .overview) ?? ""
        runtimeMinutes = try container.decodeIfPresent(Int.self, forKey: .runtimeMinutes) ?? 0
        airDate = try container.decodeIfPresent(String.self, forKey: .airDate) ?? ""
        stillURL = ArtworkURLResolver.safeReferenceURL(
            try container.decodeIfPresent(String.self, forKey: .stillURL))
        stillIsEpisodeStill = try container.decodeIfPresent(Bool.self, forKey: .stillIsEpisodeStill)
        // Silo omits files when the viewer has no accessible version.
        let files = try container.decodeIfPresent([EpisodeFile].self, forKey: .files)
        hasReadableFile = files?.contains { $0.unreadable != true } == true
        readableFileHeights = (files ?? []).filter { $0.unreadable != true }.compactMap {
            DownloadPolicy.resolutionHeight($0.resolution)
        }
        progress = try container.decodeIfPresent(EpisodeProgress.self, forKey: .progress)
    }
}

extension EpisodeProgress: Decodable {
    private enum CodingKeys: String, CodingKey {
        case played
        case isInProgress = "is_in_progress"
        case positionSeconds = "position_seconds"
        case durationSeconds = "duration_seconds"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        played = try container.decodeIfPresent(Bool.self, forKey: .played) ?? false
        isInProgress = try container.decodeIfPresent(Bool.self, forKey: .isInProgress) ?? false
        positionSeconds = try container.decodeIfPresent(Double.self, forKey: .positionSeconds)
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
    }
}

/// The `listSeasonEpisodes` envelope.
nonisolated struct EpisodeList: Decodable, Sendable {
    let items: [EpisodeSummary]

    private enum CodingKeys: String, CodingKey {
        case items
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([EpisodeSummary].self, forKey: .items) ?? []
    }
}
