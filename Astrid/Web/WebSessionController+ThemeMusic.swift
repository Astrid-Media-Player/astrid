//
//  WebSessionController+ThemeMusic.swift
//  Astrid
//
//  Title-screen theme music on the bridge: the title screen's
//  `title.themeMusic` report drives the native theme-music model, the acting
//  profile's effective `ui.theme_music_enabled` / `ui.theme_music_loop`
//  settings are read for it, and it stops on playback, sign-out and profile
//  change.
//

import Foundation
import Observation
import SwiftData

extension WebSessionController {

    /// The session's one theme-music player, made on first use and dropped
    /// with the page caches (profile change, sign out).
    func makeThemeMusicIfNeeded() -> TitleThemeMusicModel? {
        if let existing = themeMusic { return existing }
        guard let home = homeModel else { return nil }
        let model = TitleThemeMusicModel(
            reading: themeMusicClient ?? HomeClient(),
            scope: { [home] in await home.scope() },
            transport: themeMusicTransport
        )
        // A capability the Settings page already read is reused instead of a
        // second read.
        if let capability = preferencesModel?.themeSongsCapability {
            model.capabilityOverride = capability
        }
        model.onCapabilityUnavailable = { [weak self] _ in
            self?.themeMusicCapabilityUnavailable = true
        }
        model.setPlayerCoversPage(playback.mode == .full)
        themeMusic = model
        return model
    }

    /// `title.themeMusic`: the title screen reports what it is showing.
    /// `itemID` names the title page; `themes` is its detail's theme set (null
    /// when the item has no themes); `loading` means the page's detail has not
    /// settled yet, so the same page's theme suspends and keeps its position.
    /// Without an `itemID`, no title page is open and theme music stops.
    ///
    /// The first report for a profile also reads its theme-music preferences
    /// from the server's effective settings, so the music starts as soon as
    /// the title detail is up.
    func handleTitleThemeMusic(_ payload: [String: WebJSON]?) async throws {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "loading", "themes"])
        let itemID = try Self.optionalString(fields["itemID"] ?? .null, field: "itemID") ?? ""
        let themes = try Self.themeSongSet(from: fields["themes"])
        let loading = fields["loading"]?.boolValue() ?? false
        ThemeMusicLog.write(
            "bridge: title.themeMusic itemID=\(itemID.isEmpty ? "<none>" : itemID) loading=\(loading) "
                + "owner=\(themes?.ownerID ?? "<none>") songs=\(themes?.items.count ?? 0) "
                + "prefsLoaded=\(themeMusicPreferencesLoaded)"
        )
        // Bridge commands run concurrently: each report is stamped as it
        // arrives so an older report that awaited the settings read can never
        // overwrite a newer one (the title screen sends "loading" right before
        // the settled detail).
        themeMusicReportSequence &+= 1
        let sequence = themeMusicReportSequence
        if itemID.isEmpty {
            themeMusic?.setDestination(.none)
            return
        }
        guard let model = makeThemeMusicIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let destination: TitleThemeMusicModel.Destination = loading
            ? .loading(itemID: itemID) : .title(itemID: itemID, themes: themes)
        model.setDestination(destination)
        if !themeMusicPreferencesLoaded {
            await refreshThemeMusicPreferences()
            guard sequence == themeMusicReportSequence else {
                ThemeMusicLog.write("bridge: report \(sequence) superseded by \(themeMusicReportSequence) "
                                        + "after preferences read")
                return
            }
            ThemeMusicLog.write("bridge: preferences loaded enabled=\(model.preferences.enabled) "
                                    + "loop=\(model.preferences.loop); re-applying destination")
            model.setDestination(destination)
        }
    }

    /// An optional integer JSON value (a fractional number is refused as 0
    /// rather than silently truncated).
    static func int(from value: WebJSON?) -> Int? {
        guard case .number(let number)? = value, number.rounded() == number else { return nil }
        return Int(number)
    }

    /// Decodes the reported `themes` object (`{ownerID, items}`) or null.
    static func themeSongSet(from value: WebJSON?) throws -> ThemeSongSet? {
        guard let value, value != .null else { return nil }
        guard let object = value.objectValue else {
            throw WebBridgeError.invalidPayload("\"themes\" must be an object or null")
        }
        let ownerID = try stringField(object, "ownerID")
        let entries = object["items"]?.arrayValue ?? []
        let songs: [ThemeSong] = try entries.map { entry in
            guard let item = entry.objectValue else {
                throw WebBridgeError.invalidPayload("\"themes.items\" must hold objects")
            }
            return ThemeSong(
                id: try stringField(item, "id"),
                title: item["title"]?.stringValue ?? "",
                durationSeconds: Self.int(from: item["durationSeconds"]) ?? 0,
                container: item["container"]?.stringValue ?? ""
            )
        }
        return ThemeSongSet(ownerID: ownerID, items: songs)
    }

    /// Reads the acting profile's effective theme-music preferences and
    /// adopts them on the player. A failed read leaves them off and allows a
    /// later report to try again.
    func refreshThemeMusicPreferences() async {
        guard let scope = await scope(), let model = themeMusic else {
            ThemeMusicLog.write("preferences: no profile scope or no player")
            return
        }
        guard let client = (themeMusicClient ?? HomeClient()) as? any PreferencesReading else { return }
        do {
            let effective = try await client.effectiveSettings(scope)
            themeMusicPreferencesLoaded = true
            let preferences = ThemeMusicPreferences(effective: effective.items)
            let keysReturned = effective.items
                .filter { ThemeMusicPreferences.keys.contains($0.key) }
                .map { item -> String in
                    let value = item.value.map { "\($0)" } ?? "nil"
                    return "\(item.key)=\(value)"
                }
            ThemeMusicLog.write("preferences: read enabled=\(preferences.enabled) loop=\(preferences.loop) "
                                    + "(keys returned: \(keysReturned))")
            model.setPreferences(preferences)
        } catch {
            ThemeMusicLog.write("preferences: effective settings read FAILED: \(String(describing: error))")
        }
    }

    /// The Settings page wrote (or reset) one of the theme-music keys: the
    /// player follows the page's effective values at once. A reset re-reads
    /// them from the server instead.
    func themeMusicPreferencesDidChange() async {
        guard let model = themeMusic else {
            ThemeMusicLog.write("preferences changed in Settings, but no player exists yet (made on first title page)")
            return
        }
        if let page = preferencesModel?.preferences {
            let items = page.groups.flatMap(\.items).filter { ThemeMusicPreferences.keys.contains($0.key) }
            let byKey = Dictionary(items.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
            if let enabled = byKey[ThemeMusicPreferences.enabledKey], let loop = byKey[ThemeMusicPreferences.loopKey] {
                themeMusicPreferencesLoaded = true
                let preferences = ThemeMusicPreferences(
                    enabled: enabled.value.boolValue == true,
                    loop: loop.value.boolValue == true
                )
                ThemeMusicLog.write("preferences: from Settings page enabled=\(preferences.enabled) loop=\(preferences.loop)")
                model.setPreferences(preferences)
                return
            }
        }
        await refreshThemeMusicPreferences()
    }

    /// The theme music player leaves with its session.
    func resetThemeMusic() {
        themeMusic?.reset()
        themeMusic = nil
        themeMusicPreferencesLoaded = false
        themeMusicCapabilityUnavailable = false
    }
}
