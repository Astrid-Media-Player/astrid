//
//  DownloadQualityChangeBridgeTests.swift
//  AstridTests
//
//  Bridge-level quality choices and explicit replacement commands: the
//  current quality, source-filtered alternatives and cancellation are
//  communicated through typed payloads while the original stays playable.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct QualityChangeTitleClient: TitlePageClient {
    let itemData: Data

    func item(
        itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?
    ) async throws -> TitleDetail {
        try JSONDecoder().decode(TitleDetail.self, from: itemData)
    }
    func seasons(seriesID: String, _ scope: ProfileScope) async throws -> [SeasonSummary] { [] }
    func episodes(seriesID: String, season: Int, _ scope: ProfileScope) async throws -> [EpisodeSummary] { [] }
    func similar(
        itemID: String, _ scope: ProfileScope, limit: Int, posterWidth: Int?
    ) async throws -> [CatalogCard] { [] }
    func setWatched(_ watched: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func incompleteActivity(scope: ProfileScope) async throws -> PlaybackActivity { .unknown }
}

private struct QualityChangeCapabilityReader: DownloadCapabilityReading, Sendable {
    let capability: DownloadCapability
    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability { capability }
}

private struct QualityChangeHomeReader: HomeReading {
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

@MainActor
struct DownloadQualityChangeBridgeTests {
    private let base = URL(string: "http://a.test:8090")!
    private let media = Data("0123456789ab".utf8)

    private func makeController(
        root: URL, service: ScriptedDownloadService, transfer: ScriptedFileTransfer,
        capability: DownloadCapability
    ) async throws -> WebSessionController {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let container = try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
            DownloadReplacementRecord.self, DownloadWaitRecord.self, DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        controller.downloadsCapabilityReader = QualityChangeCapabilityReader(capability: capability)
        controller.downloadsService = service
        controller.downloadsFileTransfer = transfer
        controller.downloadsStore = OfflineDownloadStore(root: root)
        controller.homeModel = HomeModel(
            client: QualityChangeHomeReader(), baseURL: base,
            profile: AccountProfile(
                id: "p1", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true),
            accountName: "laura",
            scope: { [base] in
                ProfileScope(baseURL: base, accessToken: "token", profileID: "p1", profileToken: nil)
            },
            posterWidth: { nil })
        let detailJSON = #"""
        {"content_id":"movie:heat","type":"movie","title":"Heat","year":1995,
         "versions":[{"file_id":"7","resolution":"1080p"}]}
        """#
        let detail = try JSONDecoder().decode(TitleDetail.self, from: Data(detailJSON.utf8))
        let model = TitleDetailModel(
            client: QualityChangeTitleClient(itemData: Data(detailJSON.utf8)),
            itemID: detail.id,
            scope: { [base] in
                ProfileScope(baseURL: base, accessToken: "token", profileID: "p1", profileToken: nil)
            },
            artworkWidths: { .init(poster: nil, backdrop: nil) })
        await model.load()
        controller.titleModels[detail.id] = model
        return controller
    }

    private func seedReadyMovie(
        controller: WebSessionController, service: ScriptedDownloadService
    ) throws -> OfflineDownloadRecord {
        let manager = try #require(controller.makeDownloadsManagerIfNeeded())
        let entry = DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "ready",
            quality: "original", revision: 1)
        let record = OfflineDownloadRecord(
            serverURL: base.absoluteString, profileID: "p1", entry: entry,
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready)
        record.hasManifest = true
        record.mediaFileName = "Heat (1995).mp4"
        record.fileSize = Int64(media.count)
        record.bytesDownloaded = Int64(media.count)
        record.durationSeconds = 3600
        controller.modelContext.insert(record)
        try controller.modelContext.save()
        let mediaURL = manager.store.mediaURL(
            serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1",
            fileName: "Heat (1995).mp4")
        try FileManager.default.createDirectory(
            at: mediaURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try media.write(to: mediaURL)
        manager.reloadLocal()
        return record
    }

    private func capability(_ presets: [String]) -> DownloadCapability {
        let options = presets.map { preset in
            preset == "original"
                ? DownloadQualityOption(preset: preset)
                : DownloadQualityOption(
                    preset: preset, bitrateKbps: preset == "20mbps" ? 20000 : 10000,
                    maxHeight: preset == "20mbps" ? 2160 : 1080)
        }
        return managerCapability {
            $0.qualityPresets = presets
            $0.qualityOptions = options
        }
    }

    @Test
    func qualityOptionsIdentifyCurrentQualityAndFilterUnsupportedAlternatives() async throws {
        let root = FileManager.default.temporaryDirectory.appending(
            path: "astrid-quality-bridge-options-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let controller = try await makeController(
            root: root, service: service, transfer: ScriptedFileTransfer(),
            capability: capability(["original", "20mbps", "10mbps"]))
        _ = try seedReadyMovie(controller: controller, service: service)

        let options = try await controller.handleDownloadsQualityOptions([
            "downloadID": .string("dl-1")
        ])
        #expect(options.schema == "downloads.qualityOptions.v1")
        #expect(options.downloadID == "dl-1")
        #expect(options.currentQuality.preset == "original")
        #expect(options.runtimeSeconds == 3600)
        #expect(options.canChange)
        #expect(options.qualityChoices.first { $0.preset == "20mbps" }?.available == false)
        #expect(options.qualityChoices.first { $0.preset == "20mbps" }?.reason == .sourceResolution)
        #expect(options.qualityChoices.first { $0.preset == "10mbps" }?.available == true)
        #expect(options.qualityChoices.first { $0.preset == "10mbps" }?.maxHeight == 1080)
        controller.retireDownloadsModel()
    }

    @Test
    func changeQualityRejectsUnsupportedQualityThenStartsAndCancelsReplacement() async throws {
        let root = FileManager.default.temporaryDirectory.appending(
            path: "astrid-quality-bridge-change-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let controller = try await makeController(
            root: root, service: service, transfer: transfer,
            capability: capability(["original", "20mbps", "10mbps"]))
        _ = try seedReadyMovie(controller: controller, service: service)

        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleDownloadsChangeQuality([
                "downloadID": .string("dl-1"), "quality": .string("20mbps")
            ])
        }
        #expect(service.createRequests.isEmpty)

        service.setCreatePages([DownloadCreateResponse(items: [
            DownloadEntry(
                id: "dl-1", contentID: "movie:heat", status: "preparing",
                quality: "10mbps", effectiveQuality: "10mbps",
                deliveryFormat: "transcode", targetBitrateKbps: 10000, revision: 2)
        ])])
        let changed = try await controller.handleDownloadsChangeQuality([
            "downloadID": .string("dl-1"), "quality": .string("10mbps")
        ])
        let entry = try #require(changed.entries.first)
        #expect(entry.isPlayable)
        #expect(entry.quality == "original")
        #expect(entry.replacement?.state == "preparing")
        #expect(entry.replacement?.quality == "10mbps")
        let sent = try #require(service.createRequests.first?.0)
        #expect(sent.expectedRevision == 1)
        #expect(sent.expectedDownloadID == "dl-1")
        #expect(sent.quality == "10mbps")

        let cancelled = try await controller.handleDownloadsCancelQualityChange([
            "downloadID": .string("dl-1")
        ])
        let cancelledEntry = try #require(cancelled.entries.first)
        #expect(cancelledEntry.isPlayable)
        #expect(cancelledEntry.quality == "original")
        #expect(cancelledEntry.replacement?.state == "cancelled")
        controller.retireDownloadsModel()
    }
}
