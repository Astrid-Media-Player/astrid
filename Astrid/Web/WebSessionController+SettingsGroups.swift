//
//  WebSessionController+SettingsGroups.swift
//  Astrid
//
//  Building the settings bridge groups from the composed preferences:
//  merging Mac-local switches into their own sections.
//

import Foundation

extension WebSessionController {
    static func settingsLoadingState(_ loading: AccountPreferencesModel.Loading) -> WebLoadingState {
        switch loading {
        case .idle: .idle
        case .loading: .loading
        case .loaded: .loaded
        case .failed: .failed
        }
    }

    func settingsServer(
        preferences: AccountPreferences?, model: AccountPreferencesModel
    ) -> WebSettingsServer? {
        guard model === preferencesModel, let profile = model.profile,
              profile.id == homeModel?.profile.id else { return nil }
        return preferences?.server.settingsPayload(
            isPrimary: profile.isPrimary,
            isAdministrator: isActingAdministrator && preferences?.account.role == "admin"
        )
    }

    static func settingsPhotoCategories(_ model: AccountPreferencesModel) -> [WebProfilePhotoCategory] {
        (model.profilePhotoCatalog?.categories ?? []).map { category in
            WebProfilePhotoCategory(
                id: category.id,
                label: category.label,
                presets: category.presets.map { preset in
                    WebProfilePhotoPreset(
                        id: preset.id,
                        label: preset.label,
                        url: resolvedProfilePhotoPath(
                            preset.url, baseURL: model.preferences?.server.baseURL)
                    )
                }
            )
        }
    }

    /// The bridge groups for a settings state. Local switches are available
    /// even when the profile has no server preferences for their section.
    func settingsGroups(
        _ groups: [PreferenceGroup], model: AccountPreferencesModel
    ) -> [WebPreferenceGroup] {
        var mapped = groups.map { preferenceGroup($0, model: model) }
        if !mapped.contains(where: { $0.id == "playback" }) {
            mapped.append(WebPreferenceGroup(
                id: "playback", title: "Playback", items: [.stillWatching()]))
        }
        if !mapped.contains(where: { $0.id == "tv" }) {
            mapped.append(WebPreferenceGroup(
                id: "tv", title: "Live TV", items: [.resumeAtLive(defaults: localPreferences)]))
        }
        if !mapped.contains(where: { $0.id == "appearance" }) {
            mapped.append(WebPreferenceGroup(
                id: "appearance", title: "Appearance", items: WebPreferenceItem.localAppearance(defaults: localPreferences)))
        }
        if !mapped.contains(where: { $0.id == "navigation" }) {
            mapped.append(WebPreferenceGroup(
                id: "navigation", title: "Navigation", items: localNavigationItems()))
        }
        return mapped
    }

    func preferenceGroup(
        _ group: PreferenceGroup, model: AccountPreferencesModel
    ) -> WebPreferenceGroup {
        let serverItems = group.items.filter {
            $0.key != StillWatching.key && !WebPreferenceItem.isLocalKey($0.key)
                // The buffer belongs to servers that say what they add by default.
                && ($0.key != LiveTVModel.liveBufferKey || liveTVModel?.capability?.liveBufferDefaultSeconds != nil)
        }.map { item in
            WebPreferenceItem(
                key: item.key,
                title: item.title,
                detail: item.detail,
                category: item.category,
                kind: item.kind,
                options: item.options.map { WebPreferenceOption(value: $0.value, label: $0.label) },
                value: item.value.webJSON,
                defaultValue: item.defaultValue.webJSON,
                isSet: item.isSet,
                source: item.source,
                writeScope: item.writeScope,
                unsetLabel: item.unsetLabel,
                minimum: item.minimum,
                maximum: item.maximum,
                step: item.step,
                unit: item.unit,
                nullable: item.nullable,
                isWriting: model.writingKeys.contains(item.key),
                writeError: model.writeErrors[item.key]
            )
        }
        return WebPreferenceGroup(
            id: group.id,
            title: group.title,
            items: (group.id == "navigation" ? localNavigationItems() : [])
                + serverItems
                + (group.id == "playback" ? [.stillWatching()] : [])
                + (group.id == "tv" ? [.resumeAtLive(defaults: localPreferences)] : [])
                + (group.id == "appearance" ? WebPreferenceItem.localAppearance(defaults: localPreferences) : [])
        )
    }
}
