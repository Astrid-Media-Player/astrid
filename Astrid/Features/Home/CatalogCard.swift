//
//  CatalogCard.swift
//  Astrid
//

import Foundation

/// One card on a Home row, as `CatalogItem` describes it.
///
/// Only what a card draws is kept. The contract sends far more (ratings, IDs for
/// every metadata service, technical overlays); a card that stops at what it
/// shows is what lets the gallery stay honest when the server adds fields.
nonisolated struct CatalogCard: Identifiable, Equatable, Sendable {
    /// Deterministic catalog identifier.
    let id: String
    /// `movie`, `series`, `season`, `episode`, `audiobook`, `ebook`, `podcast`,
    /// `podcast_episode`, or a kind this build does not know yet.
    let kind: String
    let title: String
    /// A series' title on an episode or season card, when it is not the title.
    var seriesTitle: String?
    /// The series this episode or season belongs to, for opening it.
    var seriesID: String?
    let year: Int?
    let overview: String
    let genres: [String]
    /// Presigned and short-lived: the card must not cache it beyond the session.
    let posterURL: URL?
    /// Presigned backdrop, when the server sent one.
    let backdropURL: URL?

    /// Progress, when the server sent any: the Continue Watching row and a
    /// catalog browse carry it.
    let positionSeconds: Double?
    let durationSeconds: Double?
    /// When the profile last updated its progress (`progress_updated_at`), the
    /// token a `continue_watching` dismissal carries so the dismissal holds
    /// until the item is played again.
    let progressUpdatedAt: String?
    /// How the item continues: `in_progress` or `next_up`.
    let itemSource: String?
    var episodeNumber: Int?
    var seasonNumber: Int?
    var episodeGroupTitle: String?
    var episodeGroupIsSpecials = false

    var episodeGroupLabel: String? {
        guard isEpisode || kind == "season" else { return nil }
        return EpisodeGroupNaming.label(
            title: kind == "season" ? title : episodeGroupTitle,
            number: seasonNumber, isSpecials: episodeGroupIsSpecials)
    }

    var episodeLabel: String? {
        guard isEpisode else { return nil }
        return EpisodeGroupNaming.episodeLabel(group: episodeGroupLabel, number: episodeNumber)
    }

    /// The viewer's flags for the item.
    var overlaySummary: [String: WebJSON]?
    var userState: CardUserState?
    /// The value the server sorted this card by, on a list ordered by progress
    /// or plays. Absent on every other list.
    var authors: [String] = []
    var sortMetrics: CardSortMetrics?

    /// `status`: the item's metadata match state as Silo reports it on every
    /// `CatalogItem` card (`pending`, `matched`, `unmatched` or `ambiguous`).
    /// `pending` is the per-item "metadata not yet processed" state: a newly
    /// discovered item appears with it while the matcher/enrichment works on
    /// it, and the status changes once that work reaches its outcome. Absent
    /// only when a payload did not carry it.
    var status: String?
    /// On a series or season card, the episode the server says to play next
    /// (`play_content_id`). Absent when the item plays itself.
    var playContentID: String?
    /// Whether the card's poster/backdrop is the episode's own still. Absent
    /// when the server does not report provenance (older servers).
    var posterIsEpisodeStill: Bool?
    var backdropIsEpisodeStill: Bool?

    /// Whether the profile has started this item and not finished it. Silo
    /// includes `position_seconds` on a started, unfinished card, and a
    /// Continue Watching card names `in_progress` in `item_source` even if its
    /// position is zero or absent.
    var isInProgress: Bool {
        userState?.played != true && (itemSource == "in_progress" || positionSeconds != nil)
    }

    /// The card's raw content-rating string when its overlay summary carries
    /// one, so the bridge can attach native interpretation guidance to the
    /// overlay badge.
    var contentRating: String? {
        if case .string(let value)? = overlaySummary?["content_rating"] { return value }
        return nil
    }

    /// Whether Silo reports the item's metadata as still being processed (its
    /// match state is `pending`). This is per-item Silo data, never inferred
    /// from the poster, a library scan or any other surrounding state.
    var isMetadataPending: Bool {
        status?.lowercased() == "pending"
    }

    /// Whether the card is an episode, whose own title is not what a row should
    /// lead with.
    var isEpisode: Bool { kind == "episode" }

    /// Whether the server named the series this card belongs to.
    var namesSeries: Bool { seriesTitle?.isEmpty == false }

    /// The card's headline: the series for an episode, whose own title is the
    /// episode name and belongs underneath; otherwise the title itself.
    var headline: String {
        if isEpisode, let seriesTitle, !seriesTitle.isEmpty { return seriesTitle }
        return kind == "season" ? episodeGroupLabel ?? title : title
    }

    /// Episodes show their number and title, or only the number when the title
    /// is already the headline because the series is unknown. For a series the
    /// year is the fallback until the poster has a positive season count.
    var subtitle: String? {
        if kind == "audiobook", !authors.isEmpty { return authors.joined(separator: ", ") }
        if isSeries { return year.map(String.init) }
        if isEpisode { return episodeLine(label: episodeLabel) }
        if let seriesTitle, !seriesTitle.isEmpty { return seriesTitle }
        if let seasonNumber, let episodeNumber { return numbering(season: seasonNumber, episode: episodeNumber) }
        if let year { return String(year) }
        return nil
    }

    /// An episode's `subtitle` with a short code, for cards too narrow for the
    /// full wording. Nil on other kinds.
    var compactSubtitle: String? {
        guard isEpisode else { return nil }
        let code = EpisodeGroupNaming.compactLabel(
            title: episodeGroupTitle, number: seasonNumber, isSpecials: episodeGroupIsSpecials, episode: episodeNumber)
        return episodeLine(label: code) ?? subtitle
    }

    private func episodeLine(label: String?) -> String? {
        let parts = [label, namesSeries && !title.isEmpty ? title : nil].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func numbering(season: Int, episode: Int) -> String { "S\(season) E\(episode)" }

    /// Whether the headline names something other than the card's own page, so
    /// it is a separate destination. On an episode card the headline is the
    /// show, and the episode has its own line; on every other card the headline
    /// is the title and leads to it.
    ///
    /// Not limited to episodes: a title is a title, and whether it opens
    /// something is the card's business, not the row's.
    var headlineActionable: Bool { true }

    /// Whether the line under the headline names the card's own title, so it is
    /// a separate destination: true only for an episode, whose subtitle is that
    /// episode, where the headline is the show.
    var subtitleIsOwnTitle: Bool { isEpisode }

    /// Fraction watched, strictly between 0 and 1, when the server sent a
    /// position and a length for an item that is still being watched.
    ///
    /// One rule for every progress bar in Astrid, matching the episode page's
    /// row and Silo's own contract: a watched item never shows a bar (the
    /// contract omits `position_seconds` while `user_state.played` is true, and
    /// a stale position on a watched card is not progress), a fully-watched
    /// position (fraction 1) is not partial progress, and a `next_up` card is
    /// the next episode waiting — not a resume point — so it shows none. The
    /// same rule lives in the episode list (`EpisodeProgress.fraction`) and
    /// the episode poster (`detailProgress` in the frontend).
    var progress: Double? {
        guard !isWatched, itemSource != "next_up" else { return nil }
        guard let positionSeconds, let durationSeconds, positionSeconds > 0, durationSeconds > 0 else { return nil }
        let fraction = positionSeconds / durationSeconds
        guard fraction < 1 else { return nil }
        return fraction
    }

    /// Whether the card names something the playback contract will play.
    ///
    /// A movie or an episode has a file; a series, season, collection or book
    /// does not, and `getWatchState` refuses a series outright. A card that
    /// offers Play for one of those would produce a `422`, so the rule lives
    /// here rather than in each row that draws a card.
    var isDirectlyPlayable: Bool {
        switch kind {
        case "movie", "episode", "audiobook", "ebook": true
        default: false
        }
    }

    /// Whether the card is a television series: it has no file of its own, but
    /// it does have a play rule — its episodes are resolved through
    /// `PlaybackResolver`, exactly as on its title page.
    var isSeries: Bool { kind == "series" }

    /// Whether the card offers a Play control of any kind: a directly playable
    /// item plays itself, a series plays its resolved episode. Everything else
    /// (a season, a collection, an unknown kind) offers no Play at all.
    var isPlayable: Bool { isDirectlyPlayable || isSeries }

    var listeningSeconds: Double? {
        guard kind == "audiobook", let durationSeconds, durationSeconds > 0 else { return nil }
        return progress.map { durationSeconds * (1 - $0) } ?? durationSeconds
    }

    var isWatched: Bool { userState?.played == true }
    var isInWatchlist: Bool { userState?.inWatchlist == true }

    /// Whether the card is a television show rather than a film: a series
    /// (with or without counts), or a card that belongs to one, such as a
    /// season or an episode. History names the kind under a show's poster so a
    /// show is never mistaken for a film.
    var isTelevision: Bool {
        kind == "series" || kind == "season" || kind == "episode"
            || (seriesTitle.map { !$0.isEmpty } ?? false)
            || (seriesID.map { !$0.isEmpty } ?? false)
    }

    /// A copy that takes its series and numbering from the episode's own page.
    /// Everything else, the episode's title included, stays as the list sent it.
    func namingSeries(from detail: TitleDetail) -> CatalogCard {
        guard !detail.seriesTitle.isEmpty else { return self }
        var copy = self
        copy.seriesTitle = detail.seriesTitle
        copy.seriesID = detail.seriesID ?? seriesID
        copy.seasonNumber = detail.seasonNumber ?? seasonNumber
        copy.episodeNumber = detail.episodeNumber ?? episodeNumber
        return copy
    }

    /// A copy with the favourite flag replaced (for an in-place update).
    func settingFavorite(_ favorite: Bool) -> CatalogCard {
        replacingUserState(isFavorite: favorite, inWatchlist: userState?.inWatchlist ?? false)
    }

    /// A copy with the watchlist flag replaced (for an in-place update).
    func settingInWatchlist(_ inWatchlist: Bool) -> CatalogCard {
        replacingUserState(isFavorite: userState?.isFavorite ?? false, inWatchlist: inWatchlist)
    }

    private func replacingUserState(isFavorite: Bool, inWatchlist: Bool) -> CatalogCard {
        let state = CardUserState(
            watchedCount: userState?.watchedCount, unplayedCount: userState?.unplayedCount,
            played: userState?.played ?? false,
            isFavorite: isFavorite,
            inWatchlist: inWatchlist,
            notInterested: userState?.notInterested ?? false
        )
        var copy = self
        copy.userState = state
        return copy
    }
}

/// The parts of `CatalogItemUserState` a card shows.
nonisolated struct CardUserState: Equatable, Sendable {
    var watchedCount: Int?
    var unplayedCount: Int?
    let played: Bool
    let isFavorite: Bool
    let inWatchlist: Bool
    var notInterested: Bool = false
}

/// The parts of `CatalogItemSortMetrics` a card shows. The server fills in only
/// the value for the list's effective sort, and leaves it out for a title that
/// has none, which is not the same as zero. Never work these out from the
/// card's episode counts: which plays and episodes count is Silo's rule.
nonisolated struct CardSortMetrics: Equatable, Sendable {
    /// How far the profile is into the title, 0 to 1. For a series, the share
    /// of its available episodes that are watched.
    let progressRatio: Double?
    let playCount: Int?
}

extension CatalogCard: Decodable {
    private enum CodingKeys: String, CodingKey {
        case overlaySummary = "overlay_summary"
        case ratingIMDB = "rating_imdb"
        case ratingTMDB = "rating_tmdb"
        case ratingCritic = "rating_rt_critic"
        case ratingAudience = "rating_rt_audience"
        case contentRating = "content_rating"
        case id = "content_id"
        case kind = "type"
        case title
        case seriesTitle = "series_title"
        case seriesID = "series_id"
        case year
        case overview
        case genres
        case posterURL = "poster_url"
        case backdropURL = "backdrop_url"
        case positionSeconds = "position_seconds"
        case durationSeconds = "duration_seconds"
        case progressUpdatedAt = "progress_updated_at"
        case itemSource = "item_source"
        case episodeNumber = "episode_number"
        case seasonNumber = "season_number"
        case userState = "user_state"
        case authors
        case sortMetrics = "sort_metrics"
        case status
        case playContentID = "play_content_id"
        case posterIsEpisodeStill = "poster_is_episode_still"
        case backdropIsEpisodeStill = "backdrop_is_episode_still"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        seriesTitle = try container.decodeIfPresent(String.self, forKey: .seriesTitle)
        seriesID = try container.decodeIfPresent(String.self, forKey: .seriesID)
        year = try container.decodeIfPresent(Int.self, forKey: .year)
        overview = try container.decodeIfPresent(String.self, forKey: .overview) ?? ""
        genres = try container.decodeIfPresent([String].self, forKey: .genres) ?? []
        // Artwork is presigned and short-lived. A value that is not a URL is no
        // artwork, never a failed row.
        posterURL = (try container.decodeIfPresent(String.self, forKey: .posterURL)).flatMap(URL.init(string:))
        backdropURL = (try container.decodeIfPresent(String.self, forKey: .backdropURL)).flatMap(URL.init(string:))
        positionSeconds = try container.decodeIfPresent(Double.self, forKey: .positionSeconds)
        durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        progressUpdatedAt = try container.decodeIfPresent(String.self, forKey: .progressUpdatedAt)
        itemSource = try container.decodeIfPresent(String.self, forKey: .itemSource)
        episodeNumber = try container.decodeIfPresent(Int.self, forKey: .episodeNumber)
        seasonNumber = try container.decodeIfPresent(Int.self, forKey: .seasonNumber)
        userState = try container.decodeIfPresent(CardUserState.self, forKey: .userState)
        authors = (try? container.decode([String].self, forKey: .authors)) ?? []
        sortMetrics = (try? container.decode(CardSortMetrics.self, forKey: .sortMetrics))
            .flatMap { $0.isEmpty ? nil : $0 }
        var badges = (try? container.decode([String: WebJSON].self, forKey: .overlaySummary)) ?? [:]
        for field in [CodingKeys.ratingIMDB, .ratingTMDB, .ratingCritic, .ratingAudience, .contentRating] {
            if let value = try? container.decodeIfPresent(WebJSON.self, forKey: field) { badges[field.rawValue] = value }
        }
        overlaySummary = badges.isEmpty ? nil : badges
        status = try container.decodeIfPresent(String.self, forKey: .status)
        playContentID = (try container.decodeIfPresent(String.self, forKey: .playContentID))
            .flatMap { $0.isEmpty ? nil : $0 }
        posterIsEpisodeStill = try container.decodeIfPresent(Bool.self, forKey: .posterIsEpisodeStill)
        backdropIsEpisodeStill = try container.decodeIfPresent(Bool.self, forKey: .backdropIsEpisodeStill)
    }
}

extension CardUserState: Decodable {
    private enum CodingKeys: String, CodingKey {
        case watchedCount = "watched_count"
        case unplayedCount = "unplayed_count"
        case played
        case isFavorite = "is_favorite"
        case inWatchlist = "in_watchlist"
        case notInterested = "not_interested"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        watchedCount = try? container.decode(Int.self, forKey: .watchedCount)
        unplayedCount = try? container.decode(Int.self, forKey: .unplayedCount)
        played = try container.decodeIfPresent(Bool.self, forKey: .played) ?? false
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        inWatchlist = try container.decodeIfPresent(Bool.self, forKey: .inWatchlist) ?? false
        notInterested = try container.decodeIfPresent(Bool.self, forKey: .notInterested) ?? false
    }
}

extension CardSortMetrics: Decodable {
    private enum CodingKeys: String, CodingKey {
        case progressRatio = "progress_ratio"
        case playCount = "play_count"
    }

    /// An unreadable or out-of-range value is no value, never a failed list.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        progressRatio = (try? container.decode(Double.self, forKey: .progressRatio))
            .flatMap { (0...1).contains($0) ? $0 : nil }
        playCount = (try? container.decode(Int.self, forKey: .playCount)).flatMap { $0 >= 0 ? $0 : nil }
    }

    fileprivate var isEmpty: Bool { progressRatio == nil && playCount == nil }
}

/// A card of a row of collections (`section_type: collection_posters`).
nonisolated struct CollectionCard: Identifiable, Equatable, Sendable {
    let id: String
    /// `library` for a server collection, `user` for a personal one.
    let source: String
    let title: String
    let posterURL: URL?
    let itemCount: Int
}

extension CollectionCard: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id
        case source
        case title
        case posterURL = "poster_url"
        case itemCount = "item_count"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        posterURL = (try container.decodeIfPresent(String.self, forKey: .posterURL)).flatMap(URL.init(string:))
        itemCount = try container.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
    }
}
