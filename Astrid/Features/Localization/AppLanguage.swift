//
//  AppLanguage.swift
//  Astrid
//
//  The interface language a Silo profile's `ui.app_language` preference
//  resolves to, following Silo's documented client rules
//  (silo-server `docs/architecture/i18n.md`, "Choosing the language at
//  runtime"):
//
//  1. The profile's effective `ui.app_language`, when it matches a language
//     this build ships.
//  2. The device's language list, matched only against shipped languages
//     (only when the profile follows the device: the stored value is
//     `null`/absent).
//  3. English.
//
//  A stored tag that matches no shipped language falls back to English —
//  not to the device list. Silo's setting is an open language tag shared by
//  every client, so a value stored from another client (or from Silo's web
//  admin) can name a language Astrid does not ship; the profile asked for
//  that language, not for its device's, and Astrid shows English until it
//  ships it. Regional tags match their own variant when the build ships it
//  (`pt-PT`), then the language (`es-MX` → `es`, `pt` → `pt-BR`); Chinese
//  matches by script (`zh-CN` and `zh-SG` → `zh-Hans`, `zh-TW` and `zh-HK` →
//  `zh-Hant`); Norwegian sent as `no` → `nb`.
//

import Foundation

/// The resolved interface language of this build.
nonisolated struct AppLanguage: Equatable, Sendable {
    /// The shipped BCP 47 tag (one of the bundle's localizations, `"en"` when
    /// none matched).
    let tag: String

    /// Only advertise languages supported by both native and hosted UI.
    /// Bundle localizations can include unrelated or stale resource folders.
    static let shippedLanguages = ["en"]

    /// Resolves the effective language for a profile's raw `ui.app_language`
    /// value (`null`/absent meaning "match device"), against the given shipped
    /// languages and device list.
    static func resolve(
        stored: String?,
        shipped: [String] = AppLanguage.shippedLanguages,
        deviceLanguages: [String]
    ) -> AppLanguage {
        let shipped = shipped.isEmpty ? ["en"] : shipped
        let english = shipped.contains("en") ? "en" : shipped[0]
        if let stored, !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // 1. The profile's stored preference, when this build ships it.
            if let matched = match(stored, among: shipped) {
                return AppLanguage(tag: matched)
            }
            // A stored tag this build does not ship (Silo's setting is an
            // open tag, written from any client) falls back to English rather
            // than the device language.
            return AppLanguage(tag: english)
        }
        // 2. "Match device": the device's language list, matched against
        // shipped languages.
        for candidate in deviceLanguages {
            if let matched = match(candidate, among: shipped) {
                return AppLanguage(tag: matched)
            }
        }
        // 3. English.
        return AppLanguage(tag: english)
    }

    /// Resolves against a bundle's shipped languages and a stored device
    /// list (the `AppleLanguages` default captured before any interface
    /// language was applied).
    static func resolve(stored: String?, shipped: [String]?, deviceLanguages: [String]) -> AppLanguage {
        resolve(stored: stored, shipped: shipped ?? shippedLanguages, deviceLanguages: deviceLanguages)
    }

    /// Matches one BCP 47 tag against the shipped languages using the
    /// documented Silo rules. Returns the shipped tag, or nil when none fits.
    static func match(_ rawTag: String, among shipped: [String]) -> String? {
        let trimmed = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Pseudo-locales and private-use tags never select a real language.
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("x-") || lowered.hasPrefix("en-xa") || lowered.hasPrefix("ar-xb") {
            return nil
        }
        let candidate = Locale.Language(identifier: trimmed.replacingOccurrences(of: "_", with: "-"))
        guard let candidateBase = candidate.languageCode?.identifier.lowercased() else { return nil }
        // Norwegian sent as `no` matches Norwegian Bokmål (`nb`); Nynorsk
        // (`nn`) ships under its own tag when it ships at all.
        let wantedLanguage = candidateBase == "no" ? "nb" : candidateBase

        let sameLanguage = shipped.filter {
            Locale.Language(identifier: $0).languageCode?.identifier.lowercased() == wantedLanguage
        }
        guard !sameLanguage.isEmpty else { return nil }

        // 1. Exact tag (case-insensitive, `_` folded to `-`).
        let normalized = trimmed.replacingOccurrences(of: "_", with: "-").lowercased()
        if let exact = sameLanguage.first(where: { $0.lowercased() == normalized }) {
            return exact
        }

        // 2. Chinese matches by script: `zh`, `zh-CN`, `zh-SG` → `zh-Hans`;
        //    `zh-TW`, `zh-HK`, `zh-Hant` → `zh-Hant`. A script that is not
        //    shipped under Chinese does not fall through to the other one.
        if wantedLanguage == "zh" {
            let wantedScript = Self.script(of: trimmed) ?? "hans"
            if let scriptMatch = sameLanguage.first(where: { Self.script(of: $0) == wantedScript }) {
                return scriptMatch
            }
            return nil
        }

        // 3. A shipped region variant of the same language (`pt-Latn-PT` →
        //    `pt-PT`; plain `pt-PT` is the exact match above).
        if let region = candidate.region?.identifier.uppercased(),
           let regionMatch = sameLanguage.first(where: {
               Locale.Language(identifier: $0).region?.identifier.uppercased() == region
           }) {
            return regionMatch
        }

        // 4. Language alone, preferring the language's plain shipped tag.
        if let plain = sameLanguage.first(where: {
            Locale.Language(identifier: $0).script == nil && Locale.Language(identifier: $0).region == nil
        }) {
            return plain
        }
        // Only regional variants ship: take the variant of the language's
        // default region (`pt` → `pt-BR`), else the first listed.
        if let defaultRegion = Self.defaultRegion(of: wantedLanguage),
           let regionMatch = sameLanguage.first(where: {
               Locale.Language(identifier: $0).region?.identifier.uppercased() == defaultRegion
           }) {
            return regionMatch
        }
        return sameLanguage.first
    }

    /// The script of a tag after CLDR maximization (`zh` → `Hans`, `zh-TW` →
    /// `Hant`), lowercased.
    private static func script(of tag: String) -> String? {
        let parts = Locale.Language(identifier: tag).maximalIdentifier.split(separator: "-")
        for part in parts.dropFirst() {
            let value = part.lowercased()
            if ["hans", "hant"].contains(value) { return value }
        }
        return nil
    }

    /// The default region of a language: `pt` → `BR`, `es` → `ES`.
    private static func defaultRegion(of language: String) -> String? {
        let maximized = Locale.Language(identifier: language).maximalIdentifier
        return Locale.Language(identifier: maximized).region?.identifier.uppercased()
    }
}
