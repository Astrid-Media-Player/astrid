//
//  WebFeatureDetailPayloads.swift
//  Astrid
//
//  The title detail, person and playback-lifecycle wire shapes, in lockstep
//  with the matching payload types in Frontend/src/bridge/types.ts.
//

import Foundation

// MARK: - Title detail

nonisolated struct WebCastMember: Codable, Equatable, Sendable {
    let name: String
    let character: String
    let order: Int
    let photoURL: String?
    let personID: String?
}

nonisolated struct WebWatchRollup: Codable, Equatable, Sendable {
    let played: Bool
    let watchedCount: Int?
    let unplayedCount: Int?
    let inProgressCount: Int?
    let isInProgress: Bool?
    let positionSeconds: Double?
    let durationSeconds: Double?
    let lastFileID: String?
}

nonisolated struct WebViewerFlags: Codable, Equatable, Sendable {
    let played: Bool
    let isFavorite: Bool
    let inWatchlist: Bool
    var isNotInterested = false
    /// The profile's own rating, 1 to 10.
    var rating: Int?
}

/// One local theme song on a title (`ThemeSong` in the item detail's
/// `themes` set).
nonisolated struct WebThemeSong: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let durationSeconds: Int
    let container: String
}

/// The item detail's inherited theme-song set (`ThemeSongSet`): the item that
/// owns the theme and its songs in the server's order.
nonisolated struct WebThemeSongSet: Codable, Equatable, Sendable {
    let ownerID: String
    let items: [WebThemeSong]
}

/// Native classification guidance for a content-rating badge tooltip.
///
/// `original` is the rating string exactly as Silo sent it; `rating` is present
/// only for a recognised label, and `possibilities` lists every supported
/// system that uses an ambiguous label (never an invented conversion).
nonisolated struct WebContentRatingDetail: Codable, Equatable, Sendable {
    let system: ContentRatingSystem
    let authority: String
    let country: String
    let medium: ContentRatingMedium
    let classification: String
    let summary: String
    let guidance: String?
    let minimumAge: Int?
    let restriction: String?
    let enforcement: ContentRatingEnforcement

    init(_ detail: ContentRatingDetail) {
        system = detail.system
        authority = detail.authority
        country = detail.country
        medium = detail.medium
        classification = detail.classification
        summary = detail.summary
        guidance = detail.guidance
        minimumAge = detail.minimumAge
        restriction = detail.restriction
        enforcement = detail.enforcement
    }
}

nonisolated struct WebContentRatingGuidance: Codable, Equatable, Sendable {
    let original: String
    let status: ContentRatingStatus
    let rating: WebContentRatingDetail?
    let possibilities: [WebContentRatingDetail]

    init(_ guidance: ContentRatingGuidance) {
        original = guidance.original
        status = guidance.status
        rating = guidance.rating.map(WebContentRatingDetail.init)
        possibilities = guidance.possibilities.map(WebContentRatingDetail.init)
    }
}

/// An extra to play (`itemID`) or a trailer to open (`url`).
nonisolated struct WebTitleClip: Codable, Equatable, Sendable {
    let title: String
    let kind: String
    var itemID: String?
    var url: String?

    init(_ extra: TitleExtra) {
        title = extra.title
        kind = extra.kind
        itemID = extra.id
    }

    init(_ trailer: TitleTrailer) {
        title = trailer.name
        kind = trailer.site
        url = trailer.url?.absoluteString
    }
}

nonisolated struct WebTitleDetailPayload: Codable, Equatable, Sendable {
    let id: String
    let kind: String
    let title: String
    let overview: String
    let tagline: String
    let genres: [String]
    var logoURL: String?
    let backdropURL: String?
    let posterURL: String?
    /// Whether `posterURL`/`backdropURL` is an episode's own still; nil when
    /// the server did not report provenance.
    var posterIsEpisodeStill: Bool?
    var backdropIsEpisodeStill: Bool?
    let runtimeMinutes: Int?
    let year: Int?
    let contentRating: String
    /// Recommended minimum viewer age from an advisory service, when present.
    var advisoryAge: Int?
    var advisorySource: String?
    let seasonCount: Int?
    let episodeCount: Int?
    /// The air/release date as the server sent it (`YYYY-MM-DD`), empty when none.
    let airDate: String
    let showStatus: String
    let seasonNumber: Int?
    let episodeNumber: Int?
    let seriesID: String?
    let seriesTitle: String
    let cast: [WebCastMember]
    let viewerState: WebViewerFlags
    let rollup: WebWatchRollup?
    let isSeries: Bool
    let isEpisode: Bool
    let hasParentSeries: Bool
    let isFullyWatched: Bool
    let isSeriesWatched: Bool
    let playItemID: String?
    let playLabel: String?
    var seriesResume: WebSeriesResume?
    let playUnavailableReason: String?
    /// The local theme songs the item inherits, when it has a set.
    let themes: WebThemeSongSet?
    /// Native interpretation of `contentRating` for its badge tooltip. Nil when
    /// the title has no content rating.
    var contentRatingGuidance: WebContentRatingGuidance?
    var extras: [WebTitleClip] = []
    var trailers: [WebTitleClip] = []
    var audiobook: WebAudiobookDetail?
    var episodeLabel: String?
}

nonisolated struct WebSeasonSummary: Codable, Equatable, Sendable {
    let id: String
    let seasonNumber: Int
    let title: String
    let episodeCount: Int
    let airDate: String
    let overview: String
    let posterURL: String?
    let isSpecials: Bool
    let isPlayed: Bool
    let rollup: WebWatchRollup?
    let label: String
    let playLabel: String
}

nonisolated struct WebEpisodeProgress: Codable, Equatable, Sendable {
    let played: Bool
    let isInProgress: Bool
    let positionSeconds: Double?
    let durationSeconds: Double?
    let fraction: Double?
    let resumePosition: Double?
}

nonisolated struct WebEpisodeSummary: Codable, Equatable, Sendable {
    let id: String
    let seasonNumber: Int
    let episodeNumber: Int
    let episodeNumberEnd: Int?
    let title: String
    let overview: String
    let runtimeMinutes: Int
    let airDate: String
    let stillURL: String?
    /// Whether `stillURL` is the episode's own still; nil when provenance is
    /// unavailable.
    var stillIsEpisodeStill: Bool?
    let seriesTitle: String
    let numbering: String
    let runtimeLabel: String
    let hasReadableFile: Bool
    let isPlayed: Bool
    /// Whether the episode is on the profile's favourites list.
    let isFavorite: Bool
    /// Whether the episode is on the profile's watchlist.
    let inWatchlist: Bool
    let progress: WebEpisodeProgress?
}

nonisolated struct WebTitleDetailState: Codable, Equatable, Sendable {
    static let schemaVersion = "title.state.v1"

    let schema: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let itemID: String
    let detail: WebTitleDetailPayload?
    let seasons: [WebSeasonSummary]
    let episodesBySeason: [String: [WebEpisodeSummary]]
    let isLoadingSeasons: Bool
    let isLoadingEpisodes: Bool
    let isLoadingCast: Bool
    let similar: [WebCatalogCard]
    let isApplyingAction: Bool
    let toast: WebToast?
    let watchedRevision: Int

    init(
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        itemID: String,
        detail: WebTitleDetailPayload?,
        seasons: [WebSeasonSummary],
        episodesBySeason: [String: [WebEpisodeSummary]],
        isLoadingSeasons: Bool,
        isLoadingEpisodes: Bool,
        isLoadingCast: Bool,
        similar: [WebCatalogCard],
        isApplyingAction: Bool,
        toast: WebToast?,
        watchedRevision: Int = 0
    ) {
        schema = Self.schemaVersion
        self.loading = loading
        self.failure = failure
        self.itemID = itemID
        self.detail = detail
        self.seasons = seasons
        self.episodesBySeason = episodesBySeason
        self.isLoadingSeasons = isLoadingSeasons
        self.isLoadingEpisodes = isLoadingEpisodes
        self.isLoadingCast = isLoadingCast
        self.similar = similar
        self.isApplyingAction = isApplyingAction
        self.toast = toast
        self.watchedRevision = watchedRevision
    }
}

nonisolated struct WebToast: Codable, Equatable, Sendable {
    let kind: String
    let message: String
    let detail: String?

    init(kind: String, message: String, detail: String? = nil) {
        self.kind = kind
        self.message = message
        self.detail = detail
    }
}

// MARK: - Person

nonisolated struct WebPersonState: Codable, Equatable, Sendable {
    static let schemaVersion = "person.state.v1"

    let schema: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let personID: String
    let knownName: String
    let person: WebPerson?
    let credits: [WebCatalogCard]

    init(
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        personID: String,
        knownName: String,
        person: WebPerson?,
        credits: [WebCatalogCard]
    ) {
        schema = Self.schemaVersion
        self.loading = loading
        self.failure = failure
        self.personID = personID
        self.knownName = knownName
        self.person = person
        self.credits = credits
    }
}

nonisolated struct WebPerson: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let biography: String
    let birthDate: String
    let birthplace: String
    let deathDate: String
    let photoURL: String?
    let lifeLine: String
    let homepage: String
    let imdbID: String
    let tmdbID: String
    let tvdbID: String
}

// MARK: - Playback lifecycle

nonisolated struct WebResumePrompt: Codable, Equatable, Sendable {
    static let schemaVersion = "playback.resume.v1"

    let schema: String
    let itemID: String
    let title: String
    let positionSeconds: Double

    init(itemID: String, title: String, positionSeconds: Double) {
        schema = Self.schemaVersion
        self.itemID = itemID
        self.title = title
        self.positionSeconds = positionSeconds
    }
}

nonisolated struct WebPlaybackFailure: Codable, Equatable, Sendable {
    static let schemaVersion = "playback.failure.v1"

    let schema: String
    let message: String
    /// What could not be played, when known.
    let title: String?

    init(message: String, title: String? = nil) {
        self.title = title
        schema = Self.schemaVersion
        self.message = message
    }
}

/// `playback.stopped`: the stopped session's final sample has been written.
/// Mirrored as `PlaybackStoppedPayload` in Frontend/src/bridge/types.ts.
nonisolated struct WebPlaybackStoppedPayload: Codable, Equatable, Sendable {
    static let schemaVersion = "playback.stopped.v1"

    let schema: String
    /// The item that was playing (its `content_id`), when one is known.
    let itemID: String?
    /// The show the item belongs to (an episode's series), when one is known.
    let seriesID: String?

    init(itemID: String? = nil, seriesID: String? = nil) {
        schema = Self.schemaVersion
        self.itemID = itemID
        self.seriesID = seriesID
    }
}

/// `playback.progressChanged`: another playback's stop wrote watch state on
/// the server (`user_state.changed` with `playback_stopped: true` on the
/// `user_state` channel). Continue Watching is re-read from this event.
/// Mirrored as `PlaybackProgressChangedPayload` in Frontend/src/bridge/types.ts.
nonisolated struct WebPlaybackProgressChangedPayload: Codable, Equatable, Sendable {
    static let schemaVersion = "playback.progressChanged.v1"

    let schema: String
    /// The movie or episode that was playing, when the event names one.
    let itemID: String?
    /// The episode's series, when the event names one.
    let seriesID: String?
    /// Always true: the event is only emitted for a playback stop.
    let playbackStopped: Bool

    init(itemID: String? = nil, seriesID: String? = nil, playbackStopped: Bool = true) {
        schema = Self.schemaVersion
        self.itemID = itemID
        self.seriesID = seriesID
        self.playbackStopped = playbackStopped
    }
}

nonisolated struct WebNavigation: Codable, Equatable, Sendable {
    static let schemaVersion = "navigation.v1"

    let schema: String
    let itemID: String

    init(itemID: String) {
        schema = Self.schemaVersion
        self.itemID = itemID
    }
}

/// A title's catalog facts changed on the server (a match applied moved an
/// item's identity, or a metadata edit saved): screens showing it re-read it.
/// Mirrored as `TitleChangedPayload` in Frontend/src/bridge/types.ts.
nonisolated struct WebTitleChangedPayload: Codable, Equatable, Sendable {
    static let schemaVersion = "catalog.titleChanged.v1"

    let schema: String
    /// The item before the change.
    let itemID: String
    /// The item's current identity when it moved (a match re-anchored it);
    /// absent when it kept its ID.
    let contentID: String?

    init(itemID: String, contentID: String? = nil) {
        schema = Self.schemaVersion
        self.itemID = itemID
        self.contentID = contentID
    }
}

/// One item's artwork changed through the metadata editor's Images tab.
/// Carries the item's freshly signed artwork URLs (already cache-busted with
/// the item's revision token) so every mounted representation of that item —
/// poster grids, rows, the title page, season cards, episode stills — swaps to
/// the new image at once. No other item is touched and nothing is re-read.
/// Mirrored as `ArtworkChangedPayload` in Frontend/src/bridge/types.ts.
nonisolated struct WebArtworkChangedPayload: Codable, Equatable, Sendable {
    static let schemaVersion = "catalog.artworkChanged.v1"

    let schema: String
    let itemID: String
    /// The item's fresh poster URL (for a season its poster, for an episode
    /// its still), already carrying the revision token. Absent when the slot
    /// that changed was not the poster.
    let posterURL: String?
    /// The item's fresh backdrop URL, already carrying the revision token.
    /// Absent when the slot that changed was not the backdrop.
    let backdropURL: String?
    /// The item's fresh still URL (episodes), already carrying the revision
    /// token. Absent when the slot that changed was not the still.
    let stillURL: String?
    /// The monotonic revision token for this item: every artwork URL for it
    /// carries it, and an unchanged URL is still reloaded because of it.
    let revision: Int
    /// The slot that changed: `poster`, `backdrop`, `logo` or `still`.
    let slot: String

    init(
        itemID: String,
        posterURL: String?,
        backdropURL: String?,
        stillURL: String?,
        revision: Int,
        slot: String
    ) {
        schema = Self.schemaVersion
        self.itemID = itemID
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.stillURL = stillURL
        self.revision = revision
        self.slot = slot
    }
}

// MARK: - Native menu commands

/// A command chosen from the native macOS menu bar for the hosted interface:
/// `settings`, `switchProfile` or `signOut`. Mirrored as `AppCommandPayload` in
/// Frontend/src/bridge/types.ts.
nonisolated struct WebAppCommandPayload: Codable, Equatable, Sendable {
    static let schemaVersion = "app.command.v1"

    let schema: String
    /// `settings`, `switchProfile` or `signOut`.
    let command: String

    init(command: String) {
        schema = Self.schemaVersion
        self.command = command
    }
}
