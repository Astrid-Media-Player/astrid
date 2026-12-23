//
//  OfflinePlaybackPreferences.swift
//  Astrid
//
//  The last effective subtitle settings read from Silo for a server/profile,
//  kept locally so offline playback can keep applying the viewer's language,
//  mode, forced-subtitle, appearance and sync preferences without contacting
//  the server. Silo remains authoritative; the cache is refreshed on every
//  successful effective-settings read and subtitle-setting write.
//

import Foundation

nonisolated struct OfflinePlaybackPreferences: Codable, Equatable, Sendable {
    /// Effective `playback.subtitle_language`, or nil when unset/None.
    var subtitleLanguage: String?
    /// Effective `playback.subtitle_mode` (`always`, `auto`, `off`).
    var subtitleMode: String?
    /// Effective `playback.show_forced_subtitles`.
    var showForcedSubtitles: Bool?
    /// Effective `player.subtitle_sync_ms`, converted to seconds.
    var subtitleSyncSeconds: Double
    /// Effective Silo subtitle appearance/brightness, when read online.
    var subtitleAppearance: WebSubtitleAppearance?
    /// Effective `playback.auto_play_next`, so local episodes keep automatic
    /// continuation when the server is unreachable.
    var autoPlayNext: Bool
    /// Effective `playback.next_up_enabled` / `playback.next_up_prompt_seconds`.
    var nextUpEnabled: Bool
    var nextUpPromptSeconds: Double
    /// Effective `player.video_skip_back_seconds` / `forward_seconds`.
    var skipBackSeconds: Double
    var skipForwardSeconds: Double
    /// Effective `ui.time_format` raw value.
    var timeFormat: String?

    init(
        subtitleLanguage: String? = nil,
        subtitleMode: String? = nil,
        showForcedSubtitles: Bool? = nil,
        subtitleSyncSeconds: Double = 0,
        subtitleAppearance: WebSubtitleAppearance? = nil,
        autoPlayNext: Bool = true,
        nextUpEnabled: Bool = true,
        nextUpPromptSeconds: Double = PlaybackPromptSettings.defaultNextUpPromptSeconds,
        skipBackSeconds: Double = PlaybackSkipIntervals.defaultBackSeconds,
        skipForwardSeconds: Double = PlaybackSkipIntervals.defaultForwardSeconds,
        timeFormat: String? = nil
    ) {
        self.subtitleLanguage = Self.cleaned(subtitleLanguage)
        self.subtitleMode = subtitleMode?.isEmpty == false ? subtitleMode : nil
        self.showForcedSubtitles = showForcedSubtitles
        self.subtitleSyncSeconds = subtitleSyncSeconds.isFinite ? subtitleSyncSeconds : 0
        self.subtitleAppearance = subtitleAppearance
        self.autoPlayNext = autoPlayNext
        self.nextUpEnabled = nextUpEnabled
        self.nextUpPromptSeconds = nextUpPromptSeconds.isFinite
            ? min(max(nextUpPromptSeconds, 0), PlaybackPromptSettings.maximumNextUpPromptSeconds)
            : PlaybackPromptSettings.defaultNextUpPromptSeconds
        self.skipBackSeconds = skipBackSeconds
        self.skipForwardSeconds = skipForwardSeconds
        self.timeFormat = timeFormat
    }

    private enum CodingKeys: String, CodingKey {
        case subtitleLanguage, subtitleMode, showForcedSubtitles, subtitleSyncSeconds
        case subtitleAppearance, autoPlayNext, nextUpEnabled, nextUpPromptSeconds
        case skipBackSeconds, skipForwardSeconds, timeFormat
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            subtitleLanguage: try container.decodeIfPresent(String.self, forKey: .subtitleLanguage),
            subtitleMode: try container.decodeIfPresent(String.self, forKey: .subtitleMode),
            showForcedSubtitles: try container.decodeIfPresent(Bool.self, forKey: .showForcedSubtitles),
            subtitleSyncSeconds: try container.decodeIfPresent(Double.self, forKey: .subtitleSyncSeconds) ?? 0,
            subtitleAppearance: try container.decodeIfPresent(
                WebSubtitleAppearance.self, forKey: .subtitleAppearance),
            autoPlayNext: try container.decodeIfPresent(Bool.self, forKey: .autoPlayNext) ?? true,
            nextUpEnabled: try container.decodeIfPresent(Bool.self, forKey: .nextUpEnabled) ?? true,
            nextUpPromptSeconds: try container.decodeIfPresent(
                Double.self, forKey: .nextUpPromptSeconds)
                ?? PlaybackPromptSettings.defaultNextUpPromptSeconds,
            skipBackSeconds: try container.decodeIfPresent(Double.self, forKey: .skipBackSeconds)
                ?? PlaybackSkipIntervals.defaultBackSeconds,
            skipForwardSeconds: try container.decodeIfPresent(Double.self, forKey: .skipForwardSeconds)
                ?? PlaybackSkipIntervals.defaultForwardSeconds,
            timeFormat: try container.decodeIfPresent(String.self, forKey: .timeFormat))
    }

    /// The subtitle-relevant part of a full effective-settings read.
    static func from(_ effective: EffectiveSettings) -> Self {
        let language = effective.preferredSubtitleLanguage
        let mode = effective.items.first { $0.key == "playback.subtitle_mode" }?
            .value?.stringValue
        let forced = effective.items.first { $0.key == "playback.show_forced_subtitles" }?
            .value?.boolValue()
        let prompts = effective.playbackPrompts
        let skips = effective.videoSkipIntervals
        return Self(
            subtitleLanguage: language,
            subtitleMode: mode,
            showForcedSubtitles: forced,
            subtitleSyncSeconds: effective.subtitleSyncSeconds,
            subtitleAppearance: effective.subtitleAppearance,
            autoPlayNext: effective.autoPlayNext,
            nextUpEnabled: prompts.nextUpEnabled,
            nextUpPromptSeconds: prompts.nextUpPromptSeconds,
            skipBackSeconds: skips.backSeconds,
            skipForwardSeconds: skips.forwardSeconds,
            timeFormat: effective.playerTimeFormat.rawValue)
    }

    /// The subtitle settings from the loaded Settings page groups. Appearance
    /// is not part of those groups, so the store preserves its previous value.
    static func from(_ preferences: AccountPreferences?) -> Self? {
        guard let preferences else { return nil }
        let items = preferences.groups.flatMap(\.items)
        func item(_ key: String) -> PreferenceItem? {
            items.first { $0.key == key }
        }
        let language = item("playback.subtitle_language")?.value.stringValue
        let mode = item("playback.subtitle_mode")?.value.stringValue
        let forced = item("playback.show_forced_subtitles")?.value.boolValue
        let sync = EffectiveSettings.syncSeconds(
            item(EffectiveSettings.subtitleSyncKey)?.value.numberValue)
        return Self(
            subtitleLanguage: language,
            subtitleMode: mode,
            showForcedSubtitles: forced,
            subtitleSyncSeconds: sync,
            autoPlayNext: item("playback.auto_play_next")?.value.boolValue ?? true,
            nextUpEnabled: item("playback.next_up_enabled")?.value.boolValue ?? true,
            nextUpPromptSeconds: item("playback.next_up_prompt_seconds")?.value.numberValue
                ?? PlaybackPromptSettings.defaultNextUpPromptSeconds,
            skipBackSeconds: item("player.video_skip_back_seconds")?.value.numberValue
                ?? PlaybackSkipIntervals.defaultBackSeconds,
            skipForwardSeconds: item("player.video_skip_forward_seconds")?.value.numberValue
                ?? PlaybackSkipIntervals.defaultForwardSeconds,
            timeFormat: item("ui.time_format")?.value.stringValue)
    }

    func preservingAppearance(from previous: Self?) -> Self {
        var copy = self
        if copy.subtitleAppearance == nil {
            copy.subtitleAppearance = previous?.subtitleAppearance
        }
        return copy
    }

    /// The sparse effective-settings document `InitialSubtitlePreference`
    /// consumes, reconstructed from the cached values.
    var effectiveSettings: EffectiveSettings {
        var items: [EffectiveSettingValue] = []
        if let subtitleLanguage {
            items.append(EffectiveSettingValue(
                key: "playback.subtitle_language", value: .string(subtitleLanguage),
                source: "profile", scope: nil))
        }
        if let subtitleMode {
            items.append(EffectiveSettingValue(
                key: "playback.subtitle_mode", value: .string(subtitleMode),
                source: "profile", scope: nil))
        }
        if let showForcedSubtitles {
            items.append(EffectiveSettingValue(
                key: "playback.show_forced_subtitles", value: .bool(showForcedSubtitles),
                source: "profile", scope: nil))
        }
        return EffectiveSettings(items: items)
    }

    var playbackPrompts: PlaybackPromptSettings {
        PlaybackPromptSettings(
            nextUpEnabled: nextUpEnabled, nextUpPromptSeconds: nextUpPromptSeconds)
    }

    var skipIntervals: PlaybackSkipIntervals {
        PlaybackSkipIntervals(backSeconds: skipBackSeconds, forwardSeconds: skipForwardSeconds)
    }

    var playerTimeFormat: PlayerTimeFormat {
        timeFormat.flatMap(PlayerTimeFormat.init(rawValue:)) ?? .auto
    }

    /// The appearance handed to the player: the cached server document when
    /// available, otherwise the local-controls fallback shape.
    var playerAppearance: WebSubtitleAppearance {
        subtitleAppearance
            ?? WebSubtitleAppearance(
                appearance: .default, brightness: .default,
                appearanceScope: "unavailable", brightnessScope: "unavailable")
    }

    private static func cleaned(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// UserDefaults-backed, scoped by server URL and profile ID. Only subtitle
/// playback preferences live here; credentials and media never do.
nonisolated struct OfflinePlaybackPreferencesStore: @unchecked Sendable {
    static let storageKey = "astrid.offline.playbackPreferences.v1"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func cacheKey(serverURL: String, profileID: String) -> String {
        "\(serverURL)\u{0}\(profileID)"
    }

    private func loadAll() -> [String: OfflinePlaybackPreferences] {
        guard let data = defaults.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode(
                  [String: OfflinePlaybackPreferences].self, from: data) else { return [:] }
        return decoded
    }

    private func writeAll(_ values: [String: OfflinePlaybackPreferences]) {
        guard let data = try? JSONEncoder().encode(values) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    func load(serverURL: String, profileID: String) -> OfflinePlaybackPreferences? {
        loadAll()[cacheKey(serverURL: serverURL, profileID: profileID)]
    }

    func save(_ preferences: OfflinePlaybackPreferences, serverURL: String, profileID: String) {
        var values = loadAll()
        values[cacheKey(serverURL: serverURL, profileID: profileID)] = preferences
        writeAll(values)
    }

    func record(effective: EffectiveSettings, serverURL: String, profileID: String) {
        save(OfflinePlaybackPreferences.from(effective),
             serverURL: serverURL, profileID: profileID)
    }

    func record(preferences: AccountPreferences?, serverURL: String, profileID: String) {
        guard let fresh = OfflinePlaybackPreferences.from(preferences) else { return }
        let existing = load(serverURL: serverURL, profileID: profileID)
        save(fresh.preservingAppearance(from: existing),
             serverURL: serverURL, profileID: profileID)
    }
}
