//
//  WebSessionController+Language.swift
//  Astrid
//
//  The interface language on the bridge: the acting profile's
//  `ui.app_language` (Silo's settings contract) is read with the profile's
//  effective settings, applied to the native interface and the hosted
//  frontend, and reported additively on the app-state snapshot
//  (`language`) and as an event (`app.languageChanged`).
//
//  The preference is not stored locally: Silo is the source of truth. The
//  resolved tag records only what was applied to the process, so a relaunch
//  opens in the same language while the server answers.
//

import AppKit
import Foundation
import Observation

extension WebSessionController {

    /// The language model for the acting profile, made on first use and
    /// dropped with the page caches (profile change, sign-out).
    func makeLanguageModelIfNeeded() -> AppLanguageModel? {
        if let existing = languageModel { return existing }
        guard let home = homeModel else { return nil }
        let client: any PreferencesReading = languageEffectiveReader ?? HomeClient()
        let model = AppLanguageModel(
            environment: languageEnvironment,
            readEffective: { [home] in
                guard let scope = await home.scope() else {
                    throw SiloAPIError.malformedProblem(statusCode: 404)
                }
                let effective = try await client.effectiveSettings(scope)
                OfflinePlaybackPreferencesStore().record(
                    effective: effective, serverURL: scope.baseURL.absoluteString,
                    profileID: scope.profileID)
                return effective
            }
        )
        languageModel = model
        return model
    }

    /// Reads the acting profile's effective `ui.app_language` and applies it.
    /// Called when the profile's Home becomes active, when the Settings page
    /// loads or syncs, and when the connection is restored.
    func refreshAppLanguage() async {
        guard !isServerUnavailable, let model = makeLanguageModelIfNeeded() else { return }
        await model.refresh()
    }

    /// Adopts the language from a full settings state (the Settings page's
    /// answer): the `ui.app_language` item's effective value.
    func adoptAppLanguage(from model: AccountPreferencesModel) {
        guard let item = model.preferences?.groups.flatMap(\.items).first(where: { $0.key == AppLanguageModel.key })
        else { return }
        makeLanguageModelIfNeeded()?.adopt(items: [item])
    }

    /// The language the interface currently draws in (the resolved tag). Sent
    /// to the frontend on the snapshot so a mounted screen and every new one
    /// use the same catalog.
    var currentLanguageTag: String {
        languageEnvironment.current.tag
    }

    /// Starts forwarding environment changes to the hosted frontend as
    /// `app.languageChanged`, so the existing interface re-renders at once.
    /// Also re-reads the preference when Astrid returns to the foreground: a
    /// change made in Silo (the web admin, another device) takes effect then,
    /// the data-refresh mechanism for a running session.
    func observeLanguageEnvironment() {
        languageEnvironment.onChange = { [weak self] language in
            self?.emitEvent(WebBridgeEvents.languageChanged, WebAppLanguagePayload(language: language.tag))
            // Rating guidance and other native-localized payload text is built
            // when a page is read, so rebuild cached pages in the new language.
            self?.clearLocalizedContent()
        }
        if languageActiveObserver == nil {
            languageActiveObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.homeModel != nil else { return }
                    Task { [weak self] in await self?.refreshAppLanguage() }
                    // Silo's client guide re-reads downloads here too.
                    self.refreshDownloadCapability()
                }
            }
        }
    }

    /// Removes the foreground observer when the controller stops.
    func stopObservingLanguage() {
        if let observer = languageActiveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        languageActiveObserver = nil
    }

    /// The profile left (sign-out): the device language list decides again.
    func resetAppLanguageToDevice() {
        languageModel = nil
        languageEnvironment.resetToDevice()
    }
}
