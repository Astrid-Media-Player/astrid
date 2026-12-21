//
//  AppLanguageTests.swift
//  AstridTests
//
//  The interface language resolution (Silo's documented client rules), the
//  native source text interpolation and the
//  `ui.app_language` model that applies the acting profile's preference.
//

import Foundation
import Testing

@testable import Astrid

/// The Silo-documented matching rules (`docs/architecture/i18n.md`,
/// "Matching"), against a shipped list like this build's.
struct AppLanguageMatchingTests {
    private let shipped = [
        "en", "es", "de", "fr", "pt-BR", "pt-PT", "ja", "zh-Hans", "zh-Hant", "ar", "nb", "hu", "pl"
    ]

    private func match(_ tag: String) -> String? {
        AppLanguage.match(tag, among: shipped)
    }

    @Test
    func exactTagsMatchThemselves() {
        #expect(match("en") == "en")
        #expect(match("es") == "es")
        #expect(match("pt-BR") == "pt-BR")
        #expect(match("pt-PT") == "pt-PT")
        #expect(match("zh-Hant") == "zh-Hant")
        // Case and underscore variants fold to the shipped tag.
        #expect(match("PT_br") == "pt-BR")
        #expect(match("ES") == "es")
    }

    @Test
    func regionalTagsMatchTheirLanguageOrVariant() {
        // es-MX matches es (no es-MX shipped).
        #expect(match("es-MX") == "es")
        #expect(match("fr-CA") == "fr")
        #expect(match("de-AT") == "de")
        // pt matches pt-BR (the language's default region), pt-PT its own.
        #expect(match("pt") == "pt-BR")
        #expect(match("pt-BR") == "pt-BR")
        #expect(match("pt-Latn-PT") == "pt-PT")
    }

    @Test
    func chineseMatchesByScript() {
        #expect(match("zh") == "zh-Hans")
        #expect(match("zh-CN") == "zh-Hans")
        #expect(match("zh-SG") == "zh-Hans")
        #expect(match("zh-TW") == "zh-Hant")
        #expect(match("zh-HK") == "zh-Hant")
    }

    @Test
    func norwegianNoMatchesBokmal() {
        #expect(match("no") == "nb")
        #expect(match("nb") == "nb")
        #expect(match("nb-NO") == "nb")
        // Nynorsk has no shipped variant and does not fall back to Bokmål.
        #expect(match("nn") == nil)
    }

    @Test
    func unsupportedAndPseudoTagsDoNotMatch() {
        #expect(match("xx") == nil)
        #expect(match("") == nil)
        #expect(match("   ") == nil)
        #expect(match("x-private") == nil)
        #expect(match("en-XA") == nil)
        #expect(match("ar-XB") == nil)
    }
}

/// The precedence: the stored `ui.app_language` when shipped, then the device
/// language list, then English.
struct AppLanguageResolutionTests {
    private let shipped = ["en", "es", "de", "fr", "pt-BR", "ja", "zh-Hans", "pt-PT"]
    private let device = ["en-GB", "en"]

    @Test
    func storedPreferenceWinsWhenShipped() {
        let resolved = AppLanguage.resolve(stored: "es", shipped: shipped, deviceLanguages: device)
        #expect(resolved.tag == "es")
        let regional = AppLanguage.resolve(stored: "es-MX", shipped: shipped, deviceLanguages: device)
        #expect(regional.tag == "es")
    }

    @Test
    func nullStoredValueFollowsTheDeviceLanguage() {
        let resolved = AppLanguage.resolve(stored: nil, shipped: shipped, deviceLanguages: device)
        #expect(resolved.tag == "en")
        let spanishMac = AppLanguage.resolve(stored: nil, shipped: shipped, deviceLanguages: ["es-ES", "en"])
        #expect(spanishMac.tag == "es")
    }

    @Test
    func unsupportedStoredPreferenceFallsBackToEnglish() {
        // A stored tag the build does not ship (Silo's open setting can carry
        // any language) shows English, not the device language.
        let resolved = AppLanguage.resolve(stored: "xx-ZZ", shipped: shipped, deviceLanguages: ["ja-JP", "en"])
        #expect(resolved.tag == "en")
        let danishMac = AppLanguage.resolve(stored: "th", shipped: ["en", "da", "ja"], deviceLanguages: ["da-DK", "en"])
        #expect(danishMac.tag == "en")
        // A stored tag the build does ship still wins over the device.
        let shippedStored = AppLanguage.resolve(stored: "ja", shipped: ["en", "da", "ja"], deviceLanguages: ["da-DK"])
        #expect(shippedStored.tag == "ja")
    }

    @Test
    func nothingMatchesResolvesToEnglish() {
        let resolved = AppLanguage.resolve(stored: "th", shipped: shipped, deviceLanguages: ["th-TH", "ko"])
        #expect(resolved.tag == "en")
        let noEnglish = AppLanguage.resolve(stored: nil, shipped: ["es", "de"], deviceLanguages: ["th"])
        #expect(noEnglish.tag == "es")
    }

    @Test
    func chineseFollowsScriptAcrossPrecedence() {
        // Traditional Chinese is not shipped in this list, so it falls through
        // to the device list rather than guessing Simplified.
        let unresolved = AppLanguage.resolve(stored: "zh-TW", shipped: shipped, deviceLanguages: device)
        #expect(unresolved.tag == "en")
        let traditionalShipped = shipped + ["zh-Hant"]
        let resolved = AppLanguage.resolve(stored: "zh-TW", shipped: traditionalShipped, deviceLanguages: device)
        #expect(resolved.tag == "zh-Hant")
        let simplified = AppLanguage.resolve(stored: "zh-CN", shipped: traditionalShipped, deviceLanguages: device)
        #expect(simplified.tag == "zh-Hans")
    }
}

struct InterfaceTextTests {
    @Test
    func unsupportedLanguagesUseEnglishSourceText() {
        #expect(AppLanguage.shippedLanguages == ["en"])
        #expect(L10n.string("Cancel", language: "ja") == "Cancel")
    }

    @Test
    func argumentsAreSubstitutedOnlyOnce() {
        let message = L10n.string(
            "{title} ends at {time}", language: "en", arguments: ["title": "{time}", "time": "10:00"]
        )
        #expect(message == "{time} ends at 10:00")
        #expect(L10n.string("Track {number}", language: "en") == "Track {number}")
    }
}

/// `AppLanguageModel` reads `ui.app_language` from the profile's effective
/// settings and applies it to the environment.
@MainActor
struct AppLanguageModelTests {
    private func environment() -> AppLanguageEnvironment {
        let defaults = UserDefaults(suiteName: "astrid.tests.language.\(UUID().uuidString)")!
        return AppLanguageEnvironment(
            shipped: ["en", "es", "de", "ja"],
            systemLanguages: ["en-GB", "en"],
            defaults: defaults,
            writesProcessLanguage: false
        )
    }

    @Test
    func theEffectiveValueIsReadAndApplied() async {
        let env = environment()
        let model = AppLanguageModel(environment: env, readEffective: {
            EffectiveSettings(items: [
                EffectiveSettingValue(key: "ui.app_language", value: .string("es"), source: "profile", scope: "profile")
            ])
        })
        await model.refresh()
        #expect(env.current.tag == "es")
        #expect(model.appliedStored == "es")
        #expect(model.hasLoaded)
    }

    @Test
    func nullOrMissingValueFollowsTheDeviceLanguage() async {
        let env = environment()
        let model = AppLanguageModel(environment: env, readEffective: {
            EffectiveSettings(items: [
                EffectiveSettingValue(key: "ui.app_language", value: nil, source: "default", scope: "default")
            ])
        })
        await model.refresh()
        #expect(env.current.tag == "en")
        #expect(model.appliedStored == nil)
    }

    @Test
    func anUnsupportedValueFallsBackToEnglish() async {
        let env = environment()
        let model = AppLanguageModel(environment: env, readEffective: {
            EffectiveSettings(items: [
                EffectiveSettingValue(key: "ui.app_language", value: .string("th"), source: "profile", scope: "profile")
            ])
        })
        await model.refresh()
        #expect(env.current.tag == "en", "resolved \(env.current.tag), stored \(String(describing: model.appliedStored))")
    }

    @Test
    func aFailedReadKeepsTheCurrentLanguageAndRecordsTheFailure() async {
        let env = environment()
        env.apply(stored: "de")
        let model = AppLanguageModel(environment: env, readEffective: {
            throw SiloAPIError.malformedProblem(statusCode: 503)
        })
        await model.refresh()
        #expect(env.current.tag == "de")
        #expect(model.lastFailure != nil)
        #expect(!model.hasLoaded)
    }

    @Test
    func aValueTheSettingsPageReceivedIsAppliedWithoutASecondRead() async {
        let env = environment()
        let model = AppLanguageModel(environment: env, readEffective: {
            EffectiveSettings(items: [])
        })
        model.adopt(items: [
            PreferenceItem(
                key: "ui.app_language", title: "App language", detail: "", category: "appearance",
                kind: "language", options: [], value: .string("ja"), defaultValue: .none,
                isSet: true, source: "profile", writeScope: "profile", unsetLabel: "Match device"
            )
        ])
        #expect(env.current.tag == "ja")
        model.apply(stored: nil)
        #expect(env.current.tag == "en")
    }

    @Test
    func aLanguageChangeNotifiesTheObserver() async {
        let env = environment()
        var observed: [String] = []
        env.onChange = { observed.append($0.tag) }
        env.apply(stored: "es")
        env.apply(stored: "es") // same language: no second notification
        env.apply(stored: "de")
        env.apply(stored: nil) // back to the device language (en-GB → en)
        #expect(observed == ["es", "de", "en"])
    }
}
