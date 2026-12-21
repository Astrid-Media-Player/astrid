//
//  ThemeMusicBridgeTests.swift
//  AstridTests
//
//  The theme music bridge: the frontend title.themeMusic report reaches the
//  theme player through the session controller.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

// MARK: - Bridge

@MainActor
@Suite("Theme music bridge")
struct WebSessionControllerThemeMusicTests {
    private func makeController() throws -> (WebSessionController, ThemeSongReadingStub) {
        // The theme player's tests drive a scripted transport; the live
        // AVPlayer transport must never be constructed in the test host.
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        controller.themeMusicTransport = ThemeAudioTransportSpy()
        let base = URL(string: "http://10.0.0.2:8090")!
        let profile = AccountProfile(
            id: "p-owner", name: "Owner", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
        )
        controller.homeModel = HomeModel(
            client: ThemeHomeReadingStub(),
            baseURL: base,
            profile: profile,
            accountName: "owner",
            scope: {
                ProfileScope(baseURL: base, accessToken: "token", profileID: profile.id, profileToken: nil)
            },
            posterWidth: { nil }
        )
        let client = ThemeSongReadingStub()
        controller.themeMusicClient = client
        return (controller, client)
    }

    @Test
    func theThemeMusicReportDrivesThePlayerAndEnteringLeavesItOff() async throws {
        let (controller, _) = try makeController()
        let report = try await controller.handleTitleThemeMusic([
            "itemID": .string("movie:heat-1995"),
            "loading": .bool(false),
            "themes": .object([
                "ownerID": .string("movie:heat-1995"),
                "items": .array([
                    .object([
                        "id": .string("7"), "title": .string("Opening"),
                        "durationSeconds": .number(60), "container": .string("mp3")
                    ])
                ])
            ])
        ])
        _ = report
        let model = try #require(controller.themeMusic)
        #expect(model.destination == .title(
            itemID: "movie:heat-1995",
            themes: ThemeSongSet(
                ownerID: "movie:heat-1995",
                items: [ThemeSong(id: "7", title: "Opening", durationSeconds: 60, container: "mp3")]
            )
        ))
        // Leaving the title screen stops it.
        _ = try await controller.handleTitleThemeMusic([:])
        #expect(model.destination == .none)
    }

    @Test
    func theFrontendReportEnvelopeDecodesAndReachesThePlayer() async throws {
        let (controller, _) = try makeController()
        let client = ThemeSettingsReadingStub()
        let transport = ThemeAudioTransportSpy()
        controller.themeMusicClient = client
        controller.themeMusicTransport = transport
        // Exactly what TitleDetailScreen sends after the detail settles.
        let envelope = #"{"id":"r1","command":"title.themeMusic","payload":{"itemID":"movie:heat-1995","# +
            #""loading":false,"themes":{"ownerID":"movie:heat-1995","items":[{"id":"7","title":"Opening","# +
            #""durationSeconds":60,"container":"mp3"}]}}}"#
        let request = try WebBridgeDecoder.decode(data: Data(envelope.utf8))
        _ = try await controller.handle(command: request.command, payload: request.payload?.objectValue)
        for _ in 0..<5 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 10_000_000)
        #expect(controller.themeMusic?.activeOwner == "movie:heat-1995")
        #expect(transport.loadedURLs.count == 1)
        #expect(transport.playCount >= 1)

        // The unmount report ({}) stops it.
        let stopEnvelope = #"{"id":"r2","command":"title.themeMusic","payload":{}}"#
        let stopRequest = try WebBridgeDecoder.decode(data: Data(stopEnvelope.utf8))
        _ = try await controller.handle(command: stopRequest.command, payload: stopRequest.payload?.objectValue)
        #expect(controller.themeMusic?.activeOwner == nil)
    }

    @Test
    func expandingAndMinimisingThePlayerPausesAndResumesTheVisibleTheme() async throws {
        let (controller, _) = try makeController()
        controller.themeMusicClient = ThemeSettingsReadingStub()
        let transport = ThemeAudioTransportSpy()
        controller.themeMusicTransport = transport
        let watch = try WatchState(data: Data(#"{"versions":[{"file_id":"42","container":"mkv"}]}"#.utf8))
        let stage = controller.playback
        _ = stage.prepare(watch: watch, itemID: "42")
        try await controller.handleTitleThemeMusic([
            "itemID": .string("movie:heat-1995"),
            "themes": .object([
                "ownerID": .string("movie:heat-1995"),
                "items": .array([.object(["id": .string("7"), "container": .string("mp3")])])
            ])
        ])
        let model = try #require(controller.themeMusic)
        #expect(model.activeOwner == nil)

        // Playback observation runs on the main actor after each mode change.
        stage.minimise()
        for _ in 0..<100 where model.activeOwner == nil { await Task.yield() }
        await model.loadTask?.value
        #expect(transport.playCount == 1)
        stage.expand()
        for _ in 0..<100 where !model.isSuspended { await Task.yield() }
        #expect(transport.pauseCount == 1)
        stage.minimise()
        for _ in 0..<100 where model.isSuspended { await Task.yield() }
        #expect(transport.playCount == 2)
        #expect(transport.loadedURLs.count == 1)
        stage.stop()
    }

    @Test
    func aMalformedThemesPayloadIsRefused() async throws {
        let (controller, _) = try makeController()
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleTitleThemeMusic([
                "itemID": .string("movie:heat-1995"),
                "themes": .string("not an object")
            ])
        }
    }

    @Test
    func switchingProfilesDropsTheThemeMusicPlayer() async throws {
        let (controller, _) = try makeController()
        _ = try await controller.handleTitleThemeMusic(["itemID": .string("movie:heat-1995"), "loading": .bool(true)])
        #expect(controller.themeMusic != nil)
        controller.clearPageCaches()
        #expect(controller.themeMusic == nil)
    }

    @Test
    func theWholeReportChainLoadsAndPlaysTheTheme() async throws {
        let (controller, _) = try makeController()
        let client = ThemeSettingsReadingStub()
        let transport = ThemeAudioTransportSpy()
        controller.themeMusicClient = client
        controller.themeMusicTransport = transport
        _ = try await controller.handleTitleThemeMusic([
            "itemID": .string("movie:heat-1995"),
            "loading": .bool(false),
            "themes": .object([
                "ownerID": .string("movie:heat-1995"),
                "items": .array([
                    .object([
                        "id": .string("7"), "title": .string("Opening"),
                        "durationSeconds": .number(60), "container": .string("mp3")
                    ])
                ])
            ])
        ])
        for _ in 0..<5 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 5_000_000)
        #expect(transport.loadedURLs.count == 1)
        #expect(transport.playCount >= 1)
        #expect(controller.themeMusic?.activeOwner == "movie:heat-1995")
        _ = client
    }

    @Test
    func theTitleDetailPayloadCarriesTheThemeSet() throws {
        let detail = try JSONDecoder().decode(TitleDetail.self, from: Data(#"""
        {"content_id": "movie:heat-1995", "type": "movie", "title": "Heat",
         "themes": {"owner_id": "movie:heat-1995",
           "items": [{"id": "7", "title": "Opening", "duration_seconds": 60, "container": "mp3"}]}}
        """#.utf8))
        let model = TitleDetailModel(
            client: ThemeTitleReadingStub(detail: detail), itemID: "movie:heat-1995",
            scope: { nil }, artworkWidths: { .init(poster: nil, backdrop: nil) }
        )
        let payload = WebSessionController.titleDetail(detail, model: model)
        #expect(payload.themes?.ownerID == "movie:heat-1995")
        #expect(payload.themes?.items.first?.id == "7")
        #expect(payload.themes?.items.first?.container == "mp3")
    }
}

/// A title reading that answers one fixed detail; the model is only used to
/// build a payload.
private struct ThemeTitleReadingStub: TitlePageClient {
    let detail: TitleDetail
    func item(itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?) async throws -> TitleDetail {
        detail
    }
    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] { [] }
    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] { [] }
    func similar(itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?) async throws -> [CatalogCard] { [] }
    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity { .unknown }
}

/// The minimal Home reading the bridge tests need: the theme-music handlers
/// only read the profile scope.
private actor ThemeHomeReadingStub: HomeReading {
    func layout(_ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }
    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }
    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

/// A reading answering the theme capability, the playback grant and the
/// effective theme-music settings, so the bridge's whole theme chain can run
/// without a server.
private final class ThemeSettingsReadingStub: ThemeSongReading, PreferencesReading, @unchecked Sendable {
    private(set) var requestedKeys: [String] = []
    var enabled = true
    var loop = false

    func themeSongsCapability(_ scope: ProfileScope) async throws -> ThemeSongsCapability {
        ThemeSongReadingStub.availableCapability
    }

    func themePlayback(
        ownerID: String, themeID: String, acceptedFormats: [ThemeAudioFormat], _ scope: ProfileScope
    ) async throws -> ThemePlaybackGrant {
        ThemeSongReadingStub.originalGrant
    }

    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings {
        EffectiveSettings(items: [
            EffectiveSettingValue(
                key: ThemeMusicPreferences.enabledKey, value: .bool(enabled), source: "profile", scope: "profile"),
            EffectiveSettingValue(
                key: ThemeMusicPreferences.loopKey, value: .bool(loop), source: "profile", scope: "profile")
        ])
    }

    func account(_ scope: ProfileScope) async throws -> AccountMe {
        AccountMe(id: "a1", username: "laura", email: "", role: "user", permissions: [], downloadAllowed: true)
    }
    func systemInfo(_ scope: ProfileScope) async throws -> SystemInfo {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }
    func settingsContract(_ scope: ProfileScope) async throws -> SettingsManifest {
        SettingsManifest(revision: 35, definitions: [])
    }
    func setSetting(key: String, value: PreferenceValue, scopeName: String, _ scope: ProfileScope) async throws -> SettingValue {
        SettingValue(key: key, scope: scopeName, value: value.webJSON, revision: 1)
    }
    func deleteSetting(key: String, scopeName: String, _ scope: ProfileScope) async throws {}
    func requestsStatus(_ scope: ProfileScope) async throws -> RequestsStatus {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }
    func userLibraries(_ scope: ProfileScope) async throws -> UserLibraryCollection {
        UserLibraryCollection(items: [])
    }
}
