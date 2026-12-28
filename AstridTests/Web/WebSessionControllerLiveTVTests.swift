//
//  WebSessionControllerLiveTVTests.swift
//  AstridTests
//
//  The `tv.*` bridge commands: what reaches the server, what the pages get
//  back, and what an outage does to them.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@Suite("Live TV bridge") @MainActor
struct WebSessionControllerLiveTVTests {
    @MainActor
    private final class Events {
        var names: [String] = []
        var changes: Int { names.count { $0 == WebBridgeEvents.liveTVChanged } }
    }

    private let client = LiveTVTestClient()
    private let events = Events()

    private func makeController() throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        controller.homeModel = HomeModel(
            client: HomeStub(layout: nil), baseURL: LiveTVTestClient.baseURL,
            profile: AccountProfile(id: "p1", name: "A", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true),
            accountName: "a", scope: { LiveTVTestClient.scope }, posterWidth: { nil })
        controller.liveTVModel = LiveTVModel(client: client, scope: { LiveTVTestClient.scope })
        controller.emit = { [events] name, _ in events.names.append(name) }
        return controller
    }

    private var homeRow: TVHomeRow {
        TVHomeRow(id: "r1", title: "", source: "favorites", itemLimit: 20, own: false, hidden: false)
    }

    @Test func onNowCarriesItsFiltersToTheServer() async throws {
        let controller = try makeController()
        var asked: [String: String] = [:]
        client.onNow = { query in
            asked = query
            return try LiveTVFixture.decode(TVOnNowPage.self, "tv_on_now")
        }
        let answer = try await controller.handle(command: "tv.onNow", payload: [
            "search": .string("  news "), "group": .string("Sport"), "favoritesOnly": .bool(true),
            "programKind": .string("news"), "offset": .number(48), "limit": .number(24)
        ])
        #expect(asked["q"] == "news" && asked["group"] == "Sport" && asked["favorites_only"] == "true")
        #expect(asked["program_kind"] == "news" && asked["offset"] == "48" && asked["limit"] == "24")
        guard case .array(let items)? = answer?.objectValue?["items"] else { return #expect(Bool(false), "no items") }
        #expect(!items.isEmpty)
    }

    @Test func badPagesAndWindowsNeverReachTheServer() async throws {
        let controller = try makeController()
        client.onNow = { _ in
            #expect(Bool(false), "asked the server")
            throw LiveTVTestClient.Unscripted()
        }
        for payload: [String: WebJSON] in [["limit": .number(0)], ["offset": .number(-1)], ["url": .string("x")]] {
            await #expect(throws: WebBridgeError.self) {
                _ = try await controller.handle(command: "tv.onNow", payload: payload)
            }
        }
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handle(
                command: "tv.guide", payload: ["startMs": .number(2_000), "endMs": .number(1_000)])
        }
    }

    @Test func aFavouriteTellsTheOpenLists() async throws {
        let controller = try makeController()
        _ = try await controller.handle(
            command: "tv.setFavorite", payload: ["channelID": .string("c"), "favorite": .bool(true)])
        #expect(client.favorites == ["c": true] && events.changes == 1)
        client.favorite = { throw LiveTVTestClient.offline }
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handle(
                command: "tv.setFavorite", payload: ["channelID": .string("c"), "favorite": .bool(false)])
        }
        #expect(client.favorites == ["c": true] && events.changes == 1)
    }

    // MARK: - Home rows

    private func homeRows(_ controller: WebSessionController) async throws -> [WebJSON] {
        let answer = try await controller.handle(command: "tv.homeRows", payload: [:])
        guard case .array(let rows)? = answer?.objectValue?["rows"] else { return [] }
        return rows
    }

    @Test func aRowThatCannotBeReadLeavesTheOthers() async throws {
        let controller = try makeController()
        let broken = TVHomeRow(
            id: "r2", title: "", source: "group", group: "Gone", itemLimit: 20, own: true, hidden: false)
        client.homeRows = { [homeRow] in [broken, homeRow] }
        client.onNow = { query in
            if query["group"] != nil { throw SiloAPIError.problem(LiveTVTestClient.problem(404)) }
            return try LiveTVFixture.decode(TVOnNowPage.self, "tv_on_now")
        }
        #expect(try await homeRows(controller).map { $0.objectValue?["id"] } == [.string("r1")])
    }

    /// Answering with no rows would take them off Home.
    @Test func aServerThatIsGoneIsNotAnEmptyHome() async throws {
        let controller = try makeController()
        client.homeRows = { [homeRow] in [homeRow] }
        client.onNow = { _ in throw LiveTVTestClient.offline }
        await #expect(throws: WebBridgeError.self) { _ = try await homeRows(controller) }
    }

    @Test func savedRowsKeepTheAdministratorsWords() async throws {
        let controller = try makeController()
        let rows: [WebJSON] = [
            .object(["id": .string("r1"), "title": .string("Theirs"), "source": .string("group"),
                     "group": .string("Sport"), "itemLimit": .number(20), "isOwn": .bool(false), "isHidden": .bool(true)]),
            .object(["title": .string("Mine"), "source": .string("favorites"),
                     "itemLimit": .number(20), "isOwn": .bool(true), "isHidden": .bool(false)])
        ]
        _ = try await controller.handle(
            command: "tv.saveHomeRows", payload: ["etag": .string("\"7\""), "rows": .array(rows)])
        #expect(client.savedETag == "\"7\"")
        #expect(client.savedRows.first == .object([
            "id": .string("r1"), "own": .bool(false), "hidden": .bool(true), "after": .null
        ]))
        #expect(client.savedRows.last?.objectValue?["title"] == .string("Mine"))

        client.saveHomeRows = { throw SiloAPIError.problem(LiveTVTestClient.problem(412, "precondition_failed")) }
        do {
            _ = try await controller.handle(
                command: "tv.saveHomeRows", payload: ["etag": .string("\"7\""), "rows": .array([])])
            #expect(Bool(false), "saved over someone else's change")
        } catch let error as WebBridgeError {
            #expect(error.message.contains("changed on another device"))
        }
    }

    // MARK: - Events and connection

    @Test func eventsMoveTheListsOnlyWhenTheyCanHaveMoved() async throws {
        let controller = try makeController()
        controller.handleTVEvent(.collectionsChanged(lineupRevision: "a"))
        #expect(events.changes == 1)
        controller.handleTVEvent(.collectionsChanged(lineupRevision: "a"))
        #expect(events.changes == 1)
        controller.handleTVEvent(.guideChanged(lineupRevision: "a"))
        #expect(events.changes == 2)
        controller.handleTVEvent(.sessionEnded(TVSessionEndedEvent(sessionID: "s", reason: "expired")))
        #expect(events.changes == 2)
    }

    @Test func aGuideChangeReadsTheCapabilityEvenWhenTheRevisionStands() async throws {
        let controller = try makeController()
        client.capability = {
            TVCapabilityAnswer(capability: TVCapability(state: "available", allowed: false), etag: nil)
        }
        controller.handleTVEvent(.guideChanged(lineupRevision: "a"))
        await waitUntil { controller.liveTVModel?.capability?.allowed == false }
        for revision in ["a", nil] {
            let allowed = revision == "a"
            client.capability = {
                TVCapabilityAnswer(capability: TVCapability(state: "available", allowed: allowed), etag: nil)
            }
            controller.handleTVEvent(.guideChanged(lineupRevision: revision))
            await waitUntil { controller.liveTVModel?.isAvailable == allowed }
            #expect(controller.liveTVModel?.isAvailable == allowed)
        }
        #expect(client.capabilityETags.count == 3)
    }

    @Test func openListsReadAgainWhenTheConnectionReturnsAndWhenTheMacWakes() async throws {
        let controller = try makeController()
        let monitor = ConnectionAvailabilityMonitor(probe: SiloConnectionProbe())
        controller.interruption.isWatchingAvailability = true
        _ = try await controller.handle(command: "tv.state", payload: [:])
        client.capability = { throw LiveTVTestClient.offline }
        controller.monitorDidLoseConnection(monitor, reason: .probeFailed)
        #expect(events.changes == 0)
        // Nothing the outage did says Live TV was turned off.
        let state = try await controller.handle(command: "tv.state", payload: [:])
        #expect(state?.objectValue?["availability"] == .string("available"))
        controller.monitorDidRestoreConnection(monitor)
        #expect(events.changes == 1)
        controller.catalogDidWake()
        #expect(events.changes == 2)
        controller.stop()
    }

    @Test func resumeAtLiveIsALocalSwitchThatReachesTheOpenChannel() async throws {
        let suite = "astrid.tests.resumeAtLive.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = try makeController()
        defer { controller.stop() }
        controller.localPreferences = defaults
        let model = AccountPreferencesModel(client: HomeClient(), scope: { nil })
        let key = WebPreferenceItem.resumeAtLiveKey
        func shown() -> WebPreferenceItem? {
            controller.preferenceGroup(PreferenceGroup(id: "tv", title: "Live TV", items: []), model: model)
                .items.first { $0.key == key }
        }
        #expect(shown()?.value == .bool(false) && shown()?.writeScope == "client_local")
        // Offered before the server's own settings are read.
        let unread = controller.settingsGroups([], model: model)
        #expect(unread.first { $0.id == "tv" }?.items.map(\.key) == [key])

        _ = try await controller.handle(command: "tv.watch", payload: ["channelID": .string("ch-000")])
        let channel = try #require(controller.playback.channel)
        #expect(!channel.info.resumesAtLive())
        #expect(WebPreferenceItem.isLocalKey(key))
        _ = try await controller.handleLocalPreferenceSet(key: key, fields: ["value": .bool(true)], model: model)
        #expect(channel.info.resumesAtLive() && shown()?.value == .bool(true))
        _ = try controller.handleLocalPreferenceReset(key: key, model: model)
        #expect(!channel.info.resumesAtLive())
        controller.retireLiveTV()
    }

    @Test func theChannelFollowsTheConnectionAndLeavesWithTheProfile() async throws {
        let controller = try makeController()
        let monitor = ConnectionAvailabilityMonitor(probe: SiloConnectionProbe())
        controller.interruption.isWatchingAvailability = true
        _ = try await controller.handle(
            command: "tv.watch", payload: ["channelID": .string("ch-000"), "programKind": .string("news")])
        let channel = try #require(controller.playback.channel)
        #expect(channel.filter.programKind == nil)
        controller.monitorDidLoseConnection(monitor, reason: .probeFailed)
        #expect(controller.playback.model?.isServerUnavailable == true)
        controller.monitorDidRestoreConnection(monitor)
        #expect(controller.playback.model?.isServerUnavailable == false)
        controller.retireLiveTV()
        #expect(controller.playback.channel == nil && controller.playback.mode == .hidden)
        controller.stop()
    }
}
