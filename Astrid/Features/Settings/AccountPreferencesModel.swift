//
//  AccountPreferencesModel.swift
//  Astrid
//
//  The Settings page's model: the acting profile's effective settings from the
//  server (read from the settings contract and effective values), the account
//  and connected-server details, and the writes that save or clear a setting.
//

import Foundation
import Observation

// MARK: - Model

/// The settings page: the account, the connected server, and the acting
/// profile's effective settings from the server, grouped by category. Settings
/// writes go to the server immediately as they are changed; a refused write
/// keeps the previous value and reports why.
@MainActor
@Observable
final class AccountPreferencesModel {
    enum Loading: Equatable {
        case idle
        case loading
        case loaded
        case failed(LoadFailure)
    }

    private(set) var loading: Loading = .idle
    private(set) var preferences: AccountPreferences?
    private(set) var syncError: String?
    private(set) var isSyncing = false
    /// Keys currently being written, so their controls disable while the write
    /// is in flight.
    private(set) var writingKeys: Set<String> = []
    /// The last write failure, keyed by setting; cleared on the next write.
    private(set) var writeErrors: [String: String] = [:]
    /// The acting profile's editable record (`listProfiles` / `updateProfile`).
    internal(set) var profile: ProfileRecord?
    /// Preset profile photos from `getAvatarCatalog`, when the server offers
    /// them.
    private(set) var profilePhotoCatalog: ProfilePhotoCatalog?
    /// Whether the server accepts profile photo uploads and preset references.
    private(set) var profilePhotoUploadEnabled = false
    private(set) var farmProfilePhotosSupported = false
    private(set) var restrictionSupport = ProfileRestrictionSupport()
    /// The server's public branding (`getBranding`): its name and sign-in line.
    private(set) var branding: ServerBranding?
    /// The server's theme-audio capability (`getThemeSongsCapability`), read
    /// alongside the settings so the page can say when the server cannot serve
    /// theme music. Absent when the read failed or the server predates it.
    var themeSongsCapability: ThemeSongsCapability? {
        didSet {
            if oldValue != themeSongsCapability { onThemeCapabilityChanged?(themeSongsCapability) }
        }
    }
    /// Called when a settings read answered the theme-audio capability.
    @ObservationIgnored var onThemeCapabilityChanged: ((ThemeSongsCapability?) -> Void)?
    /// Only fresh reads can replace the active player's newer startup values.
    @ObservationIgnored var onEffectiveSettings: ((EffectiveSettings) -> Void)?
    /// Last effective subtitle playback preferences, so downloaded media plays
    /// with the viewer's language/mode/appearance while the server is offline.
    @ObservationIgnored var offlinePlaybackPreferencesStore = OfflinePlaybackPreferencesStore()
    /// A profile write is in flight, so its controls disable.
    internal(set) var isUpdatingProfile = false
    /// The last profile-write failure, shown on the profile card.
    internal(set) var profileFailure: InputFailure?
    /// Setting a message alone reports a failure of the whole card.
    internal(set) var profileError: String? {
        get { profileFailure?.message }
        set { profileFailure = newValue.map { InputFailure($0) } }
    }

    /// The manifest behind the loaded page, for rebuilding one item.
    @ObservationIgnored private var manifest: SettingsManifest?
    @ObservationIgnored private var effectiveReads = 0
    @ObservationIgnored let client: any PreferencesReading
    @ObservationIgnored let scopeProvider: @MainActor () async -> ProfileScope?
    @ObservationIgnored private let detailsProvider: @MainActor () -> SettingsContext?

    /// The categories shown on the page, in this order. Playback settings are
    /// split into coherent groups: Playback (behaviour), Audio and Subtitles
    /// (tracks and appearance), then Player (controls and device behaviour on
    /// this Mac). Navigation, Content and Search cover browsing and discovery.
    static let shownCategories = [
        "appearance", "playback", "audio", "subtitles", "player", "tv", "navigation", "catalog", "search"
    ]
    static let categoryTitles: [String: String] = [
        "appearance": "Appearance",
        "playback": "Playback",
        "audio": "Audio",
        "subtitles": "Subtitles",
        "player": "Player",
        "tv": "Live TV",
        "navigation": "Navigation",
        "catalog": "Content",
        "search": "Search"
    ]
    /// Settings the Audio section owns, whichever manifest category they are
    /// declared under, in display order. Theme music lives with the sound
    /// settings: its keys are declared under `playback` but belong beside the
    /// audio language. The audio sync offset mirrors the subtitle sync offset
    /// in Subtitles, and the loop switch sits directly below its parent.
    static let audioKeys = [
        "playback.audio_language", "player.audio_sync_ms",
        "ui.theme_music_enabled", "ui.theme_music_loop"
    ]
    /// Settings the Subtitles section owns, whichever manifest category they
    /// are declared under, in display order.
    static let subtitleKeys = [
        "playback.subtitle_mode", "playback.subtitle_language", SubtitleFallbackSetting.key,
        "playback.show_forced_subtitles", "player.subtitle_sync_ms"
    ]
    /// Display order for each settings section. Keys missing from a section's
    /// list (for example a newly published server setting) stay visible and
    /// follow in alphabetical order, so updates to the manifest need no
    /// hand-kept list just to avoid dropping a control.
    static let sectionKeyOrder: [String: [String]] = [
        "appearance": [
            "ui.app_language", "ui.date_format", "ui.time_format",
            "ui.text_scale", "ui.text_weight", "ui.high_contrast",
            "ui.card_presentation", "ui.title_art", "ui.card_overlays_enabled",
            "ui.card_quick_actions_enabled", "ui.card_quick_actions",
            "ui.card_unstarted_episode_counts",
            WebPreferenceItem.smoothScrollingKey, WebPreferenceItem.posterGlowKey,
            WebPreferenceItem.seasonalDecorationsKey
        ],
        "playback": [
            "playback.preferred_quality", "playback.auto_play_next",
            "playback.next_up_enabled", StillWatching.key,
            "playback.buffering_quality_mode", "playback.max_bitrate_kbps",
            "playback.next_up_prompt_seconds",
            "playback.intro_skip_mode", "playback.auto_skip_recap"
        ],
        "audio": audioKeys,
        "subtitles": subtitleKeys,
        "player": [
            "player.video_skip_back_seconds", "player.video_skip_forward_seconds",
            "player.playback_speed", "player.video_gravity",
            "player.sleep_timer_default_minutes", "player.hdr_enabled",
            "player.dolby_vision_enabled", "player.dv_profile7_hdr10_fallback",
            "player.match_frame_rate", "player.seek_cache_enabled"
        ],
        "tv": [LiveTVModel.timeZoneKey, LiveTVModel.liveBufferKey, LiveTVModel.screenLogosKey],
        "navigation": [
            "home.hide_watched_items",
            "ui.next_up_mode", "ui.next_up_new_releases_first"
        ],
        "catalog": [
            "catalog.metadata_language", "catalog.show_advisory_age",
            "catalog.hide_unwatched_episode_images",
            "catalog.hide_unwatched_episode_overviews",
            "requests.watchlist_auto_request"
        ],
        "search": ["search.media_scope"]
    ]
    /// Keys whose values are structured blobs the page does not edit (they
    /// are managed elsewhere or are web-only presentation documents), so they
    /// are left off this page. Library visibility and order are edited by this
    /// page's dedicated library picker (the `ui.disabled_library_ids` and
    /// `ui.library_order` keys are written from there, never as a raw field).
    /// Also hides the marker settings the player does not act on
    /// (`show_marker_confidence`, `show_marker_source`, `auto_skip_credits`,
    /// `auto_play_next_preview`), which would offer controls that do nothing.
    ///
    /// The Next Up settings (`playback.next_up_enabled`,
    /// `playback.next_up_prompt_seconds`), `playback.buffering_quality_mode`,
    /// `playback.preferred_quality` and `playback.auto_play_next` are shown:
    /// the player follows all of them.
    static let hiddenKeys: Set<String> = [
        "ui.custom_theme_vars", "ui.custom_css", "ui.library_page_state",
        "ui.card_overlays", "nav.primary_menu", "nav.shortcuts", "ui.sidebar_pins",
        "ui.disabled_library_ids", "ui.library_order", "catalog.metadata_language_overrides",
        "playback.subtitle_appearance", "playback.subtitle_brightness",
        "player.audiobook_skip_back_seconds", "player.audiobook_skip_forward_seconds",
        "playback.show_marker_confidence", "playback.show_marker_source",
        "playback.auto_skip_credits", "playback.auto_play_next_preview",
        "watch_party.guest_control_policy"
    ]

    /// Session facts the account and server tabs show alongside the reads.
    struct SettingsContext: Equatable, Sendable {
        let serverBaseURL: String
        let serverID: String?
        /// The server host as the user reaches it (host[:port]), the address
        /// shown on the Server tab.
        var serverAddress: String?
        let profileID: String
        let profileName: String
        let profileHasPIN: Bool
        let profileIsChild: Bool
        var profilePhotoURL: String?
        /// The account's login provider name, when the session knows it.
        var signInProvider: String?
    }

    init(
        client: any PreferencesReading,
        scope: @escaping @MainActor () async -> ProfileScope?,
        details: @escaping @MainActor () -> SettingsContext? = { nil }
    ) {
        self.client = client
        self.scopeProvider = scope
        self.detailsProvider = details
    }

    /// Reads the page. Safe to call again after a failure. A reload keeps the
    /// current values on screen until the fresh data lands.
    func load() async {
        guard loading != .loaded else { return }
        loading = .loading
        await fetch(keepOnFailure: false)
    }

    /// "Sync from server": re-reads the account, manifest and effective values
    /// from the server, keeping what is on screen until the fresh data lands.
    func syncFromServer() async {
        guard !isSyncing else { return }
        isSyncing = true
        syncError = nil
        defer { isSyncing = false }
        await fetch(keepOnFailure: preferences != nil)
    }

    private func fetch(keepOnFailure: Bool) async {
        guard let scope = await scopeProvider() else {
            loading = .failed(LoadFailure(kind: .signedOut))
            return
        }
        do {
            async let accountRead = client.account(scope)
            async let manifestRead = client.settingsContract(scope)
            async let settingsCapabilities = try? client.settingsContractCapabilities(scope)
            async let effectiveRead = client.effectiveSettings(scope)
            async let infoRead: SystemInfo? = try? await client.systemInfo(scope)
            let profileReader = client as? any SettingsProfileReading
            async let brandingRead: ServerBranding? = try? await profileReader?.branding(scope)
            async let photoSettingsRead = Self.readProfilePhotoSettings(profileReader, scope: scope)
            async let requestsRead: RequestsStatus? = try? await client.requestsStatus(scope)
            async let librariesRead: UserLibraryCollection? = try? await client.userLibraries(scope)
            let themeReader = client as? any ThemeSongReading
            async let capabilitiesRead: ThemeSongsCapability? = try? await themeReader?.themeSongsCapability(scope)
            let (account, manifest, effective, info) = try await (accountRead, manifestRead, effectiveRead, infoRead)
            let (brandingValue, photoSettings, requestsStatus, libraries, themeCapability) =
                await (brandingRead, photoSettingsRead, requestsRead, librariesRead, capabilitiesRead)
            let (collection, catalog) = photoSettings
            let context = detailsProvider()
            branding = brandingValue
            themeSongsCapability = themeCapability
            if let collection {
                // Edits name this record's id, so never stand in another profile.
                profile = collection.items.first { $0.id == scope.profileID }
                profilePhotoUploadEnabled = collection.profilePhotoUploadEnabled
                farmProfilePhotosSupported = collection.farmProfilePhotosSupported
                profilePhotoCatalog = catalog
                restrictionSupport = collection.restrictionSupport
            } else if profile == nil {
                profile = nil
            }
            self.manifest = manifest
            preferences = Self.compose(
                account: account, manifest: manifest, effective: effective,
                info: info, context: context, branding: brandingValue,
                requestsStatus: requestsStatus, libraries: libraries?.items ?? [],
                supportsSubtitleFallback: await settingsCapabilities?.supportsSubtitleFallback == true
            )
            loading = .loaded
            offlinePlaybackPreferencesStore.record(
                effective: effective, serverURL: scope.baseURL.absoluteString,
                profileID: scope.profileID)
            onEffectiveSettings?(effective)
            writeErrors = [:]
            profileError = nil
        } catch {
            let failure = LoadFailure.describe(error)
            if keepOnFailure {
                syncError = failure.title
            } else {
                loading = .failed(failure)
            }
        }
    }

    private nonisolated static func readProfilePhotoSettings(
        _ reader: (any SettingsProfileReading)?, scope: ProfileScope
    ) async -> (ProfileCollection?, ProfilePhotoCatalog?) {
        guard let reader, let collection = try? await reader.profileCollection(scope) else { return (nil, nil) }
        guard collection.farmProfilePhotosSupported else { return (collection, nil) }
        let catalog = try? await ProfilePhotoCatalog.read { try await reader.profilePhotoCatalog(scope) }
        return (collection, catalog)
    }
}

// MARK: - Writes

extension AccountPreferencesModel {
    /// Saves one setting, then shows the value Silo resolves for this Mac. The
    /// control shows the new value while the request runs and reverts on refusal.
    @discardableResult
    func setValue(_ value: PreferenceValue, for item: PreferenceItem, allDevices: Bool? = nil) async -> Bool {
        let target = allDevices.map { $0 ? "profile" : "profile_device" } ?? item.writeScope
        return await commit(item, showing: value, target: target) { [client] scope in
            let stored = try await client.setSetting(key: item.key, value: value, scopeName: target, scope)
            if allDevices == false {
                // Keep this Mac's choice before releasing the profile override.
                try await client.clearSetting(key: item.key, scopeName: "profile", scope)
            }
            // The server may normalise what was sent.
            return PreferenceValue.display(stored.value, key: item.key)
        }
    }

    /// Clears the stored value so the setting inherits again.
    @discardableResult
    func clearValue(for item: PreferenceItem) async -> Bool {
        await commit(item, showing: item.defaultValue, target: item.writeScope) { [client] scope in
            if item.isSet {
                try await client.clearSetting(key: item.key, scopeName: item.writeScope, scope)
            }
            return nil
        }
    }

    private func commit(
        _ item: PreferenceItem, showing value: PreferenceValue, target: String,
        write: (ProfileScope) async throws -> PreferenceValue?
    ) async -> Bool {
        guard preferences != nil, !writingKeys.contains(item.key) else { return false }
        replaceItem(item.key) { $0.showing(value) }
        writingKeys.insert(item.key)
        writeErrors[item.key] = nil
        defer { writingKeys.remove(item.key) }

        guard let scope = await scopeProvider() else {
            replaceItem(item.key) { _ in item }
            writeErrors[item.key] = LoadFailure(kind: .signedOut).message
            return false
        }
        do {
            if let stored = try await write(scope) {
                replaceItem(item.key) { $0.showing(stored, storedAt: target) }
            }
        } catch {
            replaceItem(item.key) { _ in item }
            writeErrors[item.key] = Self.describeWriteFailure(error)
            return false
        }
        return await settle(item, target: target, scope)
    }

    /// A profile write does not change anything on this Mac while a device
    /// override outranks it, so the override is cleared after the profile
    /// value is safely stored.
    private func settle(_ item: PreferenceItem, target: String, _ scope: ProfileScope) async -> Bool {
        guard let effective = await readEffective(scope) else {
            // The write landed. Only a known override makes its value doubtful.
            guard target == "profile", item.source == "profile_device" else { return true }
            replaceItem(item.key) { _ in item }
            writeErrors[item.key] = Self.overrideRemains
            return false
        }
        let source = effective.items.first { $0.key == item.key }?.source
        guard target == "profile", source == "profile_device" else {
            adopt(effective, forKey: item.key)
            return true
        }
        do {
            try await client.clearSetting(key: item.key, scopeName: "profile_device", scope)
        } catch {
            adopt(effective, forKey: item.key)
            writeErrors[item.key] = Self.overrideRemains
            return false
        }
        if let cleared = await readEffective(scope) { adopt(cleared, forKey: item.key) }
        return true
    }

    private static var overrideRemains: String {
        L10n.string("This Mac's own setting may still apply. Sync from the server, then try again.")
    }

    /// Reads the resolved settings and keeps them for offline playback. An
    /// answer overtaken by a newer read does not replace the offline copy.
    private func readEffective(_ scope: ProfileScope) async -> EffectiveSettings? {
        effectiveReads += 1
        let read = effectiveReads
        guard let effective = try? await client.effectiveSettings(scope) else { return nil }
        if read == effectiveReads {
            offlinePlaybackPreferencesStore.record(
                effective: effective, serverURL: scope.baseURL.absoluteString,
                profileID: scope.profileID)
        }
        return effective
    }

    /// Adopts settings changed on another client, answering the items whose
    /// value is new. A setting being saved here keeps its own answer.
    func refreshEffective() async -> [PreferenceItem] {
        guard let before = preferences, let scope = await scopeProvider(),
              let effective = await readEffective(scope) else { return [] }
        let shown = before.groups.flatMap(\.items).filter { !writingKeys.contains($0.key) }
        for item in shown { adopt(effective, forKey: item.key) }
        let fresh = Dictionary(
            uniqueKeysWithValues: (preferences?.groups.flatMap(\.items) ?? []).map { ($0.key, $0) })
        return shown.compactMap { item in fresh[item.key].flatMap { $0.value == item.value ? nil : $0 } }
    }

    private func adopt(_ effective: EffectiveSettings, forKey key: String) {
        guard let manifest,
              let definition = manifest.definitions.first(where: { $0.key == key }),
              let fresh = Self.item(
                  for: definition, effective: effective.items.first { $0.key == key }, manifest: manifest)
        else { return }
        replaceItem(key) { _ in fresh }
    }

    /// Replaces one item in the loaded groups, leaving its placement.
    private func replaceItem(_ key: String, with change: (PreferenceItem) -> PreferenceItem) {
        guard let preferences else { return }
        let groups = preferences.groups.map { group in
            PreferenceGroup(
                id: group.id, title: group.title,
                items: group.items.map { $0.key == key ? change($0) : $0 })
        }
        self.preferences = AccountPreferences(
            account: preferences.account, server: preferences.server,
            groups: groups, loadedAt: preferences.loadedAt,
            requestsStatus: preferences.requestsStatus, libraries: preferences.libraries
        )
    }

    /// The server's own explanation for a refused write: a validation problem
    /// names the field, a permission error says it is not allowed.
    nonisolated static func describeWriteFailure(_ error: Error) -> String {
        if case .problem(let problem) = error as? SiloAPIError {
            let guidance = problem.guidance
            return guidance.isEmpty ? problem.title : guidance
        }
        return LoadFailure.describe(error).message
    }
}
