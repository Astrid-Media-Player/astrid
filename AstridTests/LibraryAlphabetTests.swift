//
//  LibraryAlphabetTests.swift
//  Astrid
//
//  Library sorting, seek-based alphabet jumps and letter index requests.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
@Suite("Library alphabet navigation")
struct LibraryAlphabetTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    @Test
    func theLibraryGridSendsSortFilterAndSeekForAJump() async throws {
        let sent = try await WireRecorder.capture { client, scope in
            _ = try? await client.catalogPage(
                LibraryCatalogPageRequest(
                    source: .library(libraryID: "7", kind: .movies),
                    filters: [LibraryFilter(kind: .genre, value: "Science Fiction")],
                    sort: LibrarySort(field: .title, order: .desc),
                    limit: 60,
                    seek: 72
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
        #expect(fields["sort"] == "-title")
        #expect(fields["order"] == nil)
        #expect(fields["seek"] == "72")
        #expect(fields["cursor"] == nil)
    }

    @Test
    func librarySortUsesTheCatalogSortPrefixAndLettersUseOrder() throws {
        #expect(LibrarySort.titleAscending.queryItems.map(\.value) == ["title"])
        #expect(LibrarySort(field: .title, order: .desc).queryItems.map(\.value) == ["-title"])
        #expect(LibrarySort(field: .addedAt, order: .desc).queryItems.map(\.value) == ["-added_at"])
        #expect(LibrarySort(field: .addedAt, order: .asc).queryItems.map(\.value) == ["added_at"])
        #expect(LibrarySort(field: .progress, order: .desc).queryItems.map(\.value) == ["-progress"])
        #expect(LibrarySort(field: .plays, order: .desc).queryItems.map(\.value) == ["-plays"])
    }

    @Test
    func catalogLetterIndexPostsTheLibraryFiltersAndOrder() async throws {
        let request = try await WireRecorder.capture { client, scope in
            _ = try? await client.catalogLetterIndex(
                libraryID: "7",
                kind: .tvShows,
                filters: [LibraryFilter(kind: .genre, value: "Science Fiction")],
                order: .desc,
                scope
            )
        }
        #expect(request.method == "POST")
        #expect(request.url.path == "/api/v2/catalog/letters")
        let body = try #require(request.bodyJSON)
        #expect(body["library_id"] as? String == "7")
        #expect(body["type"] as? String == "series")
        #expect(body["match"] as? String == "all")
        #expect(body["order"] as? String == "desc")
        let groups = try #require(body["groups"] as? [[String: Any]])
        #expect(groups.count == 1)
        #expect(groups[0]["match"] as? String == "all")
        let rules = try #require(groups[0]["rules"] as? [[String: Any]])
        #expect(rules[0]["field"] as? String == "genre")
        #expect(rules[0]["op"] as? String == "contains")
        #expect(rules[0]["value"] as? String == "Science Fiction")
    }

    @Test
    func catalogLettersDecodeTheContractShape() throws {
        let fixture = #"""
        {"total": 1240,
         "letters": [{"letter": "#", "count": 14, "position": 0},
                     {"letter": "A", "count": 96, "position": 14}],
         "runs": [{"letter": "#", "position": 0}, {"letter": "A", "position": 14}]}
        """#
        let letters = try JSONDecoder().decode(CatalogLetters.self, from: Data(fixture.utf8))
        #expect(letters.total == 1240)
        #expect(letters.letters.count == 2)
        #expect(letters.letters[1].letter == "A")
        #expect(letters.letters[1].count == 96)
        #expect(letters.position(of: "A") == 14)
        #expect(letters.runs == [
            CatalogLetterRun(letter: "#", position: 0),
            CatalogLetterRun(letter: "A", position: 14)
        ])
        #expect(try JSONDecoder().decode(CatalogLetters.self, from: Data("{}".utf8)).letters.isEmpty)
    }

    @Test
    func libraryCatalogModelJumpsBySeekAndPagesAroundTheWindow() async throws {
        let stub = PagingStub(total: 200)
        let filter = LibraryFilter(kind: .genre, value: "Drama")
        let sort = LibrarySort(field: .title, order: .desc)
        let model = LibraryCatalogModel(
            client: stub, source: .library(libraryID: "1", kind: .movies),
            filters: [filter], sort: sort,
            scope: { self.scope() }, posterWidth: { nil }
        )
        await model.load()
        #expect(model.items.map(\.id).prefix(2) == ["movie:0", "movie:1"])
        #expect(model.windowStart == 0)
        #expect(!model.hasEarlier)
        #expect(model.canLoadMore)
        #expect(await stub.lastRequest?.sort == sort)
        #expect(await stub.lastRequest?.filters == [filter])

        let failure = await model.jump(to: 100)
        #expect(failure == nil)
        #expect(model.windowStart == 76)
        #expect(model.items.map(\.id).prefix(2) == ["movie:76", "movie:77"])
        #expect(model.hasEarlier)
        #expect(await stub.lastRequest?.seek == 76)
        #expect(await stub.lastRequest?.sort == sort)
        #expect(await stub.lastRequest?.filters == [filter])

        await model.loadEarlierIfNeeded()
        #expect(model.windowStart == 16)
        #expect(model.items.first?.id == "movie:16")
        #expect(model.items.count == 120)
        #expect(await stub.lastRequest?.seek == 16)
        #expect(await stub.lastRequest?.filters == [filter])

        await model.loadMoreIfNeeded()
        #expect(model.items.last?.id == "movie:195")
        #expect(model.canLoadMore)

        let topFailure = await model.jump(to: 0)
        #expect(topFailure == nil)
        #expect(model.windowStart == 0)
        #expect(!model.hasEarlier)
        #expect(await stub.lastRequest?.seek == nil)

        #expect(
            LibraryCatalogModel.cacheKey(
                source: .library(libraryID: "1", kind: .movies), filters: [filter], sort: sort
            ) != LibraryCatalogModel.cacheKey(
                source: .library(libraryID: "1", kind: .movies), filters: [filter]
            )
        )
    }

    @Test
    func librarySortPayloadValidationAcceptsSupportedSortsAndRefusesBadShapes() throws {
        #expect(try WebSessionController.parseLibrarySort(nil) == .titleAscending)
        let valid: WebJSON = .object([
            "field": .string("title"), "order": .string("desc")
        ])
        #expect(
            try WebSessionController.parseLibrarySort(valid)
                == LibrarySort(field: .title, order: .desc)
        )
        let addedAt: WebJSON = .object([
            "field": .string("added_at"), "order": .string("desc")
        ])
        #expect(
            try WebSessionController.parseLibrarySort(addedAt)
                == LibrarySort(field: .addedAt, order: .desc)
        )
        for field in [LibrarySortField.progress, .plays] {
            let payload: WebJSON = .object(["field": .string(field.rawValue), "order": .string("desc")])
            #expect(try WebSessionController.parseLibrarySort(payload) == LibrarySort(field: field, order: .desc))
        }
        let invalid: [WebJSON] = [
            .string("title"),
            .object(["field": .string("title")]),
            .object(["field": .string("rating"), "order": .string("desc")]),
            .object(["field": .string("title"), "order": .string("sideways")]),
            .object(["field": .string("title"), "order": .string("asc"), "extra": .bool(true)])
        ]
        for payload in invalid {
            #expect(throws: WebBridgeError.self) {
                _ = try WebSessionController.parseLibrarySort(payload)
            }
        }
    }

    @Test
    func alphabetBridgeStatesUseTheCamelCaseShape() throws {
        let letters = WebLibraryLettersState(
            loading: .loaded,
            failure: nil,
            available: true,
            total: 12,
            letters: [WebLibraryLetter(letter: "A", count: 3, position: 0)],
            runs: [WebLibraryLetterRun(letter: "A", position: 0)]
        )
        let lettersObject = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(letters)
        ) as? [String: Any]
        #expect(lettersObject?["schema"] as? String == "library.letters.v1")
        #expect(lettersObject?["available"] as? Bool == true)
        #expect(lettersObject?["total"] as? Int == 12)
        let letter = try #require((lettersObject?["letters"] as? [[String: Any]])?.first)
        #expect(letter["letter"] as? String == "A")
        #expect(letter["count"] as? Int == 3)
        #expect(letter["position"] as? Int == 0)

        let grid = WebCatalogGridState(
            loading: .loaded, failure: nil, items: [], total: 12, totalExact: true,
            hasMore: false, isLoadingMore: false, windowStart: 4, hasEarlier: true
        )
        let gridObject = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(grid)
        ) as? [String: Any]
        #expect(gridObject?["windowStart"] as? Int == 4)
        #expect(gridObject?["hasEarlier"] as? Bool == true)
        #expect(WebBridgeCommands.libraryLetters == "library.letters")
        #expect(WebBridgeCommands.libraryJump == "library.jump")
        #expect(WebBridgeCommands.libraryEarlier == "library.earlier")
    }
}

/// A title-ordered paged catalog stub: pages by cursor, seek and limit.
private actor PagingStub: LibraryTabsReading {
    private let total: Int
    private(set) var lastRequest: LibraryCatalogPageRequest?

    init(total: Int) {
        self.total = total
    }

    func libraryCollections(libraryID: String, _ scope: ProfileScope) async throws -> LibraryCollectionsPage {
        try JSONDecoder().decode(
            LibraryCollectionsPage.self,
            from: Data(#"{"library_id": "\#(libraryID)", "groups": [], "ungrouped": {"collections": []}}"#.utf8)
        )
    }

    func catalogPage(
        _ request: LibraryCatalogPageRequest, _ scope: ProfileScope
    ) async throws -> SectionPage {
        lastRequest = request
        let start: Int
        if let cursor = request.cursor, cursor.hasPrefix("c"), let value = Int(cursor.dropFirst()) {
            start = value
        } else {
            start = request.seek ?? 0
        }
        let end = min(start + request.limit, total)
        let items = (start..<max(start, end)).map { index in
            "{\"content_id\":\"movie:\(index)\",\"type\":\"movie\",\"title\":\"Title \(index)\"}"
        }.joined(separator: ",")
        let next = end < total ? ",\"page\":{\"next_cursor\":\"c\(end)\"}" : ""
        let json = "{\"items\":[\(items)],\"total\":\(total),\"total_exact\":true\(next)}"
        return try JSONDecoder().decode(SectionPage.self, from: Data(json.utf8))
    }
}
