//
//  DownloadLibraryConsistencyTests.swift
//  AstridTests
//
//  Rows and files stay in step when a sync races a local change, a save fails,
//  a drive is away or a quality change is interrupted.
//

import CryptoKit
import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct DownloadLibraryConsistencyTests {
    private let media = Data("0123456789ab".utf8)
    private let manager: DownloadManager
    private let service = ScriptedDownloadService()
    private let transfer = ScriptedFileTransfer()
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "astrid-consistency-\(UUID().uuidString)")

    init() throws {
        manager = try makeTestDownloadManager(root: root, service: service, transfer: transfer)
    }

    private func entry(_ id: String = "dl-1", revision: Int = 1) -> DownloadEntry {
        DownloadEntry(id: id, contentID: "movie:\(id)", status: "ready", quality: "original", revision: revision)
    }

    /// Downloads one title to completion and returns its media file.
    private func completeDownload(hash: String? = nil) async throws -> URL {
        var manifest = try downloadTestManifest(downloadID: "dl-1", expectedBytes: Int64(media.count))
        if let hash {
            let text = String(bytes: manifest.raw, encoding: .utf8)?.replacingOccurrences(
                of: #""metadata_etag""#, with: #""media_file_hash":"\#(hash)","metadata_etag""#)
            let raw = Data(try #require(text).utf8)
            manifest = DownloadManifestResponse(
                manifest: try JSONDecoder().decode(DownloadManifest.self, from: raw), raw: raw)
        }
        service.setManifest(manifest, for: "dl-1")
        service.setListSnapshot([entry()])
        transfer.setBody(media, for: "dl-1")
        manager.sync()
        await waitForDownload { manager.storedRecord("dl-1")?.isPlayable == true && manager.syncTask == nil }
        return try #require(manager.localMediaURL(downloadID: "dl-1"))
    }

    private func syncAndWait() async {
        manager.sync()
        await waitForDownload { manager.syncTask == nil }
    }

    private func cleanUp() {
        manager.retire()
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Duplicate movie merges

    private func downloadMovies(_ providers: [[String: String]]) async throws {
        let entries = providers.indices.map { entry("movie-\($0)") }
        for (row, ids) in zip(entries, providers) {
            service.setManifest(try downloadTestManifest(
                downloadID: row.id, contentID: row.contentID, expectedBytes: Int64(media.count),
                subtitleURL: "/api/v2/downloads/\(row.id)/subtitles/external:0",
                movieProviderIDs: ids), for: row.id)
            transfer.setBody(media, for: row.id)
        }
        service.setListSnapshot(entries)
        await syncAndWait()
        await waitForDownload { manager.records.allSatisfy(\.hasReportedCompletion) }
        try #require(manager.records.filter(\.isPlayable).count == entries.count)
    }

    @Test
    func aMergeKeepsBothBundlesAndRecoversTheMovieFromTheLastPage() async throws {
        defer { cleanUp() }
        try await downloadMovies([["tmdb": "42"], ["tmdb": "42", "imdb": "tt42"]])
        service.setListPages([[DownloadEntry(id: "another", contentID: "other", status: "failed")], [
            DownloadEntry(id: "movie-1", contentID: "rescanned", status: "completed")
        ]])
        await syncAndWait()
        #expect(manager.storedRecord("movie-0")?.phase == .orphaned)
        #expect(manager.storedRecord("movie-1")?.phase == .ready)
        manager.serverAvailable = { false }
        manager.refreshAll()
        for id in ["movie-0", "movie-1"] {
            let playback = try #require(manager.offlinePlaybackData(downloadID: id))
            #expect(playback.mediaItemID == "rescanned")
            #expect(playback.subtitles.count == 1)
            #expect(try Data(contentsOf: playback.mediaURL) == media)
        }
        #expect(service.deleted.isEmpty)
    }

    @Test
    func ambiguousOrConflictingProviderIDsDoNotRetargetAnOrphan() async throws {
        defer { cleanUp() }
        try await downloadMovies([["tmdb": "42", "imdb": "tt42"], ["tmdb": "42"], ["imdb": "tt42"],
                                  ["tmdb": "42", "imdb": "tt43"]])
        service.setListSnapshot([entry("movie-1"), entry("movie-2"), entry("movie-3")])
        await syncAndWait()
        #expect(manager.storedRecord("movie-0")?.contentID == "movie:movie-0")
        service.setListSnapshot([entry("movie-3")])
        await syncAndWait()
        #expect(manager.storedRecord("movie-0")?.contentID == "movie:movie-0")
    }

    @Test(arguments: [1, 2])
    func revokedMoviesAreConfirmedIndividuallyAfterReconnect(count: Int) async throws {
        defer { cleanUp() }
        try await downloadMovies([["tmdb": "42"], ["tmdb": "42"]])
        let revoked = (0..<count).map { DownloadEntry(id: "movie-\($0)", contentID: "gone", status: "revoked") }
        service.setListSnapshot(revoked + (count == 1 ? [entry("movie-1")] : []))
        service.setDeleteError(.network(URLError(.notConnectedToInternet)))
        await syncAndWait()
        for row in revoked {
            #expect(manager.storedRecord(row.id)?.pendingDelete == true)
            let folder = manager.store.directory(serverURL: manager.serverURL, profileID: manager.profileID, downloadID: row.id)
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }
        service.setDeleteError(nil)
        manager.refreshAll()
        await manager.syncTask?.value
        #expect(service.deleted == revoked.map(\.id) + revoked.map(\.id))
        #expect(manager.records.count == 2 - count)
        if count == 1 { #expect(manager.offlinePlaybackData(downloadID: "movie-1") != nil) }
    }

    @Test
    func aForeignDevicePageCannotRevokeOrDiscardLocalRows() async throws {
        defer { cleanUp() }
        _ = try await completeDownload()
        service.setListPages([[DownloadEntry(id: "dl-1", contentID: "gone", status: "revoked")],
                              [DownloadEntry(id: "foreign", contentID: "other", deviceID: "other-device", status: "ready")]])
        await syncAndWait()
        #expect(manager.lastError != nil)
        #expect(manager.offlinePlaybackData(downloadID: "dl-1") != nil)
        #expect(manager.storedRecord("foreign") == nil)
        #expect(service.deleted.isEmpty)
    }

    // MARK: - Sync races

    @Test
    func aDownloadCreatedWhileTheListingIsInFlightIsKept() async throws {
        defer { cleanUp() }
        service.setListSnapshot([])
        service.setManifestError(.network(URLError(.timedOut)))
        service.duringList = { [manager] in
            _ = manager.upsert(entry: DownloadEntry(id: "new", contentID: "movie:new", status: "preparing"), facts: nil)
            manager.saveContext()
        }
        await syncAndWait()
        #expect(manager.storedRecord("new") != nil)
    }

    @Test
    func aDownloadDeletedWhileTheListingIsInFlightDoesNotReturn() async throws {
        defer { cleanUp() }
        _ = try await completeDownload()
        service.duringList = { [manager] in await manager.deleteDownload("dl-1") }
        await syncAndWait()
        #expect(manager.records.isEmpty)
    }

    @Test
    func aListingThatStopsEarlyRemovesNothing() async throws {
        defer { cleanUp() }
        manager.modelContext.insert(OfflineDownloadRecord(
            serverURL: manager.serverURL, profileID: "p1", entry: entry("paused"),
            title: "Paused", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .paused))
        manager.saveContext()
        manager.reloadLocal()
        service.setListSnapshot([])
        service.listPage = DownloadPageInfo(hasMore: true, nextCursor: nil)
        await syncAndWait()
        #expect(manager.storedRecord("paused")?.phase == .paused)
        #expect(manager.lastError != nil)
    }

    @Test
    func anOlderListingDoesNotRewindTheRevision() async throws {
        defer { cleanUp() }
        let url = try await completeDownload()
        manager.storedRecord("dl-1")?.revision = 3
        manager.saveContext()
        await syncAndWait()
        #expect(manager.storedRecord("dl-1")?.revision == 3)
        service.setListSnapshot([entry(revision: 3)])
        await syncAndWait()
        #expect(try Data(contentsOf: url) == media)
        #expect(transfer.calls.count == 1)
    }

    // MARK: - Files follow the saved row

    @Test
    func aFailedSaveKeepsTheCopyANewRevisionWouldReplace() async throws {
        defer { cleanUp() }
        let url = try await completeDownload()
        manager.saveHandler = { _ in throw CocoaError(.fileWriteOutOfSpace) }
        service.setListSnapshot([entry(revision: 2)])
        await syncAndWait()
        #expect(try Data(contentsOf: url) == media)
        #expect(manager.storedRecord("dl-1")?.isPlayable == true)
        #expect(manager.storedRecord("dl-1")?.revision == 1)
    }

    @Test
    func deletingWhileTheDriveIsAwayRemovesTheFilesOnceItReturns() async throws {
        defer { cleanUp() }
        let url = try await completeDownload()
        let parked = root.appendingPathExtension("parked")
        try FileManager.default.moveItem(at: root, to: parked)
        manager.reloadLocal()
        #expect(!manager.isStorageAvailable)
        await manager.deleteDownload("dl-1")
        #expect(service.deleted == ["dl-1"])
        #expect(manager.storedRecord("dl-1")?.pendingDelete == true)

        try FileManager.default.moveItem(at: parked, to: root)
        manager.reloadLocal()
        service.setListSnapshot([])
        await syncAndWait()
        #expect(manager.records.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test
    func mediaThatCannotBeReadIsNotCalledDamaged() async throws {
        defer { cleanUp() }
        let hash = SHA256.hash(data: media).map { String(format: "%02x", $0) }.joined()
        let url = try await completeDownload(hash: hash)
        manager.mediaVerificationStamps.removeAll()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        manager.reloadLocal()
        #expect(manager.storedRecord("dl-1")?.phase == .ready)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try Data("ba9876543210".utf8).write(to: url)
        manager.reloadLocal()
        #expect(manager.storedRecord("dl-1")?.phase == .failed)
    }

    // MARK: - Interrupted quality changes

    @Test
    func anOriginalThatCouldNotBeMovedBackIsRestoredLater() async throws {
        defer { cleanUp() }
        let url = try await completeDownload()
        let changed = DownloadEntry(
            id: "dl-1", contentID: "movie:dl-1", status: "ready", quality: "10mbps", revision: 2)
        service.setCreatePages([DownloadCreateResponse(items: [changed])])
        service.setManifest(try downloadTestManifest(downloadID: "dl-1", revision: 2), for: "dl-1")
        transfer.setBody(Data("replacement".utf8), for: "dl-1")
        // The swap's save fails while the folder holding the backup is locked,
        // so the original cannot be moved back straight away.
        let base = manager.replacementBaseURL
        manager.saveHandler = { [manager] context in
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: base.path),
                  names.contains(where: { $0.hasPrefix("backup-") }) else {
                try context.save()
                return
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: base.path)
            manager.saveHandler = { try $0.save() }
            throw CocoaError(.fileWriteOutOfSpace)
        }
        try await manager.changeQuality(downloadID: "dl-1", to: "10mbps")
        await waitForDownload { manager.replacementRecord(for: "dl-1")?.phase == .failed }
        #expect(manager.replacementRecord(for: "dl-1")?.stagingID != nil)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.path)
        manager.reloadLocal()
        #expect(try Data(contentsOf: url) == media)
        #expect(manager.storedRecord("dl-1")?.isPlayable == true)
        #expect(manager.replacementRecord(for: "dl-1")?.stagingID == nil)
    }

    @Test
    func leftoverReplacementFoldersAreRemovedOnlyWhenNothingNeedsThem() async throws {
        defer { cleanUp() }
        let url = try await completeDownload()
        let files = FileManager.default
        let base = manager.replacementBaseURL
        let manifest = try downloadTestManifest(downloadID: "dl-1").raw
        for name in ["staging-old", "backup-old", "backup-unknown", "notes"] {
            try files.createDirectory(at: base.appending(path: name), withIntermediateDirectories: true)
        }
        try manifest.write(to: base.appending(path: "backup-old/manifest.json"))

        // The live copy is gone, so the backup may be the only one left.
        let parked = url.appendingPathExtension("parked")
        try files.moveItem(at: url, to: parked)
        manager.removeUnreferencedReplacements()
        #expect(Set(try files.contentsOfDirectory(atPath: base.path)) == ["backup-old", "backup-unknown", "notes"])

        try files.moveItem(at: parked, to: url)
        manager.removeUnreferencedReplacements()
        #expect(Set(try files.contentsOfDirectory(atPath: base.path)) == ["backup-unknown", "notes"])
    }

    // MARK: - Names and errors

    @Test(arguments: ["é", "한", "漢", "a"])
    func longTitlesProduceNamesTheVolumeAccepts(character: String) throws {
        defer { cleanUp() }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let title = String(repeating: character, count: 200)
        let manifest = try downloadTestManifest(downloadID: "dl-1", title: title).manifest
        let name = manager.store.friendlyMediaFileName(manifest: manifest, fileExtension: "mkv", fallback: "x")
        try media.write(to: root.appending(path: name))
        #expect(name.hasSuffix(".mkv"))
    }

    @Test
    func aFullDiskIsNamedWhenTheWriteErrorIsWrapped() {
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
            NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        ])
        #expect(DownloadFileTransferError(writing: wrapped) == .insufficientSpace)
        #expect(DownloadFileTransferError(writing: CocoaError(.fileWriteNoPermission)) == .localFile)
    }
}

// MARK: - Registry refresh on reconnect

extension DownloadLibraryConsistencyTests {
    @Test
    func reconnectDropsUnfinishedAndFailedRowsBeforeRetrying() async throws {
        defer { cleanUp() }
        let waiting = manager.upsert(entry: entry("waiting"), facts: nil)
        waiting.phase = .waiting
        manager.upsert(entry: entry("failed"), facts: nil).phase = .failed
        try manager.modelContext.save()
        service.setListSnapshot([])
        service.duringList = { [manager] in
            manager.startPendingTransfers()
            #expect(manager.transferTasks.isEmpty)
        }
        manager.refreshAll()
        await manager.syncTask?.value
        #expect(manager.records.isEmpty)
        #expect(service.manifestsRead.isEmpty)
        #expect(service.deleted.isEmpty)
    }

    @Test
    func failedRefreshBlocksLaterTransferRetriesUntilACompleteListing() async throws {
        defer { cleanUp() }
        manager.upsert(entry: entry("removed"), facts: nil).phase = .failed
        try manager.modelContext.save()
        service.setListPages([[entry("partial")], [entry("unused")]])
        let timeout = SiloAPIError.network(URLError(.timedOut))
        service.listErrorsByRequest = [2: timeout, 3: timeout]
        manager.refreshAll()
        await manager.syncTask?.value
        #expect(service.listCursors == [nil, "list-1", nil])
        #expect(manager.storedRecord("partial") == nil)
        #expect(manager.storedRecord("removed")?.phase == .failed)

        await manager.retryTransfer("removed")
        #expect(manager.transferTasks.isEmpty)
        #expect(manager.storedRecord("removed")?.phase == .waiting)

        service.setListSnapshot([entry("survivor")])
        service.setManifest(try downloadTestManifest(downloadID: "survivor"), for: "survivor")
        await syncAndWait()
        await waitForDownload { manager.storedRecord("survivor")?.isPlayable == true }
        #expect(manager.storedRecord("removed") == nil)
        #expect(service.manifestsRead == ["survivor"])
        #expect(manager.storedRecord("survivor")?.isPlayable == true)
    }

    @Test
    func transientRefreshFailureRecoversWithoutAnotherReconnect() async throws {
        defer { cleanUp() }
        manager.upsert(entry: entry("removed"), facts: nil).phase = .waiting
        try manager.modelContext.save()
        service.listErrorsByRequest = [1: .network(URLError(.timedOut))]
        service.setListSnapshot([])
        manager.refreshAll()
        await manager.syncTask?.value
        #expect(service.listCursors == [nil, nil])
        #expect(manager.records.isEmpty)
        #expect(manager.lastError == nil)
        #expect(service.manifestsRead.isEmpty)
    }
}
