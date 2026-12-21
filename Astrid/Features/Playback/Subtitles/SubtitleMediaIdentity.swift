//
//  SubtitleMediaIdentity.swift
//  Astrid
//

import Foundation

/// What the subtitle browser knows about the media it is searching for.
///
/// The Silo search itself keys on the playing `media_file_id` — the server
/// derives the provider query (title, year, season, episode, file hash) from
/// the file, so Astrid never sends filenames or paths to the server. This
/// value exists for the dialog's search field (prefilled from the playing
/// item's metadata, falling back to a parsed filename) and to record which
/// media the results belong to.
nonisolated struct SubtitleMediaIdentity: Equatable, Sendable {
    /// The Silo media file id, sent as `media_file_id` (an opaque string).
    let mediaFileID: String
    /// The clean, human-readable title shown in the search field.
    let title: String
    /// The release year, when known.
    let year: Int?
    /// The series a television episode belongs to, when the item is an episode.
    let seriesTitle: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    /// The playing file's release tokens (resolution, source, codec, edition),
    /// extracted from the filename when the viewer may see it. Used only to
    /// rank search results ("exact release" first); never sent to the server.
    let releaseTokens: Set<String>
    /// The playing file's edition marker ("extended", "imax", ...), when one
    /// was recognised in the filename.
    let edition: String?
    /// The container the plan is playing (from the stream, e.g. "mkv"), used
    /// to judge whether a subtitle format is a native match.
    let container: String?
    /// The playing file's path (or name), when the server shows it to this
    /// viewer. The search field shows its last component — the file name
    /// alone, the `filepath.Base(meta.FilePath)` Silo's search sends to the
    /// provider — never the directory path.
    let filePath: String?

    init(
        mediaFileID: String,
        title: String,
        year: Int?,
        seriesTitle: String?,
        seasonNumber: Int?,
        episodeNumber: Int?,
        releaseTokens: Set<String> = [],
        edition: String? = nil,
        container: String? = nil,
        filePath: String? = nil
    ) {
        self.mediaFileID = mediaFileID
        self.title = title
        self.year = year
        self.seriesTitle = seriesTitle
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.releaseTokens = releaseTokens
        self.edition = edition
        self.container = container
        self.filePath = filePath
    }

    /// The identity of a film or episode from Silo's own metadata (the watch
    /// state), which is more accurate than filename parsing. A film's title
    /// is its own; an episode is identified by its series, season and episode.
    /// `fallbackPath` (the playing file's path or name, when visible to this
    /// viewer) adds the release tokens used for match ranking.
    static func from(
        watch: WatchState,
        mediaFileID: String,
        fallbackPath: String? = nil,
        container: String? = nil,
        episodeTitle: String? = nil
    ) -> SubtitleMediaIdentity {
        var year = watch.year
        var title = watch.title
        if watch.seasonNumber != nil, watch.episodeNumber != nil || !watch.seriesTitle.isEmpty {
            let series = watch.seriesTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !series.isEmpty { title = series }
        }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let fallbackPath {
            let parsed = SubtitleTitleParser.parse(path: fallbackPath)
            title = parsed.title
            if year == nil { year = parsed.year }
        }
        let hints = fallbackPath.map(SubtitleTitleParser.releaseHints(for:)) ?? ReleaseHints(tokens: [], edition: nil)
        return SubtitleMediaIdentity(
            mediaFileID: mediaFileID,
            title: title,
            year: year,
            seriesTitle: watch.seriesTitle.isEmpty ? nil : watch.seriesTitle,
            seasonNumber: watch.seasonNumber,
            episodeNumber: watch.episodeNumber,
            releaseTokens: hints.tokens,
            edition: hints.edition,
            container: container,
            filePath: fallbackPath)
    }

    /// Whether the playing file's name gave any release hints to rank with.
    var hasReleaseHints: Bool { !releaseTokens.isEmpty || edition != nil }

    /// Whether the item is an episode (has a series name or episode numbering).
    var isEpisode: Bool {
        seasonNumber != nil || episodeNumber != nil || (seriesTitle?.isEmpty == false)
    }

    /// The media line the dialog shows under "Browse Subtitles": the film
    /// with its year, or the show hyphenated with its episode numbering
    /// ("Breaking Bad · S2E5", the same form `WatchState.subtitleLine` uses)
    /// — never the episode title on its own.
    var displayLine: String {
        if isEpisode {
            let show = (seriesTitle?.isEmpty == false ? seriesTitle : nil) ?? title
            var parts = [show]
            if let season = seasonNumber, let episode = episodeNumber {
                parts.append("S\(season)E\(episode)")
            }
            return parts.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if let year { return "\(title) · \(year)" }
        return title
    }

    /// The playing file's name alone (no directory), which the search field
    /// shows: Silo searches providers with the file's name — its provider
    /// query is `filepath.Base(meta.FilePath)` — so the field shows exactly
    /// that when the server exposes it to this viewer, otherwise the clean
    /// title.
    var searchQuery: String {
        if let filePath, !filePath.isEmpty {
            let name = (filePath as NSString).lastPathComponent
            if !name.isEmpty { return name }
        }
        return title
    }
}

/// The release tokens a media filename carries.
nonisolated struct ReleaseHints: Equatable, Sendable {
    let tokens: Set<String>
    let edition: String?
}

extension SubtitleTitleParser {
    /// The technical/release tokens in a media filename, used to tell an exact
    /// release match from an approximate one. A token counts only when it is
    /// in the technical vocabulary (so ordinary title words never match).
    static func releaseHints(for path: String) -> ReleaseHints {
        let name = (path as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        let normalized = stem.replacingOccurrences(of: " ", with: ".")
            .replacingOccurrences(of: "_", with: ".")
            .replacingOccurrences(of: "-", with: ".")
        let parts = normalized.lowercased().split(separator: ".").map(String.init)
        var tokens: Set<String> = []
        var edition: String?
        for part in parts {
            let bare = part.trimmingCharacters(in: CharacterSet(charactersIn: "[]()"))
            guard !bare.isEmpty else { continue }
            if technicalVocabulary.contains(bare) {
                tokens.insert(bare)
                if editionVocabulary.contains(bare) { edition = edition ?? bare }
            }
        }
        return ReleaseHints(tokens: tokens, edition: edition)
    }

    /// The single technical vocabulary used both for stripping a title's
    /// release tail and for matching releases. Kept in one place.
    static var technicalVocabulary: Set<String> { Set(technicalMarkers) }

    /// Edition markers that distinguish releases of the same title.
    static let editionVocabulary: Set<String> = [
        "extended", "unrated", "directors", "director's", "remastered", "imax", "theatrical",
        "ultimate", "final", "special", "anniversary", "redux"
    ]
}

/// Extracts a clean, human-readable title (plus year / season / episode when
/// the name carries them) from a media filename or path. Used only when the
/// server's metadata does not already name the playing item.
nonisolated enum SubtitleTitleParser {
    struct Parsed: Equatable, Sendable {
        let title: String
        let year: Int?
        let season: Int?
        let episode: Int?
    }

    /// Release metadata that begins the technical part of a scene filename:
    /// resolution, source, codec, dynamic range, edition/audio markers. The
    /// title is everything before the first one.
    private static let technicalMarkers: [String] = [
        // Resolution
        "480p", "576p", "720p", "1080p", "1080i", "2160p", "4320p", "4k", "8k",
        // Source
        "bluray", "blu-ray", "bdrip", "brrip", "bdremux", "remux", "webrip", "web-dl", "webdl", "web",
        "hdtv", "dvdrip", "dvdscr", "hdrip", "camrip", "ts", "tc", "dvd", "bdmv",
        // Codecs
        "x264", "x265", "h264", "h265", "hevc", "avc", "av1", "xvid", "divx", "vp9", "mpeg2", "vc1",
        // Dynamic range / bit depth
        "hdr10", "hdr10+", "hdr", "hlg", "dovi", "dv", "sdr", "10bit", "8bit",
        // Audio
        "aac", "ac3", "eac3", "dts", "dts-hd", "dtshd", "truehd", "atmos", "ddp5", "dd5", "dd2", "flac",
        "opus", "mp3", "5.1", "7.1", "2.0",
        // Editions / releases
        "proper", "repack", "extended", "unrated", "directors", "director's", "remastered", "imax",
        "internal", "limited", "complete",
        // Release group and 3D markers
        "3d", "hsbs", "sbs", "h-ou"
    ]

    static func parse(path: String) -> Parsed {
        let name = (path as NSString).lastPathComponent
        let stem = (name as NSString).deletingPathExtension
        let normalized = stem.replacingOccurrences(of: "_", with: " ")
        let seasonEpisode = extractSeasonEpisode(from: normalized)
        var base = normalized
        if let range = seasonEpisode.range {
            base = String(normalized[..<range.lowerBound])
        }
        // Drop a trailing release year (and a bracketed year) from the title.
        // Dot-separated release names become spaces before the technical
        // tail is cut, so a marker such as "1080p" or "x264" is its own token.
        // Dots inside a token (file extensions) are not part of a title.
        var cleaned = base
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
            .replacingOccurrences(of: "[", with: " ")
            .replacingOccurrences(of: "]", with: " ")
            .replacingOccurrences(of: ".", with: " ")
        var year = firstYear(in: cleaned)
        if let yearMatch = lastYearMatch(in: cleaned) {
            cleaned.removeSubrange(yearMatch.range)
            year = yearMatch.year ?? year
        }
        cleaned = stripTechnicalTail(cleaned)
        let title = cleaned
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Parsed(title: title, year: year, season: seasonEpisode.season, episode: seasonEpisode.episode)
    }

    // MARK: - Season / episode

    private struct SeasonEpisode {
        let season: Int?
        let episode: Int?
        let range: Range<String.Index>?
    }

    /// One season/episode regex and the capture groups holding its numbers.
    private struct SeasonEpisodePattern {
        let pattern: String
        let seasonGroup: Int
        let episodeGroup: Int
    }

    /// Recognises the usual episode markers: `S02E05`, `S2E5`, `s02e05e06`
    /// (takes the first episode), `2x05`, and `Season 2 Episode 5`.
    private static func extractSeasonEpisode(from text: String) -> SeasonEpisode {
        let patterns: [SeasonEpisodePattern] = [
            SeasonEpisodePattern(
                pattern: #"(?i)(?<![A-Za-z0-9])S(\d{1,2})[ ._]?E(\d{1,3})(?![0-9])"#, seasonGroup: 1, episodeGroup: 2
            ),
            SeasonEpisodePattern(
                pattern: #"(?i)(?<![A-Za-z0-9])(\d{1,2})x(\d{1,3})(?![0-9])"#, seasonGroup: 1, episodeGroup: 2
            ),
            SeasonEpisodePattern(
                pattern: #"(?i)(?<![A-Za-z0-9])Season[ ._]*(\d{1,2})[ ._]*Episode[ ._]*(\d{1,3})(?![0-9])"#,
                seasonGroup: 1, episodeGroup: 2
            )
        ]
        for marker in patterns {
            let pattern = marker.pattern
            let seasonGroup = marker.seasonGroup
            let episodeGroup = marker.episodeGroup
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let source = text as NSString
            guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: source.length)) else { continue }
            let season = Int(source.substring(with: match.range(at: seasonGroup)))
            let episode = Int(source.substring(with: match.range(at: episodeGroup)))
            guard let range = Range(match.range, in: text) else { continue }
            return SeasonEpisode(season: season, episode: episode, range: range)
        }
        return SeasonEpisode(season: nil, episode: nil, range: nil)
    }

    // MARK: - Year

    private static func firstYear(in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![0-9])((?:19|20)\d{2})(?![0-9])"#) else { return nil }
        let source = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: source.length)) else { return nil }
        return Int(source.substring(with: match.range(at: 1)))
    }

    /// The last standalone year in the name (a film's release year follows
    /// the title; years inside the title itself are unusual).
    private static func lastYearMatch(in text: String) -> (year: Int?, range: Range<String.Index>)? {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![0-9])(?:19|20)\d{2}(?![0-9])"#) else { return nil }
        let source = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard let match = matches.last, let range = Range(match.range, in: text) else { return nil }
        return (Int(source.substring(with: match.range)), range)
    }

    // MARK: - Technical tail

    /// Drops the technical/release part of a filename: everything from the
    /// first token that names a resolution, source, codec or other release
    /// marker. Tokens are compared on dot/space/underscore/hyphen boundaries.
    private static func stripTechnicalTail(_ text: String) -> String {
        let tokens = text.split(separator: " ", omittingEmptySubsequences: true)
        var kept: [Substring] = []
        for token in tokens {
            let bare = token.trimmingCharacters(in: CharacterSet(charactersIn: ".-[]()"))
            let parts = bare.lowercased().split(whereSeparator: { ".-_[]()".contains($0) }).map(String.init)
            let isTechnical = parts.contains { part in
                technicalMarkers.contains(part) || technicalMarkerStartsWithDigit(part)
            }
            if isTechnical { break }
            kept.append(token)
        }
        // A hyphen joins parts of a title or a release tag ("Spider-Man",
        // "WEB-DL"); the split above catches the tag. Also cut at a bracket
        // group that follows the title ("[1080p]").
        var result = kept.joined(separator: " ")
        if let bracket = result.firstIndex(where: { $0 == "[" || $0 == "(" }) {
            let prefix = result[..<bracket].trimmingCharacters(in: .whitespaces)
            // Keep a parenthesised part only when it holds the year, which was
            // already removed; otherwise the bracket starts the release tail.
            if !prefix.isEmpty { result = prefix }
        }
        return result
    }

    /// `1080p`, `2160p` and `720p` are matched directly; this also catches
    /// forms such as `5.1` or `2.0` that begin with a digit.
    private static func technicalMarkerStartsWithDigit(_ part: String) -> Bool {
        guard let first = part.first, first.isNumber else { return false }
        return technicalMarkers.contains(part)
    }
}
