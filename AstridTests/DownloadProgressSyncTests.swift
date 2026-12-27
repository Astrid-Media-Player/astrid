//
//  DownloadProgressSyncTests.swift
//  AstridTests
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
@Suite("Offline progress sync")
struct DownloadProgressSyncTests {
    @Test
    func partialFailureKeepsLocalResumeAndLetsLaterBatchesDrain() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.progressSync = { items, _ in
            DownloadProgressSyncResponse(items: items.enumerated().reversed().map { index, item in
                switch item.mediaItemID {
                case "movie:0":
                    Self.removal(index: index, mediaItemID: item.mediaItemID)
                case "movie:1":
                    DownloadProgressSyncResult(
                        index: index, mediaItemID: item.mediaItemID, status: "failure",
                        failure: DownloadProgressSyncFailure(status: 500, detail: "Progress could not be updated."))
                default:
                    DownloadProgressSyncResult(index: index, mediaItemID: item.mediaItemID, status: "success")
                }
            })
        }
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }
        for ordinal in 0 ..< 102 {
            seedProgress("movie:\(ordinal)", order: ordinal, in: manager)
        }
        let otherProfile = OfflineProgressRecord(
            serverURL: manager.serverURL, profileID: "p2", mediaItemID: "movie:0",
            positionMs: 25_000, durationMs: 120_000, updatedAt: "2026-01-02T03:04:05.000Z")
        manager.modelContext.insert(otherProfile)

        manager.flushOfflineProgress()
        await waitForDownload { manager.progressTask == nil }

        #expect(service.progressBatches.map(\.count) == [100, 2])
        #expect(service.progressBatches.last?.map(\.mediaItemID) == ["movie:100", "movie:101"])
        #expect(manager.pendingProgressCount == 1)
        #expect(manager.localProgress(for: "movie:0")?.pending == false)
        #expect(manager.localProgress(for: "movie:0")?.positionSeconds == 42)
        #expect(manager.localProgress(for: "movie:1")?.pending == true)
        #expect(manager.localProgress(for: "movie:2")?.pending == false)
        #expect(manager.localProgress(for: "movie:101")?.pending == false)
        #expect(otherProfile.pending)

        service.progressSync = nil
        manager.flushOfflineProgress()
        await waitForDownload { manager.progressTask == nil }
        #expect(service.progressBatches.count == 3)
        #expect(service.progressBatches.last?.map(\.mediaItemID) == ["movie:1"])
        #expect(manager.pendingProgressCount == 0)
    }

    @Test
    func mismatchedAndDuplicateIndexesCannotResolveQueuedEvents() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.progressSync = { _, _ in
            DownloadProgressSyncResponse(items: [
                Self.removal(index: 0, mediaItemID: "movie:1"),
                Self.removal(index: 1, mediaItemID: "movie:1"),
                DownloadProgressSyncResult(index: 1, mediaItemID: "movie:1", status: "success"),
                Self.removal(index: 9, mediaItemID: "movie:2"),
                DownloadProgressSyncResult(index: 3, mediaItemID: "movie:3", status: "success")
            ])
        }
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }
        for ordinal in 0 ..< 4 {
            seedProgress("movie:\(ordinal)", order: ordinal, in: manager)
        }

        manager.flushOfflineProgress()
        await waitForDownload { manager.progressTask == nil }

        #expect(service.progressBatches.count == 1)
        #expect(manager.pendingProgressCount == 3)
        #expect(manager.localProgress(for: "movie:0")?.pending == true)
        #expect(manager.localProgress(for: "movie:1")?.pending == true)
        #expect(manager.localProgress(for: "movie:2")?.pending == true)
        #expect(manager.localProgress(for: "movie:3")?.pending == false)
    }

    @Test
    func failureForSupersededEventWithIdenticalWireValuesCannotResolveNewEvent() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let release = AsyncStream<Void>.makeStream()
        defer { release.continuation.finish() }
        service.progressSync = { _, _ in
            var iterator = release.stream.makeAsyncIterator()
            _ = await iterator.next()
            return DownloadProgressSyncResponse(items: [Self.removal(index: 0, mediaItemID: "movie:heat")])
        }
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }
        let row = seedProgress("movie:heat", order: 0, in: manager)

        manager.flushOfflineProgress()
        await waitForDownload { service.progressBatches.count == 1 }
        try #require(service.progressBatches.count == 1)
        // Simulate a newer identical sample within the same wire timestamp.
        row.queuedAt = row.queuedAt.addingTimeInterval(0.0001)
        try manager.modelContext.save()
        service.progressSync = { _, _ in
            DownloadProgressSyncResponse(items: [
                DownloadProgressSyncResult(
                    index: 0, mediaItemID: "movie:heat", status: "failure",
                    failure: DownloadProgressSyncFailure(status: 500, detail: "Progress could not be updated."))
            ])
        }
        release.continuation.finish()
        await waitForDownload { manager.progressTask == nil }

        #expect(service.progressBatches.count == 2)
        #expect(service.progressBatches.first == service.progressBatches.last)
        #expect(manager.pendingProgressCount == 1)
        #expect(row.pending)
    }

    @Test
    func anotherProfileScopeCannotUploadThisManagersQueue() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let baseURL = try #require(URL(string: "http://a.test:8090"))
        let scope = ProfileScope(baseURL: baseURL, accessToken: "token", profileID: "p2", profileToken: nil)
        let container = try ModelContainer(
            for: OfflineDownloadRecord.self, OfflineProgressRecord.self, DownloadSubscriptionRecord.self,
            DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self, DownloadWaitRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let manager = DownloadManager(
            serverURL: baseURL.absoluteString, profileID: "p1",
            modelContext: ModelContext(container), scope: { scope },
            capability: { DownloadPolicy(capability: managerCapability()) },
            service: service, fileTransfer: ScriptedFileTransfer(), store: OfflineDownloadStore(root: root))
        defer { manager.retire() }
        let row = seedProgress("movie:heat", order: 0, in: manager)

        manager.flushOfflineProgress()
        await waitForDownload { manager.progressTask == nil }

        #expect(service.progressBatches.isEmpty)
        #expect(manager.pendingProgressCount == 1)
        #expect(row.pending)
    }

    @Test
    func replayingBeforeReconnectSendsTheEarlierFinishFirstWithItsOwnTime() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.progressError = .network(URLError(.notConnectedToInternet))
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }
        let row = seedProgress("movie:heat", order: 0, in: manager)
        row.positionMs = 119_000
        let finishedAt = row.updatedAt

        // The replay reports several positions, and only the last one matters.
        for position in [5.0, 12, 10] {
            manager.queueProgress(
                mediaItemID: "movie:heat", positionSeconds: position, durationSeconds: 120, immediate: true)
        }
        await waitForDownload { manager.progressTask == nil }
        #expect(manager.localProgress(for: "movie:heat")?.positionSeconds == 10)
        #expect(manager.pendingProgressCount == 1)

        service.progressError = nil
        let offlineBatches = service.progressBatches.count
        manager.flushOfflineProgress()
        await waitForDownload { manager.progressTask == nil }

        let sent = service.progressBatches.dropFirst(offlineBatches)
        #expect(sent.map(\.count) == [1, 1])
        #expect(sent.flatMap { $0 }.map(\.positionMs) == [119_000, 10_000])
        #expect(sent.first?.first?.updatedAt == finishedAt)
        #expect(sent.last?.first?.updatedAt == row.updatedAt)
        #expect(row.updatedAt > finishedAt)
        #expect(manager.pendingProgressCount == 0)
        #expect(row.overtakenPositionMs == nil)
    }

    @Test
    func streamingATitleKeepsItsUnsentOfflineFinish() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }
        let row = seedProgress("movie:heat", order: 0, in: manager)
        row.positionMs = 119_000

        manager.mirrorPlaybackProgress(mediaItemID: "movie:heat", positionSeconds: 10, durationSeconds: 120)
        manager.flushOfflineProgress()
        await waitForDownload { manager.progressTask == nil }

        #expect(service.progressBatches.flatMap { $0 }.map(\.positionMs) == [119_000, 10_000])
        #expect(!row.pending)
    }

    @Test
    func failedFinishStaysQueuedAheadOfTheNewerPosition() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.progressSync = { items, _ in
            DownloadProgressSyncResponse(items: items.enumerated().map { index, item in
                DownloadProgressSyncResult(
                    index: index, mediaItemID: item.mediaItemID, status: "failure",
                    failure: DownloadProgressSyncFailure(status: 500, detail: "Progress could not be updated."))
            })
        }
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }
        let row = seedProgress("movie:heat", order: 0, in: manager)
        row.positionMs = 119_000
        manager.mirrorPlaybackProgress(mediaItemID: "movie:heat", positionSeconds: 10, durationSeconds: 120)

        manager.flushOfflineProgress()
        await waitForDownload { manager.progressTask == nil }

        #expect(service.progressBatches.flatMap { $0 }.map(\.positionMs) == [119_000])
        #expect(row.pending)
        #expect(row.overtakenPositionMs == 119_000)
    }

    @Test
    func onlyAFurtherUnsentPositionIsKept() throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = try makeTestDownloadManager(root: root, service: ScriptedDownloadService())
        defer { manager.retire() }
        let row = seedProgress("movie:heat", order: 0, in: manager)

        row.advance(positionMs: 60_000, durationMs: 120_000)
        #expect(row.overtakenPositionMs == nil)
        row.advance(positionMs: 10_000, durationMs: 120_000)
        #expect(row.overtakenPositionMs == 60_000)
        row.advance(positionMs: 90_000, durationMs: 120_000)
        #expect(row.overtakenPositionMs == nil)

        row.pending = false
        row.advance(positionMs: 5_000, durationMs: 120_000)
        #expect(row.overtakenPositionMs == nil)
    }

    private func makeRoot() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    @discardableResult
    private func seedProgress(_ mediaItemID: String, order: Int, in manager: DownloadManager) -> OfflineProgressRecord {
        let row = OfflineProgressRecord(
            serverURL: manager.serverURL, profileID: manager.profileID, mediaItemID: mediaItemID,
            positionMs: 42_000, durationMs: 120_000, updatedAt: "2026-01-02T03:04:05.000Z")
        row.queuedAt = Date(timeIntervalSince1970: Double(order))
        manager.modelContext.insert(row)
        return row
    }

    // The v2 handler at fb5683f uses this BulkItemFailure for denied detail access.
    private nonisolated static func removal(index: Int, mediaItemID: String) -> DownloadProgressSyncResult {
        DownloadProgressSyncResult(
            index: index, mediaItemID: mediaItemID, status: "failure",
            failure: DownloadProgressSyncFailure(status: 404, detail: "Catalog item not found."))
    }
}
