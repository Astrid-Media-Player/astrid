//
//  WebFeatureMapper.swift
//  Astrid
//
//  Turns live native models into the wire shapes the frontend receives. All
//  mappings run on the main actor because the models are @MainActor.
//

import Foundation

// MARK: - Mapping from native models (@MainActor)

@MainActor
enum WebFeatureMapper {
    static func library(_ library: Library) -> WebLibrary {
        WebLibrary(id: library.id, name: library.name, kind: Self.libraryKind(library.kind))
    }

    private static func libraryKind(_ kind: Library.Kind) -> String {
        switch kind {
        case .movies: "movies"
        case .tvShows: "tvShows"
        case .other: "other"
        }
    }

    static func card(_ card: CatalogCard, baseURL: URL? = nil, allowsPlayback: Bool = true) -> WebCatalogCard {
        WebCatalogCard(
            id: card.id,
            kind: card.kind,
            title: card.title,
            seriesTitle: card.seriesTitle,
            seriesID: card.seriesID,
            year: card.year,
            overview: card.overview,
            genres: card.genres,
            posterURL: ArtworkURLResolver.displayString(card.posterURL, against: baseURL),
            backdropURL: ArtworkURLResolver.displayString(card.backdropURL, against: baseURL),
            positionSeconds: card.positionSeconds,
            durationSeconds: card.durationSeconds,
            progressUpdatedAt: card.progressUpdatedAt,
            itemSource: card.itemSource,
            episodeNumber: card.episodeNumber,
            seasonNumber: card.seasonNumber,
            overlaySummary: card.overlaySummary, watchedCount: card.userState?.watchedCount,
            unplayedCount: card.userState?.unplayedCount,
            userState: card.userState.map { WebCardUserState(
                played: $0.played, isFavorite: $0.isFavorite, inWatchlist: $0.inWatchlist) },
            headline: card.headline,
            subtitle: card.subtitle,
            progress: card.progress,
            isDirectlyPlayable: allowsPlayback && card.isDirectlyPlayable,
            isSeries: card.isSeries,
            isTelevision: card.isTelevision,
            isPlayable: allowsPlayback && card.isPlayable,
            isWatched: card.isWatched,
            isInWatchlist: card.isInWatchlist,
            status: card.status,
            playContentID: allowsPlayback ? card.playContentID : nil,
            posterIsEpisodeStill: card.posterIsEpisodeStill,
            backdropIsEpisodeStill: card.backdropIsEpisodeStill,
            isInProgress: card.isInProgress,
            contentRatingGuidance: card.contentRating
                .flatMap(ContentRatingInterpreter.guidance(for:))
                .map(WebContentRatingGuidance.init),
            sortProgressRatio: card.sortMetrics?.progressRatio,
            sortPlayCount: card.sortMetrics?.playCount
        )
    }

    static func collection(_ card: CollectionCard, baseURL: URL? = nil) -> WebCollectionCard {
        WebCollectionCard(
            id: card.id,
            source: card.source,
            title: card.title,
            posterURL: ArtworkURLResolver.displayString(card.posterURL, against: baseURL),
            itemCount: card.itemCount
        )
    }

    static func section(
        _ section: HomeSection, relatedDestination: String? = nil, baseURL: URL? = nil
    ) -> WebHomeSection {
        WebHomeSection(
            id: section.id,
            sectionType: section.sectionType,
            title: section.title,
            isFeatured: section.isFeatured,
            isCustom: section.isCustom,
            hasMore: section.hasMore,
            items: section.items.map { card($0, baseURL: baseURL) },
            collections: section.collections.map { collection($0, baseURL: baseURL) },
            libraryID: section.libraryID,
            titleKey: section.titleKey,
            titleArgs: section.titleArgs,
            mediaFamily: mediaFamily(section),
            relatedDestination: relatedDestination
        )
    }

    /// Whether a Home row is the profile's For You recommendations: the
    /// server's `recommended_for_you` section type, or the keyed built-in
    /// title ("Recommended for You"). A row filtered to one library is that
    /// library's row instead, so its library stays highlighted.
    static func isForYouSection(_ section: HomeSection) -> Bool {
        guard section.libraryID == nil else { return false }
        if section.sectionType == "recommended_for_you" { return true }
        return section.titleKey == "home.section.recommendedForYou"
    }

    /// The media family a row names, from its server `title_key` ("Recently
    /// Added Movies" → movies, "Recently Added TV" → tvShows) or, failing
    /// that, from its cards (all movies, or only series/episodes). Nil when
    /// mixed or unknown: the row then belongs to no single sidebar library.
    static func mediaFamily(_ section: HomeSection) -> String? {
        switch section.titleKey {
        case "home.section.recentlyAddedMovies", "home.section.recentlyReleasedMovies",
             "home.section.topRatedMovies", "home.section.discoverPopularMovies",
             "home.section.discoverTrendingMovies", "home.section.discoverUpcomingMovies":
            return "movies"
        case "home.section.recentlyAddedTv", "home.section.topRatedTv",
             "home.section.discoverPopularSeries", "home.section.discoverTrendingSeries",
             "home.section.discoverOnAirSeries", "home.section.returningShows",
             "home.section.recentlyReleasedEpisodes":
            return "tvShows"
        default:
            break
        }
        let kinds = Set(section.items.map(\.kind))
        guard !kinds.isEmpty else { return nil }
        if kinds.subtracting(["movie"]).isEmpty { return "movies" }
        if kinds.subtracting(["series", "episode", "season"]).isEmpty { return "tvShows" }
        return nil
    }

    static func profile(_ profile: AccountProfile, baseURL: URL) -> WebProfile {
        WebProfile(
            id: profile.id,
            name: profile.name,
            hasPIN: profile.hasPIN,
            isChild: profile.isChild,
            isPrimary: profile.isPrimary,
            avatarURL: profile.resolvedProfilePhotoURL(against: baseURL)?.absoluteString
        )
    }

    static func loadFailure(_ loading: LoadFailure) -> WebLoadFailure {
        WebLoadFailure(loading)
    }

    static func rollup(_ rollup: WatchRollup?) -> WebWatchRollup? {
        guard let rollup else { return nil }
        return WebWatchRollup(
            played: rollup.played,
            watchedCount: rollup.watchedCount,
            unplayedCount: rollup.unplayedCount,
            inProgressCount: rollup.inProgressCount,
            isInProgress: rollup.isInProgress,
            positionSeconds: rollup.positionSeconds,
            durationSeconds: rollup.durationSeconds,
            lastFileID: rollup.lastFileID
        )
    }

    static func cast(_ member: CastMember) -> WebCastMember {
        cast(member, baseURL: nil)
    }

    static func cast(_ member: CastMember, baseURL: URL?) -> WebCastMember {
        WebCastMember(
            name: member.name,
            character: member.character,
            order: member.order,
            photoURL: ArtworkURLResolver.displayString(member.photoURL, against: baseURL),
            personID: member.personID
        )
    }

    static func episode(
        _ episode: EpisodeSummary, isFavorite: Bool = false, inWatchlist: Bool = false,
        baseURL: URL? = nil
    ) -> WebEpisodeSummary {
        WebEpisodeSummary(
            id: episode.id,
            seasonNumber: episode.seasonNumber,
            episodeNumber: episode.episodeNumber,
            episodeNumberEnd: episode.episodeNumberEnd,
            title: episode.title,
            overview: episode.overview,
            runtimeMinutes: episode.runtimeMinutes,
            airDate: episode.airDate,
            stillURL: ArtworkURLResolver.displayString(episode.stillURL, against: baseURL),
            stillIsEpisodeStill: episode.stillIsEpisodeStill,
            seriesTitle: episode.seriesTitle,
            numbering: episode.numbering,
            runtimeLabel: episode.runtimeLabel,
            hasReadableFile: episode.hasReadableFile,
            isPlayed: episode.isPlayed,
            isFavorite: isFavorite,
            inWatchlist: inWatchlist,
            progress: episode.progress.map(episodeProgress)
        )
    }

    private static func episodeProgress(_ progress: EpisodeProgress) -> WebEpisodeProgress {
        WebEpisodeProgress(
            played: progress.played,
            isInProgress: progress.isInProgress,
            positionSeconds: progress.positionSeconds,
            durationSeconds: progress.durationSeconds,
            fraction: progress.fraction,
            resumePosition: progress.resumePosition
        )
    }

    static func toast(_ toast: TitleDetailModel.Toast?) -> WebToast? {
        guard let toast else { return nil }
        switch toast {
        case .watched: return WebToast(kind: "watched", message: L10n.string("Marked as watched"))
        case .unwatched: return WebToast(kind: "unwatched", message: L10n.string("Marked as unwatched"))
        case .favoriteAdded: return WebToast(kind: "favoriteAdded", message: L10n.string("Added to favourites"))
        case .favoriteRemoved: return WebToast(kind: "favoriteRemoved", message: L10n.string("Removed from favourites"))
        case .watchlistAdded: return WebToast(kind: "watchlistAdded", message: L10n.string("Added to watchlist"))
        case .watchlistRemoved: return WebToast(kind: "watchlistRemoved", message: L10n.string("Removed from watchlist"))
        case .failed(let failure):
            return WebToast(kind: "failed", message: failure.title)
        }
    }
}

// MARK: - WebJSON convenience

extension WebJSON {
    func boolValue() -> Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }
}
