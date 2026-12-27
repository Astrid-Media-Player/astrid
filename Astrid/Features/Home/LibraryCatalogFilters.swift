//
//  LibraryCatalogFilters.swift
//  Astrid
//

import Foundation

// MARK: - Catalog filters

/// One criterion applied to a library's paged title grid.
///
/// The wire values mirror Silo's `listCatalogItems` filters (`genre` is an
/// implicit `{field: "genre", op: "contains"}` rule). Additional criteria can
/// be added here and mapped to their documented query parameter without
/// changing paging, caching or the bridge state shape.
nonisolated struct LibraryFilter: Equatable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case genre
    }

    let kind: Kind
    let value: String

    var cacheKey: String { "\(kind.rawValue)=\(value)" }

    var queryItem: URLQueryItem {
        switch kind {
        case .genre:
            URLQueryItem(name: "genre", value: value)
        }
    }
}

/// `getCatalogFilters`: the filter values available in a scope. Only the
/// genres are read today; unknown future members are ignored.
nonisolated struct CatalogFilterOptions: Decodable, Equatable, Sendable {
    let genres: [String]

    private enum CodingKeys: String, CodingKey {
        case genres
    }

    init(genres: [String]) {
        self.genres = genres
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        genres = try container.decodeIfPresent([String].self, forKey: .genres) ?? []
    }
}

/// How a library's title grid is ordered. `listCatalogItems` takes one
/// `sort` parameter (`field` ascending, `-field` descending); the letters
/// query takes the field and an explicit `order`.
nonisolated enum LibrarySortField: String, CaseIterable, Sendable {
    case title
    case addedAt = "added_at"
    case progress
    case plays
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

/// One JSON value in a catalog query rule. Genre rules carry strings; other
/// future criteria can carry numbers or booleans without changing the wire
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
        switch kind {
        case .genre:
            CatalogQueryGroupBody(
                match: "all",
                rules: [CatalogQueryRuleBody(field: "genre", operation: "contains", value: .string(value))]
            )
        }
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
