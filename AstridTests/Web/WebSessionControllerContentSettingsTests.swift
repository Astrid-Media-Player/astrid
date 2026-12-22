//
//  WebSessionControllerContentSettingsTests.swift
//  AstridTests
//
//  The Settings Content tab's profile preferences reach the browsing UI:
//  advisory age and episode spoiler switches refresh `preferences.appearance`,
//  and changing the metadata language drops localized page caches and asks
//  visible screens to re-read.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private actor ContentSettingsHomeReading: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }

    func sectionItems(
        sectionID: String, _ scope: ProfileScope, itemLimit: Int?
    ) async throws -> HomeSection {
        HomeSection(
            id: sectionID, sectionType: "continue_watching", title: "", isFeatured: false,
            isCustom: false, items: [], collections: [], hasMore: false, libraryID: nil)
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(
        surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope
    ) async throws {}
    func setFavorite(
        _ favorite: Bool, itemID: String, _ scope: ProfileScope
    ) async throws {}
    func setWatchlist(
        _ inWatchlist: Bool, itemID: String, _ scope: ProfileScope
    ) async throws {}
}

@MainActor
struct WebSessionControllerContentSettingsTests {
    private func makeController() throws -> (WebSessionController, AccountPreferencesModel) {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container), openExternal: { _ in })
        let baseURL = URL(string: "http://10.0.0.2.test:8090")!
        let profile = AccountProfile(
            id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false,
            isChild: false, isPrimary: true)
        let home = HomeModel(
            client: ContentSettingsHomeReading(),
            baseURL: baseURL,
            profile: profile,
            accountName: "laura",
            scope: {
                ProfileScope(
                    baseURL: baseURL, accessToken: "token", profileID: "p-owner",
                    profileToken: nil)
            },
            posterWidth: { nil }
        )
        controller.homeModel = home
        let stub = ProfileSettingsStub(profile: ProfileRecord(
            id: profile.id, name: profile.name, hasPIN: false, isChild: false, isPrimary: true,
            avatar: "", avatarSource: "none", avatarURL: nil))
        stub.definitions = [
            SettingsManifestDefinition(
                key: "catalog.metadata_language", label: "Metadata language", description: "",
                category: "catalog", allowedScopes: ["profile"],
                valueSchema: SettingsValueSchema(type: "language_tag"),
                defaultValue: nil, deprecated: false),
            SettingsManifestDefinition(
                key: "catalog.hide_unwatched_episode_images",
                label: "Blur unwatched episode images", description: "",
                category: "catalog", allowedScopes: ["profile"],
                valueSchema: SettingsValueSchema(type: "boolean"),
                defaultValue: .bool(false), deprecated: false),
            SettingsManifestDefinition(
                key: "catalog.hide_unwatched_episode_overviews",
                label: "Hide unwatched episode descriptions", description: "",
                category: "catalog", allowedScopes: ["profile"],
                valueSchema: SettingsValueSchema(type: "boolean"),
                defaultValue: .bool(false), deprecated: false)
        ]
        let settings = AccountPreferencesModel(
            client: stub, scope: { await home.scope() })
        controller.preferencesModel = settings
        return (controller, settings)
    }

    @Test
    func spoilerWritesRefreshAppearanceWithoutReloadingLocalizedMedia() async throws {
        let (controller, settings) = try makeController()
        defer { controller.stop() }
        await settings.load()
        var events: [(String, WebJSON?)] = []
        controller.emit = { events.append(($0, $1)) }

        _ = try await controller.handlePreferencesSet([
            "key": .string("catalog.hide_unwatched_episode_images"),
            "value": .bool(true)
        ])

        #expect(events.map(\.0) == [WebBridgeEvents.appearanceChanged])
        #expect(events.first?.1 == .string("catalog.hide_unwatched_episode_images"))
        #expect(controller.playback.episodeSpoilers.hideImages == true)
        #expect(controller.playback.episodeSpoilers.hideOverviews == false)
    }

    @Test
    func metadataLanguageWritesDropLocalizedPageCachesAndNotifyScreens() async throws {
        let (controller, settings) = try makeController()
        defer { controller.stop() }
        await settings.load()
        let baseURL = URL(string: "http://10.0.0.2.test:8090")!
        controller.libraryModels["1"] = LibraryModel(
            client: HomeClient(), baseURL: baseURL,
            library: Library(id: "1", name: "Movies", kind: .movies),
            scope: { nil }, posterWidth: { nil })
        var events: [(String, WebJSON?)] = []
        controller.emit = { events.append(($0, $1)) }

        _ = try await controller.handlePreferencesSet([
            "key": .string("catalog.metadata_language"),
            "value": .string("fr")
        ])

        #expect(controller.libraryModels.isEmpty)
        #expect(events.map(\.0) == [
            WebBridgeEvents.appearanceChanged, WebBridgeEvents.localizationChanged
        ])
    }
}
