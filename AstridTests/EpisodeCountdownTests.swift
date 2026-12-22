//
//  EpisodeCountdownTests.swift
//  AstridTests
//

import Testing

@testable import Astrid

@MainActor
struct EpisodeCountdownTests {
    private static let next = PlayingNextPlanner.resolveItem(
        episodeID: "ep:2", episodes: [], isEpisode: true)

    @Test
    func unattendedDirectStartAdvancesToTheAnnouncedEpisode() async {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(playingNext: Self.next)
        model.hasAutomaticContinuation = true
        model.update(stage: .ended)
        var actions: [EndOfMediaAction] = []
        model.onEnded = {
            actions.append(.decide(itemID: "ep:1", queue: ["ep:1"], autoPlayNext: true,
                                    prompts: .standard, playingNextDismissed: model.isPlayingNextDismissed,
                                    resolvedEpisode: model.automaticEpisodeID))
        }
        defer { model.onEnded = {} }
        var ticks: [Int] = []
        await model.finishEpisode { ticks.append(model.playingNextCountdownSeconds) }
        #expect(ticks == Array((1...10).reversed()))
        #expect(actions == [.playNext("ep:2", remainingQueue: ["ep:2"])])
    }

    @Test
    func dismissOrPlayNowCancelsAutomaticAdvance() async {
        for play in [true, false] {
            let model = PlayerModel(title: "T", subtitle: nil)
            model.update(playingNext: Self.next)
            model.hasAutomaticContinuation = true
            model.update(stage: .ended)
            var ends = 0
            var starts = 0
            model.onEnded = { ends += 1 }
            model.onPlayNext = { starts += 1 }
            await model.finishEpisode {
                if play { model.playNext() } else { model.dismissPlayingNext() }
            }
            #expect(ends == (play ? 0 : 1))
            #expect(starts == (play ? 1 : 0))
        }
    }

    @Test
    func stillWatchingHoldsWithoutStartingATimer() async {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(playingNext: Self.next)
        model.update(stage: .ended)
        model.hasAutomaticContinuation = true
        model.stillWatching = StillWatching(automaticStarts: 3, threshold: 3)
        var ends = 0
        model.onEnded = { ends += 1 }
        await model.finishEpisode { Issue.record("Unexpected countdown") }
        #expect(model.showsPlayingNext)
        #expect(model.playingNextCountdownSeconds == 0)
        #expect(ends == 0)
    }

    @Test
    func unrelatedProgressNeverStartsAutomatically() async {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(playingNext: Self.next)
        model.update(stage: .ended)
        var ends = 0
        model.onEnded = { ends += 1 }
        await model.finishEpisode { Issue.record("Unexpected countdown") }
        #expect(model.automaticEpisodeID == nil)
        #expect(ends == 1)
    }

    @Test
    func queuedSuccessorWinsAndPreservesTheRestOfTheQueue() {
        let action = EndOfMediaAction.decide(
            itemID: "ep:2", queue: ["ep:1", "ep:2", "ep:3", "ep:4"], autoPlayNext: true,
            prompts: .standard, playingNextDismissed: false, resolvedEpisode: "other")
        #expect(action == .playNext("ep:3", remainingQueue: ["ep:3", "ep:4"]))
    }

    @Test
    func interruptedCountdownNeverAdvances() async {
        let model = PlayerModel(title: "T", subtitle: nil)
        model.update(playingNext: Self.next)
        model.update(stage: .ended)
        model.hasAutomaticContinuation = true
        model.onEnded = { Issue.record("Unexpected advance") }
        await model.finishEpisode { throw CancellationError() }
    }
}
