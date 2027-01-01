import Foundation
import Testing

@testable import Astrid

@MainActor
struct SubtitlePreferenceTests {
    @Test
    func savedSignatureDistinguishesSameLanguageFilesAfterReordering() throws {
        func external(_ label: String, index: Int) throws -> SubtitleTrack {
            try #require(PlaybackContractDecoder.decodeSubtitleTrack([
                "track_id": "file:42:subtitle:\(index)", "combined_index": index,
                "source": "external", "codec": "srt", "language": "en", "label": label,
                "delivery": "sidecar", "forced": false, "hearing_impaired": false
            ]))
        }
        let body = PlaybackAPIClient.subtitlePreferenceBody(try external("en 2", index: 1))
        #expect(body["subtitle_track_index"] as? Int == 1)
        #expect(body["subtitle_mode"] as? String == "always")
        #expect(body["subtitle_language"] as? String == "en")
        let signature = try #require(body["track_signature"] as? [String: Any])
        let watch = try WatchState(data: JSONSerialization.data(withJSONObject: [
            "effective_subtitle_mode": "always", "effective_subtitle_track_signature": signature
        ]))
        let preference = try #require(InitialSubtitlePreference(watch: watch, settings: EffectiveSettings(items: [])))
        let tracks = try [external("en", index: 1), external("en 2", index: 0)]
        #expect(preference.track(in: tracks, audioLanguage: "en")?.combinedIndex == 0)
        let off = PlaybackAPIClient.subtitlePreferenceBody(nil)
        #expect(off["subtitle_track_index"] as? Int == -1)
        #expect(off["subtitle_mode"] as? String == "off")
        #expect(off["track_signature"] == nil)
    }

    @Test
    func titleSubtitleUsesNegotiatedIdentity() throws {
        let watch = try WatchState(data: JSONSerialization.data(withJSONObject: [
            "versions": [["file_id": "42", "subtitle_tracks": [
                ["language": "en", "external": true, "title": "English"]
            ]]]
        ]))
        let source = try #require(watch.preferredVersion?.subtitles.first)
        let track = try #require(PlaybackContractDecoder.decodeSubtitleTrack([
            "track_id": "file:42:subtitle:2", "combined_index": 2, "source": "external",
            "language": "en", "label": "English", "delivery": "sidecar"
        ]))
        #expect(TitleTrackChoice.Subtitle.scanned(source).match(in: [track])?.combinedIndex == 2)
        #expect(TitleTrackChoice.Subtitle.off.match(in: [track]) == nil)
        #expect(TitleTrackChoice.Subtitle.stored("2").match(in: [track]) == nil)
    }

    @Test
    func publishedSelectionCases() throws {
        let data = try FixtureFile.data("subtitle-selection-conformance", folder: "Playback")
        let document = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cases = try #require(document["cases"] as? [[String: Any]])
        #expect(cases.count == 53)
        let settings = EffectiveSettings(items: [
            EffectiveSettingValue(key: SubtitleFallbackSetting.key, value: nil, source: "default", scope: nil)
        ])
        for example in cases {
            let name = try #require(example["name"] as? String)
            var item: [String: Any] = [:]
            item["effective_subtitle_fallback_language"] = example["fallback_language"]
            item["effective_subtitle_mode"] = example["mode"]
            item["effective_subtitle_language"] = example["preferred_language"]
            item["effective_show_forced_subtitles"] = example["show_forced"]
            item["effective_subtitle_track_signature"] = example["track_signature"]
            let watch = try WatchState(data: JSONSerialization.data(withJSONObject: item))
            let choice = try #require(InitialSubtitlePreference(watch: watch, settings: settings))
            let rows = try #require(example["tracks"] as? [[String: Any]])
            let tracks = try rows.map { row in
                var fields = row
                let index = try #require(row["index"] as? Int)
                fields["track_id"] = "file:42:subtitle:\(index)"
                fields["combined_index"] = index
                fields["label"] = row["title"]
                fields["delivery"] = row["burn_in"] as? Bool == true ? "burn_in_only" : "sidecar"
                return try #require(PlaybackContractDecoder.decodeSubtitleTrack(fields))
            }
            let selected = choice.track(in: tracks, audioLanguage: example["audio_language"] as? String)
            #expect(selected?.combinedIndex == (example["expected_index"] as? Int), "\(name)")
        }
    }

    @Test
    func forcedOverrideAndExplicitNoneWinOverProfileDefaults() throws {
        let settings = try JSONDecoder().decode(EffectiveSettings.self, from: Data("""
        {"items":[{"key":"playback.subtitle_language","value":"de"},
                  {"key":"playback.show_forced_subtitles","value":false}]}
        """.utf8))
        let watch = try WatchState(data: Data("""
        {"effective_subtitle_language":"","effective_show_forced_subtitles":true,
         "versions":[{"file_id":"1","audio_tracks":[{"language":"de"}]},
                     {"file_id":"42","audio_tracks":[{"language":"ja"},{"language":"eng"}],
                      "effective_audio_track_index":1}]}
        """.utf8))
        let preference = try #require(InitialSubtitlePreference(watch: watch, settings: settings))
        #expect(preference.language == nil)
        #expect(preference.showForced)
        let plan = SubtitleBrowseSessionTests.plan(fileID: 42, position: 0, inventory: [])
        #expect(watch.audioLanguage(for: plan) == "eng")
        let older = try WatchState(data: Data("{}".utf8))
        let fallback = try #require(InitialSubtitlePreference(watch: older, settings: settings))
        #expect(fallback.language == "de")
        #expect(!fallback.showForced)
    }

    @Test
    func alwaysWithoutPreferredLanguagePreservesLegacySelectionOnlyOnOlderServers() throws {
        let watch = try WatchState(data: Data(#"{"effective_subtitle_mode":"always"}"#.utf8))
        let track = try #require(PlaybackContractDecoder.decodeSubtitleTrack([
            "track_id": "file:42:subtitle:0", "combined_index": 0, "source": "embedded",
            "language": "en", "delivery": "sidecar"
        ]))
        let legacy = try #require(InitialSubtitlePreference(watch: watch, settings: EffectiveSettings(items: [])))
        #expect(legacy.track(in: [track], audioLanguage: "ja")?.trackID == track.trackID)
        let current = EffectiveSettings(items: [
            EffectiveSettingValue(key: SubtitleFallbackSetting.key, value: nil, source: "default", scope: nil)
        ])
        let preference = try #require(InitialSubtitlePreference(watch: watch, settings: current))
        #expect(preference.track(in: [track], audioLanguage: "ja") == nil)
    }
}
