//
//  L10n.swift
//  Astrid
//
//  Native string lookup for the interface language that is active right now
//  (`AppLanguageEnvironment.shared.current`), independent of the process-wide
//  `AppleLanguages` that `Bundle.main` caches at launch. The hosted frontend
//  is translated by its own catalog over the bridge; the native chrome (the
//  player, dialogs, alerts) uses this lookup so a language change applies at
//  once, and SwiftUI views that read `AppLanguageEnvironment.shared` redraw.
//

import Foundation
import Observation

/// A SwiftUI-observable accessor for the active interface language. Reading
/// `current.tag` inside a view body subscribes the view to language changes.
@MainActor
@Observable
final class L10nObserver {
    static let shared = L10nObserver()

    var language: AppLanguage { AppLanguageEnvironment.shared.current }

    var tag: String { AppLanguageEnvironment.shared.current.tag }
}

/// The tag of the language the interface is drawing in, readable from any
/// isolation domain. `AppLanguageEnvironment` keeps it in step with the
/// observable `current` it publishes to views.
nonisolated enum ActiveLanguage {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var tag = "en"

    static var current: String {
        lock.lock()
        defer { lock.unlock() }
        return tag
    }

    static func set(_ value: String) {
        lock.lock()
        tag = value
        lock.unlock()
    }
}

/// English source text doubles as the lookup key for future bundle translations.
nonisolated enum L10n {
    static func string(_ source: String, arguments: [String: String] = [:]) -> String {
        string(source, language: ActiveLanguage.current, arguments: arguments)
    }

    static func string(
        _ source: String, language: String, arguments: [String: String] = [:]
    ) -> String {
        let template = Bundle.main.localizedString(
            forKey: source, value: source, table: nil, localizations: [Locale.Language(identifier: language)]
        )
        guard !arguments.isEmpty else { return template }
        // Substitute once so braces in a title or server message remain literal.
        return template.replacing(/\{(\w+)\}/) { match in
            arguments[String(match.1)] ?? String(match.0)
        }
    }
}

/// Locale-aware formatting that follows the active interface language, so a
/// date, time or count re-formats at once when the language changes (the
/// process locale Foundation uses by default is fixed at launch).
nonisolated enum L10nFormat {
    /// The formatting locale: the active interface language with the device's
    /// region and ordering when the device's own locale already speaks that
    /// language (Silo's documented formatting-locale rule; Apple clients
    /// format the chosen language with the device's region and hour cycle),
    /// otherwise the active language itself (`pt-BR`, `zh-Hans`, …).
    static var locale: Locale {
        let active = ActiveLanguage.current
        let device = Locale.current
        let activeLanguage = Locale.Language(identifier: active).languageCode?.identifier.lowercased()
        let deviceLanguage = device.language.languageCode?.identifier.lowercased()
        if let activeLanguage, activeLanguage == deviceLanguage { return device }
        // A chosen language without a region takes the device's region.
        if !active.contains("-"), let region = device.region?.identifier {
            return Locale(identifier: "\(active)-\(region)")
        }
        return Locale(identifier: active)
    }

    /// A calendar date in the active language (`27 Mar 2026`).
    static func date(_ date: Date, timeZone: TimeZone = .current) -> String {
        date.formatted(
            Date.FormatStyle(
                locale: locale,
                calendar: Calendar(identifier: .gregorian),
                timeZone: timeZone
            )
            .day(.defaultDigits).month(.abbreviated).year()
        )
    }

    /// A whole number with the active language's digit grouping (`1,240`).
    static func count(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// Listening totals use whole minutes, without wrapping at midnight.
    /// A positive duration below one minute still has a meaningful length.
    static func listeningDuration(_ seconds: Double?) -> String? {
        guard let seconds, seconds > 0, let whole = Int(exactly: seconds.rounded(.down)) else { return nil }
        if whole < 60 {
            return L10n.string("{seconds} sec", arguments: ["seconds": count(max(1, whole))])
        }
        let hours = whole / 3600
        let minutes = whole / 60 % 60
        let values = ["hours": count(hours), "minutes": count(minutes)]
        if hours == 0 { return L10n.string("{minutes} min", arguments: values) }
        if minutes == 0 { return L10n.string("{hours} hr", arguments: values) }
        return L10n.string("{hours} hr {minutes} min", arguments: values)
    }
}
