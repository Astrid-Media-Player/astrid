//
//  WebSessionController+SettingsSync.swift
//  Astrid
//
//  Follows settings changed on another client. Silo names the changed key,
//  never its value, so the effective values are read again.
//

import Foundation

extension WebSessionController {
    func scheduleSettingsRefresh(key: String) {
        guard homeModel != nil else { return }
        catalogSync.changedSettings.insert(key)
        guard catalogSync.settingsRefreshTask == nil else { return }
        catalogSync.settingsRefreshTask = Task { [weak self] in
            do { try await Task.sleep(for: CatalogSyncState.watchedRefreshDelay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            let keys = self.catalogSync.changedSettings
            self.catalogSync.changedSettings = []
            self.catalogSync.settingsRefreshTask = nil
            await self.settingsDidChange(keys)
        }
    }

    private func settingsDidChange(_ keys: Set<String>) async {
        if !keys.isDisjoint(with: [SubtitleSetting.appearance.key, SubtitleSetting.brightness.key]) {
            _ = try? await syncSubtitleSettings()
        }
        // Which libraries the profile sees, and in what order, is Home's to read.
        if !keys.isDisjoint(with: ["ui.disabled_library_ids", "ui.library_order"]) {
            catalogDidChange(.everything)
        }
        guard let model = preferencesModel, model.preferences != nil else {
            await adoptSettingsWithoutPage(keys)
            return
        }
        let changed = await model.refreshEffective()
        guard preferencesModel === model, !changed.isEmpty else { return }
        for item in changed {
            await preferenceDidChange(key: item.key, category: item.category, from: model)
            await applyPreferenceEffects(key: item.key, item: item, model: model)
        }
        emitEvent(WebBridgeEvents.preferencesChanged, preferencesState(model))
    }

    /// Settings has not been opened, so only what is already on screen follows.
    private func adoptSettingsWithoutPage(_ keys: Set<String>) async {
        if keys.contains(where: { $0.hasPrefix("ui.") || $0.hasPrefix("catalog.") || $0 == "search.media_scope" }) {
            emitEvent(WebBridgeEvents.appearanceChanged, "sync")
        }
        if keys.contains(AppLanguageModel.key) { await refreshAppLanguage() }
        if keys.contains("catalog.metadata_language") { clearLocalizedContent() }
        if !keys.isDisjoint(with: Set(ThemeMusicPreferences.keys)) { await refreshThemeMusicPreferences() }
        for key in ["home.hide_watched_items", "ui.next_up_mode", "ui.next_up_new_releases_first"]
            where keys.contains(key) {
            homeModel?.invalidate()
            emitEvent(WebBridgeEvents.homePreferencesChanged, key)
        }
    }
}
