//
//  WebPreferenceItem+Local.swift
//  Astrid
//

import Foundation

extension WebPreferenceItem {
    /// Keys stored in this Mac's preferences rather than the server.
    static func isLocalKey(_ key: String) -> Bool {
        [smoothScrollingKey, posterGlowKey, seasonalDecorationsKey, defaultLibraryTabKey, resumeAtLiveKey]
            .contains(key)
    }

    static func localAppearance(defaults: UserDefaults) -> [WebPreferenceItem] {
        [
            .smoothScrolling(defaults: defaults), .posterGlow(defaults: defaults),
            .seasonalDecorations(defaults: defaults)
        ]
    }

    static let defaultLibraryTabKey = "astrid.defaultLibraryTab"

    /// The profile's client-side default library tab preference. Collections is
    /// offered only when Silo reports collections available and allowed for
    /// the acting profile; a stored Collections choice reads as Library while
    /// that capability is unavailable (the stored choice is kept for when the
    /// server offers it again).
    static func defaultLibraryTab(
        stored: DefaultLibraryTab?,
        collectionsAvailable: Bool
    ) -> WebPreferenceItem {
        let selected = stored ?? .fallback
        let effective = DefaultLibraryTab.resolve(
            selected, collectionsAvailable: collectionsAvailable)
        var options = [
            WebPreferenceOption(value: DefaultLibraryTab.recommended.rawValue, label: "Recommended"),
            WebPreferenceOption(value: DefaultLibraryTab.library.rawValue, label: "Library")
        ]
        if collectionsAvailable {
            options.append(
                WebPreferenceOption(value: DefaultLibraryTab.collections.rawValue, label: "Collections"))
        }
        return WebPreferenceItem(
            key: defaultLibraryTabKey,
            title: "Default library tab",
            detail: "Choose which tab opens when entering a library.",
            category: "navigation",
            kind: "segmented",
            options: options,
            value: .string(effective.rawValue),
            defaultValue: .string(DefaultLibraryTab.fallback.rawValue),
            isSet: selected != .fallback,
            source: selected == .fallback ? "default" : "client_local",
            writeScope: "client_local",
            isWriting: false)
    }

    static let posterGlowKey = "astrid.posterGlow"

    static func posterGlow(defaults: UserDefaults = .standard) -> WebPreferenceItem {
        let enabled = defaults.bool(forKey: posterGlowKey)
        return WebPreferenceItem(
            key: posterGlowKey, title: "Poster glow",
            detail: "Fill the window with a glow that matches the poster when viewing a title on this Mac.",
            category: "appearance", kind: "boolean", options: [],
            value: .bool(enabled), defaultValue: .bool(false), isSet: enabled,
            source: enabled ? "client_local" : "default", writeScope: "client_local", isWriting: false)
    }

    static let smoothScrollingKey = "astrid.smoothScrolling"

    static func smoothScrollingEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: smoothScrollingKey) as? Bool ?? true
    }

    static func smoothScrolling(defaults: UserDefaults = .standard) -> WebPreferenceItem {
        let enabled = smoothScrollingEnabled(in: defaults)
        return WebPreferenceItem(
            key: smoothScrollingKey, title: "Smooth scrolling",
            detail: "Ease vertical scrolling on this Mac. Reduce Motion turns this effect off.",
            category: "appearance", kind: "boolean", options: [],
            value: .bool(enabled), defaultValue: .bool(true), isSet: !enabled,
            source: enabled ? "default" : "client_local", writeScope: "client_local", isWriting: false)
    }

    static let seasonalDecorationsKey = "astrid.seasonalDecorations"

    static func seasonalDecorationsEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: seasonalDecorationsKey) as? Bool ?? true
    }

    static func seasonalDecorations(defaults: UserDefaults = .standard) -> WebPreferenceItem {
        let enabled = seasonalDecorationsEnabled(in: defaults)
        return WebPreferenceItem(
            key: seasonalDecorationsKey, title: "Seasonal decorations",
            detail: "Snow at Christmas, sparkles at New Year and bats at Halloween.",
            category: "appearance", kind: "boolean", options: [],
            value: .bool(enabled), defaultValue: .bool(true), isSet: !enabled,
            source: enabled ? "default" : "client_local", writeScope: "client_local", isWriting: false)
    }

    static let resumeAtLiveKey = "astrid.resumeAtLive"

    static func resumesAtLive(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: resumeAtLiveKey)
    }

    static func resumeAtLive(defaults: UserDefaults = .standard) -> WebPreferenceItem {
        let enabled = resumesAtLive(in: defaults)
        return WebPreferenceItem(
            key: resumeAtLiveKey, title: "Resume at live",
            detail: "Play a paused channel from what is on now, not from where you paused.",
            category: "tv", kind: "boolean", options: [],
            value: .bool(enabled), defaultValue: .bool(false), isSet: enabled,
            source: enabled ? "client_local" : "default", writeScope: "client_local", isWriting: false)
    }

    @MainActor
    static func stillWatching(defaults: UserDefaults = .standard) -> WebPreferenceItem {
        let saved = StillWatching.stored(in: defaults)
        return WebPreferenceItem(
            key: StillWatching.key, title: "Still watching prompt",
            detail: "How many episodes auto-play before Astrid asks whether you are still watching on this Mac.",
            category: "playback", kind: "enum_number",
            options: StillWatching.range.map { count in
                let label = count == 0 ? "Disabled" : (count == 1 ? "1 episode" : "\(count) episodes")
                return WebPreferenceOption(value: String(count), label: label)
            },
            value: .number(Double(saved ?? StillWatching.standard)),
            defaultValue: .number(Double(StillWatching.standard)), isSet: saved != nil,
            source: saved == nil ? "default" : "client_local", writeScope: "client_local",
            isWriting: false)
    }
}
