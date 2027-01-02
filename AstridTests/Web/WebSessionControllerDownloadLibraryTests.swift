//
//  WebSessionControllerDownloadLibraryTests.swift
//  AstridTests
//
//  The downloads bridge beyond capability/eligibility: library reads, creation,
//  deletion, retry, offline playback failure and series monitor commands.
//

import AppKit
import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct FixedDownloadCapabilityReader: DownloadCapabilityReading, Sendable {
    let capability: DownloadCapability
    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability { capability }
}

private struct DownloadBridgeHomeReading: HomeReading {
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

private struct DownloadBridgeTitleClient: TitlePageClient {
    let itemData: Data
    let seasonsData: Data
    let episodesData: Data

    func item(
        itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?
    ) async throws -> TitleDetail {
        try JSONDecoder().decode(TitleDetail.self, from: itemData)
    }
    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] {
        try JSONDecoder().decode(SeasonList.self, from: seasonsData).items
    }
    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        try JSONDecoder().decode(EpisodeList.self, from: episodesData).items
    }
    func similar(
        itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?
    ) async throws -> [CatalogCard] { [] }
    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity { .unknown }
}

@MainActor
struct WebSessionControllerDownloadLibraryTests {
    private let base = URL(string: "http://a.test:8090")!
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "astrid-bridge-downloads-\(UUID().uuidString)")

    private func makeController(
        service: ScriptedDownloadService = ScriptedDownloadService(),
        transfer: ScriptedFileTransfer = ScriptedFileTransfer(),
        capability: DownloadCapability = managerCapability()
    ) throws -> WebSessionController {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let container = try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self,
            DownloadWaitRecord.self,
            DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        controller.downloadsCapabilityReader = FixedDownloadCapabilityReader(capability: capability)
        controller.downloadsService = service
        controller.downloadsFileTransfer = transfer
        controller.downloadsStore = OfflineDownloadStore(root: root)
        controller.homeModel = HomeModel(
            client: DownloadBridgeHomeReading(), baseURL: base,
            profile: AccountProfile(
                id: "p1", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true),
            accountName: "laura",
            scope: { [base] in
                ProfileScope(baseURL: base, accessToken: "token", profileID: "p1", profileToken: nil)
            },
            posterWidth: { nil })
        return controller
    }

    private func loadTitle(
        _ controller: WebSessionController, _ json: String,
        seasonsJSON: String? = nil, episodesJSON: String? = nil
    ) async throws {
        let detail = try JSONDecoder().decode(TitleDetail.self, from: Data(json.utf8))
        let seasons = Data((seasonsJSON ?? #"""
        {"items":[{"content_id":"series:severance-S01","season_number":1,
                   "episode_count":1,"title":"Season 1"}]}
        """#).utf8)
        let episodes = Data((episodesJSON ?? #"""
        {"items":[{"content_id":"episode:1","season_number":1,"episode_number":1,
                   "title":"Pilot","runtime":42,"files":[{"file_id":"7"}]}]}
        """#).utf8)
        let model = TitleDetailModel(
            client: DownloadBridgeTitleClient(itemData: Data(json.utf8), seasonsData: seasons, episodesData: episodes),
            itemID: detail.id,
            scope: { [base] in
                ProfileScope(baseURL: base, accessToken: "token", profileID: "p1", profileToken: nil)
            },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) })
        await model.load()
        controller.titleModels[detail.id] = model
    }

    private func movieJSON(id: String = "movie:heat", versions: String = #"[{"file_id":"7","resolution":"1080p"}]"#) -> String {
        #"{"content_id":"\#(id)","type":"movie","title":"Heat","year":1995,"versions":\#(versions)}"#
    }

    private var seriesJSON: String {
        #"{"content_id":"series:severance","type":"series","title":"Severance","versions":[]}"#
    }

    @Test
    func createLibraryDeleteAndEventsDriveTheManager() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let manifest = try downloadTestManifest(downloadID: "dl-1", title: "Heat", expectedBytes: 12)
        service.setCreatePages([DownloadCreateResponse(items: [
            DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)
        ])])
        service.setManifest(manifest, for: "dl-1")
        transfer.setBody(Data("0123456789ab".utf8), for: "dl-1")
        let controller = try makeController(service: service, transfer: transfer)
        controller.downloadsAvailableDiskBytes = { 10 * 1024 * 1024 }
        var events: [String] = []
        controller.emit = { event, _ in events.append(event) }
        try await loadTitle(controller, movieJSON())

        let result = try await controller.handleDownloadsCreate(
            ["itemID": .string("movie:heat"), "quality": .string("original")])
        #expect(result.created == 1)
        #expect(result.skipped == 0)
        let sent = try #require(service.createRequests.first?.0)
        #expect(sent.contentID == "movie:heat")
        #expect(sent.expectedRevision == 0)
        #expect(sent.quality == "original")
        #expect(sent.caps != nil)

        await waitForDownload { controller.downloadsManager?.records.first?.isPlayable == true }
        let state = try await controller.handleDownloadsLibrary(nil)
        #expect(state.entries.count == 1)
        #expect(state.entries.first?.title == "Heat")
        #expect(state.entries.first?.isPlayable == true)
        #expect(state.availableDiskBytes == Int64(10 * 1024 * 1024))
        #expect(state.entries.first?.phase == "ready")
        #expect(events.contains(WebBridgeEvents.downloadsLibraryChanged))

        let afterDelete = try await controller.handleDownloadsDelete(
            ["downloadID": .string("dl-1")])
        #expect(afterDelete.entries.isEmpty)
        #expect(service.deleted == ["dl-1"])

        let retried = try await controller.handleDownloadsRetry(
            ["downloadID": .string("dl-1")])
        #expect(retried.entries.isEmpty)
    }

    @Test
    func createRefusesIneligibleItemsMalformedPayloadsAndServerRefusals() async throws {
        let service = ScriptedDownloadService()
        let controller = try makeController(service: service)
        try await loadTitle(controller, movieJSON(versions: "[]"))
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleDownloadsCreate(
                ["itemID": .string("movie:heat"), "quality": .string("original")])
        }
        #expect(service.createRequests.isEmpty)

        try await loadTitle(controller, movieJSON(id: "movie:heat-2"))
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleDownloadsCreate(
                ["itemID": .string("movie:heat-2"), "quality": .string("original"), "bogus": .bool(true)])
        }
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleDownloadsCreate(
                ["itemID": .string("movie:heat-2"), "quality": .string("20mbps")])
        }
        #expect(service.createRequests.isEmpty)

        let forbidden = SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/permission_denied",
            title: "Forbidden", status: 403, detail: "no downloads", instance: "")
        service.setCreateError(.problem(forbidden))
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleDownloadsCreate(
                ["itemID": .string("movie:heat-2"), "quality": .string("original")])
        }
        #expect(service.createRequests.count == 1)
    }

    @Test
    func seasonCreationAndMonitorCommandsUseNativeFactsAndValidators() async throws {
        let service = ScriptedDownloadService()
        service.setCreatePages([DownloadCreateResponse(items: [
            DownloadEntry(
                id: "dl-s1", contentID: "series:severance", episodeID: "episode:1",
                batchID: "batch-1", status: "preparing", revision: 1)
        ], batchID: "batch-1")])
        let created = DownloadSubscription(
            id: "sub-1", seriesID: "series:severance", mode: "all", seasonNumbers: [],
            targetSeason: nil, deleteWatched: false, maxStorageBytes: 0,
            quality: "original", active: true, createdAt: "2026-01-01T00:00:00Z",
            updatedAt: "2026-01-01T00:00:00Z", etag: "\"etag-1\"")
        let updated = DownloadSubscription(
            id: "sub-1", seriesID: "series:severance", mode: "all", seasonNumbers: [],
            targetSeason: nil, deleteWatched: false, maxStorageBytes: 0,
            quality: "original", active: false, createdAt: "2026-01-01T00:00:00Z",
            updatedAt: "2026-01-01T00:00:00Z", etag: "\"etag-2\"")
        service.subscriptionReads = [created, updated]
        service.setCreatedSubscription(created)
        service.setUpdatedSubscription(updated)
        let controller = try makeController(service: service)
        try await loadTitle(controller, seriesJSON)

        let result = try await controller.handleDownloadsCreate([
            "itemID": .string("series:severance"), "seasonNumber": .number(1),
            "quality": .string("original")
        ])
        #expect(result.created == 1)
        let seasonBody = try #require(service.createRequests.first?.0)
        #expect(seasonBody.contentID == "series:severance")
        #expect(seasonBody.series == true)
        #expect(seasonBody.seasonNumber == 1)
        #expect(seasonBody.batchID != nil)
        #expect(seasonBody.expectedRevision == nil)
        await waitForDownload { controller.downloadsManager?.records.first?.phase == .preparing }

        let afterCreate = try await controller.handleDownloadsSubscriptionCreate([
            "seriesID": .string("series:severance"), "mode": .string("all"),
            "deleteWatched": .bool(false), "maxStorageBytes": .number(0),
            "quality": .string("original")
        ])
        #expect(afterCreate.subscriptions.count == 1)
        #expect(afterCreate.subscriptions.first?.seriesTitle == "Severance")
        #expect(service.subscriptionCreates.first?.seriesID == "series:severance")
        #expect(service.subscriptionCreates.first?.quality == nil)

        let afterUpdate = try await controller.handleDownloadsSubscriptionUpdate([
            "subscriptionID": .string("sub-1"), "active": .bool(false)
        ])
        #expect(afterUpdate.subscriptions.first?.active == false)
        #expect(service.subscriptionUpdates.first?.etag == "\"etag-1\"")

        let afterDelete = try await controller.handleDownloadsSubscriptionDelete(
            ["subscriptionID": .string("sub-1")])
        #expect(afterDelete.subscriptions.isEmpty)
        #expect(service.subscriptionDeletes.first?.1 == "\"etag-2\"")
    }

    @Test
    func localArtworkAndRevealUseOnlyCompletedLocalFiles() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let manifest = try downloadTestManifest(downloadID: "dl-art", title: "Heat", expectedBytes: 12)
        service.setCreatePages([DownloadCreateResponse(items: [
            DownloadEntry(id: "dl-art", contentID: "movie:heat", status: "ready", revision: 1)
        ])])
        service.setManifest(manifest, for: "dl-art")
        transfer.setBody(Data("0123456789ab".utf8), for: "dl-art")
        let controller = try makeController(service: service, transfer: transfer)
        try await loadTitle(controller, movieJSON())
        _ = try await controller.handleDownloadsCreate(
            ["itemID": .string("movie:heat"), "quality": .string("original")])
        await waitForDownload { controller.downloadsManager?.records.first?.isPlayable == true }

        let artwork = try controller.handleDownloadsArtwork([
            "downloadID": .string("dl-art"), "kind": .string("poster")
        ])
        #expect(artwork.schema == "downloads.artwork.v1")
        #expect(artwork.dataURL.hasPrefix("data:"))
        #expect(throws: WebBridgeError.self) {
            _ = try controller.handleDownloadsArtwork([
                "downloadID": .string("missing"), "kind": .string("poster")
            ])
        }
        let manager = try #require(controller.downloadsManager)
        let mediaURL = try #require(manager.localMediaURL(downloadID: "dl-art"))
        #expect(FileManager.default.fileExists(atPath: mediaURL.path))
        #expect(try await controller.handleDownloadsLibrary(["refresh": .bool(false)]).entries.count == 1)
        #expect(manager.artwork(downloadID: "dl-art", kind: "poster")?.mimeType == "image/jpeg")
    }

    @Test
    func offlinePlaybackOfAMissingFileReportsAFailure() async throws {
        let controller = try makeController()
        var events: [String] = []
        controller.emit = { event, _ in events.append(event) }
        try await controller.handleDownloadsPlay(["downloadID": .string("missing")])
        #expect(events == [WebBridgeEvents.playbackFailure])
    }
    @Test
    func pauseResumeAndDeleteAllCommandsReturnTheUpdatedLibrary() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let manifest = try downloadTestManifest(downloadID: "dl-1", title: "Heat", expectedBytes: 12)
        service.setCreatePages([DownloadCreateResponse(items: [
            DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)
        ])])
        service.setManifest(manifest, for: "dl-1")
        transfer.setBody(Data("0123456789ab".utf8), for: "dl-1")
        let controller = try makeController(service: service, transfer: transfer)
        try await loadTitle(controller, movieJSON())
        _ = try await controller.handleDownloadsCreate(
            ["itemID": .string("movie:heat"), "quality": .string("original")])
        await waitForDownload { controller.downloadsManager?.records.first?.isPlayable == true }

        let paused = try await controller.handleDownloadsPause(["downloadID": .string("dl-1")])
        #expect(paused.entries.count == 1)
        let resumed = try await controller.handleDownloadsResume(["downloadID": .string("dl-1")])
        #expect(resumed.entries.count == 1)
        let pausedAll = try await controller.handleDownloadsPauseAll(nil)
        #expect(pausedAll.entries.count == 1)
        let resumedAll = try await controller.handleDownloadsResumeAll(nil)
        #expect(resumedAll.entries.count == 1)
        let prioritized = try await controller.handleDownloadsPrioritize(
            ["downloadID": .string("dl-1")])
        #expect(prioritized.entries.count == 1)
        let cleared = try await controller.handleDownloadsDeleteAll(nil)
        #expect(cleared.entries.isEmpty)
        #expect(service.deleted.contains("dl-1"))
        #expect(controller.downloadDockPercent == nil)
    }

    @Test
    func dockTracksQueuedActiveWorkAndClearsOnRetire() async throws {
        let service = ScriptedDownloadService()
        service.setListSnapshot([DownloadEntry(
            id: "dl-prep", contentID: "movie:heat", status: "preparing")])
        let controller = try makeController(service: service)
        _ = try await controller.handleDownloadsLibrary(["refresh": .bool(true)])
        await waitForDownload { controller.downloadsManager?.records.first?.phase == .preparing }
        await waitForDownload { controller.downloadDockPercent != nil }
        #expect(controller.downloadDockPercent == 0)
        controller.retireDownloadsModel()
        #expect(controller.downloadDockPercent == nil)
    }

    @Test
    func lifecycleHooksRefreshDownloadsAndRetireObserversCleanly() async throws {
        let service = ScriptedDownloadService()
        service.setListSnapshot([DownloadEntry(
            id: "dl-prep", contentID: "movie:heat", status: "preparing")])
        let controller = try makeController(service: service)
        _ = try await controller.handleDownloadsLibrary(["refresh": .bool(false)])
        #expect(controller.downloadsManager != nil)
        #expect(!controller.downloadLifecycleObservers.isEmpty)
        #expect(controller.downloadsPathMonitor != nil)

        controller.handleDownloadWillSleep()
        controller.handleDownloadDidWake()
        controller.handleDownloadNetworkChange(satisfied: false)
        service.setListSnapshot([DownloadEntry(
            id: "dl-prep-2", contentID: "movie:heat", status: "preparing")])
        controller.handleDownloadNetworkChange(satisfied: true)
        await waitForDownload {
            controller.downloadsManager?.records.first?.downloadID == "dl-prep-2"
        }
        // Repeated satisfied updates do not start extra work, and termination
        // saves without removing the local library.
        controller.handleDownloadNetworkChange(satisfied: true)
        controller.prepareForTermination()
        #expect(controller.downloadsManager?.records.first?.downloadID == "dl-prep-2")

        controller.retireDownloadsModel()
        #expect(controller.downloadsManager == nil)
        #expect(controller.downloadLifecycleObservers.isEmpty)
        #expect(controller.downloadsPathMonitor == nil)
    }

}

@MainActor
extension WebSessionControllerDownloadLibraryTests {
    /// macOS posts these events on the workspace's own centre. An observer on
    /// the default centre never hears them.
    @Test
    func wakeReachesDownloadsThroughTheWorkspaceCentre() async throws {
        let service = ScriptedDownloadService()
        service.setListSnapshot([DownloadEntry(
            id: "dl-prep", contentID: "movie:heat", status: "preparing")])
        let controller = try makeController(service: service)
        #expect(controller.workspaceNotifications === NSWorkspace.shared.notificationCenter)
        let centre = NotificationCenter()
        controller.workspaceNotifications = centre
        _ = try await controller.handleDownloadsLibrary(["refresh": .bool(true)])
        await waitForDownload { controller.downloadsManager?.records.first?.downloadID == "dl-prep" }

        service.setListSnapshot([DownloadEntry(
            id: "dl-awake", contentID: "movie:heat", status: "preparing")])
        centre.post(name: NSWorkspace.didWakeNotification, object: nil)
        await waitForDownload { controller.downloadsManager?.records.first?.downloadID == "dl-awake" }
        #expect(controller.downloadsManager?.records.first?.downloadID == "dl-awake")
        controller.retireDownloadsModel()
    }

    @Test
    func batchQualityChoicesReflectMixedEpisodeSourceResolutions() async throws {
        let service = ScriptedDownloadService()
        let capability = managerCapability {
            $0.qualityPresets = ["original", "20mbps", "10mbps"]
            $0.qualityOptions = [
                DownloadQualityOption(preset: "original"),
                DownloadQualityOption(preset: "20mbps", bitrateKbps: 20000, maxHeight: 2160),
                DownloadQualityOption(preset: "10mbps", bitrateKbps: 10000, maxHeight: 1080)
            ]
        }
        let controller = try makeController(service: service, capability: capability)
        let detail = #"{"content_id":"series:severance","type":"series","title":"Severance","versions":[]}"#
        let seasons = #"""
        {"items":[{"content_id":"series:severance-S01","season_number":1,
                   "episode_count":2,"title":"Season 1"}]}
        """#
        let episodes = #"""
        {"items":[
          {"content_id":"episode:1","season_number":1,"episode_number":1,
           "title":"4K episode","runtime":42,"files":[{"file_id":"1","resolution":"2160p"}]},
          {"content_id":"episode:2","season_number":1,"episode_number":2,
           "title":"1080p episode","runtime":42,"files":[{"file_id":"2","resolution":"1080p"}]}
        ]}
        """#
        try await loadTitle(
            controller, detail, seasonsJSON: seasons, episodesJSON: episodes)
        let season = try await controller.handleDownloadsEligibility([
            "itemID": .string("series:severance"), "seasonNumber": .number(1)
        ])
        #expect(season.qualityChoices.first { $0.preset == "20mbps" }?.available == false)
        #expect(
            season.qualityChoices.first { $0.preset == "20mbps" }?.reason == .sourceResolution)
        #expect(season.qualityChoices.first { $0.preset == "10mbps" }?.available == true)
        #expect(season.maxSourceHeight == 1080)

        let episode1 = try await controller.handleDownloadsEligibility([
            "itemID": .string("series:severance"), "episodeID": .string("episode:1")
        ])
        #expect(episode1.qualityChoices.first { $0.preset == "20mbps" }?.available == true)
        let episode2 = try await controller.handleDownloadsEligibility([
            "itemID": .string("series:severance"), "episodeID": .string("episode:2")
        ])
        #expect(episode2.qualityChoices.first { $0.preset == "20mbps" }?.available == false)
        #expect(episode2.maxSourceHeight == 1080)
    }

}
