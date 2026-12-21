//
//  PlaybackResolver+Selection.swift
//  Astrid
//

import Foundation

/// How one chosen episode should play: where to start, what the control says,
/// and which of the three actions it is.
nonisolated struct PlaybackChoice: Sendable {
    let start: PlaybackStart
    let label: PlaybackButtonLabel
    let resumesSession: Bool
    let action: PlaybackSelection.Action
}

extension PlaybackResolver {

    // MARK: - Container resolution (series or one season)

    /// Resolves Play for a whole series or a single season: the ordered list is
    /// already the episodes that selection covers, in canonical order.
    nonisolated static func containerResolution(
        ordered: [PlaybackEpisodeCandidate],
        rollupSaysWatched: Bool,
        intent: PlaybackIntent
    ) -> PlaybackResolution {
        guard !ordered.isEmpty else { return .unavailable(.noEpisodes) }
        if let explicit = explicitResolution(ordered: ordered, intent: intent) { return explicit }
        if case .resume = intent {
            return resumeResolution(ordered, rollupSaysWatched: rollupSaysWatched)
                ?? .unavailable(.nothingToResume)
        }
        if rollupSaysWatched {
            // Marked watched: an explicit rewatch from the beginning, old
            // resume points ignored.
            return rewatchResolution(ordered)
        }
        if let resumed = resumeResolution(ordered, rollupSaysWatched: false) { return resumed }
        if let next = nextUnwatchedResolution(ordered) { return next }
        // Every episode is completed: start a new viewing session.
        return rewatchResolution(ordered)
    }

    /// The intents that name one episode themselves: an explicit episode or
    /// automatic continuation after a finished episode.
    private nonisolated static func explicitResolution(
        ordered: [PlaybackEpisodeCandidate],
        intent: PlaybackIntent
    ) -> PlaybackResolution? {
        switch intent {
        case .playSelectedEpisode(let episodeID):
            guard let episode = locate(episodeID, in: ordered) else {
                return .unavailable(.episodeNotFound)
            }
            return .play(planForSelectedEpisode(episode, in: ordered))
        case .continueAfterEpisode(let episodeID):
            guard let finished = locate(episodeID, in: ordered),
                  let next = nextPlayable(after: finished, in: ordered) else {
                return .unavailable(.noNextEpisode)
            }
            return .play(play(
                next,
                in: ordered,
                choice: PlaybackChoice(
                    start: .fromBeginning,
                    label: .continueEpisode(next.code),
                    resumesSession: false,
                    action: .continueNext)))
        case .automatic, .resume, .startFromBeginning:
            return nil
        }
    }

    /// Resumes the most recently active incomplete episode, when the item is
    /// not marked watched and one exists.
    private nonisolated static func resumeResolution(
        _ ordered: [PlaybackEpisodeCandidate],
        rollupSaysWatched: Bool
    ) -> PlaybackResolution? {
        guard !rollupSaysWatched,
              let episode = mostRecentlyIncomplete(ordered),
              let position = episode.resumePosition else { return nil }
        return .play(play(
            episode,
            in: ordered,
            choice: PlaybackChoice(
                start: .resume(atPosition: position),
                label: .resume,
                resumesSession: true,
                action: .resume)))
    }

    /// Continues with the first unwatched episode: "Play from episode 1" for a
    /// series with no history, "Continue S1 E4" after completed episodes.
    private nonisolated static func nextUnwatchedResolution(
        _ ordered: [PlaybackEpisodeCandidate]
    ) -> PlaybackResolution? {
        guard let unwatched = firstUnwatched(ordered) else { return nil }
        let continuing = ordered.contains(where: \.isPlayed)
        return .play(play(
            unwatched,
            in: ordered,
            choice: PlaybackChoice(
                start: .fromBeginning,
                label: continuing ? .continueEpisode(unwatched.code) : .playFromEpisodeOne,
                resumesSession: false,
                action: continuing ? .continueNext : .startFromFirst)))
    }

    // MARK: - Single episode pages

    nonisolated static func resolveEpisode(
        _ itemID: String,
        in ordered: [PlaybackEpisodeCandidate],
        intent: PlaybackIntent
    ) -> PlaybackResolution {
        guard let episode = locate(itemID, in: ordered) else {
            // The list does not include the page's own episode (a standalone
            // episode page has no series context): play the page's own item;
            // its watch state resolves whether to resume at start.
            if case .resume = intent { return .unavailable(.nothingToResume) }
            return .play(PlaybackSelection(
                targetEpisodeID: itemID,
                start: .fromBeginning,
                queue: [itemID],
                label: .playEpisode,
                resumesSession: false,
                action: .playEpisode))
        }
        switch intent {
        case .startFromBeginning:
            return .play(rewatchPlan(episode, in: ordered))
        case .resume:
            guard let position = episode.resumePosition else {
                return .unavailable(.nothingToResume)
            }
            return .play(play(
                episode,
                in: ordered,
                choice: PlaybackChoice(
                    start: .resume(atPosition: position),
                    label: .resumeEpisodeCode(episode.code),
                    resumesSession: true,
                    action: .resume)))
        default:
            return .play(planForSelectedEpisode(episode, in: ordered))
        }
    }

    /// An explicitly chosen episode: an incomplete one resumes at its saved
    /// position; an unwatched or completed one starts from the beginning.
    /// Never redirected to another episode.
    private nonisolated static func planForSelectedEpisode(
        _ episode: PlaybackEpisodeCandidate,
        in ordered: [PlaybackEpisodeCandidate]
    ) -> PlaybackSelection {
        if let position = episode.resumePosition {
            return play(
                episode,
                in: ordered,
                choice: PlaybackChoice(
                    start: .resume(atPosition: position),
                    label: .resumeEpisodeCode(episode.code),
                    resumesSession: true,
                    action: .resume))
        }
        return play(
            episode,
            in: ordered,
            choice: PlaybackChoice(
                start: .fromBeginning,
                label: .playEpisodeCode(episode.code),
                resumesSession: false,
                action: .playEpisode))
    }

    // MARK: - Rewatch (from the beginning)

    private nonisolated static func rewatchResolution(
        _ ordered: [PlaybackEpisodeCandidate]
    ) -> PlaybackResolution {
        guard let first = firstEpisode(ordered) else { return .unavailable(.noEpisodes) }
        return .play(rewatchPlan(first, in: ordered))
    }

    nonisolated static func rewatchPlan(
        _ first: PlaybackEpisodeCandidate,
        in ordered: [PlaybackEpisodeCandidate]
    ) -> PlaybackSelection {
        play(
            first,
            in: ordered,
            choice: PlaybackChoice(
                start: .fromBeginning,
                label: .playFromEpisodeOne,
                resumesSession: false,
                action: .startFromFirst))
    }

    // MARK: - Helpers

    /// The first episode of a new viewing session: the first regular episode
    /// in canonical order. Specials lead the display order, but a fresh series
    /// starts at episode 1 of its first numbered season; Specials are the
    /// start only when a series (or season 0) has no regular episodes.
    nonisolated static func firstEpisode(
        _ ordered: [PlaybackEpisodeCandidate]
    ) -> PlaybackEpisodeCandidate? {
        ordered.first(where: { !$0.belongsToSpecials }) ?? ordered.first
    }

    /// The first unwatched episode in canonical order. Specials are considered
    /// only once every regular episode is played, as the official client's
    /// season pick does, so an unwatched Special does not interrupt a regular
    /// watch.
    nonisolated static func firstUnwatched(
        _ ordered: [PlaybackEpisodeCandidate]
    ) -> PlaybackEpisodeCandidate? {
        ordered.first(where: { !$0.belongsToSpecials && !$0.isPlayed })
            ?? ordered.first(where: { !$0.isPlayed })
    }

    /// The incomplete episode with the most recent playback activity. When the
    /// server sent no activity timestamps, canonical order decides.
    nonisolated static func mostRecentlyIncomplete(
        _ ordered: [PlaybackEpisodeCandidate]
    ) -> PlaybackEpisodeCandidate? {
        let incomplete = ordered.filter(\.isIncomplete)
        guard !incomplete.isEmpty else { return nil }
        let ranked = incomplete.enumerated().filter { $0.element.lastActivity != nil }
        guard let best = ranked.max(by: { lhs, rhs in
            let left = lhs.element.lastActivity ?? .distantPast
            let right = rhs.element.lastActivity ?? .distantPast
            return left == right ? lhs.offset > rhs.offset : left < right
        }) else { return incomplete.first }
        return best.element
    }

    nonisolated static func locate(
        _ episodeID: String,
        in ordered: [PlaybackEpisodeCandidate]
    ) -> PlaybackEpisodeCandidate? {
        ordered.first(where: { $0.plays(episodeID) })
    }

    /// Once playback starts, watch history no longer changes episode order.
    nonisolated static func nextPlayable(
        after finished: PlaybackEpisodeCandidate,
        in ordered: [PlaybackEpisodeCandidate]
    ) -> PlaybackEpisodeCandidate? {
        guard let index = ordered.firstIndex(where: {
            $0.id == finished.id || $0.plays(finished.id) || finished.plays($0.id)
        }) else { return nil }
        return ordered[(index + 1)...].first { episode in
            guard episode.hasReadableFile else { return false }
            if episode.belongsToSpecials, !finished.belongsToSpecials { return false }
            return true
        }
    }

    nonisolated static func play(
        _ episode: PlaybackEpisodeCandidate,
        in ordered: [PlaybackEpisodeCandidate],
        choice: PlaybackChoice
    ) -> PlaybackSelection {
        PlaybackSelection(
            targetEpisodeID: episode.id,
            start: choice.start,
            queue: queue(from: episode, in: ordered),
            label: choice.label,
            resumesSession: choice.resumesSession,
            action: choice.action)
    }

    /// Keep the selected start and all readable successors, including rewatches.
    nonisolated static func queue(
        from target: PlaybackEpisodeCandidate,
        in ordered: [PlaybackEpisodeCandidate]
    ) -> [String] {
        guard let index = ordered.firstIndex(where: { $0.id == target.id }) else {
            return [target.id]
        }
        var ids = [target.id]
        for episode in ordered[(index + 1)...] where episode.hasReadableFile {
            ids.append(episode.id)
        }
        return ids
    }
}

// MARK: - Multi-episode rows

nonisolated extension PlaybackEpisodeCandidate {
    /// Whether the other candidate is a separate row for an episode this row
    /// already plays (a multi-episode file and a separate row for its later
    /// episode).
    func plays(_ other: PlaybackEpisodeCandidate) -> Bool {
        guard other.id != id, other.seasonNumber == seasonNumber else { return false }
        return covers(season: other.seasonNumber, episode: other.episodeNumber)
    }

    /// Whether `other` folds into this row: either it is a later episode this
    /// row covers, or both describe overlapping episodes of the same season
    /// and this row starts at or before the other.
    func folds(_ other: PlaybackEpisodeCandidate) -> Bool {
        guard other.id != id else { return false }
        if plays(other) { return true }
        let overlaps = seasonNumber == other.seasonNumber
            && episodeNumber <= other.lastEpisodeNumber
            && other.episodeNumber <= lastEpisodeNumber
        guard overlaps else { return false }
        if episodeNumber != other.episodeNumber { return episodeNumber < other.episodeNumber }
        if lastEpisodeNumber != other.lastEpisodeNumber { return lastEpisodeNumber > other.lastEpisodeNumber }
        return id < other.id
    }

    /// The merged row when `other` folds into this one: it spans both ranges
    /// and remembers the folded ids. The row counts as played only when every
    /// episode it covers is played, so a partly watched multi-episode file is
    /// still offered, at its own saved position.
    func folded(with other: PlaybackEpisodeCandidate) -> PlaybackEpisodeCandidate {
        var foldedIDs = foldedEpisodeIDs
        if other.id != id, !foldedIDs.contains(other.id) { foldedIDs.append(other.id) }
        for id in other.foldedEpisodeIDs where id != id && !foldedIDs.contains(id) {
            foldedIDs.append(id)
        }
        return PlaybackEpisodeCandidate(
            id: id,
            seasonNumber: seasonNumber,
            episodeNumber: episodeNumber,
            episodeNumberEnd: max(lastEpisodeNumber, other.lastEpisodeNumber),
            isSpecials: isSpecials || other.isSpecials,
            isPlayed: isPlayed && other.isPlayed,
            hasReadableFile: hasReadableFile,
            positionSeconds: positionSeconds ?? other.positionSeconds,
            durationSeconds: durationSeconds ?? other.durationSeconds,
            lastActivity: [lastActivity, other.lastActivity].compactMap { $0 }.max(),
            foldedEpisodeIDs: foldedIDs)
    }
}
