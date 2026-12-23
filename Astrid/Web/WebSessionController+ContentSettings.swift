//
//  WebSessionController+ContentSettings.swift
//  Astrid
//
//  Side effects of the Settings Content tab's profile settings: appearance
//  signals for advisory age and episode spoilers, localized-media refresh for
//  the metadata language, and live updates to an active player.
//

import Foundation

extension WebSessionController {
    /// Emits the signals a confirmed server setting change needs and applies
    /// the effects the Content tab's settings drive.
    func preferenceDidChange(
        key: String,
        category: String,
        from model: AccountPreferencesModel
    ) async {
        if category == "appearance" || category == "catalog" || key == "search.media_scope" {
            emitEvent(WebBridgeEvents.appearanceChanged, key)
        }
        await homePreferenceDidChange(key, from: model)
        if key == "catalog.metadata_language" {
            invalidateLocalizedContent()
        }
    }

    /// Silo resolves localized titles, descriptions and artwork from the
    /// profile's metadata language. Drop cached localized pages and tell the
    /// visible screen to re-read, mirroring the web client's metadata-language
    /// refresh.
    func invalidateLocalizedContent() {
        guard preferencesModel != nil else { return }
        clearLocalizedContent()
    }

    /// Drops cached catalog/title payloads whose native-localized strings (such
    /// as content-rating guidance) are in the old interface language, and tells
    /// visible screens to re-read so their tooltip text follows the new one.
    func clearLocalizedContent() {
        invalidateCatalogPages()
        titleModels = [:]
        collectionsModel = nil
        collectionEditors = [:]
        emitEvent(WebBridgeEvents.localizationChanged, WebJSON.null)
    }

    /// Applies the profile's episode-spoiler switches to an active player.
    func adoptEpisodeSpoilers(from model: AccountPreferencesModel) {
        guard model === preferencesModel else { return }
        let items = model.preferences?.groups.flatMap(\.items) ?? []
        func flag(_ key: String) -> Bool {
            items.first { $0.key == key }?.value.boolValue == true
        }
        let settings = EpisodeSpoilerSettings(
            hideImages: flag(EpisodeSpoilerSettings.imagesKey),
            hideOverviews: flag(EpisodeSpoilerSettings.overviewsKey))
        playback.updateEpisodeSpoilers(settings)
    }
}
