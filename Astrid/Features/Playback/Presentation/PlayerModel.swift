//
//  PlayerModel.swift
//  Astrid
//

import Foundation
import Observation

/// What the player window shows and what the person can do to it.
///
/// Presentation state only. It holds no player, no transport and no recovery
/// policy: those live in `PlaybackCoordinator`. Every intent here is forwarded
/// and every value here came from a fact the coordinator produced
/// (PLAYBACK.md §4.1).
@MainActor
@Observable
final class PlayerModel {
    var stage: Stage = .connecting
    /// The plan being played, for titles, quality and subtitle menus.
    var plan: PlaybackPlan?
    /// Whether this playback is reading a completed local download rather than
    /// a Silo playback session. Offline playback hides server-only actions
    /// such as subtitle provider browsing.
    var isOfflinePlayback = false
    /// The TV channel this plays on, when it is not a title of its own.
    var channel: PlayerChannel?
    /// The viewer's current quality preference: `auto` or a rung label from
    /// the plan's menu. Kept separately from the plan's `active_quality` so
    /// Auto stays selected while the server names the rung it actually
    /// delivers (§10).
    var qualityPreference = "auto"
    /// Where the playhead is, in source time.
    var positionSeconds: Double = 0
    /// Whether the server behind this stream is known to be down.
    var isServerUnavailable = false
    /// The full runtime, when the server knows it.
    var durationSeconds: Double?
    /// Whether the viewer is watching, which decides whether recovery resumes.
    var isPlaying = false
    /// Whether the viewer wants playback to be running. Kept separate from the
    /// player's momentary state so a buffering or reconnect wait does not read
    /// as "the viewer paused", and so recovery resumes only when they meant it.
    var wantsToPlay = true
    /// Seconds of media buffered ahead of the playhead, when the engine knows.
    var bufferedAheadSeconds: Double?
    /// A message worth showing, such as a degradation warning.
    var notice: PlaybackNotice? {
        didSet { subtitleNoticeTask?.cancel() }
    }
    @ObservationIgnored private var subtitleNoticeTask: Task<Void, Never>?
    /// The most recent play/pause transition, driving the centred confirm
    /// flash. The player view flashes a brief glyph when this changes; the id
    /// makes every transition a fresh change.
    var playPauseFlash: PlayPauseFlash?
    /// Which player menu (subtitles or settings) is open, if any. The player
    /// draws it as an Astrid dialog over the picture rather than a native
    /// popover.
    var openMenu: PlayerMenu?
    /// The series' episodes, while an episode plays.
    var episodeSwitcher: EpisodeSwitcherModel?
    /// The source file's audible tracks, when the engine enumerated them.
    var audioOptions: [AudioTrackOption] = []
    /// The audio track the plan selects, for the audio menu.
    var selectedAudio: TrackIdentity?

    /// The subtitle track the player actually shows, which may differ from the
    /// plan's request when the server fell back (§8).
    var selectedSubtitle: SubtitleTrack?
    /// The text of the sidecar cue on screen, drawn by the overlay. Updated
    /// only when it changes, so a running playhead does not re-render the
    /// player on every tick.
    struct Caption: Equatable, Identifiable {
        let anchor: SubtitleCueAnchor
        let text: String
        var id: String { anchor.rawValue }
    }

    var captions: [Caption] = []
    var subtitleCueText: String?
    var pgsFrame: PGSTimeline.Frame?
    var pictureAspect: CGFloat {
        guard let width = plan?.effectiveRecipe?.width ?? plan?.source?.width,
              let height = plan?.effectiveRecipe?.height ?? plan?.source?.height,
              width > 0, height > 0 else { return 0 }
        return CGFloat(width) / CGFloat(height)
    }
    /// Where the current cue sits, when the document asks for a placement.
    var subtitleCueAnchor: SubtitleCueAnchor = .bottom
    /// Whether the selected subtitle is rendered by our overlay rather than
    /// AVPlayer's own legible output.
    var isOverlaySubtitleActive = false
    /// Whether a retry is possible after a failure that stopped playback.
    var canRetry = false
    /// Picture in Picture availability and state, for the controls.
    var isPictureInPicturePossible = false
    var isPictureInPictureActive = false
    /// Whether a picture has reached the screen for the current plan. Until it
    /// has, the player shows the title's artwork behind the status card instead
    /// of an empty black surface.
    var hasVideo = false
    /// The engine's measured startup progress (0...1), drawn inside the
    /// loading card while the first frame is being prepared.
    var startupFraction: Double?
    var localPlayback: LocalPlaybackSettings?
    @ObservationIgnored var onDialogueEnhancement: (Bool) -> Void = { _ in }
    @ObservationIgnored var onAudioDelaySteps: (Int) -> Void = { _ in }
    @ObservationIgnored var onPictureFit: (Bool) -> Void = { _ in }

    /// The player's own gain (0...1), under the system volume, and whether the
    /// viewer muted it. Remembered across launches by `PlayerVolumeStore`; the
    /// session applies the effective level to whichever engine is playing.
    var volume: Double = PlayerVolumeStore.defaultVolume
    var isMuted = false
    /// The playback speed. Remembered across launches by `PlayerSpeedStore`;
    /// the session applies it to whichever engine is playing.
    var speed: Double = PlayerSpeedStore.defaultSpeed
    var timeFormat: PlayerTimeFormat = .auto
    /// The acting profile's episode-spoiler settings for the playing-next card.
    var episodeSpoilers = EpisodeSpoilerSettings.off
    /// Configured skip intervals from the acting profile's effective settings.
    /// They drive the skip buttons and the arrow-key shortcuts.
    var skipBackSeconds = PlaybackSkipIntervals.defaultBackSeconds
    var skipForwardSeconds = PlaybackSkipIntervals.defaultForwardSeconds

    /// The previous and next episodes of the current season, resolved from
    /// Silo's authoritative season listing. Nil on a season boundary, for
    /// standalone media, or while the lookup is still in flight.
    var previousEpisode: EpisodeNavigationTarget?
    var nextEpisode: EpisodeNavigationTarget?
    /// An episode transition is being prepared. Both episode navigation
    /// controls stay disabled until it finishes or fails.
    var isChangingEpisode = false

    /// When the player chrome is on screen: revealed by pointer movement,
    /// kept while paused or interacting, faded after a quiet period.
    @ObservationIgnored let controls = PlayerControlsVisibility()

    /// The item's own title: what the page leads with.
    let title: String
    /// The episode line under it, when the item is an episode.
    let subtitle: String?
    /// The series an episode belongs to, when it has one.
    let seriesTitle: String?
    /// The series' title for the playing-next card, when the playing item is
    /// an episode: the card names the show above the next episode's title.
    let nowPlayingSeriesTitle: String?
    /// The release year for a film, when the server sends one (the now-playing
    /// block shows it under the film title).
    let year: Int?
    /// The catalogue ids the header can open: the item, and its series.
    let itemID: String
    let seriesID: String?
    /// The title's wide artwork, shown while the media is being prepared.
    let backdropURL: URL?
    /// The acting server for player artwork requests (backdrop, still).
    let artworkServer: ArtworkServerContext?

    /// What the controls ask the session to do. Set by the session, which owns
    /// the engine and the coordinator; the model only forwards (§4.1).
    @ObservationIgnored var onPlay: () -> Void = {}
    @ObservationIgnored var onPause: () -> Void = {}
    @ObservationIgnored var onSeek: (Double) -> Void = { _ in }
    /// A relative skip, already resolved to its source position.
    @ObservationIgnored var onSkip: (Double) -> Void = { _ in }
    /// Navigates to the previous/next episode of the current season.
    @ObservationIgnored var onPreviousEpisode: () -> Void = {}
    @ObservationIgnored var onNextEpisode: () -> Void = {}
    @ObservationIgnored var onSelectSubtitle: (SubtitleTrack?) -> Void = { _ in }
    @ObservationIgnored var onSelectQuality: (String) -> Void = { _ in }
    @ObservationIgnored var onSelectAudio: (TrackIdentity) -> Void = { _ in }
    @ObservationIgnored var onRetry: () -> Void = {}
    /// Stops playback and leaves the player entirely, as the stop control next
    /// to the skip buttons asks.
    @ObservationIgnored var onStop: () -> Void = {}
    var stillWatching = StillWatching()
    var skipper = MarkerSkipper()
    var chapters: [PlaybackChapter] = []
    var hasAutomaticContinuation = false
    var asksStillWatching: Bool {
        hasAutomaticContinuation && !isPlayingNextDismissed && stillWatching.requiresConfirmation
    }

    /// The item the player announces as playing next, once Silo's data has
    /// resolved one. `nil` until then (or when nothing follows).
    var playingNext: PlayingNextItem?
    /// Whether the announcement card is on screen right now.
    var showsPlayingNext = false
    var automaticEpisodeID: String? { hasAutomaticContinuation ? playingNext?.id : nil }
    /// The post-playback countdown is independent of the prompt lead time.
    static let countdownLength = 10
    var playingNextCountdownSeconds = 0
    /// Whether the viewer dismissed the card (or chose Play Now) for the item
    /// it announced. A dismissal holds for that item: the prompt window never
    /// raises the card again (the next playback has a fresh model).
    var isPlayingNextDismissed = false
    var isStartingNext = false

    @ObservationIgnored var onNoticeAction: () -> Void = {}
    @ObservationIgnored var onNoticeSecondaryAction: () -> Void = {}
    @ObservationIgnored var onTogglePictureInPicture: () -> Void = {}
    @ObservationIgnored var onRestoreQuality: () -> Void = {}
    @ObservationIgnored var onVolumeChange: (Double) -> Void = { _ in }
    @ObservationIgnored var onToggleMute: () -> Void = {}
    @ObservationIgnored var onSpeedChange: (Double) -> Void = { _ in }
    /// The item played to its end. The stage uses it to refresh pages and to
    /// continue with the next episode in the queue.
    @ObservationIgnored var onEnded: () -> Void = {}
    /// Plays the item the player is announcing as playing next, when the
    /// viewer asks for it from the card.
    @ObservationIgnored var onPlayNext: () -> Void = {}
    /// Changes the overlay subtitle delay for this playback (seconds).
    @ObservationIgnored var onSubtitleDelayChange: (Double) -> Void = { _ in }
    /// The current subtitle delay in seconds (0 = none).
    var subtitleDelaySeconds: Double = 0
    /// Whether the active subtitle is drawn by the overlay, which honours the
    /// delay. Native AVPlayer tracks do not.
    var isSubtitleDelaySupported = false

    /// The subtitle browser, while its dialog is open. Owned by the session
    /// alongside the model (`PlayerSession+SubtitleBrowse`).
    @ObservationIgnored var subtitleBrowser: SubtitleBrowseModel?
    /// Builds the subtitle browser for this playback; set by the session.
    @ObservationIgnored var subtitleBrowserFactory: ((PlayerModel) -> SubtitleBrowseModel?)?

    func attachSubtitleBrowser(_ browser: SubtitleBrowseModel?) {
        subtitleBrowser = browser
    }

    /// Opens the subtitle browser from the subtitles menu, without touching
    /// playback: the menu is replaced by the browse dialog. The dialog is
    /// built for the plan playing right now; a fresh one opens each time.
    func openSubtitleBrowser() {
        subtitleBrowser?.dismiss()
        let browser = subtitleBrowserFactory?(self)
        subtitleBrowser = browser
        openMenu = browser == nil ? nil : .browseSubtitles
        if browser != nil { controls.setMenuOpen(true) }
        browser?.prepare()
    }

    /// Closes the browse dialog; the subtitle menu is not reopened.
    func closeSubtitleBrowser() {
        if openMenu == .browseSubtitles {
            openMenu = nil
        }
        subtitleBrowser = nil
        controls.setMenuOpen(false)
        controls.reveal()
    }

    // MARK: - Intents

    func togglePlayback() {
        guard canTogglePlayback else { return }
        // The intent, not the momentary transport state, decides: while a
        // stream is buffering or reconnecting the button must still say
        // "Pause", because the viewer's intent is still to be playing.
        if wantsToPlay {
            onPause()
        } else {
            onPlay()
        }
    }

    /// Records a play/pause transition for the centred confirm flash.
    /// `isPause` is true for a pause (show the pause bars), false for a resume
    /// (show the play triangle).
    func flashPlayPause(isPause: Bool) {
        playPauseFlash = PlayPauseFlash(id: UUID(), isPause: isPause)
    }

    /// Moves the playhead. The value is source time, which is what every other
    /// number the window shows is in (§5).
    func seek(toSourcePosition position: Double) {
        onSeek(clampedToTitle(position))
    }

    func skip(by seconds: Double) {
        onSkip(clampedToTitle(positionSeconds + seconds))
    }

    private func clampedToTitle(_ position: Double) -> Double {
        // The lower bound always holds: a position before the media starts is
        // never valid. The upper bound only exists when the server said how
        // long the title is.
        let lower = max(0, position)
        // A channel can be paused and rewound, but never run ahead of what is on.
        return [scrubbableDuration, channel?.livePosition?()].compactMap { $0 }.reduce(lower, min)
    }

    /// Turns subtitles off, or chooses a track. Off is an explicit choice: the
    /// player must be told, or the system's caption preferences may turn one on.
    func select(subtitle: SubtitleTrack?) {
        onSelectSubtitle(subtitle)
    }

    func update(subtitleDelaySeconds seconds: Double, supportsDelay: Bool) {
        if subtitleDelaySeconds != seconds { subtitleDelaySeconds = seconds }
        if isSubtitleDelaySupported != supportsDelay { isSubtitleDelaySupported = supportsDelay }
    }

    func changeSubtitleDelay(by delta: Double) {
        onSubtitleDelayChange(subtitleDelaySeconds + delta)
    }

    func onSubtitleDelayReset() {
        onSubtitleDelayChange(0)
    }

    func select(quality label: String) {
        onSelectQuality(label)
    }

    /// Chooses the audio track the server's plan indexes. On a direct plan the
    /// selection is applied in place; a plan that carries one track has no
    /// menu entries to pick.
    func select(audio: TrackIdentity) {
        onSelectAudio(audio)
    }

    /// The audio menu entries: the source file's audible tracks as the engine
    /// found them, which is the only truthful source on a direct plan.
    var audioChoices: [AudioTrackOption] { audioOptions }

    func update(audioOptions: [AudioTrackOption]) {
        self.audioOptions = audioOptions
        if let selected = audioOptions.first(where: \.isSelected) {
            self.selectedAudio = TrackIdentity(id: selected.id, index: selected.index)
        }
    }

    /// A single play/pause transition, for the centred confirm flash.
    struct PlayPauseFlash: Equatable {
        let id: UUID
        /// `true` when the viewer paused (show the pause bars), `false` when
        /// they resumed (show the play triangle).
        let isPause: Bool
    }

    /// A duration the scrubber can trust, or `nil` when the server does not know.
    ///
    /// Never the player's own reported duration: on an HLS copy that is only
    /// what has been produced so far, and a scrubber built on it grows while the
    /// person watches (§5).
    var scrubbableDuration: Double? { durationSeconds }

    func update(stage: Stage) {
        self.stage = stage
    }

    func update(plan: PlaybackPlan) {
        self.plan = plan
        channel?.onPlan(plan)
        // Only the plan knows the true runtime, and only when the server does.
        self.durationSeconds = plan.sourceDurationSeconds
        self.selectedAudio = plan.selectedTracks.audio
        let subtitle = plan.subtitle.mode == .off
            ? nil
            : plan.subtitle.inventory.first(where: { $0.trackID == plan.subtitle.trackID })
        self.selectedSubtitle = subtitle
        // A new plan invalidates a warning that belonged to the last one.
        if let warning = plan.degradationWarnings.compactMap(PlaybackNotice.from).first {
            self.notice = warning
        } else if notice?.kind != .failure {
            self.notice = nil
        }
    }

    func update(qualityPreference: String) {
        self.qualityPreference = qualityPreference
    }

    func update(positionSeconds: Double) {
        self.positionSeconds = positionSeconds
    }

    func update(isPlaying: Bool) {
        self.isPlaying = isPlaying
    }

    func update(wantsToPlay: Bool) {
        self.wantsToPlay = wantsToPlay
    }

    func update(bufferedAheadSeconds: Double?) {
        self.bufferedAheadSeconds = bufferedAheadSeconds
    }

    func update(selectedSubtitle: SubtitleTrack?) {
        self.selectedSubtitle = selectedSubtitle
    }

    func update(selectedAudio: TrackIdentity?) {
        self.selectedAudio = selectedAudio
    }

    /// An incidental track change must never displace a playback failure or decision.
    func show(subtitleToast: SubtitleBrowseToast) {
        guard notice?.actionLabel == nil, notice?.secondaryActionLabel == nil,
              notice?.kind != .failure || notice?.isSubtitleFeedback == true else { return }
        let feedback = PlaybackNotice(kind: subtitleToast.kind.noticeKind, message: subtitleToast.message,
                                      isSubtitleFeedback: true)
        guard feedback != notice else { return }
        notice = feedback
        guard feedback.kind == .success, let duration = NotificationTone.success.durationMS else { return }
        subtitleNoticeTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(duration)) } catch { return }
            if self?.notice == feedback { self?.notice = nil }
        }
    }

    func update(cues: [SubtitleCue]) {
        let groups = Dictionary(grouping: cues, by: \.anchor)
        let next = [SubtitleCueAnchor.top, .middle, .bottom].compactMap { anchor -> Caption? in
            guard let group = groups[anchor] else { return nil }
            return Caption(anchor: anchor, text: group.flatMap(\.lines).joined(separator: "\n"))
        }
        if next != captions { captions = next }
        let text = next.isEmpty ? nil : next.map(\.text).joined(separator: "\n")
        if subtitleCueText != text { subtitleCueText = text }
        let anchor = next.first?.anchor ?? .bottom
        if subtitleCueAnchor != anchor { subtitleCueAnchor = anchor }
    }

    func update(subtitleCue: String?, anchor: SubtitleCueAnchor = .bottom) {
        let next = subtitleCue.map { [Caption(anchor: anchor, text: $0)] } ?? []
        if captions != next { captions = next }
        if subtitleCueText != subtitleCue { subtitleCueText = subtitleCue }
        if subtitleCueAnchor != anchor { subtitleCueAnchor = anchor }
    }

    func update(isOverlaySubtitleActive: Bool) {
        self.isOverlaySubtitleActive = isOverlaySubtitleActive
    }

    func update(canRetry: Bool) {
        self.canRetry = canRetry
    }

    func update(hasVideo: Bool) {
        if self.hasVideo != hasVideo { self.hasVideo = hasVideo }
    }

    /// Retries a playback that stopped and could not recover on its own.
    func retry() {
        onRetry()
    }

    /// Stops playback and exits the player entirely (the stop control in the
    /// transport row).
    func stopPlayback() {
        onStop()
    }

    /// Asks the server to clear the learned limit on this connection and plan
    /// Auto again (the notice's "Restore quality" action).
    func restoreQuality() {
        onRestoreQuality()
    }

    func togglePictureInPicture() {
        onTogglePictureInPicture()
    }

    func update(pictureInPicturePossible: Bool, active: Bool) {
        if isPictureInPicturePossible != pictureInPicturePossible {
            isPictureInPicturePossible = pictureInPicturePossible
        }
        if isPictureInPictureActive != active {
            isPictureInPictureActive = active
        }
    }

    func show(_ notice: PlaybackNotice?) {
        self.notice = notice
    }

    init(
        title: String,
        subtitle: String?,
        seriesTitle: String? = nil,
        nowPlayingSeriesTitle: String? = nil,
        year: Int? = nil,
        itemID: String = "",
        seriesID: String? = nil,
        backdropURL: URL? = nil,
        artworkServer: ArtworkServerContext? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.seriesTitle = seriesTitle
        self.nowPlayingSeriesTitle = nowPlayingSeriesTitle
        self.year = year
        self.itemID = itemID
        self.seriesID = seriesID
        self.backdropURL = backdropURL
        self.artworkServer = artworkServer
    }
}
