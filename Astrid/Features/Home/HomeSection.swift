//
//  HomeSection.swift
//  Astrid
//

import Foundation

/// One row of the acting profile's Home page, as `getHomeLayout` describes it.
///
/// A row is whatever the administrator configured and the profile arranged: the
/// server composes the page from its own sections plus the profile's overrides
/// (order, renames, hidden rows, rows the profile added) and answers the result
/// for the profile that asked. Astrid reads that result and draws it; it never
/// decides which rows exist.
nonisolated struct HomeSection: Identifiable, Equatable, Sendable {
    /// Section id, used to fetch its full list and to key the view.
    let id: String
    /// What kind of row the server built (`continue_watching`, `recently_added`,
    /// `collection_posters`, …). Kept as text: a client leaves out a kind it
    /// does not know, as it leaves out any empty row.
    let sectionType: String
    /// The row's title, already the profile's own if it renamed the row.
    let title: String
    /// `title_key`: the shared translation catalog message the server's own
    /// title comes from, when the title is the server's text rather than an
    /// administrator's or the profile's. Absent for typed titles.
    let titleKey: String?
    /// `title_args`: the values that fill the keyed message's placeholders,
    /// such as `{"library": "Films"}` for a generated library row.
    let titleArgs: [String: String]?
    /// Whether the row is the page's hero banner.
    let isFeatured: Bool
    /// Whether the row is the profile's own, rather than an administrator's.
    let isCustom: Bool
    /// Cards, empty when the row arrived without them.
    let items: [CatalogCard]
    /// Rows of collections carry their cards here instead of `items`.
    let collections: [CollectionCard]
    /// `has_more`: the row holds more cards than it answered. Sent only when
    /// the request capped the row.
    let hasMore: Bool
    /// `library_id`: the one library the row's filter names, when the viewer
    /// can open it. Absent when the filter names no library or several.
    let libraryID: String?

    /// Whether there is anything to draw. A row the server sent without cards
    /// is left out, exactly as an unknown one is.
    var isEmpty: Bool { items.isEmpty && collections.isEmpty }

    /// A copy of the row with its cards replaced, keeping everything else.
    func withItems(_ items: [CatalogCard]) -> HomeSection {
        HomeSection(
            id: id,
            sectionType: sectionType,
            title: title,
            titleKey: titleKey,
            titleArgs: titleArgs,
            isFeatured: isFeatured,
            isCustom: isCustom,
            items: items,
            collections: collections,
            hasMore: hasMore,
            libraryID: libraryID
        )
    }

    init(
        id: String,
        sectionType: String,
        title: String,
        titleKey: String? = nil,
        titleArgs: [String: String]? = nil,
        isFeatured: Bool,
        isCustom: Bool,
        items: [CatalogCard],
        collections: [CollectionCard],
        hasMore: Bool,
        libraryID: String? = nil
    ) {
        self.id = id
        self.sectionType = sectionType
        self.title = title
        self.titleKey = titleKey
        self.titleArgs = titleArgs
        self.isFeatured = isFeatured
        self.isCustom = isCustom
        self.items = items
        self.collections = collections
        self.hasMore = hasMore
        self.libraryID = libraryID
    }
}

/// A row that arrived without its cards, because the layout only includes the
/// first few rows' cards. The rest are fetched as the page scrolls.
nonisolated struct HomeSectionEntry: Identifiable, Equatable, Sendable {
    let id: String
    let sectionType: String
    let title: String
    let titleKey: String?
    let titleArgs: [String: String]?
    let isFeatured: Bool
    let isCustom: Bool
    let itemLimit: Int?
}

/// The whole page: its rows in display order, and the cards of those included.
nonisolated struct HomeLayout: Equatable, Sendable {
    let sections: [HomeSectionEntry]
    /// Rows whose cards the layout included, each exactly as the row's own
    /// endpoint answers it.
    let includedSections: [HomeSection]

    /// Rows in display order, with any cards the layout brought.
    ///
    /// The contract says a row whose cards failed to load is absent from
    /// `included_sections`, so it is still listed here and fetched on demand.
    /// Empty rows are dropped: a row with nothing to show is not drawn.
    var orderedRows: [HomeSection] {
        let included = Dictionary(uniqueKeysWithValues: includedSections.map { ($0.id, $0) })
        return sections.compactMap { entry in
            if let loaded = included[entry.id] {
                return loaded.isEmpty ? nil : loaded
            }
            // Not included yet: a placeholder with no cards, to be filled.
            let placeholder = HomeSection(
                id: entry.id,
                sectionType: entry.sectionType,
                title: entry.title,
                titleKey: entry.titleKey,
                titleArgs: entry.titleArgs,
                isFeatured: entry.isFeatured,
                isCustom: entry.isCustom,
                items: [],
                collections: [],
                hasMore: false
            )
            return placeholder
        }
    }
}

extension HomeSection: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id
        case sectionType = "section_type"
        case title
        case titleKey = "title_key"
        case titleArgs = "title_args"
        case isFeatured = "featured"
        case isCustom = "is_custom"
        case items
        case collections
        case hasMore = "has_more"
        case libraryID = "library_id"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        sectionType = try container.decodeIfPresent(String.self, forKey: .sectionType) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        titleKey = try container.decodeIfPresent(String.self, forKey: .titleKey)
        titleArgs = try container.decodeIfPresent([String: String].self, forKey: .titleArgs)
        isFeatured = try container.decodeIfPresent(Bool.self, forKey: .isFeatured) ?? false
        isCustom = try container.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
        items = try container.decodeIfPresent([CatalogCard].self, forKey: .items) ?? []
        collections = try container.decodeIfPresent([CollectionCard].self, forKey: .collections) ?? []
        hasMore = try container.decodeIfPresent(Bool.self, forKey: .hasMore) ?? false
        libraryID = try container.decodeIfPresent(String.self, forKey: .libraryID)
    }
}

extension HomeSectionEntry: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id
        case sectionType = "section_type"
        case title
        case titleKey = "title_key"
        case titleArgs = "title_args"
        case isFeatured = "featured"
        case isCustom = "is_custom"
        case itemLimit = "item_limit"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        sectionType = try container.decodeIfPresent(String.self, forKey: .sectionType) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        titleKey = try container.decodeIfPresent(String.self, forKey: .titleKey)
        titleArgs = try container.decodeIfPresent([String: String].self, forKey: .titleArgs)
        isFeatured = try container.decodeIfPresent(Bool.self, forKey: .isFeatured) ?? false
        isCustom = try container.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
        itemLimit = try container.decodeIfPresent(Int.self, forKey: .itemLimit)
    }
}

extension HomeLayout: Decodable {
    private enum CodingKeys: String, CodingKey {
        case sections
        case includedSections = "included_sections"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sections = try container.decodeIfPresent([HomeSectionEntry].self, forKey: .sections) ?? []
        includedSections = try container.decodeIfPresent([HomeSection].self, forKey: .includedSections) ?? []
    }
}
