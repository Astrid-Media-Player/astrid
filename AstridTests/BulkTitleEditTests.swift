//
//  BulkTitleEditTests.swift
//  AstridTests
//
//  Changes made to many titles at once: the documented requests, how a refused
//  group is narrowed to the titles at fault, and what the bridge reports.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// Refuses any request that names a refused title, changing nothing, as Silo does.
private actor BulkEditorStub: BulkTitleEditing {
    private(set) var requests: [[String]] = []
    private(set) var edits: [BulkTitleEdit] = []
    private let refused: Set<String>
    private let error: SiloAPIError

    init(refused: Set<String> = [], error: SiloAPIError = bulkProblem(404)) {
        self.refused = refused
        self.error = error
    }

    func bulkTitleSupport(_ scope: ProfileScope) async -> BulkTitleSupport {
        BulkTitleSupport(watched: true, favorites: true, watchlist: false, collections: true)
    }

    func applyBulkEdit(_ edit: BulkTitleEdit, itemIDs: [String], _ scope: ProfileScope) async throws {
        requests.append(itemIDs)
        edits.append(edit)
        if !refused.isDisjoint(with: itemIDs) { throw error }
    }
}

private nonisolated func bulkProblem(_ status: Int, reason: String? = nil) -> SiloAPIError {
    .problem(SiloProblem(
        type: "https://siloserver.org/docs/api/v2/problems/test", title: "Refused", status: status,
        detail: "see errors", instance: "urn:silo:request:1",
        errors: reason.map { [ProblemError(location: "body.watched", code: "invalid", detail: $0)] } ?? []))
}

private let bulkScope = ProfileScope(
    baseURL: URL(string: "http://10.10.0.2:8090")!, accessToken: "token", profileID: "p-owner", profileToken: nil)

struct BulkTitleEditorTests {
    private func ids(_ count: Int) -> [String] { (0..<count).map { "movie:\($0)" } }

    @Test
    func largeSelectionsAreSentInGroupsOfTheDocumentedSize() async {
        let client = BulkEditorStub()
        let outcome = await BulkTitleEditor.apply(.favorite(true), itemIDs: ids(250), with: client, bulkScope)
        #expect(await client.requests.map(\.count) == [100, 100, 50])
        #expect(outcome == BulkTitleOutcome(changedIDs: ids(250)))
    }

    /// One title the profile cannot see must not hold back the other 99.
    @Test
    func aRefusedGroupIsNarrowedToTheTitleAtFault() async {
        let client = BulkEditorStub(refused: ["movie:42"])
        let outcome = await BulkTitleEditor.apply(.watchlist(true), itemIDs: ids(100), with: client, bulkScope)
        #expect(outcome.failedIDs == ["movie:42"])
        #expect(outcome.changedIDs == ids(100).filter { $0 != "movie:42" })
        #expect(outcome.message == "The server can't find them, or this profile can't open them.")
        #expect(await client.requests.count < 20)
    }

    @Test
    func narrowingStopsWhenEveryTitleIsRefused() async {
        let client = BulkEditorStub(refused: Set(ids(200)))
        let outcome = await BulkTitleEditor.apply(.watched(true), itemIDs: ids(200), with: client, bulkScope)
        #expect(outcome.changedIDs.isEmpty)
        #expect(Set(outcome.failedIDs) == Set(ids(200)))
        #expect(await client.requests.count <= BulkTitleEditor.splitLimit + 2)
    }

    /// Older servers can refuse a mixed batch outright.
    @Test
    func aRefusedHistoryRemovalIsNeverRepeated() async {
        let client = BulkEditorStub(refused: ["movie:1"])
        let outcome = await BulkTitleEditor.apply(.removeFromHistory, itemIDs: ids(4), with: client, bulkScope)
        #expect(await client.requests.count == 1)
        #expect(outcome.historyRemoval == .notFound)
        #expect(outcome.failedIDs.isEmpty)
        #expect(outcome.changedIDs.isEmpty)
    }

    @Test
    func anOutageStopsTheRestAndReportsThemAsUnchanged() async {
        let client = BulkEditorStub(refused: ["movie:150"], error: .network(URLError(.timedOut)))
        let outcome = await BulkTitleEditor.apply(.favorite(true), itemIDs: ids(300), with: client, bulkScope)
        #expect(await client.requests.count == 2)
        #expect(outcome.changedIDs == ids(100))
        #expect(outcome.failedIDs == Array(ids(300)[100...]))
    }

    @Test
    func theServersOwnReasonIsShown() async {
        let client = BulkEditorStub(refused: ["movie:0"], error: bulkProblem(422, reason: "Too many episodes."))
        let outcome = await BulkTitleEditor.apply(.watched(true), itemIDs: ids(1), with: client, bulkScope)
        #expect(outcome.message == "Too many episodes.")
    }
}

struct BulkTitleRequestTests {
    @Test(arguments: [
        (BulkTitleEdit.watched(true), "/api/v2/watched", "watched"),
        (.watched(false), "/api/v2/watched", "unwatched"),
        (.favorite(true), "/api/v2/favorites", "add"),
        (.favorite(false), "/api/v2/favorites", "remove"),
        (.watchlist(true), "/api/v2/watchlist", "add"),
        (.watchlist(false), "/api/v2/watchlist", "remove"),
        (.collection(id: "col-1", isMember: true), "/api/v2/collections/col-1/items", "add"),
        (.collection(id: "col-1", isMember: false), "/api/v2/collections/col-1/items", "remove")
    ])
    func eachChangeSendsItsDocumentedPatch(edit: BulkTitleEdit, path: String, field: String) async throws {
        let host = SiloStubHost([.noContent])
        defer { host.tearDown() }
        let scope = ProfileScope(
            baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: "pvt")
        try await HomeClient(session: SiloStubProtocol.session()).applyBulkEdit(edit, itemIDs: ["a", "b"], scope)
        let request = try #require(host.captured.first)
        #expect(request.method == "PATCH")
        #expect(request.url.path == path)
        #expect(request.header("X-Profile-Id") == "p-owner")
        #expect(request.bodyJSON as? [String: [String]] == [field: ["a", "b"]])
    }

    @Test
    func removingFromHistoryNamesEachTitleAndNotItsShow() async throws {
        let host = SiloStubHost([.noContent])
        defer { host.tearDown() }
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        try await HomeClient(session: SiloStubProtocol.session())
            .applyBulkEdit(.removeFromHistory, itemIDs: ["movie:1", "episode:2", "season:3", "series:4"], scope)
        let request = try #require(host.captured.first)
        #expect(request.method == "POST")
        #expect(request.url.path == "/api/v2/history/remove")
        #expect(request.bodyJSON?["targets"] as? [[String: String]] == [
            ["content_id": "movie:1", "scope": "item"], ["content_id": "episode:2", "scope": "item"],
            ["content_id": "season:3", "scope": "item"], ["content_id": "series:4", "scope": "item"]
        ])
    }

    /// The retained series has a watch but no media files. The missing
    /// second target is skipped. Only the next profile-scoped read tells
    /// us which entries remain.
    @Test
    func mixedHistoryRemovalOnlyChangesTheActingProfilesHistory() async throws {
        let retained = SiloStubResponse(status: 200, headers: ["Content-Type": "application/json"], body: BrowsingFixture.history)
        let empty = SiloStubResponse.json(200, #"{"items":[],"page":{"has_more":false}}"#)
        let host = SiloStubHost([retained, retained, .noContent, empty, retained])
        defer { host.tearDown() }
        let client = HomeClient(session: SiloStubProtocol.session())
        let owner = ProfileScope(baseURL: host.baseURL, accessToken: "token", profileID: "owner", profileToken: nil)
        let guest = ProfileScope(baseURL: host.baseURL, accessToken: "token", profileID: "guest", profileToken: nil)
        func history(_ scope: ProfileScope) async throws -> [String] {
            try await client.history(scope, cursor: nil, limit: 20, posterWidth: nil).entries.map(\.card.id)
        }
        #expect(try await history(owner) == ["series:heat"])
        #expect(try await history(guest) == ["series:heat"])
        let ids = ["series:heat", "movie:gone"]
        let result = await BulkTitleEditor.apply(.removeFromHistory, itemIDs: ids, with: client, owner)
        #expect(result.historyRemoval == .updated)
        #expect(result.changedIDs.isEmpty)
        #expect(try await history(owner).isEmpty)
        #expect(try await history(guest) == ["series:heat"])
        #expect(host.captured.map { $0.header("X-Profile-Id") } == ["owner", "guest", "owner", "owner", "guest"])
        let writes = host.captured.filter { $0.method == "POST" }
        #expect(writes.count == 1)
        #expect(writes.first?.bodyJSON?["targets"] as? [[String: String]] == ids.map {
            ["content_id": $0, "scope": "item"]
        })
    }

    /// The same not_found fixture covers an older server refusing a mixed request.
    @Test(arguments: [["movie:gone"], ["movie:gone", "series:heat"]])
    func historyNotFoundIsNeverSplitOrRetried(ids: [String]) async {
        let host = SiloStubHost([.problem(404, """
        {"type":"https://siloserver.org/docs/api/v2/problems/not_found","title":"Not found",
         "status":404,"detail":"History target not found","instance":"urn:silo:request:0000000000000000000000f3"}
        """)])
        defer { host.tearDown() }
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "token", profileID: "owner", profileToken: nil)
        let result = await BulkTitleEditor.apply(
            .removeFromHistory, itemIDs: ids, with: HomeClient(session: SiloStubProtocol.session()), scope)
        #expect(result.historyRemoval == .notFound)
        #expect(host.captured.count == 1)
    }

    /// The three capability documents share these answers, whichever is read first.
    @Test(arguments: [("available", true), ("disabled", false)])
    func onlyAdvertisedOperationsAreOffered(state: String, isOffered: Bool) async {
        let host = SiloStubHost([.json(200, """
        {"revision": "r", "state": "\(state)", "allowed": true, "membership_supported": true,
         "batch_favorites": true, "batch_watched": true, "items_batch": true, "max_items_per_patch": 500,
         "clear_resume_position": true, "mark_watched_records_rewatch": true}
        """)])
        defer { host.tearDown() }
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        let support = await HomeClient(session: SiloStubProtocol.session()).bulkTitleSupport(scope)
        #expect(support == BulkTitleSupport(
            watched: isOffered, favorites: isOffered, watchlist: false, collections: isOffered))
    }
}

@MainActor
struct WebSessionControllerBulkEditTests {
    private func makeController(
        editor: BulkEditorStub = BulkEditorStub(), refresh: ItemRefreshClientStub? = nil
    ) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        controller.homeModel = HomeModel(
            client: ItemRefreshHomeReadingStub(), baseURL: bulkScope.baseURL,
            profile: AccountProfile(
                id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true),
            accountName: "laura", scope: { bulkScope }, posterWidth: { nil })
        controller.bulkTitleEditor = editor
        controller.itemRefreshClient = refresh
        controller.itemRefreshSleep = { _ in try await Task.sleep(for: .seconds(60)) }
        return controller
    }

    private func grid(_ kind: BrowseKind) -> BrowseGridModel {
        BrowseGridModel(client: HomeClient(), kind: kind, scope: { nil }, posterWidth: { nil })
    }

    @Test
    func favouritesReportWhatChangedAndDropOnlyTheFavouritesPage() async throws {
        let editor = BulkEditorStub(refused: ["movie:2"])
        let controller = try makeController(editor: editor)
        controller.browseModels = ["favorites": grid(.favorites), "watchlist": grid(.watchlist)]
        let result = try await controller.handleBulkApply([
            "action": .string("favorite"), "value": .bool(true),
            "itemIDs": .array([.string("movie:1"), .string("movie:2")])
        ])
        #expect(result.changedIDs == ["movie:1"])
        #expect(result.failedIDs == ["movie:2"])
        #expect(result.message != nil)
        #expect(controller.browseModels["favorites"] == nil)
        #expect(controller.browseModels["watchlist"] != nil)
    }

    /// A page re-reads itself on every announcement, so a selection makes one.
    @Test
    func watchedAnnouncesOneChangeForTheWholeSelection() async throws {
        let controller = try makeController()
        var announced = 0
        controller.emit = { event, _ in if event == WebBridgeEvents.titleChanged { announced += 1 } }
        _ = try await controller.handleBulkApply([
            "action": .string("watched"), "value": .bool(true),
            "itemIDs": .array((0..<30).map { .string("movie:\($0)") })
        ])
        #expect(announced == 1)
    }

    @Test(arguments: [HistoryRemovalResult.updated, .notFound, .unconfirmed])
    func historyAlwaysRefreshesWithoutPerTitleClaims(expected: HistoryRemovalResult) async throws {
        let editor = BulkEditorStub(
            refused: expected == .updated ? [] : ["movie:gone"],
            error: expected == .notFound ? bulkProblem(404) : .network(URLError(.timedOut)))
        let controller = try makeController(editor: editor)
        controller.browseModels["history"] = grid(.history)
        var announced = 0
        controller.emit = { event, _ in if event == WebBridgeEvents.titleChanged { announced += 1 } }
        let ids = ["movie:gone", "movie:retained"] + (0..<100).map { "movie:\($0)" }
        let result = try await controller.handleBulkApply([
            "action": .string("removeFromHistory"), "itemIDs": .array(ids.map(WebJSON.string))
        ])
        #expect(await editor.requests == [ids])
        #expect(result.historyRemoval == expected)
        #expect(result.changedIDs.isEmpty)
        #expect(result.failedIDs.isEmpty)
        #expect(controller.browseModels["history"] == nil)
        #expect(announced == 1)
    }

    @Test
    func aChangeTheServerRefusedAnnouncesNothing() async throws {
        let controller = try makeController(editor: BulkEditorStub(refused: ["movie:1"]))
        var announced = 0
        controller.emit = { event, _ in if event == WebBridgeEvents.titleChanged { announced += 1 } }
        let result = try await controller.handleBulkApply([
            "action": .string("watched"), "value": .bool(true), "itemIDs": .array([.string("movie:1")])
        ])
        #expect(result.changedIDs.isEmpty)
        #expect(announced == 0)
    }

    @Test
    func refreshStartsOneJobPerTitleAndReportsRefusals() async throws {
        let accepted = ItemRefreshAccepted(
            job: AdminJob(id: "job-7", kind: "item_refresh", state: "queued", terminal: false, progress: nil),
            location: "/api/v2/admin/jobs/job-7", retryAfter: 5)
        let client = ItemRefreshClientStub(startResults: [.success(accepted), .failure(itemProblem(403))])
        let controller = try makeController(refresh: client)
        let result = try await controller.handleBulkApply([
            "action": .string("refreshMetadata"), "itemIDs": .array([.string("movie:1"), .string("movie:2")])
        ])
        #expect(client.startCalls.map(\.itemID) == ["movie:1", "movie:2"])
        #expect(result.changedIDs == ["movie:1"])
        #expect(result.failedIDs == ["movie:2"])
        #expect(result.message == "This account can't refresh metadata.")
        controller.clearPageCaches()
    }

    @Test(arguments: [
        ["action": .string("delete"), "itemIDs": .array([.string("a")])],
        ["action": .string("favorite"), "itemIDs": .array([.string("a")])],
        ["action": .string("collection"), "value": .bool(true), "itemIDs": .array([.string("a")])],
        ["action": .string("favorite"), "value": .bool(true), "itemIDs": .array([])],
        ["action": .string("favorite"), "value": .bool(true), "itemIDs": .array([.string("a"), .string("a")])],
        ["action": .string("refreshMetadata"), "itemIDs": .array((0...25).map { .string("\($0)") })]
    ] as [[String: WebJSON]])
    func anInvalidRequestIsRefusedBeforeAnythingIsSent(payload: [String: WebJSON]) async throws {
        let editor = BulkEditorStub()
        let controller = try makeController(editor: editor)
        await #expect(throws: WebBridgeError.self) { try await controller.handleBulkApply(payload) }
        #expect(await editor.requests.isEmpty)
    }

    @Test
    func payloadsUseTheSharedWireShape() async throws {
        let controller = try makeController()
        let support = try #require(try await controller.handle(command: "bulk.support", payload: [:])?.objectValue)
        #expect(Set(support.keys) == [
            "schema", "watched", "favorites", "watchlist", "collections", "watchedKinds", "refreshLimit"
        ])
        let result = try WebJSON.encode(WebBulkResult(changedIDs: ["a"], failedIDs: ["b"], message: "No access."))
        #expect(Set(try #require(result.objectValue).keys) == ["schema", "changedIDs", "failedIDs", "message"])
        #expect(WebBridgeCommands.implemented.isSuperset(of: WebBridgeCommands.bulk))
    }
}
