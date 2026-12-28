//
//  UserStateSyncTests.swift
//  AstridTests
//
//  Lists and settings changed on another client.
//

@testable import Astrid
import Foundation
import SwiftData
import Testing

@MainActor
struct UserStateSyncTests {
    private func controller() throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        let url = try #require(URL(string: "http://10.0.0.2.test:8090"))
        controller.homeModel = HomeModel(
            client: HomeClient(session: SiloStubProtocol.session()), baseURL: url,
            profile: AccountProfile(
                id: "p", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true),
            accountName: "laura",
            scope: { ProfileScope(baseURL: url, accessToken: "token", profileID: "p", profileToken: nil) },
            posterWidth: { nil })
        return controller
    }

    @Test(arguments: ["history", "home_dismissal", "not_interested", "favorite", "watchlist"])
    func aChangeElsewhereRefreshesTheOpenPagesOnce(change: String) async throws {
        let controller = try controller()
        defer { controller.stop() }
        var refreshed: [String] = []
        controller.emit = { event, _ in refreshed.append(event) }
        for _ in 0 ..< 3 {
            controller.handleUserStateChanged(UserStateChangedEvent(
                profileID: "p", contentID: "movie:1", change: change, isFavorite: true, inWatchlist: true))
        }
        await waitUntilAsync { refreshed.contains(WebBridgeEvents.titleChanged) }
        #expect(refreshed.filter { $0 == WebBridgeEvents.titleChanged }.count == 1)
    }

    @Test
    func ordinaryProgressStillWaitsForTheStop() async throws {
        let controller = try controller()
        defer { controller.stop() }
        controller.handleUserStateChanged(UserStateChangedEvent(
            profileID: "p", contentID: "movie:1", change: "progress"))
        #expect(controller.catalogSync.watchedRefreshTask == nil)
    }

    /// Nothing was missed, so the catalogue is not read again.
    @Test
    func ordinaryProgressIsShownOnceWhenTheConnectionIsRenewed() async throws {
        let controller = try controller()
        defer { controller.stop() }
        let realtime = ScanRealtimeStub()
        controller.realtimeClient = realtime
        controller.startRealtimeEventsIfNeeded()
        await waitUntilAsync { controller.realtimeEvents?.isConnected == true }
        var events: [String] = []
        controller.emit = { event, _ in events.append(event) }

        controller.realtimeEvents?.onRenewed?()
        #expect(!events.contains(WebBridgeEvents.playbackStopped))

        controller.handleUserStateChanged(UserStateChangedEvent(
            profileID: "p", contentID: "movie:1", change: "progress"))
        controller.realtimeEvents?.onRenewed?()
        controller.realtimeEvents?.onRenewed?()

        #expect(events.filter { $0 == WebBridgeEvents.playbackStopped }.count == 1)
        #expect(!events.contains(WebBridgeEvents.catalogChanged))
    }

    @Test
    func aSettingChangedElsewhereReachesAnOpenSettingsPage() async throws {
        let controller = try controller()
        defer { controller.stop() }
        let stub = ProfileSettingsStub(profile: ProfileRecord(
            id: "p", name: "Laura", hasPIN: false, isChild: false, isPrimary: true,
            avatar: "", avatarSource: "none", avatarURL: nil))
        stub.definitions = [SettingsManifestDefinition(
            key: "home.hide_watched_items", label: "Hide watched", description: "", category: "navigation",
            allowedScopes: ["profile"], valueSchema: SettingsValueSchema(type: "boolean"),
            defaultValue: .bool(false), deprecated: false)]
        let model = AccountPreferencesModel(client: stub, scope: { [weak controller] in
            await controller?.homeModel?.scope()
        })
        controller.preferencesModel = model
        await model.load()
        var events: [String] = []
        controller.emit = { event, _ in events.append(event) }

        // Nothing is different: this Mac's own write coming back.
        controller.handleUserSettingsChanged(try event("home.hide_watched_items"))
        await waitUntilAsync { controller.catalogSync.settingsRefreshTask == nil }
        try await Task.sleep(for: .milliseconds(50))
        #expect(events.isEmpty)

        stub.settings["home.hide_watched_items", "profile"] = .bool(true)
        controller.handleUserSettingsChanged(try event("home.hide_watched_items"))
        await waitUntilAsync { events.contains(WebBridgeEvents.preferencesChanged) }
        #expect(events.contains(WebBridgeEvents.homePreferencesChanged))
        #expect(model.preferences?.groups.flatMap(\.items).first?.value == .boolean(true))
    }

    private func event(_ key: String) throws -> UserSettingsChangedEvent {
        try JSONDecoder().decode(
            UserSettingsChangedEvent.self, from: Data(#"{"key":"\#(key)","scope":"profile"}"#.utf8))
    }
}
