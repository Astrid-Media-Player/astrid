//
//  EpisodeWatchedTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// Air dates: the contract's `YYYY-MM-DD` is shown in the Mac's own date
/// preferences, never as a raw database key.
struct AirDateFormatterTests {
    @Test
    func aCalendarDateIsFormattedForTheLocale() {
        // en_GB, or a date format without a comma, reads "27 Mar 2026"; a locale
        // that adds a comma would say "Mar 27, 2026". Compare against the
        // system's own formatting of the same day so the test does not depend
        // on the machine's region.
        let raw = "2026-03-27"
        let expected = AirDateFormatter.parse(raw, timeZone: .gmt)!
            .formatted(.dateTime.day().month(.abbreviated).year())
        #expect(expected.contains("2026"))
        #expect(expected.contains("27"))
        #expect(expected.contains("Mar"))
        #expect(AirDateFormatter.display(raw, timeZone: .gmt) == expected)
    }

    @Test
    func theDateDoesNotDependOnTimeZoneTransitions() {
        // Noon parsing keeps a daylight-saving change on the same day.
        for zone in ["Europe/London", "America/New_York", "Australia/Sydney", "Asia/Tokyo"] {
            let raw = "2026-03-29"
            let date = AirDateFormatter.parse(raw, timeZone: TimeZone(identifier: zone)!)
            #expect(date != nil, "\(zone)")
            let text = AirDateFormatter.display(raw, timeZone: TimeZone(identifier: zone)!)
            #expect(text?.contains("2026") == true)
        }
    }

    @Test
    func absentAndMalformedDatesAreLeftOut() {
        #expect(AirDateFormatter.display("") == nil)
        #expect(AirDateFormatter.display("   ") == nil)
        #expect(AirDateFormatter.display("2026-02-30") == nil)
        #expect(AirDateFormatter.display("2026-13-01") == nil)
        #expect(AirDateFormatter.display("not a date") == nil)
        #expect(AirDateFormatter.display("2026-3") == nil)
    }
}

/// Marking an episode watched from the season listing uses the watched write
/// and changes the row straight away.
@MainActor
struct EpisodeWatchedTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let seasons = [
        SeasonSummary(id: "s1", seasonNumber: 1, title: "Season 1", episodeCount: 2, airDate: "", overview: "", posterURL: nil)
    ]

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func model(_ client: EpisodeWatchedStub) -> SeasonEpisodesModel {
        SeasonEpisodesModel(
            client: client, seriesID: "series:x", seriesTitle: "Severance",
            seasons: seasons, scope: { self.scope() }, watchedWriter: client
        )
    }

    private func episode(_ id: String, played: Bool, position: Double? = nil) -> EpisodeSummary {
        EpisodeSummary(
            id: id, seasonNumber: 1, episodeNumber: 1, episodeNumberEnd: nil,
            title: "T", overview: "", runtimeMinutes: 50, airDate: "2026-03-27", stillURL: nil, hasReadableFile: true,
            progress: EpisodeProgress(
                played: played, isInProgress: position != nil,
                positionSeconds: position, durationSeconds: position == nil ? nil : 3000)
        )
    }

    @Test
    func markingAnEpisodeWatchedWritesOnceAndUpdatesTheRow() async {
        let second = episode("e2", played: false)
        let client = EpisodeWatchedStub(episodes: [episode("e1", played: false), second])
        let listing = model(client)
        await listing.toggle(seasons[0])

        await listing.setWatched(true, episodeID: "e1")

        #expect(await client.writes == ["watched:true:e1"])
        #expect(listing.episodes.first?.isPlayed == true)
        #expect(listing.toast == .watched)
    }

    @Test
    func unmarkingClearsThePlayedFlag() async {
        let client = EpisodeWatchedStub(episodes: [episode("e1", played: true)])
        let listing = model(client)
        await listing.toggle(seasons[0])

        await listing.setWatched(false, episodeID: "e1")

        #expect(await client.writes == ["watched:false:e1"])
        #expect(listing.episodes.first?.isPlayed == false)
        #expect(listing.toast == .unwatched)
    }

    @Test
    func markingWatchedClearsAnyResumePosition() async {
        let client = EpisodeWatchedStub(episodes: [episode("e1", played: false, position: 600)])
        let listing = model(client)
        await listing.toggle(seasons[0])
        #expect(listing.episodes.first?.progress?.isUnfinished == true)

        await listing.setWatched(true, episodeID: "e1")

        #expect(listing.episodes.first?.progress?.resumePosition == nil)
        #expect(listing.episodes.first?.progress?.isInProgress == false)
    }

    @Test
    func aRefusedWriteLeavesTheRowAndSaysSo() async {
        let client = EpisodeWatchedStub(episodes: [episode("e1", played: false)], failureStatus: 403)
        let listing = model(client)
        await listing.toggle(seasons[0])

        await listing.setWatched(true, episodeID: "e1")

        #expect(listing.episodes.first?.isPlayed == false)
        guard case .failed = listing.toast else {
            Issue.record("Expected a failure toast, got \(String(describing: listing.toast))")
            return
        }
    }

    @Test
    func aConfirmedChangeIsReportedToThePage() async {
        let client = EpisodeWatchedStub(episodes: [episode("e1", played: false)])
        let listing = model(client)
        await listing.toggle(seasons[0])
        var reported: (String, Bool)?
        listing.onWatchedChanged = { id, watched in reported = (id, watched) }

        await listing.setWatched(true, episodeID: "e1")

        #expect(reported?.0 == "e1")
        #expect(reported?.1 == true)
    }
}

private actor EpisodeWatchedStub: TitleReading, WatchedWriting {
    private let episodes: [EpisodeSummary]
    private let failureStatus: Int?
    private(set) var writes: [String] = []

    init(episodes: [EpisodeSummary], failureStatus: Int? = nil) {
        self.episodes = episodes
        self.failureStatus = failureStatus
    }

    func item(itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?) async throws -> TitleDetail {
        throw SiloAPIError.network(URLError(.unsupportedURL))
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] { [] }

    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        episodes
    }

    func similar(itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?) async throws -> [CatalogCard] { [] }

    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {
        writes.append("watched:\(watched):\(itemID)")
        if let failureStatus {
            throw SiloAPIError.problem(SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/permission_denied",
                title: "Permission denied", status: failureStatus, detail: "", instance: ""))
        }
    }
}
