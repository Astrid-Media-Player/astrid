//
//  MetadataEditDetail.swift
//  Astrid
//
//  The admin metadata members of a catalog item (the same document
//  `getCatalogItem` answers) and the partial-edit body builder that turns a
//  draft back into `AdminItemMetadataUpdate`.
//

import Foundation

/// The metadata members the edit dialog shows, read from `CatalogItemDetail`.
/// The admin routes return the same catalog detail shape as `getCatalogItem`.
nonisolated struct MetadataAdminDetail: Equatable, Sendable {
    let id: String
    let kind: String
    let title: String
    let sortTitle: String
    let originalTitle: String
    let overview: String
    let tagline: String
    let year: Int?
    let releaseDate: String
    let firstAirDate: String
    let lastAirDate: String
    let airDate: String
    let airTime: String
    let airTimezone: String
    let runtime: Int?
    let contentRating: String
    let genres: [String]
    let studios: [String]
    let networks: [String]
    let countries: [String]
    let ratingImdb: Double?
    let ratingTmdb: Double?
    let ratingRTCritic: Int?
    let ratingRTAudience: Int?
    let imdbID: String
    let tmdbID: String
    let tvdbID: String
    let seasonNumber: Int?
    let episodeNumber: Int?
    let lockedFields: [Int]
    let status: String
    let seriesID: String?
    let seriesTitle: String
    let posterURL: String?
    /// `folder_paths`: the item's folders on disk, sent only to a caller who
    /// may curate the item's metadata. Empty when the server omits them.
    let folderPaths: [String]

    /// The target kind the server derives from the item's type: films and
    /// series (and their books) are `item` targets; seasons and episodes are
    /// their own targets.
    var supportsSortTitle: Bool {
        kind != "season" && kind != "episode"
    }

    var supportsContentRating: Bool {
        kind != "season" && kind != "episode"
    }

    var supportsAirDates: Bool {
        kind == "series" || kind == "season" || kind == "episode"
    }

    var supportsNumbering: Bool {
        kind == "season" || kind == "episode"
    }

    var isEpisode: Bool { kind == "episode" }
}

/// Decodes the admin metadata members from a `CatalogItemDetail` payload.
extension MetadataAdminDetail: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id = "content_id"
        case kind = "type"
        case title
        case sortTitle = "sort_title"
        case originalTitle = "original_title"
        case overview
        case tagline
        case year
        case releaseDate = "release_date"
        case firstAirDate = "first_air_date"
        case lastAirDate = "last_air_date"
        case airDate = "air_date"
        case airTime = "air_time"
        case airTimezone = "air_timezone"
        case runtime
        case contentRating = "content_rating"
        case genres, studios, networks, countries
        case ratingImdb = "rating_imdb"
        case ratingTmdb = "rating_tmdb"
        case ratingRTCritic = "rating_rt_critic"
        case ratingRTAudience = "rating_rt_audience"
        case imdbID = "imdb_id"
        case tmdbID = "tmdb_id"
        case tvdbID = "tvdb_id"
        case seasonNumber = "season_number"
        case episodeNumber = "episode_number"
        case lockedFields = "locked_fields"
        case status
        case seriesID = "series_id"
        case seriesTitle = "series_title"
        case posterURL = "poster_url"
        case folderPaths = "folder_paths"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        sortTitle = try container.decodeIfPresent(String.self, forKey: .sortTitle) ?? ""
        originalTitle = try container.decodeIfPresent(String.self, forKey: .originalTitle) ?? ""
        overview = try container.decodeIfPresent(String.self, forKey: .overview) ?? ""
        tagline = try container.decodeIfPresent(String.self, forKey: .tagline) ?? ""
        year = try container.decodeIfPresent(Int.self, forKey: .year)
        releaseDate = try container.decodeIfPresent(String.self, forKey: .releaseDate) ?? ""
        firstAirDate = try container.decodeIfPresent(String.self, forKey: .firstAirDate) ?? ""
        lastAirDate = try container.decodeIfPresent(String.self, forKey: .lastAirDate) ?? ""
        airDate = try container.decodeIfPresent(String.self, forKey: .airDate) ?? ""
        airTime = try container.decodeIfPresent(String.self, forKey: .airTime) ?? ""
        airTimezone = try container.decodeIfPresent(String.self, forKey: .airTimezone) ?? ""
        runtime = try container.decodeIfPresent(Int.self, forKey: .runtime)
        contentRating = try container.decodeIfPresent(String.self, forKey: .contentRating) ?? ""
        genres = try container.decodeIfPresent([String].self, forKey: .genres) ?? []
        studios = try container.decodeIfPresent([String].self, forKey: .studios) ?? []
        networks = try container.decodeIfPresent([String].self, forKey: .networks) ?? []
        countries = try container.decodeIfPresent([String].self, forKey: .countries) ?? []
        ratingImdb = try container.decodeIfPresent(Double.self, forKey: .ratingImdb)
        ratingTmdb = try container.decodeIfPresent(Double.self, forKey: .ratingTmdb)
        ratingRTCritic = try container.decodeIfPresent(Int.self, forKey: .ratingRTCritic)
        ratingRTAudience = try container.decodeIfPresent(Int.self, forKey: .ratingRTAudience)
        imdbID = try container.decodeIfPresent(String.self, forKey: .imdbID) ?? ""
        tmdbID = try container.decodeIfPresent(String.self, forKey: .tmdbID) ?? ""
        tvdbID = try container.decodeIfPresent(String.self, forKey: .tvdbID) ?? ""
        seasonNumber = try container.decodeIfPresent(Int.self, forKey: .seasonNumber)
        episodeNumber = try container.decodeIfPresent(Int.self, forKey: .episodeNumber)
        lockedFields = try container.decodeIfPresent([Int].self, forKey: .lockedFields) ?? []
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
        seriesID = try container.decodeIfPresent(String.self, forKey: .seriesID)
        seriesTitle = try container.decodeIfPresent(String.self, forKey: .seriesTitle) ?? ""
        posterURL = try container.decodeIfPresent(String.self, forKey: .posterURL)
        folderPaths = try container.decodeIfPresent([String].self, forKey: .folderPaths) ?? []
    }
}

/// Builds the partial `updateAdminItemMetadata` body from the draft and the
/// original detail: only fields that differ are sent; a field cleared to
/// empty is sent as an explicit null (the contract clears ratings, dates,
/// provider IDs (empty string clears) and ignores null on the rest).
nonisolated enum MetadataEditBuilder {
    static func body(draft: MetadataEditDraft, original: MetadataAdminDetail) -> MetadataEditBody {
        var body = MetadataEditBody()
        body.title = text(draft.title, original.title)
        if original.supportsSortTitle { body.sortTitle = text(draft.sortTitle, original.sortTitle) }
        body.originalTitle = text(draft.originalTitle, original.originalTitle)
        body.overview = text(draft.overview, original.overview)
        body.tagline = text(draft.tagline, original.tagline)
        body.year = int(draft.year, original.year)
        body.runtime = int(draft.runtime, original.runtime)
        if original.supportsContentRating {
            body.contentRating = text(draft.contentRating, original.contentRating)
        }
        body.releaseDate = text(draft.releaseDate, original.releaseDate)
        if original.supportsAirDates {
            body.firstAirDate = text(draft.firstAirDate, original.firstAirDate)
            body.lastAirDate = text(draft.lastAirDate, original.lastAirDate)
            body.airDate = text(draft.airDate, original.airDate)
            body.airTime = text(draft.airTime, original.airTime)
            body.airTimezone = text(draft.airTimezone, original.airTimezone)
        }
        body.genres = list(draft.genres, original.genres)
        body.studios = list(draft.studios, original.studios)
        body.networks = list(draft.networks, original.networks)
        body.countries = list(draft.countries, original.countries)
        body.ratingImdb = decimal(draft.ratingImdb, original.ratingImdb)
        body.ratingTmdb = decimal(draft.ratingTmdb, original.ratingTmdb)
        body.ratingRTCritic = int(draft.ratingRTCritic, original.ratingRTCritic)
        body.ratingRTAudience = int(draft.ratingRTAudience, original.ratingRTAudience)
        // IDs: an empty string clears them per the contract.
        body.imdbID = id(draft.imdbID, original.imdbID)
        body.tmdbID = id(draft.tmdbID, original.tmdbID)
        body.tvdbID = id(draft.tvdbID, original.tvdbID)
        if original.supportsNumbering {
            body.seasonNumber = int(draft.seasonNumber, original.seasonNumber)
            body.episodeNumber = int(draft.episodeNumber, original.episodeNumber)
        }
        if draft.status != original.status, !draft.status.isEmpty {
            body.status = .value(draft.status)
        }
        return body
    }

    private static func text(_ draft: String, _ original: String) -> MetadataEditBody.Field<String> {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == original { return .omit }
        return trimmed.isEmpty ? .clear : .value(trimmed)
    }

    private static func id(_ draft: String, _ original: String) -> MetadataEditBody.Field<String> {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.caseInsensitiveCompare(original) == .orderedSame { return .omit }
        return .value(trimmed)
    }

    private static func int(_ draft: String, _ original: Int?) -> MetadataEditBody.Field<Int> {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return original == nil ? .omit : .clear
        }
        guard let value = Int(trimmed) else { return .omit }
        return value == original ? .omit : .value(value)
    }

    private static func decimal(_ draft: String, _ original: Double?) -> MetadataEditBody.Field<Double> {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        if trimmed.isEmpty {
            return original == nil ? .omit : .clear
        }
        guard let value = Double(trimmed) else { return .omit }
        return value == original ? .omit : .value(value)
    }

    private static func list(_ draft: String, _ original: [String]) -> MetadataEditBody.Field<[String]> {
        let values = MetadataEditDraft.list(draft)
        if values == original { return .omit }
        return .value(values)
    }
}
