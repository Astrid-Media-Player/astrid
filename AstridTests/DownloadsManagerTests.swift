//
//  DownloadsManagerTests.swift
//  AstridTests
//
//  The managed download lifecycle without a server: registry reconciliation,
//  resumable local storage, status reports, revocation and deletion
//  tombstones.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct DownloadsManagerTests {
    private let root: URL

    init() {
        root = FileManager.default.temporaryDirectory.appending(path: "astrid-downloads-\(UUID().uuidString)")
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
    func readyEntryIsDownloadedManifestedReportedAndPlayable() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let manifest = try downloadTestManifest(
            downloadID: "dl-1", expectedBytes: 12,
            subtitleURL: "/api/v2/downloads/dl-1/subtitles/external:0")
        let entry = DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)
        service.setListPages([[entry]])
        service.setManifest(manifest, for: "dl-1")
        transfer.setBody(Data("0123456789ab".utf8), for: "dl-1")
        let manager = try makeManager(service: service, transfer: transfer)
        defer { manager.retire() }

        manager.sync()
        await waitForDownload {
            manager.records.first?.isPlayable == true
                && manager.records.first?.hasReportedCompletion == true
        }

        let record = try #require(manager.records.first)
        #expect(record.downloadID == "dl-1")
        #expect(record.title == "Heat")
        #expect(record.kind == "movie")
        #expect(record.bytesDownloaded == 12)
        #expect(record.phase == .ready)
        #expect(record.hasManifest)
        let fileName = try #require(record.mediaFileName)
        #expect(fileName == "Heat (1995).mp4")
        let media = manager.store.mediaURL(
            serverURL: manager.serverURL, profileID: manager.profileID,
            downloadID: "dl-1", fileName: fileName)
        #expect(try Data(contentsOf: media) == Data("0123456789ab".utf8))
        #expect(manager.store.readManifest(
            serverURL: manager.serverURL, profileID: manager.profileID, downloadID: "dl-1") == manifest.raw)
        let subtitle = try #require(manifest.manifest.subtitles.first)
        #expect(FileManager.default.fileExists(atPath: manager.store.subtitleFileURL(
            for: subtitle, serverURL: manager.serverURL, profileID: manager.profileID,
            downloadID: "dl-1").path))

        let reports = service.reported
        #expect(reports.map(\.1.status) == ["downloading", "completed"])
        #expect(reports.allSatisfy { $0.1.revision == 1 })
        #expect(service.manifestsRead == ["dl-1"])
        #expect(service.assetsFetched.contains("/api/v2/downloads/dl-1/artwork/poster"))
        #expect(service.assetsFetched.contains("/api/v2/downloads/dl-1/subtitles/external:0"))
        #expect(manager.offlinePlaybackData(downloadID: "dl-1")?.mediaURL == media)
    }

    @Test
    func aNewRevisionReplacesTheLocalCopy() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let first = try downloadTestManifest(downloadID: "dl-1", revision: 1)
        let second = try downloadTestManifest(downloadID: "dl-1", title: "Heat (new)", revision: 2)
        service.setListPages([[DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)]])
        service.setManifest(first, for: "dl-1")
        let manager = try makeManager(service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload {
            manager.records.first?.isPlayable == true
                && manager.records.first?.hasReportedCompletion == true
        }

        service.setListPages([[DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready", revision: 2)]])
        service.setManifest(second, for: "dl-1")
        transfer.setBody(Data("new-bytes-1234".utf8), for: "dl-1")
        manager.sync()
        await waitForDownload {
            manager.records.first?.revision == 2
                && manager.records.first?.isPlayable == true
                && manager.records.first?.hasReportedCompletion == true
                && manager.records.first?.title == "Heat (new)"
        }
        #expect(service.manifestsRead.count == 2)
        #expect(transfer.calls.count == 2)
        let reports = service.reported
        #expect(reports.filter { $0.1.status == "completed" }.map(\.1.revision) == [1, 2])
        let record = try #require(manager.records.first)
        let media = manager.store.mediaURL(
            serverURL: manager.serverURL, profileID: manager.profileID,
            downloadID: "dl-1", fileName: try #require(record.mediaFileName))
        #expect(try Data(contentsOf: media) == Data("new-bytes-1234".utf8))
    }

    @Test
    func preparingRowsArePolledUntilReady() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let preparing = DownloadEntry(
            id: "dl-prep", contentID: "movie:heat", status: "preparing", revision: 1,
            preparation: DownloadPreparation(state: "running", queuePosition: nil, progress: 0.5, remainingSeconds: 12))
        let ready = DownloadEntry(id: "dl-prep", contentID: "movie:heat", status: "ready", revision: 1)
        service.setListSnapshot([preparing])
        service.setManifest(try downloadTestManifest(downloadID: "dl-prep"), for: "dl-prep")
        let manager = try makeManager(service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload { manager.records.first?.phase == .preparing }
        #expect(manager.records.first?.preparationProgress == 0.5)

        service.setListSnapshot([ready])
        await waitForDownload {
            manager.records.first?.isPlayable == true
                && manager.records.first?.hasReportedCompletion == true
        }
        #expect(service.listCursors.count >= 2)
        #expect(manager.records.first?.phase == .ready)
    }

    @Test
    func revocationRemovesLocalFilesAndConfirmsDeletionWhenCapabilityAllows() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let entry = DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)
        service.setListPages([[entry]])
        service.setManifest(try downloadTestManifest(downloadID: "dl-1"), for: "dl-1")
        let manager = try makeManager(service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload {
            manager.records.first?.isPlayable == true
                && manager.records.first?.hasReportedCompletion == true
        }
        let directory = manager.store.directory(
            serverURL: manager.serverURL, profileID: manager.profileID, downloadID: "dl-1")
        #expect(FileManager.default.fileExists(atPath: directory.path))

        service.setListPages([[DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "revoked", revision: 1)]])
        manager.sync()
        await waitForDownload { manager.records.isEmpty }
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(service.deleted == ["dl-1"])
    }

    @Test
    func revokedLocalCopyStaysPlayableWhenServerDoesNotRemoveIt() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let entry = DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)
        service.setListPages([[entry]])
        service.setManifest(try downloadTestManifest(downloadID: "dl-1"), for: "dl-1")
        let manager = try makeManager(
            service: service, transfer: transfer,
            capability: managerCapability { $0.revokedRemovesLocal = false })
        defer { manager.retire() }
        manager.sync()
        await waitForDownload {
            manager.records.first?.isPlayable == true
                && manager.records.first?.hasReportedCompletion == true
        }
        service.setListPages([[DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "revoked", revision: 1)]])
        manager.sync()
        await waitForDownload { manager.records.first?.serverStatus == "revoked" }
        #expect(manager.records.first?.isPlayable == true)
        #expect(service.deleted.isEmpty)
    }

    @Test
    func failedTransferKeepsItsErrorAndRetries() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        service.setListPages([[DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)]])
        service.setManifest(try downloadTestManifest(downloadID: "dl-1"), for: "dl-1")
        let offline = SiloAPIError.network(URLError(.notConnectedToInternet))
        transfer.setErrors([offline, offline, offline], for: "dl-1")
        let manager = try makeManager(service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload { manager.records.first?.phase == .failed }
        let record = try #require(manager.records.first)
        #expect(record.errorMessage == L10n.string("Astrid couldn't reach the server."))
        #expect(!record.isPlayable)
        #expect(service.reported.map(\.1.status) == ["downloading"])

        await manager.retryTransfer("dl-1")
        await waitForDownload {
            manager.records.first?.isPlayable == true
                && manager.records.first?.hasReportedCompletion == true
        }
        #expect(manager.records.first?.phase == .ready)
        #expect(service.reported.map(\.1.status) == ["downloading", "downloading", "completed"])
    }

    @Test
    func expiredPreparedFileAsksToPrepareAgain() async throws {
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        service.setListPages([[DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "ready", revision: 1)]])
        service.setManifest(try downloadTestManifest(downloadID: "dl-1"), for: "dl-1")
        service.setPreparedEntry(DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "preparing",
            quality: "10mbps", deliveryFormat: "transcode", revision: 1), for: "dl-1")
        let expired = SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/prepared_file_expired",
            title: "Expired", status: 409, detail: "", instance: "")
        transfer.setErrors([.problem(expired)], for: "dl-1")
        let manager = try makeManager(service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload { manager.records.first?.phase == .preparing }
        #expect(service.prepared == ["dl-1"])
        #expect(manager.records.first?.errorMessage == nil)
    }

    @Test
    func deleteRemovesLocalFilesAndQueuesAnUnreachableServerDelete() async throws {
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
        service.setDeleteError(.network(URLError(.notConnectedToInternet)))
        await manager.deleteDownload("dl-1")
        let record = try #require(manager.records.first)
        #expect(record.pendingDelete)
        #expect(record.phase == .revoked)
        #expect(manager.store.localByteCount(
            serverURL: manager.serverURL, profileID: manager.profileID,
            downloadID: "dl-1", mediaFileName: record.mediaFileName) == 0)

        service.setDeleteError(nil)
        service.setListPages([[DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")]])
        manager.sync()
        await waitForDownload { manager.records.isEmpty }
        #expect(service.deleted == ["dl-1", "dl-1"])
    }

}
