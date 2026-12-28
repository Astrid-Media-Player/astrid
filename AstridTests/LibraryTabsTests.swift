//
//  LibraryTabsTests.swift
//  Astrid
//
//  The library page's tabs beside Recommended: the Library tab's paged
//  catalog, and the Collections tab's grouped collections and a collection's
//  titles.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
@Suite("Library tabs")
struct LibraryTabsTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    @Test
    func collectionsDecodeGroupsAndUngroupedCards() throws {
        let json = #"""
        {"library_id": "1",
         "groups": [{"id": "g1", "kind": "admin", "name": "Franchises",
                     "collections": [{"id": "c1", "title": "Harry Potter", "poster_url": "http://img/p.jpg", "item_count": 8}]}],
         "ungrouped": {"collections": [{"id": "c2", "title": "Oscars", "item_count": 1, "creator_profile_id": "p-me"}]}}
        """#
        let page = try JSONDecoder().decode(LibraryCollectionsPage.self, from: Data(json.utf8))
        #expect(page.groups.count == 1)
        #expect(page.groups[0].name == "Franchises")
        #expect(page.groups[0].kind == "admin")
        #expect(page.groups[0].collections[0].title == "Harry Potter")
        #expect(page.groups[0].collections[0].itemCount == 8)
        #expect(page.ungrouped[0].title == "Oscars")
        #expect(page.ungrouped[0].creatorProfileID == "p-me")
    }

    @Test
    func libraryCollectionsModelLoadsThroughTheClient() async {
        let stub = TabsStub()
        let model = LibraryCollectionsModel(client: stub, libraryID: "1", scope: { self.scope() })
        await model.load()
        #expect(model.loading == .loaded)
        #expect(model.page?.groups.count == 1)
        #expect(await stub.lastCollectionsLibrary == "1")
    }

    @Test
    func theLibraryTabPagesTheLibrariesTitles() async {
        let stub = TabsStub()
        let model = LibraryCatalogModel(
            client: stub, source: .library(libraryID: "1", kind: .movies),
            scope: { self.scope() }, posterWidth: { nil }
        )
        await model.load()
        #expect(model.items.map(\.id) == ["movie:1"])
        #expect(model.canLoadMore)
        await model.loadMoreIfNeeded()
        #expect(model.items.map(\.id) == ["movie:1", "movie:2"])
        #expect(!model.canLoadMore)
        #expect(await stub.lastCatalogSource == .library(libraryID: "1", kind: .movies))
    }

    @Test
    func aCollectionsTitlesUseTheCollectionsCatalogSource() async {
        let stub = TabsStub()
        let model = LibraryCatalogModel(
            client: stub, source: .collection(collectionID: "c1", source: "user"),
            scope: { self.scope() }, posterWidth: { nil }
        )
        await model.load()
        #expect(await stub.lastCatalogSource == .collection(collectionID: "c1", source: "user"))
        #expect(model.items.count == 1)
    }

    @Test
    func theLibraryTabPassesItsFiltersToTheCatalog() async {
        let stub = TabsStub()
        let filter = LibraryFilter(kind: .genre, value: "Science Fiction")
        let model = LibraryCatalogModel(
            client: stub, source: .library(libraryID: "1", kind: .movies), filters: [filter],
            scope: { self.scope() }, posterWidth: { nil }
        )
        await model.load()
        #expect(await stub.lastFilters == [filter])
        #expect(model.filters == [filter])
        #expect(
            LibraryCatalogModel.cacheKey(
                source: .library(libraryID: "1", kind: .movies), filters: [filter]
            ) != LibraryCatalogModel.cacheKey(
                source: .library(libraryID: "1", kind: .movies), filters: []
            )
        )
    }

    @Test
    func theLibraryGridRequestsTheLibrarysMediaType() async throws {
        let sent = try await WireRecorder.capture { client, scope in
            _ = try? await client.catalogPage(
                LibraryCatalogPageRequest(
                    source: .library(libraryID: "7", kind: .tvShows), limit: 60
                ),
                scope
            )
        }
        let url = sent.url
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let fields = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        #expect(url.path == "/api/v2/catalog")
        #expect(fields["library_id"] == "7")
        #expect(fields["type"] == "series")
        #expect(fields["limit"] == "60")
        #expect(fields["sort"] == "title")
        #expect(fields["order"] == nil)
    }

    @Test
    func aCollectionsGridRequestsTheCollectionSource() async throws {
        let sent = try await WireRecorder.capture { client, scope in
            _ = try? await client.catalogPage(
                LibraryCatalogPageRequest(
                    source: .collection(collectionID: "c-1", source: "user"), limit: 60
                ),
                scope
            )
        }
        let url = sent.url
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let fields = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        #expect(fields["source"] == "user_collection")
        #expect(fields["collection_id"] == "c-1")
    }

    @Test
    func theLibraryGridSendsTheGenreFilterToTheServer() async throws {
        let sent = try await WireRecorder.capture { client, scope in
            _ = try? await client.catalogPage(
                LibraryCatalogPageRequest(
                    source: .library(libraryID: "7", kind: .movies),
                    filters: [LibraryFilter(kind: .genre, value: "Science Fiction")],
                    limit: 60
                ),
                scope
            )
        }
        let url = sent.url
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let fields = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        #expect(url.path == "/api/v2/catalog")
        #expect(fields["library_id"] == "7")
        #expect(fields["type"] == "movie")
        #expect(fields["genre"] == "Science Fiction")
    }

    @Test
    func theOtherFiltersAreSentAsRules() throws {
        let items = try LibraryFilter.queryItems(for: [
            LibraryFilter(kind: .audioLanguage, value: "fr"), LibraryFilter(kind: .genre, value: "Drama"),
            LibraryFilter(kind: .resolution, value: "2160p")
        ])
        #expect(items == [
            URLQueryItem(name: "genre", value: "Drama"),
            URLQueryItem(name: "groups", value:
                #"[{"match":"all","rules":[{"field":"audio_language","op":"is","value":"fr"}]},"#
                    + #"{"match":"all","rules":[{"field":"resolution","op":"is","value":"2160p"}]}]"#)
        ])
        #expect(LibrarySort(field: .releaseDate, order: .desc).sortParameter == "-release_date")
    }

    @Test
    func aYearFilterIsAOneYearRangeBesideTheOtherFilters() throws {
        let year = LibraryFilter(kind: .year, value: "2019")
        #expect(try LibraryFilter.queryItems(for: [year, LibraryFilter(kind: .genre, value: "Drama")]) == [
            URLQueryItem(name: "genre", value: "Drama"),
            URLQueryItem(name: "year_min", value: "2019"),
            URLQueryItem(name: "year_max", value: "2019")
        ])
        #expect(year.ruleGroup == CatalogQueryGroupBody(
            match: "all", rules: [CatalogQueryRuleBody(field: "year", operation: "is", value: .int(2019))]))
    }

    @Test(arguments: ["0", "999", "10000", "-2019", "+2019", "02019", " 2019", "2019.5", "MMXIX"])
    func aYearFilterRefusesAnythingButAFourDigitYear(value: String) {
        #expect(throws: WebBridgeError.self) {
            _ = try WebSessionController.parseLibraryFilters(
                .array([.object(["kind": .string("year"), "value": .string(value)])]))
        }
    }

    @Test
    func catalogFilterOptionsRequestsTheLibraryScopeAndDecodesTheFixture() async throws {
        // Mirrors contracts/api/v2/fixtures/get_catalog_filters_ok.json.
        let fixture = #"""
        {"genres": ["Crime"], "studios": [], "networks": [], "countries": [],
         "original_languages": [], "content_ratings": [], "authors": ["Frank Herbert"],
         "narrators": [], "series": [],
         "technical": {"resolutions": ["2160p"], "audio_languages": [], "subtitle_languages": ["en"]}}
        """#
        let sent = try await WireRecorder.capture(response: .json(200, fixture)) { client, scope in
            let options = try await client.catalogFilterOptions(libraryID: "7", kind: .tvShows, scope)
            #expect(options.genres == ["Crime"])
            #expect(options.resolutions == ["2160p"])
            #expect(options.subtitleLanguages == ["en"])
        }
        let url = sent.url
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let fields = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        #expect(url.path == "/api/v2/catalog/filters")
        #expect(fields["source"] == "query")
        #expect(fields["library_id"] == "7")
        #expect(fields["type"] == "series")
        #expect(fields["skip_technical"] == nil)

        #expect(try JSONDecoder().decode(CatalogFilterOptions.self, from: Data("{}".utf8)).genres.isEmpty)
    }

    @Test
    func libraryFilterPayloadValidationAcceptsGenreAndRefusesBadShapes() throws {
        let valid: WebJSON = .array([
            .object(["kind": .string("genre"), "value": .string("Drama")])
        ])
        #expect(
            try WebSessionController.parseLibraryFilters(valid)
                == [LibraryFilter(kind: .genre, value: "Drama")]
        )
        #expect(try WebSessionController.parseLibraryFilters(nil).isEmpty)
        #expect(
            try WebSessionController.parseLibraryFilters(
                .array([.object(["kind": .string("year"), "value": .string("2019")])]))
                == [LibraryFilter(kind: .year, value: "2019")]
        )

        let invalid: [WebJSON] = [
            .string("genre"),
            .array([.string("Drama")]),
            .array([.object(["kind": .string("decade"), "value": .string("2020")])]),
            .array([.object(["kind": .string("genre"), "value": .string("  ")])]),
            .array([.object(["kind": .string("genre")])]),
            .array([.object(["kind": .string("genre"), "value": .string("Drama"), "extra": .bool(true)])]),
            .array([
                .object(["kind": .string("genre"), "value": .string("Drama")]),
                .object(["kind": .string("genre"), "value": .string("Comedy")])
            ])
        ]
        for payload in invalid {
            #expect(throws: WebBridgeError.self) {
                _ = try WebSessionController.parseLibraryFilters(payload)
            }
        }
    }

    @Test
    func libraryFiltersStateUsesTheCamelCaseBridgeShape() throws {
        let state = WebLibraryFiltersState(loading: .loaded, failure: nil, options: CatalogFilterOptions(genres: ["Drama", "Comedy"]))
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any]
        #expect(object?["schema"] as? String == "library.filters.v1")
        #expect(object?["loading"] as? String == "loaded")
        #expect(object?["genres"] as? [String] == ["Drama", "Comedy"])
        #expect(object?["failure"] == nil)
        #expect(WebBridgeCommands.libraryFilters == "library.filters")
    }

}

/// A Library tabs stub: one group of collections and a two-page catalog.
private actor TabsStub: LibraryTabsReading {
    private(set) var lastCollectionsLibrary: String?
    private(set) var lastCatalogSource: CatalogGridSource?
    private(set) var lastFilters: [LibraryFilter] = []

    func libraryCollections(libraryID: String, _ scope: ProfileScope) async throws -> LibraryCollectionsPage {
        lastCollectionsLibrary = libraryID
        return try JSONDecoder().decode(LibraryCollectionsPage.self, from: Data(#"""
        {"library_id": "1", "groups": [{"id": "g1", "kind": "admin", "name": "Franchises",
         "collections": [{"id": "c1", "title": "Harry Potter", "item_count": 8}]}], "ungrouped": {"collections": []}}
        """#.utf8))
    }

    func catalogPage(
        _ request: LibraryCatalogPageRequest, _ scope: ProfileScope
    ) async throws -> SectionPage {
        lastCatalogSource = request.source
        lastFilters = request.filters
        let first = """
        {"items": [{"content_id": "movie:1", "type": "movie", "title": "One"}],
         "total": 2, "total_exact": true, "page": {"next_cursor": "c2"}}
        """
        let second = """
        {"items": [{"content_id": "movie:2", "type": "movie", "title": "Two"}],
         "total": 2, "total_exact": true}
        """
        let json = request.cursor == nil ? first : second
        return try JSONDecoder().decode(SectionPage.self, from: Data(json.utf8))
    }
}
