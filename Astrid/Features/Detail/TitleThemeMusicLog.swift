//
//  TitleThemeMusicLog.swift
//  Astrid
//

import Foundation
import OSLog

/// TEMPORARY DIAGNOSTICS: what the title theme-music player is doing at each
/// step, so "no music plays on a title screen" can be traced live.
///
/// Every line is prefixed `[ThemeMusic]` and logged at `.notice` so it shows
/// in Console.app without a debugger attached:
///   log stream --predicate 'subsystem == "lewislarsen.Astrid"' --level debug
/// or
///   log show --last 5m --predicate 'category == "theme-music"'
///
/// Never logs the grant: its URL is a short-lived credential and is never
/// logged, persisted or shared. Remove this instrumentation (and its call
/// sites) once theme music is confirmed working.
enum ThemeMusicLog {
    private static let logger = Logger(subsystem: "lewislarsen.Astrid", category: "theme-music")

    static func write(_ message: String) {
        logger.notice("[ThemeMusic] \(message, privacy: .public)")
    }
}

/// The title page's theme-music preferences, read from the acting profile's
/// effective settings.
nonisolated struct ThemeMusicPreferences: Equatable, Sendable {
    /// `ui.theme_music_enabled`: play local theme music while browsing movie
    /// and show detail pages. Opt-in (defaults to false).
    var enabled: Bool
    /// `ui.theme_music_loop`: repeat theme music while the detail page stays
    /// open.
    var loop: Bool

    static let off = ThemeMusicPreferences(enabled: false, loop: false)
}

extension ThemeMusicPreferences {
    /// The settings keys the preferences are read from.
    static let enabledKey = "ui.theme_music_enabled"
    static let loopKey = "ui.theme_music_loop"
    static let keys: [String] = [enabledKey, loopKey]

    /// Reads the two effective values; anything missing or not a boolean is
    /// off (the documented opt-in default).
    init(effective: [EffectiveSettingValue]) {
        let byKey = Dictionary(effective.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        enabled = byKey[Self.enabledKey]?.value?.boolValue() ?? false
        loop = byKey[Self.loopKey]?.value?.boolValue() ?? false
    }
}
