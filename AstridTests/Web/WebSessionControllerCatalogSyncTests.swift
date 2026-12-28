//
//  WebSessionControllerCatalogSyncTests.swift
//  AstridTests
//
//  A change to the server's catalog, from the event to the page the frontend
//  is handed.
//

import Foundation
import os
import SwiftData
import Testing

@testable import Astrid

/// A Home whose rows, reachability and access a test can change.
private final class ChangingHome: HomeReading, Sendable {
    private struct State {
        /// Card ids by row. The first row comes with the layout; the rest are
        /// read on their own, as beyond the layout's included rows.
        var rows: [(id: String, cards: [String])] = []
        var failure: SiloAPIError?
        var failingRows: Set<String> = []
        var layouts = 0
        var isHeld = false
        var onLayout: @Sendable () async -> Void = {}
        var libraries = [Library(id: "1", name: "Films", kind: .movies), Library(id: "2", name: "Shows", kind: .tvShows)]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func setOnLayout(_ body: @escaping @Sendable () async -> Void) { state.withLock { $0.onLayout = body } }
    func setLibraries(_ libraries: [Library]) { state.withLock { $0.libraries = libraries } }
    var layouts: Int { state.withLock { $0.layouts } }
    func set(_ rows: [(id: String, cards: [String])]) { state.withLock { $0.rows = rows } }
    func fail(_ failure: SiloAPIError?) { state.withLock { $0.failure = failure } }
    func failRow(_ id: String) { _ = state.withLock { $0.failingRows.insert(id) } }
    func hold(_ held: Bool) { state.withLock { $0.isHeld = held } }

    private static func section(_ id: String, _ cards: [String]) throws -> HomeSection {
        let items = cards.map { ["content_id": $0, "type": "movie", "title": $0] }
        let row: [String: Any] = ["id": id, "section_type": id, "title": id, "items": items]
        return try JSONDecoder().decode(HomeSection.self, from: JSONSerialization.data(withJSONObject: row))
    }

    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        let now = state.withLock { state in
            state.layouts += 1
            return state
        }
        while state.withLock({ $0.isHeld }) { try await Task.sleep(for: .milliseconds(1)) }
        await now.onLayout()
        if let failure = now.failure { throw failure }
        return HomeLayout(
            sections: now.rows.map {
                HomeSectionEntry(
                    id: $0.id, sectionType: $0.id, title: $0.id, titleKey: nil, titleArgs: nil,
                    isFeatured: false, isCustom: false, itemLimit: nil)
            },
            includedSections: try now.rows.prefix(1).map { try Self.section($0.id, $0.cards) }
        )
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        let now = state.withLock { $0 }
        if now.failingRows.contains(sectionID) { throw ChangingCatalog.problem(503) }
        return try Self.section(sectionID, now.rows.first { $0.id == sectionID }?.cards ?? [])
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] {
        state.withLock { $0.libraries }
    }

    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

@MainActor
struct WebSessionControllerCatalogSyncTests {
    private let baseURL = URL(string: "http://10.10.0.2:8090")!
    private let gridKey = LibraryCatalogModel.cacheKey(source: .library(libraryID: "1", kind: .movies), filters: [])

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: baseURL, accessToken: "token", profileID: "p", profileToken: nil)
    }

    private func makeHome(_ client: ChangingHome) -> HomeModel {
        HomeModel(
            client: client, baseURL: baseURL,
            profile: AccountProfile(
                id: "p", name: "Viewer", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true),
            accountName: "viewer", scope: { self.scope() }, posterWidth: { nil }
        )
    }

    /// A controller on a loaded Home, with the films library's grid open.
    private func makeController(
        home: ChangingHome = ChangingHome(), films: ChangingCatalog
    ) async throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        let model = makeHome(home)
        controller.homeModel = model
        await model.load()
        let grid = LibraryCatalogModel(
            client: films, source: .library(libraryID: "1", kind: .movies),
            scope: { self.scope() }, posterWidth: { nil })
        await grid.load()
        controller.catalogGridModels[gridKey] = grid
        return controller
    }

    private func browse(_ controller: WebSessionController, refresh: Bool = true) async throws -> [String] {
        try await controller.handleLibraryBrowse(["libraryID": .string("1"), "refresh": .bool(refresh)])
            .items.map(\.id)
    }

    // MARK: - Lists

    @Test
    func anOpenGridFollowsAddedAndRemovedTitles() async throws {
        let films = ChangingCatalog(["a", "b", "c"])
        let controller = try await makeController(films: films)
        films.set(["a", "c", "new"])

        // Asking without a change reads nothing: the page is current.
        #expect(try await browse(controller) == ["a", "b", "c"])
        #expect(films.requests.count == 1)

        controller.applyCatalogChange(CatalogChange(libraryID: "1", itemID: nil), pass: .changed)
        #expect(try await browse(controller) == ["a", "c", "new"])
        #expect(try await browse(controller) == ["a", "c", "new"])
        #expect(films.requests.count == 2)
    }

    @Test
    func aChangeInAnotherLibraryReadsNothing() async throws {
        let films = ChangingCatalog(["a"])
        let controller = try await makeController(films: films)

        controller.applyCatalogChange(CatalogChange(libraryID: "2", itemID: "s"), pass: .changed)
        _ = try await browse(controller)

        #expect(films.requests.count == 1)
    }

    @Test
    func aFailedRefreshKeepsThePageAndIsTriedAgain() async throws {
        let films = ChangingCatalog(["a", "b"])
        let controller = try await makeController(films: films)
        films.set(["new"])
        films.fail(ChangingCatalog.problem(503))

        controller.applyCatalogChange(.everything, pass: .changed)
        let failed = try await controller.handleLibraryBrowse(["libraryID": .string("1"), "refresh": .bool(true)])
        #expect(failed.items.map(\.id) == ["a", "b"])
        #expect(failed.loading == .loaded && failed.failure == nil)

        films.fail(nil)
        #expect(try await browse(controller) == ["new"])
    }

    /// Content must not outlive the access behind it.
    @Test
    func aRefusedRefreshClearsThePage() async throws {
        let films = ChangingCatalog(["a", "b"])
        let controller = try await makeController(films: films)
        films.fail(ChangingCatalog.problem(403))

        controller.applyCatalogChange(.everything, pass: .changed)
        let refused = try await controller.handleLibraryBrowse(["libraryID": .string("1"), "refresh": .bool(true)])

        #expect(refused.items.isEmpty)
        #expect(refused.failure != nil)
    }

    /// The sidebar's list can be read before the grid is, in either direction.
    @Test
    func aLibraryLeavingAndRejoiningTheProfileIsFollowed() async throws {
        let home = ChangingHome()
        home.set([("recent", ["a"])])
        let controller = try await makeController(home: home, films: ChangingCatalog(["a", "b"]))
        home.setLibraries([])
        controller.applyCatalogChange(.everything, pass: .changed)
        await controller.homeModel?.load()

        let revoked = try await controller.handleLibraryBrowse(["libraryID": .string("1"), "refresh": .bool(true)])
        #expect(revoked.items.isEmpty)
        #expect(revoked.failure != nil)
        let page = try await controller.handleLibraryPage(["libraryID": .string("1"), "refresh": .bool(true)])
        #expect(page.groups.isEmpty && page.failure != nil)

        home.setLibraries([Library(id: "1", name: "Films", kind: .movies)])
        controller.applyCatalogChange(.everything, pass: .changed)
        #expect(try await browse(controller) == ["a", "b"])
    }

    @Test
    func aChangeDuringARefreshIsReadToo() async throws {
        let films = ChangingCatalog(["a"])
        let controller = try await makeController(films: films)
        films.set(["a", "b"])
        films.hold(true)
        controller.applyCatalogChange(CatalogChange(libraryID: "1", itemID: "b"), pass: .changed)
        async let first = browse(controller)
        await waitUntilAsync { films.requests.count == 2 }

        films.set(["a", "b", "c"])
        controller.applyCatalogChange(CatalogChange(libraryID: "1", itemID: "c"), pass: .changed)
        async let second = browse(controller)
        try await Task.sleep(for: .milliseconds(20))
        // The second waits for the first rather than reading beside it.
        #expect(films.requests.count == 2)
        films.hold(false)

        _ = try await first
        #expect(try await second == ["a", "b", "c"])
        #expect(films.requests.count == 3)
    }

    @Test
    func aRefreshThatOutlivesItsProfileIsDropped() async throws {
        let films = ChangingCatalog(["a"])
        let controller = try await makeController(films: films)
        films.set(["private"])
        films.hold(true)
        controller.applyCatalogChange(.everything, pass: .changed)
        let refresh = Task { await controller.refreshedPage(.grid(gridKey), at: \.catalogGridModels[gridKey]) }
        await waitUntilAsync { films.requests.count == 2 }

        controller.homeModel = nil
        controller.clearPageCaches()
        films.hold(false)

        #expect(await refresh.value == nil)
        #expect(controller.catalogGridModels.isEmpty)
        #expect(controller.catalogSync.stalePages.isEmpty)
    }

    /// Reopening a page shows it at once and then lets it catch up.
    @Test
    func aStalePageReopenedAnnouncesItself() async throws {
        let films = ChangingCatalog(["a"])
        let controller = try await makeController(films: films)
        films.set(["a", "b"])
        controller.applyCatalogChange(CatalogChange(libraryID: "1", itemID: "b"), pass: .changed)
        var events: [WebJSON?] = []
        controller.emit = { event, payload in
            if event == WebBridgeEvents.catalogChanged { events.append(payload) }
        }

        #expect(try await browse(controller, refresh: false) == ["a"])
        #expect(events.count == 1)
        #expect(events.first??.objectValue?["libraryIDs"] == .array([.string("1")]))
        #expect(try await browse(controller) == ["a", "b"])
        #expect(try await browse(controller, refresh: false) == ["a", "b"])
        #expect(events.count == 1)
    }

    /// The second and third passes exist for rows the server caches; the
    /// catalog lists were right the first time.
    @Test
    func aSettledPassLeavesTheGridAlone() async throws {
        let films = ChangingCatalog(["a"])
        let home = ChangingHome()
        let controller = try await makeController(home: home, films: films)
        let layouts = home.layouts

        controller.applyCatalogChange(.everything, pass: .settled)
        _ = try await browse(controller)
        await controller.homeModel?.load()

        #expect(films.requests.count == 1)
        #expect(home.layouts == layouts + 1)
    }

    @Test
    func aChangingLibraryIsReportedToTheSidebar() async throws {
        let controller = try await makeController(films: ChangingCatalog(["a"]))
        var activity: [WebJSON?] = []
        controller.emit = { event, payload in
            if event == WebBridgeEvents.catalogActivity { activity.append(payload) }
        }
        controller.catalogDidChange(CatalogChange(libraryID: "1", itemID: "b"))
        await waitUntilAsync { activity.count == 1 }
        #expect(activity.last??.objectValue?["schema"]?.stringValue == "catalog.activity.v1")
        #expect(activity.last??.objectValue?["libraryIDs"] == .array([.string("1")]))

        // Leaving the profile stops the spinner.
        controller.catalogSync.reset()
        #expect(activity.last??.objectValue?["libraryIDs"] == .array([]))
    }

    // MARK: - Home

    @Test
    func homeFollowsAChangeWithoutShowingPlaceholders() async throws {
        let client = ChangingHome()
        client.set([("recent", ["a"]), ("popular", ["b"])])
        let home = makeHome(client)
        await home.load()
        #expect(home.rows.map { $0.items.map(\.id) } == [["a"], ["b"]])

        client.set([("recent", ["new", "a"]), ("popular", ["b", "c"])])
        client.hold(true)
        home.invalidate()
        async let refresh: Void = home.load()
        await waitUntilAsync { client.layouts == 2 }
        #expect(home.rows.map { $0.items.map(\.id) } == [["a"], ["b"]])
        client.hold(false)
        await refresh

        #expect(home.rows.map { $0.items.map(\.id) } == [["new", "a"], ["b", "c"]])
        #expect(home.loading == .loaded)
    }

    @Test
    func homeKeepsItsRowsWhenARefreshFails() async throws {
        let client = ChangingHome()
        client.set([("recent", ["a"]), ("popular", ["b"])])
        let home = makeHome(client)
        await home.load()

        client.fail(ChangingCatalog.problem(503))
        home.invalidate()
        await home.load()
        #expect(home.rows.map { $0.items.map(\.id) } == [["a"], ["b"]])
        #expect(home.loading == .loaded)
        #expect(home.librariesLoaded)
        #expect(home.refreshFailure != nil)

        // One row failing costs only that row's news.
        client.fail(nil)
        client.failRow("popular")
        client.set([("recent", ["new"]), ("popular", ["gone"])])
        await home.load()
        #expect(home.rows.map { $0.items.map(\.id) } == [["new"], ["b"]])
        #expect(home.refreshFailure == nil)
    }

    @Test
    func homeClearsWhenTheProfileLosesAccess() async throws {
        let client = ChangingHome()
        client.set([("recent", ["a"])])
        let home = makeHome(client)
        await home.load()

        client.fail(ChangingCatalog.problem(403))
        home.invalidate()
        await home.load()

        guard case .failed(let failure) = home.loading else {
            Issue.record("Expected a failure, got \(home.loading)")
            return
        }
        #expect(failure.kind == .noAccess)
    }

    /// During a long scan Home can go stale faster than a slow server answers.
    @Test
    func aHomeThatKeepsGoingStaleStillLoads() async throws {
        let client = ChangingHome()
        client.set([("recent", ["a"])])
        let home = makeHome(client)
        client.setOnLayout { @MainActor in home.invalidate() }

        await home.load()

        #expect(client.layouts == 2)
        #expect(home.rows.first?.items.map(\.id) == ["a"])
        // The last change is still owed, to whoever asks next.
        client.setOnLayout {}
        await home.load()
        #expect(client.layouts == 3)
        await home.load()
        #expect(client.layouts == 3)
    }

    // MARK: - Absence

    @Test
    func wakingReplacesTheSocketAndReconciles() async throws {
        let controller = try await makeController(films: ChangingCatalog(["a"]))
        let realtime = ScanRealtimeStub()
        controller.realtimeClient = realtime
        var changes = 0
        controller.emit = { event, _ in if event == WebBridgeEvents.catalogChanged { changes += 1 } }
        controller.startRealtimeEventsIfNeeded()
        await waitUntilAsync { controller.realtimeEvents?.isConnected == true }
        try await Task.sleep(for: .milliseconds(400))
        #expect(changes == 0, "a first connection has missed nothing")

        controller.catalogDidWake()
        await waitUntilAsync { changes == 1 }

        #expect(changes == 1)
        #expect(await realtime.opens == 2)
        #expect(realtime.closes == 1)
        controller.stopRealtimeEvents()
        controller.catalogSync.reset()
    }

    /// Silo closes the socket when access changes, so a reconnect reads the
    /// household again.
    @Test
    func reconnectingAdoptsAChangedProfile() async throws {
        let controller = try await makeController(films: ChangingCatalog(["a"]))
        let before = try #require(controller.homeModel?.profile)
        #expect(before.isPrimary)
        let demoted = AccountProfile(
            id: before.id, name: before.name, avatarURL: nil, hasPIN: false, isChild: false, isPrimary: false)
        let picker = ProfilePickerModel(
            client: ProfileListStub(profiles: [demoted]),
            baseURL: try #require(URL(string: "http://10.0.0.2:8090")), accountName: "laura",
            accessToken: { "token" }, endSession: { _ in })
        picker.profiles = [before]
        picker.stage = .selected(before)
        controller.profileModel = picker
        controller.didResumeProfile = true
        controller.realtimeClient = ScanRealtimeStub()
        controller.startRealtimeEventsIfNeeded()
        await waitUntilAsync { controller.realtimeEvents?.isConnected == true }
        #expect(controller.homeModel?.profile.isPrimary == true)

        controller.catalogDidWake()
        await waitUntilAsync { controller.homeModel?.profile.isPrimary == false }

        #expect(controller.homeModel?.profile.isPrimary == false)
        controller.stopRealtimeEvents()
        controller.catalogSync.reset()
    }

    @Test
    func aServerWithoutEventsIsCheckedWhenAstridComesForward() async throws {
        let controller = try await makeController(films: ChangingCatalog(["a"]))
        let realtime = ScanRealtimeStub()
        await realtime.setOpenFailures([ChangingCatalog.problem(501)])
        controller.realtimeClient = realtime
        var changes = 0
        controller.emit = { event, _ in if event == WebBridgeEvents.catalogChanged { changes += 1 } }
        controller.startRealtimeEventsIfNeeded()
        await waitUntilAsync { controller.realtimeEvents?.isUnavailable == true }
        #expect(controller.catalogSync.fallbackTask != nil)

        controller.reconcileUnwatchedCatalog()
        await waitUntilAsync { changes == 1 }

        #expect(changes == 1)
        controller.stopRealtimeEvents()
        controller.catalogSync.reset()
    }
}
