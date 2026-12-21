//
//  ThemeMusicSettingsTests.swift
//  AstridTests
//
//  Theme music settings: settings-page composition, effective preference
//  values and the settings capability read.
//

import Foundation
import Testing

@testable import Astrid

// MARK: - Settings

@Suite("Theme music settings")
@MainActor
struct ThemeMusicSettingsTests {
    private func definition(
        _ key: String, label: String? = nil, category: String = "playback", platforms: [String] = []
    ) -> SettingsManifestDefinition {
        SettingsManifestDefinition(
            key: key, label: label ?? key, description: "", category: category, allowedScopes: ["profile", "profile_device"],
            valueSchema: SettingsValueSchema(type: "boolean"), defaultValue: .bool(false),
            deprecated: false, platforms: platforms
        )
    }

    @Test
    func theThemeMusicKeysAreShownInAudioEvenThoughTheManifestListsWebOnly() {
        let manifest = SettingsManifest(revision: 35, definitions: [
            definition("ui.theme_music_enabled", label: "Theme music", platforms: ["web"]),
            definition("ui.theme_music_loop", label: "Loop theme music", platforms: ["web"]),
            definition("playback.audio_language", label: "Preferred audio language"),
            definition("ui.card_unstarted_episode_counts", category: "appearance", platforms: ["web"])
        ])
        let composed = AccountPreferencesModel.compose(
            account: AccountMe(id: "a1", username: "laura", email: "", role: "user", permissions: [], downloadAllowed: true),
            manifest: manifest, effective: EffectiveSettings(items: [
                EffectiveSettingValue(key: "ui.theme_music_loop", value: .bool(true), source: "profile", scope: "profile")
            ])
        )
        let keys = composed.groups.flatMap(\.items).map(\.key)
        #expect(keys.contains("ui.theme_music_enabled"))
        #expect(keys.contains("ui.theme_music_loop"))
        #expect(keys.contains("ui.card_unstarted_episode_counts"))
        let audio = composed.groups.first { $0.id == "audio" }?.items ?? []
        #expect(audio.map(\.key) == ["playback.audio_language", "ui.theme_music_enabled", "ui.theme_music_loop"])
        let loop = audio.first { $0.key == "ui.theme_music_loop" }
        #expect(loop?.kind == "boolean")
        #expect(loop?.value == .boolean(true))
        #expect(loop?.isSet == true)
        let playback = composed.groups.first { $0.id == "playback" }?.items ?? []
        #expect(playback.isEmpty)
    }

    @Test
    func thePreferencesReadTheEffectiveValuesAndDefaultToOff() {
        let preferences = ThemeMusicPreferences(effective: [
            EffectiveSettingValue(key: "ui.theme_music_enabled", value: .bool(true), source: "profile", scope: "profile"),
            EffectiveSettingValue(key: "ui.theme_music_loop", value: .bool(true), source: "profile_device", scope: "profile_device")
        ])
        #expect(preferences == ThemeMusicPreferences(enabled: true, loop: true))
        #expect(ThemeMusicPreferences(effective: []) == .off)
        let malformed = ThemeMusicPreferences(effective: [
            EffectiveSettingValue(key: "ui.theme_music_enabled", value: .string("yes"), source: "profile", scope: "profile")
        ])
        #expect(malformed == .off)
    }

    @Test
    func loadingTheSettingsPageReadsTheThemeCapability() async {
        let stub = ThemeCapabilityPreferencesStub()
        let scope = ProfileScope(
            baseURL: URL(string: "http://10.10.0.2:8090")!, accessToken: "token", profileID: "p", profileToken: nil
        )
        let model = AccountPreferencesModel(client: stub, scope: { scope })
        await model.load()
        // The stub server does not answer the capability route: no capability.
        #expect(model.themeSongsCapability == nil)
    }
}

private final class ThemeCapabilityPreferencesStub: PreferencesReading, @unchecked Sendable {
    func account(_ scope: ProfileScope) async throws -> AccountMe {
        AccountMe(id: "a1", username: "laura", email: "", role: "user", permissions: [], downloadAllowed: true)
    }
    func systemInfo(_ scope: ProfileScope) async throws -> SystemInfo {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }
    func settingsContract(_ scope: ProfileScope) async throws -> SettingsManifest {
        SettingsManifest(revision: 35, definitions: [])
    }
    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings {
        EffectiveSettings(items: [])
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
