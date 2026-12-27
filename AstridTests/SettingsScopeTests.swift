//
//  SettingsScopeTests.swift
//  AstridTests
//
//  Saving and resetting a setting when this Mac holds its own override.
//

@testable import Astrid
import Foundation
import Testing

/// Stored settings by scope, resolved in the settings contract's order.
/// Deleting a row that does not exist answers 404, as Silo does.
nonisolated struct ScopedSettings {
    private var rows: [String: [String: WebJSON]] = [:]

    subscript(key: String, scope: String) -> WebJSON? {
        get { rows[key]?[scope] }
        set { rows[key, default: [:]][scope] = newValue }
    }

    var effective: EffectiveSettings {
        EffectiveSettings(items: rows.sorted { $0.key < $1.key }.compactMap { key, stored in
            let order = key == "ui.title_art" ? ["profile", "profile_device"] : ["profile_device", "profile"]
            guard let scope = order.first(where: { stored[$0] != nil }) else { return nil }
            return EffectiveSettingValue(key: key, value: stored[scope], source: scope, scope: scope)
        })
    }

    mutating func delete(_ key: String, _ scope: String) throws {
        guard self[key, scope] != nil else {
            throw SiloAPIError.problem(SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/not_found",
                title: "Not found", status: 404, detail: "", instance: ""))
        }
        self[key, scope] = nil
    }
}

@MainActor
struct SettingsScopeTests {
    private static let key = "playback.preferred_quality"

    private let stub = ProfileSettingsStub(profile: ProfileRecord(
        id: "p", name: "Laura", hasPIN: false, isChild: false, isPrimary: true,
        avatar: "", avatarSource: "none", avatarURL: nil))

    private func loaded(
        profile: String? = nil, device: String? = nil, _ defaults: UserDefaults = .standard
    ) async throws -> (AccountPreferencesModel, PreferenceItem) {
        stub.definitions = [SettingsManifestDefinition(
            key: Self.key, label: "Preferred quality", description: "", category: "playback",
            allowedScopes: ["profile", "profile_device"],
            valueSchema: SettingsValueSchema(type: "enum", values: ["auto", "720p", "1080p", "4k"].map {
                SettingsSchemaValue(value: .string($0), label: nil)
            }), defaultValue: .string("auto"), deprecated: false)]
        stub.settings[Self.key, "profile"] = profile.map { .string($0) }
        stub.settings[Self.key, "profile_device"] = device.map { .string($0) }
        let scope = ProfileScope(
            baseURL: try #require(URL(string: "http://10.10.0.2:8090")),
            accessToken: "token", profileID: "p", profileToken: nil)
        let model = AccountPreferencesModel(client: stub, scope: { scope })
        model.offlinePlaybackPreferencesStore = OfflinePlaybackPreferencesStore(defaults: defaults)
        await model.load()
        return (model, try #require(item(in: model)))
    }

    private func item(in model: AccountPreferencesModel) -> PreferenceItem? {
        model.preferences?.groups.flatMap(\.items).first { $0.key == Self.key }
    }

    @Test
    func savingAProfileChoiceReleasesThisMacsOverride() async throws {
        let (model, item) = try await loaded(profile: "auto", device: "720p")
        #expect(item.value == .string("720p"))
        #expect(await model.setValue(.string("1080p"), for: item))
        #expect(stub.settings[Self.key, "profile"] == .string("1080p"))
        #expect(stub.settings[Self.key, "profile_device"] == nil)
        #expect(self.item(in: model)?.value == .string("1080p"))
        #expect(self.item(in: model)?.source == "profile")
    }

    /// The override can appear after the page was read.
    @Test
    func anOverrideThePageHasNotSeenIsReleasedToo() async throws {
        let (model, item) = try await loaded(profile: "auto")
        stub.settings[Self.key, "profile_device"] = .string("720p")
        #expect(await model.setValue(.string("1080p"), for: item))
        #expect(stub.settings[Self.key, "profile_device"] == nil)
        #expect(self.item(in: model)?.value == .string("1080p"))
    }

    @Test
    func aSaveWithoutAnOverrideDeletesNothing() async throws {
        let (model, item) = try await loaded(profile: "auto")
        #expect(await model.setValue(.string("1080p"), for: item))
        #expect(stub.deletedScopes.isEmpty)
    }

    @Test(arguments: [nil, "4k"])
    func resettingClearsTheProfileValueAndTheOverride(profile: String?) async throws {
        let (model, item) = try await loaded(profile: profile, device: "720p")
        #expect(await model.clearValue(for: item))
        #expect(stub.settings.effective.items.isEmpty)
        #expect(self.item(in: model)?.value == .string("auto"))
        #expect(self.item(in: model)?.isSet == false)
        #expect(model.writeErrors.isEmpty)
    }

    /// The profile value stays stored, and the page keeps showing the value
    /// playback will really use.
    @Test
    func aFailedReleaseShowsTheOverrideStillApplies() async throws {
        let (model, item) = try await loaded(profile: "auto", device: "720p")
        stub.undeletableScope = "profile_device"
        #expect(await model.setValue(.string("1080p"), for: item) == false)
        #expect(stub.settings[Self.key, "profile"] == .string("1080p"))
        #expect(self.item(in: model)?.value == .string("720p"))
        #expect(model.writeErrors[Self.key] != nil)
    }

    @Test(arguments: [true, false])
    func aLostReadBackFailsOnlyWhenAnOverrideIsKnown(overridden: Bool) async throws {
        let (model, item) = try await loaded(profile: "auto", device: overridden ? "720p" : nil)
        stub.effectiveFailure = SiloAPIError.malformedProblem(statusCode: 503)
        #expect(await model.setValue(.string("1080p"), for: item) == !overridden)
        #expect(self.item(in: model)?.value == .string(overridden ? "720p" : "1080p"))
        #expect((model.writeErrors[Self.key] != nil) == overridden)
    }

    @Test
    func offlinePlaybackKeepsTheResolvedValues() async throws {
        let suite = "SettingsScopeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let (model, item) = try await loaded(profile: "auto", defaults)
        // Changed on another device since the page was read.
        stub.settings["playback.subtitle_mode", "profile"] = .string("always")
        #expect(await model.setValue(.string("1080p"), for: item))
        let saved = model.offlinePlaybackPreferencesStore.load(
            serverURL: "http://10.10.0.2:8090", profileID: "p")
        #expect(saved?.subtitleMode == "always")
    }
}
