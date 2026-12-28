//
//  SettingsProfileTests.swift
//  Astrid
//
//  The Settings page's profile and server additions: language-tag settings,
//  the Audio & Subtitles section taking the audio/subtitle keys, the server's
//  branding name and address, and the profile/profile photo writes.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Settings additions")
struct SettingsAdditionsTests {
    private func definition(
        _ key: String, type: String, category: String, scope: String = "profile",
        values: [String] = [], suggested: String? = nil, unsetLabel: String? = nil,
        bounds: [Double]? = nil
    ) -> SettingsManifestDefinition {
        let schema = SettingsValueSchema(
            type: type,
            values: values.map { SettingsSchemaValue(value: .string($0), label: $0.capitalized) },
            minimum: bounds?.first,
            maximum: bounds?.last
        )
        return SettingsManifestDefinition(
            key: key, label: key, description: "", category: category, allowedScopes: [scope],
            valueSchema: schema, defaultValue: nil, deprecated: false,
            suggestedOptions: suggested, unsetLabel: unsetLabel
        )
    }

    @Test
    func languageSettingsUseTheManifestsOptionSetAndUnsetLabel() {
        let manifest = SettingsManifest(
            revision: 12,
            definitions: [
                definition(
                    "playback.audio_language", type: "language_tag", category: "playback",
                    suggested: "playback_audio_languages", unsetLabel: "Original language"
                ),
                definition(
                    "ui.app_language", type: "language_tag", category: "appearance",
                    suggested: "app_languages", unsetLabel: "Match device"
                )
            ],
            optionSets: [
                "playback_audio_languages": SettingsOptionSet(type: "language_tag", options: [
                    SettingsOptionSetEntry(value: .string("en"), label: nil),
                    SettingsOptionSetEntry(value: .string("pt-BR"), label: nil)
                ])
            ]
        )
        let effective = EffectiveSettings(items: [
            EffectiveSettingValue(key: "playback.audio_language", value: .string("pt-BR"), source: "profile", scope: "profile")
        ])
        let composed = AccountPreferencesModel.compose(
            account: AccountMe(id: "a1", username: "laura", email: "", role: "user", permissions: [], downloadAllowed: true),
            manifest: manifest, effective: effective
        )
        let audio = composed.groups.flatMap(\.items).first { $0.key == "playback.audio_language" }
        #expect(audio?.kind == "language")
        #expect(audio?.unsetLabel == "Original language")
        #expect(audio?.options.map(\.value) == ["en", "pt-BR"])
        #expect(audio?.value == .string("pt-BR"))
        let appLanguage = composed.groups.flatMap(\.items).first { $0.key == "ui.app_language" }
        #expect(appLanguage?.kind == "language")
        #expect(appLanguage?.unsetLabel == "Match device")
        // The app language's option set is absent, so only the unset choice
        // is offered and a stored value would be synthesized into the list.
        #expect(appLanguage?.options.isEmpty == true)
    }

    @Test
    func audioAndSubtitleKeysLandInTheirSections() {
        let manifest = SettingsManifest(revision: 12, definitions: [
            definition("playback.audio_language", type: "language_tag", category: "playback",
                       suggested: "playback_audio_languages", unsetLabel: "Original language"),
            definition("playback.subtitle_mode", type: "enum", category: "playback", values: ["auto", "off"]),
            definition("playback.show_forced_subtitles", type: "boolean", category: "playback"),
            definition("player.subtitle_sync_ms", type: "integer", category: "player", bounds: [-10000, 10000]),
            definition("playback.auto_play_next", type: "boolean", category: "playback")
        ], optionSets: [
            "playback_audio_languages": SettingsOptionSet(type: "language_tag", options: [
                SettingsOptionSetEntry(value: .string("en"), label: nil)
            ])
        ])
        let composed = AccountPreferencesModel.compose(
            account: AccountMe(id: "a1", username: "laura", email: "", role: "user", permissions: [], downloadAllowed: true),
            manifest: manifest, effective: EffectiveSettings(items: [])
        )
        let audio = composed.groups.first { $0.id == "audio" }?.items.map(\.key) ?? []
        #expect(audio == ["playback.audio_language"])
        let subtitles = composed.groups.first { $0.id == "subtitles" }?.items.map(\.key) ?? []
        #expect(Set(subtitles) == [
            "playback.subtitle_mode", "playback.show_forced_subtitles", "player.subtitle_sync_ms"
        ])
        let playback = composed.groups.first { $0.id == "playback" }?.items.map(\.key) ?? []
        #expect(playback == ["playback.auto_play_next"])
    }

    @Test
    func onlyMarkerSettingsThePlayerFollowsAreOffered() {
        let manifest = SettingsManifest(revision: 24, definitions: [
            definition("playback.show_marker_confidence", type: "boolean", category: "playback"),
            definition("playback.show_marker_source", type: "boolean", category: "playback"),
            definition("playback.auto_skip_credits", type: "boolean", category: "playback"),
            definition("playback.auto_skip_recap", type: "boolean", category: "playback"),
            definition("playback.intro_skip_mode", type: "enum", category: "playback", values: ["never", "ask", "always"]),
            definition("playback.auto_play_next", type: "boolean", category: "playback")
        ])
        let composed = AccountPreferencesModel.compose(
            account: AccountMe(id: "a1", username: "laura", email: "", role: "user", permissions: [], downloadAllowed: true),
            manifest: manifest, effective: EffectiveSettings(items: [])
        )
        let keys = composed.groups.flatMap(\.items).map(\.key)
        #expect(keys == ["playback.auto_play_next", "playback.intro_skip_mode", "playback.auto_skip_recap"])
    }

    @Test
    func onlyVideoSkipIntervalsSurfaceAsNumericControls() {
        let videoKeys = ["player.video_skip_back_seconds", "player.video_skip_forward_seconds"]
        let audiobookKeys = ["player.audiobook_skip_back_seconds", "player.audiobook_skip_forward_seconds"]
        let schema = SettingsValueSchema(
            type: "enum",
            values: [
                SettingsSchemaValue(value: .number(5), label: "5 seconds"),
                SettingsSchemaValue(value: .number(10), label: "10 seconds")
            ]
        )
        let manifest = SettingsManifest(revision: 24, definitions: (videoKeys + audiobookKeys).map { key in
            SettingsManifestDefinition(
                key: key, label: key,
                description: "", category: "player", allowedScopes: ["profile"],
                valueSchema: schema, defaultValue: .number(10), deprecated: false
            )
        })
        let composed = AccountPreferencesModel.compose(
            account: AccountMe(id: "a1", username: "laura", email: "", role: "user", permissions: [], downloadAllowed: true),
            manifest: manifest, effective: EffectiveSettings(items: [
                EffectiveSettingValue(key: "player.video_skip_back_seconds", value: .number(10), source: "default", scope: nil)
            ])
        )
        let player = composed.groups.first { $0.id == "player" }?.items ?? []
        #expect(Set(player.map(\.key)) == Set(videoKeys))
        let skip = player.first { $0.key == "player.video_skip_back_seconds" }
        #expect(skip?.kind == "enum_number")
        #expect(skip?.options.map(\.value) == ["5", "10"])
        #expect(skip?.value == .number(10))
    }

    @Test
    func theServerUsesItsBrandingNameAndRequestOrigin() {
        let composed = AccountPreferencesModel.compose(
            account: AccountMe(id: "a1", username: "laura", email: "", role: "user", permissions: [], downloadAllowed: true),
            manifest: SettingsManifest(revision: 1, definitions: []),
            effective: EffectiveSettings(items: []),
            info: SystemInfo(apiMajor: 2, serverVersion: "1.0.0", contractDigest: nil,
                             requestOrigin: "https://silo.example.com",
                             links: .init(openapi: "/api/v2/openapi.json", capabilities: "/api/v2/capabilities")),
            context: AccountPreferencesModel.SettingsContext(
                serverBaseURL: "https://silo.example.com/silo/", serverID: "srv-1",
                profileID: "p1", profileName: "Laura", profileHasPIN: false, profileIsChild: false
            ),
            branding: ServerBranding(serverName: "Living Room Silo", loginSubtitle: "Sign in", accentColor: nil)
        )
        #expect(composed.server.openAPIURL == "https://silo.example.com/silo/api/v2/openapi.json")
        #expect(composed.server.apiDocsURL == "https://silo.example.com/silo/api/v2/docs")
        #expect(composed.server.name == "Living Room Silo")
        #expect(composed.server.address == "https://silo.example.com")
        #expect(composed.server.loginSubtitle == "Sign in")
    }

    @Test
    func allowedScopesAcceptTaggedScopeEntries() throws {
        // The contract's `ScopeEntry`: a bare scope name, or
        // `{scope, introduced_in}` for a scope added in a later revision.
        let json = #"""
        {"revision": 35, "definitions": [
          {"key": "player.subtitle_sync_ms", "label": "Subtitle delay", "category": "player",
           "allowed_scopes": [{"scope": "profile", "introduced_in": 19}, "profile_device"],
           "value_schema": {"type": "integer", "minimum": -10000, "maximum": 10000},
           "default_value": 0},
          {"key": "playback.subtitle_mode", "label": "Subtitles", "category": "playback",
           "allowed_scopes": ["profile", "profile_device"], "value_schema": {"type": "enum",
           "values": [{"value": "auto", "label": "Auto"}]}, "default_value": "auto"}
        ]}
        """#
        let manifest = try JSONDecoder().decode(SettingsManifest.self, from: Data(json.utf8))
        #expect(manifest.revision == 35)
        let sync = manifest.definitions.first { $0.key == "player.subtitle_sync_ms" }
        #expect(sync?.allowedScopes == ["profile", "profile_device"])
        let mode = manifest.definitions.first { $0.key == "playback.subtitle_mode" }
        #expect(mode?.allowedScopes == ["profile", "profile_device"])
        let composed = AccountPreferencesModel.compose(
            account: AccountMe(id: "a1", username: "laura", email: "", role: "user", permissions: [], downloadAllowed: true),
            manifest: manifest, effective: EffectiveSettings(items: [])
        )
        let media = composed.groups.first { $0.id == "subtitles" }?.items.map(\.key) ?? []
        #expect(media == ["playback.subtitle_mode", "player.subtitle_sync_ms"])
    }

    @Test
    func settingsReadsCarryTheDeviceIdentityHeaders() async throws {
        // The effective values resolve `profile_device` overrides against the
        // install's stable device, and the server refuses an effective read
        // without the device header when a definition permits a device override.
        let request = try await WireRecorder.capture { client, scope in
            _ = try? await client.effectiveSettings(scope)
        }
        #expect(request.url.path == "/api/v2/settings/values/effective")
        #expect(request.header("X-Profile-Id") == "p-owner")
        #expect(request.header("X-Silo-Device-Id") == PlaybackDeviceIdentity.id)
        #expect(request.header("X-Silo-Device-Platform") == "macOS")
        #expect(request.header("X-Silo-Client-Family") == "desktop")
    }

    @Test
    func addressTextFallsBackToTheSavedHostAndPort() {
        let context = AccountPreferencesModel.SettingsContext(
            serverBaseURL: "http://10.10.0.2:8090", serverID: nil,
            profileID: "p1", profileName: "Laura", profileHasPIN: false, profileIsChild: false
        )
        #expect(AccountPreferencesModel.addressText(info: nil, context: context) == "10.10.0.2:8090")
    }
}

@Suite("Settings profile writes")
@MainActor
struct SettingsProfileWriteTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p1", profileToken: nil)
    }

    private func record(name: String = "Laura", avatar: String = "", source: String = "none") -> ProfileRecord {
        ProfileRecord(id: "p1", name: name, hasPIN: false, isChild: false, isPrimary: true,
                      avatar: avatar, avatarSource: source, avatarURL: nil)
    }

    @Test
    func renamingTheProfileWritesTheTrimmedName() async {
        let stub = ProfileSettingsStub(profile: record())
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        let saved = await model.updateProfileName("  Alex ")
        #expect(saved)
        #expect(stub.lastUpdate?.name == "Alex")
        #expect(model.profile?.name == "Alex")
    }

    @Test
    func choosingAPresetProfilePhotoSetsThePresetReference() async {
        let stub = ProfileSettingsStub(profile: record())
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        let saved = await model.setProfilePhotoPreset("farm-cow")
        #expect(saved)
        #expect(stub.lastUpdate?.avatar == .value("preset:farm-cow"))
        #expect(model.profile?.avatar == "preset:farm-cow")
    }

    @Test
    func theProfilePhotoCatalogIsSkippedWithoutTheFarmAvatarCapability() async {
        let stub = ProfileSettingsStub(profile: record())
        stub.farmProfilePhotosSupported = false
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })

        await model.load()

        #expect(!model.farmProfilePhotosSupported)
        #expect(model.profilePhotoCatalog == nil)
        #expect(model.profilePhotoUploadEnabled)
        #expect(stub.catalogReads == 0)
    }

    @Test
    func aMissingProfilePhotoCatalogFallsBackOnCapableServers() async {
        let stub = ProfileSettingsStub(profile: record())
        stub.catalogFailure = .problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/not_found",
            title: "Not found", status: 404, detail: "", instance: ""
        ))
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })

        await model.load()

        #expect(model.farmProfilePhotosSupported)
        #expect(model.profilePhotoCatalog?.categories.flatMap(\.presets).count == 40)
        #expect(stub.catalogReads == 1)
    }

    @Test
    func clearingThePinSendsNull() async {
        let stub = ProfileSettingsStub(profile: ProfileRecord(
            id: "p1", name: "Laura", hasPIN: true, isChild: false, isPrimary: true,
            avatar: "", avatarSource: "none", avatarURL: nil))
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        let saved = await model.setProfilePIN("")
        #expect(saved)
        #expect(stub.lastUpdate?.pin == .clear)
    }

    @Test
    func uploadingAProfilePhotoUsesTheAvatarRoute() async {
        let stub = ProfileSettingsStub(profile: record())
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        let saved = await model.uploadProfilePhoto(
            data: Data([0x89, 0x50]), filename: "pic.png", contentType: "image/png")
        #expect(saved)
        #expect(stub.uploadedFilename == "pic.png")
        #expect(model.profile?.avatarSource == "upload")
    }

    @Test
    func aRefusedProfileWriteReportsTheServersReason() async {
        let stub = ProfileSettingsStub(profile: record())
        stub.updateFailure = SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/permission_denied",
            title: "Permission denied", status: 403, detail: "", instance: ""
        ))
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        let saved = await model.setProfileChild(true)
        #expect(!saved)
        #expect(model.profileError == "Only the household's primary profile can change these details.")
    }
}

/// A settings client that also answers the profile routes.
final class ProfileSettingsStub: PreferencesReading, SettingsProfileReading, @unchecked Sendable {
    var profile: ProfileRecord
    var lastUpdate: ProfileUpdateBody?
    var updateFailure: Error?
    var uploadedFilename: String?
    var definitions: [SettingsManifestDefinition] = []
    var settings = ScopedSettings()
    var deletedScopes: [String] = []
    var undeletableScope: String?
    var effectiveFailure: SiloAPIError?
    var farmProfilePhotosSupported = true
    var catalogFailure: SiloAPIError?
    private(set) var catalogReads = 0

    init(profile: ProfileRecord) {
        self.profile = profile
    }

    func account(_ scope: ProfileScope) async throws -> AccountMe {
        AccountMe(id: "a1", username: "laura", email: "", role: "user", permissions: [], downloadAllowed: true)
    }
    func systemInfo(_ scope: ProfileScope) async throws -> SystemInfo {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }
    func settingsContract(_ scope: ProfileScope) async throws -> SettingsManifest {
        SettingsManifest(revision: 1, definitions: definitions)
    }
    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings {
        if let effectiveFailure { throw effectiveFailure }
        return settings.effective
    }
    func setSetting(key: String, value: PreferenceValue, scopeName: String, _ scope: ProfileScope) async throws -> SettingValue {
        settings[key, scopeName] = value.webJSON
        return SettingValue(key: key, scope: scopeName, value: value.webJSON, revision: 1)
    }
    func deleteSetting(key: String, scopeName: String, _ scope: ProfileScope) async throws {
        if scopeName == undeletableScope { throw SiloAPIError.malformedProblem(statusCode: 503) }
        deletedScopes.append(scopeName)
        try settings.delete(key, scopeName)
    }

    func branding(_ scope: ProfileScope) async throws -> ServerBranding {
        ServerBranding(serverName: "Silo", loginSubtitle: "")
    }
    func profileCollection(_ scope: ProfileScope) async throws -> ProfileCollection {
        ProfileCollection(
            items: [profile], profilePhotoUploadEnabled: true, farmProfilePhotosSupported: farmProfilePhotosSupported)
    }
    func profilePhotoCatalog(_ scope: ProfileScope) async throws -> ProfilePhotoCatalog {
        catalogReads += 1
        if let catalogFailure { throw catalogFailure }
        return ProfilePhotoCatalog(categories: [])
    }
    func updateProfile(profileID: String, body: ProfileUpdateBody, _ scope: ProfileScope) async throws -> ProfileRecord {
        lastUpdate = body
        if let updateFailure { throw updateFailure }
        var avatar = profile.avatar
        var source = profile.avatarSource
        switch body.avatar {
        case .omit: break
        case .clear: avatar = ""; source = "none"
        case .value(let reference): avatar = reference; source = "preset"
        }
        var rating = profile.maxContentRating
        switch body.maxContentRating {
        case .omit: break
        case .clear: rating = ""
        case .value(let value): rating = value
        }
        var advisoryAge = profile.maxAdvisoryAge
        switch body.maxAdvisoryAge {
        case .omit: break
        case .clear: advisoryAge = nil
        case .value(let value): advisoryAge = value
        }
        profile = ProfileRecord(
            id: profile.id, name: body.name ?? profile.name, hasPIN: body.pin == .clear ? false : profile.hasPIN,
            isChild: body.isChild ?? profile.isChild, isPrimary: profile.isPrimary,
            avatar: avatar, avatarSource: source, avatarURL: nil,
            maxContentRating: rating, maxAdvisoryAge: advisoryAge,
            requireAdvisoryAge: body.requireAdvisoryAge ?? profile.requireAdvisoryAge,
            requestsAllowed: body.requestsAllowed ?? profile.requestsAllowed,
            libraryRestrictionsEnabled: body.libraryRestrictionsEnabled ?? profile.libraryRestrictionsEnabled,
            allowedLibraryIDs: body.allowedLibraryIDs ?? profile.allowedLibraryIDs)
        return profile
    }
    func uploadProfileAvatar(
        profileID: String, data: Data, filename: String, contentType: String, _ scope: ProfileScope
    ) async throws -> ProfileRecord {
        uploadedFilename = filename
        profile = ProfileRecord(
            id: profile.id, name: profile.name, hasPIN: profile.hasPIN, isChild: profile.isChild,
            isPrimary: profile.isPrimary, avatar: "", avatarSource: "upload", avatarURL: "/profile-avatars/upload")
        return profile
    }
    func deleteProfileAvatar(profileID: String, _ scope: ProfileScope) async throws {}
}
