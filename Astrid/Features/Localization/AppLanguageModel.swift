//
//  AppLanguageModel.swift
//  Astrid
//
//  The acting profile's `ui.app_language` setting, read from Silo's effective
//  settings (`getSettingsEffective`, the same read the Settings page uses) and
//  applied to the interface. Silo is the only source of truth: nothing is
//  stored locally except the last tag written to `AppleLanguages` so the
//  launch opens in the same language while the server answers (and offline).
//
//  Reads happen when a profile's Home becomes active (the profile's language
//  is known before its first screen draws, wherever the architecture allows),
//  whenever the Settings page reads or writes settings, and when the
//  connection is restored. A change is applied at once — the native interface
//  and the hosted frontend both update without a relaunch.
//

import Foundation

/// Reads `ui.app_language` for a profile and applies it.
@MainActor
final class AppLanguageModel {
    /// The setting key in Silo's settings contract.
    static let key = "ui.app_language"

    private let readEffective: @MainActor () async throws -> EffectiveSettings
    private let environment: AppLanguageEnvironment
    /// The raw effective value last applied for this profile
    /// (`nil` = "Match device").
    private(set) var appliedStored: String?
    /// Whether a read has produced an answer for the current profile.
    private(set) var hasLoaded = false
    /// Set when the current read was refused or failed; a later read retries.
    private(set) var lastFailure: String?

    init(
        environment: AppLanguageEnvironment = .shared,
        readEffective: @escaping @MainActor () async throws -> EffectiveSettings
    ) {
        self.environment = environment
        self.readEffective = readEffective
    }

    /// The raw effective `ui.app_language` value from an effective-settings
    /// document: a string (an explicit choice) or nil (unset / "Match
    /// device").
    nonisolated static func storedValue(in settings: EffectiveSettings) -> String? {
        guard let item = settings.items.first(where: { $0.key == key }) else { return nil }
        guard case .string(let value)? = item.value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Reads the profile's effective settings and applies its language.
    /// A failure leaves the current language in place and is remembered so a
    /// later read can try again.
    @discardableResult
    func refresh() async -> AppLanguage {
        do {
            let settings = try await readEffective()
            lastFailure = nil
            hasLoaded = true
            let stored = Self.storedValue(in: settings)
            appliedStored = stored
            return environment.apply(stored: stored)
        } catch {
            lastFailure = LoadFailure.describe(error).message
            return environment.current
        }
    }

    /// Applies a value the Settings page already answered (a write's answer
    /// carries the server's normalized value, so applying it makes the change
    /// take effect without a second read). `nil` clears the choice.
    func apply(stored: String?) {
        let normalized = stored?.trimmingCharacters(in: .whitespacesAndNewlines)
        appliedStored = (normalized?.isEmpty ?? true) ? nil : normalized
        hasLoaded = true
        lastFailure = nil
        environment.apply(stored: appliedStored)
    }

    /// A settings document was just read or written (the Settings page's
    /// answer): apply its `ui.app_language` value.
    func adopt(effective: [EffectiveSettingValue]) {
        apply(stored: Self.storedValue(in: EffectiveSettings(items: effective)))
    }

    /// The document was replaced by a full settings composition: adopt the
    /// `ui.app_language` item from the composed groups.
    func adopt(items: [PreferenceItem]) {
        guard let item = items.first(where: { $0.key == Self.key }) else { return }
        if case .string(let value) = item.value {
            apply(stored: value)
        } else {
            apply(stored: nil)
        }
    }
}
