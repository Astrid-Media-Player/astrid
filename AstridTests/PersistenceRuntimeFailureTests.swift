import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct RuntimePersistenceError: Error {}

@MainActor
struct PersistenceRuntimeFailureTests {
    private func makeRoot() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    private func subscriptionFixture() -> DownloadSubscription {
        DownloadSubscription(
            id: "sub-1", seriesID: "series:severance", mode: "all", seasonNumbers: [],
            targetSeason: nil, deleteWatched: false, maxStorageBytes: 0,
            quality: "original", active: true,
            createdAt: "2026-01-01T00:00:00Z", updatedAt: "2026-01-01T00:00:00Z",
            etag: "\"etag-1\"")
    }

    @Test
    func failedProgressSaveRollsBackAndReportsError() throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }
        manager.saveHandler = { _ in throw RuntimePersistenceError() }

        manager.queueProgress(
            mediaItemID: "movie:heat", positionSeconds: 42, durationSeconds: 120,
            immediate: true)

        #expect(manager.lastError != nil)
        #expect(!manager.modelContext.hasChanges)
        #expect(manager.pendingProgressCount == 0)
        #expect(service.progressBatches.isEmpty)
        let rows = try manager.modelContext.fetch(FetchDescriptor<OfflineProgressRecord>())
        #expect(rows.isEmpty)
        #expect(
            AstridDiagnosticIssueLog.shared.snapshot().contains {
                $0.code == .persistenceSaveFailure
            })
    }

    @Test
    func failedDeleteTombstoneSavePreservesDownloadAndMediaFile() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }
        let entry = DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")
        let record = OfflineDownloadRecord(
            serverURL: manager.serverURL, profileID: manager.profileID, entry: entry,
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready)
        record.mediaFileName = "Heat.mp4"
        record.hasManifest = true
        record.bytesDownloaded = 12
        record.fileSize = 12
        manager.modelContext.insert(record)
        try manager.modelContext.save()
        let mediaURL = manager.store.mediaURL(
            serverURL: manager.serverURL, profileID: manager.profileID,
            downloadID: "dl-1", fileName: "Heat.mp4")
        try FileManager.default.createDirectory(
            at: mediaURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("0123456789ab".utf8).write(to: mediaURL)
        manager.reloadLocal()
        #expect(manager.storedRecord("dl-1") != nil)

        manager.saveHandler = { _ in throw RuntimePersistenceError() }
        await manager.deleteDownload("dl-1")

        #expect(manager.lastError != nil)
        #expect(service.deleted.isEmpty)
        #expect(manager.storedRecord("dl-1")?.phase == .ready)
        #expect(FileManager.default.fileExists(atPath: mediaURL.path))
        #expect(!manager.modelContext.hasChanges)
    }

    @Test
    func failedSubscriptionCreateThrowsAndRollsBack() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.setCreatedSubscription(subscriptionFixture())
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }
        manager.saveHandler = { _ in throw RuntimePersistenceError() }
        let command = DownloadSubscriptionCreateCommand(
            seriesID: "series:severance", seriesTitle: "Severance", mode: "all",
            seasonNumbers: [], deleteWatched: false, maxStorageBytes: 0, quality: nil)

        await #expect(throws: DownloadActionFailure.self) {
            try await manager.createSubscription(command)
        }

        #expect(manager.lastError != nil)
        #expect(manager.subscriptions.isEmpty)
        #expect(!manager.modelContext.hasChanges)
        #expect(
            try manager.modelContext.fetchCount(FetchDescriptor<DownloadSubscriptionRecord>()) == 0)
    }

    @Test
    func committedDownloadStateIsVisibleToAFreshContainerWithoutTerminationHook() throws {
        let directory = try PersistenceTestSupport.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appending(path: "downloads.store")
        let schema = Schema([
            OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
            DownloadReplacementRecord.self, DownloadWaitRecord.self
        ])
        let firstConfiguration = ModelConfiguration(schema: schema, url: storeURL)
        let firstContainer = try ModelContainer(
            for: schema, configurations: [firstConfiguration])
        let scope = ProfileScope(
            baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
            profileID: "p1", profileToken: nil)
        let manager = DownloadManager(
            serverURL: scope.baseURL.absoluteString, profileID: "p1",
            modelContext: ModelContext(firstContainer), scope: { nil },
            capability: { DownloadPolicy(capability: managerCapability()) },
            service: ScriptedDownloadService(), fileTransfer: ScriptedFileTransfer(),
            store: OfflineDownloadStore(root: directory.appending(path: "files")),
            sleep: { _ in })
        let entry = DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")
        let record = OfflineDownloadRecord(
            serverURL: manager.serverURL, profileID: manager.profileID, entry: entry,
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready)
        manager.modelContext.insert(record)
        #expect(manager.saveContext())
        manager.queueProgress(
            mediaItemID: "movie:heat", positionSeconds: 42, durationSeconds: 120,
            immediate: true)
        #expect(manager.lastError == nil)

        // Simulate abrupt termination: no retire()/prepareForTermination() call;
        // a new container opened against the same file must see committed rows.
        let secondConfiguration = ModelConfiguration(schema: schema, url: storeURL)
        let secondContainer = try ModelContainer(
            for: schema, configurations: [secondConfiguration])
        let secondContext = ModelContext(secondContainer)
        let records = try secondContext.fetch(FetchDescriptor<OfflineDownloadRecord>())
        let progress = try secondContext.fetch(FetchDescriptor<OfflineProgressRecord>())
        #expect(records.map(\.downloadID) == ["dl-1"])
        #expect(records.first?.phase == .ready)
        #expect(progress.first?.positionMs == 42_000)
        #expect(progress.first?.pending == true)
    }

    @Test
    func failedProgressAcknowledgementSaveKeepsPositionPendingForRetry() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.progressSync = { items, _ in
            try await Task.sleep(for: .milliseconds(80))
            return DownloadProgressSyncResponse(items: items.enumerated().map { index, item in
                DownloadProgressSyncResult(
                    index: index, mediaItemID: item.mediaItemID, status: "success")
            })
        }
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }

        manager.queueProgress(
            mediaItemID: "movie:heat", positionSeconds: 42, durationSeconds: 120,
            immediate: true)
        await waitForDownload { service.progressBatches.count == 1 }
        manager.saveHandler = { _ in throw RuntimePersistenceError() }
        await waitForDownload { manager.progressTask == nil }
        try await Task.sleep(for: .milliseconds(20))

        #expect(manager.lastError != nil)
        let rows = try manager.modelContext.fetch(FetchDescriptor<OfflineProgressRecord>())
        #expect(rows.count == 1)
        #expect(rows.first?.positionMs == 42_000)
        #expect(rows.first?.pending == true)
        #expect(manager.pendingProgressCount == 1)
    }
}
