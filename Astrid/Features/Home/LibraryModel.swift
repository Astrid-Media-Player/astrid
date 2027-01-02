//
//  LibraryModel.swift
//  Astrid
//

import Foundation
import Observation

/// A library page: the rows the server configured for this library, grouped
/// into the page's sections.
///
/// `listLibrarySections` answers the same `Section` shape as Home, so the cards
/// and rows are drawn by the same views. The contract names the section types a
/// library page uses, and Astrid groups them by that name rather than guessing
/// from titles: a row the server adds later falls into "Other rows" instead of
/// disappearing.
@MainActor
@Observable
final class LibraryModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    /// The page's headings, in the order a library page shows them.
    enum Group: Int, CaseIterable, Comparable {
        case continueWatching
        case nextUp
        case recentlyAdded
        case recentlyReleased
        case collections
        case recommendations
        case other

        var title: String {
            switch self {
            case .continueWatching: L10n.string("Continue Watching")
            case .nextUp: L10n.string("Next Up")
            case .recentlyAdded: L10n.string("Recently Added")
            case .recentlyReleased: L10n.string("Recently Released")
            case .collections: L10n.string("Collections")
            case .recommendations: L10n.string("Recommendations")
            case .other: L10n.string("More")
            }
        }

        static func < (lhs: Group, rhs: Group) -> Bool { lhs.rawValue < rhs.rawValue }

        /// The group a documented section type belongs to.
        init(sectionType: String) {
            switch sectionType.lowercased() {
            case "continue_watching": self = .continueWatching
            case "next_up": self = .nextUp
            case "recently_added": self = .recentlyAdded
            case "recently_released": self = .recentlyReleased
            case "collection_posters", "collection": self = .collections
            case "recommended", "trending", "popular":
                self = .recommendations
            default: self = .other
            }
        }
    }

    /// One heading and the rows under it.
    struct GroupedRows: Identifiable, Equatable {
        let group: Group
        let rows: [HomeSection]
        var id: Group { group }
    }

    private(set) var loading: Loading = .idle
    private(set) var groups: [GroupedRows] = []
    let library: Library
    let baseURL: URL

    @ObservationIgnored private let client: any LibraryReading
    @ObservationIgnored private let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored private let posterWidth: @MainActor () -> Int?
    @ObservationIgnored private var loadingSections: Set<String> = []

    init(
        client: any LibraryReading,
        baseURL: URL,
        library: Library,
        scope: @escaping @MainActor () async -> ProfileScope?,
        posterWidth: @escaping @MainActor () -> Int?
    ) {
        self.client = client
        self.baseURL = baseURL
        self.library = library
        self.scope = scope
        self.posterWidth = posterWidth
    }

    /// Reads the page again, for a "Try again" after a failure.
    func reload() async {
        loading = .idle
        groups = []
        await load()
    }

    /// Reads the same page into a new model (`CatalogPage`).
    func reread() async -> LibraryModel? {
        let fresh = LibraryModel(
            client: client, baseURL: baseURL, library: library, scope: scope, posterWidth: posterWidth
        )
        await fresh.load()
        return fresh
    }

    /// Reads the page. Rows arrive with their cards in the same answer, so
    /// there is nothing to fill in afterwards; a row without cards is fetched
    /// on its own, as on Home.
    func load() async {
        guard loading != .loaded else { return }
        loading = .loading
        guard let scope = await scope() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            let sections = try await client.librarySections(
                libraryID: library.id, scope, itemLimit: HomeModel.rowItemLimit, posterWidth: posterWidth()
            )
            // A library page's rows follow the library's own name ("Recently
            // Added Films" in a "Films" library).
            let terminology = LibraryTerminology(libraries: [library])
            groups = Self.group(sections.map { $0.withDisplayTitle(terminology) })
            loading = .loaded
            HomeLog.libraryLoaded(library: library.id, rows: groups.reduce(0) { $0 + $1.rows.count })
        } catch {
            loading = .failed(Self.failure(for: error))
        }
    }

    /// The rows grouped by the server's section type, empty rows dropped and
    /// the server's order kept inside each group.
    ///
    /// Continue Watching belongs to Home only. Silo gives every video library
    /// page a `continue_watching` row by default, but Astrid leaves it out
    /// here so the library pages never show it.
    ///
    /// Pure: no UI state is touched, so it runs off the main actor.
    nonisolated static func group(_ sections: [HomeSection]) -> [GroupedRows] {
        let buckets = Dictionary(grouping: sections.filter { !$0.isEmpty && !isHomeOnly($0) }) {
            Group(sectionType: $0.sectionType)
        }
        return Group.allCases
            .compactMap { group in
                guard let rows = buckets[group], !rows.isEmpty else { return nil }
                return GroupedRows(group: group, rows: rows)
            }
    }

    /// A row that only exists on Home, never on a library page.
    nonisolated static func isHomeOnly(_ section: HomeSection) -> Bool {
        section.sectionType.lowercased() == "continue_watching"
    }

    /// A failure in the terms the screen shows it: one classifier for every
    /// page, so two screens never word the same fault differently.
    private static func failure(for error: Error) -> LoadFailure {
        LoadFailure.describe(error)
    }
}

/// The library reads Astrid makes.
nonisolated protocol LibraryReading: Sendable {
    /// `listLibrarySections`: the library's rows, each with its cards.
    func librarySections(
        libraryID: String,
        _ scope: ProfileScope,
        itemLimit: Int,
        posterWidth: Int?
    ) async throws -> [HomeSection]
}

extension HomeClient: LibraryReading {
    /// `listLibrarySections` answers a collection envelope, not a layout, and
    /// every row carries its cards unless `item_limit` caps it.
    func librarySections(
        libraryID: String,
        _ scope: ProfileScope,
        itemLimit: Int,
        posterWidth: Int?
    ) async throws -> [HomeSection] {
        var components = URLComponents(
            url: LibraryRequestURL.sections(libraryID: libraryID, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        var query = [URLQueryItem(name: "item_limit", value: String(itemLimit))]
        if let posterWidth {
            query.append(URLQueryItem(name: "poster_width", value: String(posterWidth)))
        }
        components?.queryItems = query
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        let collection = try await get(url, scope: scope, decoding: LibrarySectionCollection.self)
        return await namingEpisodeGroups(in: collection.sections, scope: scope, libraryID: libraryID)
    }
}

/// The `listLibrarySections` envelope.
nonisolated struct LibrarySectionCollection: Decodable, Sendable {
    let sections: [HomeSection]

    private enum CodingKeys: String, CodingKey {
        case sections
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sections = try container.decodeIfPresent([HomeSection].self, forKey: .sections) ?? []
    }
}
