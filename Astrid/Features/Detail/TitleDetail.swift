//
//  TitleDetail.swift
//  Astrid
//

import Foundation

/// A film or series as its own page shows it, from `getCatalogItem`.
///
/// The contract sends far more than a page draws; this keeps what the page
/// displays and nothing else, so a server that adds fields needs no client
/// change and a field the app does not read can never break decoding.
nonisolated struct TitleDetail: Identifiable, Equatable, Sendable {
    /// The catalog identifier, used to open the item.
    let id: String
    /// `movie`, `series`, `season`, `episode`, or a kind this build does not know.
    let kind: String
    let title: String
    let overview: String
    let tagline: String
    let genres: [String]
    /// Presigned artwork, short-lived.
    var logoURL: URL?
    let backdropURL: URL?
    let posterURL: URL?
    /// Minutes, when the item has a runtime.
    let runtimeMinutes: Int?
    let year: Int?
    /// The item's content rating. An episode page fills this from its parent
    /// series when the server leaves the episode's own rating empty.
    var contentRating: String
    /// Filled from listSeriesSeasons. The item's season_count can include seasons outside the library.
    var seasonCount: Int?
    let episodeCount: Int?
    /// The item's air or release date (`YYYY-MM-DD`), as the server sends it.
    let airDate: String
    let showStatus: String
    /// The episode's own numbering, for an episode page.
    let seasonNumber: Int?
    let episodeNumber: Int?
    /// The series an episode or season belongs to, and its title, so the page
    /// can say which show it came from and offer the way back.
    let seriesID: String?
    let seriesTitle: String
    /// Cast in the server's own order.
    let cast: [CastMember]
    /// The item the server says to play next when this item is a series or a
    /// season (`play_content_id`): the episode to resume, continue with, or
    /// start at. Absent when the item plays itself.
    var playContentID: String?
    /// The season of `playContentID` when it is an episode.
    var playSeasonNumber: Int?
    /// The profile's rollup for the item (`user_data`), when the server sent
    /// one: watched counts and whether the profile finished it.
    var rollup: WatchRollup?
    var effectiveSubtitleFallbackLanguage: String?
    /// Every episode of a series, in season and episode order, for deciding
    /// whether the whole series counts as watched. Empty for a film.
    var episodes: [TitleEpisode] = []
    /// The viewer's flags: watched and favourite, among others.
    var viewerState: ViewerFlags = ViewerFlags()
    /// Extras on the server, which play like any title, and trailers on a
    /// video site, which open in the browser.
    var extras: [TitleExtra] = []
    var trailers: [TitleTrailer] = []
    /// The profile's own rating, 1 to 10 (half stars).
    var userRating: Int?
    /// The local theme songs the item inherits (`themes`), absent when the
    /// item has none or the server omitted the member.
    var themeSongs: ThemeSongSet?
    /// Recommended minimum viewer age from an advisory service, and who
    /// recommended it. Both are on movie/series details; the profile setting
    /// `catalog.show_advisory_age` decides whether the badge is drawn.
    var advisoryAge: Int?
    var advisorySource: String?
    /// Whether the detail's poster/backdrop is an episode still. Absent when
    /// provenance is unavailable; `false` for series/season artwork.
    var posterIsEpisodeStill: Bool?
    var backdropIsEpisodeStill: Bool?
    /// Whether the item itself has a media file this viewer may open
    /// (`versions`). Nil when the server did not say.
    var hasMediaFile: Bool?
    /// The lowest resolution height among the readable versions, when at least
    /// one version's resolution was known. Used to narrow an original-quality
    /// download offer against the profile's quality ceiling.
    var minReadableVersionHeight: Int?
    /// The highest resolution height among the readable versions, when at
    /// least one version's resolution was known. Download presets above this
    /// are disabled because Silo never upscales a source.
    var maxReadableVersionHeight: Int?
    var audiobook: AudiobookDetail?
    var episodeGroup: SeasonSummary?
    var isSpecials: Bool?

    var displayTitle: String { kind == "season" ? episodeGroupLabel ?? title : title }

    var episodeLabel: String? {
        guard isEpisode else { return nil }
        return EpisodeGroupNaming.episodeLabel(group: episodeGroupLabel, number: episodeNumber)
    }

    var episodeGroupLabel: String? {
        if kind == "season" {
            return EpisodeGroupNaming.label(title: title, number: seasonNumber, isSpecials: isSpecials == true)
        }
        return episodeGroup?.label ?? EpisodeGroupNaming.label(number: seasonNumber)
    }

    /// Whether every episode of a series has been played.
    ///
    /// When the episodes are known, every one of them must be played; an empty
    /// episode list is not a watched series unless the server's own flags say
    /// so. This is the watched state the page's watched button reflects.
    var isFullyWatched: Bool {
        guard !episodes.isEmpty else { return viewerState.played || rollup?.played == true }
        return episodes.allSatisfy(\.isPlayed)
    }

    /// Whether the series is marked watched at the series level: the server's
    /// `user_data.played` rollup, its `user_state.played` flag, or every
    /// episode played. Individual episodes can still have rewatch positions.
    var isSeriesWatched: Bool {
        guard isSeries else { return isFullyWatched }
        if rollup?.played == true || viewerState.played { return true }
        return !episodes.isEmpty && episodes.allSatisfy(\.isPlayed)
    }

    var isSeries: Bool { kind == "series" }
    var isEpisode: Bool { kind == "episode" }

    /// Whether the page belongs to a show it can name and open.
    var hasParentSeries: Bool {
        isEpisode && !(seriesID ?? "").isEmpty && !seriesTitle.isEmpty
    }
}

/// The profile's rollup for a series, season or episode, from `user_data`
/// (`WatchRollup`). `played` is the finished flag; the counts say how much of
/// a series or season has been watched, what remains, and what is part-way.
nonisolated struct WatchRollup: Equatable, Sendable {
    let played: Bool
    let watchedCount: Int?
    let unplayedCount: Int?
    let inProgressCount: Int?
    let isInProgress: Bool?
    let positionSeconds: Double?
    let durationSeconds: Double?
    let lastFileID: String?

    init(
        played: Bool = false,
        watchedCount: Int? = nil,
        unplayedCount: Int? = nil,
        inProgressCount: Int? = nil,
        isInProgress: Bool? = nil,
        positionSeconds: Double? = nil,
        durationSeconds: Double? = nil,
        lastFileID: String? = nil
    ) {
        self.played = played
        self.watchedCount = watchedCount
        self.unplayedCount = unplayedCount
        self.inProgressCount = inProgressCount
        self.isInProgress = isInProgress
        self.positionSeconds = positionSeconds
        self.durationSeconds = durationSeconds
        self.lastFileID = lastFileID
    }

    /// Previous completions do not invalidate a rewatch position.
    var resumePosition: Double? {
        PlaybackResumePoint.position(positionSeconds, duration: durationSeconds)
    }
}

extension WatchRollup: Decodable {
    private enum CodingKeys: String, CodingKey {
        case played
        case watchedCount = "watched_count"
        case unplayedCount = "unplayed_count"
        case inProgressCount = "in_progress_count"
        case isInProgress = "is_in_progress"
        case positionSeconds = "position_seconds"
        case durationSeconds = "duration_seconds"
        case lastFileID = "last_file_id"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        played = try container.decodeIfPresent(Bool.self, forKey: .played) ?? false
        watchedCount = try container.decodeIfPresent(Int.self, forKey: .watchedCount)
        unplayedCount = try container.decodeIfPresent(Int.self, forKey: .unplayedCount)
        inProgressCount = try container.decodeIfPresent(Int.self, forKey: .inProgressCount)
        isInProgress = try container.decodeIfPresent(Bool.self, forKey: .isInProgress)
        positionSeconds = try container.decodeIfPresent(Double.self, forKey: .positionSeconds)
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        lastFileID = try container.decodeIfPresent(String.self, forKey: .lastFileID)
    }
}

/// One credited person, from `CastCredit`.
///
/// `order` is the server's billing order and is required, so the page shows
/// people the way the metadata intends rather than in response order.
nonisolated struct CastMember: Identifiable, Equatable, Sendable {
    let name: String
    let character: String
    let order: Int
    let photoURL: URL?
    /// The person's catalog id, for opening their page. Optional in the
    /// contract's terms: a credit may name no person record, and then the
    /// actor cannot be opened.
    let personID: String?

    var id: String { "\(order)-\(name)-\(character)" }
}

/// One season of a series, from `listSeriesSeasons`.
nonisolated struct SeasonSummary: Identifiable, Equatable, Sendable {
    let id: String
    let seasonNumber: Int
    let title: String
    let episodeCount: Int
    let airDate: String
    let overview: String
    let posterURL: URL?
    /// The server's flag for the Specials bucket (`is_specials`). Season 0 is
    /// Specials even when the flag is absent.
    var isSpecials: Bool = false
    /// Whether every episode of the season has been played.
    var isPlayed: Bool = false
    /// The profile's rollup for the season, when the server sent one: how
    /// many episodes are watched, unplayed or part-way.
    var rollup: WatchRollup?
    /// The episode the server says to play next in this season
    /// (`play_content_id`). Absent for a season with nothing to play.
    var playContentID: String?
    var hasSeasonNumber = true

    /// Whether the season is the Specials bucket.
    var belongsToSpecials: Bool { isSpecials || seasonNumber == 0 }

    var label: String {
        EpisodeGroupNaming.label(title: title, number: hasSeasonNumber ? seasonNumber : nil, isSpecials: isSpecials)
            ?? L10n.string("Episodes")
    }

    /// What the resolver needs from the season's rollup.
    var candidate: PlaybackSeasonCandidate {
        PlaybackSeasonCandidate(
            seasonNumber: seasonNumber,
            isPlayed: rollup?.played ?? isPlayed,
            unplayedCount: rollup?.unplayedCount,
            inProgressCount: rollup?.inProgressCount,
            isSpecials: isSpecials)
    }
}

// MARK: - Decoding

/// The one member of `FileVersion` a title page needs: that the file exists.
private nonisolated struct MediaVersion: Decodable {
    let fileID: String
    let resolution: String?

    private enum CodingKeys: String, CodingKey {
        case fileID = "file_id"
        case resolution
    }
}

extension TitleDetail: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id = "content_id"
        case kind = "type"
        case title
        case overview
        case tagline
        case genres
        case logoURL = "logo_url"
        case backdropURL = "backdrop_url"
        case posterURL = "poster_url"
        case runtimeMinutes = "runtime"
        case year
        case contentRating = "content_rating"
        case episodeCount = "episode_count"
        case airDate = "air_date"
        case showStatus = "show_status"
        case seasonNumber = "season_number"
        case isSpecials = "is_specials"
        case episodeNumber = "episode_number"
        case seriesID = "series_id"
        case seriesTitle = "series_title"
        case cast
        case viewerState = "user_state"
        case userRating = "user_rating"
        case extras
        case trailers = "videos"
        case playContentID = "play_content_id"
        case playSeasonNumber = "play_season_number"
        case rollup = "user_data"
        case effectiveSubtitleFallbackLanguage = "effective_subtitle_fallback_language"
        case themeSongs = "themes"
        case advisoryAge = "advisory_age"
        case advisorySource = "advisory_source"
        case posterIsEpisodeStill = "poster_is_episode_still"
        case backdropIsEpisodeStill = "backdrop_is_episode_still"
        case versions
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        overview = try container.decodeIfPresent(String.self, forKey: .overview) ?? ""
        tagline = try container.decodeIfPresent(String.self, forKey: .tagline) ?? ""
        genres = try container.decodeIfPresent([String].self, forKey: .genres) ?? []
        // Artwork is presigned; a value that is not a URL is no artwork.
        logoURL = ArtworkURLResolver.safeReferenceURL(
            try? container.decode(String.self, forKey: .logoURL))
        backdropURL = ArtworkURLResolver.safeReferenceURL(
            try container.decodeIfPresent(String.self, forKey: .backdropURL))
        posterURL = ArtworkURLResolver.safeReferenceURL(
            try container.decodeIfPresent(String.self, forKey: .posterURL))
        runtimeMinutes = try container.decodeIfPresent(Int.self, forKey: .runtimeMinutes)
        year = try container.decodeIfPresent(Int.self, forKey: .year)
        contentRating = try container.decodeIfPresent(String.self, forKey: .contentRating) ?? ""
        episodeCount = try container.decodeIfPresent(Int.self, forKey: .episodeCount)
        airDate = try container.decodeIfPresent(String.self, forKey: .airDate) ?? ""
        showStatus = try container.decodeIfPresent(String.self, forKey: .showStatus) ?? ""
        seasonNumber = try container.decodeIfPresent(Int.self, forKey: .seasonNumber)
        isSpecials = try container.decodeIfPresent(Bool.self, forKey: .isSpecials)
        episodeNumber = try container.decodeIfPresent(Int.self, forKey: .episodeNumber)
        seriesID = try container.decodeIfPresent(String.self, forKey: .seriesID)
        seriesTitle = try container.decodeIfPresent(String.self, forKey: .seriesTitle) ?? ""
        viewerState = try container.decodeIfPresent(ViewerFlags.self, forKey: .viewerState) ?? ViewerFlags()
        effectiveSubtitleFallbackLanguage = try? container.decode(
            String.self, forKey: .effectiveSubtitleFallbackLanguage)
        extras = (try container.decodeIfPresent([TitleExtra].self, forKey: .extras) ?? []).filter { !$0.id.isEmpty }
        trailers = (try container.decodeIfPresent([TitleTrailer].self, forKey: .trailers) ?? [])
            .filter { $0.url != nil }
        userRating = try container.decodeIfPresent(Int.self, forKey: .userRating)
        let credits = try container.decodeIfPresent([CastMember].self, forKey: .cast) ?? []
        cast = credits.sorted { $0.order < $1.order }
        playContentID = (try container.decodeIfPresent(String.self, forKey: .playContentID))
            .flatMap { $0.isEmpty ? nil : $0 }
        playSeasonNumber = try container.decodeIfPresent(Int.self, forKey: .playSeasonNumber)
        rollup = try container.decodeIfPresent(WatchRollup.self, forKey: .rollup)
        themeSongs = try container.decodeIfPresent(ThemeSongSet.self, forKey: .themeSongs)
        advisoryAge = try container.decodeIfPresent(Int.self, forKey: .advisoryAge)
        advisorySource = try container.decodeIfPresent(String.self, forKey: .advisorySource)
        posterIsEpisodeStill = try container.decodeIfPresent(Bool.self, forKey: .posterIsEpisodeStill)
        backdropIsEpisodeStill = try container.decodeIfPresent(Bool.self, forKey: .backdropIsEpisodeStill)
        // Only download eligibility reads this, so an unreadable list is
        // unknown rather than a page that fails to open.
        let versions = try? container.decodeIfPresent([MediaVersion].self, forKey: .versions)
        if kind == "audiobook" {
            audiobook = try AudiobookDetail(detail: decoder, progress: rollup)
        }
        hasMediaFile = versions?.contains { !$0.fileID.isEmpty }
        let heights = versions?
            .filter { !$0.fileID.isEmpty }
            .compactMap { DownloadPolicy.resolutionHeight($0.resolution) }
        minReadableVersionHeight = heights?.min()
        maxReadableVersionHeight = heights?.max()
    }
}

extension CastMember: Decodable {
    private enum CodingKeys: String, CodingKey {
        case name
        case character
        case order
        case photoURL = "photo_url"
        case personID = "person_id"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        character = try container.decodeIfPresent(String.self, forKey: .character) ?? ""
        order = try container.decodeIfPresent(Int.self, forKey: .order) ?? 0
        photoURL = (try container.decodeIfPresent(String.self, forKey: .photoURL)).flatMap(URL.init(string:))
        personID = try container.decodeIfPresent(String.self, forKey: .personID)
    }
}

extension SeasonSummary: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id = "content_id"
        case seasonNumber = "season_number"
        case title
        case episodeCount = "episode_count"
        case airDate = "air_date"
        case overview
        case posterURL = "poster_url"
        case isSpecials = "is_specials"
        case watchState = "user_data"
        case playContentID = "play_content_id"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        let number = try container.decodeIfPresent(Int.self, forKey: .seasonNumber)
        seasonNumber = number ?? 0
        hasSeasonNumber = number != nil
        title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
        episodeCount = try container.decodeIfPresent(Int.self, forKey: .episodeCount) ?? 0
        airDate = try container.decodeIfPresent(String.self, forKey: .airDate) ?? ""
        overview = try container.decodeIfPresent(String.self, forKey: .overview) ?? ""
        posterURL = ArtworkURLResolver.safeReferenceURL(
            try container.decodeIfPresent(String.self, forKey: .posterURL))
        isSpecials = try container.decodeIfPresent(Bool.self, forKey: .isSpecials) ?? false
        rollup = try container.decodeIfPresent(WatchRollup.self, forKey: .watchState)
        isPlayed = rollup?.played ?? false
        playContentID = (try container.decodeIfPresent(String.self, forKey: .playContentID))
            .flatMap { $0.isEmpty ? nil : $0 }
    }
}

extension Array where Element == SeasonSummary {
    /// Specials are a separate bucket. A partially collected season still counts.
    nonisolated var librarySeasonCount: Int {
        count { !$0.belongsToSpecials && $0.episodeCount > 0 }
    }
}

/// The `listSeriesSeasons` envelope.
nonisolated struct SeasonList: Decodable, Sendable {
    let items: [SeasonSummary]

    private enum CodingKeys: String, CodingKey {
        case items
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([SeasonSummary].self, forKey: .items) ?? []
    }
}
