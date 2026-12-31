//
//  SearchTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// Search: capabilities decoding, the scope rules, the model's paging and
/// replacement, and the request the search client builds.
struct SearchTests {
    @Test
    func capabilitiesDecodeFromTheContractShape() throws {
        let data = Data(#"""
        {
          "revision": "rev-1",
          "state": "available",
          "allowed": true,
          "video_with_episodes_scope": true,
          "people_media_scope": true
        }
        """#.utf8)
        let capabilities = try JSONDecoder().decode(SearchCapabilities.self, from: data)
        #expect(capabilities.isAvailable)
        #expect(capabilities.videoWithEpisodesScope)
        #expect(capabilities.offersPeople)
    }

    @Test
    func disabledSearchOffersNothing() throws {
        let data = Data(#"{"revision": "r", "state": "disabled", "allowed": false}"#.utf8)
        let capabilities = try JSONDecoder().decode(SearchCapabilities.self, from: data)
        #expect(!capabilities.isAvailable)
        #expect(!capabilities.offersPeople)
        #expect(!capabilities.videoWithEpisodesScope)
    }

    @Test
    func scopesFollowTheVideoWithEpisodesCapability() {
        #expect(SearchMediaScope.available(serverSupportsVideoWithEpisodes: true) ==
            [.all, .video, .videoWithEpisodes, .movie, .series, .episode, .audiobook])
        #expect(SearchMediaScope.available(serverSupportsVideoWithEpisodes: false) == [.all, .video, .movie, .series, .episode, .audiobook])
        #expect(SearchMediaScope.videoWithEpisodes.wireValue(serverSupportsVideoWithEpisodes: false) == "video")
        #expect(SearchMediaScope.videoWithEpisodes.wireValue(serverSupportsVideoWithEpisodes: true) == "video_with_episodes")
        #expect(SearchMediaScope.movie.wireValue(serverSupportsVideoWithEpisodes: false) == "movie")
    }

    @Test
    func searchPageDecodesUsingTheCatalogBrowseShape() throws {
        let data = Data(#"""
        {
          "items": [
            {"content_id": "movie:heat", "kind": "movie", "title": "Heat"}
          ],
          "page": {"next_cursor": "c2", "has_more": true},
          "total": 12,
          "total_exact": true
        }
        """#.utf8)
        let page = try JSONDecoder().decode(SearchPage.self, from: data)
        #expect(page.items.map(\.id) == ["movie:heat"])
        #expect(page.nextCursor == "c2")
        #expect(page.total == 12)
        #expect(page.totalExact)
    }

    @Test
    func entryPointsAreTheDocumentedPaths() {
        #expect(SiloAPIEntryPoint.catalogSearchCapabilities.path == "/api/v2/catalog/search/capabilities")
        #expect(SiloAPIEntryPoint.listPeople.path == "/api/v2/catalog/people")
    }

    @Test
    func titleSearchIsAGetToCatalogWithQueryAndScope() async throws {
        let sent = try await WireRecorder.capture { client, scope in
            _ = try? await client.searchTitles(
                scope,
                SearchRequest(query: "heat", mediaScope: "video_with_episodes", cursor: "c2", limit: 60,
                              posterWidth: 300))
        }
        let url = sent.url
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(components.path == "/api/v2/catalog")
        #expect(sent.method == "GET")
        #expect(query["q"] == "heat")
        #expect(query["type"] == "video_with_episodes")
        #expect(query["cursor"] == "c2")
        #expect(query["limit"] == "60")
        #expect(query["poster_width"] == "300")
        #expect(sent.header("X-Profile-Id") == "p-owner")
    }

    @Test(arguments: [("S", "name_prefix=s"), ("#", "name_prefix=%23")])
    func aLetterIsSentBesideTheQuery(letter: String, parameter: String) async throws {
        let prefix = try #require(SearchLetter(letter)).namePrefix
        let sent = try await WireRecorder.capture { client, scope in
            _ = try? await client.searchTitles(
                scope, SearchRequest(query: "christmas", mediaScope: nil, limit: 60, namePrefix: prefix))
        }
        let parameters = try #require(sent.url.query(percentEncoded: true)).split(separator: "&").map(String.init)
        #expect(parameters.contains("q=christmas"))
        #expect(parameters.contains(parameter))
    }

    @Test
    func onlyTheLetterIndexGroupsAreLetters() {
        #expect(SearchLetter("A")?.rawValue == "A")
        #expect(SearchLetter("Z")?.rawValue == "Z")
        for raw in ["", "a", "É", "1", "AB", "##"] { #expect(SearchLetter(raw) == nil) }
    }
}

/// The model's state rules against a stub client.
@MainActor
struct SearchModelTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func card(_ id: String) -> CatalogCard {
        CatalogCard(
            id: id, kind: "movie", title: id, seriesTitle: nil, seriesID: nil, year: nil,
            overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
            episodeNumber: nil, seasonNumber: nil, userState: nil
        )
    }

    private func model(_ client: SearchStub) -> SearchModel {
        SearchModel(client: client, scope: { self.scope() }, posterWidth: { nil })
    }

    @Test
    func aLateMissingScopeCannotFailANewerSearch() async {
        let client = SearchStub()
        client.titles = SearchPage(items: [card("new")], nextCursor: nil, total: 1, totalExact: true)
        let gate = SuspendedRead()
        var holdNext = false
        let search = SearchModel(client: client, scope: {
            if holdNext {
                holdNext = false
                await gate.pause()
                return nil
            }
            return self.scope()
        }, posterWidth: { nil })
        await search.loadCapabilitiesIfNeeded()
        holdNext = true
        let old = Task { await search.search(query: "old") }
        await gate.waitForRead()
        await search.search(query: "new")
        await gate.release()
        await old.value

        #expect(search.query == "new")
        #expect(search.items.map(\.id) == ["new"])
        #expect(search.loading == .loaded)
    }

    @Test(arguments: [false, true])
    func previewWaitsForTypingAndClearCancelsTheWait(clearsQuery: Bool) async {
        let client = SearchStub()
        client.titles = SearchPage(items: [card("heat")], nextCursor: nil, total: 1, totalExact: true)
        let firstWait = SuspendedRead()
        let secondWait = SuspendedRead()
        var waitCount = 0
        var started: [String] = []
        let search = SearchModel(client: client, scope: { self.scope() }, posterWidth: { nil }, sleep: { delay in
            #expect(delay == .milliseconds(250))
            waitCount += 1
            let wait = waitCount == 1 ? firstWait : secondWait
            await wait.pause()
        })
        let first = Task { await search.search(query: "he", preview: true) { started.append("he") } }
        await firstWait.waitForRead()
        let second = Task { await search.search(query: "heat", preview: true) { started.append("heat") } }
        await secondWait.waitForRead()

        #expect(started.isEmpty)
        #expect(client.requests.isEmpty)
        if clearsQuery { await search.search(query: "", preview: true) }
        await secondWait.release()
        await second.value
        await firstWait.release()
        await first.value

        #expect(started == (clearsQuery ? [] : ["heat"]))
        #expect(client.requests.map(\.query) == started)
        #expect(search.loading == (clearsQuery ? .idle : .loaded))
    }

    @Test(arguments: [false, true])
    func supersededTitleRequestsAreCancelledAndLateResultsAreIgnored(clearsQuery: Bool) async {
        let client = SearchStub()
        client.capabilities = SearchCapabilities(
            allowed: true, state: "available", videoWithEpisodesScope: false, peopleMediaScope: false)
        let gate = SuspendedRead()
        client.titleGate = gate
        client.answer = { request in
            if request.query == "old" {
                #expect(Task.isCancelled)
            }
            return SearchPage(items: [self.card(request.query)], nextCursor: nil, total: 1, totalExact: true)
        }
        let search = model(client)
        let old = Task { await search.search(query: "old", genre: "Drama", letter: SearchLetter("O")) }
        await gate.waitForRead()
        if clearsQuery {
            await search.search(query: "   ")
        } else {
            await search.search(query: "new", genre: "")
        }
        await gate.release()
        await old.value

        #expect(search.query == (clearsQuery ? "" : "new"))
        #expect(search.items.map(\.id) == (clearsQuery ? [] : ["new"]))
        #expect(search.loading == (clearsQuery ? .idle : .loaded))
        #expect(search.genreFilter == nil)
        #expect(search.letterFilter == nil)
    }

    @Test
    func overlappingFacetReadsReturnOnlyTheirOwnValues() async {
        let client = SearchStub()
        let gate = SuspendedRead()
        client.facetGate = gate
        let search = model(client)
        let old = Task { await search.loadGenreFacets(matching: "old") }
        await gate.waitForRead()
        let latest = await search.loadGenreFacets(matching: "new")
        await gate.release()
        #expect(await old.value.map(\.value) == ["old"])
        #expect(latest.map(\.value) == ["new"])
    }

    @Test
    func profileScopesApplyToSuggestionsResultsAndPeople() async {
        let client = SearchStub()
        client.titles = client.more
        let search = model(client)
        _ = await search.suggestions(scope: .video)
        await search.search(query: "heat", scope: .all)
        await search.search(query: "heat", scope: .video)
        let expected: [String?] = ["video", nil, "video"]
        #expect(client.requests.map(\.mediaScope) == expected)
        #expect(client.peopleScopes == expected)
    }

    @Test
    func aQueryLoadsTitlesAndPeopleAndPagesAppendOnce() async {
        let client = SearchStub()
        client.capabilities = SearchCapabilities(
            allowed: true, state: "available", videoWithEpisodesScope: true, peopleMediaScope: true)
        client.titles = SearchPage(items: [card("a")], nextCursor: "c2", total: 2, totalExact: true)
        client.more = SearchPage(items: [card("a"), card("b")], nextCursor: nil, total: 2, totalExact: true)
        client.people = [PersonSummary(id: "p1", name: "Michael Mann", photoURL: nil)]
        let search = model(client)

        await search.search(query: "  mann  ")

        #expect(search.query == "mann")
        #expect(search.scope == .video)
        #expect(search.items.map(\.id) == ["a"])
        #expect(search.people.map(\.id) == ["p1"])
        #expect(search.canLoadMore)

        await search.loadMoreIfNeeded()

        #expect(search.items.map(\.id) == ["a", "b"])
        #expect(!search.canLoadMore)
    }

    @Test
    func aLetterNarrowsTitlesOnEveryPageAndLeavesPeopleOut() async throws {
        let client = SearchStub()
        client.people = [PersonSummary(id: "p1", name: "Sam", photoURL: nil)]
        client.answer = { request in
            request.cursor == nil
                ? SearchPage(items: [self.card("s1")], nextCursor: "c2", total: 2, totalExact: true)
                : SearchPage(items: [self.card("s2")], nextCursor: nil, total: 2, totalExact: true)
        }
        let search = model(client)
        await search.search(query: "christmas", genre: "Drama", letter: SearchLetter("S"))
        await search.loadMoreIfNeeded()

        #expect(search.items.map(\.id) == ["s1", "s2"])
        #expect(client.requests.map(\.namePrefix) == ["s", "s"])
        #expect(client.requests.map(\.genre) == ["Drama", "Drama"])
        #expect(client.requests.map(\.cursor) == [nil, "c2"])
        #expect(search.people.isEmpty)
        #expect(!client.askedForPeople)

        await search.search(query: "christmas", genre: "Drama")
        #expect(client.requests.last?.namePrefix == nil)
        #expect(search.letterFilter == nil)
        #expect(search.people.map(\.id) == ["p1"])
    }

    @Test(arguments: [true, false])
    func lettersAreOfferedOnlyWhereTheServerAppliesThePrefix(appliesPrefix: Bool) async {
        let client = SearchStub()
        client.answer = { request in
            let narrowed = request.namePrefix != nil && appliesPrefix
            return SearchPage(
                items: narrowed ? [] : [self.card("a")], nextCursor: nil, total: nil, totalExact: false)
        }
        let search = model(client)
        #expect(await !search.loadLetterFilterSupport(), "nothing to narrow yet")
        #expect(client.requests.isEmpty)

        await search.search(query: "heat", genre: "Drama")
        #expect(await search.loadLetterFilterSupport() == appliesPrefix)
        #expect(client.requests.last?.query == "heat")
        #expect(client.requests.last?.genre == nil, "older servers did apply the prefix beside a rule")

        let asked = client.requests.count
        #expect(await search.loadLetterFilterSupport() == appliesPrefix)
        #expect(client.requests.count == asked, "the answer is kept")
        #expect(search.items.map(\.id) == ["a"])
    }

    @Test
    func aFailedLetterCheckIsAskedAgain() async {
        let client = SearchStub()
        var fails = true
        client.answer = { request in
            guard request.namePrefix != nil else {
                return SearchPage(items: [self.card("a")], nextCursor: nil, total: 1, totalExact: true)
            }
            if fails { throw SiloAPIError.network(URLError(.timedOut)) }
            return SearchPage(items: [], nextCursor: nil, total: 0, totalExact: true)
        }
        let search = model(client)
        await search.search(query: "heat")
        #expect(await !search.loadLetterFilterSupport())
        fails = false
        #expect(await search.loadLetterFilterSupport())
    }

    @Test
    func aStaleCursorRestartsFromTheFirstPageAndKeepsWhatIsShown() async {
        let client = SearchStub()
        var upgraded = false
        client.answer = { request in
            switch request.cursor {
            case nil:
                return SearchPage(
                    items: [self.card("a")], nextCursor: upgraded ? "new-2" : "old-2", total: 2, totalExact: true)
            case "new-2":
                return SearchPage(items: [self.card("b")], nextCursor: nil, total: 2, totalExact: true)
            default:
                throw SiloAPIError.problem(SiloProblem(
                    type: "https://silo.example/api/v2/problems/invalid_cursor", title: "Invalid cursor",
                    status: 400, detail: "", instance: ""))
            }
        }
        let search = model(client)
        await search.search(query: "heat", letter: SearchLetter("H"))
        upgraded = true
        await search.loadMoreIfNeeded()

        #expect(search.items.map(\.id) == ["a", "b"])
        #expect(!search.canLoadMore)
        #expect(client.requests.map(\.cursor) == [nil, "old-2", nil, "new-2"])
        #expect(client.requests.allSatisfy { $0.namePrefix == "h" })
    }

    @Test
    func aServerThatRefusesEveryCursorIsNotAskedForever() async {
        let client = SearchStub()
        client.answer = { request in
            if request.cursor == nil {
                return SearchPage(items: [self.card("a")], nextCursor: "c2", total: 2, totalExact: true)
            }
            throw SiloAPIError.problem(SiloProblem(
                type: "https://silo.example/api/v2/problems/invalid_cursor", title: "Invalid cursor",
                status: 400, detail: "", instance: ""))
        }
        let search = model(client)
        await search.search(query: "heat")
        await search.loadMoreIfNeeded()

        #expect(client.requests.map(\.cursor) == [nil, "c2", nil, "c2"])
        #expect(search.items.map(\.id) == ["a"])
        #expect(!search.isLoadingMore)
        #expect(search.canLoadMore, "the viewer can try again")
    }

    @Test
    func anEmptyQueryClearsResultsWithoutSearching() async {
        let client = SearchStub()
        client.titles = SearchPage(items: [card("a")], nextCursor: nil, total: 1, totalExact: true)
        let search = model(client)
        await search.search(query: "a")

        await search.search(query: "   ")

        #expect(search.loading == .idle)
        #expect(search.items.isEmpty)
        #expect(search.query.isEmpty)
    }

    @Test
    func peopleAreRequestedOnlyWhereTheServerAdvertisesThem() async {
        let client = SearchStub()
        client.capabilities = SearchCapabilities(
            allowed: true, state: "available", videoWithEpisodesScope: false, peopleMediaScope: false)
        let search = model(client)

        await search.search(query: "heat")

        #expect(search.scope == .video, "an older server gets the conservative scope")
        #expect(search.people.isEmpty)
        #expect(!client.askedForPeople)
    }

    @Test
    func aFailedSearchReportsTheFailure() async {
        let client = SearchStub()
        client.titles = nil
        let search = model(client)

        await search.search(query: "heat")

        guard case .failed = search.loading else {
            Issue.record("Expected a failure, got \(search.loading)")
            return
        }
        #expect(search.items.isEmpty)
    }

    @Test
    func suggestionsBringTopTitlesAndPeople() async {
        let client = SearchStub()
        client.capabilities = SearchCapabilities(
            allowed: true, state: "available", videoWithEpisodesScope: true, peopleMediaScope: true)
        client.titles = SearchPage(items: [card("a")], nextCursor: nil, total: 1, totalExact: true)
        client.people = [PersonSummary(id: "p1", name: "Michael Mann", photoURL: nil)]
        let search = model(client)

        let result = await search.suggestions()

        #expect(result.topResults.map(\.id) == ["a"])
        #expect(result.people.map(\.id) == ["p1"])
        #expect(result.scopesAvailable)
    }
}

@Suite("Search scope titles")
struct SearchScopeTitlesTests {
    @Test
    func scopeTitlesFollowTheProfileLibraryNames() {
        let films = Library(id: "1", name: "Films", kind: .movies)
        let shows = Library(id: "2", name: "TV Shows", kind: .tvShows)
        let titles = SearchScopeTitles(libraries: [films, shows])
        #expect(titles.title(for: .movie) == "Films")
        #expect(titles.title(for: .series) == "TV Shows")
        #expect(titles.title(for: .video) == "Films & TV Shows")
        #expect(titles.title(for: .all) == "Everything")
        #expect(titles.title(for: .videoWithEpisodes) == "Films & TV Shows + Episodes")
        #expect(titles.title(for: .episode) == "Episodes")
    }

    @Test
    func scopeTitlesFallBackToTheStandardWording() {
        let titles = SearchScopeTitles(libraries: [])
        #expect(titles.title(for: .movie) == "Movies")
        #expect(titles.title(for: .series) == "Series")
        #expect(titles.title(for: .video) == "Movies & Series")
    }

    @Test
    func oneLibraryNameFillsTheVideoScope() {
        #expect(SearchScopeTitles(movies: "Films").title(for: .video) == "Films")
        #expect(SearchScopeTitles(shows: "TV Shows").title(for: .series) == "TV Shows")
        #expect(SearchScopeTitles(shows: "TV Shows").title(for: .movie) == "Movies")
    }
}
