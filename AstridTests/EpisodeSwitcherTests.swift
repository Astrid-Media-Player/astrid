//
//  EpisodeSwitcherTests.swift
//  AstridTests
//
//  The player's episode panel: what it lists, how it is browsed, and how it
//  changes episode.
//

import Foundation
import SwiftUI
import Testing

@testable import Astrid

private func row(
    _ id: String, season: Int = 1, number: Int, end: Int? = nil, playable: Bool = true
) -> EpisodeSummary {
    EpisodeSummary(
        id: id, seasonNumber: season, episodeNumber: number, episodeNumberEnd: end, title: "Episode \(number)",
        overview: "", runtimeMinutes: 42, airDate: "", stillURL: nil, hasReadableFile: playable, progress: nil)
}

/// Answers season reads from a script, and can hold one back.
@MainActor
private final class ListingScript {
    var seasons = [0, 1, 2, 3].map { EpisodeSwitcherModel.Season(number: $0) }
    var listings: [Int: Result<EpisodeListing, any Error>] = [:]
    var isServerUnavailable = false
    var held: Set<Int> = []
    private(set) var reads: [Int] = []
    private var waiting: [Int: CheckedContinuation<Void, Never>] = [:]

    init() {
        listings[1] = .success(EpisodeListing(
            episodes: [row("s1e1", number: 1), row("s1e2", number: 2), row("s1e3", number: 3, playable: false),
                       row("s1e4", number: 4)],
            downloadedIDs: ["s1e4"]))
        listings[2] = .success(EpisodeListing(
            episodes: [row("s2e1", season: 2, number: 1), row("s2e2", season: 2, number: 2)], downloadedIDs: []))
        listings[3] = .success(EpisodeListing(episodes: [], downloadedIDs: []))
    }

    func release(_ season: Int) {
        held.remove(season)
        waiting.removeValue(forKey: season)?.resume()
    }

    func isWaiting(_ season: Int) -> Bool { waiting[season] != nil }

    func switcher(playing id: String = "s1e2", number: Int? = 2) -> EpisodeSwitcherModel {
        EpisodeSwitcherModel(episodeID: id, season: 1, episodeNumber: number, source: EpisodeSwitcherModel.Source(
            seasons: { self.seasons },
            episodes: { season in
                self.reads.append(season)
                if self.held.contains(season) { await withCheckedContinuation { self.waiting[season] = $0 } }
                return try self.listings[season]?.get() ?? EpisodeListing(episodes: [], downloadedIDs: [])
            },
            isServerUnavailable: { self.isServerUnavailable }))
    }
}

@MainActor
struct EpisodeSwitcherModelTests {
    private func opened(_ script: ListingScript, playing id: String = "s1e2", number: Int? = 2) async -> EpisodeSwitcherModel {
        let switcher = script.switcher(playing: id, number: number)
        switcher.open()
        await settle(switcher)
        return switcher
    }

    private func settle(_ switcher: EpisodeSwitcherModel) async {
        await switcher.seasonsTask?.value
        await switcher.listingTask?.value
    }

    @Test
    func itOpensOnThePlayingSeasonAndEpisode() async {
        let script = ListingScript()
        let switcher = script.switcher()
        #expect(script.reads.isEmpty)
        switcher.open()
        #expect(switcher.phase == .loading)
        await settle(switcher)
        #expect(switcher.phase == .loaded)
        #expect(switcher.selectedSeason == 1)
        #expect(switcher.currentRowID == "s1e2")
        #expect(switcher.seasons.map(\.number) == [0, 1, 2, 3])
        #expect(switcher.seasons.first?.title == "Specials")
        #expect(script.reads == [1])
    }

    @Test
    func anEpisodeInsideAMultiEpisodeFileIsItsRow() async {
        let script = ListingScript()
        script.listings[1] = .success(EpisodeListing(
            episodes: [row("s1e1", number: 1), row("s1e2", number: 2, end: 3)], downloadedIDs: []))
        #expect(await opened(script, playing: "s1e3", number: 3).currentRowID == "s1e2")
    }

    @Test
    func aSeasonIsReadOncePerOpeningAndShownAtOnceTheNextTime() async {
        let script = ListingScript()
        let switcher = await opened(script)
        switcher.select(season: 2)
        #expect(switcher.phase == .loading)
        #expect(switcher.currentRowID == nil)
        await settle(switcher)
        switcher.select(season: 1)
        #expect(switcher.phase == .loaded)
        await settle(switcher)
        #expect(script.reads == [1, 2])

        switcher.select(season: 2)
        switcher.close()
        switcher.open()
        #expect(switcher.selectedSeason == 1)
        #expect(switcher.phase == .loaded)
        await settle(switcher)
        #expect(script.reads == [1, 2, 1])
    }

    @Test
    func aLateAnswerForAnotherSeasonIsNotShown() async {
        let script = ListingScript()
        let switcher = await opened(script)
        script.held = [2]
        switcher.select(season: 2)
        await waitUntil { script.isWaiting(2) }
        let late = switcher.listingTask
        switcher.select(season: 3)
        await settle(switcher)
        script.release(2)
        await late?.value
        #expect(switcher.selectedSeason == 3)
        #expect(switcher.phase == .loaded)
        #expect(switcher.episodes.isEmpty)
        // The abandoned season is read again when it is chosen again.
        switcher.select(season: 2)
        #expect(switcher.phase == .loading)
        await settle(switcher)
        #expect(switcher.episodes.map(\.id) == ["s2e1", "s2e2"])
    }

    @Test
    func aFailedReadCanBeRetried() async {
        let script = ListingScript()
        let answer = script.listings[1]
        script.listings[1] = .failure(URLError(.timedOut))
        let switcher = await opened(script)
        #expect(switcher.phase == .failed)
        script.listings[1] = answer
        switcher.reload()
        #expect(switcher.phase == .loading)
        await settle(switcher)
        #expect(switcher.phase == .loaded)

        // A list on screen survives a refresh that fails.
        script.listings[1] = .failure(URLError(.timedOut))
        switcher.reload()
        await settle(switcher)
        #expect(switcher.phase == .loaded)
        #expect(switcher.episodes.count == 4)
    }

    @Test
    func anOutageKeepsTheListAndMarksWhatNeedsTheServer() async {
        let script = ListingScript()
        let switcher = await opened(script)
        #expect(switcher.episodes.map(switcher.availability) == [.available, .available, .unavailable, .available])

        script.isServerUnavailable = true
        script.seasons = [EpisodeSwitcherModel.Season(number: 1)]
        script.listings[1] = .success(EpisodeListing(
            episodes: [row("s1e4", number: 4)], downloadedIDs: ["s1e4"], isLocalOnly: true))
        script.listings[2] = .failure(PlaybackSourceError.serverUnavailable)
        switcher.reload()
        await settle(switcher)
        #expect(switcher.episodes.map(\.id) == ["s1e1", "s1e2", "s1e3", "s1e4"])
        #expect(switcher.episodes.map(switcher.availability) == [.notDownloaded, .notDownloaded, .unavailable, .available])
        #expect(switcher.seasons.count == 4)
        switcher.select(season: 2)
        await settle(switcher)
        #expect(switcher.phase == .offline)
    }

    @Test
    func theArrowKeysSkipWhatCannotPlayAndStopAtTheEnds() async {
        let switcher = await opened(ListingScript())
        switcher.moveHighlight(by: 1)
        #expect(switcher.highlightedEpisodeID == "s1e4")
        switcher.moveHighlight(by: 1)
        #expect(switcher.highlightedEpisodeID == "s1e4")
        switcher.moveHighlight(by: -5)
        #expect(switcher.highlightedEpisodeID == "s1e1")
        switcher.stepSeason(by: 1)
        #expect(switcher.selectedSeason == 2)
        #expect(switcher.highlightedEpisodeID == nil)
        await settle(switcher)
        switcher.moveHighlight(by: 1)
        #expect(switcher.highlightedEpisodeID == "s2e1")

        switcher.toggleSeasonChoice()
        switcher.moveHighlight(by: 1)
        #expect(switcher.highlightedSeason == 3)
        #expect(switcher.highlightedEpisodeID == "s2e1")
    }
}

@MainActor
struct EpisodeSwitcherPlayerTests {
    private func player(_ script: ListingScript) async -> (PlayerModel, EpisodeSwitcherModel) {
        let model = PlayerModel(title: "Episode 2", subtitle: nil, seriesTitle: "Show", itemID: "s1e2", seriesID: "show")
        let switcher = script.switcher()
        model.episodeSwitcher = switcher
        model.toggleEpisodes()
        await switcher.listingTask?.value
        await switcher.seasonsTask?.value
        return (model, switcher)
    }

    @Test
    func aFilmHasNoPanel() {
        let model = PlayerModel(title: "Film", subtitle: nil)
        model.toggleEpisodes()
        #expect(model.openMenu == nil)
    }

    @Test
    func browsingAnotherGroupKeepsThePlayingEpisodesOwnLabel() async {
        let script = ListingScript()
        script.seasons = [.init(number: 1, title: "Series 1"), .init(number: 2, title: "The Lost Voyages")]
        let (model, switcher) = await player(script)
        #expect(switcher.selectedSeasonTitle == "Series 1")
        #expect(model.subtitle == "Show · Series 1 Episode 2")

        switcher.select(season: 2)
        await switcher.listingTask?.value
        #expect(switcher.selectedSeasonTitle == "The Lost Voyages")
        #expect(switcher.episodes.map(\.id) == ["s2e1", "s2e2"])
        #expect(model.subtitle == "Show · Series 1 Episode 2")
    }

    @Test
    func choosingAnEpisodeStartsOneTransition() async {
        let (model, switcher) = await player(ListingScript())
        var choices: [EpisodeSwitcherModel.Choice] = []
        switcher.onChoose = { choices.append($0) }
        model.playEpisode("s1e3")
        #expect(!model.isChangingEpisode)
        model.playEpisode("s1e4")
        model.playEpisode("s1e1")
        #expect(choices == [.init(episodeID: "s1e4", season: 1, seasonEpisodeIDs: ["s1e1", "s1e2", "s1e4"])])
        #expect(model.isChangingEpisode)
        #expect(switcher.requestedEpisodeID == "s1e4")

        // A transition that failed leaves the panel ready for another choice.
        model.update(isChangingEpisode: false)
        model.playEpisode("s1e1")
        #expect(choices.map(\.episodeID) == ["s1e4", "s1e1"])
    }

    @Test
    func choosingThePlayingEpisodeOnlyClosesThePanel() async {
        let (model, switcher) = await player(ListingScript())
        var choices = 0
        switcher.onChoose = { _ in choices += 1 }
        model.playEpisode("s1e2")
        #expect(model.openMenu == nil)
        #expect(choices == 0)
        #expect(!model.isChangingEpisode)
    }

    @Test
    func thePanelTakesItsOwnKeysAndLeavesTheRestToThePlayer() async {
        let (model, switcher) = await player(ListingScript())
        var choices: [String] = []
        switcher.onChoose = { choices.append($0.episodeID) }
        #expect(!model.handleEpisodeKey(.space))
        #expect(!model.handleEpisodeKey("f"))
        #expect(model.handleEpisodeKey(.return))
        #expect(choices.isEmpty)

        switcher.toggleSeasonChoice()
        #expect(model.handleEpisodeKey(.escape))
        #expect(!switcher.isChoosingSeason)
        #expect(model.openMenu == .episodes)

        #expect(model.handleEpisodeKey(.upArrow))
        #expect(model.handleEpisodeKey(.return))
        #expect(choices == ["s1e1"])
        #expect(model.handleEpisodeKey(.escape))
        #expect(model.openMenu == nil)
    }

    @Test
    func anotherSeasonPlaysOnFromTheChosenEpisode() {
        // Nothing before the target is replayed, and no season is skipped.
        #expect(EpisodeNavigationPlanner.queue(
            jumpingTo: "s2e2", currentQueue: ["s1e1", "s2e1", "s2e2", "s3e1"],
            seasonEpisodeIDs: ["s2e1", "s2e2"]) == ["s2e2", "s3e1"])
        #expect(EpisodeNavigationPlanner.queue(
            jumpingTo: "s1e2", currentQueue: ["s3e1", "s3e2"],
            seasonEpisodeIDs: ["s1e1", "s1e2", "s1e3"]) == ["s1e2", "s1e3"])
    }
}

private struct SwitcherSeasonsReader: SeriesSeasonsReading {
    let numbers: [Int]
    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] {
        numbers.map {
            SeasonSummary(
                id: "season-\($0)", seasonNumber: $0, title: "Season \($0)", episodeCount: 3, airDate: "",
                overview: "", posterURL: nil)
        }
    }
}

/// What the panel is given: Silo's list, downloads, and one player at a time.
@MainActor
struct EpisodeSwitcherSourceTests {
    @Test
    func listingsComeFromSiloAndFallBackToDownloads() async throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1)
        try seedEpisodeDownload(harness, number: 3, progressMilliseconds: 42_000)
        harness.controller.playback.episodeNavigationReader = SourceAgnosticNavigationReader(
            episodes: [episodeSummary(1), episodeSummary(2), episodeSummary(3)])
        let resolver = harness.controller.playbackSourceResolver
        resolver.seasonsReader = { SwitcherSeasonsReader(numbers: [1, 2]) }
        let request = resolver.makeLocalRequest(
            try #require(resolver.localDownload(forItemID: "episode:1")), startPosition: 0)

        let online = try await resolver.episodeListing(for: request, seriesID: "series:show", season: 1)
        #expect(online.episodes.map(\.id) == ["episode:1", "episode:2", "episode:3"])
        #expect(online.downloadedIDs == ["episode:1", "episode:3"])
        // The position watched offline has not reached Silo yet.
        #expect(online.episodes.last?.progress?.positionSeconds == 42)
        #expect(await resolver.seasons(for: request, seriesID: "series:show").map(\.number) == [1, 2])

        let manager = try #require(harness.controller.downloadsManager)
        manager.episodeGroups["series:show"] = [
            1: SeasonSummary(
                id: "season-1", seasonNumber: 1, title: "Series 1", episodeCount: 3, airDate: "",
                overview: "", posterURL: nil)
        ]
        harness.controller.interruption.isInterrupted = true
        let offline = try await resolver.episodeListing(for: request, seriesID: "series:show", season: 1)
        #expect(offline.isLocalOnly)
        #expect(offline.episodes.map(\.id) == ["episode:1", "episode:3"])
        let downloadedGroups = await resolver.seasons(for: request, seriesID: "series:show")
        #expect(downloadedGroups == [.init(number: 1, title: "Series 1")])
        await #expect(throws: PlaybackSourceError.serverUnavailable) {
            _ = try await resolver.episodeListing(for: request, seriesID: "series:show", season: 2)
        }
    }

    @Test
    func switchingReplacesThePlayerOnceAndResumesTheChosenEpisode() async throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1)
        try seedEpisodeDownload(harness, number: 3, progressMilliseconds: 42_000)
        harness.controller.interruption.isInterrupted = true
        let resolver = harness.controller.playbackSourceResolver
        let stage = harness.controller.playback
        var stopped: [String?] = []
        stage.onSessionStopped = { stopped.append($0?.itemID) }
        let request = resolver.makeLocalRequest(
            try #require(resolver.localDownload(forItemID: "episode:1")), startPosition: 0)

        let start = Task { await stage.start(request, relativeTo: nil) }
        await waitUntil { stage.model?.episodeSwitcher != nil }
        let first = try #require(stage.model)
        let firstSession = try #require(stage.session)
        first.toggleEpisodes()
        await first.episodeSwitcher?.listingTask?.value
        // Browsing leaves the player alone.
        #expect(stage.session === firstSession)
        #expect(stopped.isEmpty)

        first.playEpisode("episode:3")
        first.playEpisode("episode:3")
        await waitUntil { stage.currentRequest?.itemID == "episode:3" && !stopped.isEmpty }
        #expect(stage.currentRequest?.itemID == "episode:3")
        #expect(stage.currentRequest?.startRequest.startPositionSeconds == 42)
        #expect(stage.currentRequest?.queue == ["episode:3"])
        #expect(stage.session !== firstSession)
        #expect(stage.model?.openMenu == nil)
        #expect(stopped == ["episode:1"])

        stage.stop()
        await waitUntil { stopped.count == 2 }
        #expect(stopped == ["episode:1", "episode:3"])
        _ = await start.value
    }
}
