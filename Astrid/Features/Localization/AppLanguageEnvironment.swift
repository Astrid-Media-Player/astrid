//
//  AppLanguageEnvironment.swift
//  Astrid
//
//  Applies the resolved interface language to the process and announces
//  changes. The native interface — SwiftUI's own string lookup through
//  `String(localized:)`, `Text` literals, date and number formatting, and the
//  `WKWebView`'s `navigator.language` — follows `AppleLanguages`, so writing
//  the resolved tag there is what makes every surface draw in the profile's
//  language. The hosted frontend is told separately over the bridge
//  (`app.languageChanged`) and re-renders from its own catalog.
//
//  Silo is the source of truth for the preference: `ui.app_language` is read
//  from the acting profile's effective settings. Locally this type records
//  only what was *applied* to the process (the resolved tag written to
//  `AppleLanguages` before any string lookup), so a relaunch opens in the
//  same language while the server answers — and while offline — and the
//  device's own list is kept apart from it.
//

import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class AppLanguageEnvironment {
    /// The one environment for the process. Created on first use; tests
    /// construct their own instances with injected state.
    static let shared = AppLanguageEnvironment()

    /// The resolved interface language of the running interface.
    private(set) var current: AppLanguage
    /// The device's language list (`AppleLanguages` as the system set it,
    /// before any profile language was applied here).
    let systemLanguages: [String]
    /// Called with the resolved language whenever it changes (the session
    /// controller forwards it to the hosted frontend).
    @ObservationIgnored var onChange: ((AppLanguage) -> Void)?

    private let defaults: UserDefaults
    /// A shipped list injected for tests; nil uses the supported languages.
    private let configuredShipped: [String]?
    private let writesProcessLanguage: Bool

    /// The default recording the last resolved tag written to `AppleLanguages`.
    static let appliedKey = "AstridAppliedLanguage"
    /// The profile's raw effective `ui.app_language` value last applied
    /// (empty / absent = "Match device"), so a relaunch opens in the same
    /// language before the server answers.
    static let storedLanguageKey = "AstridStoredAppLanguage"
    /// The device's own language list, captured before the first applied
    /// language overwrote `AppleLanguages`, so "Match device" keeps meaning
    /// the system language list across launches.
    static let systemLanguagesKey = "AstridSystemLanguages"

    init(
        shipped: [String]? = nil,
        systemLanguages: [String]? = nil,
        defaults: UserDefaults = .standard,
        writesProcessLanguage: Bool = true
    ) {
        self.defaults = defaults
        self.writesProcessLanguage = writesProcessLanguage
        if let systemLanguages {
            self.systemLanguages = systemLanguages
        } else if let captured = defaults.stringArray(forKey: Self.systemLanguagesKey), !captured.isEmpty {
            self.systemLanguages = captured
        } else {
            let stored = defaults.stringArray(forKey: "AppleLanguages") ?? []
            let languages = stored.isEmpty
                ? (Locale.preferredLanguages.isEmpty ? ["en"] : Locale.preferredLanguages) : stored
            self.systemLanguages = languages
            if writesProcessLanguage {
                defaults.set(languages, forKey: Self.systemLanguagesKey)
            }
        }
        configuredShipped = shipped
        let languages = shipped ?? AppLanguage.shippedLanguages
        let initialStored = defaults.string(forKey: Self.storedLanguageKey)
        let resolved = AppLanguage.resolve(
            stored: initialStored, shipped: languages, deviceLanguages: self.systemLanguages
        )
        current = resolved
        ActiveLanguage.set(resolved.tag)
        // Open in the resolved language: the lookup tables read
        // `AppleLanguages` before any string is drawn in the run.
        writeProcessLanguage(resolved, replacingDeviceList: false)
    }

    /// The languages this build ships, source first.
    var shippedLanguages: [String] { configuredShipped ?? AppLanguage.shippedLanguages }

    /// Applies the profile's effective `ui.app_language` value (`nil` means
    /// "match device": the device language list decides). Returns the
    /// resolved language; when it differs from the current one the process
    /// and observers are updated.
    @discardableResult
    func apply(stored: String?) -> AppLanguage {
        let resolved = AppLanguage.resolve(
            stored: stored, shipped: shippedLanguages, deviceLanguages: systemLanguages
        )
        if stored == nil {
            defaults.removeObject(forKey: Self.storedLanguageKey)
        } else {
            defaults.set(stored, forKey: Self.storedLanguageKey)
        }
        set(resolved)
        return resolved
    }

    /// Applies a language resolved elsewhere (a test, or the preference was
    /// already rewritten).
    func set(_ language: AppLanguage) {
        let changed = language != current
        current = language
        ActiveLanguage.set(language.tag)
        writeProcessLanguage(language, replacingDeviceList: true)
        if changed { onChange?(language) }
    }

    /// Writes the language to `AppleLanguages` so Foundation's own lookups,
    /// SwiftUI's literal strings, date/number formatting and the web view's
    /// `navigator.language` follow it. On a language equal to the device
    /// list the device list itself is kept; otherwise the single resolved tag
    /// replaces `AppleLanguages` and the applied tag is recorded, so a
    /// relaunch can tell the two apart.
    private func writeProcessLanguage(_ language: AppLanguage, replacingDeviceList: Bool) {
        guard writesProcessLanguage else { return }
        let desired: [String]
        if language.tag == resolvedDeviceLanguage.tag {
            desired = systemLanguages
            defaults.removeObject(forKey: Self.appliedKey)
        } else {
            desired = [language.tag]
            defaults.set(desired, forKey: Self.appliedKey)
        }
        let existing = defaults.stringArray(forKey: "AppleLanguages")
        if existing != desired || replacingDeviceList {
            defaults.set(desired, forKey: "AppleLanguages")
        }
    }

    /// The device language mapped onto this build's shipped languages.
    private var resolvedDeviceLanguage: AppLanguage {
        AppLanguage.resolve(stored: nil, shipped: shippedLanguages, deviceLanguages: systemLanguages)
    }

    /// Restores the device language list (used when no profile's preference
    /// applies, for example on sign-out).
    func resetToDevice() {
        defaults.removeObject(forKey: Self.storedLanguageKey)
        let device = resolvedDeviceLanguage
        let changed = device != current
        current = device
        ActiveLanguage.set(device.tag)
        writeProcessLanguage(device, replacingDeviceList: true)
        if changed { onChange?(device) }
    }
}
