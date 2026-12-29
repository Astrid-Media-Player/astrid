//
//  PlaybackRequest.swift
//  Astrid
//

import AppKit
import AVFoundation
import Foundation
import Observation

/// Everything the presentation layer needs to open the player for one title.
nonisolated struct PlaybackRequest: Sendable {
    let startRequest: StartRequest
    /// Where the plan's relative media URLs resolve. The plan names the URL;
    /// this is only the origin (§4.2).
    let mediaBaseURL: URL
    let title: String
    let subtitle: String?
    /// The series an episode belongs to, and the ids the header links to.
    let seriesTitle: String?
    /// The profile scope the playback reads its data with (the playing-next
    /// lookup reuses the same profile's reads).
    let scope: ProfileScope
    /// The watch state the playback was prepared from: the subtitle browser's
    /// title, year, series and episode come from Silo's own metadata rather
    /// than filename parsing.
    let watch: WatchState
    /// The release year for a film, when `getWatchState` sends one.
    let year: Int?
    let itemID: String
    let seriesID: String?
    /// The episode's own numbering, when this playback is an episode: lets a
    /// series page know which episode the player returned from.
    let seasonNumber: Int?
    let episodeNumber: Int?
    /// The automatic-continuation queue chosen by `PlaybackResolver`, in
    /// canonical episode order with the playing item first. A film's queue is
    /// just its own id, so nothing follows it.
    let queue: [String]
    /// The title's wide backdrop (or poster fallback) from `getWatchState`,
    /// shown behind the spinner while the media is being prepared.
    let backdropURL: URL?
    /// The artwork the system Now Playing panel publishes for this playback.
    let artwork: PlaybackArtwork?
    /// The preferred version's selectable audio tracks, from `getWatchState`.
    ///
    /// A remux/transcode plan names only the selected track, so the session
    /// builds its audio menu from this list (and `effectiveAudioTrackIndex`)
    /// rather than from the plan.
    let audioTracks: [WatchAudioTrack]
    /// The zero-based index into `audioTracks` of the track playback will pick,
    /// when the server named one.
    let effectiveAudioTrackIndex: Int?
    /// The acting profile's preferred subtitle language
    /// (`playback.subtitle_language`), which the subtitle browser opens on.
    let preferredSubtitleLanguage: String?
    let initialSubtitlePreference: InitialSubtitlePreference?
    let subtitleAppearance: WebSubtitleAppearance
    let subtitleSyncSeconds: Double
    /// The acting profile's episode-spoiler settings, read once at start.
    var episodeSpoilers: EpisodeSpoilerSettings
    /// Whether the player should automatically advance to the next episode in
    /// the queue after this one finishes (`playback.auto_play_next`).
    let autoPlayNext: Bool
    /// The profile's Next Up and buffering-quality settings, read once at
    /// start from the effective settings document.
    let prompts: PlaybackPromptSettings
    /// The profile's configured video skip intervals, read once at start from
    /// the effective settings document.
    var skipIntervals: PlaybackSkipIntervals
    /// Whether intros and recaps are skipped, offered or left alone.
    var markerSkips = MarkerSkipSettings()
    let timeFormat: PlayerTimeFormat
    let transport: PlaybackTransport
    let installationID: String
    /// The server's advertised features at start, so optional diagnostics
    /// (`first_frame`, `plan_summary`) are sent only to a server that accepts
    /// them.
    let serverFeatures: Set<String>
    /// The measured probe behind `startRequest`, kept so a fresh attempt can
    /// rebuild the negotiation if the server's advertised features changed.
    let capabilityProbe: PlaybackCapabilityProbe?
    /// Captured with the capabilities so changing preferences affects the next session.
    var mixesOriginalToStereo = false
    var titleTracks: TitleTrackChoice?
    /// When the viewer asked for this, for start-up timing. Nil when it
    /// started by itself.
    var requestedAt: Double?
    var audiobookCredits: [String] = []

    /// Whether this plays what a TV channel has on air. Such a play never
    /// touches the title's resume point, remembered tracks or local download.
    var isBroadcast: Bool { startRequest.isBroadcast }

    /// The next episode to play automatically after `itemID` finishes, when
    /// the queue holds one.
    func nextInQueue() -> String? {
        guard let index = queue.firstIndex(of: itemID),
              queue.indices.contains(index + 1) else { return nil }
        return queue[index + 1]
    }

    /// What the player should do when this item reaches its end.
    ///
    /// Auto-continuation is skipped when the viewer dismissed the playing-next
    /// card (they chose to stop here), when the profile turned
    /// `playback.auto_play_next` off, or when no episode follows
    /// this item — in every one of those cases the player leaves and the
    /// shell returns to the item's title screen.
    func endOfMediaAction(playingNextDismissed: Bool, resolvedEpisode: String? = nil) -> EndOfMediaAction {
        EndOfMediaAction.decide(
            itemID: itemID, queue: queue, autoPlayNext: autoPlayNext,
            prompts: prompts, playingNextDismissed: playingNextDismissed, resolvedEpisode: resolvedEpisode)
    }
}

/// The profile's video skip intervals, read from the effective settings
/// document (`player.video_skip_back_seconds` and
/// `player.video_skip_forward_seconds`).
///
/// The manifest defaults are 10 seconds back and 30 seconds forward. A value
/// the server sends replaces the default; a non-positive or non-finite value
/// falls back to the default rather than making a skip control inert.
nonisolated struct PlaybackSkipIntervals: Equatable, Sendable {
    static let defaultBackSeconds: Double = 10
    static let defaultForwardSeconds: Double = 30

    let backSeconds: Double
    let forwardSeconds: Double

    static let standard = PlaybackSkipIntervals(
        backSeconds: defaultBackSeconds,
        forwardSeconds: defaultForwardSeconds)

    init(backSeconds: Double = defaultBackSeconds, forwardSeconds: Double = defaultForwardSeconds) {
        self.backSeconds = Self.valid(backSeconds, fallback: Self.defaultBackSeconds)
        self.forwardSeconds = Self.valid(forwardSeconds, fallback: Self.defaultForwardSeconds)
    }

    /// Resolves raw setting values, tolerating an older server that does not
    /// publish the keys.
    static func resolved(backSeconds: Double?, forwardSeconds: Double?) -> PlaybackSkipIntervals {
        PlaybackSkipIntervals(
            backSeconds: backSeconds ?? defaultBackSeconds,
            forwardSeconds: forwardSeconds ?? defaultForwardSeconds)
    }

    private static func valid(_ value: Double, fallback: Double) -> Double {
        guard value.isFinite, value > 0 else { return fallback }
        return value
    }
}

/// One artwork reference for the system Now Playing panel.
nonisolated struct PlaybackArtwork: Equatable, Sendable {
    let url: URL
    let kind: ArtworkKind
}

/// What follows an item playing to its end.
nonisolated enum EndOfMediaAction: Equatable, Sendable {
    /// Continue automatically with the next item, carrying the rest of the
    /// continuation queue.
    case playNext(String, remainingQueue: [String])
    /// Nothing follows: leave the player and show the finished item's page.
    case returnToTitle(itemID: String)

    /// Decides what follows the end of `itemID`:
    ///
    /// - auto-continuation needs `playback.next_up_enabled`,
    ///   `playback.auto_play_next`, the viewer not having dismissed the card
    ///   and a queued or resolved successor;
    /// - `playback.next_up_enabled` false turns the Next Up card, countdown
    ///   and automatic advance off together, regardless of
    ///   `playback.auto_play_next` (settings-api.md §Next Up);
    /// - when nothing continues, the player leaves and the item's page opens.
    static func decide(
        itemID: String,
        queue: [String],
        autoPlayNext: Bool,
        prompts: PlaybackPromptSettings,
        playingNextDismissed: Bool,
        resolvedEpisode: String? = nil
    ) -> EndOfMediaAction {
        guard prompts.nextUpEnabled, autoPlayNext, !playingNextDismissed else {
            return .returnToTitle(itemID: itemID)
        }
        if let index = queue.firstIndex(of: itemID), queue.indices.contains(index + 1) {
            return .playNext(queue[index + 1], remainingQueue: Array(queue.dropFirst(index + 1)))
        }
        // A direct episode start can have a one-item queue. Only a verified
        // series successor can extend it, never an unrelated progress entry.
        guard let resolvedEpisode, resolvedEpisode != itemID else { return .returnToTitle(itemID: itemID) }
        return .playNext(resolvedEpisode, remainingQueue: [resolvedEpisode])
    }
}

/// The profile's playback settings that shape the player's prompts, read from
/// the effective settings document (`getSettingsEffective`) once at start.
///
/// Every field is the server's own documented setting (settings-api.md §Next
/// Up; the `playback.*` entries in the settings manifest):
///
/// - `playback.next_up_enabled` (boolean, default true) — the Next Up card
///   near the end of an episode; false turns the card, countdown and automatic
///   advance off together.
/// - `playback.next_up_prompt_seconds` (integer 0–120, default 30) — how many
///   seconds before the end of the file the card opens; 0 ("At end") opens it
///   only when playback ends.
/// - `playback.buffering_quality_mode` (enum `never`/`ask`/`always`, default
///   `always`) — what happens on Auto when playback keeps buffering.
nonisolated struct PlaybackPromptSettings: Equatable, Sendable {
    enum BufferingQualityMode: String, Equatable, Sendable {
        case never
        case ask
        case always
    }

    let nextUpEnabled: Bool
    /// Seconds before the end of the file at which the Next Up card opens.
    let nextUpPromptSeconds: Double
    let bufferingQualityMode: BufferingQualityMode

    static let defaultNextUpPromptSeconds: Double = 30
    static let maximumNextUpPromptSeconds: Double = 120

    static let standard = PlaybackPromptSettings(
        nextUpEnabled: true,
        nextUpPromptSeconds: defaultNextUpPromptSeconds,
        bufferingQualityMode: .always)

    init(
        nextUpEnabled: Bool = true,
        nextUpPromptSeconds: Double = defaultNextUpPromptSeconds,
        bufferingQualityMode: BufferingQualityMode = .always
    ) {
        self.nextUpEnabled = nextUpEnabled
        self.nextUpPromptSeconds = nextUpPromptSeconds
        self.bufferingQualityMode = bufferingQualityMode
    }

    var withoutNextUp: PlaybackPromptSettings {
        PlaybackPromptSettings(
            nextUpEnabled: false, nextUpPromptSeconds: nextUpPromptSeconds,
            bufferingQualityMode: bufferingQualityMode)
    }
}
