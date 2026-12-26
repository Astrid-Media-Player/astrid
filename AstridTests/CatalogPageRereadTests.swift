//
//  CatalogPageRereadTests.swift
//  AstridTests
//
//  Re-reading a page beside the one on show: how far it reads, and what a
//  failure leaves behind.
//

import Foundation
import os
import Testing

@testable import Astrid

/// A library whose titles, reachability and access a test can change.
final class ChangingCatalog: LibraryTabsReading, Sendable {
    private struct State {
        var ids: [String]
        var failure: SiloAPIError?
        /// Reads at or past this position fail.
        var failsFrom = Int.max
        var requests: [LibraryCatalogPageRequest] = []
        var isHeld = false
    }

    private let state: OSAllocatedUnfairLock<State>

    init(_ ids: [String]) {
        state = OSAllocatedUnfairLock(initialState: State(ids: ids))
    }

    var requests: [LibraryCatalogPageRequest] { state.withLock { $0.requests } }
    func set(_ ids: [String]) { state.withLock { $0.ids = ids } }
    func fail(_ failure: SiloAPIError?) { state.withLock { $0.failure = failure } }
    func failPages(from position: Int) { state.withLock { $0.failsFrom = position } }
    /// Answers requests made from now on only after `hold(false)`.
    func hold(_ held: Bool) { state.withLock { $0.isHeld = held } }

    static func ids(_ range: Range<Int>) -> [String] { range.map { "movie:\($0)" } }

    static func problem(_ status: Int) -> SiloAPIError {
        .problem(SiloProblem(
            type: "about:blank", title: "Refused", status: status, detail: "Refused", instance: "/api/v2/catalog"
        ))
    }

    func libraryCollections(libraryID: String, _ scope: ProfileScope) async throws -> LibraryCollectionsPage {
        throw Self.problem(500)
    }

    func catalogPage(_ request: LibraryCatalogPageRequest, _ scope: ProfileScope) async throws -> SectionPage {
        // The server answers with what it had when it was asked.
        let now = state.withLock { state in
            state.requests.append(request)
            return state
        }
        while state.withLock({ $0.isHeld }) { try await Task.sleep(for: .milliseconds(1)) }
        if let failure = now.failure { throw failure }
        let start = request.cursor.flatMap(Int.init) ?? request.seek ?? 0
        if start >= now.failsFrom { throw Self.problem(503) }
        let end = min(start + request.limit, now.ids.count)
        let items = start < end
            ? now.ids[start..<end].map { ["content_id": $0, "type": "movie", "title": $0] } : []
        var page: [String: Any] = ["items": items, "total": now.ids.count, "total_exact": true]
        if end < now.ids.count { page["page"] = ["next_cursor": String(end)] }
        return try JSONDecoder().decode(SectionPage.self, from: JSONSerialization.data(withJSONObject: page))
    }
}

@MainActor
struct CatalogPageRereadTests {
    private func grid(_ catalog: ChangingCatalog) -> LibraryCatalogModel {
        LibraryCatalogModel(
            client: catalog, source: .library(libraryID: "1", kind: .movies),
            scope: {
                ProfileScope(
                    baseURL: URL(string: "http://10.10.0.2:8090")!, accessToken: "t", profileID: "p", profileToken: nil)
            },
            posterWidth: { nil }
        )
    }

    @Test
    func aScrolledGridIsReadAsFarAsItWasShown() async throws {
        let catalog = ChangingCatalog(ChangingCatalog.ids(0..<200))
        let shown = grid(catalog)
        await shown.load()
        await shown.loadMoreIfNeeded()
        #expect(shown.items.count == 120)
        catalog.set(["movie:new"] + ChangingCatalog.ids(0..<200))

        let fresh = try #require(await shown.reread())

        #expect(fresh.items.count == 120)
        #expect(fresh.items.first?.id == "movie:new")
        #expect(fresh.total == 201)
        // The one on show is untouched, and the rest of the library unread.
        #expect(shown.items.first?.id == "movie:0")
        #expect(catalog.requests.count == 4)
    }

    @Test
    func aGridJumpedIntoIsReadAroundTheSamePlace() async throws {
        let catalog = ChangingCatalog(ChangingCatalog.ids(0..<500))
        let shown = grid(catalog)
        await shown.load()
        _ = await shown.jump(to: 300)
        catalog.set(ChangingCatalog.ids(0..<500).filter { $0 != "movie:310" })

        let fresh = try #require(await shown.reread())

        #expect(fresh.windowStart == shown.windowStart)
        #expect(fresh.items.first?.id == shown.items.first?.id)
        #expect(!fresh.items.contains { $0.id == "movie:310" })
        #expect(fresh.hasEarlier)
    }

    @Test
    func aLibraryThatShrankPastTheWindowIsShownFromTheTop() async throws {
        let catalog = ChangingCatalog(ChangingCatalog.ids(0..<500))
        let shown = grid(catalog)
        await shown.load()
        _ = await shown.jump(to: 300)
        catalog.set(ChangingCatalog.ids(0..<10))

        let fresh = try #require(await shown.reread())

        #expect(fresh.windowStart == 0)
        #expect(fresh.items.count == 10)
    }

    @Test
    func aLaterPartThatFailsGivesNoShorterPage() async {
        let catalog = ChangingCatalog(ChangingCatalog.ids(0..<200))
        let shown = grid(catalog)
        await shown.load()
        await shown.loadMoreIfNeeded()
        catalog.failPages(from: 60)

        #expect(await shown.reread() == nil)
        #expect(shown.items.count == 120)
    }
}
