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
        var playUnavailableReason: String?
        if let resolution = model.playResolution {
            switch resolution {
            case .play(let selection):
                playItemID = selection.targetEpisodeID
                playLabel = selection.label.title
            case .unavailable(let reason): playUnavailableReason = reason.help
            }
        }
        return WebTitleDetailPayload(
            id: detail.id,
            kind: detail.kind,
            title: detail.title,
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
            viewerState: WebViewerFlags(
                played: detail.viewerState.played,
                isFavorite: detail.viewerState.isFavorite,
                inWatchlist: detail.viewerState.inWatchlist,
                isNotInterested: detail.viewerState.isNotInterested,
                rating: detail.userRating
            ),
            rollup: WebFeatureMapper.rollup(detail.rollup),
            isSeries: detail.isSeries,
            isEpisode: detail.isEpisode,
            hasParentSeries: detail.hasParentSeries,
            isFullyWatched: detail.isFullyWatched,
            isSeriesWatched: detail.isSeriesWatched,
            playItemID: playItemID,
            playLabel: playLabel,
            playUnavailableReason: playUnavailableReason,
            themes: themeSongsPayload(detail.themeSongs),
            contentRatingGuidance: ContentRatingInterpreter.guidance(for: detail.contentRating)
                .map(WebContentRatingGuidance.init),
            extras: detail.extras.map(WebTitleClip.init), trailers: detail.trailers.map(WebTitleClip.init))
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
