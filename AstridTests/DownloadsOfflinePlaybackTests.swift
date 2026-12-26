//
//  DownloadsOfflinePlaybackTests.swift
//  AstridTests
//
//  Local playback from a completed download: the synthetic plan names the
//  local file, local subtitles load without the network, and progress samples
//  are queued into the offline reconciliation table.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct SeededPlayback {
    let manifest: DownloadManifestResponse
    let media: URL
    let subtitle: DownloadManifestSubtitle
    let subtitleData: Data
}

@MainActor
struct DownloadsOfflinePlaybackTests {
    private func seed(
        manager: DownloadManager, scope: ProfileScope, downloadID: String = "dl-1",
        title: String = "Heat", contentID: String = "movie:heat", type: String = "movie",
        episodeID: String? = nil, seriesTitle: String? = nil,
        seasonNumber: Int? = nil, episodeNumber: Int? = nil
    ) throws -> SeededPlayback {
        let manifest = try downloadTestManifest(
            downloadID: downloadID, contentID: contentID, title: title, expectedBytes: 12,
            subtitleURL: "/api/v2/downloads/\(downloadID)/subtitles/external:0",
            type: type, episodeID: episodeID, seriesTitle: seriesTitle,
            seasonNumber: seasonNumber, episodeNumber: episodeNumber)
        let entry = DownloadEntry(
            id: downloadID, contentID: contentID, episodeID: episodeID, status: "ready")
        let numbering = [seasonNumber, episodeNumber].compactMap { $0 }
        let episodeSubtitle = episodeID == nil || numbering.count < 2
            ? nil
            : "\(seriesTitle ?? title) · S\(numbering[0]) E\(numbering[1])"
        let record = OfflineDownloadRecord(
            serverURL: scope.baseURL.absoluteString, profileID: "p1", entry: entry,
            title: title, subtitle: episodeSubtitle,
            kind: type == "movie" ? "movie" : "episode",
            seriesID: episodeID == nil ? nil : contentID,
            seasonNumber: seasonNumber, episodeNumber: episodeNumber, phase: .ready)
        record.hasManifest = true
        record.mediaFileName = "media.mp4"
        record.durationSeconds = 120
        record.bytesDownloaded = 12
        record.fileSize = 12
        manager.modelContext.insert(record)
        try manager.modelContext.save()
        let store = manager.store
        try store.ensureDirectory(serverURL: manager.serverURL, profileID: "p1", downloadID: downloadID)
        try store.writeManifest(
            manifest.raw, serverURL: manager.serverURL, profileID: "p1", downloadID: downloadID)
        let media = store.mediaURL(
            serverURL: manager.serverURL, profileID: "p1", downloadID: downloadID, fileName: "media.mp4")
        try Data("0123456789ab".utf8).write(to: media)
        let subtitle = try #require(manifest.manifest.subtitles.first)
        let subtitleData = Data("WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nHello\n".utf8)
        try store.writeSubtitle(
            subtitle, data: subtitleData, serverURL: manager.serverURL, profileID: "p1",
            downloadID: downloadID)
        manager.reloadLocal()
        return SeededPlayback(manifest: manifest, media: media, subtitle: subtitle, subtitleData: subtitleData)
    }

    private func makeManagerAndRoot(
        scope: ProfileScope
    ) throws -> (DownloadManager, URL) {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "astrid-playback-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let container = try ModelContainer(
            for: OfflineDownloadRecord.self, OfflineProgressRecord.self, DownloadSubscriptionRecord.self,
            DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self, DownloadWaitRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let manager = DownloadManager(
            serverURL: scope.baseURL.absoluteString, profileID: "p1",
            modelContext: ModelContext(container), scope: { scope },
            capability: { DownloadPolicy(capability: managerCapability()) },
            service: ScriptedDownloadService(), fileTransfer: ScriptedFileTransfer(),
            store: OfflineDownloadStore(root: root), sleep: { _ in })
        return (manager, root)
    }

    private func assertProgress(_ manager: DownloadManager, positionMs: Int) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            let rows = try manager.modelContext.fetch(FetchDescriptor<OfflineProgressRecord>())
            if rows.first?.positionMs == positionMs { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        let rows = try manager.modelContext.fetch(FetchDescriptor<OfflineProgressRecord>())
        #expect(rows.first?.positionMs == positionMs)
    }

    @Test
    func localManifestBuildsAPlayablePlanWithLocalSubtitlesAndQueuedProgress() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "astrid-playback-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(
            for: OfflineDownloadRecord.self, OfflineProgressRecord.self, DownloadSubscriptionRecord.self,
            DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self, DownloadWaitRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let scope = ProfileScope(
            baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
            profileID: "p1", profileToken: nil)
        let manager = DownloadManager(
            serverURL: scope.baseURL.absoluteString, profileID: "p1",
            modelContext: ModelContext(container), scope: { scope },
            capability: { DownloadPolicy(capability: managerCapability()) },
            service: ScriptedDownloadService(), fileTransfer: ScriptedFileTransfer(),
            store: OfflineDownloadStore(root: root), sleep: { _ in })
        defer { manager.retire() }
        let seeded = try seed(manager: manager, scope: scope)
        let media = seeded.media
        let subtitleData = seeded.subtitleData

        manager.queueProgress(mediaItemID: "movie:heat", positionSeconds: 42, durationSeconds: 120)
        await waitForDownload { manager.pendingProgressCount == 0 }
        let data = try #require(manager.offlinePlaybackData(downloadID: "dl-1"))
        let request = OfflinePlaybackBuilder.makeRequest(data: data, manager: manager, scope: scope)
        #expect(data.title == "Heat")
        #expect(data.mediaURL == media)
        #expect(abs(data.resumePosition - 42) < 0.001)
        #expect(data.subtitles.count == 1)
        #expect(request.title == "Heat")
        #expect(request.itemID == "movie:heat")
        #expect(request.startRequest.startPositionSeconds == 42)
        #expect(request.watch.contentID == "movie:heat")
        let transport = try #require(request.transport as? OfflinePlaybackTransport)
        guard case .playable(let plan) = try await transport.start(request.startRequest) else {
            Issue.record("expected a playable offline decision")
            return
        }
        #expect(plan.stream.url == media.absoluteString)
        #expect(plan.timeline.playerStartSeconds == 42)
        #expect(plan.requestedMediaFileID == 42)
        let track = try #require(plan.subtitle.inventory.first)
        let subtitleURL = try #require(track.url)
        #expect(subtitleURL.hasPrefix("file://"))
        #expect(try await transport.fetchSubtitle(artifactURL: subtitleURL) == subtitleData)
        _ = try await transport.reportProgress(
            ProgressSample(
                installationID: "offline", sequence: 1, positionSeconds: 70, isPaused: true),
            sessionID: plan.sessionID)
        try await assertProgress(manager, positionMs: 70000)
    }

    @Test
    func localProgressOffersResumeAndExplicitStartPositions() async throws {
        let scope = ProfileScope(
            baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
            profileID: "p1", profileToken: nil)
        let (manager, root) = try makeManagerAndRoot(scope: scope)
        defer {
            manager.retire()
            try? FileManager.default.removeItem(at: root)
        }
        let seeded = try seed(manager: manager, scope: scope)
        manager.queueProgress(
            mediaItemID: "movie:heat", positionSeconds: 42, durationSeconds: 120, immediate: true)
        let data = try #require(manager.offlinePlaybackData(downloadID: "dl-1"))
        #expect(data.resumePosition == 42)
        #expect(data.savedResumePosition == 42)

        let resume = OfflinePlaybackBuilder.makeRequest(
            data: data, manager: manager, scope: scope, startPosition: data.savedResumePosition)
        let restart = OfflinePlaybackBuilder.makeRequest(
            data: data, manager: manager, scope: scope, startPosition: 0)
        #expect(resume.startRequest.startPositionSeconds == 42)
        #expect(restart.startRequest.startPositionSeconds == 0)
        #expect(resume.isOfflinePlayback)
        #expect(restart.isOfflinePlayback)
        let resumeTransport = try #require(resume.transport as? OfflinePlaybackTransport)
        let restartTransport = try #require(restart.transport as? OfflinePlaybackTransport)
        guard case .playable(let resumePlan) = try await resumeTransport.start(resume.startRequest),
              case .playable(let restartPlan) = try await restartTransport.start(restart.startRequest) else {
            Issue.record("expected playable offline plans")
            return
        }
        #expect(resumePlan.timeline.playerStartSeconds == 42)
        #expect(restartPlan.timeline.playerStartSeconds == 0)
        #expect(resumePlan.stream.url == seeded.media.absoluteString)
        #expect(restartPlan.stream.url == seeded.media.absoluteString)
    }

    @Test
    func briefAndCompletedLocalProgressStartsWithoutAResumePoint() async throws {
        let scope = ProfileScope(
            baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
            profileID: "p1", profileToken: nil)
        let (manager, root) = try makeManagerAndRoot(scope: scope)
        defer {
            manager.retire()
            try? FileManager.default.removeItem(at: root)
        }
        _ = try seed(manager: manager, scope: scope)
        for (positionSeconds, durationSeconds) in [(20.0, 120.0), (30.0, 120.0), (115.0, 120.0), (120.0, 120.0)] {
            manager.queueProgress(
                mediaItemID: "movie:heat", positionSeconds: positionSeconds,
                durationSeconds: durationSeconds, immediate: true)
            let data = try #require(manager.offlinePlaybackData(downloadID: "dl-1"))
            #expect(data.savedResumePosition == nil)
            #expect(data.resumePosition == 0)
        }
        // A zero-duration progress row falls back to the manifest runtime, so
        // a position at the end still counts as completed and starts over.
        let rows = try manager.modelContext.fetch(FetchDescriptor<OfflineProgressRecord>())
        let row = try #require(rows.first)
        row.durationMs = 0
        row.positionMs = 119_000
        try manager.modelContext.save()
        let data = try #require(manager.offlinePlaybackData(downloadID: "dl-1"))
        #expect(data.savedResumePosition == nil)
    }

    @Test
    func localProgressResumesDownloadedEpisodesByEpisodeID() async throws {
        let scope = ProfileScope(
            baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
            profileID: "p1", profileToken: nil)
        let (manager, root) = try makeManagerAndRoot(scope: scope)
        defer {
            manager.retire()
            try? FileManager.default.removeItem(at: root)
        }
        let seeded = try seed(
            manager: manager, scope: scope, downloadID: "dl-ep", title: "Pilot",
            contentID: "series:severance", type: "episode", episodeID: "episode:1",
            seriesTitle: "Severance", seasonNumber: 1, episodeNumber: 1)
        manager.queueProgress(
            mediaItemID: "episode:1", positionSeconds: 45, durationSeconds: 120, immediate: true)
        let data = try #require(manager.offlinePlaybackData(downloadID: "dl-ep"))
        #expect(data.mediaItemID == "episode:1")
        #expect(data.isEpisode)
        #expect(data.savedResumePosition == 45)
        let request = OfflinePlaybackBuilder.makeRequest(
            data: data, manager: manager, scope: scope,
            startPosition: data.savedResumePosition)
        #expect(request.itemID == "episode:1")
        #expect(request.watch.isEpisode)
        #expect(request.startRequest.startPositionSeconds == 45)
        let transport = try #require(request.transport as? OfflinePlaybackTransport)
        guard case .playable(let plan) = try await transport.start(request.startRequest) else {
            Issue.record("expected a playable offline episode plan")
            return
        }
        #expect(plan.stream.url == seeded.media.absoluteString)
        #expect(plan.timeline.playerStartSeconds == 45)
    }

    @Test
    func missingLocalMediaIsNotPlayable() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "astrid-playback-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(
            for: OfflineDownloadRecord.self, OfflineProgressRecord.self, DownloadSubscriptionRecord.self,
            DownloadQueuePriorityRecord.self, DownloadReplacementRecord.self, DownloadWaitRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let scope = ProfileScope(
            baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
            profileID: "p1", profileToken: nil)
        let manager = DownloadManager(
            serverURL: scope.baseURL.absoluteString, profileID: "p1",
            modelContext: ModelContext(container), scope: { scope },
            capability: { DownloadPolicy(capability: managerCapability()) },
            service: ScriptedDownloadService(), fileTransfer: ScriptedFileTransfer(),
            store: OfflineDownloadStore(root: root), sleep: { _ in })
        defer { manager.retire() }
        let record = OfflineDownloadRecord(
            serverURL: scope.baseURL.absoluteString, profileID: "p1",
            entry: DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready"),
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready)
        record.hasManifest = true
        record.mediaFileName = "media.mp4"
        manager.modelContext.insert(record)
        try manager.modelContext.save()
        manager.reloadLocal()
        #expect(manager.offlinePlaybackData(downloadID: "dl-1") == nil)
    }
}
