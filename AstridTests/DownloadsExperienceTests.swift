//
//  DownloadsExperienceTests.swift
//  AstridTests
//
//  Queue concurrency, pause/resume persistence, transfer metrics, disk-space
//  handling, delete-all and crash/partial recovery.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private final class GatedFileTransfer: DownloadFileTransferring, @unchecked Sendable {
    private typealias GateContinuation = CheckedContinuation<Void, Error>
    private let lock = NSLock()
    private var continuations: [String: GateContinuation] = [:]
    private var urls: [String: URL] = [:]
    private var progress: [String: @Sendable (Int64, Int64?) -> Void] = [:]
    private var started: [String] = []
    private var active = 0
    private var peak = 0
    private var released: Set<String> = []
    private let body: Data = Data("0123456789ab".utf8)

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var startedIDs: [String] { withLock { started } }
    var peakConcurrent: Int { withLock { peak } }
    var activeCount: Int { withLock { active } }

    func transfer(
        downloadID: String, scope: ProfileScope, partialURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64?) -> Void
    ) async throws -> DownloadFileResult {
        withLock {
            started.append(downloadID)
            active += 1
            peak = max(peak, active)
            urls[downloadID] = partialURL
            progress[downloadID] = onProgress
        }
        defer { withLock { active -= 1 } }
        do {
            let _: Void = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: GateContinuation) in
                    let resumeImmediately: Bool = withLock {
                        if Task.isCancelled {
                            false
                        } else if released.remove(downloadID) != nil {
                            true
                        } else {
                            continuations[downloadID] = continuation
                            return false
                        }
                        return false
                    }
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else if resumeImmediately {
                        continuation.resume(returning: ())
                    }
                }
            } onCancel: {
                self.cancel(downloadID)
            }
            try write(downloadID)
            return DownloadFileResult(
                totalBytes: Int64(body.count), contentType: "video/mp4", suggestedExtension: "mp4")
        } catch {
            throw error
        }
    }

    private func write(_ downloadID: String) throws {
        let (url, handler) = withLock { (urls[downloadID], progress[downloadID]) }
        guard let url else { return }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body.write(to: url)
        handler?(Int64(body.count), Int64(body.count))
    }

    func release(_ downloadID: String) {
        let continuation: GateContinuation? = withLock {
            let existing = continuations.removeValue(forKey: downloadID)
            if existing == nil { released.insert(downloadID) }
            return existing
        }
        continuation?.resume(returning: ())
    }

    func cancel(_ downloadID: String) {
        let continuation: GateContinuation? = withLock {
            continuations.removeValue(forKey: downloadID)
        }
        continuation?.resume(throwing: CancellationError())
    }

    func waitForStarted(_ count: Int) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if startedIDs.count >= count { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

private final class ChunkedFileTransfer: DownloadFileTransferring, @unchecked Sendable {
    private let lock = NSLock()
    private var started = false
    private let body = Data(repeating: 7, count: 1000)

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var hasStarted: Bool { withLock { started } }

    func transfer(
        downloadID: String, scope: ProfileScope, partialURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64?) -> Void
    ) async throws -> DownloadFileResult {
        withLock { started = true }
        let total = Int64(body.count)
        onProgress(0, total)
        try await Task.sleep(for: .milliseconds(120))
        onProgress(500, total)
        try await Task.sleep(for: .milliseconds(350))
        onProgress(total, total)
        try FileManager.default.createDirectory(
            at: partialURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body.write(to: partialURL)
        return DownloadFileResult(
            totalBytes: total, contentType: "video/mp4", suggestedExtension: "mp4")
    }
}

@Suite("Download queue and experience")
@MainActor
struct DownloadQueueExperienceTests {
    private func makeRoot() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    @Test
    func transfersRespectTheConcurrencyLimitAndFillFreedSlots() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.setListPages([[DownloadEntry(id: "dl-1", contentID: "movie:a", status: "ready"),
                               DownloadEntry(id: "dl-2", contentID: "movie:b", status: "ready"),
                               DownloadEntry(id: "dl-3", contentID: "movie:c", status: "ready")]])
        for id in ["dl-1", "dl-2", "dl-3"] {
            service.setManifest(
                try downloadTestManifest(downloadID: id, contentID: "movie:\(id)", expectedBytes: 12),
                for: id)
        }
        let transfer = GatedFileTransfer()
        let manager = try makeTestDownloadManager(
            root: root, service: service, transfer: transfer, maxConcurrentTransfers: 2)
        defer { manager.retire() }
        manager.sync()
        await transfer.waitForStarted(2)
        #expect(transfer.activeCount == 2)
        #expect(transfer.peakConcurrent == 2)
        #expect(manager.records.filter { $0.phase == .waiting }.count == 1)
        let initial = transfer.startedIDs
        #expect(initial.count == 2)
        transfer.release(initial[0])
        await waitForDownload { transfer.startedIDs.count == 3 }
        #expect(transfer.peakConcurrent == 2)
        let third = try #require(transfer.startedIDs.first { !initial.contains($0) })
        transfer.release(third)
        transfer.release(initial[1])
        await waitForDownload {
            manager.records.count == 3 && manager.records.allSatisfy(\.isPlayable)
        }
        let notReady = manager.records.filter { !$0.isPlayable }.map {
            "\($0.downloadID):\($0.phase.rawValue):\($0.errorMessage ?? "")"
        }
        #expect(notReady.isEmpty)
        #expect(transfer.startedIDs.count == 3)
        #expect(transfer.peakConcurrent == 2)
    }

    @Test
    func pausingKeepsPartialBytesAndSyncDoesNotUnpause() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = GatedFileTransfer()
        service.setListSnapshot([DownloadEntry(id: "dl-1", contentID: "movie:a", status: "ready"),
                                 DownloadEntry(id: "dl-2", contentID: "movie:b", status: "ready")])
        for id in ["dl-1", "dl-2"] {
            service.setManifest(try downloadTestManifest(downloadID: id, expectedBytes: 12), for: id)
        }
        let manager = try makeTestDownloadManager(
            root: root, service: service, transfer: transfer, maxConcurrentTransfers: 1)
        defer { manager.retire() }
        manager.sync()
        await transfer.waitForStarted(1)
        let firstID = transfer.startedIDs[0]
        let secondID = firstID == "dl-1" ? "dl-2" : "dl-1"
        await manager.pauseTransfer(secondID)
        #expect(manager.storedRecord(secondID)?.phase == .paused)
        transfer.release(firstID)
        await waitForDownload { manager.storedRecord(firstID)?.isPlayable == true }
        #expect(manager.storedRecord(secondID)?.phase == .paused)
        #expect(transfer.startedIDs.count == 1)

        manager.sync()
        try await Task.sleep(for: .milliseconds(40))
        #expect(manager.storedRecord(secondID)?.phase == .paused)
        #expect(transfer.startedIDs.count == 1)

        await manager.resumeTransfer(secondID)
        await transfer.waitForStarted(2)
        transfer.release(secondID)
        await waitForDownload { manager.storedRecord(secondID)?.isPlayable == true }
        #expect(manager.storedRecord(secondID)?.phase == .ready)
    }

    @Test
    func pausedPartialFileSurvivesReloadAndResumesWithRange() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        let manifest = try downloadTestManifest(downloadID: "dl-1", expectedBytes: 12)
        let entry = DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")
        let record = OfflineDownloadRecord(
            serverURL: manager.serverURL, profileID: "p1", entry: entry,
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .paused)
        record.hasManifest = true
        manager.modelContext.insert(record)
        try manager.modelContext.save()
        try manager.store.ensureDirectory(
            serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1")
        try manager.store.writeManifest(
            manifest.raw, serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1")
        let partial = manager.store.partialURL(
            serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1")
        try Data("0123".utf8).write(to: partial)
        manager.reloadLocal()
        let paused = try #require(manager.storedRecord("dl-1"))
        #expect(paused.phase == .paused)
        #expect(paused.bytesDownloaded == 4)
        #expect(manager.activeDockPercent() == 0)

        await manager.resumeTransfer("dl-1")
        await waitForDownload {
            manager.storedRecord("dl-1")?.isPlayable == true
                && manager.storedRecord("dl-1")?.hasReportedCompletion == true
        }
        #expect(transfer.calls.first?.1 == 4)
        #expect(manager.storedRecord("dl-1")?.phase == .ready)
    }

    @Test
    func reportsSmoothedSpeedAndEstimatedTimeInThePayload() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = ChunkedFileTransfer()
        service.setListPages([[DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")]])
        service.setManifest(
            try downloadTestManifest(downloadID: "dl-1", expectedBytes: 1000), for: "dl-1")
        let manager = try makeTestDownloadManager(
            root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload { manager.records.first?.bytesDownloaded == 500 }
        let record = try #require(manager.storedRecord("dl-1"))
        #expect(record.phase == .downloading)
        let metrics = try #require(manager.transferMetrics(for: "dl-1"))
        #expect(metrics.bytesPerSecond > 0)
        #expect(metrics.estimatedSecondsRemaining != nil)
        let payload = WebDownloadRecord(record, metrics: metrics)
        #expect(payload.bytesPerSecond != nil && (payload.bytesPerSecond ?? 0) > 0)
        #expect(payload.estimatedSecondsRemaining != nil)
        #expect(manager.activeDockPercent() != nil)
        await waitForDownload { manager.records.first?.isPlayable == true }
        let done = try #require(manager.storedRecord("dl-1"))
        #expect(WebDownloadRecord(done, metrics: metrics).bytesPerSecond == nil)
        #expect(manager.activeDockPercent() == nil)
    }

    @Test
    func insufficientDiskSpaceFailsGracefullyWithoutStartingTheTransfer() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        service.setListPages([[DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")]])
        service.setManifest(
            try downloadTestManifest(downloadID: "dl-1", expectedBytes: 12), for: "dl-1")
        let manager = try makeTestDownloadManager(
            root: root, service: service, transfer: transfer,
            availableDiskBytesProvider: { 0 })
        defer { manager.retire() }
        manager.sync()
        await waitForDownload { manager.records.first?.phase == .failed }
        let record = try #require(manager.storedRecord("dl-1"))
        #expect(record.errorMessage?.contains("Not enough disk space") == true)
        #expect(transfer.calls.isEmpty)
        #expect(!manager.isRetrying("dl-1"))
        #expect(DownloadManager.message(for: DownloadFileTransferError.insufficientSpace)
            .contains("Not enough disk space"))
    }

    @Test
    func deleteAllRemovesEveryDownloadAndServerEntry() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        service.setListPages([[DownloadEntry(id: "dl-1", contentID: "movie:a", status: "ready"),
                               DownloadEntry(id: "dl-2", contentID: "movie:b", status: "ready")]])
        for id in ["dl-1", "dl-2"] {
            service.setManifest(try downloadTestManifest(downloadID: id, expectedBytes: 12), for: id)
        }
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload {
            manager.records.count == 2 && manager.records.allSatisfy(\.isPlayable)
        }
        await manager.deleteAllDownloads()
        #expect(manager.records.isEmpty)
        #expect(manager.profileBytes() == 0)
        #expect(Set(service.deleted) == Set(["dl-1", "dl-2"]))
    }

    @Test
    func finalizedFileAndDamagedFileAreRepairedOnReload() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        let manifest = try downloadTestManifest(downloadID: "dl-1", expectedBytes: 12)
        let entry = DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")
        let record = OfflineDownloadRecord(
            serverURL: manager.serverURL, profileID: "p1", entry: entry,
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .waiting)
        record.hasManifest = true
        manager.modelContext.insert(record)
        try manager.modelContext.save()
        try manager.store.ensureDirectory(
            serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1")
        try manager.store.writeManifest(
            manifest.raw, serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1")
        let mediaURL = manager.store.mediaURL(
            serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1", fileName: "Heat (1995).mp4")
        try Data("0123456789ab".utf8).write(to: mediaURL)
        manager.reloadLocal()
        let recovered = try #require(manager.storedRecord("dl-1"))
        #expect(recovered.phase == .ready)
        #expect(recovered.isPlayable)
        #expect(recovered.mediaFileName == "Heat (1995).mp4")
        #expect(recovered.bytesDownloaded == 12)

        try Data("0123".utf8).write(to: mediaURL)
        manager.reloadLocal()
        let damaged = try #require(manager.storedRecord("dl-1"))
        #expect(damaged.phase == .failed)
        #expect(damaged.errorMessage?.contains("damaged") == true)
    }
}
