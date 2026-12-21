//
//  SectionBrowserTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// "See all": one row's full list, paged by cursor.
@MainActor
struct SectionBrowserTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func makeModel(_ client: BrowseStub) -> SectionBrowserModel {
        SectionBrowserModel(
            client: client,
            location: .home("recently_added"),
            title: "Recently Added",
            scope: { self.scope() },
            posterWidth: { nil }
        )
    }

    @Test
    func theFirstPageIsTheRowsFirstItems() async {
        let client = BrowseStub(pages: [BrowseStub.page(["a", "b"], next: "c2", total: 5)])
        let model = makeModel(client)

        await model.load()

        #expect(model.items.map(\.id) == ["a", "b"])
        #expect(model.total == 5)
        #expect(model.canLoadMore)
        #expect(await client.requests.map(\.cursor) == [nil])
    }

    /// Each page is asked for with the cursor the previous page returned, and
    /// the results are appended in the server's order.
    @Test
    func laterPagesFollowTheCursorAndAppend() async {
        let client = BrowseStub(pages: [
            BrowseStub.page(["a", "b"], next: "c2", total: 4),
            BrowseStub.page(["c", "d"], next: nil, total: 4)
        ])
        let model = makeModel(client)
        await model.load()

        await model.loadMoreIfNeeded()
        await model.loadMoreIfNeeded()

        #expect(model.items.map(\.id) == ["a", "b", "c", "d"])
        #expect(await client.requests.map(\.cursor) == [nil, "c2"])
        #expect(!model.canLoadMore, "the last page carries no cursor")
    }

    /// A page that repeats a card (a source that moved between requests) must
    /// not show it twice.
    @Test
    func aCardRepeatedAcrossPagesIsShownOnce() async {
        let client = BrowseStub(pages: [
            BrowseStub.page(["a", "b"], next: "c2", total: 3),
            BrowseStub.page(["b", "c"], next: nil, total: 3)
        ])
        let model = makeModel(client)
        await model.load()

        await model.loadMoreIfNeeded()

        #expect(model.items.map(\.id) == ["a", "b", "c"])
    }

    /// A later page failing keeps what was already read: the list is not lost
    /// because one request failed.
    @Test
    func aFailedLaterPageKeepsTheItemsAlreadyLoaded() async {
        let client = BrowseStub(pages: [
            BrowseStub.page(["a"], next: "c2", total: 2),
            BrowseStub.page(["b"], next: nil, total: 2)
        ])
        let model = makeModel(client)
        await model.load()
        await client.failNextPage()

        await model.loadMoreIfNeeded()

        #expect(model.items.map(\.id) == ["a"])
        #expect(model.loading == .loaded)
    }

    @Test
    func aFailedFirstPageIsReported() async {
        let client = BrowseStub(pages: [])
        await client.failNextPage()
        let model = makeModel(client)

        await model.load()

        guard case .failed(let failure) = model.loading else {
            Issue.record("Expected a failure, got \(model.loading)")
            return
        }
        #expect(failure.kind == .unreachable)
    }

    /// The contract's own refusal for a row that is gone.
    @Test
    func aRowThatIsNoLongerThereSaysSo() async {
        let client = BrowseStub(pages: [])
        let model = makeModel(client)

        await model.load()

        guard case .failed(let failure) = model.loading else {
            Issue.record("Expected a failure, got \(model.loading)")
            return
        }
        #expect(failure.kind == .noAccess)
    }

    /// A row of one page never offers more, and the request says which page and
    /// which library it means.
    @Test
    func theBrowseRequestNamesTheSectionItsPageAndItsLibrary() async {
        let client = BrowseStub(pages: [BrowseStub.page(["a"], next: nil, total: 1)])
        let model = SectionBrowserModel(
            client: client,
            location: .library("s-1", in: "lib-7"),
            title: "Recently Added",
            scope: { self.scope() },
            posterWidth: { 264 }
        )

        await model.load()

        let request = await client.requests.first
        #expect(request?.location == .library("s-1", in: "lib-7"))
        #expect(request?.limit == SectionBrowserModel.pageSize)
        #expect(request?.posterWidth == 264)
        #expect(!model.canLoadMore)
    }
}

/// A stand-in for the row browse.
actor BrowseStub: RowBrowsing {
    struct Request: Equatable {
        let location: SectionLocation
        let cursor: String?
        let limit: Int
        let posterWidth: Int?
    }

    private var pages: [SectionPage]
    private(set) var requests: [Request] = []
    private var shouldFailNext = false

    init(pages: [SectionPage]) {
        self.pages = pages
    }

    func failNextPage() { shouldFailNext = true }

    func browse(
        location: SectionLocation,
        _ scope: ProfileScope,
        cursor: String?,
        limit: Int,
        posterWidth: Int?
    ) async throws -> SectionPage {
        requests.append(Request(location: location, cursor: cursor, limit: limit, posterWidth: posterWidth))
        if shouldFailNext {
            shouldFailNext = false
            throw SiloAPIError.network(URLError(.timedOut))
        }
        guard !pages.isEmpty else {
            throw SiloAPIError.problem(
                SiloProblem(
                    type: "https://siloserver.org/docs/api/v2/problems/not_found",
                    title: "Not Found", status: 404, detail: "", instance: ""
                )
            )
        }
        return pages.removeFirst()
    }

    static func page(_ ids: [String], next: String?, total: Int) -> SectionPage {
        SectionPage(
            items: ids.map { id in
                CatalogCard(
                    id: id, kind: "movie", title: id.uppercased(), seriesTitle: nil, seriesID: nil, year: nil,
                    overview: "", genres: [], posterURL: nil, backdropURL: nil,
                    positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil, itemSource: nil,
                    episodeNumber: nil, seasonNumber: nil, userState: nil
                )
            },
            total: total,
            totalExact: true,
            nextCursor: next
        )
    }
}
