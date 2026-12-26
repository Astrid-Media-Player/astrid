//
//  PlaybackResolver.swift
//  Astrid
//

import Foundation

/// One episode, as the resolver needs to reason about it: its place in the
/// series, its identity, and the profile's playback state for it.
///
/// `PlaybackResolver.canonicalOrder` puts these in Silo's canonical order, not
/// necessarily the order the server sent them: Specials first, then numbered
/// seasons ascending by episode number.
nonisolated struct PlaybackEpisodeCandidate: Identifiable, Equatable, Sendable {
    let id: String
    let seasonNumber: Int
    let episodeNumber: Int
    /// The last episode this row's video plays when one file holds several
    /// consecutive episodes (a multi-episode file). `nil` for a single episode.
    let episodeNumberEnd: Int?
    /// Whether the server flags the season as Specials (`is_specials`). A
    /// season numbered 0 is Specials too, even when the flag is absent.
    let isSpecials: Bool
    /// Whether this episode has been played to the end (`user_data.played`).
    let isPlayed: Bool
    let hasReadableFile: Bool
    /// The saved resume position, in source seconds, when the server sent one.
    let positionSeconds: Double?
    /// The runtime the position is measured against.
    let durationSeconds: Double?
    /// When the profile last played this episode, when known (from the
    /// profile's progress list). Ranks several incomplete episodes so the most
    /// recently active one resumes first.
    let lastActivity: Date?
    /// Episodes folded into this row because a multi-episode file already
    /// plays them: their ids, so a lookup can still find them.
    let foldedEpisodeIDs: [String]

    init(
        id: String,
        seasonNumber: Int,
        episodeNumber: Int,
        episodeNumberEnd: Int? = nil,
        isSpecials: Bool = false,
        isPlayed: Bool = false,
        hasReadableFile: Bool = true,
        positionSeconds: Double? = nil,
        durationSeconds: Double? = nil,
        lastActivity: Date? = nil,
        foldedEpisodeIDs: [String] = []
    ) {
        self.id = id
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.episodeNumberEnd = episodeNumberEnd
        self.isSpecials = isSpecials
        self.isPlayed = isPlayed
        self.hasReadableFile = hasReadableFile
        self.positionSeconds = positionSeconds
        self.durationSeconds = durationSeconds
        self.lastActivity = lastActivity
        self.foldedEpisodeIDs = foldedEpisodeIDs
    }

    /// Whether the row belongs to the Specials bucket: flagged by the server
    /// or numbered as season 0.
    var belongsToSpecials: Bool { isSpecials || seasonNumber == 0 }

    /// The last episode number this row plays, including multi-episode files.
    var lastEpisodeNumber: Int { max(episodeNumberEnd ?? episodeNumber, episodeNumber) }

    /// The saved position as a resume point, or nil when there is none worth
    /// offering: a played episode never resumes, and a position inside the
    /// start grace or the end guard is not a resume point
    /// (`PlaybackResumePoint`).
    var resumePosition: Double? {
        guard !isPlayed else { return nil }
        return PlaybackResumePoint.position(positionSeconds, duration: durationSeconds)
    }

    /// Whether the episode has been left part-way: not completed, with a
    /// position worth offering.
    var isIncomplete: Bool { resumePosition != nil }

    /// This row covers the given episode of its season, including episodes a
    /// multi-episode file plays.
    func covers(season: Int, episode: Int) -> Bool {
        season == seasonNumber && episodeNumber...lastEpisodeNumber ~= episode
    }

    /// Whether this row plays the given episode id: its own, or one folded in
    /// from a multi-episode file.
    func plays(_ episodeID: String) -> Bool {
        id == episodeID || foldedEpisodeIDs.contains(episodeID)
    }

    /// The episode's code as the UI writes it: `S1 E4`, or `S1 E4–E5` for a
    /// multi-episode row.
    var code: String {
        if let end = episodeNumberEnd, end > episodeNumber {
            return "S\(seasonNumber) E\(episodeNumber)–E\(end)"
        }
        return "S\(seasonNumber) E\(episodeNumber)"
    }
}

/// One season, reduced to what choosing an episode for the whole season needs.
nonisolated struct PlaybackSeasonCandidate: Equatable, Sendable {
    let seasonNumber: Int
    /// Whether the season's rollup says every episode in it is played.
    let isPlayed: Bool
    /// The server's `unplayed_count`, when the season rollup sent one.
    let unplayedCount: Int?
    /// The server's `in_progress_count`, when the season rollup sent one.
    let inProgressCount: Int?
    /// Whether the server flags the season as Specials (`is_specials`).
    let isSpecials: Bool

    init(
        seasonNumber: Int,
        isPlayed: Bool = false,
        unplayedCount: Int? = nil,
        inProgressCount: Int? = nil,
        isSpecials: Bool = false
    ) {
        self.seasonNumber = seasonNumber
        self.isPlayed = isPlayed
        self.unplayedCount = unplayedCount
        self.inProgressCount = inProgressCount
        self.isSpecials = isSpecials
    }

    /// Whether the season is the Specials bucket: flagged by the server or
    /// numbered as season 0.
    var belongsToSpecials: Bool { isSpecials || seasonNumber == 0 }
}

/// What the viewer asked for.
///
/// Resuming an existing viewing session, continuing with the next unwatched
/// episode, and starting a rewatch from the beginning are separate actions
/// and are never conflated.
nonisolated enum PlaybackIntent: Equatable, Sendable {
    /// The primary Play action on a series, season or episode page: follow the
    /// item's own state — resume, continue, or start from the beginning.
    case automatic
    /// Resume the saved viewing session at its stop point.
    case resume
    /// Begin a new viewing session from episode 1, ignoring old resume points.
    case startFromBeginning
    /// Explicitly play this one episode (`episodeID`). Its own state decides
    /// whether it resumes (incomplete) or starts at the beginning (unwatched
    /// or completed). Never redirected to another episode.
    case playSelectedEpisode(String)
    /// Advance to the episode after `episodeID` in canonical order, crossing
    /// into the next season regardless of watch history. Never
    /// cycles back to the start of the series.
    case continueAfterEpisode(String)
}

/// Which catalogue item a Play action belongs to.
nonisolated enum PlaybackSelectedItem: Equatable, Sendable {
    case movie(itemID: String)
    case episode(itemID: String)
    case series(itemID: String)
    /// A season of a series, identified by the series and season number.
    case season(seriesID: String, seasonNumber: Int)
}

/// What the primary Play control says, independent of the layout it sits in.
nonisolated enum PlaybackButtonLabel: Equatable, Sendable {
    /// "Play from episode 1": a new viewing session from the start.
    case playFromEpisodeOne
    /// "Resume": an incomplete episode at its saved position.
    case resume
    /// "Continue S1 E4": the next unwatched episode after completed ones.
    case continueEpisode(String)
    /// "Play episode": an unwatched or completed episode started from the
    /// beginning, on a surface that does not name the episode.
    case playEpisode
    /// "Play S1 E4": an episode page naming its own episode.
    case playEpisodeCode(String)
    /// "Continue playing": an episode page offering its own resume at the
    /// saved position. The code names the episode for accessibility.
    case resumeEpisodeCode(String)
    /// A film's own "Play".
    case play

    /// The full wording for the series or season primary button.
    var title: String {
        switch self {
        case .playFromEpisodeOne: L10n.string("Play from episode 1")
        case .resume: L10n.string("Resume")
        case .continueEpisode(let code): L10n.string("Continue {code}", arguments: ["code": code])
        case .playEpisode: L10n.string("Play episode")
        case .playEpisodeCode(let code): L10n.string("Play {code}", arguments: ["code": code])
        case .resumeEpisodeCode: L10n.string("Continue playing")
        case .play: L10n.string("Play")
        }
    }
}

/// How playback starts: resume at a saved position, or start over from the
/// beginning. These are never the same thing.
nonisolated enum PlaybackStart: Equatable, Sendable {
    /// Start (or start again) at the beginning: `start_position: 0`.
    case fromBeginning
    /// Resume at the saved stop point, in source seconds.
    case resume(atPosition: Double)

    /// The explicit `start_position` sent on the start request: `0` for a
    /// rewatch, a next episode or a completed episode; the saved position for
    /// a resume. Never omitted: omission would let the server resume an old
    /// position the viewer did not ask for.
    var startPositionSeconds: Double {
        switch self {
        case .fromBeginning: 0
        case .resume(let position): position
        }
    }

    /// Whether this playback resumes an existing viewing session.
    var isResume: Bool {
        if case .resume = self { return true }
        return false
    }
}

/// Why an item has nothing to play.
nonisolated enum PlaybackUnavailableReason: Equatable, Sendable {
    /// No episodes are known (none the profile can see, or the list is empty).
    case noEpisodes
    case noMediaFile
    /// The viewer asked to resume, but nothing is incomplete.
    case nothingToResume
    /// The viewer asked to continue after an episode that is not known, or
    /// there is no playable episode after it.
    case noNextEpisode
    /// The explicitly chosen episode is not in the list given.
    case episodeNotFound

    /// A tooltip for a disabled control.
    var help: String {
        switch self {
        case .noMediaFile: L10n.string("This title has no playable file")
        case .noEpisodes: L10n.string("This title has no episodes to play")
        case .nothingToResume: L10n.string("Nothing is part-way through")
        case .noNextEpisode: L10n.string("There is no next episode")
        case .episodeNotFound: L10n.string("This episode is not available")
        }
    }
}

/// What one Play press should do.
nonisolated enum PlaybackResolution: Equatable, Sendable {
    case play(PlaybackSelection)
    case unavailable(PlaybackUnavailableReason)

    /// The plan, when there is one.
    var plan: PlaybackSelection? {
        if case .play(let plan) = self { return plan }
        return nil
    }

    /// Why there is nothing to play, when there is not.
    var unavailableReason: PlaybackUnavailableReason? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }
}

/// A concrete playback decision: the item to play, where to start, the
/// automatic-continuation queue in canonical order, what the button says, and
/// whether playback resumes or starts over.
nonisolated struct PlaybackSelection: Equatable, Sendable {
    /// The episode (or film) that starts this playback.
    let targetEpisodeID: String
    /// Where playback starts. A completed or explicitly-restarted episode
    /// always starts at the beginning, never seconds before the end.
    let start: PlaybackStart
    /// The automatic-continuation queue, in canonical season and episode
    /// order, with the target first and every playable successor after it.
    let queue: [String]
    /// What the primary Play control says for this state.
    let label: PlaybackButtonLabel
    /// Whether pressing Play resumes an existing viewing session rather than
    /// starting a new one or continuing to the next unwatched episode.
    let resumesSession: Bool
    /// The category of action, so a surface can word a tooltip or affordance
    /// without re-deriving the decision.
    let action: Action

    enum Action: Equatable, Sendable {
        /// Starting a series, a season or a rewatch from episode 1.
        case startFromFirst
        /// Resuming the incomplete episode that was being watched.
        case resume
        /// Continuing with the next unwatched episode.
        case continueNext
        /// Playing one episode from the beginning (unwatched or completed).
        case playEpisode
        /// Playing a film.
        case playMovie
    }
}

/// The single place that answers "what does Play do" for every surface:
/// the series page, a season, an episode thumbnail or an episode page.
///
/// The rules follow the official Silo Apple client:
///
/// - Episodes are ordered canonically: Specials (season 0) first, then
///   numbered seasons ascending, then episode number, then id.
/// - An incomplete episode is one that is not played (`played`) and whose
///   saved position is past the 30-second grace and not within 5 seconds of
///   the end (`PlaybackResumePoint`). A completed episode never resumes.
/// - A series resumes its incomplete episode (the most recently active one
///   when several are incomplete); otherwise it continues with the first
///   unwatched episode in canonical order; if every episode is played, or the
///   series is marked watched, it starts from episode 1 and ignores every old
///   resume point.
/// - A season applies the same rules to its own episodes only, so it never
///   resumes an episode from another season.
/// - An explicitly chosen episode is never redirected: an incomplete one
///   resumes, an unwatched or completed one starts from the beginning.
nonisolated enum PlaybackResolver {

    // MARK: - Entry points

    /// Resolves a Play press for the selected item.
    ///
    /// - Parameters:
    ///   - selected: what the Play control belongs to.
    ///   - episodes: every known episode of the series (all seasons). A season
    ///     selection considers only the episodes of that season; a movie needs
    ///     none.
    ///   - seasons: the series' season rollups. A season whose rollup says it
    ///     is watched starts from the beginning, even if stale episode rows
    ///     still carry resume positions.
    ///   - seriesWatched: the series-level watched flag, when the surface
    ///     knows it. True makes Play start from episode 1 and ignore old
    ///     resume positions.
    ///   - intent: what the viewer asked for.
    static func resolve(
        selected: PlaybackSelectedItem,
        episodes: [PlaybackEpisodeCandidate],
        seasons: [PlaybackSeasonCandidate] = [],
        seriesWatched: Bool = false,
        intent: PlaybackIntent = .automatic
    ) -> PlaybackResolution {
        switch selected {
        case .movie(let itemID):
            return .play(PlaybackSelection(
                targetEpisodeID: itemID,
                start: .fromBeginning,
                queue: [itemID],
                label: .play,
                resumesSession: false,
                action: .playMovie))
        case .episode(let itemID):
            return resolveEpisode(itemID, in: canonicalOrder(episodes), intent: intent)
        case .series:
            return containerResolution(
                ordered: canonicalOrder(episodes),
                rollupSaysWatched: seriesWatched,
                intent: intent)
        case .season(_, let seasonNumber):
            let ordered = canonicalOrder(episodes.filter { $0.seasonNumber == seasonNumber })
            let rollup = seasons.first(where: { $0.seasonNumber == seasonNumber })?.isPlayed
            return containerResolution(
                ordered: ordered,
                rollupSaysWatched: rollup ?? ordered.allSatisfy(\.isPlayed),
                intent: intent)
        }
    }

    // MARK: - Canonical order

    /// Episodes in Silo's playback order: Specials first, then numbered
    /// seasons ascending, then episode number, then id.
    ///
    /// Multi-episode rows are folded together: when one file holds E2–E3, a
    /// separate E3 row folds into it so a queue never progresses twice through
    /// the same episode.
    static func canonicalOrder(_ episodes: [PlaybackEpisodeCandidate]) -> [PlaybackEpisodeCandidate] {
        let sorted = episodes.sorted(by: precedes)
        var ordered: [PlaybackEpisodeCandidate] = []
        for episode in sorted {
            if let index = ordered.firstIndex(where: { $0.folds(episode) }) {
                ordered[index] = ordered[index].folded(with: episode)
                continue
            }
            ordered.append(episode)
        }
        return ordered
    }

    private static func precedes(
        _ lhs: PlaybackEpisodeCandidate,
        _ rhs: PlaybackEpisodeCandidate
    ) -> Bool {
        if lhs.belongsToSpecials != rhs.belongsToSpecials { return lhs.belongsToSpecials }
        if lhs.seasonNumber != rhs.seasonNumber { return lhs.seasonNumber < rhs.seasonNumber }
        if lhs.episodeNumber != rhs.episodeNumber { return lhs.episodeNumber < rhs.episodeNumber }
        return lhs.id < rhs.id
    }
}
