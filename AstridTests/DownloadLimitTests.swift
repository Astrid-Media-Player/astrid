//  DownloadLimitTests.swift
//  AstridTests

import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct DownloadLimitTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private let command = DownloadCreateCommand(
        contentID: "series:1", episodeID: nil, mediaFileID: nil, quality: "original",
        series: true, seasonNumber: 1,
        facts: DownloadItemFacts(
            title: "Severance", subtitle: nil, kind: "season",
            seriesID: "series:1", seasonNumber: 1, episodeNumber: nil))

    @Test
    func refusedBatchResumesOnlyItsUnacceptedPage() async throws {
        let service = ScriptedDownloadService()
        service.setCreatePages([DownloadCreateResponse(
            items: [], page: DownloadPageInfo(hasMore: true, nextCursor: "next"))])
        service.createLimitAtRequest = 2
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire(); try? FileManager.default.removeItem(at: root) }
        let outcome = try await manager.createDownload(command)
        #expect(outcome.queued)
        let pending = try #require(WebDownloadsLibraryState(manager).pendingRegistrations.first)
        #expect(pending.title == "Severance")
        let wait = try #require(manager.waits[pending.id])
        #expect(wait.retryAt.timeIntervalSinceNow > 3500)
        manager.reloadLocal()
        await manager.resumeWait(pending.id)
        #expect(service.createRequests.count == 2)
        wait.retryAt = .distantPast
        await manager.resumeWait(pending.id)
        #expect(service.createRequests.map(\.1) == [nil, "next", "next"])
        #expect(service.createRequests.last?.0.batchID == service.createRequests.first?.0.batchID)
        #expect(manager.waits.isEmpty)
    }

    @Test
    func cancellationRemovesOnlyTheLocalRegistration() async throws {
        let service = ScriptedDownloadService()
        service.createLimitAtRequest = 1
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire(); try? FileManager.default.removeItem(at: root) }
        _ = try await manager.createDownload(command)
        let id = try #require(manager.waits.keys.first)
        await manager.deleteDownload(id)
        manager.reloadLocal()
        await manager.resumeWait(id)
        #expect(manager.waits.isEmpty)
        #expect(service.deleted.isEmpty)
        #expect(service.createRequests.count == 1)
    }

    @Test
    func dueRequestSurvivesAnUnreachableServer() async throws {
        let service = ScriptedDownloadService()
        service.createLimitAtRequest = 1
        var isReachable = true
        let manager = try makeTestDownloadManager(root: root, service: service, isReachable: { isReachable })
        defer { manager.retire(); try? FileManager.default.removeItem(at: root) }
        _ = try await manager.createDownload(command)
        let wait = try #require(manager.waits.values.first)
        let key = wait.key
        wait.retryAt = .distantPast
        isReachable = false
        await manager.resumeWait(key)
        #expect(service.createRequests.count == 1)
        #expect(manager.waits[key] != nil)
        #expect(wait.retryAt > Date())
        isReachable = true
        wait.retryAt = .distantPast
        await manager.resumeWait(key)
        #expect(service.createRequests.count == 2)
        #expect(manager.waits.isEmpty)
    }

    @Test
    func ambiguousRetryReconcilesInsteadOfReplaying() async throws {
        let service = ScriptedDownloadService()
        service.createLimitAtRequest = 1
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire(); try? FileManager.default.removeItem(at: root) }
        _ = try await manager.createDownload(command)
        let wait = try #require(manager.waits.values.first)
        wait.retryAt = .distantPast
        service.setCreateError(.network(URLError(.networkConnectionLost)))
        await manager.resumeWait(wait.key)
        await waitForDownload { !service.listCursors.isEmpty }
        #expect(manager.waits.isEmpty)
        #expect(service.createRequests.count == 2)
    }

    @Test
    func anotherDeviceCanFillTheAccountWithoutBlockingOtherReadyFilesLocally() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        transfer.limits["held"] = DownloadRateLimit(seconds: 30)
        service.setListSnapshot([
            DownloadEntry(id: "held", contentID: "movie:1", status: "ready"),
            DownloadEntry(id: "ready", contentID: "movie:2", status: "ready"),
            DownloadEntry(id: "preparing", contentID: "movie:3", status: "preparing")
        ])
        for id in ["held", "ready"] {
            service.setManifest(try downloadTestManifest(downloadID: id, expectedBytes: 12), for: id)
        }
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer, maxConcurrentTransfers: 1)
        defer { manager.retire(); try? FileManager.default.removeItem(at: root) }
        manager.sync()
        await waitForDownload { manager.waits["held"] != nil && manager.storedRecord("ready")?.isPlayable == true }
        let wait = try #require(manager.waits["held"])
        #expect(wait.retryAt.timeIntervalSinceNow > 25)
        manager.handleWake()
        let entry = try #require(WebDownloadsLibraryState(manager).entries.first { $0.downloadID == "held" })
        #expect(entry.phase == "waiting")
        #expect(entry.errorMessage?.contains("Account download limit") == true)
        #expect(transfer.calls.filter { $0.0 == "held" }.count == 1)
        wait.retryAt = .distantPast
        await manager.resumeWait("held")
        await waitForDownload { manager.storedRecord("held")?.isPlayable == true }
        #expect(transfer.calls.filter { $0.0 == "held" }.count == 2)
    }

    @Test
    func preparationRetryDoesNotFetchExpiredBytesAgain() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        service.setListSnapshot([DownloadEntry(id: "dl", contentID: "movie:heat", status: "ready")])
        service.setManifest(try downloadTestManifest(downloadID: "dl"), for: "dl")
        transfer.setErrors([.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/prepared_file_expired",
            title: "Expired", status: 409, detail: "", instance: ""))], for: "dl")
        service.prepareLimit = DownloadRateLimit(seconds: 30)
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire(); try? FileManager.default.removeItem(at: root) }
        manager.sync()
        await waitForDownload { manager.waits["dl"] != nil }
        let wait = try #require(manager.waits["dl"])
        wait.retryAt = .distantPast
        await manager.resumeWait("dl")
        #expect(service.prepared == ["dl", "dl"])
        #expect(transfer.calls.count == 1)
        await manager.deleteDownload("dl")
        #expect(manager.waits.isEmpty)
    }
}
