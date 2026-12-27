//
//  WebSessionController+Settings.swift
//  Astrid
//
//  The Settings page bridge: `preferences.state` / `preferences.sync` read the
//  account, server and effective settings; `preferences.set` and
//  `preferences.reset` write a setting to the server or clear its stored value.
//

import AppKit
import Foundation
import Observation
import SwiftData

extension WebSessionController {

    // MARK: - Preferences

    /// Expose appearance, the search default and overlay defaults to the browsing UI.
    func readAppearance() async throws -> WebJSON {
        guard let scope = await homeModel?.scope() else { throw WebBridgeError.invalidPayload("No profile") }
        let client = HomeClient()
        let url = SiloRequestURL.make(path: "/api/v2/settings/overlay-config", baseURL: scope.baseURL)
        async let config: WebJSON? = try? await client.get(url, scope: scope, decoding: WebJSON.self, operationName: "getOverlayConfig")
        let effective = try await client.effectiveSettings(scope)
        return Self.appearancePayload(effective, config: await config)
    }

    nonisolated static func appearancePayload(_ effective: EffectiveSettings, config: WebJSON?) -> WebJSON {
        let defaults = config?.objectValue ?? [:]
        var values = defaults.filter { ["enabled", "quick_actions_default", "quick_actions_enabled"].contains($0.key) }
        if case .string(let raw) = defaults["defaults"],
           let document = try? JSONDecoder().decode(WebJSON.self, from: Data(raw.utf8)),
           document.objectValue != nil {
            values["defaults"] = document
        }
        let keys: Set<String> = ["ui.text_scale", "ui.text_weight", "ui.high_contrast", "ui.date_format",
            "ui.time_format", "ui.title_art", "ui.card_unstarted_episode_counts", "ui.card_presentation",
            "ui.card_overlays", "ui.card_overlays_enabled", "ui.card_quick_actions", "ui.card_quick_actions_enabled",
            "catalog.show_advisory_age", "catalog.hide_unwatched_episode_images", "catalog.hide_unwatched_episode_overviews"]
        for item in effective.items where keys.contains(item.key) {
            values[item.key] = item.value
        }
        if let raw = effective.items.first(where: { $0.key == "search.media_scope" })?.value?.stringValue,
           SearchMediaScope.profileDefaults.contains(raw) {
            values["search.media_scope"] = .string(raw)
        }
        return .object(values)
    }

    func makePreferencesModelIfNeeded() -> AccountPreferencesModel? {
        guard let home = homeModel else { return nil }
        if let existing = preferencesModel { return existing }
        let model = AccountPreferencesModel(
            client: HomeClient(),
            scope: { [home] in await home.scope() },
            details: { [weak self] in self?.settingsContext() }
        )
        preferencesModel = model
        // The settings reads found the theme-audio capability for this
        // profile: the title music player can honor a stale answer without a
        // second read.
        model.onThemeCapabilityChanged = { [weak self] capability in
            self?.themeMusic?.capabilityOverride = capability
        }
        model.onEffectiveSettings = { [weak self, weak model] effective in
            guard let self, let model, self.preferencesModel === model else { return }
            self.playback.updateEpisodeSpoilers(effective.episodeSpoilers)
            self.playback.update(skipIntervals: effective.videoSkipIntervals)
            guard let session = self.playback.session else { return }
            session.model.timeFormat = effective.playerTimeFormat
            session.applySubtitleSync(effective.subtitleSyncSeconds)
            session.model.episodeSpoilers = effective.episodeSpoilers
            SubtitleAppearance.shared.apply(effective.subtitleAppearance)
        }
        return model
    }

    /// The session facts the settings page's Account and Server tabs show
    /// alongside the server reads: the saved server, and the acting profile.
    func settingsContext() -> AccountPreferencesModel.SettingsContext? {
        guard let savedServer else { return nil }
        var profileID = ""
        var profileName = ""
        var hasPIN = false
        var isChild = false
        var profilePhotoURL: String?
        if let profileModel, case .selected(let profile) = profileModel.stage {
            profileID = profile.id
            profileName = profile.name
            hasPIN = profile.hasPIN
            isChild = profile.isChild
            profilePhotoURL = profile.resolvedProfilePhotoURL(against: profileModel.baseURL)?.absoluteString
        }
        return AccountPreferencesModel.SettingsContext(
            serverBaseURL: savedServer.baseURL.absoluteString,
            serverID: savedServer.serverID,
            profileID: profileID,
            profileName: profileName,
            profileHasPIN: hasPIN,
            profileIsChild: isChild,
            profilePhotoURL: profilePhotoURL
        )
    }

    func handlePreferencesState(_ payload: [String: WebJSON]?) async throws -> WebPreferencesState {
        _ = try Self.requireObject(payload, allowed: [])
        guard let model = makePreferencesModelIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        await model.load()
        await ensureCollectionCapabilitiesForActiveProfile()
        adoptSettingsProfile(model)
        adoptAppLanguage(from: model)
        return preferencesState(model)
    }

    /// "Sync from server": re-reads the account, manifest and effective values.
    func handlePreferencesSync(_ payload: [String: WebJSON]?) async throws -> WebPreferencesState {
        _ = try Self.requireObject(payload, allowed: [])
        guard let model = makePreferencesModelIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        await model.syncFromServer()
        await ensureCollectionCapabilitiesForActiveProfile()
        adoptSettingsProfile(model)
        emitEvent(WebBridgeEvents.appearanceChanged, "sync")
        adoptAppLanguage(from: model)
        return preferencesState(model)
    }

    /// `preferences.set`: writes one setting to the server at the scope its
    /// definition allows; the answer carries the whole settings state so the
    /// control re-renders from the server's value (or its refusal).
    func handlePreferencesSet(_ payload: [String: WebJSON]?) async throws -> WebPreferencesState {
        let fields = try Self.requireObject(payload, allowed: ["key", "value", "allDevices"])
        let key = try Self.stringField(fields, "key")
        guard let model = makePreferencesModelIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        if WebPreferenceItem.isLocalKey(key) {
            return try await handleLocalPreferenceSet(key: key, fields: fields, model: model)
        }
        if key == StillWatching.key {
            return try handleStillWatchingSet(key: key, fields: fields, model: model)
        }
        return try await handleServerPreferenceSet(key: key, fields: fields, model: model)
    }

    private func handleStillWatchingSet(
        key: String,
        fields: [String: WebJSON],
        model: AccountPreferencesModel
    ) throws -> WebPreferencesState {
        guard fields["allDevices"] == nil, case .number(let number) = fields["value"],
              let count = StillWatching.validated(number) else {
            throw WebBridgeError.invalidPayload("Expected an episode count from 0 to 20")
        }
        UserDefaults.standard.set(count, forKey: key)
        playback.model?.stillWatching.threshold = count
        return preferencesState(model)
    }

    private func handleServerPreferenceSet(
        key: String,
        fields: [String: WebJSON],
        model: AccountPreferencesModel
    ) async throws -> WebPreferencesState {
        guard let item = model.preferences?.groups.flatMap(\.items).first(where: { $0.key == key }) else {
            throw WebBridgeError.invalidPayload("unknown setting \"\(key)\"")
        }
        guard let raw = fields["value"] else {
            throw WebBridgeError.invalidPayload("missing \"value\"")
        }
        let value = PreferenceValue.decode(raw)
        guard value != .none else {
            throw WebBridgeError.invalidPayload("\"value\" must be a boolean, string or number")
        }
        let allDevices = fields["allDevices"]?.boolValue()
        guard fields["allDevices"] == nil || (key == "ui.title_art" && allDevices != nil && value.boolValue != nil) else {
            throw WebBridgeError.invalidPayload("Invalid title art scope")
        }
        if await model.setValue(value, for: item, allDevices: allDevices) {
            await preferenceDidChange(key: key, category: item.category, from: model)
        }
        await applyPreferenceEffects(key: key, item: item, model: model)
        return preferencesState(model)
    }

    /// Adopts the side effects of a changed server setting after its write or
    /// reset has been applied.
    private func applyPreferenceEffects(
        key: String,
        item: PreferenceItem,
        model: AccountPreferencesModel
    ) async {
        if key == EffectiveSettings.subtitleSyncKey { adoptSubtitleSync(from: model) }
        if key == PlayerTimeFormat.key { adoptPlayerTimeFormat(from: model) }
        if key == "player.video_skip_back_seconds" || key == "player.video_skip_forward_seconds" {
            adoptSkipIntervals(from: model)
        }
        if key == AppLanguageModel.key {
            adoptAppLanguage(from: model)
        }
        liveTVPreferenceDidChange(key)
        if EpisodeSpoilerSettings.keys.contains(key) { adoptEpisodeSpoilers(from: model) }
        if [ThemeMusicPreferences.enabledKey, ThemeMusicPreferences.loopKey].contains(key) {
            await themeMusicPreferencesDidChange()
        }
    }

    /// Silo assembles and orders the rows for the acting profile.
    func homePreferenceDidChange(_ key: String, from model: AccountPreferencesModel) async {
        guard ["home.hide_watched_items", "ui.next_up_mode", "ui.next_up_new_releases_first"].contains(key),
              preferencesModel === model, let home = homeModel else { return }
        await home.invalidateAfterCurrentLoad()
        guard homeModel === home else { return }
        sectionModels = sectionModels.filter { !$0.key.hasPrefix("home/") }
        emitEvent(WebBridgeEvents.homePreferencesChanged, key)
    }

    /// `preferences.profile`: writes the acting profile's details — its name,
    /// child flag, PIN (set or clear), or a preset profile photo / cleared
    /// profile photo. Each field is optional; the answer is the whole settings
    /// state.
    func handlePreferencesProfile(_ payload: [String: WebJSON]?) async throws -> WebPreferencesState {
        let fields = try Self.requireObject(payload, allowed: [
            "name", "isChild", "pin", "profilePhotoPreset",
            "maxContentRating", "maxAdvisoryAge", "requireAdvisoryAge", "requestsAllowed",
            "libraryRestrictionsEnabled", "allowedLibraryIDs"
        ])
        guard let model = makePreferencesModelIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let succeeded = try await applyProfileField(fields, to: model)
        if succeeded { adoptSettingsProfile(model) }
        return preferencesState(model)
    }

    /// Applies the one profile field present in a `preferences.profile`
    /// payload and answers whether the server confirmed it.
    private func applyProfileField(
        _ fields: [String: WebJSON], to model: AccountPreferencesModel
    ) async throws -> Bool {
        if let name = fields["name"]?.stringValue {
            return await model.updateProfileName(name)
        }
        if let isChild = fields["isChild"]?.boolValue() {
            return await model.setProfileChild(isChild)
        }
        if let pin = fields["pin"] {
            return await setProfilePIN(try Self.optionalString(pin, field: "pin"), in: model)
        }
        if let preset = fields["profilePhotoPreset"] {
            return await model.setProfilePhotoPreset(
                try Self.optionalString(preset, field: "profilePhotoPreset"))
        }
        if let rating = fields["maxContentRating"] {
            return await model.setProfileMaxContentRating(
                try Self.stringOrNull(rating, field: "maxContentRating") ?? "")
        }
        if let age = fields["maxAdvisoryAge"] {
            return await model.setProfileMaxAdvisoryAge(try Self.optionalInt(age, field: "maxAdvisoryAge"))
        }
        if let required = fields["requireAdvisoryAge"]?.boolValue() {
            return await model.setProfileRequireAdvisoryAge(required)
        }
        if let allowed = fields["requestsAllowed"]?.boolValue() {
            return await model.setProfileRequestsAllowed(allowed)
        }
        if let enabled = fields["libraryRestrictionsEnabled"]?.boolValue() {
            return await model.setProfileLibraryRestrictions(enabled: enabled)
        }
        if let libraries = fields["allowedLibraryIDs"] {
            return await model.setProfileAllowedLibraries(try Self.stringArray(libraries, field: "allowedLibraryIDs"))
        }
        throw WebBridgeError.invalidPayload("missing profile field")
    }

    /// The Settings page writes the same profile record the session shows as
    /// the acting profile. After a confirmed write, copy the server's record
    /// onto the session's selected profile so the account menu, the greeting
    /// and every other screen read the new details instead of the ones read at
    /// profile selection.
    func adoptSettingsProfile(_ model: AccountPreferencesModel) {
        guard let record = model.profile, let profileModel,
              case .selected(let active) = profileModel.stage, active.id == record.id else { return }
        let profilePhotoURL = record.resolvedProfilePhotoURL(against: profileModel.baseURL)
        let changed = profileModel.updateActingProfile(
            name: record.name, profilePhotoURL: profilePhotoURL, hasPIN: record.hasPIN, isChild: record.isChild,
            isUpload: record.avatarSource == "upload"
        )
        if changed {
            if case .selected(let updated) = profileModel.stage {
                homeModel?.updateProfile(updated)
            }
            reconcile()
        }
    }

    /// A string-or-null payload field: null becomes nil, a string its value,
    /// anything else is refused.
    static func optionalString(_ value: WebJSON, field: String) throws -> String? {
        switch value {
        case .null: return nil
        case .string(let text): return text
        default: throw WebBridgeError.invalidPayload("\"\(field)\" must be a string or null")
        }
    }

    /// `preferences.uploadProfilePhoto`: a photo chosen in the dialog (base64)
    /// is uploaded as the acting profile's profile photo.
    func handlePreferencesUploadProfilePhoto(_ payload: [String: WebJSON]?) async throws -> WebPreferencesState {
        let fields = try Self.requireObject(payload, allowed: ["data", "filename", "contentType"])
        guard let model = makePreferencesModelIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let encoded = try Self.stringField(fields, "data")
        guard let data = Data(base64Encoded: encoded) else {
            throw WebBridgeError.invalidPayload("\"data\" must be base64-encoded image bytes")
        }
        let filename = fields["filename"]?.stringValue ?? "profile-photo.png"
        let contentType = fields["contentType"]?.stringValue ?? "image/png"
        if await model.uploadProfilePhoto(data: data, filename: filename, contentType: contentType) {
            adoptSettingsProfile(model)
        }
        return preferencesState(model)
    }

    /// `preferences.removeProfilePhoto`: removes the profile's uploaded
    /// profile photo.
    func handlePreferencesRemoveProfilePhoto(_ payload: [String: WebJSON]?) async throws -> WebPreferencesState {
        _ = try Self.requireObject(payload, allowed: [])
        guard let model = makePreferencesModelIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        if await model.removeUploadedProfilePhoto() {
            adoptSettingsProfile(model)
        }
        return preferencesState(model)
    }

    /// `preferences.reset`: clears the setting's stored value so it inherits
    /// its default again.
    func handlePreferencesReset(_ payload: [String: WebJSON]?) async throws -> WebPreferencesState {
        let fields = try Self.requireObject(payload, allowed: ["key"])
        let key = try Self.stringField(fields, "key")
        guard let model = makePreferencesModelIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        if WebPreferenceItem.isLocalKey(key) {
            return try handleLocalPreferenceReset(key: key, model: model)
        }
        if key == StillWatching.key {
            UserDefaults.standard.removeObject(forKey: key)
            playback.model?.stillWatching.threshold = StillWatching.standard
            return preferencesState(model)
        }
        guard let item = model.preferences?.groups.flatMap(\.items).first(where: { $0.key == key }) else {
            throw WebBridgeError.invalidPayload("unknown setting \"\(key)\"")
        }
        if await model.clearValue(for: item) {
            if item.category == "appearance" || key == "search.media_scope" {
                await model.syncFromServer()
            }
            await preferenceDidChange(key: key, category: item.category, from: model)
        }
        await applyPreferenceEffects(key: key, item: item, model: model)
        return preferencesState(model)
    }

    private func adoptSubtitleSync(from model: AccountPreferencesModel) {
        guard let session = playback.session, model === preferencesModel,
              let item = model.preferences?.groups.flatMap(\.items).first(where: {
                  $0.key == EffectiveSettings.subtitleSyncKey
              }) else { return }
        session.applySubtitleSync(EffectiveSettings.syncSeconds(item.value.numberValue))
    }

    /// A viewer can change Appearance while the player is minimised.
    private func adoptPlayerTimeFormat(from model: AccountPreferencesModel) {
        if let player = playback.model, model === preferencesModel,
           let item = model.preferences?.groups.flatMap(\.items).first(where: { $0.key == PlayerTimeFormat.key }),
           case .string(let raw) = item.value {
            player.timeFormat = PlayerTimeFormat(rawValue: raw) ?? .auto
        }
    }

    func preferencesState(_ model: AccountPreferencesModel) -> WebPreferencesState {
        var failure: WebLoadFailure?
        if case .failed(let loadFailure) = model.loading {
            failure = WebLoadFailure(loadFailure)
        }
        let preferences = model.preferences
        let groups = settingsGroups(preferences?.groups ?? [], model: model)
        return WebPreferencesState(
            loading: Self.settingsLoadingState(model.loading),
            failure: failure,
            accountName: preferences?.account.username ?? model.accountName ?? "",
            accountEmail: preferences?.account.email ?? "",
            role: preferences?.account.role ?? model.accountRole ?? "",
            account: preferences?.account.webPayload,
            server: settingsServer(preferences: preferences, model: model),
            profile: model.profile.map { Self.settingsProfile($0, model: model) },
            profilePhotoCategories: Self.settingsPhotoCategories(model),
            profilePhotoUploadEnabled: model.profilePhotoUploadEnabled,
            farmProfilePhotosSupported: model.farmProfilePhotosSupported,
            isUpdatingProfile: model.isUpdatingProfile,
            profileError: model.profileError,
            groups: groups,
            libraries: (preferences?.libraries ?? []).map {
                WebSettingsLibrary(id: $0.id, name: $0.name, type: $0.type)
            },
            requestsStatus: preferences?.requestsStatus.map {
                WebSettingsRequestsStatus(requestsEnabled: $0.requestsEnabled, watchlistRequests: $0.watchlistRequests)
            },
            themeSongsCapability: model.themeSongsCapability.map {
                WebThemeSongsCapability(
                    state: $0.state.rawValue, allowed: $0.allowed,
                    delivery: $0.delivery.rawValue, transcode: $0.transcode,
                    clusterRouting: $0.clusterRouting,
                    grantLifetimeSeconds: $0.grantLifetimeSeconds, revision: $0.revision
                )
            },
            isSyncing: model.isSyncing,
            syncError: model.syncError,
            loadedAt: preferences.map { Self.iso8601($0.loadedAt) }
        )
    }

}

extension WebSessionController {
    static func settingsProfile(
        _ profile: ProfileRecord, model: AccountPreferencesModel? = nil
    ) -> WebSettingsProfile {
        let avatarURL = (model?.preferences?.server.baseURL).flatMap { address in
            URL(string: address).flatMap { profile.resolvedProfilePhotoURL(against: $0)?.absoluteString }
        }
        return WebSettingsProfile(
            id: profile.id, name: profile.name, hasPIN: profile.hasPIN, isChild: profile.isChild,
            isPrimary: profile.isPrimary, avatar: profile.avatar, avatarSource: profile.avatarSource,
            avatarURL: avatarURL,
            maxContentRating: profile.maxContentRating, maxAdvisoryAge: profile.maxAdvisoryAge,
            requireAdvisoryAge: profile.requireAdvisoryAge, requestsAllowed: profile.requestsAllowed,
            libraryRestrictionsEnabled: profile.libraryRestrictionsEnabled,
            allowedLibraryIDs: profile.allowedLibraryIDs,
            maxAdvisoryAgeSupported: model?.maxAdvisoryAgeSupported ?? false,
            requireAdvisoryAgeSupported: model?.requireAdvisoryAgeSupported ?? false,
            requestsAllowedSupported: model?.requestsAllowedSupported ?? false
        )
    }

    /// A server-relative profile photo path resolved to an absolute URL against
    /// the saved server base, so the web view can load it.
    static func resolvedProfilePhotoPath(_ path: String, baseURL: String?) -> String {
        guard let baseURL, let base = URL(string: baseURL) else { return "" }
        return ArtworkURLResolver.profilePhotoURL(path, against: base)?.absoluteString ?? ""
    }
}

extension AccountDetails {
    var webPayload: WebSettingsAccount {
        WebSettingsAccount(
            id: id, username: username, email: email, role: role, permissions: permissions,
            downloadAllowed: downloadAllowed, profileName: profileName, profileID: profileID,
            profileHasPIN: profileHasPIN, profileIsChild: profileIsChild, profilePhotoURL: profilePhotoURL
        )
    }
}

extension ServerDetails {
    func settingsPayload(isPrimary: Bool, isAdministrator: Bool) -> WebSettingsServer? {
        guard isPrimary else {
            // Only public sign-in branding crosses the settings bridge for household profiles.
            return WebSettingsServer(
                baseURL: nil, name: name, address: nil, loginSubtitle: loginSubtitle,
                serverID: nil, version: nil, apiMajor: nil, openAPIURL: nil, apiDocsURL: nil,
                manifestRevision: nil, definitionCount: nil, contractDigest: nil
            )
        }
        guard isAdministrator else { return nil }
        return WebSettingsServer(
            baseURL: baseURL, name: name, address: address, loginSubtitle: loginSubtitle,
            serverID: serverID, version: version, apiMajor: apiMajor,
            openAPIURL: openAPIURL, apiDocsURL: apiDocsURL,
            manifestRevision: manifestRevision, definitionCount: definitionCount,
            contractDigest: contractDigest
        )
    }
}
