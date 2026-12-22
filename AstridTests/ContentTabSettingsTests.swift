//
//  ContentTabSettingsTests.swift
//  AstridTests
//
//  The Settings Content tab's manifest options and bridge appearance payload.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Content tab settings")
struct ContentTabSettingsTests {
    @Test
    func appearanceForwardsTheContentPreferencesTheBrowsingUiApplies() {
        let payload = WebSessionController.appearancePayload(EffectiveSettings(items: [
            EffectiveSettingValue(
                key: "catalog.show_advisory_age", value: .bool(true),
                source: "profile", scope: "profile"),
            EffectiveSettingValue(
                key: "catalog.hide_unwatched_episode_images", value: .bool(true),
                source: "profile", scope: "profile"),
            EffectiveSettingValue(
                key: "catalog.hide_unwatched_episode_overviews", value: .bool(true),
                source: "profile", scope: "profile"),
            EffectiveSettingValue(
                key: "catalog.metadata_language", value: .string("fr"),
                source: "profile", scope: "profile")
        ]), config: nil)
        #expect(payload.objectValue?["catalog.show_advisory_age"] == .bool(true))
        #expect(payload.objectValue?["catalog.hide_unwatched_episode_images"] == .bool(true))
        #expect(payload.objectValue?["catalog.hide_unwatched_episode_overviews"] == .bool(true))
        #expect(payload.objectValue?["catalog.metadata_language"] == nil)
    }

    @Test
    func metadataLanguageOffersTheOriginalLanguageChoiceFromRevisionThree() {
        let key = "catalog.metadata_language"
        let language = SettingsManifestDefinition(
            key: key, label: "Metadata language", description: "", category: "catalog",
            allowedScopes: ["profile"], valueSchema: SettingsValueSchema(type: "language_tag"),
            defaultValue: nil, deprecated: false, suggestedOptions: "catalog_metadata_languages")
        let optionSets: [String: SettingsOptionSet] = [
            "catalog_metadata_languages": SettingsOptionSet(type: "language_tag", options: [
                SettingsOptionSetEntry(value: .string("en"), label: nil),
                SettingsOptionSetEntry(value: .string("fr"), label: nil)
            ])
        ]
        let manifest = SettingsManifest(
            revision: 17, definitions: [language], optionSets: optionSets)
        let item = AccountPreferencesModel.groupedItems(
            manifest: manifest,
            effectiveByKey: [
                key: EffectiveSettingValue(
                    key: key, value: .string("x-silo-original"),
                    source: "profile", scope: "profile")
            ]
        )["catalog"]?.first { $0.key == key }
        #expect(item?.kind == "language")
        #expect(item?.options.first?.value == "x-silo-original")
        #expect(item?.options.first?.label == "Original language")
        #expect(item?.options.map(\.value) == ["x-silo-original", "en", "fr"])
        #expect(item?.value == .string("x-silo-original"))

        let older = AccountPreferencesModel.groupedItems(
            manifest: SettingsManifest(
                revision: 2, definitions: [language], optionSets: optionSets),
            effectiveByKey: [:]
        )["catalog"]?.first { $0.key == key }
        #expect(older?.options.map(\.value) == ["en", "fr"])
    }
}
