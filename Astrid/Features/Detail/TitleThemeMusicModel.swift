//
//  TitleThemeMusicModel.swift
//  Astrid
//

import AVFoundation
import Foundation
import Observation
import OSLog

/// Plays the title page's local theme music.
///
/// The Silo protocol (`catalog-api.md`, "Local theme songs"):
/// - A grant comes from `createThemeSongPlayback` for the theme set's owner;
///   its URL is a short-lived credential that is never logged, persisted or
///   shared — it lives only in the player item.
/// - Original audio supports byte ranges, so it loops natively in the
///   transport. A converted theme is progressive AAC with no byte ranges: a
///   loop replays it with a fresh grant when it ends.
/// - A failed audio URL is retried once with a fresh grant; playback progress
///   resets that retry budget.
/// - Music fades in on start and out before stopping, suspends while a
///   navigation destination is unresolved (an item detail is loading) and
///   resumes the same theme when the page returns, suspends during full playback,
///   and stops on sign-out or profile change.
///
/// The decisions live here; the audio output is behind
/// `TitleThemeAudioTransport` so tests drive the model without audio output.
@MainActor
@Observable
final class TitleThemeMusicModel {
    /// What the title screen is showing, as the shell sees it.
    enum Destination: Equatable, Sendable {
        /// No title page is open (another destination is on screen).
        case none
        /// A title page's detail is on screen; `themes` is its theme set, if
        /// the item has one. A season or episode inherits its series' set,
        /// whose `ownerID` names the item that owns the theme.
        case title(itemID: String, themes: ThemeSongSet?)
        /// A title page is open but its detail has not landed yet (loading or
        /// re-reading): the same page's theme suspends, keeping its place.
        case loading(itemID: String)
    }

    var preferences: ThemeMusicPreferences = .off
    /// The server's theme-song capability for the acting profile. Read once
    /// when a theme is first wanted; nil until then.
    var capability: ThemeSongsCapability?
    var destination: Destination = .none
    /// The owner of the theme currently loaded or loading (nil when idle).
    var activeOwner: String?
    /// Whether the active theme is the converted (progressive) delivery.
    var isConverted = false
    /// Whether the loaded theme is paused while its page is covered or
    /// unresolved, holding its position for that same page.
    var isSuspended = false

    @ObservationIgnored let reading: (any ThemeSongReading)?
    @ObservationIgnored let scope: @MainActor () async -> ProfileScope?
    @ObservationIgnored let transport: any TitleThemeAudioTransport
    @ObservationIgnored let formats: [ThemeAudioFormat]
    @ObservationIgnored let fadeStepNanos: UInt64

    /// A capability the shell already read (the Settings page); nil reads it
    /// from the server the first time a theme is wanted.
    @ObservationIgnored var capabilityOverride: ThemeSongsCapability?
    /// Called when a capability read fails, so the shell can keep theme music
    /// off without retrying on every page.
    @ObservationIgnored var onCapabilityUnavailable: ((ThemeSongsCapability?) -> Void)?

    @ObservationIgnored private var playerCoversPage = false
    @ObservationIgnored var loadedOwner: String?
    @ObservationIgnored var loadedTheme: String?
    /// The page item the loaded theme belongs to (the title being shown), so
    /// an unresolved navigation only suspends when it is the same page.
    @ObservationIgnored var loadedPageItemID: String?
    /// The single retry budget for the current load; reset once playback
    /// makes progress.
    @ObservationIgnored var retriesUsed = 0
    @ObservationIgnored var generation = 0
    @ObservationIgnored var loadTask: Task<Void, Never>?
    @ObservationIgnored var fadeTask: Task<Void, Never>?
    /// Whether the transport is playing (not paused for a suspension).
    @ObservationIgnored var isPlaying = false

    init(
        reading: (any ThemeSongReading)?,
        scope: @escaping @MainActor () async -> ProfileScope?,
        transport: (any TitleThemeAudioTransport)? = nil,
        formats: [ThemeAudioFormat] = ThemeAudioFormats.accepted,
        fadeStep: UInt64 = 25_000_000
    ) {
        self.reading = reading
        self.scope = scope
        self.transport = transport ?? AVPlayerThemeAudioTransport()
        self.formats = formats
        self.fadeStepNanos = fadeStep
    }

    /// Adopts the acting profile's effective theme-music preferences.
    func setPreferences(_ next: ThemeMusicPreferences) {
        ThemeMusicLog.write("setPreferences enabled=\(next.enabled) loop=\(next.loop) (was \(preferences.enabled)/\(preferences.loop))")
        guard next != preferences else { return }
        preferences = next
        reconcile()
    }

    /// The title screen changed: a title opened, closed or re-read, or the
    /// viewer left for another destination.
    func setDestination(_ next: Destination) {
        let text: String
        switch next {
        case .none: text = "none"
        case .loading(let itemID): text = "loading(\(itemID))"
        case .title(let itemID, let themes):
            text = "title(\(itemID), owner=\(themes?.ownerID ?? "nil") songs=\(themes?.items.count ?? 0))"
        }
        let capabilityText = capability.map { "\($0.state.rawValue)/\($0.allowed)" } ?? "nil"
        ThemeMusicLog.write(
            "setDestination \(text) (prefs enabled=\(preferences.enabled) loop=\(preferences.loop) capability=\(capabilityText))"
        )
        guard next != destination else { return }
        destination = next
        reconcile()
    }

    /// Full playback covers the title page. Mini and hidden modes reveal it.
    func setPlayerCoversPage(_ covered: Bool) {
        guard playerCoversPage != covered else { return }
        playerCoversPage = covered
        reconcile()
    }

    /// Sign-out, profile change or a departing home session: stop at once and
    /// forget everything the previous session read.
    func reset() {
        preferences = .off
        capability = nil
        capabilityOverride = nil
        destination = .none
        retriesUsed = 0
        stopImmediately()
    }

    /// Applies the current state: starts, suspends, resumes, stops or loops.
    func reconcile() {
        guard preferences.enabled else {
            if hasActiveItem { ThemeMusicLog.write("reconcile: preferences disabled → stop") }
            stopImmediately()
            return
        }

        switch destination {
        case .none:
            stopImmediately()
        case .loading(let itemID):
            // An unresolved destination suspends the same page's theme,
            // keeping the loaded item (and its position) for the resume; a
            // different page has nothing to keep.
            if hasActiveItem, loadedPageItemID == itemID {
                suspend()
            } else {
                stopImmediately()
            }
        case .title(let itemID, let themes):
            reconcileTitle(itemID: itemID, themes: themes)
        }
    }

    /// Handles a resolved title destination: keeps the same theme playing or
    /// loads the theme named by the destination.
    func reconcileTitle(itemID: String, themes: ThemeSongSet?) {
        guard let themes, let song = themes.first, !themes.ownerID.isEmpty else {
            ThemeMusicLog.write("reconcile: title \(itemID) has no theme songs → stop")
            stopImmediately()
            return
        }
        if capability?.isUsable == false {
            ThemeMusicLog.write("reconcile: capability unusable → stop")
            stopImmediately()
            return
        }
        if loadedOwner == themes.ownerID, loadedTheme == song.id, loadedPageItemID == itemID {
            // Same theme: follow the loop preference live and resume the
            // suspended item where it paused.
            if playerCoversPage {
                suspend()
                return
            }
            transport.loop = preferences.loop && !isConverted
            if isSuspended {
                isSuspended = false
                resumeSuspended()
            }
            return
        }
        guard !playerCoversPage else {
            stopImmediately()
            return
        }
        ThemeMusicLog.write("reconcile: load owner=\(themes.ownerID) theme=\(song.id) page=\(itemID)")
        load(owner: themes.ownerID, theme: song.id, pageItemID: itemID)
    }

    /// Whether a theme item is loaded in the transport (playing or paused).
    var hasActiveItem: Bool {
        transport.isLoaded && loadedOwner != nil
    }
}
