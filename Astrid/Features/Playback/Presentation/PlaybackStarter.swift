//
//  PlaybackStarter.swift
//  Astrid
//

import AppKit
import Foundation
import SwiftData

/// Turns a title into a playback attempt.
///
/// The one place that answers "which file plays when Play is pressed". It reads
/// `getWatchState`, picks the file the server prefers, negotiates capabilities,
/// and builds the start request. Kept out of the view so the choice of file and
/// the negotiation can be tested without a window.
nonisolated struct PlaybackStarter: Sendable {
    let client: any PlaybackStarting

    /// Everything a start needs, or a reason there is none.
    ///
    /// - Parameters:
    ///   - watch: the watch state already read for this Play press (so the
    ///     resume prompt and the start resolve from the same server answer);
    ///     read here when nil.
    ///   - startPosition: the position the server must plan from. `nil` (a
    ///     fresh item, or one with no meaningful saved point) omits
    ///     `start_position` so the server resolves the profile's saved resume
    ///     point; `0` starts over; a value resumes exactly there.
    ///   - positionFileID: the file `startPosition` is inside, when it is not a
    ///     position in the whole title.
    ///   - queue: the automatic-continuation queue chosen by
    ///     `PlaybackResolver`, in canonical episode order with `itemID` first.
    ///     Defaults to just `itemID`, so nothing plays after a film.
    ///   - broadcast: what a TV channel has on air. The start joins it where
    ///     the channel is, and leaves no trace in the profile's watch history.
    func prepare(
        itemID: String,
        scope: ProfileScope,
        attemptID: String,
        capabilitiesProbe: PlaybackCapabilityProbe? = nil,
        watch prefetchedWatch: WatchState? = nil,
        startPosition: Double? = nil,
        positionFileID: Int? = nil,
        queue: [String]? = nil,
        tracks: TitleTrackChoice? = nil,
        container: ModelContainer? = nil,
        broadcast: Broadcast? = nil
    ) async throws -> PlaybackRequest {
        PlaybackLog.prepareStarted(itemID: itemID, server: scope.baseURL)
        let watch: WatchState
        if let prefetchedWatch {
            watch = prefetchedWatch
        } else {
            watch = try await client.watchState(itemID: itemID, scope: scope)
        }
        PlaybackLog.watchState(watch)
        let server = try await client.capabilities(scope: scope)
        try Self.validate(server)
        let probe: PlaybackCapabilityProbe
        if let capabilitiesProbe {
            probe = capabilitiesProbe
        } else {
            probe = await Self.defaultProbe()
        }
        // One device-aware read for the choice of version, planning, subtitle
        // rendering and continuation.
        let effective = try await Self.effectiveSettings(client, scope: scope)
        let chosen = Self.chosenVersion(in: watch, broadcast: broadcast, tracks: tracks, quality: effective.preferredQuality)
        let pinsFile = (watch.isAudiobook || (tracks?.pinsFile == true && tracks?.fileID == chosen?.fileID)) && server.has(.fixedMediaFile)
        let (version, position) = try Self.opening(
            chosen, of: watch, at: startPosition, in: positionFileID, placesParts: broadcast == nil && server.has(.multipartItemTimeline))
        guard let fileID = version.fileID else {
            // The server named a file Astrid cannot address: an identifier that
            // is not a positive integer cannot be sent as a start's `file_id`.
            throw PlaybackStartError.unaddressableFile(version.rawFileID)
        }
        let artwork: PlaybackArtwork?
        if let watchArtwork = watch.nowPlayingArtwork {
            artwork = watchArtwork
        } else {
            artwork = await client.nowPlayingArtworkFallback(itemID: itemID, scope: scope)
        }

        let transport = PlaybackAPIClient(
            baseURL: scope.baseURL,
            profileID: scope.profileID,
            accessToken: scope.accessToken,
            profileToken: scope.profileToken)

        // The connection check: read what the server holds for this device
        // and connection and, when nothing current proves the link, run the
        // quick speed test before the start so Auto can plan from a reading
        // instead of guessing. A failed check leaves the start to the server.
        let connection = await PlaybackConnectionProbe.resolve(transport: transport, server: server)
        let scopedProbe = probe.forVersions(watch.versions)
        let choice = watch.trackChoice(tracks, on: fileID)
        var audio = choice?.audioSelection(in: version)
        if audio == nil, broadcast == nil, let container {
            audio = await MainActor.run {
                EpisodeAudioStore(container: container, scope: scope, watch: watch)?.load(version)
                    .map { TrackSelection(id: nil, index: $0) }
            }
        }
        let startRequest = Self.startRequest(start: StartFacts(
            fileID: fileID, scope: scope, attemptID: attemptID, probe: scopedProbe,
            server: server, estimateKbps: connection.estimateKbps,
            // The channel moved on while the reads above were answered.
            startPositionSeconds: broadcast?.startPosition(in: version, of: watch) ?? position,
            qualityPreference: watch.isAudiobook ? "original" : effective.preferredQuality, audio: audio, broadcast: broadcast?.selection,
            pinsFile: pinsFile, clientTimeline: watch.isAudiobook && watch.versions.count > 1))
        var request = Self.playbackRequest(
            start: PlaybackFacts(
                startRequest: startRequest, transport: transport, server: server,
                scope: scope, watch: watch, version: version, itemID: itemID, queue: queue,
                artwork: artwork,
                effective: effective, mixesOriginalToStereo: scopedProbe.mixesOriginalToStereo,
                capabilityProbe: scopedProbe))
        request.titleTracks = choice
        return request
    }

    private static func validate(_ server: PlaybackCapabilities) throws {
        guard server.state != "not_configured" else {
            throw PlaybackStartError.notConfigured
        }
        guard server.isAvailable else {
            throw PlaybackStartError.unavailable
        }
        guard !server.installationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PlaybackStartError.missingInstallationID
        }
        guard server.supportsProtocolV3 else {
            throw PlaybackStartError.protocolUnsupported
        }
    }

    /// What the channel has on, the file the viewer was shown, or Silo's own
    /// recommendation.
    private static func chosenVersion(
        in watch: WatchState, broadcast: Broadcast?, tracks: TitleTrackChoice?, quality: String?
    ) -> PlayableVersion? {
        if let broadcast { return broadcast.version(in: watch, quality: quality) }
        return tracks.flatMap { watch.version($0.fileID) } ?? watch.recommendedVersion(quality: quality)
    }

    /// The file a start names and the position it sends, when Silo places the
    /// parts of a split title. The saved point is left to Silo: only a start over
    /// and a position inside a known part are sent.
    private static func opening(
        _ chosen: PlayableVersion?, of watch: WatchState, at position: Double?, in positionFileID: Int?, placesParts: Bool
    ) throws -> (PlayableVersion, Double?) {
        if watch.isAudiobook { return try watch.bookOpening(position: position, fileID: positionFileID) }
        guard let chosen else { throw PlaybackStartError.noVersions }
        guard placesParts, watch.hasVideoParts else { return (chosen, position) }
        if let positionFileID {
            if let file = watch.version(positionFileID) { return (file, position) }
            // The next part is gone. Starting over would replay the first one.
            guard position != 0 else { throw PlaybackStartError.noVersions }
        }
        guard chosen.isVideoPart else { return (chosen, position) }
        return (watch.firstPart(of: chosen), position == 0 ? 0 : nil)
    }

    private static func effectiveSettings(
        _ client: any PlaybackStarting, scope: ProfileScope
    ) async throws -> EffectiveSettings {
        let effective = try await client.effectiveSettings(scope)
        OfflinePlaybackPreferencesStore().record(
            effective: effective, serverURL: scope.baseURL.absoluteString,
            profileID: scope.profileID)
        return effective
    }

    /// Measured here when the caller did not supply one, so a test can drive
    /// the negotiation without a device. The start is made for the display the
    /// player will be on (the main window's screen), so the output it
    /// negotiates matches the one a later display change re-measures.
    private static func defaultProbe() async -> PlaybackCapabilityProbe {
        await MainActor.run { PlaybackCapabilityProbe.forThisMac(screen: NSScreen.main) }
    }

    /// Everything the start body depends on, so the builders stay readable.
    private struct StartFacts {
        let fileID: Int
        let scope: ProfileScope
        let attemptID: String
        let probe: PlaybackCapabilityProbe
        let server: PlaybackCapabilities
        let estimateKbps: Int?
        let startPositionSeconds: Double?
        let qualityPreference: String?
        let audio: TrackSelection?
        /// How a channel's version was chosen; nil for a library play.
        let broadcast: Broadcast.Selection?
        let pinsFile: Bool
        let clientTimeline: Bool
    }

    private struct PlaybackFacts {
        let startRequest: StartRequest
        let transport: PlaybackTransport
        let server: PlaybackCapabilities
        let scope: ProfileScope
        let watch: WatchState
        let version: PlayableVersion
        let itemID: String
        let queue: [String]?
        let artwork: PlaybackArtwork?
        let effective: EffectiveSettings
        let mixesOriginalToStereo: Bool
        let capabilityProbe: PlaybackCapabilityProbe
    }

    private static func startRequest(start facts: StartFacts) -> StartRequest {
        let features = facts.probe.clientFeatures(server: facts.server)
        let buffering = features.contains("buffering_quality_v1")
        return StartRequest(
            installationID: facts.server.installationID,
            fileID: facts.fileID,
            profileID: facts.scope.profileID,
            playbackAttemptID: facts.attemptID,
            clientFeatures: features,
            qualityPreference: facts.qualityPreference,
            subtitleFidelityPreference: .preserve,
            // Omitted when nil: the server resolves the profile's saved resume
            // point (§2.2). A plan's explicit start position is always sent:
            // `0` starts over, anything else resumes there.
            startPositionSeconds: facts.startPositionSeconds,
            progressPersistence: facts.broadcast == nil && !facts.clientTimeline ? .server : .client,
            audioTrack: facts.audio,
            subtitleTrack: nil,
            metered: nil,
            // Only when the feature was negotiated: a probe result is a
            // `probe` reading, never a guess.
            bandwidthEstimateKbps: buffering ? facts.estimateKbps : nil,
            bandwidthEstimateSource: buffering && facts.estimateKbps != nil ? .probe : nil,
            capabilities: facts.probe.capabilities(server: facts.server),
            playbackContext: facts.probe.context(server: facts.server),
            isBroadcast: facts.broadcast != nil,
            allowsAlternateVersions: facts.broadcast != .pinned && !facts.pinsFile)
    }

    private static func playbackRequest(start facts: PlaybackFacts) -> PlaybackRequest {
        let continuation = facts.queue.flatMap { $0.first == facts.itemID ? $0 : nil } ?? [facts.itemID]
        return PlaybackRequest(
            startRequest: facts.startRequest,
            mediaBaseURL: facts.scope.baseURL,
            title: facts.watch.title,
            subtitle: facts.watch.subtitleLine,
            seriesTitle: facts.watch.seriesTitle.isEmpty ? nil : facts.watch.seriesTitle,
            scope: facts.scope,
            watch: facts.watch,
            year: facts.watch.year,
            itemID: facts.itemID,
            seriesID: facts.watch.seriesID,
            seasonNumber: facts.watch.seasonNumber,
            episodeNumber: facts.watch.episodeNumber,
            queue: continuation,
            backdropURL: facts.watch.playerBackdropURL,
            artwork: facts.artwork,
            audioTracks: facts.version.audioTracks,
            effectiveAudioTrackIndex: facts.version.effectiveAudioTrackIndex,
            preferredSubtitleLanguage: facts.watch.subtitleLanguage(fallback: facts.effective),
            initialSubtitlePreference: InitialSubtitlePreference(watch: facts.watch, settings: facts.effective),
            subtitleAppearance: facts.effective.subtitleAppearance,
            subtitleSyncSeconds: facts.effective.subtitleSyncSeconds,
            episodeSpoilers: facts.effective.episodeSpoilers,
            // The schedule decides what follows on a channel, not the series.
            autoPlayNext: facts.effective.autoPlayNext && !facts.startRequest.isBroadcast,
            prompts: facts.startRequest.isBroadcast
                ? facts.effective.playbackPrompts.withoutNextUp : facts.effective.playbackPrompts,
            skipIntervals: facts.watch.isAudiobook ? facts.effective.audiobookSkipIntervals : facts.effective.videoSkipIntervals,
            markerSkips: facts.effective.markerSkips,
            timeFormat: facts.effective.playerTimeFormat,
            transport: facts.transport,
            installationID: facts.server.installationID,
            serverFeatures: facts.server.features,
            capabilityProbe: facts.capabilityProbe,
            mixesOriginalToStereo: facts.mixesOriginalToStereo)
    }
}

/// What starting playback needs from the network.
nonisolated protocol PlaybackStarting: Sendable {
    func watchState(itemID: String, scope: ProfileScope) async throws -> WatchState
    func capabilities(scope: ProfileScope) async throws -> PlaybackCapabilities
    /// The acting profile and device's effective playback and display settings.
    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings
    /// The catalog detail's artwork when `getWatchState` carried none.
    func nowPlayingArtworkFallback(itemID: String, scope: ProfileScope) async -> PlaybackArtwork?
}

extension PlaybackStarting {
    func nowPlayingArtworkFallback(itemID: String, scope: ProfileScope) async -> PlaybackArtwork? {
        nil
    }
}

extension HomeClient: PlaybackStarting {
    func capabilities(scope: ProfileScope) async throws -> PlaybackCapabilities {
        let data = try await rawGet(
            SiloRequestURL.make(path: "/api/v2/playback/capabilities", baseURL: scope.baseURL),
            scope: scope)
        return try PlaybackContractDecoder.decodeCapabilities(data)
    }

    func nowPlayingArtworkFallback(itemID: String, scope: ProfileScope) async -> PlaybackArtwork? {
        guard let detail = try? await get(
            TitleRequestURL.item(itemID: itemID, baseURL: scope.baseURL),
            scope: scope, decoding: TitleDetail.self) else {
            return nil
        }
        if let poster = Self.resolvedArtwork(detail.posterURL, against: scope.baseURL) {
            return PlaybackArtwork(url: poster, kind: .poster)
        }
        if let backdrop = Self.resolvedArtwork(detail.backdropURL, against: scope.baseURL) {
            return PlaybackArtwork(url: backdrop, kind: .backdrop)
        }
        return nil
    }

    private static func resolvedArtwork(_ url: URL?, against baseURL: URL) -> URL? {
        guard let url else { return nil }
        switch ArtworkURLResolver.resolve(url, against: baseURL) {
        case .success(let resolved): return resolved.url
        case .failure: return nil
        }
    }
}

nonisolated enum PlaybackStartError: Error, Equatable {
    /// A series was asked to play. A series has no file of its own, and
    /// `getWatchState` refuses it with a `422 validation_failed`; the caller
    /// must name one of its episodes instead.
    case seriesIsNotPlayable
    /// The item has no file the profile may play.
    case noVersions
    /// The server named a file whose identifier cannot be sent to a start.
    case unaddressableFile(String)
    case notConfigured
    case unavailable
    case missingInstallationID
    /// The server does not speak the playback contract Astrid implements.
    case protocolUnsupported

    /// What to tell someone, in their terms rather than the API's.
    var message: String {
        switch self {
        case .seriesIsNotPlayable:
            L10n.string("Choose an episode to play.")
        case .noVersions:
            L10n.string("There is no playable file for this title.")
        case .unaddressableFile:
            L10n.string("This title's file cannot be played from Astrid.")
        case .notConfigured:
            L10n.string("Playback is not configured on this server.")
        case .unavailable:
            L10n.string("Playback is unavailable for this account on this server.")
        case .missingInstallationID:
            L10n.string("Your server didn't send what Astrid needs to play this. Try again.")
        case .protocolUnsupported:
            L10n.string("This server is too old to play titles in Astrid. Update Silo on the server.")
        }
    }
}

/// The playback-relevant settings of the acting profile, read from the
/// effective settings document at start time.
nonisolated extension EffectiveSettings {
    /// The effective `playback.preferred_quality` (`auto`, `480p`, …, `original`),
    /// or nil when unset or `auto` (the start body sends `auto` for nil).
    var preferredQuality: String? {
        guard let value = items.first(where: { $0.key == "playback.preferred_quality" })?.value?.stringValue,
              !value.isEmpty, value != "auto" else { return nil }
        return value
    }

    /// The effective `playback.subtitle_language` value (the profile's
    /// preferred subtitle language), when set. The subtitle browser starts
    /// its language on this, or English when the profile has none (the same
    /// default the official Silo clients use).
    var preferredSubtitleLanguage: String? {
        guard let value = items.first(where: { $0.key == "playback.subtitle_language" })?.value?.stringValue,
              !value.isEmpty else { return nil }
        return value
    }

    /// The effective `playback.auto_play_next` value, defaulting to `true` when
    /// unset (the server's own default).
    var autoPlayNext: Bool {
        items.first(where: { $0.key == "playback.auto_play_next" })?.value?.boolValue() ?? true
    }

    /// The profile's Next Up and buffering-quality settings, read from the
    /// effective settings document with the manifest's own defaults when a key
    /// is absent (an older server, or an unset value).
    var playbackPrompts: PlaybackPromptSettings {
        let nextUpEnabled = items.first(where: { $0.key == "playback.next_up_enabled" })?
            .value?.boolValue() ?? true
        let promptSeconds = items.first(where: { $0.key == "playback.next_up_prompt_seconds" })?
            .value?.numberValue()
        let clampedSeconds: Double = {
            guard let promptSeconds, promptSeconds.isFinite else {
                return PlaybackPromptSettings.defaultNextUpPromptSeconds
            }
            return min(max(promptSeconds, 0), PlaybackPromptSettings.maximumNextUpPromptSeconds)
        }()
        let modeRaw = items.first(where: { $0.key == "playback.buffering_quality_mode" })?
            .value?.stringValue
        return PlaybackPromptSettings(
            nextUpEnabled: nextUpEnabled,
            nextUpPromptSeconds: clampedSeconds,
            bufferingQualityMode: modeRaw.flatMap(PlaybackPromptSettings.BufferingQualityMode.init(rawValue:))
                ?? .always)
    }

    /// The profile's configured video skip intervals (`player.video_skip_back_seconds`
    /// and `player.video_skip_forward_seconds`), with the manifest defaults when
    /// the server does not send a usable value.
    var audiobookSkipIntervals: PlaybackSkipIntervals {
        PlaybackSkipIntervals.resolved(
            backSeconds: items.first { $0.key == "player.audiobook_skip_back_seconds" }?.value?.numberValue() ?? 15,
            forwardSeconds: items.first { $0.key == "player.audiobook_skip_forward_seconds" }?.value?.numberValue() ?? 30)
    }

    var videoSkipIntervals: PlaybackSkipIntervals {
        PlaybackSkipIntervals.resolved(
            backSeconds: items.first(where: { $0.key == "player.video_skip_back_seconds" })?
                .value?.numberValue(),
            forwardSeconds: items.first(where: { $0.key == "player.video_skip_forward_seconds" })?
                .value?.numberValue())
    }
}

nonisolated extension WebJSON {
    /// A JSON number read as a `Double` for numeric settings (`integer` and
    /// `number` schemas both arrive as JSON numbers).
    func numberValue() -> Double? {
        if case .number(let value) = self { return value }
        return nil
    }
}
