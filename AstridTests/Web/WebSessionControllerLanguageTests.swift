//
//  WebSessionControllerLanguageTests.swift
//  AstridTests
//
//  The bridge's language flow: the acting profile's `ui.app_language` is read
//  from Silo's effective settings when the profile's Home becomes active,
//  adopted from the Settings page's answers (load, sync, write, reset) and
//  reported on the app-state snapshot (`language`) and as `app.languageChanged`.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// A stub effective-settings reader returning a scripted `ui.app_language`
/// value, counting the reads.
actor AppLanguageEffectiveStub: PreferencesReading {
    private(set) var reads = 0
    private var language: String?

    init(language: String?) {
        self.language = language
    }

    func setLanguage(_ value: String?) { language = value }

    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings {
        reads += 1
        return EffectiveSettings(items: [
            EffectiveSettingValue(
                key: "ui.app_language", value: language.map { .string($0) },
                source: language == nil ? "default" : "profile", scope: language == nil ? "default" : "profile"
            )
        ])
    }

    func account(_ scope: ProfileScope) async throws -> AccountMe {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }

    func systemInfo(_ scope: ProfileScope) async throws -> SystemInfo {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }

    func settingsContract(_ scope: ProfileScope) async throws -> SettingsManifest {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }

    func setSetting(
        key: String, value: PreferenceValue, scopeName: String, _ scope: ProfileScope
    ) async throws -> SettingValue {
        SettingValue(key: key, scope: scopeName, value: value.webJSON, revision: 2)
    }

    func deleteSetting(key: String, scopeName: String, _ scope: ProfileScope) async throws {}
}

/// One test's controller with an isolated language environment (no defaults
/// writes) and a scripted effective-settings reader.
@MainActor
private func makeLanguageEnvironment() -> AppLanguageEnvironment {
    AppLanguageEnvironment(
        shipped: ["en", "es", "de", "ja"],
        systemLanguages: ["en-GB", "en"],
        defaults: UserDefaults(suiteName: "astrid.tests.language.\(UUID().uuidString)")!,
        writesProcessLanguage: false
    )
}

@MainActor
private func makeLanguageController(
    language: String?,
    environment: AppLanguageEnvironment? = nil
) throws -> (WebSessionController, AppLanguageEffectiveStub) {
    let environment = environment ?? makeLanguageEnvironment()
    let container = try ModelContainer(
        for: SavedServer.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    let controller = WebSessionController(
        modelContext: ModelContext(container),
        openExternal: { _ in }
    )
    let baseURL = URL(string: "http://10.0.0.2.test:8090")!
    let profile = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )
    controller.languageEnvironmentOverride = environment
    controller.homeModel = HomeModel(
        client: EmptyHomeReading(),
        baseURL: baseURL,
        profile: profile,
        accountName: "laura",
        scope: {
            ProfileScope(baseURL: baseURL, accessToken: "token", profileID: profile.id, profileToken: nil)
        },
        posterWidth: { nil }
    )
    let stub = AppLanguageEffectiveStub(language: language)
    controller.languageEffectiveReader = stub
    controller.savedServer = WebSessionController.SavedServerRef(
        baseURL: baseURL, serverID: "srv-1", rememberedProfileID: profile.id
    )
    return (controller, stub)
}

private actor EmptyHomeReading: HomeReading {
    func layout(_ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }
    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        HomeSection(id: sectionID, sectionType: "continue_watching", title: "", isFeatured: false,
                    isCustom: false, items: [], collections: [], hasMore: false, libraryID: nil)
    }
    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

@MainActor
struct WebSessionControllerLanguageTests {
    /// The profile's Home becoming active reads the effective settings and
    /// applies the profile's language; the snapshot carries the resolved tag
    /// and the frontend is told with `app.languageChanged`.
    @Test
    func activatingAProfileAppliesItsLanguageAndReportsIt() async throws {
        let (controller, stub) = try makeLanguageController(language: "es")
        var events: [(String, WebJSON?)] = []
        controller.emit = { events.append(($0, $1)) }
        controller.observeLanguageEnvironment()

        await controller.refreshAppLanguage()

        #expect(await stub.reads == 1)
        #expect(controller.currentSnapshot().language == "es")
        let languageEvent = try #require(events.last(where: { $0.0 == WebBridgeEvents.languageChanged }))
        let payload = try #require(languageEvent.1).decode(WebAppLanguagePayload.self)
        #expect(payload.schema == WebAppLanguagePayload.schemaVersion)
        #expect(payload.language == "es")
        #expect(events.map(\.0).contains(WebBridgeEvents.localizationChanged))
    }

    /// A live interface language change drops native-localized page caches and
    /// asks visible screens to reload so tooltip guidance follows the language.
    @Test
    func languageChangeDropsLocalizedPagesAndReloadsVisibleScreens() async throws {
        let (controller, stub) = try makeLanguageController(language: "en")
        controller.observeLanguageEnvironment()
        var events: [String] = []
        controller.emit = { event, _ in events.append(event) }
        let base = try #require(URL(string: "http://10.0.0.2.test:8090"))
        controller.titleModels["movie:heat"] = TitleDetailModel(
            client: TitleStub(movie: nil),
            itemID: "movie:heat",
            scope: {
                ProfileScope(
                    baseURL: base, accessToken: "token", profileID: "p-owner",
                    profileToken: nil)
            },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )

        await stub.setLanguage("es")
        await controller.refreshAppLanguage()

        #expect(controller.titleModels.isEmpty)
        #expect(events.contains(WebBridgeEvents.languageChanged))
        #expect(events.contains(WebBridgeEvents.localizationChanged))
    }

    /// "Match device" (null) resolves to the device language list; the
    /// snapshot reports the resolved tag, not "null".
    @Test
    func nullPreferenceResolvesToTheDeviceLanguage() async throws {
        let (controller, _) = try makeLanguageController(language: nil)
        await controller.refreshAppLanguage()
        #expect(controller.currentSnapshot().language == "en")
    }

    /// A later read that answers a different value changes the language and
    /// notifies again (the profile's preference changed on the server).
    @Test
    func aLaterReadAppliesAChangedPreference() async throws {
        let (controller, stub) = try makeLanguageController(language: "es")
        var observed: [String] = []
        controller.observeLanguageEnvironment()
        controller.emit = { event, payload in
            guard event == WebBridgeEvents.languageChanged,
                  let payload, let decoded = try? payload.decode(WebAppLanguagePayload.self) else { return }
            observed.append(decoded.language)
        }
        await controller.refreshAppLanguage()
        #expect(controller.currentSnapshot().language == "es")

        await stub.setLanguage("ja")
        await controller.refreshAppLanguage()
        #expect(controller.currentSnapshot().language == "ja")
        #expect(observed == ["es", "ja"])
    }

    /// The Settings page's answer (a load, sync, write or reset) adopts the
    /// `ui.app_language` value it carries: the composition surfaces the
    /// setting as a language picker and the answer applies its effective
    /// value without a second effective-settings read.
    @Test
    func theSettingsStateAdoptsTheStoredLanguageAtOnce() async throws {
        let environment = makeLanguageEnvironment()
        let (controller, _) = try makeLanguageController(language: nil, environment: environment)
        let model = AccountPreferencesModel(
            client: PreferenceStub(current: "es"),
            scope: { ProfileScope(baseURL: URL(string: "http://10.0.0.2.test:8090")!, accessToken: "t", profileID: "p-owner", profileToken: nil) }
        )
        controller.preferencesModel = model
        await model.load()
        let item = try #require(model.preferences?.groups.flatMap(\.items).first { $0.key == "ui.app_language" })
        #expect(item.kind == "language")
        #expect(item.unsetLabel == "Match device")
        #expect(item.value == .string("es"))
        controller.adoptAppLanguage(from: model)
        #expect(environment.current.tag == "es")
    }

    /// Signing out returns the interface to the device language.
    @Test
    func signingOutRestoresTheDeviceLanguage() async throws {
        let environment = AppLanguageEnvironment(
            shipped: ["en", "es", "de", "ja"],
            systemLanguages: ["en-GB", "en"],
            defaults: UserDefaults(suiteName: "astrid.tests.language.\(UUID().uuidString)")!,
            writesProcessLanguage: false
        )
        environment.apply(stored: "ja")
        let (controller, _) = try makeLanguageController(language: "ja", environment: environment)
        #expect(environment.current.tag == "ja")
        controller.resetAppLanguageToDevice()
        #expect(environment.current.tag == "en")
    }
}

/// A minimal `PreferencesReading` whose effective `ui.app_language` is the
/// given value (for the Settings-page adoption path).
private final class PreferenceStub: PreferencesReading, @unchecked Sendable {
    let current: String?

    init(current: String?) { self.current = current }

    func account(_ scope: ProfileScope) async throws -> AccountMe {
        AccountMe(id: "a1", username: "laura", email: "", role: "user", permissions: [], downloadAllowed: true)
    }
    func systemInfo(_ scope: ProfileScope) async throws -> SystemInfo {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }
    func settingsContract(_ scope: ProfileScope) async throws -> SettingsManifest {
        SettingsManifest(revision: 35, definitions: [
            SettingsManifestDefinition(
                key: "ui.app_language", label: "App language", description: "Language of the app.",
                category: "appearance", allowedScopes: ["profile"],
                valueSchema: SettingsValueSchema(type: "language_tag", nullable: true),
                defaultValue: nil, deprecated: false, suggestedOptions: "app_languages",
                unsetLabel: "Match device"
            )
        ], optionSets: [
            "app_languages": SettingsOptionSet(type: "language_tag", options: [
                SettingsOptionSetEntry(value: .string("en"), label: nil),
                SettingsOptionSetEntry(value: .string("es"), label: nil),
                SettingsOptionSetEntry(value: .string("de"), label: nil),
                SettingsOptionSetEntry(value: .string("ja"), label: nil)
            ])
        ])
    }
    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings {
        EffectiveSettings(items: [
            EffectiveSettingValue(
                key: "ui.app_language", value: current.map { .string($0) },
                source: current == nil ? "default" : "profile", scope: current == nil ? "default" : "profile"
            )
        ])
    }
    func setSetting(key: String, value: PreferenceValue, scopeName: String, _ scope: ProfileScope) async throws -> SettingValue {
        SettingValue(key: key, scope: scopeName, value: value.webJSON, revision: 2)
    }
    func deleteSetting(key: String, scopeName: String, _ scope: ProfileScope) async throws {}
}
