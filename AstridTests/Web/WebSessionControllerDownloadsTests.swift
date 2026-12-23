//
//  WebSessionControllerDownloadsTests.swift
//  AstridTests
//
//  Downloads on the bridge: the capability and eligibility commands, the change
//  event, and what a server, account or profile switch does to them.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// Allows downloads for the named profiles on the named hosts only.
private actor ProfileDownloadReader: DownloadCapabilityReading {
    private var allowed: Set<String>
    private(set) var reads: [String] = []

    init(allowed: Set<String>) { self.allowed = allowed }

    func setAllowed(_ value: Set<String>) { allowed = value }

    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability {
        let key = "\(scope.baseURL.host() ?? "")/\(scope.profileID)"
        reads.append(key)
        let isAllowed = allowed.contains(key)
        return DownloadCapability(
            state: "available", enabled: true, downloadAllowed: isAllowed, allowed: isAllowed,
            qualityPresets: isAllowed ? ["original"] : [], seasonDownload: isAllowed,
            boundedCreation: true, fileDelivery: true
        )
    }
}

@Suite("Downloads session handler")
@MainActor
struct WebSessionControllerDownloadsTests {
    private func makeController(reader: any DownloadCapabilityReading) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        controller.downloadsCapabilityReader = reader
        return controller
    }

    private func enterHome(_ controller: WebSessionController, host: String, profile id: String) throws {
        let base = try #require(URL(string: "http://\(host):8090"))
        controller.homeModel = HomeModel(
            client: StubHomeReadingForDownloads(),
            baseURL: base,
            profile: AccountProfile(
                id: id, name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
            ),
            accountName: "laura",
            scope: { ProfileScope(baseURL: base, accessToken: "token", profileID: id, profileToken: nil) },
            posterWidth: { nil }
        )
    }

    private func loadTitle(_ controller: WebSessionController, _ json: String, episodes: String = "[]") async throws {
        let base = try #require(URL(string: "http://a.test:8090"))
        let detail = try JSONDecoder().decode(TitleDetail.self, from: Data(json.utf8))
        let model = TitleDetailModel(
            client: GatedTitleReading(
                item: Data(json.utf8),
                seasons: Data(#"{"items":[{"content_id":"s1","season_number":1,"episode_count":2,"title":""}]}"#.utf8),
                episode: Data(#"{"items":\#(episodes)}"#.utf8)
            ),
            itemID: detail.id,
            scope: { ProfileScope(baseURL: base, accessToken: "token", profileID: "p1", profileToken: nil) },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        await model.load()
        controller.titleModels[detail.id] = model
    }

    @Test
    func theCommandsAreRegistered() {
        #expect(WebBridgeCommands.downloadsCapability == "downloads.capability")
        #expect(WebBridgeCommands.downloadsEligibility == "downloads.eligibility")
        #expect(WebBridgeEvents.downloadsCapabilityChanged == "downloads.capabilityChanged")
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.downloadsCapability))
        #expect(WebBridgeCommands.implemented.contains(WebBridgeCommands.downloadsEligibility))
    }

    @Test
    func theCapabilityPayloadCarriesTheDecisions() async throws {
        let controller = try makeController(reader: ProfileDownloadReader(allowed: ["a.test/p1"]))
        try enterHome(controller, host: "a.test", profile: "p1")
        let state = try await controller.handleDownloadsCapability(nil)
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        #expect(object["schema"] as? String == "downloads.capability.v2")
        #expect(object["availability"] as? String == "available")
        #expect(object["canDownload"] as? Bool == true)
        #expect(object["canDownloadSeasons"] as? Bool == true)
        #expect(object["canMonitorSeries"] as? Bool == false)
        #expect((object["qualities"] as? [[String: Any]])?.first?["preset"] as? String == "original")
        #expect(object["reason"] == nil)
    }

    @Test
    func aFailedReadKeepsItsFailure() async throws {
        let controller = try makeController(reader: FailingDownloadReader())
        try enterHome(controller, host: "a.test", profile: "p1")
        let state = try await controller.handleDownloadsCapability(nil)
        #expect(state.availability == "unavailable")
        #expect(state.reason == .error)
        #expect(state.failure?.kind == .unreachable)
        #expect(state.qualities.isEmpty)
    }

    /// The permission belongs to one server and profile: a switch withdraws it
    /// at once, and the next identity gets its own answer.
    @Test
    func switchingProfileOrServerNeverInheritsAPermission() async throws {
        let reader = ProfileDownloadReader(allowed: ["a.test/p1"])
        let controller = try makeController(reader: reader)
        var announced: [WebDownloadsCapabilityState] = []
        controller.emit = { event, payload in
            guard event == WebBridgeEvents.downloadsCapabilityChanged,
                  let state = try? payload?.decode(WebDownloadsCapabilityState.self) else { return }
            announced.append(state)
        }
        try enterHome(controller, host: "a.test", profile: "p1")
        #expect(try await controller.handleDownloadsCapability(nil).availability == "available")

        controller.clearPageCaches()
        #expect(announced.last?.reason == .unknown)
        #expect(announced.last?.canDownload == false)
        try enterHome(controller, host: "a.test", profile: "p2")
        #expect(try await controller.handleDownloadsCapability(nil).reason == .accountNotAllowed)

        controller.clearPageCaches()
        try enterHome(controller, host: "b.test", profile: "p1")
        #expect(try await controller.handleDownloadsCapability(nil).reason == .accountNotAllowed)
        #expect(await reader.reads == ["a.test/p1", "a.test/p2", "b.test/p1"])
        #expect(announced.map(\.availability) == ["available", "unavailable", "disabled", "unavailable", "disabled"])
    }

    @Test
    func signingOutLeavesNothingToAsk() async throws {
        let controller = try makeController(reader: ProfileDownloadReader(allowed: ["a.test/p1"]))
        try enterHome(controller, host: "a.test", profile: "p1")
        _ = try await controller.handleDownloadsCapability(nil)
        await controller.signOut()
        #expect(controller.downloadsModel == nil)
        await #expect(throws: WebBridgeError.self) { _ = try await controller.handleDownloadsCapability(nil) }
    }

    @Test
    func aMovieIsEligibleOnlyWithAFileAndAPermission() async throws {
        let reader = ProfileDownloadReader(allowed: ["a.test/p1"])
        let controller = try makeController(reader: reader)
        try enterHome(controller, host: "a.test", profile: "p1")
        try await loadTitle(controller, #"{"content_id":"m1","type":"movie","versions":[{"file_id":"7"}]}"#)
        try await loadTitle(controller, #"{"content_id":"m2","type":"movie","versions":[]}"#)
        try await loadTitle(controller, #"{"content_id":"m3","type":"movie"}"#)
        try await loadTitle(controller, #"{"content_id":"b1","type":"audiobook","versions":[{"file_id":"8"}]}"#)
        func reason(_ id: String) async throws -> DownloadRefusal? {
            try await controller.handleDownloadsEligibility(["itemID": .string(id)]).reason
        }
        #expect(try await reason("m1") == nil)
        #expect(try await reason("m2") == .noFile)
        #expect(try await reason("m3") == .unknown)
        #expect(try await reason("b1") == .mediaNotSupported)

        await reader.setAllowed([])
        _ = try await controller.handleDownloadsCapability(nil)
        #expect(try await reason("m1") == .accountNotAllowed)
    }

    @Test
    func aSeriesPageAnswersForItsEpisodesSeasonsAndItself() async throws {
        let controller = try makeController(reader: ProfileDownloadReader(allowed: ["a.test/p1"]))
        try enterHome(controller, host: "a.test", profile: "p1")
        try await loadTitle(controller, #"{"content_id":"s","type":"series","versions":[]}"#, episodes: #"""
        [{"content_id":"e1","season_number":1,"episode_number":1,"title":"","runtime":1,"files":[{"file_id":"1"}]},
         {"content_id":"e2","season_number":1,"episode_number":2,"title":"","runtime":1}]
        """#)
        func answer(_ extra: [String: WebJSON] = [:]) async throws -> WebDownloadEligibility {
            try await controller.handleDownloadsEligibility(extra.merging(["itemID": .string("s")]) { $1 })
        }
        #expect(try await answer().eligible)
        #expect(try await answer(["seasonNumber": .number(1)]).eligible)
        #expect(try await answer(["seasonNumber": .number(9)]).reason == .unknown)
        #expect(try await answer(["episodeID": .string("e1")]).eligible)
        #expect(try await answer(["episodeID": .string("e2")]).reason == .noFile)
        #expect(try await answer(["episodeID": .string("other")]).reason == .unknown)

        let title = try #require(controller.titleModels["s"])
        #expect(try title.downloadSubject(episodeID: "e1").get().target == .episode(seriesID: "s", episodeID: "e1"))
        #expect(try title.downloadSubject(seasonNumber: 1).get().target == .season(seriesID: "s", seasonNumber: 1))
        #expect(try title.downloadSubject().get().target == .series(seriesID: "s"))
    }

    @Test
    func eligibilityCarriesDisabledQualityChoicesAndLimits() async throws {
        let reader = QualityDownloadReader()
        let controller = try makeController(reader: reader)
        try enterHome(controller, host: "a.test", profile: "p1")
        let movieJSON = #"{"content_id":"m1","type":"movie","title":"Heat","versions":[{"file_id":"7","resolution":"720p"}]}"#
        try await loadTitle(controller, movieJSON)
        let answer = try await controller.handleDownloadsEligibility(["itemID": .string("m1")])
        #expect(answer.eligible)
        #expect(answer.qualities.map(\.preset) == ["original", "2mbps"])
        #expect(answer.maxSourceHeight == 720)
        #expect(answer.qualityChoices.map(\.preset) == ["original", "20mbps", "10mbps", "2mbps"])
        #expect(answer.qualityChoices.map(\.available) == [true, false, false, true])
        #expect(answer.qualityChoices.map(\.reason) == [nil, .sourceResolution, .sourceResolution, nil])
        let encoded = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(answer)) as? [String: Any])
        #expect(encoded["maxSourceHeight"] as? Int == 720)
        let choices = try #require(encoded["qualityChoices"] as? [[String: Any]])
        #expect(choices[1]["reason"] as? String == "sourceResolution")
    }

    @Test
    func malformedRequestsAreRejected() async throws {
        let controller = try makeController(reader: ProfileDownloadReader(allowed: []))
        try enterHome(controller, host: "a.test", profile: "p1")
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleDownloadsCapability(["bogus": .bool(true)])
        }
        // The frontend cannot supply its own facts about an item.
        for payload: [String: WebJSON] in [
            [:], ["itemID": .string("missing")], ["itemID": .string("s"), "hasFile": .bool(true)],
            ["itemID": .string("s"), "episodeID": .string("e"), "seasonNumber": .number(1)]
        ] {
            await #expect(throws: WebBridgeError.self) {
                _ = try await controller.handleDownloadsEligibility(payload)
            }
        }
    }
}

/// A reader with the full bitrate ladder so eligibility can carry disabled
/// quality choices and the source height limit over the bridge.
private actor QualityDownloadReader: DownloadCapabilityReading {
    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability {
        DownloadCapability(
            state: "available", enabled: true, downloadAllowed: true, allowed: true,
            qualityPresets: ["original", "20mbps", "10mbps", "2mbps"],
            qualityOptions: [
                DownloadQualityOption(preset: "original"),
                DownloadQualityOption(preset: "20mbps", bitrateKbps: 20000, maxHeight: 2160),
                DownloadQualityOption(preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080),
                DownloadQualityOption(preset: "2mbps", bitrateKbps: 2000, maxHeight: 720)
            ],
            seasonDownload: true, boundedCreation: true, fileDelivery: true)
    }
}

private nonisolated struct FailingDownloadReader: DownloadCapabilityReading {
    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability {
        throw SiloAPIError.network(URLError(.cannotConnectToHost))
    }
}

/// A minimal Home reader for the downloads handler tests: the handler only
/// needs the model's profile scope, never a layout read.
private nonisolated struct StubHomeReadingForDownloads: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        throw SiloAPIError.network(URLError(.unsupportedURL))
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}
