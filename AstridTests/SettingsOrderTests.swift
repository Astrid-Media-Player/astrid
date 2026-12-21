//
//  SettingsOrderTests.swift
//  AstridTests
//
//  Settings section membership and display order: moved settings, explicit
//  section flow, and capability-gated requests.
//

import Foundation
import Testing

@testable import Astrid

@Suite("Settings order and categories")
@MainActor
struct SettingsOrderTests {
    private func definition(
        _ key: String, category: String? = nil, values: [String] = [],
        bounds: [Double]? = nil
    ) -> SettingsManifestDefinition {
        let type = bounds == nil ? (values.isEmpty ? "boolean" : "enum") : "integer"
        let schema = SettingsValueSchema(
            type: type,
            values: values.map { SettingsSchemaValue(value: .string($0), label: $0.capitalized) },
            minimum: bounds?.first,
            maximum: bounds?.last
        )
        let defaultValue: WebJSON? = switch type {
        case "boolean": .bool(false)
        case "enum": values.first.map { .string($0) }
        default: bounds?.first.map { .number($0) }
        }
        return SettingsManifestDefinition(
            key: key, label: key, description: "", category: category ?? defaultCategory(of: key),
            allowedScopes: ["profile"], valueSchema: schema, defaultValue: defaultValue, deprecated: false
        )
    }

    private func defaultCategory(of key: String) -> String {
        switch key.split(separator: ".").first.map(String.init) ?? "general" {
        case "ui": "appearance"
        case "home", "nav": "navigation"
        case "requests": "requests"
        default: key.split(separator: ".").first.map(String.init) ?? "general"
        }
    }

    private func keys(
        _ definitions: [SettingsManifestDefinition],
        requestsStatus: RequestsStatus? = nil
    ) -> (ids: [String], bySection: [String: [String]]) {
        let composed = AccountPreferencesModel.compose(
            account: AccountMe(
                id: "a1", username: "laura", email: "", role: "user",
                permissions: [], downloadAllowed: true
            ),
            manifest: SettingsManifest(revision: 38, definitions: definitions),
            effective: EffectiveSettings(items: []),
            requestsStatus: requestsStatus
        )
        return (
            composed.groups.map(\.id),
            Dictionary(uniqueKeysWithValues: composed.groups.map { ($0.id, $0.items.map(\.key)) })
        )
    }

    @Test
    func sectionsAndBrowsingSettingsFollowTheirDeclaredOrder() {
        let result = keys([
            definition("ui.time_format", values: ["auto", "24h"]),
            definition("ui.card_quick_actions", values: ["both", "favorites"]),
            definition("ui.text_scale", values: ["default", "large"]),
            definition("ui.app_language"),
            definition("ui.card_quick_actions_enabled"),
            definition("ui.card_presentation", values: ["compact", "standard", "large"]),
            definition("ui.date_format", values: ["auto", "YYYY-MM-DD"]),
            definition("ui.title_art"),
            definition("home.hide_watched_items", category: "navigation"),
            definition("ui.next_up_new_releases_first", category: "navigation"),
            definition("ui.next_up_mode", category: "navigation", values: ["combined", "separate"]),
            definition("catalog.hide_unwatched_episode_overviews"),
            definition("catalog.show_advisory_age"),
            definition("catalog.hide_unwatched_episode_images"),
            definition("catalog.metadata_language"),
            definition("requests.watchlist_auto_request")
        ], requestsStatus: RequestsStatus(requestsEnabled: true, watchlistRequests: true))
        #expect(result.ids == [
            "appearance", "navigation", "catalog"
        ])
        #expect(result.bySection["appearance"] == [
            "ui.app_language", "ui.date_format", "ui.time_format", "ui.text_scale",
            "ui.card_presentation", "ui.title_art", "ui.card_quick_actions_enabled",
            "ui.card_quick_actions"
        ])
        #expect(result.bySection["navigation"] == [
            "home.hide_watched_items", "ui.next_up_mode", "ui.next_up_new_releases_first"
        ])
        #expect(result.bySection["catalog"] == [
            "catalog.metadata_language", "catalog.show_advisory_age",
            "catalog.hide_unwatched_episode_images", "catalog.hide_unwatched_episode_overviews",
            "requests.watchlist_auto_request"
        ])
    }

    @Test
    func playbackTrackAndPlayerSettingsFollowTheirDeclaredOrder() {
        let result = keys([
            definition("player.video_skip_forward_seconds", bounds: [5, 90]),
            definition("player.video_skip_back_seconds", bounds: [5, 90]),
            definition("player.subtitle_sync_ms", bounds: [-10000, 10000]),
            definition("playback.show_forced_subtitles"),
            definition("playback.subtitle_mode", values: ["auto", "always", "off"]),
            definition("playback.subtitle_language"),
            definition("ui.theme_music_loop"),
            definition("ui.theme_music_enabled"),
            definition("player.audio_sync_ms"),
            definition("playback.audio_language"),
            definition("playback.next_up_enabled"),
            definition("playback.auto_play_next"),
            definition("playback.preferred_quality", values: ["auto", "1080p"])
        ])
        #expect(result.ids == ["playback", "audio", "subtitles", "player"])
        #expect(result.bySection["playback"] == [
            "playback.preferred_quality", "playback.auto_play_next", "playback.next_up_enabled"
        ])
        #expect(result.bySection["audio"] == [
            "playback.audio_language", "player.audio_sync_ms",
            "ui.theme_music_enabled", "ui.theme_music_loop"
        ])
        #expect(result.bySection["subtitles"] == [
            "playback.subtitle_language", "playback.subtitle_mode",
            "playback.show_forced_subtitles", "player.subtitle_sync_ms"
        ])
        #expect(result.bySection["player"] == [
            "player.video_skip_back_seconds", "player.video_skip_forward_seconds"
        ])
    }

    @Test
    func watchlistAutoRequestRequiresRequestsAndWatchlistRequests() {
        let manifest = SettingsManifest(revision: 38, definitions: [
            definition("requests.watchlist_auto_request"),
            definition("watch_party.guest_control_policy", category: "watch_party")
        ])
        for status in [
            nil, RequestsStatus(requestsEnabled: false, watchlistRequests: true),
            RequestsStatus(requestsEnabled: true, watchlistRequests: false)
        ] as [RequestsStatus?] {
            let groups = AccountPreferencesModel.groupedItems(
                manifest: manifest, effectiveByKey: [:], requestsStatus: status
            )
            #expect(groups["catalog"] == nil)
        }
        let available = AccountPreferencesModel.groupedItems(
            manifest: manifest, effectiveByKey: [:],
            requestsStatus: RequestsStatus(requestsEnabled: true, watchlistRequests: true)
        )
        #expect(available["catalog"]?.map(\.key) == ["requests.watchlist_auto_request"])
    }
}
