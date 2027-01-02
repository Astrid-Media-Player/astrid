//
//  DownloadMissingReconciliationTests.swift
//  AstridTests
//
//  Missing completed files must remain missing (never auto-re-downloaded by
//  sync, wake or restart) until the viewer explicitly downloads them again;
//  temporarily unavailable external storage keeps completed records playable
//  and untouched.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct ReconciliationCapabilityReader: DownloadCapabilityReading, Sendable {
    let capability: DownloadCapability
    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability { capability }
}

private struct ReconciliationHomeReading: HomeReading {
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
struct DownloadMissingReconciliationTests {
    private let base = URL(string: "http://a.test:8090")!
    private let media = Data("0123456789ab".utf8)

    private func tempRoot(_ label: String) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "astrid-\(label)-\(UUID().uuidString)")
    }

    private func container() throws -> ModelContainer {
        try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self,
            DownloadWaitRecord.self,
            DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    private func controller(
        context: ModelContext, root: URL,
        service: ScriptedDownloadService, transfer: ScriptedFileTransfer
    ) -> WebSessionController {
        let controller = WebSessionController(modelContext: context, openExternal: { _ in })
        controller.downloadsCapabilityReader = ReconciliationCapabilityReader(
            capability: managerCapability())
        controller.downloadsService = service
        controller.downloadsFileTransfer = transfer
        controller.downloadsStore = OfflineDownloadStore(root: root)
        controller.homeModel = HomeModel(
            client: ReconciliationHomeReading(), baseURL: base,
            profile: AccountProfile(
                id: "p1", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false,
                isPrimary: true),
            accountName: "laura",
            scope: { [base] in
                ProfileScope(baseURL: base, accessToken: "token", profileID: "p1", profileToken: nil)
            },
            posterWidth: { nil })
        return controller
    }

    private func makeService() throws -> ScriptedDownloadService {
        let service = ScriptedDownloadService()
        service.setListSnapshot([DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)])
        service.setManifest(
            try downloadTestManifest(downloadID: "dl-1", expectedBytes: Int64(media.count)),
            for: "dl-1")
        return service
    }

    private func completeDownload(
        controller: WebSessionController, service: ScriptedDownloadService,
        transfer: ScriptedFileTransfer
    ) async throws -> (record: OfflineDownloadRecord, mediaURL: URL) {
        transfer.setBody(media, for: "dl-1")
        let manager = try #require(controller.makeDownloadsManagerIfNeeded())
        manager.sync()
        await waitForDownload {
            manager.storedRecord("dl-1")?.isPlayable == true
                && manager.storedRecord("dl-1")?.hasReportedCompletion == true
        }
        let record = try #require(manager.storedRecord("dl-1"))
        let mediaURL = try #require(manager.localMediaURL(downloadID: "dl-1"))
        return (record, mediaURL)
    }

    private func waitForSync(
        manager: DownloadManager, service: ScriptedDownloadService, from previousLists: Int
    ) async {
        await waitForDownload {
            service.listCursors.count > previousLists && !manager.isSyncing
        }
    }

    @Test
    func missingCompletedFileStaysMissingAcrossReloadSyncAndWake() async throws {
        let root = tempRoot("missing")
        defer { try? FileManager.default.removeItem(at: root) }
        let modelContainer = try container()
        let service = try makeService()
        let transfer = ScriptedFileTransfer()
        let first = controller(
            context: ModelContext(modelContainer), root: root, service: service, transfer: transfer)
        let seeded = try await completeDownload(
            controller: first, service: service, transfer: transfer)
        let manager = try #require(first.downloadsManager)
        #expect(transfer.calls.count == 1)

        try FileManager.default.removeItem(at: seeded.mediaURL)
        let library = try await first.handleDownloadsLibrary(["refresh": .bool(false)])
        let missing = try #require(library.entries.first)
        #expect(missing.phase == "missing")
        #expect(!missing.isPlayable)
        #expect(missing.bytesDownloaded == 0)
        #expect(missing.errorMessage?.contains("removed") == true)
        #expect(manager.localMediaURL(downloadID: "dl-1") == nil)
        #expect(manager.offlinePlaybackData(downloadID: "dl-1") == nil)
        #expect(transfer.calls.count == 1)

        let listCount = service.listCursors.count
        manager.sync()
        await waitForSync(manager: manager, service: service, from: listCount)
        #expect(manager.storedRecord("dl-1")?.phase == .missing)
        #expect(manager.storedRecord("dl-1")?.isPlayable == false)
        #expect(transfer.calls.count == 1)
        manager.handleWake()
        await waitForSync(manager: manager, service: service, from: service.listCursors.count - 1)
        #expect(manager.storedRecord("dl-1")?.phase == .missing)
        #expect(transfer.calls.count == 1)
        first.retireDownloadsModel()
    }

    @Test
    func restartKeepsMissingFileNonTransferringAndExplicitCreateRedownloads() async throws {
        let root = tempRoot("missing-restart")
        defer { try? FileManager.default.removeItem(at: root) }
        let modelContainer = try container()
        let service = try makeService()
        let transfer = ScriptedFileTransfer()
        let first = controller(
            context: ModelContext(modelContainer), root: root, service: service, transfer: transfer)
        let seeded = try await completeDownload(
            controller: first, service: service, transfer: transfer)
        let firstManager = try #require(first.downloadsManager)
        try FileManager.default.removeItem(at: seeded.mediaURL)
        firstManager.reloadLocal()
        #expect(firstManager.storedRecord("dl-1")?.phase == .missing)
        first.retireDownloadsModel()
        let restartedService = try makeService()
        let restartedTransfer = ScriptedFileTransfer()
        restartedTransfer.setBody(media, for: "dl-1")
        let restarted = controller(
            context: ModelContext(modelContainer), root: root,
            service: restartedService, transfer: restartedTransfer)
        let restartedManager = try #require(restarted.makeDownloadsManagerIfNeeded())
        #expect(restartedManager.storedRecord("dl-1")?.phase == .missing)
        #expect(restartedManager.storedRecord("dl-1")?.isPlayable == false)
        let restartedListCount = restartedService.listCursors.count
        restartedManager.sync()
        await waitForSync(
            manager: restartedManager, service: restartedService, from: restartedListCount)
        #expect(restartedManager.storedRecord("dl-1")?.phase == .missing)
        #expect(restartedTransfer.calls.isEmpty)
        let restartedLibrary = try await restarted.handleDownloadsLibrary(["refresh": .bool(false)])
        #expect(restartedLibrary.entries.first?.phase == "missing")
        #expect(restartedLibrary.entries.first?.isPlayable == false)

        let command = DownloadCreateCommand(
            contentID: "movie:heat", episodeID: nil, mediaFileID: nil,
            quality: "original", series: false, seasonNumber: nil,
            facts: DownloadItemFacts(
                title: "Heat", subtitle: nil, kind: "movie",
                seriesID: nil, seasonNumber: nil, episodeNumber: nil))
        let outcome = try await restartedManager.createDownload(command)
        #expect(outcome.items.map(\.id) == ["dl-1"])
        #expect(restartedService.createRequests.isEmpty)
        await waitForDownload {
            restartedManager.storedRecord("dl-1")?.isPlayable == true
        }
        let restored = try #require(restartedManager.storedRecord("dl-1"))
        #expect(restored.phase == .ready)
        #expect(restored.errorMessage == nil)
        #expect(FileManager.default.fileExists(
            atPath: try #require(restartedManager.localMediaURL(downloadID: "dl-1")).path))
        #expect(restartedTransfer.calls.count == 1)
        restarted.retireDownloadsModel()
    }

    @Test
    func explicitRetryReDownloadsMissingMediaUsingExistingServerRow() async throws {
        let root = tempRoot("retry")
        defer { try? FileManager.default.removeItem(at: root) }
        let modelContainer = try container()
        let service = try makeService()
        let transfer = ScriptedFileTransfer()
        let controller = controller(
            context: ModelContext(modelContainer), root: root, service: service, transfer: transfer)
        let seeded = try await completeDownload(
            controller: controller, service: service, transfer: transfer)
        let manager = try #require(controller.downloadsManager)
        try FileManager.default.removeItem(at: seeded.mediaURL)
        manager.reloadLocal()
        #expect(manager.storedRecord("dl-1")?.phase == .missing)

        let state = try await controller.handleDownloadsRetry(["downloadID": .string("dl-1")])
        #expect(state.entries.first?.phase != "missing")
        await waitForDownload { manager.storedRecord("dl-1")?.isPlayable == true }
        #expect(manager.storedRecord("dl-1")?.phase == .ready)
        #expect(transfer.calls.count == 2)
        #expect(service.createRequests.isEmpty)
        #expect(service.deleted.isEmpty)
        controller.retireDownloadsModel()
    }

    @Test
    func legacyFailedMissingRowIsReclassifiedAndNeverAutoTransferred() async throws {
        let root = tempRoot("legacy-missing")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let modelContainer = try container()
        let service = try makeService()
        let transfer = ScriptedFileTransfer()
        let controller = controller(
            context: ModelContext(modelContainer), root: root, service: service, transfer: transfer)
        let manager = try #require(controller.makeDownloadsManagerIfNeeded())
        let entry = DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")
        let record = OfflineDownloadRecord(
            serverURL: base.absoluteString, profileID: "p1", entry: entry,
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .failed)
        record.hasManifest = true
        record.mediaFileName = "Heat (1995).mp4"
        record.fileSize = Int64(media.count)
        record.errorMessage = "The downloaded file is missing from this Mac."
        controller.modelContext.insert(record)
        try controller.modelContext.save()
        manager.reloadLocal()
        #expect(manager.storedRecord("dl-1")?.phase == .missing)
        let listCount = service.listCursors.count
        manager.sync()
        await waitForSync(manager: manager, service: service, from: listCount)
        #expect(manager.storedRecord("dl-1")?.phase == .missing)
        #expect(transfer.calls.isEmpty)
        controller.retireDownloadsModel()
    }

    @Test
    func unavailableExternalStoragePreservesCompletedRecordWithoutMarkingMissing() async throws {
        let root = tempRoot("external-missing")
        let parked = tempRoot("external-parked")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: parked)
        }
        let modelContainer = try container()
        let service = try makeService()
        let transfer = ScriptedFileTransfer()
        let controller = controller(
            context: ModelContext(modelContainer), root: root, service: service, transfer: transfer)
        let seeded = try await completeDownload(
            controller: controller, service: service, transfer: transfer)
        let manager = try #require(controller.downloadsManager)
        #expect(transfer.calls.count == 1)

        try FileManager.default.moveItem(at: root, to: parked)
        manager.reloadLocal()
        #expect(!manager.isStorageAvailable)
        #expect(manager.storedRecord("dl-1")?.phase == .ready)
        #expect(manager.storedRecord("dl-1")?.isPlayable == true)
        #expect(manager.storedRecord("dl-1")?.errorMessage == nil)
        let listCount = service.listCursors.count
        manager.sync()
        await waitForSync(manager: manager, service: service, from: listCount)
        #expect(manager.storedRecord("dl-1")?.phase == .ready)
        #expect(transfer.calls.count == 1)
        let state = controller.downloadsLibraryState(manager)
        #expect(state.storageAvailable == false)
        #expect(state.entries.first?.isPlayable == true)
        #expect(state.entries.first?.phase == "ready")

        try FileManager.default.moveItem(at: parked, to: root)
        manager.reloadLocal()
        #expect(manager.isStorageAvailable)
        #expect(manager.storedRecord("dl-1")?.phase == .ready)
        #expect(manager.storedRecord("dl-1")?.isPlayable == true)
        #expect(FileManager.default.fileExists(atPath: seeded.mediaURL.path))
        #expect(transfer.calls.count == 1)
        controller.retireDownloadsModel()
    }

    @Test
    func interruptedDeletionTombstoneCleansArtifactsAfterRestartIdempotently() async throws {
        let root = tempRoot("tombstone-restart")
        defer { try? FileManager.default.removeItem(at: root) }
        let modelContainer = try container()
        let service = try makeService()
        let transfer = ScriptedFileTransfer()
        let first = controller(
            context: ModelContext(modelContainer), root: root, service: service, transfer: transfer)
        let seeded = try await completeDownload(
            controller: first, service: service, transfer: transfer)
        let manager = try #require(first.downloadsManager)
        let record = try #require(manager.storedRecord("dl-1"))
        record.phase = .revoked
        record.pendingDelete = true
        record.bytesDownloaded = 0
        record.mediaFileName = nil
        record.hasManifest = false
        record.hasReportedCompletion = false
        #expect(manager.saveContext())
        #expect(FileManager.default.fileExists(atPath: seeded.mediaURL.path))
        first.retireDownloadsModel()

        let restarted = controller(
            context: ModelContext(modelContainer), root: root, service: service, transfer: transfer)
        let restartedManager = try #require(restarted.makeDownloadsManagerIfNeeded())
        let listCount = service.listCursors.count
        restartedManager.sync()
        await waitForSync(manager: restartedManager, service: service, from: listCount)
        await waitForDownload {
            service.deleted == ["dl-1"] && restartedManager.storedRecord("dl-1") == nil
        }
        #expect(!FileManager.default.fileExists(atPath: seeded.mediaURL.path))
        #expect(!FileManager.default.fileExists(
            atPath: restartedManager.store.directory(
                serverURL: restartedManager.serverURL, profileID: restartedManager.profileID,
                downloadID: "dl-1").path))

        service.setListSnapshot([])
        let secondListCount = service.listCursors.count
        restartedManager.sync()
        await waitForSync(manager: restartedManager, service: service, from: secondListCount)
        #expect(service.deleted == ["dl-1"])
        #expect(restartedManager.storedRecord("dl-1") == nil)
        restarted.retireDownloadsModel()
    }
}
