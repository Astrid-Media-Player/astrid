//
//  LibraryPageTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// Film and television library pages, decoded from the contract's own
/// `list_library_sections_ok` fixture.
struct LibraryPageTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let movies = Library(id: "1", name: "Movies", kind: .movies)
    private let shows = Library(id: "2", name: "TV Shows", kind: .tvShows)

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    // MARK: - The contract

    @Test
    func theOfficialLibrarySectionsFixtureDecodes() throws {
        let collection = try JSONDecoder().decode(LibrarySectionCollection.self, from: LibraryFixture.listSections)
        let row = try #require(collection.sections.first)

        #expect(collection.sections.count == 1)
        #expect(row.id == "continue_watching")
        #expect(row.sectionType == "continue_watching")
        #expect(row.title == "Continue Watching")
        #expect(row.items.map(\.title) == ["Heat"])
    }

    @Test
    func theSectionPathsAreTheDocumentedOnes() {
        #expect(
            LibraryRequestURL.sections(libraryID: "1", baseURL: base).absoluteString
                == "http://10.10.0.2:8090/api/v2/library/1/sections"
        )
        #expect(
            LibraryRequestURL.sectionItems(libraryID: "1", sectionID: "s", baseURL: base).absoluteString
                == "http://10.10.0.2:8090/api/v2/library/1/sections/s/items"
        )
    }

    /// A library id cannot escape its segment.
    @Test
    func aLibraryIdentifierCannotEscapeItsSegment() throws {
        let url = LibraryRequestURL.sections(libraryID: "a/b", baseURL: base)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.percentEncodedPath == "/api/v2/library/a%2Fb/sections")
    }

    // MARK: - Grouping

    /// The page groups rows by the server's section type, not by their titles,
    /// and keeps the server's order inside each group.
    @Test
    func rowsAreGroupedBySectionTypeInPageOrder() {
        let sections = [
            section(id: "a", type: "recently_added", title: "Recently Added"),
            section(id: "c", type: "recently_added", title: "Recently Added in Movies"),
            section(id: "d", type: "genre_pick", title: "Noir")
        ]

        let groups = LibraryModel.group(sections)

        #expect(groups.map(\.group) == [.recentlyAdded, .other])
        #expect(groups[0].rows.map(\.id) == ["a", "c"], "the server's order inside a group")
        #expect(groups[1].rows.map(\.id) == ["d"], "an unknown type still appears")
    }

    /// Continue Watching belongs to Home only: a library page never shows it,
    /// even when the server sends a `continue_watching` row.
    @Test
    func continueWatchingIsNotShownOnLibraryPages() {
        let sections = [
            section(id: "continue_watching", type: "continue_watching", title: "Continue Watching"),
            section(id: "a", type: "recently_added", title: "Recently Added")
        ]

        let groups = LibraryModel.group(sections)

        #expect(groups.map(\.group) == [.recentlyAdded])
        #expect(groups.flatMap(\.rows).map(\.id) == ["a"])
    }

    /// A section type the contract names but this build does not classify is
    /// kept as its own group, never dropped.
    @Test
    func aNewSectionTypeIsNotLost() {
        let groups = LibraryModel.group([section(id: "x", type: "seasonal_theme", title: "Holiday")])
        #expect(groups.flatMap(\.rows).map(\.id) == ["x"])
    }

    @Test
    func aRowOfCollectionsLandsUnderCollections() {
        let groups = LibraryModel.group([section(id: "c", type: "collection_posters", title: "Box sets")])
        #expect(groups.map(\.group) == [.collections])
    }

    @Test
    func anEmptyRowIsNotShown() {
        let empty = section(id: "e", type: "recently_added", title: "Recently Added", withCard: false)
        #expect(LibraryModel.group([empty]).isEmpty)
    }

    // MARK: - Loading

    @MainActor
    @Test
    func openingALibraryLoadsItsRowsWithTheProfileAndPosterWidth() async throws {
        let client = LibraryStub(
            sections: try JSONDecoder().decode(LibrarySectionCollection.self, from: LibraryFixture.listSections).sections
        )
        let model = LibraryModel(
            client: client, baseURL: base, library: movies,
            scope: { self.scope() }, posterWidth: { 264 }
        )

        await model.load()

        #expect(model.loading == .loaded)
        #expect(await client.lastLibraryID == "1")
        #expect(await client.lastPosterWidth == 264)
        #expect(await client.lastItemLimit == HomeModel.rowItemLimit)
        // The contract's library fixture carries a Continue Watching row, but
        // the page leaves it out: Continue Watching is a Home-only row.
        #expect(model.groups.isEmpty)
    }

    @MainActor
    @Test
    func filmsAndTelevisionShareTheSamePage() async throws {
        let sections = try JSONDecoder().decode(LibrarySectionCollection.self, from: LibraryFixture.listSections).sections
        var loaded: [String] = []
        for library in [movies, shows] {
            let client = LibraryStub(sections: sections)
            let model = LibraryModel(
                client: client, baseURL: base, library: library,
                scope: { self.scope() }, posterWidth: { nil }
            )
            await model.load()
            loaded.append(await client.lastLibraryID ?? "-")
            #expect(model.library.name == library.name)
        }
        #expect(loaded == ["1", "2"])
    }

    @MainActor
    @Test
    func aSessionThatHasEndedSaysSo() async {
        let client = LibraryStub(sections: [])
        let model = LibraryModel(
            client: client, baseURL: base, library: movies,
            scope: { nil }, posterWidth: { nil }
        )

        await model.load()

        guard case .failed(let failure) = model.loading else {
            Issue.record("Expected a failure, got \(model.loading)")
            return
        }
        #expect(failure.kind == .signedOut)
        #expect(await client.calls == 0)
    }

    @MainActor
    @Test
    func aServerRefusalIsReportedWithItsReason() async {
        let client = LibraryStub(sections: [], failure: .problem(
            SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/not_found",
                title: "Not Found", status: 404, detail: "", instance: ""
            )
        ))
        let model = LibraryModel(
            client: client, baseURL: base, library: movies,
            scope: { self.scope() }, posterWidth: { nil }
        )

        await model.load()

        guard case .failed(let failure) = model.loading else {
            Issue.record("Expected a failure, got \(model.loading)")
            return
        }
        #expect(failure.kind == .noAccess)
    }

    private func section(id: String, type: String, title: String, withCard: Bool = true) -> HomeSection {
        HomeSection(
            id: id,
            sectionType: type,
            title: title,
            isFeatured: false,
            isCustom: false,
            items: withCard
                ? [CatalogCard(
                    id: "movie:\(id)", kind: "movie", title: "A film", seriesTitle: nil, seriesID: nil, year: 2020,
                    overview: "", genres: [], posterURL: nil, backdropURL: nil,
                    positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
                    episodeNumber: nil, seasonNumber: nil, userState: nil
                )]
                : [],
            collections: [],
            hasMore: false
        )
    }
}

/// The contract's `list_library_sections_ok` fixture.
enum LibraryFixture {
    static let listSections = Data(#"""
    {
      "sections": [
        {
          "id": "continue_watching",
          "section_type": "continue_watching",
          "title": "Continue Watching",
          "featured": false,
          "item_limit": 20,
          "total_count": 1,
          "is_custom": false,
          "customized": false,
          "items": [
            {
              "content_id": "movie:heat-1995",
              "type": "movie",
              "title": "Heat",
              "year": 1995,
              "genres": ["Crime"],
              "status": "matched",
              "poster_url": "https://s3.example.test/poster.jpg"
            }
          ]
        }
      ]
    }
    """#.utf8)
}

/// A stand-in for the library reads.
actor LibraryStub: LibraryReading {
    private let sections: [HomeSection]
    private let failure: SiloAPIError?
    private(set) var lastLibraryID: String?
    private(set) var lastItemLimit: Int?
    private(set) var lastPosterWidth: Int?
    private(set) var calls = 0

    init(sections: [HomeSection], failure: SiloAPIError? = nil) {
        self.sections = sections
        self.failure = failure
    }

    func librarySections(
        libraryID: String,
        _ scope: ProfileScope,
        itemLimit: Int,
        posterWidth: Int?
    ) async throws -> [HomeSection] {
        calls += 1
        lastLibraryID = libraryID
        lastItemLimit = itemLimit
        lastPosterWidth = posterWidth
        if let failure { throw failure }
        return sections
    }
}
