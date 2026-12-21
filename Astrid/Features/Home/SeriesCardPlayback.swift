//
//  SeriesCardPlayback.swift
//  Astrid
//

import Foundation

/// What a series card's Play disc does: the same resolution the series' title
/// page's primary Play uses, computed from the series' own facts.
///
/// A series has no file of its own, so its card cannot play the series id the
/// way a movie card plays its movie. Instead the card reads the series' watched
/// flag, seasons and episodes and asks the shared `PlaybackResolver` what Play
/// means for it: resume an incomplete episode, continue with the next unwatched
/// one, or start from episode 1 when the series is watched or fully completed.
/// The rule itself lives only in `PlaybackResolver`; this type gathers its
/// inputs from the documented reads.
nonisolated struct SeriesCardPlayback: Sendable {
    /// The series the card names.
    let seriesID: String
    /// Whether the series is marked watched at the series level: the same
    /// `isSeriesWatched` rule the title page uses, so a card and its page can
    /// never disagree.
    let seriesWatched: Bool
    /// The series' seasons and every episode the profile can see, with each
    /// episode's own state.
    let seasons: [SeasonSummary]
    let episodesBySeason: [Int: [EpisodeSummary]]
    /// The profile's incomplete-episode recency, so several incomplete episodes
    /// resume the most recently active one.
    let activity: PlaybackActivity

    /// The series' title-page reads: `getCatalogItem` for the watched flag,
    /// `listSeriesSeasons` and `listSeasonEpisodes` for the episodes, and
    /// `listProgress` for the activity recency.
    init(
        seriesID: String,
        detail: TitleDetail,
        seasons: [SeasonSummary],
        episodesBySeason: [Int: [EpisodeSummary]],
        activity: PlaybackActivity = .unknown
    ) {
        self.seriesID = seriesID
        // The watched flag comes from the same `TitleDetail` rule the page
        // uses; the episodes are the card's own reads, folded into the value.
        var series = detail
        if series.episodes.isEmpty {
            series.episodes = seasons.flatMap { season in
                (episodesBySeason[season.seasonNumber] ?? []).map { episode in
                    episode.titleEpisode(
                        seasonID: season.id, lastActivity: activity.lastActivity(for: episode.id))
                }
            }
        }
        seriesWatched = series.isSeries && series.isSeriesWatched
        self.seasons = seasons
        self.episodesBySeason = episodesBySeason
        self.activity = activity
    }

    /// What Play does for this series, by the shared resolver.
    var resolution: PlaybackResolution {
        PlaybackResolver.resolve(
            selected: .series(itemID: seriesID),
            episodes: episodes.map {
                $0.candidate(lastActivity: activity.lastActivity(for: $0.id))
            },
            seasons: seasons.map(\.candidate),
            seriesWatched: seriesWatched)
    }

    /// Every episode the profile can see, in season order.
    private var episodes: [EpisodeSummary] {
        seasons.flatMap { episodesBySeason[$0.seasonNumber] ?? [] }
    }
}

extension SeriesCardPlayback {
    /// Builds the series' playback resolution from the documented reads: the
    /// series itself, its seasons, each season's episodes, and the profile's
    /// incomplete-activity recency.
    ///
    /// Any read that fails leaves the card without a play plan rather than
    /// guessing at the series' state; the title page still opens and can
    /// resolve its Play once its own reads succeed.
    static func load(
        seriesID: String,
        client: any TitlePageClient,
        scope: ProfileScope
    ) async -> PlaybackResolution? {
        do {
            let detail = try await client.item(
                itemID: seriesID, scope, posterWidth: nil, backdropWidth: nil)
            guard detail.isSeries else { return nil }
            let seasons = try await client.seasons(seriesID: seriesID, scope)
            async let activityRead = try? client.incompleteActivity(scope: scope)
            var bySeason: [Int: [EpisodeSummary]] = [:]
            for season in seasons {
                if let list = try? await client.episodes(
                    seriesID: seriesID, season: season.seasonNumber, scope
                ) {
                    bySeason[season.seasonNumber] = list
                }
            }
            let activity = (await activityRead) ?? .unknown
            return SeriesCardPlayback(
                seriesID: seriesID, detail: detail, seasons: seasons,
                episodesBySeason: bySeason, activity: activity).resolution
        } catch {
            return nil
        }
    }
}
