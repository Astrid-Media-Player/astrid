//
//  RowPaging.swift
//  Astrid
//

import Foundation

/// The section a row came from, so its full list can be paged.
///
/// Browsing a row is a catalog read with `source=section`: the contract says a
/// Home or library row "is the first page of its section", and the browse
/// resolves the row on the acting profile's `home` or `library` page. The scope
/// and the library are both required for a library row, which is why they travel
/// with the section rather than being guessed at the destination.
nonisolated struct SectionLocation: Equatable, Sendable {
    /// Which page the section is on: `home` or `library`.
    let scope: Scope
    /// The row to browse.
    let sectionID: String
    /// The library the row belongs to; required for a library row.
    let libraryID: String?

    enum Scope: String, Equatable, Sendable {
        case home
        case library
    }

    static func home(_ sectionID: String) -> SectionLocation {
        SectionLocation(scope: .home, sectionID: sectionID, libraryID: nil)
    }

    static func library(_ sectionID: String, in libraryID: String) -> SectionLocation {
        SectionLocation(scope: .library, sectionID: sectionID, libraryID: libraryID)
    }
}

/// One page of a row's full list.
nonisolated struct SectionPage: Equatable, Sendable {
    let items: [CatalogCard]
    /// Items in the whole result; an estimate unless `totalExact`.
    let total: Int
    let totalExact: Bool
    /// Absent on the last page.
    let nextCursor: String?

    /// Whether there is another page to ask for.
    var hasMore: Bool { nextCursor != nil }
}

/// `PageInfo`: the cursor state of a page. Absent on the last page.
///
/// Only `next_cursor` is kept, because it is the contract's own statement that
/// another page exists; `has_more` is not read, so the decoder names just the
/// member it uses.
nonisolated struct CatalogPageInfo: Decodable, Equatable, Sendable {
    let nextCursor: String?

    enum CodingKeys: String, CodingKey {
        case nextCursor = "next_cursor"
    }
}

extension SectionPage: Decodable {
    private enum CodingKeys: String, CodingKey {
        case items
        case total
        case totalExact = "total_exact"
        case page
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([CatalogCard].self, forKey: .items) ?? []
        total = try container.decodeIfPresent(Int.self, forKey: .total) ?? items.count
        // The contract sends `total_exact` only with a count it can vouch for,
        // so absent is read as "not vouched for".
        totalExact = try container.decodeIfPresent(Bool.self, forKey: .totalExact) ?? false
        nextCursor = try container.decodeIfPresent(CatalogPageInfo.self, forKey: .page)?.nextCursor
    }
}
