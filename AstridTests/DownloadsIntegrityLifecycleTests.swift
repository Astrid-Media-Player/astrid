//
//  DownloadsIntegrityLifecycleTests.swift
//  AstridTests
//
//  Media integrity hashing, offline audio/subtitle availability, account
//  isolation and local deletion safety.
//

import CryptoKit
import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct ManifestMutationError: Error {}

private func manifestByMutating(
    _ response: DownloadManifestResponse, _ mutate: (inout [String: Any]) throws -> Void
) throws -> DownloadManifestResponse {
    guard let root = try JSONSerialization.jsonObject(with: response.raw) as? [String: Any] else {
        throw ManifestMutationError()
    }
    var copy = root
    try mutate(&copy)
    let data = try JSONSerialization.data(withJSONObject: copy, options: [.sortedKeys])
    return DownloadManifestResponse(
        manifest: try JSONDecoder().decode(DownloadManifest.self, from: data), raw: data)
}

private func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private let mediaBody = Data("0123456789ab".utf8)

@Suite("Download integrity, playback availability and isolation")
@MainActor
struct DownloadsIntegrityLifecycleTests {
    private func makeRoot() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    private func manager(
        root: URL, service: ScriptedDownloadService, transfer: ScriptedFileTransfer
    ) throws -> DownloadManager {
        try makeTestDownloadManager(root: root, service: service, transfer: transfer)
    }

    @Test
    func matchingSHA256CompletesWhileMismatchedHashFailsAndRemovesThePartial() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let goodHash = "sha256:\(sha256Hex(mediaBody))"
        let goodManifest = try manifestByMutating(
            try downloadTestManifest(downloadID: "dl-good", expectedBytes: 12)
        ) { root in
            var integrity = root["integrity"] as? [String: Any] ?? [:]
            integrity["media_file_hash"] = goodHash
            root["integrity"] = integrity
        }
        service.setManifest(goodManifest, for: "dl-good")
        transfer.setBody(mediaBody, for: "dl-good")
        service.setListSnapshot([DownloadEntry(
            id: "dl-good", contentID: "movie:heat", status: "ready")])
        let manager = try manager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload { manager.storedRecord("dl-good")?.isPlayable == true }
        #expect(manager.storedRecord("dl-good")?.errorMessage == nil)

        let badHash = "sha256:" + String(repeating: "0", count: 64)
        let badManifest = try manifestByMutating(
            try downloadTestManifest(downloadID: "dl-bad", expectedBytes: 12)
        ) { root in
            var integrity = root["integrity"] as? [String: Any] ?? [:]
            integrity["media_file_hash"] = badHash
            root["integrity"] = integrity
        }
        service.setManifest(badManifest, for: "dl-bad")
        transfer.setBody(mediaBody, for: "dl-bad")
        service.setListSnapshot([
            DownloadEntry(id: "dl-good", contentID: "movie:heat", status: "completed"),
            DownloadEntry(id: "dl-bad", contentID: "movie:other", status: "ready")
        ])
        manager.sync()
        await waitForDownload { manager.storedRecord("dl-bad")?.phase == .failed }
        let failed = try #require(manager.storedRecord("dl-bad"))
        #expect(failed.errorMessage?.contains("damaged") == true)
        #expect(!manager.isRetrying("dl-bad"))
        #expect(!FileManager.default.fileExists(
            atPath: manager.store.partialURL(
                serverURL: manager.serverURL, profileID: manager.profileID,
                downloadID: "dl-bad").path))
        #expect(manager.localMediaURL(downloadID: "dl-bad") == nil)
    }

    @Test
    func sameSizeContentCorruptionIsCaughtByHashOnReload() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let manifest = try manifestByMutating(
            try downloadTestManifest(downloadID: "dl-1", expectedBytes: 12)
        ) { root in
            var integrity = root["integrity"] as? [String: Any] ?? [:]
            integrity["media_file_hash"] = "sha256:\(sha256Hex(mediaBody))"
            root["integrity"] = integrity
        }
        service.setManifest(manifest, for: "dl-1")
        transfer.setBody(mediaBody, for: "dl-1")
        service.setListSnapshot([DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "ready")])
        let manager = try manager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        manager.sync()
        await waitForDownload { manager.storedRecord("dl-1")?.isPlayable == true }
        let file = try #require(manager.localMediaURL(downloadID: "dl-1"))
        try Data("0123456789XY".utf8).write(to: file)
        manager.reloadLocal()
        let record = try #require(manager.storedRecord("dl-1"))
        #expect(record.phase == .failed)
        #expect(record.errorMessage?.contains("damaged") == true)
        // Unrecognisable scanner hashes stay opaque rather than failing.
        #expect(manager.store.normalizedSHA256("scanner-hash") == nil)
        #expect(manager.store.normalizedSHA256("sha256:\(sha256Hex(mediaBody))")
            == sha256Hex(mediaBody))
    }

    @Test
    func offlinePlanCarriesManifestAudioTracksAndValidSubtitleOnly() throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = try manifestByMutating(
            try downloadTestManifest(
                downloadID: "dl-1", expectedBytes: 12,
                subtitleURL: "/api/v2/downloads/dl-1/subtitles/external:0")
        ) { root in
            root["selected_audio_track_index"] = 1
            root["audio_tracks"] = [
                ["index": 0, "language": "eng", "codec": "aac", "channels": 2, "default": true],
                ["index": 1, "language": "jpn", "codec": "eac3", "channels": 6, "default": false,
                 "title": "Japanese 5.1"]
            ]
            var subtitles = root["subtitles"] as? [[String: Any]] ?? []
            if !subtitles.isEmpty {
                var first = subtitles[0]
                first["file_size"] = 999
                subtitles[0] = first
            }
            root["subtitles"] = subtitles
        }
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let manager = try manager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        let scope = ProfileScope(
            baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
            profileID: "p1", profileToken: nil)
        let entry = DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")
        let record = OfflineDownloadRecord(
            serverURL: manager.serverURL, profileID: "p1", entry: entry,
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready)
        record.hasManifest = true
        record.mediaFileName = "media.mp4"
        record.bytesDownloaded = 12
        record.fileSize = 12
        manager.modelContext.insert(record)
        try manager.modelContext.save()
        try manager.store.writeManifest(
            manifest.raw, serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1")
        let media = manager.store.mediaURL(
            serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1", fileName: "media.mp4")
        try mediaBody.write(to: media)
        let subtitle = try #require(manifest.manifest.subtitles.first)
        try manager.store.writeSubtitle(
            subtitle, data: Data("WEBVTT\n\n".utf8), serverURL: manager.serverURL,
            profileID: "p1", downloadID: "dl-1")
        manager.reloadLocal()

        let data = try #require(manager.offlinePlaybackData(downloadID: "dl-1"))
        // The cached subtitle does not match its manifest file_size, so it is
        // omitted rather than presented as a broken track.
        #expect(data.subtitles.isEmpty)
        let request = OfflinePlaybackBuilder.makeRequest(data: data, manager: manager, scope: scope)
        #expect(request.audioTracks.count == 2)
        #expect(request.audioTracks[1].language == "jpn")
        #expect(request.audioTracks[1].title == "Japanese 5.1")
        #expect(request.audioTracks[1].channels == 6)
        #expect(request.effectiveAudioTrackIndex == 1)

        // A file whose size changed after entering the library cannot play.
        try Data("0123".utf8).write(to: media)
        #expect(manager.offlinePlaybackData(downloadID: "dl-1") == nil)
    }

    @Test
    func profileIsolationKeepsFilesRecordsAndQueuedProgressSeparate() throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(
            for: OfflineDownloadRecord.self, OfflineProgressRecord.self, DownloadSubscriptionRecord.self,
            DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self, DownloadWaitRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let service = ScriptedDownloadService()
        let serviceURL = "http://a.test:8090"
        let store = OfflineDownloadStore(root: root)
        let entry = DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")
        let record = OfflineDownloadRecord(
            serverURL: serviceURL, profileID: "p1", entry: entry,
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready)
        context.insert(record)
        context.insert(OfflineProgressRecord(
            serverURL: serviceURL, profileID: "p1", mediaItemID: "movie:heat",
            positionMs: 42_000, durationMs: 120_000, updatedAt: "2026-01-01T00:00:00.000Z"))
        try context.save()
        try store.ensureDirectory(serverURL: serviceURL, profileID: "p1", downloadID: "dl-1")
        try mediaBody.write(to: store.partialURL(
            serverURL: serviceURL, profileID: "p1", downloadID: "dl-1"))

        let baseURL = URL(string: serviceURL) ?? URL(fileURLWithPath: "/")
        let scopeP1 = ProfileScope(
            baseURL: baseURL, accessToken: "token", profileID: "p1",
            profileToken: nil)
        let scopeP2 = ProfileScope(
            baseURL: baseURL, accessToken: "token", profileID: "p2",
            profileToken: nil)
        let first = DownloadManager(
            serverURL: serviceURL, profileID: "p1", modelContext: context,
            scope: { scopeP1 }, capability: { nil }, service: service,
            fileTransfer: ScriptedFileTransfer(), store: store)
        let second = DownloadManager(
            serverURL: serviceURL, profileID: "p2", modelContext: context,
            scope: { scopeP2 }, capability: { nil }, service: service,
            fileTransfer: ScriptedFileTransfer(), store: store)
        defer {
            first.retire()
            second.retire()
        }
        #expect(first.records.map(\.downloadID) == ["dl-1"])
        #expect(second.records.isEmpty)
        #expect(first.pendingProgressCount == 1)
        #expect(second.pendingProgressCount == 0)
        #expect(first.profileBytes() == 12)
        #expect(second.profileBytes() == 0)
        #expect(first.offlinePlaybackData(downloadID: "dl-1") == nil) // no manifest yet
        #expect(second.offlinePlaybackData(downloadID: "dl-1") == nil)
        #expect(store.profileDirectory(serverURL: serviceURL, profileID: "p1")
            != store.profileDirectory(serverURL: serviceURL, profileID: "p2"))
    }

    @Test
    func deletingADownloadNeverTouchesUnrelatedFilesOrLibraryContent() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        let transfer = ScriptedFileTransfer()
        let manager = try manager(root: root, service: service, transfer: transfer)
        defer { manager.retire() }
        let entry = DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready")
        let record = OfflineDownloadRecord(
            serverURL: manager.serverURL, profileID: "p1", entry: entry,
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready)
        record.hasManifest = true
        record.mediaFileName = "media.mp4"
        manager.modelContext.insert(record)
        try manager.modelContext.save()
        manager.reloadLocal()
        let downloadDirectory = manager.store.directory(
            serverURL: manager.serverURL, profileID: "p1", downloadID: "dl-1")
        try FileManager.default.createDirectory(at: downloadDirectory, withIntermediateDirectories: true)
        try mediaBody.write(to: downloadDirectory.appendingPathComponent("media.mp4"))
        let unknownFolder = manager.store.profileDirectory(
            serverURL: manager.serverURL, profileID: "p1").appendingPathComponent("keep-me")
        try FileManager.default.createDirectory(at: unknownFolder, withIntermediateDirectories: true)
        try mediaBody.write(to: unknownFolder.appendingPathComponent("note.txt"))
        let sibling = manager.store.root.appendingPathComponent("outside.txt")
        try mediaBody.write(to: sibling)

        await manager.deleteDownload("dl-1")
        #expect(service.deleted == ["dl-1"])
        #expect(!FileManager.default.fileExists(atPath: downloadDirectory.path))
        #expect(FileManager.default.fileExists(atPath: unknownFolder.appendingPathComponent("note.txt").path))
        #expect(FileManager.default.fileExists(atPath: sibling.path))
        #expect(manager.records.isEmpty)
    }
}
