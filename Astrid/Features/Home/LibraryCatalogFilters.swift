//
//  LibraryCatalogFilters.swift
//  Astrid
//

import Foundation

// MARK: - Catalog filters

/// One criterion applied to a library's paged title grid.
///
/// `genre` has a query parameter of its own (an implicit `contains` rule), and
/// `year` is a `year_min` to `year_max` range of one year. The others go in
/// `groups`, Silo's structured rules, under these field names.
nonisolated struct LibraryFilter: Equatable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case genre
        case author, narrator, series
        case year
        case contentRating = "content_rating"
        case resolution
        case audioLanguage = "audio_language"
        case subtitleLanguage = "subtitle_language"
    }

    let kind: Kind
    let value: String

    var cacheKey: String { "\(kind.rawValue)=\(value)" }

    /// The release year of a `year` filter. Nil for any other kind, and for a
    /// value that is not a plain four-digit year.
    var year: Int? {
        guard kind == .year, let year = Int(value), (1000...9999).contains(year), String(year) == value else {
            return nil
        }
        return year
    }

    static func queryItems(for filters: [LibraryFilter]) throws -> [URLQueryItem] {
        var items = filters.filter { $0.kind == .genre }.map { URLQueryItem(name: "genre", value: $0.value) }
        for year in filters.compactMap(\.year) {
            items.append(URLQueryItem(name: "year_min", value: String(year)))
            items.append(URLQueryItem(name: "year_max", value: String(year)))
        }
        let groups = filters.filter { $0.kind != .genre && $0.kind != .year }.map(\.ruleGroup)
        guard !groups.isEmpty else { return items }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return items + [URLQueryItem(name: "groups", value: String(bytes: try encoder.encode(groups), encoding: .utf8))]
    }
}

/// `getCatalogFilters`: the filter values available in a scope, by criterion.
nonisolated struct CatalogFilterOptions: Decodable, Equatable, Sendable {
    let genres: [String]
    var contentRatings: [String] = []
    var resolutions: [String] = []
    var audioLanguages: [String] = []
    var subtitleLanguages: [String] = []

    private enum CodingKeys: String, CodingKey {
        case genres
        case contentRatings = "content_ratings"
        case technical
    }

    private enum TechnicalKeys: String, CodingKey {
        case resolutions
        case audioLanguages = "audio_languages"
        case subtitleLanguages = "subtitle_languages"
    }

    init(genres: [String]) {
        self.genres = genres
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        genres = try container.decodeIfPresent([String].self, forKey: .genres) ?? []
        contentRatings = try container.decodeIfPresent([String].self, forKey: .contentRatings) ?? []
        guard container.contains(.technical), try !container.decodeNil(forKey: .technical) else { return }
        let technical = try container.nestedContainer(keyedBy: TechnicalKeys.self, forKey: .technical)
        resolutions = try technical.decodeIfPresent([String].self, forKey: .resolutions) ?? []
        audioLanguages = try technical.decodeIfPresent([String].self, forKey: .audioLanguages) ?? []
        subtitleLanguages = try technical.decodeIfPresent([String].self, forKey: .subtitleLanguages) ?? []
    }
}

/// How a library's title grid is ordered. `listCatalogItems` takes one
/// `sort` parameter (`field` ascending, `-field` descending); the letters
/// query takes the field and an explicit `order`.
nonisolated enum LibrarySortField: String, CaseIterable, Sendable {
    case title
    case author, narrator, series
    case addedAt = "added_at"
    case progress
    case plays
    case releaseDate = "release_date"
    case year
    case runtime
    case imdbRating = "rating_imdb"
    case resolution
    case bitrate
}

nonisolated enum LibrarySortOrder: String, Sendable {
    case asc
    case desc
}

nonisolated struct LibrarySort: Equatable, Hashable, Sendable {
    let field: LibrarySortField
    let order: LibrarySortOrder

    static let titleAscending = LibrarySort(field: .title, order: .asc)

    var isTitle: Bool { field == .title }
    var cacheKey: String { "\(field.rawValue):\(order.rawValue)" }

    /// The `sort` query value: the field, with a leading `-` for descending.
    var sortParameter: String {
        order == .desc ? "-\(field.rawValue)" : field.rawValue
    }

    var queryItems: [URLQueryItem] {
        [URLQueryItem(name: "sort", value: sortParameter)]
    }
}

/// One JSON value in a catalog query rule. A year rule carries a number and the
/// other criteria strings; future ones can carry booleans without changing the wire
/// envelope.
nonisolated enum CatalogRuleValue: Equatable, Sendable, Encodable {
    case string(String)
    case int(Int)
    case bool(Bool)

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        }
    }
}

nonisolated struct CatalogQueryRuleBody: Encodable, Equatable, Sendable {
    let field: String
    let operation: String
    let value: CatalogRuleValue

    private enum CodingKeys: String, CodingKey {
        case field
        case operation = "op"
        case value
    }
}

nonisolated struct CatalogQueryGroupBody: Encodable, Equatable, Sendable {
    let match: String
    let rules: [CatalogQueryRuleBody]
}

extension LibraryFilter {
    /// The structured rule group `queryCatalogLetters` takes for this filter.
    var ruleGroup: CatalogQueryGroupBody {
        CatalogQueryGroupBody(
            match: "all",
            rules: [CatalogQueryRuleBody(
                field: kind.rawValue,
                operation: kind == .genre ? "contains" : "is",
                value: year.map(CatalogRuleValue.int) ?? .string(value))])
    }
}

/// `queryCatalogLetters` (`POST /api/v2/catalog/letters`): the scope, active
/// rules and title order whose letters are counted.
nonisolated struct CatalogLettersRequestBody: Encodable, Equatable, Sendable {
    let libraryID: String
    let type: String?
    let match: String
    let groups: [CatalogQueryGroupBody]
    let order: String

    private enum CodingKeys: String, CodingKey {
        case libraryID = "library_id"
        case type
        case match
        case groups
        case order
    }
}

/// One letter with titles in a title-ordered catalog result.
nonisolated struct CatalogLetter: Decodable, Equatable, Sendable {
    let letter: String
    let count: Int
    let position: Int
}

/// A consecutive run of titles under one letter. A collation can split a
/// letter's titles into more than one run.
nonisolated struct CatalogLetterRun: Decodable, Equatable, Sendable {
    let letter: String
    let position: Int
}

/// `queryCatalogLetters` answer: letters, runs covering the whole result, and
/// the exact total.
nonisolated struct CatalogLetters: Decodable, Equatable, Sendable {
    let total: Int
    let letters: [CatalogLetter]
    let runs: [CatalogLetterRun]

    private enum CodingKeys: String, CodingKey {
        case total
        case letters
        case runs
    }

    init(total: Int, letters: [CatalogLetter], runs: [CatalogLetterRun]) {
        self.total = total
        self.letters = letters
        self.runs = runs
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        total = try container.decodeIfPresent(Int.self, forKey: .total) ?? 0
        letters = try container.decodeIfPresent([CatalogLetter].self, forKey: .letters) ?? []
        runs = try container.decodeIfPresent([CatalogLetterRun].self, forKey: .runs) ?? []
    }

    func position(of letter: String) -> Int? {
        letters.first { $0.letter == letter }?.position
    }
}

/// One page request for a catalog grid: its source, active filters and the
/// paging/artwork inputs. Kept as one value so the reading protocol stays
/// stable as filters grow.
nonisolated struct LibraryCatalogPageRequest: Equatable, Sendable {
    let source: CatalogGridSource
    var filters: [LibraryFilter] = []
    var sort: LibrarySort = .titleAscending
    var cursor: String?
    var limit: Int
    var posterWidth: Int?
    /// Zero-based list position for a title-ordered jump (`seek`).
    var seek: Int?

    init(
        source: CatalogGridSource,
        filters: [LibraryFilter] = [],
        sort: LibrarySort = .titleAscending,
        cursor: String? = nil,
        limit: Int,
        posterWidth: Int? = nil,
        seek: Int? = nil
    ) {
        self.source = source
        self.filters = filters
        self.sort = sort
        self.cursor = cursor
        self.limit = limit
        self.posterWidth = posterWidth
        self.seek = seek
    }
}
