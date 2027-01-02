//
//  WatchState.swift
//  Astrid
//

import Foundation

/// What `getWatchState` answers, reduced to what starting playback needs.
///
/// The full document carries artwork, markers, trickplay and per-track detail.
/// Playback only needs which file to ask the server to plan, so this decodes the
/// part it uses and ignores the rest: the contract grows additively and a client
/// must not fail because a field it does not read appeared.
nonisolated struct WatchState: Equatable, Sendable {
    /// The item's display identity, for the player's title bar.
    let contentID: String
    let isEpisode: Bool
    let title: String
    let seriesTitle: String
    /// The release year for a film (`WatchDetail.year`), when the server sends
    /// one. Absent for an episode or an un-announced title.
    let year: Int?
    /// The series this item belongs to, when it is an episode.
    let seriesID: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    /// Every playable file, in the server's preference order.
    private(set) var versions: [PlayableVersion]
    /// `playback_variants[].edition_key`: the editions, recommended first.
    var editionOrder: [String] = []
    var isAudiobook = false
    var audiobookTimeline: AudiobookTimeline?
    /// The wide backdrop the player shows while the media is being prepared.
    /// Self-authorising: a signed server route or a direct object-storage URL
    /// (`docs/images-api.md`), so it is shown by the image loader as issued.
    let backdropURL: URL?
    /// The poster, used instead of the backdrop when the server has none.
    let posterURL: URL?
    /// The acting profile's saved progress for the item, when the server has
    /// any (`user_data`). Absent without a profile or progress.
    let userData: WatchUserData?
    /// `effective_subtitle_language`: the subtitle language the profile's
    /// preferences resolve to for this item (profile, device, library and
    /// series scopes), as a BCP 47 tag; empty when the preference is None.
    /// The subtitle browser opens its language filter on this.
    let effectiveSubtitleLanguage: String?
    let hasSubtitleLanguagePreference: Bool
    let effectiveSubtitleFallbackLanguage: String?
    let effectiveSubtitleMode: String?
    let effectiveShowForcedSubtitles: Bool?
    let effectiveSubtitleSignature: WatchSubtitleSignature?

    /// The server found or corrected the marked stretches of one file.
    mutating func setMarkers(_ markers: [MarkerSpan], onFile fileID: Int) {
        for index in versions.indices where versions[index].fileID == fileID {
            versions[index].markers = markers
        }
    }

    /// The file the server would prefer, which is the first one it lists.
    var preferredVersion: PlayableVersion? { versions.first }

    /// Where the viewer last stopped, when the server holds a meaningful
    /// resume point: past the 30-second start grace and not within 5 seconds
    /// of the end (the same rule the official Apple client's detail pages
    /// use). Nil for a fresh item, one played to the end, or an unknown state.
    var savedResumePosition: Double? {
        if isAudiobook {
            return audiobookTimeline?.resumePoint(
                userData?.positionSeconds, played: userData?.isPlayed, inProgress: userData?.isInProgress)
        }
        // One part's length says nothing about a position in the whole title.
        let duration = userData?.durationSeconds
            ?? preferredVersion.flatMap { $0.isVideoPart ? nil : $0.durationSeconds }
        return PlaybackResumePoint.position(userData?.positionSeconds, duration: duration)
    }

    /// The artwork the player shows behind its spinner while the media is
    /// being prepared: the wide backdrop when there is one, else the poster.
    var playerBackdropURL: URL? { backdropURL ?? posterURL }

    /// The artwork the system Now Playing panel publishes: the poster when
    /// there is one, else the wide backdrop. Resolved by `PlaybackStarter`
    /// against the catalog detail when the watch document carries neither.
    var nowPlayingArtwork: PlaybackArtwork? {
        if let posterURL { return PlaybackArtwork(url: posterURL, kind: .poster) }
        if let backdropURL { return PlaybackArtwork(url: backdropURL, kind: .backdrop) }
        return nil
    }
}

/// The acting profile's progress for an item, from `getWatchState`'s
/// `user_data` (`WatchUserData`). The server owns these numbers: the client
/// reads them to offer a resume, never to decide the saved point itself.
nonisolated struct WatchUserData: Equatable, Sendable {
    /// Where the profile stopped, in source seconds, when it has a position.
    let positionSeconds: Double?
    /// The item's runtime as the server knows it, when it does.
    let durationSeconds: Double?
    /// Whether the profile has played the item to the end.
    let isPlayed: Bool
    let isInProgress: Bool?
    /// The file (version) last played, as the server names it.
    let lastFileID: String?
    /// The edition last played.
    let lastEditionKey: String?

    init(dictionary root: [String: Any]) {
        positionSeconds = (root["position_seconds"] as? NSNumber)?.doubleValue
        durationSeconds = (root["duration_seconds"] as? NSNumber)?.doubleValue
        isInProgress = root["is_in_progress"] as? Bool
        isPlayed = root["played"] as? Bool ?? false
        lastFileID = (root["last_file_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        lastEditionKey = (root["last_edition_key"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated struct PlayableVersion: Equatable, Sendable {
    /// `getWatchState` reports this as a string; `startPlayback` requires an
    /// integer. A value that is not a positive integer cannot be played, and is
    /// kept as `nil` rather than guessed.
    let fileID: Int?
    let rawFileID: String
    let resolution: String
    let codecVideo: String
    let codecAudio: String
    let container: String
    let durationSeconds: Double?
    /// A readable name for a version menu, such as "UHD · HEVC · DTS-HD".
    let label: String
    /// Every audio track the file carries, in the file's own order.
    ///
    /// The contract publishes no per-track index: a track's ordinal is its
    /// array position, which is also the zero-based `audio_track_index` a
    /// `track_change` replan addresses (§8).
    let audioTracks: [WatchAudioTrack]
    /// The zero-based index into `audioTracks` of the track playback will pick,
    /// when the server names one (`effective_audio_track_index`).
    let effectiveAudioTrackIndex: Int?
    /// The file's name and path, when the viewer may see them (curators get
    /// `file_name`/`file_path`; other viewers do not). Used only as the
    /// subtitle browser's fallback title for the search field.
    var fileName: String?
    var filePath: String?
    var subtitles: [TitleSubtitle] = []
    /// The file's intros, recaps, credits and previews, in order.
    var markers: [MarkerSpan] = []
    var chapters: [PlaybackChapter] = []
    /// `edition_key`: which cut of the title this is. Empty for the ordinary one.
    var editionKey = ""
    /// `edition_raw`: that cut's name, when it has one.
    var editionName = ""
    /// How many files the presentation is split over.
    var partCount = 1
    /// Which of those files this is, from 1.
    var partIndex: Int?
    /// `presentation_kind` and `presentation_group_key`: how the title is split,
    /// and which files belong together.
    var presentationKind = ""
    var presentationKey = ""
    var isHDR = false

    var isSingleFile: Bool { partCount <= 1 }
    var knownDuration: Double? { durationSeconds.flatMap { $0 > 0 ? $0 : nil } }
}

/// A stretch of a file that is not the programme itself.
nonisolated struct MarkerSpan: Hashable, Sendable {
    enum Kind: String, Sendable { case intro, recap, credits, preview }

    /// Nil for a kind this version does not know, which still is not programme.
    let kind: Kind?
    let start: Double
    let end: Double

    func contains(_ position: Double) -> Bool { start <= position && position < end }

    init?(dictionary: [String: Any], kind: String? = nil) {
        // `markers_updated` names the ends of a single range `start` and `end`.
        guard let start = ((dictionary["start_seconds"] ?? dictionary["start"]) as? NSNumber)?.doubleValue,
              let end = ((dictionary["end_seconds"] ?? dictionary["end"]) as? NSNumber)?.doubleValue,
              start.isFinite, end.isFinite, start >= 0, end > start else { return nil }
        self.kind = (dictionary["kind"] as? String ?? kind).flatMap(Kind.init)
        self.start = start
        self.end = end
    }

    /// The complete list, or one of each kind from a server without it.
    static func all(in version: [String: Any]) -> [MarkerSpan] {
        let found = (version["marker_segments"] as? [[String: Any]])?.compactMap { MarkerSpan(dictionary: $0) }
            ?? ["intro", "recap", "credits", "preview"].compactMap { kind in
                (version[kind] as? [String: Any]).flatMap { MarkerSpan(dictionary: $0, kind: kind) }
            }
        return found.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }
}

/// One audio track of a playable file, from `getWatchState`'s
/// `versions[].audio_tracks` (`WatchAudioTrack` in the contract).
nonisolated struct WatchAudioTrack: Codable, Equatable, Sendable {
    /// The track's codec as the scanner named it, e.g. "eac3".
    let codec: String?
    /// Track language from the file: BCP 47 / ISO 639-1, or "und".
    let language: String?
    /// The track's own title, when the container carries one.
    let title: String?
    /// The embedded title tag, when `title` is absent.
    let embeddedTitle: String?
    /// Whether the file flags this track as its default.
    let isDefault: Bool
    /// The channel count, when the scanner recorded it.
    let channels: Int?

    init(
        codec: String?, language: String?, title: String?, embeddedTitle: String?,
        isDefault: Bool, channels: Int?
    ) {
        self.codec = codec
        self.language = language
        self.title = title
        self.embeddedTitle = embeddedTitle
        self.isDefault = isDefault
        self.channels = channels
    }

    init(dictionary root: [String: Any]) {
        codec = (root["codec"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        language = (root["language"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        title = (root["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        embeddedTitle = (root["embedded_title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        isDefault = root["default"] as? Bool ?? false
        channels = (root["channels"] as? NSNumber)?.intValue
    }
}

nonisolated extension WatchState {
    /// Decodes the document, keeping only what playback uses.
    ///
    /// A version without a usable `file_id` is kept so the UI can say the file
    /// is unplayable, rather than silently offering nothing.
    /// - Parameter baseURL: the server origin, used to resolve a root-relative
    ///   signed artwork route (`/api/v2/artwork/...`) into an absolute URL. A
    ///   URL that is already absolute (an object-storage link) is kept as
    ///   issued.
    nonisolated init(data: Data, baseURL: URL? = nil) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WatchStateError.notAnObject
        }
        func string(_ key: String) -> String { root[key] as? String ?? "" }
        func integer(_ key: String) -> Int? { (root[key] as? NSNumber)?.intValue }
        func artwork(_ key: String) -> URL? {
            watchStateArtworkURL(root[key] as? String, baseURL: baseURL)
        }

        contentID = string("content_id")
        isEpisode = string("type") == "episode"
        isAudiobook = string("type") == "audiobook"
        title = string("title")
        seriesTitle = string("series_title")
        year = integer("year")
        seriesID = (root["series_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        seasonNumber = integer("season_number")
        episodeNumber = integer("episode_number")
        backdropURL = artwork("backdrop_url")
        posterURL = artwork("poster_url")
        userData = (root["user_data"] as? [String: Any]).map(WatchUserData.init(dictionary:))
        hasSubtitleLanguagePreference = root["effective_subtitle_language"] is String
        effectiveSubtitleLanguage = (root["effective_subtitle_language"] as? String)
            .flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        effectiveSubtitleFallbackLanguage = root["effective_subtitle_fallback_language"] as? String
        effectiveShowForcedSubtitles = root["effective_show_forced_subtitles"] as? Bool
        effectiveSubtitleMode = (root["effective_subtitle_mode"] as? String)
            .flatMap { $0.isEmpty ? nil : $0 }
        effectiveSubtitleSignature = (root["effective_subtitle_track_signature"] as? [String: Any])
            .flatMap(WatchSubtitleSignature.init)

        editionOrder = (root["playback_variants"] as? [[String: Any]] ?? []).map {
            ($0["edition_key"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let rawVersions = root["versions"] as? [[String: Any]] ?? []
        versions = rawVersions.enumerated().map { index, version in
            Self.version(version, titleSubtitles: index == 0 ? root["subtitles"] as? [[String: Any]] : nil)
        }
        if isAudiobook {
            audiobookTimeline = AudiobookTimeline(versions.map {
                .init(id: $0.fileID, duration: $0.durationSeconds, chapters: $0.chapters)
            })
        }
    }

    /// - Parameter titleSubtitles: the title's own list, which an older server
    ///   sends for its first file instead of each file's.
    private static func version(_ version: [String: Any], titleSubtitles: [[String: Any]]?) -> PlayableVersion {
        let rawID = version["file_id"] as? String ?? ""
        let resolution = version["resolution"] as? String ?? ""
        let video = version["codec_video"] as? String ?? ""
        let audio = version["codec_audio"] as? String ?? ""
        let parts = [VideoResolutionName.displayName(for: resolution), video.uppercased(), audio.uppercased()]
            .filter { !$0.isEmpty }
        let audioTracks = (version["audio_tracks"] as? [[String: Any]] ?? [])
            .map(WatchAudioTrack.init(dictionary:))
        return PlayableVersion(
            fileID: Int(rawID),
            rawFileID: rawID,
            resolution: resolution,
            codecVideo: video, codecAudio: audio,
            container: version["container"] as? String ?? "",
            durationSeconds: (version["duration_seconds"] as? NSNumber)?.doubleValue,
            label: parts.isEmpty ? "Original" : parts.joined(separator: " · "),
            audioTracks: audioTracks,
            effectiveAudioTrackIndex: (version["effective_audio_track_index"] as? NSNumber)?.intValue,
            fileName: (version["file_name"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            filePath: (version["file_path"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            subtitles: ((version["subtitle_tracks"] as? [[String: Any]])
                ?? titleSubtitles
                ?? []).compactMap(TitleSubtitle.init),
            markers: MarkerSpan.all(in: version),
            chapters: PlaybackChapter.all(in: version),
            editionKey: (version["edition_key"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            editionName: version["edition_raw"] as? String ?? "",
            partCount: (version["presentation_part_total"] as? NSNumber)?.intValue ?? 1,
            partIndex: (version["presentation_part_index"] as? NSNumber)?.intValue,
            presentationKind: version["presentation_kind"] as? String ?? "",
            presentationKey: version["presentation_group_key"] as? String ?? "",
            isHDR: version["hdr"] as? Bool ?? false)
    }

    /// The subtitle under the player's title: the episode, or the series.
    var subtitleLine: String? {
        guard let episodeNumber, let label = EpisodeGroupNaming.episodeLabel(
            group: EpisodeGroupNaming.label(number: seasonNumber), number: episodeNumber)
        else { return nil }
        return seriesTitle.isEmpty ? label : "\(seriesTitle) · \(label)"
    }
}

nonisolated enum WatchStateError: Error, Equatable {
    case notAnObject
}

/// `getWatchState`, over the same request rules as the rest of the app.
nonisolated protocol WatchReading: Sendable {
    func watchState(itemID: String, scope: ProfileScope) async throws -> WatchState
}

extension HomeClient: WatchReading {
    func watchState(itemID: String, scope: ProfileScope) async throws -> WatchState {
        let url = TitleRequestURL.watch(itemID: itemID, baseURL: scope.baseURL)
        do {
            let data = try await rawGet(url, scope: scope)
            return try WatchState(data: data, baseURL: scope.baseURL)
        } catch {
            // This read is the playback entry point, so a refusal names the item
            // and whether a profile was sent: a profile-gated 422 is the most
            // common reason a title will not start.
            PlaybackLog.watchStateFailed(
                itemID: itemID, scope: scope, error: error)
            throw error
        }
    }
}

private nonisolated func watchStateArtworkURL(_ value: String?, baseURL: URL?) -> URL? {
    guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines),
          !raw.isEmpty,
          let url = ArtworkURLResolver.safeReferenceURL(raw) else { return nil }
    guard url.scheme == nil, let baseURL else { return url }
    return URL(string: SiloRequestURL.make(
        path: raw.hasPrefix("/") ? raw : "/" + raw, baseURL: baseURL).absoluteString)
}
