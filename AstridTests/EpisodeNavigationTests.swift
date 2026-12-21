//
//  EpisodeNavigationTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

struct EpisodeNavigationPlannerTests {
    @Test
    func firstEpisodeHasNoPreviousAndLastHasNoNext() throws {
        let episodes = [
            try Self.episode("e1", season: 1, number: 1),
            try Self.episode("e2", season: 1, number: 2),
            try Self.episode("e3", season: 1, number: 3)
        ]
        let first = EpisodeNavigationPlanner.navigation(
            currentEpisodeID: "e1", seasonNumber: 1, episodeNumber: 1, episodes: episodes)
        #expect(first.previous == nil)
        #expect(first.next?.id == "e2")

        let middle = EpisodeNavigationPlanner.navigation(
            currentEpisodeID: "e2", seasonNumber: 1, episodeNumber: 2, episodes: episodes)
        #expect(middle.previous?.id == "e1")
        #expect(middle.next?.id == "e3")

        let last = EpisodeNavigationPlanner.navigation(
            currentEpisodeID: "e3", seasonNumber: 1, episodeNumber: 3, episodes: episodes)
        #expect(last.previous?.id == "e2")
        #expect(last.next == nil)
        #expect(last.seasonEpisodeIDs == ["e1", "e2", "e3"])
    }

    @Test
    func standaloneAndUnknownItemsHaveNoEpisodicNavigation() throws {
        let episodes = [try Self.episode("e1", season: 1, number: 1)]
        #expect(EpisodeNavigationPlanner.navigation(
            currentEpisodeID: "movie:1", seasonNumber: nil, episodeNumber: nil,
            episodes: episodes) == .none)
        #expect(EpisodeNavigationPlanner.navigation(
            currentEpisodeID: "episode:other", seasonNumber: 1, episodeNumber: 9,
            episodes: episodes) == .none)
        // Another season's rows are never crossed into.
        let otherSeason = [try Self.episode("s2e1", season: 2, number: 1)]
        #expect(EpisodeNavigationPlanner.navigation(
            currentEpisodeID: "e1", seasonNumber: 1, episodeNumber: 1,
            episodes: otherSeason) == .none)
    }

    @Test
    func serverOrderIsPreserved() throws {
        // Silo's season listing is authoritative. The planner keeps the order
        // the server returned rather than renumbering it locally.
        let episodes = [
            try Self.episode("e2", season: 1, number: 2),
            try Self.episode("e1", season: 1, number: 1),
            try Self.episode("e3", season: 1, number: 3)
        ]
        let navigation = EpisodeNavigationPlanner.navigation(
            currentEpisodeID: "e1", seasonNumber: 1, episodeNumber: 1, episodes: episodes)
        #expect(navigation.previous?.id == "e2")
        #expect(navigation.next?.id == "e3")
        #expect(navigation.seasonEpisodeIDs == ["e2", "e1", "e3"])
    }

    @Test
    func episodesWithoutAReadableFileAreSkipped() throws {
        let episodes = [
            try Self.episode("e1", season: 1, number: 1),
            try Self.episode("e2", season: 1, number: 2, files: "[]"),
            try Self.episode("e3", season: 1, number: 3, unreadable: true),
            try Self.episode("e4", season: 1, number: 4)
        ]
        let fromFirst = EpisodeNavigationPlanner.navigation(
            currentEpisodeID: "e1", seasonNumber: 1, episodeNumber: 1, episodes: episodes)
        #expect(fromFirst.next?.id == "e4")
        #expect(fromFirst.seasonEpisodeIDs == ["e1", "e4"])
        let fromLast = EpisodeNavigationPlanner.navigation(
            currentEpisodeID: "e4", seasonNumber: 1, episodeNumber: 4, episodes: episodes)
        #expect(fromLast.previous?.id == "e1")
        #expect(fromLast.next == nil)
    }

    @Test
    func aFoldedEpisodeFindsItsRowByEpisodeNumberRange() throws {
        let episodes = [
            try Self.episode("e1", season: 1, number: 1),
            try Self.episode("e2", season: 1, number: 2, ended: 3),
            try Self.episode("e4", season: 1, number: 4)
        ]
        let navigation = EpisodeNavigationPlanner.navigation(
            currentEpisodeID: "folded-e3", seasonNumber: 1, episodeNumber: 3,
            episodes: episodes)
        #expect(navigation.previous?.id == "e1")
        #expect(navigation.next?.id == "e4")
    }

    @Test
    func transitionQueueFollowsSeasonOrderAndKeepsFutureSeasons() {
        let previous = EpisodeNavigationPlanner.continuationQueue(
            targetEpisodeID: "e2", currentEpisodeID: "e3",
            currentQueue: ["e3", "e4", "s2e1"], seasonEpisodeIDs: ["e1", "e2", "e3", "e4"])
        #expect(previous == ["e2", "e3", "e4", "s2e1"])

        let next = EpisodeNavigationPlanner.continuationQueue(
            targetEpisodeID: "e4", currentEpisodeID: "e3",
            currentQueue: ["e3", "e4", "s2e1"], seasonEpisodeIDs: ["e1", "e2", "e3", "e4"])
        #expect(next == ["e4", "s2e1"])
    }

    private static func episode(
        _ id: String,
        season: Int,
        number: Int,
        ended: Int? = nil,
        unreadable: Bool = false,
        files: String? = nil
    ) throws -> EpisodeSummary {
        let end = ended.map { ",\"episode_number_end\":\($0)" } ?? ""
        let filesJSON = files ?? """
        [{"file_id":"f","hdr":false,"file_size":1024\(unreadable ? ",\"unreadable\":true" : "")}]
        """
        let json = """
        {"content_id":"\(id)","season_number":\(season),"episode_number":\(number)\(end),
         "files":\(filesJSON),
         "title":"Episode \(number)","overview":"","runtime":42,"air_date":"",
         "user_data":{"played":false,"is_in_progress":false}}
        """
        return try JSONDecoder().decode(EpisodeSummary.self, from: Data(json.utf8))
    }
}

@MainActor
struct EpisodeNavigationModelTests {
    private static func target(_ id: String) -> EpisodeNavigationTarget {
        EpisodeNavigationTarget(EpisodeSummary(
            id: id, seasonNumber: 1, episodeNumber: 2, episodeNumberEnd: nil,
            title: "Episode", overview: "", runtimeMinutes: 42, airDate: "",
            stillURL: nil, hasReadableFile: true, progress: nil))
    }

    @Test
    func navigationUpdatesAvailabilityAndDisablesDuringTransition() {
        let model = PlayerModel(title: "T", subtitle: nil)
        #expect(!model.canGoToPreviousEpisode)
        #expect(!model.canGoToNextEpisode)

        model.update(episodeNavigation: EpisodeNavigation(
            previous: Self.target("e1"), next: Self.target("e3"), seasonEpisodeIDs: ["e1", "e2", "e3"]))
        #expect(model.canGoToPreviousEpisode)
        #expect(model.canGoToNextEpisode)

        var previous = 0
        var next = 0
        model.onPreviousEpisode = { previous += 1 }
        model.onNextEpisode = { next += 1 }
        model.goToNextEpisode()
        // Rapid repeated presses while a transition is in flight are ignored.
        model.goToNextEpisode()
        model.goToPreviousEpisode()
        #expect(next == 1)
        #expect(previous == 0)
        #expect(!model.canGoToPreviousEpisode)
        #expect(!model.canGoToNextEpisode)

        model.update(isChangingEpisode: false)
        model.goToPreviousEpisode()
        #expect(previous == 1)
        #expect(next == 1)

        model.update(episodeNavigation: .none)
        #expect(!model.canGoToPreviousEpisode)
        #expect(!model.canGoToNextEpisode)
    }

    @Test
    func loaderReadsTheCurrentSeasonAndResolvesNeighbours() async throws {
        let watch = try WatchState(data: Data("""
        {"content_id":"episode:show-s01e02","type":"episode","title":"E2",
         "series_title":"Show","series_id":"series-1","season_number":1,"episode_number":2,
         "versions":[{"file_id":"42","resolution":"1080p","codec_video":"h264",
                      "codec_audio":"aac","hdr":false,"container":"mp4","file_size":1000}]}
        """.utf8))
        let request = try await PlaybackStarter(client: FakePlaybackClient(
            watch: watch, capabilities: PlaybackStartingTests.capabilities))
            .prepare(
                itemID: "episode:show-s01e02", scope: PlaybackStartingTests.scope,
                attemptID: "attempt-abcdefgh", capabilitiesProbe: PlaybackStartingTests.probe)

        let reader = StubReader(episodes: [
            try Self.summary("e1", number: 1),
            try Self.summary("e2", number: 2),
            try Self.summary("e3", number: 3)
        ])
        let navigation = await EpisodeNavigationLoader(reader: reader)
            .navigation(for: request, scope: PlaybackStartingTests.scope)
        #expect(navigation.previous?.id == "e1")
        #expect(navigation.next?.id == "e3")
    }

    private struct StubReader: PlayingNextReading {
        let episodes: [EpisodeSummary]
        func item(itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?) async throws -> TitleDetail {
            throw PlaybackStartError.noVersions
        }
        func seasonEpisodes(seriesID: String, season: Int, scope: ProfileScope) async throws -> [EpisodeSummary] {
            episodes
        }
        func inProgress(scope: ProfileScope) async throws -> [ProgressEntry] { [] }
    }

    private static func summary(_ id: String, number: Int) throws -> EpisodeSummary {
        let json = """
        {"content_id":"\(id)","season_number":1,"episode_number":\(number),
         "files":[{"file_id":"f","hdr":false,"file_size":1024}],
         "title":"Episode \(number)","overview":"","runtime":42,"air_date":"",
         "user_data":{"played":false,"is_in_progress":false}}
        """
        return try JSONDecoder().decode(EpisodeSummary.self, from: Data(json.utf8))
    }
}
