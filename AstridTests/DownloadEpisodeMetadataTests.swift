//
//  DownloadEpisodeMetadataTests.swift
//  AstridTests
//
//  Episode facts resolved from the loaded native title model before a row is
//  queued, retained through pause/resume/transfer/completion and restored from
//  SwiftData or a stored manifest after a restart or offline load.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct EpisodeMetadataCapabilityReader: DownloadCapabilityReading, Sendable {
    let capability: DownloadCapability
    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability { capability }
}

private struct EpisodeMetadataHomeReading: HomeReading {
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

private struct EpisodeMetadataTitleClient: TitlePageClient {
    let itemData: Data
    let seasonsData: Data
    let episodesBySeason: [Int: Data]

    func item(
        itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?
    ) async throws -> TitleDetail {
        try JSONDecoder().decode(TitleDetail.self, from: itemData)
    }
    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] {
        try JSONDecoder().decode(SeasonList.self, from: seasonsData).items
    }
    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] {
        guard let data = episodesBySeason[season] else { return [] }
        return try JSONDecoder().decode(EpisodeList.self, from: data).items
    }
    func similar(
        itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?
    ) async throws -> [CatalogCard] { [] }
    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity { .unknown }
}

private final class EpisodeMetadataBlockingTransfer: DownloadFileTransferring, @unchecked Sendable {
    private let lock = NSLock()
    private var started: [String] = []
    private var continuations: [String: CheckedContinuation<Void, Error>] = [:]
    private var released: Set<String> = []
    private let body = Data("0123456789ab".utf8)

    private func withLock<T>(_ operation: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return operation()
    }

    func waitForStarted(_ downloadID: String) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if withLock({ started.contains(downloadID) }) { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func release(_ downloadID: String) {
        let continuation: CheckedContinuation<Void, Error>? = withLock {
            if let waiting = continuations.removeValue(forKey: downloadID) { return waiting }
            released.insert(downloadID)
            return nil
        }
        continuation?.resume()
    }

    func transfer(
        downloadID: String, scope: ProfileScope, partialURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64?) -> Void
    ) async throws -> DownloadFileResult {
        withLock { started.append(downloadID) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let ready = withLock { () -> Bool in
                if released.remove(downloadID) != nil { return true }
                continuations[downloadID] = continuation
                return false
            }
            if ready { continuation.resume() }
        }
        try FileManager.default.createDirectory(
            at: partialURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body.write(to: partialURL)
        let total = Int64(body.count)
        onProgress(total, total)
        return DownloadFileResult(totalBytes: total, contentType: "video/mp4", suggestedExtension: "mp4")
    }
}

@MainActor
private func makeEpisodeMetadataController(
    container: ModelContainer, root: URL, service: ScriptedDownloadService,
    transfer: any DownloadFileTransferring = ScriptedFileTransfer()
) throws -> WebSessionController {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let base = URL(string: "http://a.test:8090")!
    let controller = WebSessionController(
        modelContext: ModelContext(container), openExternal: { _ in })
    controller.downloadsCapabilityReader = EpisodeMetadataCapabilityReader(
        capability: managerCapability())
    controller.downloadsService = service
    controller.downloadsFileTransfer = transfer
    controller.downloadsStore = OfflineDownloadStore(root: root)
    controller.homeModel = HomeModel(
        client: EpisodeMetadataHomeReading(), baseURL: base,
        profile: AccountProfile(
            id: "p1", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true),
        accountName: "laura",
        scope: { ProfileScope(baseURL: base, accessToken: "token", profileID: "p1", profileToken: nil) },
        posterWidth: { nil })
    return controller
}

@MainActor
private func loadEpisodeMetadataSeries(
    _ controller: WebSessionController, seasonsJSON: String, episodesBySeason: [Int: String]
) async throws {
    let detailJSON = #"{"content_id":"series:severance","type":"series","title":"Severance","versions":[]}"#
    let detail = try JSONDecoder().decode(TitleDetail.self, from: Data(detailJSON.utf8))
    let base = URL(string: "http://a.test:8090")!
    let model = TitleDetailModel(
        client: EpisodeMetadataTitleClient(
            itemData: Data(detailJSON.utf8), seasonsData: Data(seasonsJSON.utf8),
            episodesBySeason: episodesBySeason.mapValues { Data($0.utf8) }),
        itemID: detail.id,
        scope: { ProfileScope(baseURL: base, accessToken: "token", profileID: "p1", profileToken: nil) },
        artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) })
    await model.load()
    controller.titleModels[detail.id] = model
}

private let seasonFiveJSON = #"""
{"items":[{"content_id":"series:severance-S05","season_number":5,"episode_count":2,"title":"Season 5"}]}
"""#

private let seasonFiveEpisodesJSON = #"""
{"items":[
  {"content_id":"episode:501","season_number":5,"episode_number":1,
   "title":"The Weight (1)","runtime":42,"files":[{"file_id":"1","resolution":"1080p"}]},
  {"content_id":"episode:502","season_number":5,"episode_number":2,
   "title":"The Weight (2)","runtime":42,"files":[{"file_id":"2","resolution":"1080p"}]}
]}
"""#

private func expectEpisodeMetadata(
    _ entry: WebDownloadRecord?, title: String, season: Int, episode: Int,
    phase: String? = nil, sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(entry?.title == title, sourceLocation: sourceLocation)
    #expect(entry?.seasonNumber == season, sourceLocation: sourceLocation)
    #expect(entry?.episodeNumber == episode, sourceLocation: sourceLocation)
    #expect(entry?.kind == "episode", sourceLocation: sourceLocation)
    #expect(entry?.seriesID == "series:severance", sourceLocation: sourceLocation)
    #expect(entry?.subtitle == "Severance · S\(season) E\(episode)", sourceLocation: sourceLocation)
    if let phase { #expect(entry?.phase == phase, sourceLocation: sourceLocation) }
}

@MainActor
struct DownloadEpisodeMetadataLifecycleTests {
    private let baseRoot = FileManager.default.temporaryDirectory
        .appending(path: "astrid-episode-metadata-\(UUID().uuidString)")

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
            DownloadReplacementRecord.self, DownloadWaitRecord.self, DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func library(_ controller: WebSessionController) async throws -> WebDownloadsLibraryState {
        try await controller.handleDownloadsLibrary(["refresh": .bool(false)])
    }

    private func seasonBatchController(
        container: ModelContainer, service: ScriptedDownloadService,
        transfer: any DownloadFileTransferring
    ) async throws -> WebSessionController {
        let root = baseRoot.appending(path: "season")
        service.setCreatePages([DownloadCreateResponse(items: [
            DownloadEntry(
                id: "dl-501", contentID: "series:severance", episodeID: "episode:501",
                batchID: "b", status: "preparing", revision: 1),
            DownloadEntry(
                id: "dl-502", contentID: "series:severance", episodeID: "episode:502",
                batchID: "b", status: "preparing", revision: 1)
        ], batchID: "b")])
        let controller = try makeEpisodeMetadataController(
            container: container, root: root, service: service, transfer: transfer)
        try await loadEpisodeMetadataSeries(
            controller, seasonsJSON: seasonFiveJSON,
            episodesBySeason: [5: seasonFiveEpisodesJSON])
        return controller
    }

    private func singleEpisodeController(
        container: ModelContainer, service: ScriptedDownloadService,
        transfer: any DownloadFileTransferring
    ) async throws -> WebSessionController {
        service.setCreatePages([DownloadCreateResponse(items: [
            DownloadEntry(
                id: "dl-single", contentID: "series:severance", episodeID: "episode:501",
                status: "preparing", revision: 1)
        ])])
        let controller = try makeEpisodeMetadataController(
            container: container, root: baseRoot.appending(path: "single"),
            service: service, transfer: transfer)
        try await loadEpisodeMetadataSeries(
            controller, seasonsJSON: seasonFiveJSON,
            episodesBySeason: [5: seasonFiveEpisodesJSON])
        return controller
    }

    private func expectSeasonState(
        _ state: WebDownloadsLibraryState, first: String, second: String
    ) {
        expectEpisodeMetadata(
            state.entries.first { $0.downloadID == "dl-501" },
            title: "The Weight (1)", season: 5, episode: 1, phase: first)
        expectEpisodeMetadata(
            state.entries.first { $0.downloadID == "dl-502" },
            title: "The Weight (2)", season: 5, episode: 2, phase: second)
    }

    private func expectSingleState(_ state: WebDownloadsLibraryState, phase: String) {
        expectEpisodeMetadata(
            state.entries.first { $0.downloadID == "dl-single" },
            title: "The Weight (1)", season: 5, episode: 1, phase: phase)
    }

    private func configureSeasonReady(_ service: ScriptedDownloadService) throws {
        service.setListSnapshot([
            DownloadEntry(
                id: "dl-501", contentID: "series:severance", episodeID: "episode:501",
                batchID: "b", status: "ready", revision: 1),
            DownloadEntry(
                id: "dl-502", contentID: "series:severance", episodeID: "episode:502",
                batchID: "b", status: "ready", revision: 1)
        ])
        service.setManifest(try downloadTestManifest(
            downloadID: "dl-501", contentID: "series:severance", title: "The Weight (1)",
            type: "episode", episodeID: "episode:501", seriesTitle: "Severance",
            seasonNumber: 5, episodeNumber: 1), for: "dl-501")
        service.setManifest(try downloadTestManifest(
            downloadID: "dl-502", contentID: "series:severance", title: "The Weight (2)",
            type: "episode", episodeID: "episode:502", seriesTitle: "Severance",
            seasonNumber: 5, episodeNumber: 2), for: "dl-502")
    }

    private func configureSingleReady(_ service: ScriptedDownloadService) throws {
        service.setListSnapshot([DownloadEntry(
            id: "dl-single", contentID: "series:severance", episodeID: "episode:501",
            status: "ready", revision: 1)])
        service.setManifest(try downloadTestManifest(
            downloadID: "dl-single", contentID: "series:severance", title: "The Weight (1)",
            type: "episode", episodeID: "episode:501", seriesTitle: "Severance",
            seasonNumber: 5, episodeNumber: 1), for: "dl-single")
    }

    @Test
    func seasonBatchKeepsEpisodeMetadataThroughEveryStateAndRestart() async throws {
        let container = try makeContainer()
        let service = ScriptedDownloadService()
        let transfer = EpisodeMetadataBlockingTransfer()
        defer { try? FileManager.default.removeItem(at: baseRoot) }
        let first = try await seasonBatchController(
            container: container, service: service, transfer: transfer)
        let created = try await first.handleDownloadsCreate([
            "itemID": .string("series:severance"), "seasonNumber": .number(5),
            "quality": .string("original")
        ])
        #expect(created.created == 2)
        expectSeasonState(try await library(first), first: "preparing", second: "preparing")
        _ = try await first.handleDownloadsPause(["downloadID": .string("dl-501")])
        expectSeasonState(try await library(first), first: "paused", second: "preparing")
        first.retireDownloadsModel()

        let restarted = try makeEpisodeMetadataController(
            container: container, root: baseRoot.appending(path: "season"),
            service: service, transfer: transfer)
        expectSeasonState(try await library(restarted), first: "paused", second: "preparing")
        _ = try await restarted.handleDownloadsResume(["downloadID": .string("dl-501")])
        try configureSeasonReady(service)
        _ = try await restarted.handleDownloadsLibrary(["refresh": .bool(true)])
        await transfer.waitForStarted("dl-501")
        await transfer.waitForStarted("dl-502")
        expectSeasonState(try await library(restarted), first: "downloading", second: "downloading")
        transfer.release("dl-501")
        transfer.release("dl-502")
        await waitForDownload {
            restarted.downloadsManager?.records.allSatisfy(\.isPlayable) == true
        }
        expectSeasonState(try await library(restarted), first: "ready", second: "ready")
        restarted.retireDownloadsModel()

        let offline = try makeEpisodeMetadataController(
            container: container, root: baseRoot.appending(path: "season"),
            service: service, transfer: transfer)
        expectSeasonState(try await library(offline), first: "ready", second: "ready")
        offline.retireDownloadsModel()
    }

    @Test
    func individualEpisodeKeepsMetadataThroughEveryStateAndRestart() async throws {
        let container = try makeContainer()
        let service = ScriptedDownloadService()
        let transfer = EpisodeMetadataBlockingTransfer()
        defer { try? FileManager.default.removeItem(at: baseRoot) }
        let first = try await singleEpisodeController(
            container: container, service: service, transfer: transfer)
        _ = try await first.handleDownloadsCreate([
            "itemID": .string("series:severance"), "episodeID": .string("episode:501"),
            "quality": .string("original")
        ])
        expectSingleState(try await library(first), phase: "preparing")
        _ = try await first.handleDownloadsPause(["downloadID": .string("dl-single")])
        expectSingleState(try await library(first), phase: "paused")
        first.retireDownloadsModel()

        let restarted = try makeEpisodeMetadataController(
            container: container, root: baseRoot.appending(path: "single"),
            service: service, transfer: transfer)
        expectSingleState(try await library(restarted), phase: "paused")
        _ = try await restarted.handleDownloadsResume(["downloadID": .string("dl-single")])
        try configureSingleReady(service)
        _ = try await restarted.handleDownloadsLibrary(["refresh": .bool(true)])
        await transfer.waitForStarted("dl-single")
        expectSingleState(try await library(restarted), phase: "downloading")
        transfer.release("dl-single")
        await waitForDownload { restarted.downloadsManager?.records.first?.isPlayable == true }
        expectSingleState(try await library(restarted), phase: "ready")
        restarted.retireDownloadsModel()

        let offline = try makeEpisodeMetadataController(
            container: container, root: baseRoot.appending(path: "single"),
            service: service, transfer: transfer)
        expectSingleState(try await library(offline), phase: "ready")
        offline.retireDownloadsModel()
    }

    @Test
    func wholeSeriesBatchCarriesEachSeasonsEpisodeMetadataFromCreation() async throws {
        let container = try makeContainer()
        let service = ScriptedDownloadService()
        service.setCreatePages([DownloadCreateResponse(items: [
            DownloadEntry(
                id: "dl-101", contentID: "series:severance", episodeID: "episode:101",
                batchID: "show", status: "preparing", revision: 1),
            DownloadEntry(
                id: "dl-601", contentID: "series:severance", episodeID: "episode:601",
                batchID: "show", status: "preparing", revision: 1)
        ], batchID: "show")])
        let seasons = #"""
        {"items":[
          {"content_id":"series:severance-S01","season_number":1,"episode_count":1,"title":"Season 1"},
          {"content_id":"series:severance-S06","season_number":6,"episode_count":1,"title":"Season 6"}
        ]}
        """#
        let firstSeason = #"""
        {"items":[{"content_id":"episode:101","season_number":1,"episode_number":1,
          "title":"Pilot","runtime":42,"files":[{"file_id":"1","resolution":"1080p"}]}]}
        """#
        let lastSeason = #"""
        {"items":[{"content_id":"episode:601","season_number":6,"episode_number":1,
          "title":"Finale","runtime":42,"files":[{"file_id":"2","resolution":"1080p"}]}]}
        """#
        defer { try? FileManager.default.removeItem(at: baseRoot) }
        let controller = try makeEpisodeMetadataController(
            container: container, root: baseRoot.appending(path: "series"),
            service: service)
        try await loadEpisodeMetadataSeries(
            controller, seasonsJSON: seasons,
            episodesBySeason: [1: firstSeason, 6: lastSeason])
        _ = try await controller.handleDownloadsCreate([
            "itemID": .string("series:severance"), "quality": .string("original")
        ])
        let state = try await library(controller)
        expectEpisodeMetadata(
            state.entries.first { $0.downloadID == "dl-101" },
            title: "Pilot", season: 1, episode: 1, phase: "preparing")
        expectEpisodeMetadata(
            state.entries.first { $0.downloadID == "dl-601" },
            title: "Finale", season: 6, episode: 1, phase: "preparing")
        controller.retireDownloadsModel()
    }
}

@MainActor
struct DownloadEpisodeMetadataSyncTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "astrid-episode-sync-\(UUID().uuidString)")

    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
            DownloadReplacementRecord.self, DownloadWaitRecord.self, DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @Test
    func syncedMonitorRowResolvesMetadataFromTheLoadedSeries() async throws {
        let container = try makeContainer()
        let service = ScriptedDownloadService()
        service.setListSnapshot([DownloadEntry(
            id: "dl-sync", contentID: "series:severance", episodeID: "episode:502",
            status: "preparing", revision: 1)])
        defer { try? FileManager.default.removeItem(at: root) }
        let controller = try makeEpisodeMetadataController(
            container: container, root: root, service: service)
        try await loadEpisodeMetadataSeries(
            controller, seasonsJSON: seasonFiveJSON,
            episodesBySeason: [5: seasonFiveEpisodesJSON])
        _ = try await controller.handleDownloadsLibrary(["refresh": .bool(true)])
        await waitForDownload {
            controller.downloadsManager?.records.first?.title == "The Weight (2)"
        }
        let state = try await controller.handleDownloadsLibrary(["refresh": .bool(false)])
        expectEpisodeMetadata(
            state.entries.first { $0.downloadID == "dl-sync" },
            title: "The Weight (2)", season: 5, episode: 2, phase: "preparing")
        controller.retireDownloadsModel()
    }

    @Test
    func legacyEpisodeRowIsRepairedFromItsStoredManifestAfterRestart() async throws {
        let service = ScriptedDownloadService()
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer {
            manager.retire()
            try? FileManager.default.removeItem(at: root)
        }
        let manifest = try downloadTestManifest(
            downloadID: "dl-old", contentID: "series:severance", title: "The Weight (1)",
            type: "episode", episodeID: "episode:501", seriesTitle: "Severance",
            seasonNumber: 5, episodeNumber: 1)
        let entry = DownloadEntry(
            id: "dl-old", contentID: "series:severance", episodeID: "episode:501",
            status: "completed", revision: 1)
        let record = OfflineDownloadRecord(
            serverURL: manager.serverURL, profileID: manager.profileID, entry: entry,
            title: "Severance", subtitle: "Season 5", kind: "episode",
            seriesID: "series:severance", seasonNumber: nil, episodeNumber: nil, phase: .ready)
        record.hasManifest = true
        record.mediaFileName = "media.mp4"
        record.fileSize = 12
        record.bytesDownloaded = 12
        manager.modelContext.insert(record)
        try manager.modelContext.save()
        let mediaURL = manager.store.mediaURL(
            serverURL: manager.serverURL, profileID: manager.profileID,
            downloadID: "dl-old", fileName: "media.mp4")
        try FileManager.default.createDirectory(
            at: mediaURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("0123456789ab".utf8).write(to: mediaURL)
        try manager.store.writeManifest(
            manifest.raw, serverURL: manager.serverURL, profileID: manager.profileID,
            downloadID: "dl-old")

        manager.reloadLocal()
        #expect(record.title == "The Weight (1)")
        #expect(record.seasonNumber == 5)
        #expect(record.episodeNumber == 1)
        #expect(record.subtitle == "Severance · S5 E1")
        #expect(record.isPlayable)
    }
}
