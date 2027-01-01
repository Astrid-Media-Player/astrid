//
//  SettingsTests.swift
//  Astrid
//
//  The Settings page: composing the account, server and effective settings
//  documents, the documented setting write/delete routes, and the model's
//  optimistic write that reverts on a refusal.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Settings client")
struct SettingsClientTests {
    private let scope = ProfileScope(
        baseURL: URL(string: "http://10.10.0.2:8090")!,
        accessToken: "token", profileID: "p-owner", profileToken: nil
    )

    @Test
    func posterGlowIsLocalAndOffByDefault() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = WebPreferenceItem.posterGlow(defaults: defaults)
        #expect(initial.value == .bool(false))
        #expect(initial.defaultValue == .bool(false))
        #expect(initial.writeScope == "client_local")
        #expect(!initial.isSet)
        defaults.set(true, forKey: initial.key)
        let enabled = WebPreferenceItem.posterGlow(defaults: defaults)
        #expect(enabled.value == .bool(true))
        #expect(enabled.isSet)
        defaults.removeObject(forKey: initial.key)
        #expect(WebPreferenceItem.posterGlow(defaults: defaults) == initial)
    }

    @Test
    func smoothScrollingIsLocalAndOnByDefault() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = WebPreferenceItem.smoothScrolling(defaults: defaults)
        #expect(initial.value == .bool(true))
        #expect(initial.writeScope == "client_local")
        #expect(!initial.isSet)
        defaults.set(false, forKey: initial.key)
        let disabled = WebPreferenceItem.smoothScrolling(defaults: defaults)
        #expect(disabled.value == .bool(false))
        #expect(disabled.isSet)
        #expect(disabled.defaultValue == .bool(true))
        defaults.removeObject(forKey: initial.key)
        #expect(WebPreferenceItem.smoothScrolling(defaults: defaults) == initial)
    }

    @Test
    func posterSizeWritesTheRequiredCardDocument() async throws {
        let sent = try await WireRecorder.capture { client, scope in
            _ = try? await client.setSetting(
                key: "ui.card_presentation", value: .string("large"), scopeName: "profile_device", scope)
        }
        let body = try #require(sent.bodyJSON)
        #expect(body["value"] as? [String: String] == ["poster_size": "large", "caption": "title_metadata"])
        #expect(sent.url.query == "scope=profile_device")
    }

    @Test
    func profileSearchDefaultOnlyForwardsSupportedOptions() {
        for raw in ["all", "video", "audiobook", "movie", "unknown"] {
            let effective = EffectiveSettings(items: [
                EffectiveSettingValue(key: "search.media_scope", value: .string(raw), source: "profile", scope: "profile")
            ])
            let payload = WebSessionController.appearancePayload(effective, config: nil)
            let expected: WebJSON? = ["all", "video"].contains(raw) ? .string(raw) : nil
            #expect(payload.objectValue?["search.media_scope"] == expected)
        }
    }

    @Test
    func appearanceDecodesServerDefaultsWithoutForwardingUnrelatedSettings() {
        let payload = WebSessionController.appearancePayload(EffectiveSettings(items: [
            EffectiveSettingValue(key: "ui.card_overlays_enabled", value: .bool(false), source: "profile", scope: "profile"),
            EffectiveSettingValue(key: "ui.custom_css", value: .string("ignored"), source: "profile", scope: "profile")
        ]), config: .object(["enabled": .bool(true), "defaults": .string(#"{"version":2,"preset":"pill","order":[],"items":{}}"#)]))
        #expect(payload.objectValue?["defaults"]?.objectValue?["preset"] == .string("pill"))
        #expect(payload.objectValue?["ui.card_overlays_enabled"] == .bool(false))
        #expect(payload.objectValue?["ui.custom_css"] == nil)
    }

    @Test
    func writingASettingPutsTheValueAtTheScope() async throws {
        let request = try await WireRecorder.capture { client, scope in
            _ = try? await client.setSetting(
                key: "playback.autoplay_next", value: .boolean(true), scopeName: "profile", scope
            )
        }
        #expect(request.method == "PUT")
        #expect(request.url.path == "/api/v2/settings/values/playback.autoplay_next")
        let query = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(query.first(where: { $0.name == "scope" })?.value == "profile")
        let payload = try #require(request.bodyJSON)
        #expect(payload["value"] as? Bool == true)
    }

    @Test
    func deviceBrightnessWritesAnObjectWithTheActingDeviceIdentity() async throws {
        let brightness = try WebJSON.encode(SubtitleBrightnessValue(sdr: 90, hdr: 50, dolbyVision: 45))
        let request = try await WireRecorder.capture { client, scope in
            _ = try? await client.putSetting(
                key: SubtitleSetting.brightness.key, wireValue: brightness, scopeName: "profile_device", scope)
        }
        #expect(request.method == "PUT")
        #expect(request.url.path == "/api/v2/settings/values/playback.subtitle_brightness")
        #expect(request.url.query == "scope=profile_device")
        #expect(request.header("X-Silo-Device-Id") == PlaybackDeviceIdentity.id)
        let body = try #require(request.bodyJSON)
        #expect(body["value"] as? [String: Int] == ["sdr": 90, "hdr": 50, "dolbyVision": 45])
    }

    @Test
    func resettingASettingDeletesTheStoredValue() async throws {
        let request = try await WireRecorder.capture { client, scope in
            try? await client.deleteSetting(key: "ui.theme", scopeName: "profile", scope)
        }
        #expect(request.method == "DELETE")
        #expect(request.url.path == "/api/v2/settings/values/ui.theme")
    }

    @Test(arguments: [39, 40])
    func subtitleFallbackRequiresManifestRevision40(_ revision: Int) throws {
        let data = Data("""
        {"manifest_revision":\(revision),"state":"available","allowed":true}
        """.utf8)
        let capabilities = try JSONDecoder().decode(SettingsContractCapabilities.self, from: data)
        #expect(capabilities.supportsSubtitleFallback == (revision == 40))
    }

    @Test
    func writingDeviceFallbackNoneSendsNullAtDeviceScope() async throws {
        let host = SiloStubHost([
            .json(200, #"{"manifest_revision":40,"state":"available","allowed":true}"#),
            .json(200, #"{"key":"playback.subtitle_fallback_language","scope":"profile_device","value":null}"#)
        ])
        let session = SiloStubProtocol.session()
        defer {
            session.invalidateAndCancel()
            host.tearDown()
        }
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "token", profileID: "p-owner", profileToken: nil)
        _ = try await HomeClient(session: session, diagnostics: SiloDiagnostics()).setSetting(
            key: SubtitleFallbackSetting.key, value: .none, scopeName: "profile_device", scope)
        #expect(host.captured.map(\.method) == ["GET", "PUT"])
        let write = try #require(host.captured.last)
        #expect(write.url.path == "/api/v2/settings/values/playback.subtitle_fallback_language")
        #expect(write.url.query == "scope=profile_device")
        #expect(write.bodyJSON?["value"] is NSNull)
    }

    @Test
    func librarySubtitleResetClearsOnlySubtitleKeysInOneRequest() async throws {
        let request = try await WireRecorder.capture { client, scope in
            try? await client.resetLibrarySubtitles("films", scope)
        }
        #expect(request.method == "PUT")
        #expect(request.url.path == "/api/v2/settings/values/batch")
        let entries = try #require(request.bodyJSON?["entries"] as? [[String: Any]])
        #expect(Set(entries.compactMap { $0["key"] as? String }) == [
            "playback.subtitle_mode", "playback.subtitle_language",
            "playback.show_forced_subtitles", "playback.subtitle_fallback_language"
        ])
        #expect(entries.allSatisfy {
            $0["scope"] as? String == "profile_library" && $0["library_id"] as? String == "films"
                && $0["delete"] as? Bool == true
        })
    }

    @Test
    func libraryFallbackDistinguishesExplicitNoneFromInheritance() throws {
        let data = Data("""
        {"items":[
          {"context_id":"films","settings":[
            {"key":"playback.subtitle_fallback_language","value":null,"source":"profile_library"}
          ]},
          {"context_id":"series","settings":[
            {"key":"playback.subtitle_fallback_language","value":"en","source":"profile"}
          ]}
        ]}
        """.utf8)
        let contexts = try JSONDecoder().decode(LibrarySubtitleContexts.self, from: data)
        #expect(contexts.items.map { LibrarySubtitleSettings($0).fallbackOverride } == ["", nil])
    }

    @Test
    func systemInfoDecodesTheServerIdentity() throws {
        let data = Data(#"""
        {"api_major": 2, "server_version": "1.0.0", "contract_digest": "abc",
         "links": {"openapi": "https://silo.example/openapi.json", "capabilities": "https://silo.example/caps.json"}}
        """#.utf8)
        let info = try JSONDecoder().decode(SystemInfo.self, from: data)
        #expect(info.apiMajor == 2)
        #expect(info.serverVersion == "1.0.0")
        #expect(info.contractDigest == "abc")
        #expect(info.links?.openapi == "https://silo.example/openapi.json")
    }
}

@Suite("Settings composition and writes")
@MainActor
struct SettingsModelTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    @Test
    func searchPreferencesFallBackToVideoForUnsupportedProfiles() {
        let key = "search.media_scope"
        let scope = definition(key, label: "Search", type: "enum", scope: "profile",
                               values: ["video", "all", "audiobook"])
        let groups = AccountPreferencesModel.groupedItems(
            manifest: SettingsManifest(revision: 35, definitions: [scope]),
            effectiveByKey: [key: EffectiveSettingValue(
                key: key, value: .string("audiobook"), source: "profile", scope: "profile")])
        let item = groups.values.flatMap { $0 }.first { $0.key == key }
        #expect(item?.options.map(\.value) == ["video", "all"])
        #expect(item?.value == .string("video"))
    }

    @Test
    func composeBuildsAccountServerAndCategoryGroups() {
        let account = AccountMe(
            id: "a1", username: "laura", email: "laura@example.com", role: "admin",
            permissions: ["metadata_curation"], downloadAllowed: true
        )
        let manifest = SettingsManifest(revision: 12, definitions: [
            definition("playback.autoplay_next", label: "Autoplay next", type: "boolean", scope: "profile"),
            definition("ui.theme", label: "Theme", type: "enum", scope: "profile", values: ["dark", "light"]),
            definition("playback.episode_intro_skip", label: "Skip intros", type: "enum", scope: "profile", values: ["never", "always"]),
            definition("ui.custom_css", label: "Custom CSS", type: "string", scope: "profile"),
            definition("playback.seek_seconds", label: "Seek amount", type: "integer", scope: "profile", bounds: [5, 60])
        ])
        let effective = EffectiveSettings(items: [
            EffectiveSettingValue(key: "playback.autoplay_next", value: .bool(true), source: "profile", scope: "profile"),
            EffectiveSettingValue(key: "ui.theme", value: .string("dark"), source: "profile", scope: "profile"),
            EffectiveSettingValue(key: "playback.seek_seconds", value: .number(10), source: "default", scope: nil)
        ])
        let context = AccountPreferencesModel.SettingsContext(
            serverBaseURL: "http://10.10.0.2:8090", serverID: "srv-1",
            profileID: "p-owner", profileName: "Laura", profileHasPIN: false,
            profileIsChild: false, profilePhotoURL: nil
        )
        let composed = AccountPreferencesModel.compose(
            account: account, manifest: manifest, effective: effective,
            info: nil, context: context
        )
        #expect(composed.account.username == "laura")
        #expect(composed.account.role == "admin")
        #expect(composed.account.permissions == ["metadata_curation"])
        #expect(composed.account.profileName == "Laura")
        #expect(composed.server.baseURL == "http://10.10.0.2:8090")
        #expect(composed.server.manifestRevision == 12)
        // ui.custom_css is a hidden structured key; the rest group by category.
        let ids = composed.groups.map(\.id)
        #expect(ids == ["appearance", "playback"])
        let appearance = composed.groups.first { $0.id == "appearance" }?.items ?? []
        #expect(appearance.map(\.key) == ["ui.theme"])
        #expect(appearance.first?.value == .string("dark"))
        #expect(appearance.first?.isSet == true)
        let playback = composed.groups.first { $0.id == "playback" }?.items ?? []
        #expect(playback.map(\.key).sorted() == ["playback.autoplay_next", "playback.episode_intro_skip", "playback.seek_seconds"])
        let seek = playback.first { $0.key == "playback.seek_seconds" }
        #expect(seek?.kind == "integer")
        #expect(seek?.isSet == false)
        #expect(seek?.writeScope == "profile")
    }

    @Test
    func appearanceOffersTheRevision35ControlsAndKeepsTheWebEditorHidden() {
        let enums = [
            "ui.text_scale": ["default", "large", "x-large"], "ui.text_weight": ["default", "strong"],
            "ui.date_format": ["auto", "DD/MM/YYYY", "MM/DD/YYYY", "YYYY-MM-DD"],
            "ui.time_format": ["auto", "12h", "24h"], "ui.card_quick_actions": ["both", "favorites", "watched"]
        ]
        let switches = ["ui.high_contrast", "ui.title_art", "ui.card_unstarted_episode_counts",
                        "ui.card_overlays_enabled", "ui.card_quick_actions_enabled"]
        let expected = switches + Array(enums.keys) + ["ui.app_language", "ui.card_presentation"]
        let definitions = (expected + ["ui.card_overlays"]).map { key in
            let values = (enums[key] ?? []).map { SettingsSchemaValue(value: .string($0), label: nil) }
            let type = switches.contains(key) ? "boolean" : key == "ui.app_language" ? "language_tag"
                : values.isEmpty ? "object" : "enum"
            return SettingsManifestDefinition(
                key: key, label: key, description: "", category: "appearance", allowedScopes: ["profile", "profile_device"],
                valueSchema: SettingsValueSchema(type: type, values: values), defaultValue: nil, deprecated: false,
                platforms: ["ui.text_scale", "ui.text_weight", "ui.high_contrast", "ui.card_quick_actions",
                            "ui.card_quick_actions_enabled", "ui.card_unstarted_episode_counts"].contains(key) ? ["web"] : [])
        }
        let groups = AccountPreferencesModel.groupedItems(
            manifest: SettingsManifest(revision: 35, definitions: definitions), effectiveByKey: [:])
        let items = groups["appearance"] ?? []
        #expect(Set(items.map(\.key)) == Set(expected))
        let size = items.first { $0.key == "ui.card_presentation" }
        #expect(size?.options.map(\.value) == ["compact", "standard", "large"])
        #expect(size?.writeScope == "profile_device")
    }

    @Test
    func releasingTitleArtKeepsThisDevicesValue() async throws {
        let stub = SettingsStub()
        stub.titleArt = true
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        let item = try #require(model.preferences?.groups.first?.items.first)
        #expect(item.writeScope == "profile")
        #expect(await model.setValue(.boolean(true), for: item, allDevices: false))
        #expect(stub.lastWrite?.scope == "profile_device")
        #expect(stub.deletedScope == "profile")
        #expect(model.preferences?.groups.first?.items.first?.source == "profile_device")
    }

    @Test
    func aSavedSettingIsWrittenAndApplied() async {
        let stub = SettingsStub()
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        guard let item = model.preferences?.groups.first?.items.first else {
            Issue.record("no setting loaded")
            return
        }
        let saved = await model.setValue(.string("light"), for: item)
        #expect(saved)
        #expect(stub.lastWrite?.key == "ui.theme")
        #expect(stub.lastWrite?.value == .string("light"))
        #expect(stub.lastWrite?.scope == "profile")
        #expect(model.preferences?.groups.first?.items.first?.value == .string("light"))
        #expect(model.preferences?.groups.first?.items.first?.isSet == true)
    }

    @Test
    func aRefusedWriteRevertsAndExplainsWhy() async {
        let stub = SettingsStub()
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        guard let item = model.preferences?.groups.first?.items.first else {
            Issue.record("no setting loaded")
            return
        }
        stub.writeFailure = SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/validation_failed",
            title: "Validation failed", status: 422, detail: "see errors", instance: "",
            errors: [ProblemError(location: "body.value", code: "invalid", detail: "not allowed")]
        ))
        let saved = await model.setValue(.string("nope"), for: item)
        #expect(!saved)
        #expect(stub.lastWrite?.value == .string("nope"))
        #expect(model.preferences?.groups.first?.items.first?.value == .string("dark"))
        #expect(model.writeErrors["ui.theme"] == "not allowed")
    }

    @Test
    func resettingClearsTheStoredValue() async {
        let stub = SettingsStub()
        let model = AccountPreferencesModel(client: stub, scope: { self.scope() })
        await model.load()
        guard let item = model.preferences?.groups.first?.items.first else {
            Issue.record("no setting loaded")
            return
        }
        let cleared = await model.clearValue(for: item)
        #expect(cleared)
        #expect(stub.deletedKey == "ui.theme")
        #expect(stub.deletedScope == "profile")
        #expect(model.preferences?.groups.first?.items.first?.value == .string("dark"))
        #expect(model.preferences?.groups.first?.items.first?.isSet == false)
    }

    private func definition(
        _ key: String, label: String, type: String, scope: String,
        values: [String] = [], bounds: [Double]? = nil
    ) -> SettingsManifestDefinition {
        let valueSchema = SettingsValueSchema(
            type: type,
            values: values.map { SettingsSchemaValue(value: .string($0), label: $0.capitalized) },
            minimum: bounds?.first,
            maximum: bounds?.last
        )
        let defaultValue: WebJSON? = switch type {
        case "boolean": .bool(false)
        case "enum": values.first.map { .string($0) }
        case "integer": bounds?.first.map { .number($0) }
        default: nil
        }
        return SettingsManifestDefinition.testFixture(
            key: key, label: label, type: type, scope: scope,
            schema: valueSchema, defaultValue: defaultValue
        )
    }
}

private final class SettingsStub: PreferencesReading, @unchecked Sendable {
    struct Write: Equatable {
        let key: String
        let value: PreferenceValue
        let scope: String
    }

    var titleArt = false {
        didSet { settings["ui.title_art", "profile"] = titleArt ? .bool(true) : nil }
    }
    private var settings: ScopedSettings = {
        var settings = ScopedSettings()
        settings["ui.theme", "profile"] = .string("dark")
        return settings
    }()
    var writeFailure: Error?
    var lastWrite: Write?
    var deletedKey: String?
    var deletedScope: String?

    func account(_ scope: ProfileScope) async throws -> AccountMe {
        AccountMe(id: "a1", username: "laura", email: "l@example.com", role: "admin",
                  permissions: [], downloadAllowed: true)
    }

    func systemInfo(_ scope: ProfileScope) async throws -> SystemInfo {
        throw SiloAPIError.malformedProblem(statusCode: 404)
    }

    func settingsContract(_ scope: ProfileScope) async throws -> SettingsManifest {
        if titleArt {
            return SettingsManifest(revision: 35, definitions: [
                SettingsManifestDefinition(key: "ui.title_art", label: "Title art", description: "",
                    category: "appearance", allowedScopes: ["profile", "profile_device"],
                    valueSchema: SettingsValueSchema(type: "boolean"), defaultValue: .bool(true), deprecated: false)
            ])
        }
        return SettingsManifest(revision: 12, definitions: [
            SettingsManifestDefinition.testFixture(
                key: "ui.theme", label: "Theme", type: "enum", scope: "profile",
                schema: SettingsValueSchema(type: "enum", values: [
                    SettingsSchemaValue(value: .string("dark"), label: "Dark"),
                    SettingsSchemaValue(value: .string("light"), label: "Light")
                ]),
                defaultValue: .string("dark")
            )
        ])
    }

    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings {
        settings.effective
    }

    func setSetting(
        key: String, value: PreferenceValue, scopeName: String, _ scope: ProfileScope
    ) async throws -> SettingValue {
        lastWrite = Write(key: key, value: value, scope: scopeName)
        if let writeFailure { throw writeFailure }
        settings[key, scopeName] = value.webJSON
        return SettingValue(key: key, scope: scopeName, value: value.webJSON, revision: 2)
    }

    func deleteSetting(key: String, scopeName: String, _ scope: ProfileScope) async throws {
        deletedKey = key
        deletedScope = scopeName
        try settings.delete(key, scopeName)
    }
}

extension SettingsManifestDefinition {
    /// A definition built in code for tests.
    static func testFixture(
        key: String, label: String, type: String = "boolean", scope: String,
        schema: SettingsValueSchema = SettingsValueSchema(type: "boolean"),
        defaultValue: WebJSON? = .bool(false)
    ) -> SettingsManifestDefinition {
        SettingsManifestDefinition(
            key: key, label: label, description: "", category: category(of: key),
            allowedScopes: [scope], valueSchema: schema, defaultValue: defaultValue, deprecated: false
        )
    }

    private static func category(of key: String) -> String {
        switch key.split(separator: ".").first.map(String.init) ?? "general" {
        case "ui": "appearance"
        default: key.split(separator: ".").first.map(String.init) ?? "general"
        }
    }
}
