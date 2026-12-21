import Foundation
import Testing

@testable import Astrid

@Suite("Player subtitle appearance persistence")
struct PlayerSubtitleStoreTests {
    @Test
    func deviceDocumentUsesManifestDefaultsAndDoesNotRequireBrightnessSupport() throws {
        let manifest = try JSONDecoder().decode(SettingsManifest.self, from: Data("""
        {"revision":14,"definitions":[{"key":"playback.subtitle_appearance",
          "allowed_scopes":["profile","profile_device"],"value_schema":{"type":"object"},
          "default_value":{"backgroundOpacity":60}}]}
        """.utf8))
        let values = try JSONDecoder().decode(EffectiveSettings.self, from: Data("""
        {"items":[{"key":"playback.subtitle_appearance","source":"profile_device",
          "value":{"fontSize":"xxlarge","fontFamily":"ヒラギノ角ゴ ProN"}}]}
        """.utf8))
        let result = try WebSubtitleAppearance(manifest: manifest, effective: values)
        #expect(result.appearanceScope == "profile_device")
        #expect(SubtitleSetting.appearance.writeScope(source: result.appearanceScope) == "profile")
        #expect(SubtitleSetting.brightness.writeScope(source: "profile_device") == "profile_device")
        #expect(SubtitleSetting.brightness.writeScope(source: "default") == "profile")
        #expect(result.appearance.fontFamily == "ヒラギノ角ゴ ProN")
        #expect(result.appearance.pointSize == 48)
        #expect(result.appearance.textOpacity == 100)
        #expect(result.appearance.backgroundOpacity == 60)
        #expect(result.brightnessScope == "unavailable")
        #expect(result.brightness == .default)
    }

    @Test
    func brightnessUsesPlaybackRangeAndRejectsIncompleteOrInvalidWrites() throws {
        let value = SubtitleBrightnessValue(sdr: 90, hdr: 65, dolbyVision: 40)
        #expect(value.scale(for: "hdr10+") == 0.65)
        #expect(value.scale(for: "HLG") == 0.65)
        #expect(value.scale(for: "dolby_vision") == 0.4)
        #expect(value.scale(for: nil) == 0.9)
        try SubtitleSetting.brightness.validate(WebJSON.encode(value))
        try SubtitleSetting.appearance.validate(WebJSON.encode(SubtitleAppearanceValue.default))
        #expect(throws: WebBridgeError.self) {
            try SubtitleSetting.brightness.validate(.object(["hdr": .number(30)]))
        }
        #expect(throws: WebBridgeError.self) {
            try SubtitleSetting.appearance.validate(WebJSON.encode(SubtitleAppearanceValue(textOpacity: 0)))
        }
    }

    @Test
    func defaultsAndSavedValuesSurviveStoreRecreation() throws {
        let suite = "PlayerSubtitleStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = PlayerSubtitleStore(defaults: defaults)
        #expect(first.restored().size == PlayerSubtitleStore.defaultSize)
        #expect(first.restored().opacity == PlayerSubtitleStore.defaultOpacity)

        first.save(size: 42, opacity: 0.65)
        let reopened = PlayerSubtitleStore(defaults: defaults)
        #expect(reopened.restored().size == 42)
        #expect(reopened.restored().opacity == 0.65)
    }

    @Test
    func savedAppearanceValuesAreClampedToSupportedRanges() throws {
        let suite = "PlayerSubtitleStoreTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = PlayerSubtitleStore(defaults: defaults)
        store.save(size: 100, opacity: -0.5)
        #expect(store.restored().size == PlayerSubtitleStore.sizeRange.upperBound)
        #expect(store.restored().opacity == PlayerSubtitleStore.opacityRange.lowerBound)
    }
}
