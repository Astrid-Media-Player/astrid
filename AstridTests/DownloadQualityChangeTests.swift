//
//  DownloadQualityChangeTests.swift
//  AstridTests
//
//  Explicit download quality changes: higher/lower replacements preserve the
//  original until the new file is verified, then remove the superseded copy;
//  failure, insufficient storage and cancellation keep the original.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private final class QualityGatedTransfer: DownloadFileTransferring, @unchecked Sendable {
    private typealias GateContinuation = CheckedContinuation<Void, Error>
    private let lock = NSLock()
    private var continuations: [Int: GateContinuation] = [:]
    private var bodies: [String: Data] = [:]
    private var urls: [Int: URL] = [:]
    private var started: [String] = []
    private var released: Set<Int> = []

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    var startedIDs: [String] { withLock { started } }

    func setBody(_ data: Data, for id: String) {
        withLock { bodies[id] = data }
    }

    func transfer(
        downloadID: String, scope: ProfileScope, partialURL: URL,
        onProgress: @escaping @Sendable (Int64, Int64?) -> Void
    ) async throws -> DownloadFileResult {
        let index = withLock {
            started.append(downloadID)
            urls[started.count] = partialURL
            return started.count
        }
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: GateContinuation) in
                    let resumeImmediately = withLock {
                        if released.remove(index) != nil { return true }
                        continuations[index] = continuation
                        return false
                    }
                    if resumeImmediately { continuation.resume(returning: ()) }
                }
            } onCancel: {
                let continuation = self.withLock { self.continuations.removeValue(forKey: index) }
                continuation?.resume(throwing: CancellationError())
            }
        } catch {
            throw error
        }
        let (located, body) = withLock {
            (urls[index], bodies[downloadID] ?? Data("0123456789ab".utf8))
        }
        guard let url = located else { throw DownloadFileTransferError.localFile }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try body.write(to: url)
        onProgress(Int64(body.count), Int64(body.count))
        return DownloadFileResult(
            totalBytes: Int64(body.count), contentType: "video/mp4", suggestedExtension: "mp4")
    }

    func release(_ index: Int) {
        let continuation = withLock { () -> GateContinuation? in
            let existing = continuations.removeValue(forKey: index)
            if existing == nil { released.insert(index) }
            return existing
        }
        continuation?.resume(returning: ())
    }

    func waitForStarted(_ count: Int) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if startedIDs.count >= count { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

@MainActor
struct DownloadQualityChangeTests {
    private let media = Data("0123456789ab".utf8)

    private func tempRoot(_ label: String) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "astrid-quality-\(label)-\(UUID().uuidString)")
    }

    private func libraryEntry(quality: String, revision: Int, size: Int64) -> DownloadEntry {
        DownloadEntry(
            id: "dl-1", contentID: "movie:heat", fileSize: size, status: "ready",
            quality: quality,
            effectiveQuality: quality,
            deliveryFormat: quality == "original" ? "original" : "transcode",
            targetBitrateKbps: quality == "original" ? 0 : 10000, revision: revision)
    }

    private func serviceWithSnapshot(_ entry: DownloadEntry) throws -> ScriptedDownloadService {
        let service = ScriptedDownloadService()
        service.setListSnapshot([entry])
        service.setManifest(
            try downloadTestManifest(
                downloadID: "dl-1", title: "Heat", revision: entry.revision,
                expectedBytes: Int64(media.count)),
            for: "dl-1")
        return service
    }

    private func completeInitial(
        manager: DownloadManager, service: ScriptedDownloadService, transfer: ScriptedFileTransfer
    ) async throws -> URL {
        transfer.setBody(media, for: "dl-1")
        manager.sync()
        await waitForDownload { manager.storedRecord("dl-1")?.isPlayable == true }
        return try #require(manager.localMediaURL(downloadID: "dl-1"))
    }

    private func prepareReplacement(
        service: ScriptedDownloadService, transfer: ScriptedFileTransfer, quality: String,
        revision: Int = 2, body: Data
    ) throws {
        service.setCreatePages([DownloadCreateResponse(items: [
            libraryEntry(quality: quality, revision: revision, size: Int64(body.count))
        ])])
        service.setManifest(
            try downloadTestManifest(
                downloadID: "dl-1", title: "Heat", revision: revision,
                expectedBytes: Int64(body.count)),
            for: "dl-1")
        transfer.setBody(body, for: "dl-1")
    }

    @Test
    func increasingQualityPreservesOriginalUntilSwapThenDeletesSupersededFile() async throws {
        let root = tempRoot("increase")
        defer { try? FileManager.default.removeItem(at: root) }
        let original = libraryEntry(quality: "original", revision: 1, size: Int64(media.count))
        let service = try serviceWithSnapshot(original)
        let transfer = ScriptedFileTransfer()
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        let oldMedia = try await completeInitial(manager: manager, service: service, transfer: transfer)
        let newMedia = Data(repeating: 7, count: 24)
        try prepareReplacement(
            service: service, transfer: transfer, quality: "10mbps", body: newMedia)
        var outcomes: [WebDownloadQualityOutcome] = []
        manager.onQualityOutcome = { outcomes.append($0) }

        try await manager.changeQuality(downloadID: "dl-1", to: "10mbps")
        await waitForDownload {
            manager.storedRecord("dl-1")?.quality == "10mbps"
                && manager.storedRecord("dl-1")?.isPlayable == true
                && manager.replacementRecords.isEmpty
        }
        let sent = try #require(service.createRequests.first?.0)
        #expect(sent.expectedRevision == 1)
        #expect(sent.expectedDownloadID == "dl-1")
        #expect(sent.quality == "10mbps")
        #expect(sent.series == nil)
        let record = try #require(manager.storedRecord("dl-1"))
        #expect(record.quality == "10mbps")
        #expect(record.effectiveQuality == "10mbps")
        #expect(record.deliveryFormat == "transcode")
        #expect(record.revision == 2)
        #expect(record.fileSize == Int64(newMedia.count))
        #expect(record.isPlayable)
        #expect(manager.records.count == 1)
        #expect(FileManager.default.fileExists(atPath: oldMedia.path))
        #expect(try Data(contentsOf: oldMedia) == newMedia)
        #expect(!FileManager.default.fileExists(
            atPath: root.appendingPathComponent(".astrid-replacements").path))
        #expect(transfer.calls.count == 2)
        #expect(outcomes.last?.outcome == "completed")
        #expect(outcomes.last?.quality == "10mbps")
    }

    @Test
    func decreasingQualitySwapsToOriginalAndKeepsPlaybackAvailableMidReplacement() async throws {
        let root = tempRoot("decrease")
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = libraryEntry(quality: "10mbps", revision: 1, size: Int64(media.count))
        let service = try serviceWithSnapshot(initial)
        let transfer = ScriptedFileTransfer()
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        let oldMedia = try await completeInitial(manager: manager, service: service, transfer: transfer)
        let oldData = try Data(contentsOf: oldMedia)
        let newMedia = Data(repeating: 3, count: 16)
        try prepareReplacement(
            service: service, transfer: transfer, quality: "original", body: newMedia)

        try await manager.changeQuality(downloadID: "dl-1", to: "original")
        await waitForDownload {
            manager.storedRecord("dl-1")?.quality == "original"
                && manager.replacementRecords.isEmpty
        }
        let record = try #require(manager.storedRecord("dl-1"))
        #expect(record.quality == "original")
        #expect(record.isPlayable)
        #expect(try Data(contentsOf: oldMedia) == newMedia)
        #expect(oldData != newMedia)
        #expect(manager.localMediaURL(downloadID: "dl-1") != nil)
    }

    @Test
    func failedReplacementKeepsOriginalAndDoesNotDuplicateOrAutoRetryOnSync() async throws {
        let root = tempRoot("failed")
        defer { try? FileManager.default.removeItem(at: root) }
        let original = libraryEntry(quality: "original", revision: 1, size: Int64(media.count))
        let service = try serviceWithSnapshot(original)
        let transfer = ScriptedFileTransfer()
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        let oldMedia = try await completeInitial(manager: manager, service: service, transfer: transfer)
        let oldData = try Data(contentsOf: oldMedia)
        try prepareReplacement(
            service: service, transfer: transfer, quality: "10mbps",
            body: Data(repeating: 9, count: 24))
        transfer.setErrors([.network(URLError(.notConnectedToInternet))], for: "dl-1")
        var outcomes: [WebDownloadQualityOutcome] = []
        manager.onQualityOutcome = { outcomes.append($0) }

        try await manager.changeQuality(downloadID: "dl-1", to: "10mbps")
        await waitForDownload {
            manager.replacementRecords["dl-1"]?.phase == .failed
        }
        let record = try #require(manager.storedRecord("dl-1"))
        #expect(record.quality == "original")
        #expect(record.isPlayable)
        #expect(manager.records.count == 1)
        #expect(try Data(contentsOf: oldMedia) == oldData)
        #expect(manager.replacementRecord(for: record)?.phase == .failed)
        #expect(outcomes.last?.outcome == "failed")
        #expect(!FileManager.default.fileExists(
            atPath: root.appendingPathComponent(".astrid-replacements").path))

        // A subsequent sync sees the new server revision; the failed guard must
        // preserve the original playable copy and never start another transfer.
        let calls = transfer.calls.count
        service.setListSnapshot([
            libraryEntry(quality: "10mbps", revision: 2, size: 24)
        ])
        let listCount = service.listCursors.count
        manager.sync()
        await waitForDownload {
            service.listCursors.count > listCount && !manager.isSyncing
        }
        #expect(manager.storedRecord("dl-1")?.quality == "original")
        #expect(manager.storedRecord("dl-1")?.isPlayable == true)
        #expect(transfer.calls.count == calls)
        #expect(try Data(contentsOf: oldMedia) == oldData)
    }

    @Test
    func insufficientStoragePreservesOriginalDownload() async throws {
        let root = tempRoot("disk")
        defer { try? FileManager.default.removeItem(at: root) }
        let original = libraryEntry(quality: "original", revision: 1, size: Int64(media.count))
        let service = try serviceWithSnapshot(original)
        let transfer = ScriptedFileTransfer()
        var available: Int64? = 100 * 1024 * 1024
        let manager = try makeTestDownloadManager(
            root: root, service: service, transfer: transfer,
            availableDiskBytesProvider: { available })
        defer { manager.retire() }
        let oldMedia = try await completeInitial(manager: manager, service: service, transfer: transfer)
        let oldData = try Data(contentsOf: oldMedia)
        try prepareReplacement(
            service: service, transfer: transfer, quality: "10mbps",
            body: Data(repeating: 5, count: 24))
        available = 32

        try await manager.changeQuality(downloadID: "dl-1", to: "10mbps")
        await waitForDownload { manager.replacementRecords["dl-1"]?.phase == .failed }
        let record = try #require(manager.storedRecord("dl-1"))
        #expect(record.quality == "original")
        #expect(record.isPlayable)
        #expect(record.errorMessage == nil)
        #expect(manager.replacementRecord(for: record)?.errorMessage?.contains("disk space") == true)
        #expect(try Data(contentsOf: oldMedia) == oldData)
        #expect(manager.records.count == 1)
        #expect(transfer.calls.count == 1)
        #expect(!FileManager.default.fileExists(
            atPath: root.appendingPathComponent(".astrid-replacements").path))
    }

    @Test
    func cancellingActiveReplacementKeepsOriginalAndRemovesStaging() async throws {
        let root = tempRoot("cancel")
        defer { try? FileManager.default.removeItem(at: root) }
        let original = libraryEntry(quality: "original", revision: 1, size: Int64(media.count))
        let service = try serviceWithSnapshot(original)
        let transfer = QualityGatedTransfer()
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        transfer.setBody(media, for: "dl-1")
        manager.sync()
        await transfer.waitForStarted(1)
        transfer.release(1)
        await waitForDownload { manager.storedRecord("dl-1")?.isPlayable == true }
        let oldMedia = try #require(manager.localMediaURL(downloadID: "dl-1"))
        let oldData = try Data(contentsOf: oldMedia)
        service.setCreatePages([DownloadCreateResponse(items: [
            libraryEntry(quality: "10mbps", revision: 2, size: 24)
        ])])
        service.setManifest(
            try downloadTestManifest(
                downloadID: "dl-1", title: "Heat", revision: 2, expectedBytes: 24),
            for: "dl-1")
        transfer.setBody(Data(repeating: 4, count: 24), for: "dl-1")
        var outcomes: [WebDownloadQualityOutcome] = []
        manager.onQualityOutcome = { outcomes.append($0) }

        try await manager.changeQuality(downloadID: "dl-1", to: "10mbps")
        await transfer.waitForStarted(2)
        #expect(manager.replacementRecords["dl-1"]?.phase == .downloading)
        #expect(manager.storedRecord("dl-1")?.quality == "original")
        #expect(manager.storedRecord("dl-1")?.isPlayable == true)
        await manager.cancelQualityChange("dl-1")
        #expect(manager.replacementRecords["dl-1"]?.phase == .cancelled)
        let record = try #require(manager.storedRecord("dl-1"))
        #expect(record.quality == "original")
        #expect(record.isPlayable)
        #expect(manager.localMediaURL(downloadID: "dl-1") != nil)
        #expect(try Data(contentsOf: oldMedia) == oldData)
        #expect(manager.records.count == 1)
        #expect(outcomes.last?.outcome == "cancelled")
        #expect(!FileManager.default.fileExists(
            atPath: root.appendingPathComponent(".astrid-replacements").path))
    }

    @Test
    func serverConflictPreservesOriginalWithoutReplacementState() async throws {
        let root = tempRoot("conflict")
        defer { try? FileManager.default.removeItem(at: root) }
        let original = libraryEntry(quality: "original", revision: 1, size: Int64(media.count))
        let service = try serviceWithSnapshot(original)
        let transfer = ScriptedFileTransfer()
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        let oldMedia = try await completeInitial(manager: manager, service: service, transfer: transfer)
        let problem = SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/conflict",
            title: "Conflict", status: 409, detail: "revision changed", instance: "")
        service.setCreateError(.problem(problem))

        do {
            try await manager.changeQuality(downloadID: "dl-1", to: "10mbps")
            Issue.record("expected conflict failure")
        } catch let failure as DownloadActionFailure {
            #expect(failure.message.contains("changed on the server"))
        }
        #expect(manager.replacementRecords.isEmpty)
        let record = try #require(manager.storedRecord("dl-1"))
        #expect(record.quality == "original")
        #expect(record.isPlayable)
        #expect(FileManager.default.fileExists(atPath: oldMedia.path))
        #expect(transfer.calls.count == 1)
    }

    @Test
    func interruptedSwapRestoresOriginalAndMarksReplacementFailed() async throws {
        let root = tempRoot("interrupted-swap")
        defer { try? FileManager.default.removeItem(at: root) }
        let original = libraryEntry(quality: "original", revision: 1, size: Int64(media.count))
        let service = try serviceWithSnapshot(original)
        let transfer = ScriptedFileTransfer()
        let manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        let oldMedia = try await completeInitial(
            manager: manager, service: service, transfer: transfer)
        let fileName = oldMedia.lastPathComponent
        let stagingID = "interrupted-swap"
        let backup = manager.replacementBackupRoot(stagingID)
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        try media.write(to: backup.appendingPathComponent(fileName))
        try Data(repeating: 9, count: 24).write(to: oldMedia)

        let replacementEntry = libraryEntry(quality: "10mbps", revision: 2, size: 24)
        let row = DownloadReplacementRecord(
            serverURL: manager.serverURL, profileID: manager.profileID, downloadID: "dl-1",
            quality: "10mbps", phase: .downloading,
            snapshot: DownloadReplacementSnapshot(entry: replacementEntry, quality: nil))
        row.stagingID = stagingID
        manager.modelContext.insert(row)
        try manager.modelContext.save()
        var outcomes: [WebDownloadQualityOutcome] = []
        manager.onQualityOutcome = { outcomes.append($0) }

        manager.reloadLocal()

        let record = try #require(manager.storedRecord("dl-1"))
        #expect(record.quality == "original")
        #expect(record.isPlayable)
        #expect(try Data(contentsOf: oldMedia) == media)
        #expect(manager.replacementRecords["dl-1"]?.phase == .failed)
        #expect(manager.replacementRecords["dl-1"]?.errorMessage?.contains("interrupted") == true)
        #expect(!FileManager.default.fileExists(atPath: manager.replacementBaseURL.path))
        #expect(outcomes.last?.outcome == "failed")
    }
}
