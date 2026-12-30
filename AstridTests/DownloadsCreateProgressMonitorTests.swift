//
//  DownloadsCreateProgressMonitorTests.swift
//  AstridTests
//
//  Creation pages, queued offline progress and series monitors for the
//  download manager. Split from DownloadsManagerTests to stay within the
//  type-body lint limit.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private func subscriptionFixture(
    id: String = "sub-1", seriesID: String = "series:severance",
    mode: String = "latest_season", target: Int? = nil, active: Bool = true, etag: String = "\"etag-1\""
) -> DownloadSubscription {
    DownloadSubscription(
        id: id, seriesID: seriesID, mode: mode, seasonNumbers: [], targetSeason: target,
        deleteWatched: false, maxStorageBytes: 0, quality: "original", active: active,
        createdAt: "2026-01-01T00:00:00Z", updatedAt: "2026-01-01T00:00:00Z", etag: etag)
}

@MainActor
struct DownloadsCreateProgressMonitorTests {
    private let root: URL

    init() {
        root = FileManager.default.temporaryDirectory.appending(path: "astrid-downloads-extra-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func makeManager(
        service: ScriptedDownloadService,
        transfer: ScriptedFileTransfer = ScriptedFileTransfer(),
        capability: DownloadCapability = managerCapability(),
        autoRetry: Bool = false
    ) throws -> DownloadManager {
        try makeTestDownloadManager(
            root: root, service: service, transfer: transfer, capability: capability, autoRetry: autoRetry)
    }

    @Test
    func progressIsQueuedFlushedAndKeptForOfflineResume() async throws {
        let service = ScriptedDownloadService()
        let manager = try makeManager(service: service)
        defer { manager.retire() }
        manager.queueProgress(mediaItemID: "episode:1", positionSeconds: 42, durationSeconds: 120)
        await waitForDownload { manager.pendingProgressCount == 0 }
        let batch = try #require(service.progressBatches.first)
        #expect(batch.count == 1)
        #expect(batch[0].mediaItemID == "episode:1")
        #expect(batch[0].positionMs == 42000)
        #expect(batch[0].durationMs == 120000)
        #expect(!batch[0].updatedAt.isEmpty)

        let stored = try manager.modelContext.fetch(FetchDescriptor<OfflineProgressRecord>())
        #expect(stored.count == 1)
        #expect(stored[0].pending == false)
        #expect(stored[0].positionMs == 42000)

        manager.queueProgress(mediaItemID: "episode:1", positionSeconds: 50, durationSeconds: 120)
        await waitForDownload {
            service.progressBatches.count == 2 && manager.pendingProgressCount == 0
        }
        let updated = try manager.modelContext.fetch(FetchDescriptor<OfflineProgressRecord>())
        #expect(updated.count == 1)
        #expect(updated[0].positionMs == 50000)
    }

    @Test
    func progressStaysQueuedWhenFlushFails() async throws {
        let service = ScriptedDownloadService()
        let container = try ModelContainer(
            for: OfflineDownloadRecord.self, OfflineProgressRecord.self, DownloadSubscriptionRecord.self,
            DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self, DownloadWaitRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let scope = ProfileScope(
            baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
            profileID: "p1", profileToken: nil)
        let manager = DownloadManager(
            serverURL: scope.baseURL.absoluteString, profileID: "p1",
            modelContext: ModelContext(container), scope: { nil },
            capability: { DownloadPolicy(capability: managerCapability()) },
            service: service, fileTransfer: ScriptedFileTransfer(),
            store: OfflineDownloadStore(root: root), sleep: { _ in })
        defer { manager.retire() }
        manager.queueProgress(mediaItemID: "movie:heat", positionSeconds: 10, durationSeconds: 100)
        await waitForDownload { manager.pendingProgressCount == 1 }
        #expect(service.progressBatches.isEmpty)
    }

    @Test
    func batchCreationFollowsPagesAndSingleCreationGuardsRevision() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let page1 = DownloadCreateResponse(
            items: [DownloadEntry(id: "dl-1", contentID: "series:1", episodeID: "ep-1", batchID: "b", status: "ready")],
            page: DownloadPageInfo(hasMore: true, nextCursor: "c2"), batchID: "b")
        let page2 = DownloadCreateResponse(
            items: [DownloadEntry(id: "dl-2", contentID: "series:1", episodeID: "ep-2", batchID: "b", status: "ready")])
        service.setCreatePages([page1, page2])
        service.setManifest(try downloadTestManifest(
            downloadID: "dl-1", contentID: "series:1", title: "Episode 1", type: "episode", episodeID: "ep-1"), for: "dl-1")
        service.setManifest(try downloadTestManifest(
            downloadID: "dl-2", contentID: "series:1", title: "Episode 2", type: "episode", episodeID: "ep-2"), for: "dl-2")
        let manager = try makeManager(service: service, transfer: transfer)
        defer { manager.retire() }
        let outcome = try await manager.createDownload(DownloadCreateCommand(
            contentID: "series:1", episodeID: nil, mediaFileID: nil, quality: "original",
            series: true, seasonNumber: 1,
            facts: DownloadItemFacts(
                title: "Severance", subtitle: "Season 1", kind: "season",
                seriesID: "series:1", seasonNumber: 1, episodeNumber: nil)))
        #expect(outcome.items.map(\.id) == ["dl-1", "dl-2"])
        let requests = service.createRequests
        #expect(requests.count == 2)
        #expect(requests[0].0.series == true)
        #expect(requests[0].0.seasonNumber == 1)
        #expect(requests[0].0.expectedRevision == nil)
        #expect(requests[0].0.batchID != nil)
        #expect(requests[0].0.caps != nil)
        #expect(requests[0].1 == nil)
        #expect(requests[1].1 == "c2")
        await waitForDownload {
            manager.records.count == 2 && manager.records.allSatisfy(\.isPlayable)
        }

        service.setCreatePages([DownloadCreateResponse(
            items: [DownloadEntry(id: "dl-movie", contentID: "movie:heat", status: "preparing")])])
        let single = try await manager.createDownload(DownloadCreateCommand(
            contentID: "movie:heat", episodeID: nil, mediaFileID: "42", quality: "10mbps",
            series: false, seasonNumber: nil,
            facts: DownloadItemFacts(
                title: "Heat", subtitle: nil, kind: "movie",
                seriesID: nil, seasonNumber: nil, episodeNumber: nil)))
        #expect(single.items.count == 1)
        let lastRequest = try #require(service.createRequests.last?.0)
        #expect(lastRequest.expectedRevision == 0)
        #expect(lastRequest.batchID == nil)
        #expect(lastRequest.series == nil)
        #expect(lastRequest.quality == "10mbps")
        #expect(lastRequest.mediaFileID == "42")
    }

    @Test
    func creationRefusalIsNotRetriedAndReportsTheReason() async throws {
        let service = ScriptedDownloadService()
        let forbidden = SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/permission_denied",
            title: "Forbidden", status: 403, detail: "", instance: "")
        service.setCreateError(.problem(forbidden))
        let manager = try makeManager(service: service)
        defer { manager.retire() }
        await #expect(throws: DownloadActionFailure.self) {
            _ = try await manager.createDownload(DownloadCreateCommand(
                contentID: "movie:heat", episodeID: nil, mediaFileID: nil, quality: "original",
                series: false, seasonNumber: nil,
                facts: DownloadItemFacts(
                    title: "Heat", subtitle: nil, kind: "movie",
                    seriesID: nil, seasonNumber: nil, episodeNumber: nil)))
        }
        #expect(service.createRequests.count == 1)
    }

    @Test
    func monitorsSyncWithValidatorsAndMutationsUseIfMatch() async throws {
        let service = ScriptedDownloadService()
        let sub = subscriptionFixture()
        let updated = subscriptionFixture(mode: "all", active: false, etag: "\"etag-2\"")
        let created = subscriptionFixture(id: "sub-2", seriesID: "series:other", etag: "\"etag-new\"")
        service.subscriptionReads = [
            subscriptionFixture(target: 8, etag: #""anchored""#),
            subscriptionFixture(id: created.id, seriesID: created.seriesID, target: 8, etag: #""new-anchor""#)
        ]
        service.setSubscriptionPages([[sub]])
        service.setSubscriptionSyncResponses([
            DownloadSubscriptionSyncResponse(
                subscriptionID: "sub-1", registered: 1, examined: 3,
                page: DownloadPageInfo(hasMore: false, nextCursor: nil))
        ])
        service.setUpdatedSubscription(updated)
        service.setCreatedSubscription(created)
        let manager = try makeManager(service: service)
        defer { manager.retire() }

        manager.syncSubscriptionsIfNeeded()
        await waitForDownload {
            manager.subscriptions.count == 1 && !manager.isSyncing
        }
        #expect(service.subscriptionSyncCalls.count == 1)
        #expect(service.subscriptionSyncCalls.first?.id == "sub-1")
        #expect(service.subscriptionSyncCalls.first?.etag == "\"etag-1\"")

        try await manager.updateSubscription(DownloadSubscriptionUpdateCommand(
            subscriptionID: "sub-1", mode: "all", seasonNumbers: nil, deleteWatched: nil,
            maxStorageBytes: nil, quality: nil, active: false))
        let updateCall = try #require(service.subscriptionUpdates.first)
        #expect(updateCall.id == "sub-1")
        #expect(updateCall.etag == #""anchored""#)
        #expect(updateCall.body.mode == "all")
        #expect(manager.subscriptions.first?.active == false)
        #expect(manager.subscriptions.first?.etag == "\"etag-2\"")

        try await manager.createSubscription(DownloadSubscriptionCreateCommand(
            seriesID: "series:other", seriesTitle: "Other", mode: "all", seasonNumbers: [],
            deleteWatched: true, maxStorageBytes: 1024, quality: "10mbps"))
        let createBody = try #require(service.subscriptionCreates.first)
        #expect(createBody.seriesID == "series:other")
        #expect(createBody.maxStorageBytes == 1024)
        #expect(createBody.quality == "10mbps")
        #expect(manager.subscriptions.count == 2)

        try await manager.deleteSubscription(id: "sub-2")
        #expect(service.subscriptionDeletes.first?.0 == "sub-2")
        #expect(service.subscriptionDeletes.first?.1 == #""new-anchor""#)
        #expect(service.subscriptionReadIDs == [sub.id, created.id])
        #expect(manager.subscriptions.count == 1)
    }

    @Test
    func monitorCreationFailsClosedWithoutTheCapability() async throws {
        let service = ScriptedDownloadService()
        let manager = try makeManager(
            service: service,
            capability: managerCapability { $0.monitoringModes = [] })
        defer { manager.retire() }
        await #expect(throws: DownloadActionFailure.self) {
            try await manager.createSubscription(DownloadSubscriptionCreateCommand(
                seriesID: "series:1", seriesTitle: nil, mode: "all", seasonNumbers: [],
                deleteWatched: false, maxStorageBytes: 0, quality: nil))
        }
        #expect(service.subscriptionCreates.isEmpty)
    }
    @Test
    func automaticRetryRecoversFromATransientFailure() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        service.setListPages([[DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)]])
        service.setManifest(try downloadTestManifest(downloadID: "dl-1"), for: "dl-1")
        let offline = SiloAPIError.network(URLError(.notConnectedToInternet))
        transfer.setErrors([offline, offline, offline], for: "dl-1")
        let manager = try makeManager(service: service, transfer: transfer, autoRetry: true)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload {
            manager.records.first?.isPlayable == true
                && manager.records.first?.hasReportedCompletion == true
        }
        let record = try #require(manager.records.first)
        #expect(record.phase == .ready)
        #expect(record.errorMessage == nil)
        #expect(!manager.isRetrying("dl-1"))
        #expect(transfer.calls.count >= 4)
        #expect(DownloadManager.retryDelay(attempt: 1) == 5)
        #expect(DownloadManager.retryDelay(attempt: 2) == 10)
        #expect(DownloadManager.retryDelay(attempt: 5) == 60)
        #expect(DownloadManager.retryDelay(attempt: 9) == 60)
    }

    @Test
    func anAlreadyDownloadedSingleItemIsNotCreatedAgain() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        service.setListPages([[DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")]])
        service.setManifest(try downloadTestManifest(downloadID: "dl-1"), for: "dl-1")
        let manager = try makeManager(service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload {
            manager.records.first?.isPlayable == true
                && manager.records.first?.hasReportedCompletion == true
        }
        let command = DownloadCreateCommand(
            contentID: "movie:heat", episodeID: nil, mediaFileID: nil, quality: "original",
            series: false, seasonNumber: nil,
            facts: DownloadItemFacts(
                title: "Heat", subtitle: nil, kind: "movie",
                seriesID: nil, seasonNumber: nil, episodeNumber: nil))
        await #expect(throws: DownloadActionFailure.self) {
            _ = try await manager.createDownload(command)
        }
        #expect(service.createRequests.isEmpty)
    }

}

extension DownloadsCreateProgressMonitorTests {
    @Test
    func syncKeepsItsValidatorAcrossEmptyPagesAndRetries() async throws {
        let service = ScriptedDownloadService()
        let initial = subscriptionFixture()
        let anchored = subscriptionFixture(target: 8, etag: #""anchored""#)
        let manager = try makeManager(service: service)
        defer { manager.retire() }
        func page(_ registered: Int, next: String? = nil) -> DownloadSubscriptionSyncResponse {
            DownloadSubscriptionSyncResponse(
                subscriptionID: initial.id, registered: registered, examined: 1,
                page: DownloadPageInfo(hasMore: next != nil, nextCursor: next))
        }
        // Empty series, seasons 1 and 8, a duplicate-free retry, then season 9.
        for (monitor, pages) in [(initial, [page(0)]), (initial, [page(0, next: "s8"), page(1)]),
                                 (anchored, [page(0)]), (anchored, [page(1)])] {
            // A concurrent detail read may refresh the local record between pages.
            service.onSubscriptionSync = { [weak manager] in
                if pages.count > 1 { manager?.subscriptions.first?.apply(anchored) }
            }
            service.setSubscriptionPages([[monitor]])
            service.setSubscriptionSyncResponses(pages)
            manager.syncSubscriptionsIfNeeded()
            await manager.subscriptionSyncTask?.value
        }
        #expect(service.subscriptionSyncCalls.map(\.cursor) == [nil, nil, "s8", nil, nil])
        #expect(service.subscriptionSyncCalls.map(\.etag) == [
            initial.etag, initial.etag, initial.etag, anchored.etag, anchored.etag
        ])
        #expect(manager.subscriptions.first?.targetSeason == 8)
        #expect(service.createRequests.isEmpty)
    }

    @Test(arguments: [true, false])
    func concurrentMonitorEditsAreReconciledWithoutReplaying(delete: Bool) async throws {
        let service = ScriptedDownloadService()
        let initial = subscriptionFixture()
        let edited = subscriptionFixture(target: 8, active: false, etag: #""edited""#)
        service.setSubscriptionPages([[initial]])
        let manager = try makeManager(service: service)
        defer { manager.retire() }
        manager.syncSubscriptionsIfNeeded()
        await manager.subscriptionSyncTask?.value
        func mutate() async throws {
            if delete {
                try await manager.deleteSubscription(id: initial.id)
            } else {
                try await manager.updateSubscription(DownloadSubscriptionUpdateCommand(
                    subscriptionID: initial.id, mode: nil, seasonNumbers: nil, deleteWatched: true,
                    maxStorageBytes: nil, quality: nil, active: nil))
            }
        }
        service.subscriptionReads = [edited]
        await #expect(throws: DownloadActionFailure.self) { try await mutate() }
        #expect(service.subscriptionDeletes.isEmpty && service.subscriptionUpdates.isEmpty)
        #expect(manager.subscriptions.first?.active == false)

        service.subscriptionReads = [edited, initial]
        service.subscriptionMutationError = .problem(SiloProblem(
            type: "precondition_failed", title: "Stale", status: 412, detail: "", instance: ""))
        await #expect(throws: DownloadActionFailure.self) { try await mutate() }
        #expect(service.subscriptionDeletes.count + service.subscriptionUpdates.count == 1)
        #expect(manager.subscriptions.first?.etag == initial.etag)
        #expect(service.subscriptionReadIDs.count == 3)
    }

    @Test
    func syncConflictRefreshesTheMonitorWithoutReplaying() async throws {
        let service = ScriptedDownloadService()
        let edited = subscriptionFixture(active: false, etag: #""paused""#)
        service.setSubscriptionPages([[subscriptionFixture()]])
        service.subscriptionReads = [edited]
        service.subscriptionSyncError = .problem(SiloProblem(
            type: "conflict", title: "Changed", status: 409, detail: "", instance: ""))
        let manager = try makeManager(service: service)
        defer { manager.retire() }
        manager.syncSubscriptionsIfNeeded()
        await manager.subscriptionSyncTask?.value
        #expect(service.subscriptionSyncCalls.count == 1)
        #expect(manager.subscriptions.first?.etag == edited.etag)
        #expect(manager.subscriptions.first?.active == false)
    }

    @Test
    func serverWithoutSubscriptionReadsKeepsCachedMonitor() async throws {
        let service = ScriptedDownloadService()
        let manager = try makeManager(service: service, capability: managerCapability { $0.subscriptionReads = nil })
        defer { manager.retire() }
        let record = DownloadSubscriptionRecord(
            serverURL: manager.serverURL, profileID: manager.profileID, subscription: subscriptionFixture())
        manager.modelContext.insert(record)
        manager.subscriptions.append(record)
        manager.syncSubscriptionsIfNeeded()
        await manager.subscriptionSyncTask?.value
        await #expect(throws: DownloadActionFailure.self) {
            try await manager.deleteSubscription(id: record.subscriptionID)
        }
        #expect(service.subscriptionListCursors.isEmpty)
        #expect(service.subscriptionReadIDs.isEmpty)
        #expect(service.subscriptionDeletes.isEmpty)
        #expect(manager.subscriptions.count == 1)
    }
}
