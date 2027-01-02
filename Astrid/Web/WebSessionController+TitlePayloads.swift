//
//  WebSessionController+TitlePayloads.swift
//  Astrid
//
//  Title and season detail payload builders. Artwork URLs are resolved against
//  the acting server (including its reverse-proxy path prefix) before crossing
//  the bridge.
//

import Foundation

extension WebSessionController {
    static func titleDetail(
        _ detail: TitleDetail, model: TitleDetailModel, baseURL: URL? = nil
    ) -> WebTitleDetailPayload {
        var playItemID: String?
        var playLabel: String?
        var seriesResume: WebSeriesResume?
        var playUnavailableReason: String?
        switch model.playResolution {
        case .play(let selection):
            playItemID = selection.targetEpisodeID
            playLabel = selection.label.title
            seriesResume = detail.isSeries ? WebSeriesResume(selection: selection, model: model) : nil
        case .unavailable(let reason): playUnavailableReason = reason.help
        case nil: break
        }
        return WebTitleDetailPayload(
            id: detail.id,
            kind: detail.kind,
            title: detail.displayTitle,
            overview: detail.overview,
            tagline: detail.tagline,
            genres: detail.genres,
            logoURL: ArtworkURLResolver.displayString(detail.logoURL, against: baseURL),
            backdropURL: ArtworkURLResolver.displayString(detail.backdropURL, against: baseURL),
            posterURL: ArtworkURLResolver.displayString(detail.posterURL, against: baseURL),
            posterIsEpisodeStill: detail.posterIsEpisodeStill,
            backdropIsEpisodeStill: detail.backdropIsEpisodeStill,
            runtimeMinutes: detail.runtimeMinutes,
            year: detail.year,
            contentRating: detail.contentRating,
            advisoryAge: detail.advisoryAge,
            advisorySource: detail.advisorySource,
            seasonCount: detail.seasonCount,
            episodeCount: detail.episodeCount,
            airDate: detail.airDate,
            showStatus: detail.showStatus,
            seasonNumber: detail.seasonNumber,
            episodeNumber: detail.episodeNumber,
            seriesID: detail.seriesID,
            seriesTitle: detail.seriesTitle,
            cast: detail.cast.map { WebFeatureMapper.cast($0, baseURL: baseURL) },
            viewerState: viewerFlags(for: detail),
            rollup: WebFeatureMapper.rollup(detail.rollup),
            isSeries: detail.isSeries,
            isEpisode: detail.isEpisode,
            hasParentSeries: detail.hasParentSeries,
            isFullyWatched: detail.isFullyWatched,
            isSeriesWatched: detail.isSeriesWatched,
            playItemID: playItemID,
            playLabel: playLabel,
            seriesResume: seriesResume,
            playUnavailableReason: playUnavailableReason,
            themes: themeSongsPayload(detail.themeSongs),
            contentRatingGuidance: ContentRatingInterpreter.guidance(for: detail.contentRating)
                .map(WebContentRatingGuidance.init),
            extras: detail.extras.map(WebTitleClip.init), trailers: detail.trailers.map(WebTitleClip.init),
            audiobook: detail.audiobook.map(WebAudiobookDetail.init), episodeLabel: detail.episodeLabel)
    }

    private static func viewerFlags(for detail: TitleDetail) -> WebViewerFlags {
        WebViewerFlags(
            played: detail.viewerState.played, isFavorite: detail.viewerState.isFavorite,
            inWatchlist: detail.viewerState.inWatchlist, isNotInterested: detail.viewerState.isNotInterested,
            rating: detail.userRating)
    }

    private static func themeSongsPayload(_ themeSongs: ThemeSongSet?) -> WebThemeSongSet? {
        themeSongs.map { set in
            WebThemeSongSet(
                ownerID: set.ownerID,
                items: set.items.map {
                    WebThemeSong(
                        id: $0.id, title: $0.title,
                        durationSeconds: $0.durationSeconds, container: $0.container
                    )
                }
            )
        }
    }

    static func season(
        _ season: SeasonSummary, model: TitleDetailModel, baseURL: URL? = nil
    ) -> WebSeasonSummary {
        var playLabel = ""
        let resolution = model.playResolution(forSeason: season.seasonNumber)
        if case .play(let selection) = resolution {
            playLabel = selection.label.title
        }
        return WebSeasonSummary(
            id: season.id,
            seasonNumber: season.seasonNumber,
            title: season.title,
            episodeCount: season.episodeCount,
            airDate: season.airDate,
            overview: season.overview,
            posterURL: ArtworkURLResolver.displayString(season.posterURL, against: baseURL),
            isSpecials: season.isSpecials,
            isPlayed: season.isPlayed,
            rollup: WebFeatureMapper.rollup(season.rollup),
            label: season.label,
            playLabel: playLabel
        )
    }
}

/// Derived from the same selection as the series primary action.
nonisolated struct WebSeriesResume: Codable, Equatable, Sendable {
    let seasonNumber: Int?
    let episodeNumber: Int?
    let episodeNumberEnd: Int?
    let title: String?
    let fraction: Double?
    let remainingMinutes: Int?
    let episodeLabel: String?

    @MainActor
    init?(selection: PlaybackSelection, model: TitleDetailModel) {
        guard case .resume(let position) = selection.start,
              let episode = model.episodesBySeason.values.lazy.joined().first(where: {
                  $0.id == selection.targetEpisodeID
              }) else { return nil }

        // A missing season number also decodes as zero. Confirm it against the season listing.
        let knownSeason = episode.seasonNumber > 0 || (episode.seasonNumber == 0
            && model.episodesBySeason[0]?.contains(where: { $0.id == episode.id }) == true)
        if knownSeason, episode.episodeNumber > 0 {
            seasonNumber = episode.seasonNumber
            episodeNumber = episode.episodeNumber
            episodeNumberEnd = episode.episodeNumberEnd.flatMap { $0 > episode.episodeNumber ? $0 : nil }
        } else {
            seasonNumber = nil
            episodeNumber = nil
            episodeNumberEnd = nil
        }
        let group = seasonNumber.flatMap { number in
            model.seasons.first { $0.hasSeasonNumber && $0.seasonNumber == number }?.label
                ?? EpisodeGroupNaming.label(number: number)
        }
        episodeLabel = EpisodeGroupNaming.episodeLabel(group: group, number: episodeNumber, end: episodeNumberEnd)
        let name = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        title = name.isEmpty ? nil : name
        if let duration = selection.resumeDurationSeconds, duration.isFinite, duration > position {
            fraction = position / duration
            remainingMinutes = Int(saturating: ceil((duration - position) / 60))
        } else {
            fraction = nil
            remainingMinutes = nil
        }
    }
}
