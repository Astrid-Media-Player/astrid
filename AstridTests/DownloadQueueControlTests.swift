//
//  DownloadQueueControlTests.swift
//  AstridTests
//
//  Queue prioritisation, global pause/resume, wake recovery and throttled
//  offline progress reconciliation.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@Suite("Download queue controls and lifecycle")
@MainActor
struct DownloadQueueControlTests {
    private func makeRoot() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    private func insertRecord(
        _ manager: DownloadManager, id: String, createdAt: String,
        phase: OfflineDownloadPhase, serverStatus: String = "ready"
    ) throws -> OfflineDownloadRecord {
        let entry = DownloadEntry(
            id: id, contentID: "movie:\(id)", status: serverStatus,
            createdAt: createdAt)
        let record = OfflineDownloadRecord(
            serverURL: manager.serverURL, profileID: manager.profileID, entry: entry,
            title: id, subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: phase)
        manager.modelContext.insert(record)
        return record
    }

    @Test
    func priorityMovesARecordToTheFrontAndPersistsAcrossReload() throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = try makeTestDownloadManager(
            root: root, service: ScriptedDownloadService())
        defer { manager.retire() }
        try insertRecord(manager, id: "dl-1", createdAt: "2026-01-01T00:00:01.000Z", phase: .waiting)
        try insertRecord(manager, id: "dl-2", createdAt: "2026-01-01T00:00:02.000Z", phase: .waiting)
        try insertRecord(manager, id: "dl-3", createdAt: "2026-01-01T00:00:03.000Z", phase: .waiting)
        try manager.modelContext.save()
        manager.reloadLocal()
        #expect(manager.orderedQueue().map(\.downloadID) == ["dl-1", "dl-2", "dl-3"])
        #expect(manager.queuePositions()["dl-2"] == 2)

        manager.prioritizeTransfer("dl-3")
        #expect(manager.orderedQueue().map(\.downloadID) == ["dl-3", "dl-1", "dl-2"])
        #expect(manager.queuePositions()["dl-3"] == 1)
        let state = WebDownloadsLibraryState(manager)
        #expect(state.entries.first { $0.downloadID == "dl-3" }?.queuePosition == 1)

        manager.reloadLocal()
        #expect(manager.orderedQueue().map(\.downloadID) == ["dl-3", "dl-1", "dl-2"])
        #expect(manager.queuePriorities["dl-3"] == -1)

        manager.prioritizeTransfer("dl-2")
        #expect(manager.orderedQueue().map(\.downloadID) == ["dl-2", "dl-3", "dl-1"])
        // Only waiting rows can be prioritised.
        manager.prioritizeTransfer("missing")
        #expect(manager.orderedQueue().count == 3)
    }

    @Test
    func pauseAllAndResumeAllKeepPartialStatesAndRespectPreparation() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = try makeTestDownloadManager(
            root: root, service: ScriptedDownloadService())
        defer { manager.retire() }
        try insertRecord(
            manager, id: "waiting", createdAt: "2026-01-01T00:00:01.000Z",
            phase: .waiting, serverStatus: "preparing")
        try insertRecord(
            manager, id: "preparing", createdAt: "2026-01-01T00:00:02.000Z",
            phase: .preparing, serverStatus: "preparing")
        try insertRecord(
            manager, id: "downloading", createdAt: "2026-01-01T00:00:03.000Z",
            phase: .downloading, serverStatus: "ready")
        let ready = try insertRecord(
            manager, id: "ready", createdAt: "2026-01-01T00:00:04.000Z",
            phase: .ready, serverStatus: "completed")
        ready.hasManifest = true
        ready.mediaFileName = "media.mp4"
        let readyURL = manager.store.mediaURL(
            serverURL: manager.serverURL, profileID: manager.profileID,
            downloadID: "ready", fileName: "media.mp4")
        try FileManager.default.createDirectory(
            at: readyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("0123456789ab".utf8).write(to: readyURL)
        try manager.modelContext.save()
        manager.reloadLocal()

        await manager.pauseAllDownloads()
        #expect(manager.storedRecord("waiting")?.phase == .paused)
        #expect(manager.storedRecord("preparing")?.phase == .paused)
        #expect(manager.storedRecord("downloading")?.phase == .paused)
        #expect(manager.storedRecord("downloading")?.errorMessage == nil)
        #expect(manager.storedRecord("ready")?.phase == .ready)

        await manager.resumeAllDownloads()
        // Rows the server was still preparing return to that state.
        #expect(manager.storedRecord("preparing")?.phase == .preparing)
        #expect(manager.storedRecord("waiting")?.phase == .preparing)
        await manager.pauseAllDownloads()
        #expect(manager.storedRecord("waiting")?.phase == .paused)
    }

    @Test
    func wakeRestartsPersistedDownloadsFromTheirPartialFiles() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.setManifest(try downloadTestManifest(downloadID: "dl-1", expectedBytes: 12), for: "dl-1")
        service.setListSnapshot([DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")])
        let transfer = ScriptedFileTransfer()
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        let record = try insertRecord(
            manager, id: "dl-1", createdAt: "2026-01-01T00:00:01.000Z",
            phase: .downloading, serverStatus: "ready")
        record.hasManifest = true
        try manager.modelContext.save()
        try manager.store.ensureDirectory(
            serverURL: manager.serverURL, profileID: manager.profileID, downloadID: "dl-1")
        try manager.store.writeManifest(
            service.manifestResponses["dl-1"]?.raw ?? Data(),
            serverURL: manager.serverURL, profileID: manager.profileID, downloadID: "dl-1")
        try Data("0123".utf8).write(to: manager.store.partialURL(
            serverURL: manager.serverURL, profileID: manager.profileID, downloadID: "dl-1"))

        manager.prepareForSleep()
        manager.handleWake()
        await waitForDownload { manager.storedRecord("dl-1")?.isPlayable == true }
        #expect(manager.storedRecord("dl-1")?.phase == .ready)
        #expect(transfer.calls.first?.1 == 4)
        manager.prepareForTermination()
        #expect(manager.records.count == 1)
    }

    @Test
    func offlineProgressThrottlesBurstsAndNeverDropsANewerSample() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let scope = ProfileScope(
            baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
            profileID: "p1", profileToken: nil)
        let container = try ModelContainer(
            for: OfflineDownloadRecord.self, OfflineProgressRecord.self, DownloadSubscriptionRecord.self,
            DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self, DownloadWaitRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let manager = DownloadManager(
            serverURL: scope.baseURL.absoluteString, profileID: "p1",
            modelContext: ModelContext(container), scope: { scope },
            capability: { DownloadPolicy(capability: managerCapability()) },
            service: service, fileTransfer: ScriptedFileTransfer(),
            store: OfflineDownloadStore(root: root), sleep: { _ in })
        defer { manager.retire() }
        var libraryEvents = 0
        manager.onChange = { libraryEvents += 1 }

        manager.queueProgress(mediaItemID: "movie:heat", positionSeconds: 10, durationSeconds: 120)
        await waitForDownload { service.progressBatches.count == 1 }
        manager.queueProgress(mediaItemID: "movie:heat", positionSeconds: 20, durationSeconds: 120)
        manager.queueProgress(mediaItemID: "movie:heat", positionSeconds: 30, durationSeconds: 120)
        await waitForDownload { service.progressBatches.count == 2 }
        #expect(service.progressBatches.last?.first?.positionMs == 30_000)
        #expect(manager.pendingProgressCount == 0)
        #expect(libraryEvents <= 4)

        manager.queueProgress(
            mediaItemID: "movie:heat", positionSeconds: 42, durationSeconds: 120, immediate: true)
        await waitForDownload { service.progressBatches.count == 3 }
        manager.prepareForTermination()
        let rows = try manager.modelContext.fetch(FetchDescriptor<OfflineProgressRecord>())
        #expect(rows.first?.positionMs == 42_000)
    }

    @Test
    func progressUpdatedDuringAFlushIsSentAgainInsteadOfCleared() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let scope = ProfileScope(
            baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
            profileID: "p1", profileToken: nil)
        service.progressSync = { items, _ in
            try await Task.sleep(for: .milliseconds(120))
            return DownloadProgressSyncResponse(items: items.enumerated().map { index, item in
                DownloadProgressSyncResult(
                    index: index, mediaItemID: item.mediaItemID, status: "success")
            })
        }
        let container = try ModelContainer(
            for: OfflineDownloadRecord.self, OfflineProgressRecord.self, DownloadSubscriptionRecord.self,
            DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self, DownloadWaitRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let manager = DownloadManager(
            serverURL: scope.baseURL.absoluteString, profileID: "p1",
            modelContext: ModelContext(container), scope: { scope },
            capability: { DownloadPolicy(capability: managerCapability()) },
            service: service, fileTransfer: ScriptedFileTransfer(),
            store: OfflineDownloadStore(root: root), sleep: { _ in })
        defer { manager.retire() }

        manager.queueProgress(
            mediaItemID: "movie:heat", positionSeconds: 10, durationSeconds: 120, immediate: true)
        await waitForDownload { service.progressBatches.count == 1 }
        try await Task.sleep(for: .milliseconds(15))
        manager.queueProgress(
            mediaItemID: "movie:heat", positionSeconds: 25, durationSeconds: 120, immediate: true)
        await waitForDownload {
            service.progressBatches.count == 2 && manager.pendingProgressCount == 0
        }
        #expect(service.progressBatches[0].first?.positionMs == 10_000)
        #expect(service.progressBatches[1].first?.positionMs == 25_000)
        #expect(manager.pendingProgressCount == 0)
        let rows = try manager.modelContext.fetch(FetchDescriptor<OfflineProgressRecord>())
        #expect(rows.first?.pending == false)
        #expect(rows.first?.positionMs == 25_000)
    }
    @Test
    func queuedOfflineProgressFlushesWhenConnectivityReturns() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.progressError = .network(URLError(.notConnectedToInternet))
        let manager = try makeTestDownloadManager(
            root: root, service: service)
        defer { manager.retire() }
        manager.queueProgress(
            mediaItemID: "movie:heat", positionSeconds: 42, durationSeconds: 120, immediate: true)
        await waitForDownload {
            manager.pendingProgressCount == 1 && service.progressBatches.count == 1
        }
        #expect(service.progressBatches.count == 1)

        service.progressError = nil
        manager.refreshAll()
        await waitForDownload {
            manager.pendingProgressCount == 0 && service.progressBatches.count == 2
        }
        #expect(service.progressBatches.last?.first?.positionMs == 42_000)
        let rows = try manager.modelContext.fetch(FetchDescriptor<OfflineProgressRecord>())
        #expect(rows.first?.pending == false)
        #expect(rows.first?.positionMs == 42_000)
    }

    @Test
    func rateLimitMessagesDistinguishConcurrencyPeriodAndUnrelatedOperations() {
        let concurrent = SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/rate_limited",
            title: "Too many requests", status: 429,
            detail: "concurrent download limit reached", instance: "")
        let period = SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/rate_limited",
            title: "Too many requests", status: 429,
            detail: "download period limit reached", instance: "")
        let concurrentCreate = DownloadManager.message(
            for: SiloAPIError.problem(concurrent), context: .create)
        #expect(concurrentCreate.contains("maximum number of downloads"))
        #expect(concurrentCreate.contains("Wait for existing downloads"))
        let periodCreate = DownloadManager.message(
            for: SiloAPIError.problem(period), context: .create)
        #expect(periodCreate.contains("download limit"))
        #expect(periodCreate.contains("Try again later"))
        let registry = DownloadManager.message(
            for: SiloAPIError.problem(concurrent), context: .registry)
        #expect(registry.contains("busy"))
        #expect(!registry.contains("maximum number of downloads"))
        #expect(!concurrentCreate.contains("Silo"))
    }

    @Test
    func duplicateCreateRequestsInFlightAreRejectedBeforeSendingTwice() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.createDelay = .milliseconds(60)
        service.setCreatePages([DownloadCreateResponse(items: [
            DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "preparing")
        ])])
        service.setListSnapshot([DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "preparing")])
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }
        let command = DownloadCreateCommand(
            contentID: "movie:heat", episodeID: nil, mediaFileID: nil, quality: "original",
            series: false, seasonNumber: nil,
            facts: DownloadItemFacts(
                title: "Heat", subtitle: nil, kind: "movie",
                seriesID: nil, seasonNumber: nil, episodeNumber: nil))
        let first = Task { try await manager.createDownload(command) }
        try await Task.sleep(for: .milliseconds(10))
        await #expect(throws: DownloadActionFailure.self) {
            _ = try await manager.createDownload(command)
        }
        _ = try await first.value
        #expect(service.createRequests.count == 1)
    }

}
