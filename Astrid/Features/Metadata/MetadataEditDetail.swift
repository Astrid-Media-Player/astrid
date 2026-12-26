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
    private(set) var lockedFields: [Int]
    let status: String
    let seriesID: String?
    let seriesTitle: String
    let posterURL: String?
    /// `folder_paths`: the item's folders on disk, sent only to a caller who
    /// may curate the item's metadata. Empty when the server omits them.
    let folderPaths: [String]

    func withLockedFields(_ fields: [Int]) -> MetadataAdminDetail {
        var copy = self
        copy.lockedFields = fields
        return copy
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
/// original detail: only the fields whose text the viewer changed are sent.
///
/// Fields are compared as the editor showed them. A stored rating of 7.952 or
/// a studio with a comma in its name does not survive being shown and read
/// back, so comparing values would send edits nobody made.
///
/// Clearing differs by field. `null` clears dates, times and ratings, and Silo
/// ignores it everywhere else, where an empty string, zero or list clears.
nonisolated enum MetadataEditBuilder {
    /// `original.lockedFields` must be current when locks change: Silo replaces
    /// the whole list.
    static func body(
        draft: MetadataEditDraft, original: MetadataAdminDetail, locks: MetadataLockChanges = .init()
    ) throws(MetadataEditProblem) -> MetadataEditBody {
        let shown = MetadataEditDraft(detail: original)
        let stored = MetadataEditField.stored(forKind: original.kind)
        let changed = Set(stored.filter { trimmed(draft[keyPath: $0.draftPath]) != trimmed(shown[keyPath: $0.draftPath]) })

        let edit = ChangedText(draft: draft, changed: changed)

        var body = MetadataEditBody()
        body.title = edit.text(.title)
        if case .value("") = body.title { throw .missingTitle }
        body.sortTitle = edit.text(.sortTitle)
        body.originalTitle = edit.text(.originalTitle)
        body.overview = edit.text(.overview)
        body.tagline = edit.text(.tagline)
        body.contentRating = edit.text(.contentRating)
        body.year = try edit.number(.year).clearingWith(0)
        body.runtime = try edit.number(.runtime).clearingWith(0)
        body.releaseDate = edit.nullable(.releaseDate)
        body.firstAirDate = edit.nullable(.firstAirDate)
        body.lastAirDate = edit.nullable(.lastAirDate)
        body.airDate = edit.nullable(.airDate)
        body.airTime = edit.nullable(.airTime)
        body.airTimezone = edit.nullable(.airTimezone)
        body.genres = edit.list(.genres, original.genres)
        body.studios = edit.list(.studios, original.studios)
        body.networks = edit.list(.networks, original.networks)
        body.countries = edit.list(.countries, original.countries)
        body.ratingImdb = try edit.decimal(.ratingImdb)
        body.ratingTmdb = try edit.decimal(.ratingTmdb)
        body.ratingRTCritic = try edit.number(.ratingRTCritic)
        body.ratingRTAudience = try edit.number(.ratingRTAudience)
        body.imdbID = edit.text(.imdbID)
        body.tmdbID = edit.text(.tmdbID)
        body.tvdbID = edit.text(.tvdbID)
        body.seasonNumber = try edit.number(.seasonNumber)
        body.episodeNumber = try edit.number(.episodeNumber)
        // A row cannot lose its number, and Silo ignores the attempt.
        for field in [body.seasonNumber, body.episodeNumber] {
            if case .clear = field { throw .missingNumber }
        }

        // An edit without its lock lasts only until the next refresh.
        let edited = Set(changed.compactMap { $0.lock(forKind: original.kind) })
        let current = Set(original.lockedFields)
        let locked = current.union(edited).union(locks.lock).subtracting(locks.unlock)
        if locked != current { body.lockedFields = .value(locked.sorted()) }
        return body
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Reads the changed fields' text as the types Silo takes.
    private struct ChangedText {
        let draft: MetadataEditDraft
        let changed: Set<MetadataEditField>

        func text(_ field: MetadataEditField) -> MetadataEditBody.Field<String> {
            changed.contains(field) ? .value(trimmed(draft[keyPath: field.draftPath])) : .omit
        }

        func nullable(_ field: MetadataEditField) -> MetadataEditBody.Field<String> {
            guard case .value(let value) = text(field) else { return .omit }
            return value.isEmpty ? .clear : .value(value)
        }

        func number(_ field: MetadataEditField) throws(MetadataEditProblem) -> MetadataEditBody.Field<Int> {
            guard case .value(let value) = text(field) else { return .omit }
            if value.isEmpty { return .clear }
            guard let number = Int(value) else { throw .notANumber(value) }
            return .value(number)
        }

        func decimal(_ field: MetadataEditField) throws(MetadataEditProblem) -> MetadataEditBody.Field<Double> {
            guard case .value(let value) = text(field) else { return .omit }
            if value.isEmpty { return .clear }
            guard let number = Double(value.replacingOccurrences(of: ",", with: ".")) else { throw .notANumber(value) }
            return .value(number)
        }

        func list(_ field: MetadataEditField, _ names: [String]) -> MetadataEditBody.Field<[String]> {
            guard case .value(let value) = text(field) else { return .omit }
            return .value(MetadataEditDraft.list(value, keeping: names))
        }
    }
}

private nonisolated extension MetadataEditBody.Field {
    /// Sends `empty` where the contract ignores `null`.
    func clearingWith(_ empty: Value) -> Self {
        if case .clear = self { return .value(empty) }
        return self
    }
}
