//
//  WebMetadataEditPayloads.swift
//  Astrid
//
//  The metadata editor wire shapes, in lockstep with the matching payload
//  types in Frontend/src/bridge/types.ts.
//

import Foundation

/// The editable metadata fields as the dialog shows them; mirrors
/// `MetadataDraftPayload` in the TypeScript contract.
nonisolated struct WebMetadataDraft: Codable, Equatable, Sendable {
    let title: String
    let sortTitle: String
    let originalTitle: String
    let overview: String
    let tagline: String
    let year: String
    let releaseDate: String
    let firstAirDate: String
    let lastAirDate: String
    let airDate: String
    let airTime: String
    let airTimezone: String
    let runtime: String
    let contentRating: String
    let genres: String
    let studios: String
    let networks: String
    let countries: String
    let ratingImdb: String
    let ratingTmdb: String
    let ratingRTCritic: String
    let ratingRTAudience: String
    let imdbID: String
    let tmdbID: String
    let tvdbID: String
    let seasonNumber: String
    let episodeNumber: String
    let status: String

    init(_ draft: MetadataEditDraft) {
        title = draft.title
        sortTitle = draft.sortTitle
        originalTitle = draft.originalTitle
        overview = draft.overview
        tagline = draft.tagline
        year = draft.year
        releaseDate = draft.releaseDate
        firstAirDate = draft.firstAirDate
        lastAirDate = draft.lastAirDate
        airDate = draft.airDate
        airTime = draft.airTime
        airTimezone = draft.airTimezone
        runtime = draft.runtime
        contentRating = draft.contentRating
        genres = draft.genres
        studios = draft.studios
        networks = draft.networks
        countries = draft.countries
        ratingImdb = draft.ratingImdb
        ratingTmdb = draft.ratingTmdb
        ratingRTCritic = draft.ratingRTCritic
        ratingRTAudience = draft.ratingRTAudience
        imdbID = draft.imdbID
        tmdbID = draft.tmdbID
        tvdbID = draft.tvdbID
        seasonNumber = draft.seasonNumber
        episodeNumber = draft.episodeNumber
        status = draft.status
    }

    /// The reverse map, for a `metadata.edit` payload.
    var draft: MetadataEditDraft {
        var value = MetadataEditDraft()
        value.title = title
        value.sortTitle = sortTitle
        value.originalTitle = originalTitle
        value.overview = overview
        value.tagline = tagline
        value.year = year
        value.releaseDate = releaseDate
        value.firstAirDate = firstAirDate
        value.lastAirDate = lastAirDate
        value.airDate = airDate
        value.airTime = airTime
        value.airTimezone = airTimezone
        value.runtime = runtime
        value.contentRating = contentRating
        value.genres = genres
        value.studios = studios
        value.networks = networks
        value.countries = countries
        value.ratingImdb = ratingImdb
        value.ratingTmdb = ratingTmdb
        value.ratingRTCritic = ratingRTCritic
        value.ratingRTAudience = ratingRTAudience
        value.imdbID = imdbID
        value.tmdbID = tmdbID
        value.tvdbID = tvdbID
        value.seasonNumber = seasonNumber
        value.episodeNumber = episodeNumber
        value.status = status
        return value
    }
}

/// `metadata.capabilities`: whether the card menu offers "Edit Metadata…".
nonisolated struct WebMetadataCapabilities: Codable, Equatable, Sendable {
    static let schemaVersion = "metadata.capabilities.v1"

    let schema: String
    let canCurate: Bool
    let offersReset: Bool
    let offersMatchHints: Bool

    init(canCurate: Bool, offersReset: Bool, offersMatchHints: Bool) {
        schema = Self.schemaVersion
        self.canCurate = canCurate
        self.offersReset = offersReset
        self.offersMatchHints = offersMatchHints
    }
}

/// The item's metadata as the dialog's header and capability flags need it.
nonisolated struct WebMetadataItem: Codable, Equatable, Sendable {
    let id: String
    let kind: String
    let title: String
    let year: Int?
    let status: String
    let lockedFields: [Int]
    let seriesID: String?
    let seriesTitle: String
    let posterURL: String?
    /// The item's folders on disk (`folder_paths`), shown on the Match dialog
    /// so the curator can see which folder the item came from. Empty when the
    /// server omits them (a caller without file-path visibility).
    let folderPaths: [String]
    let supportsSortTitle: Bool
    let supportsContentRating: Bool
    let supportsAirDates: Bool
    let supportsNumbering: Bool
}

nonisolated struct WebMatchHint: Codable, Equatable, Sendable {
    let title: String
    let year: Int
    /// Provider IDs keyed by provider (`imdb`, `tmdb`, `tvdb`).
    let providerIDs: [String: String]
}

nonisolated struct WebMatchCandidate: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let year: Int
    let contentType: String
    let matchedTitle: String?
    let originalTitle: String?
    let overview: String?
    let imageURL: String?
    let providerIDs: [String: String]
    let sources: [String]
    let matchScore: Double?
    let matchReasons: [String]
    let agreementHints: [String]
}

nonisolated struct WebMatchResults: Codable, Equatable, Sendable {
    let candidates: [WebMatchCandidate]
    let truncated: Bool
}

/// One image choice for the Images tab.
nonisolated struct WebItemImage: Codable, Equatable, Sendable {
    let providerID: String
    let url: String
    let originalURL: String
    let type: String
    let language: String
    let width: Int
    let height: Int
    let rating: Double
}

/// The item's stored artwork references (`CurrentImages`).
nonisolated struct WebCurrentImages: Codable, Equatable, Sendable {
    let posterURL: String?
    let backdropURL: String?
    let logoURL: String?
    let stillURL: String?
}

/// The Images tab's state inside the metadata editor.
nonisolated struct WebMetadataImages: Codable, Equatable, Sendable {
    let loading: WebLoadingState
    /// `poster`, `backdrop`, `logo` or `still` — the slots the item's kind offers.
    let slots: [String]
    let slot: String
    let choices: [WebItemImage]
    /// Providers offering the active slot, with their choice counts.
    let providers: [WebImageProviderCount]
    let providerFilter: String?
    let textlessOnly: Bool
    let current: WebCurrentImages
    /// `original_url` applied this session for the active slot.
    let appliedURL: String?
    let selectedURL: String?
    let providerErrors: [String: String]
    let isApplying: Bool
    let error: String?
}

nonisolated struct WebImageProviderCount: Codable, Equatable, Sendable {
    let id: String
    let count: Int
}

/// `metadata.edit`: the metadata editor's state for one title.
nonisolated struct WebMetadataEditState: Codable, Equatable, Sendable {
    static let schemaVersion = "metadata.edit.v1"

    let schema: String
    let itemID: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    /// Whether this account may curate metadata (administrator or
    /// `metadata_curation`). Nil while unknown.
    let canCurate: Bool?
    /// Whether a provider reset is offered.
    let offersReset: Bool
    /// Whether scanner match hints are served.
    let offersMatchHints: Bool
    let item: WebMetadataItem?
    let draft: WebMetadataDraft?
    let hasChanges: Bool
    let isSaving: Bool
    /// `quick`, `complete` or `reset` while a refresh is queued.
    let refreshing: String?
    /// `idle`, `loadingHints`, `searching` or `applying`.
    let matchPhase: String
    let matchHint: WebMatchHint?
    let matchQuery: String
    let matchYear: String
    let matchImdbID: String
    let matchTmdbID: String
    let matchTvdbID: String
    let matchProviderIDs: [String: String]
    let matchResults: WebMatchResults?
    /// The Images tab.
    let images: WebMetadataImages
    let errorMessage: String?
    let notice: String?
    /// Set when a match moved the item to a new identity.
    let appliedContentID: String?

    init(
        itemID: String,
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        canCurate: Bool?,
        offersReset: Bool,
        offersMatchHints: Bool,
        item: WebMetadataItem?,
        draft: WebMetadataDraft?,
        hasChanges: Bool,
        isSaving: Bool,
        refreshing: String?,
        matchPhase: String,
        matchHint: WebMatchHint?,
        matchQuery: String,
        matchYear: String,
        matchImdbID: String,
        matchTmdbID: String,
        matchTvdbID: String,
        matchProviderIDs: [String: String],
        matchResults: WebMatchResults?,
        images: WebMetadataImages,
        errorMessage: String?,
        notice: String?,
        appliedContentID: String?
    ) {
        schema = Self.schemaVersion
        self.itemID = itemID
        self.loading = loading
        self.failure = failure
        self.canCurate = canCurate
        self.offersReset = offersReset
        self.offersMatchHints = offersMatchHints
        self.item = item
        self.draft = draft
        self.hasChanges = hasChanges
        self.isSaving = isSaving
        self.refreshing = refreshing
        self.matchPhase = matchPhase
        self.matchHint = matchHint
        self.matchQuery = matchQuery
        self.matchYear = matchYear
        self.matchImdbID = matchImdbID
        self.matchTmdbID = matchTmdbID
        self.matchTvdbID = matchTvdbID
        self.matchProviderIDs = matchProviderIDs
        self.matchResults = matchResults
        self.images = images
        self.errorMessage = errorMessage
        self.notice = notice
        self.appliedContentID = appliedContentID
    }
}

extension WebMatchCandidate {
    init(_ candidate: MatchCandidate, baseURL: URL? = nil) {
        id = candidate.id
        title = candidate.title
        year = candidate.year
        contentType = candidate.contentType
        matchedTitle = candidate.matchedTitle
        originalTitle = candidate.originalTitle
        overview = candidate.overview
        imageURL = ArtworkURLResolver.displayString(candidate.imageURL, against: baseURL)
        providerIDs = candidate.providerIDs
        sources = candidate.sources
        matchScore = candidate.matchScore
        matchReasons = candidate.matchReasons
        agreementHints = candidate.agreementHints
    }
}
