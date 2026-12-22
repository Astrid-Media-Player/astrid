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

/// Rapid double-clicks on one episode share one in-flight write, while a
/// different episode remains independent. Failures leave the authoritative
/// state alone and release the episode for a retry.
@MainActor
struct EpisodeWatchedSpamTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func model(_ client: RapidWatchedClient) -> TitleDetailModel {
        TitleDetailModel(
            client: client,
            itemID: "series:x",
            scope: { self.scope() },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
    }

    @Test
    func repeatedRequestsForOneEpisodeShareTheInFlightWrite() async {
        let client = RapidWatchedClient()
        let page = model(client)
        await page.load()
        await client.holdWrites(for: "episode:1e1")

        let first = Task { await page.setEpisodeWatched("episode:1e1", watched: true) }
        await client.waitForWrite()

        #expect(page.pendingWatchedEpisodeIDs == ["episode:1e1"])
        #expect(page.isApplyingAction)
        #expect(await page.setEpisodeWatched("episode:1e1", watched: true) == false)
        #expect(await client.writes == ["watched:true:episode:1e1"])

        await client.releaseWrites()
        #expect(await first.value == true)
        #expect(page.episodesBySeason[1]?.first?.isPlayed == true)
        #expect(page.toast == .watched)
        #expect(page.pendingWatchedEpisodeIDs.isEmpty)
        #expect(!page.isApplyingAction)
    }

    @Test
    func aDifferentEpisodeCanBeToggledWhileAnotherIsInFlight() async {
        let client = RapidWatchedClient()
        let page = model(client)
        await page.load()
        await client.holdWrites(for: "episode:1e1")

        let first = Task { await page.setEpisodeWatched("episode:1e1", watched: true) }
        await client.waitForWrite()

        #expect(await page.setEpisodeWatched("episode:1e2", watched: true))
        #expect(await client.writes == [
            "watched:true:episode:1e1",
            "watched:true:episode:1e2"
        ])

        await client.releaseWrites()
        _ = await first.value
        #expect(page.pendingWatchedEpisodeIDs.isEmpty)
    }

    @Test
    func overlappingWritesKeepTheirOwnFeedback() async {
        let client = RapidWatchedClient()
        let page = model(client)
        await page.load()
        await client.holdWrites(for: "episode:1e1")

        let first = Task { await page.performEpisodeWatched("episode:1e1", watched: true) }
        await client.waitForWrite()
        let second = await page.performEpisodeWatched("episode:1e2", watched: true)
        #expect(second.changed)
        #expect(second.toast == .watched)

        await client.releaseWrites()
        let firstResult = await first.value
        #expect(firstResult.changed)
        #expect(firstResult.toast == .watched)
        #expect(page.toast == nil)
    }

    @Test
    func aStaleEpisodeReadKeepsConfirmedWatchedProgress() async {
        let client = RapidWatchedClient()
        let page = model(client)
        await page.load()
        let fresh = page.episodesBySeason[1] ?? []
        let previous = fresh
        var current = fresh
        let progress = EpisodeProgress(
            played: true, isInProgress: false, positionSeconds: nil, durationSeconds: nil)
        current[0] = current[0].replacingProgress(progress)

        let reconciled = page.reconcileEpisodeWatchedProgress(
            fresh: fresh, previous: previous, current: current)

        #expect(reconciled.preserved)
        #expect(reconciled.episodes.first?.isPlayed == true)
    }

    @Test
    func repeatingTheCurrentStateSendsNoRequest() async {
        let client = RapidWatchedClient()
        let page = model(client)
        await page.load()

        #expect(await page.setEpisodeWatched("episode:1e1", watched: false) == false)
        #expect(await client.writes.isEmpty)
        #expect(page.toast == nil)
    }

    @Test
    func aFailedWatchedWriteLeavesTheStateAndAllowsARetry() async {
        let client = RapidWatchedClient()
        await client.failWrites(true)
        let page = model(client)
        await page.load()

        #expect(await page.setEpisodeWatched("episode:1e1", watched: true) == false)
        #expect(page.episodesBySeason[1]?.first?.isPlayed == false)
        guard case .failed = page.toast else {
            Issue.record("Expected a failure toast, got \(String(describing: page.toast))")
            return
        }
        #expect(page.pendingWatchedEpisodeIDs.isEmpty)
        #expect(!page.isApplyingAction)

        await client.failWrites(false)
        #expect(await page.setEpisodeWatched("episode:1e1", watched: true))
        #expect(page.episodesBySeason[1]?.first?.isPlayed == true)
        #expect(await client.writes == [
            "watched:true:episode:1e1",
            "watched:true:episode:1e1"
        ])
    }
}

private actor RapidWatchedClient: TitlePageClient, EpisodePersonalListActing {
    private var heldItemID: String?
    private var gate: CheckedContinuation<Void, Never>?
    private var entered: CheckedContinuation<Void, Never>?
    private var shouldFail = false
    private(set) var writes: [String] = []

    func holdWrites(for itemID: String) {
        heldItemID = itemID
    }

    func waitForWrite() async {
        if gate != nil { return }
        await withCheckedContinuation { entered = $0 }
    }

    func releaseWrites() {
        gate?.resume()
        gate = nil
    }

    func failWrites(_ fail: Bool) {
        shouldFail = fail
    }

    func item(
        itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?
    ) async throws -> TitleDetail {
        let json = """
        {
          "content_id": "\(itemID)", "type": "series", "title": "Show", "year": 2026,
          "genres": [], "status": "matched", "cast": [], "crew": [], "versions": [],
          "ratings": {}, "subtitles": [],
          "user_state": {"played": false, "is_favorite": false, "in_watchlist": false}
        }
        """
        return try JSONDecoder().decode(TitleDetail.self, from: Data(json.utf8))
    }

    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] {
        let json = """
        {"items": [{"content_id": "\(seriesID)-S01", "season_number": 1, "title": "Season 1",
                    "episode_count": 2, "user_data": {"played": false}}]}
        """
        return try JSONDecoder().decode(SeasonList.self, from: Data(json.utf8)).items
    }

    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        let json = """
        {"items": [
          {"content_id": "episode:1e1", "season_number": 1, "episode_number": 1,
           "title": "One", "runtime": 50, "air_date": "2026-01-01",
           "user_data": {"played": false}},
          {"content_id": "episode:1e2", "season_number": 1, "episode_number": 2,
           "title": "Two", "runtime": 50, "air_date": "2026-01-08",
           "user_data": {"played": false}}
        ]}
        """
        return try JSONDecoder().decode(EpisodeList.self, from: Data(json.utf8)).items
    }

    func similar(
        itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?
    ) async throws -> [CatalogCard] {
        []
    }

    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity {
        .unknown
    }

    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {
        writes.append("watched:\(watched):\(itemID)")
        if shouldFail {
            throw SiloAPIError.problem(SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/permission_denied",
                title: "Permission denied", status: 403, detail: "", instance: ""))
        }
        guard heldItemID == itemID else { return }
        await withCheckedContinuation { continuation in
            gate = continuation
            entered?.resume()
            entered = nil
        }
        heldItemID = nil
    }

    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}

    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}

    func personalListMembership(
        favorites: Bool, itemID: String, _ scope: ProfileScope
    ) async throws -> Bool {
        false
    }
}
