//
//  WebSessionControllerOfflineResumeTests.swift
//  AstridTests
//
//  Downloaded playback uses the same Resume Watching prompt as streaming:
//  local progress offers Resume/Start over; either answer plays the downloaded
//  file at the chosen position, including while Silo is unreachable.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct OfflineResumeHomeReading: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }
    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        throw SiloAPIError.network(URLError(.unsupportedURL))
    }
    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

private enum OfflineResumeTestError: Error {
    case noManager
}

@MainActor
private final class OfflineResumeEventLog {
    private(set) var entries: [(event: String, payload: WebJSON?)] = []

    func append(_ event: String, _ payload: WebJSON?) {
        entries.append((event, payload))
    }

    func names(_ name: String) -> [(event: String, payload: WebJSON?)] {
        entries.filter { $0.event == name }
    }
}

@MainActor
struct WebSessionControllerOfflineResumeTests {
    private let baseURL = URL(string: "http://a.test:8090")!
    private let profileID = "p1"
    private let downloadID = "dl-resume"

    private struct Harness {
        let controller: WebSessionController
        let manager: DownloadManager
        let root: URL
        let mediaURL: URL
        let log: OfflineResumeEventLog

        @MainActor
        func cleanup() {
            controller.stop()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func makeController(root: URL) throws -> (WebSessionController, DownloadManager) {
        let container = try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
            DownloadReplacementRecord.self, DownloadWaitRecord.self, DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(
            modelContext: ModelContext(container), openExternal: { _ in })
        controller.downloadsStore = OfflineDownloadStore(root: root)
        controller.downloadsService = ScriptedDownloadService()
        controller.downloadsFileTransfer = ScriptedFileTransfer()
        let scope = ProfileScope(
            baseURL: baseURL, accessToken: "token", profileID: profileID, profileToken: nil)
        controller.homeModel = HomeModel(
            client: OfflineResumeHomeReading(), baseURL: baseURL,
            profile: AccountProfile(
                id: profileID, name: "Laura", avatarURL: nil,
                hasPIN: false, isChild: false, isPrimary: true),
            accountName: "laura", scope: { scope }, posterWidth: { nil })
        guard let manager = controller.makeDownloadsManagerIfNeeded() else {
            throw OfflineResumeTestError.noManager
        }
        return (controller, manager)
    }

    private func seedDownload(
        controller: WebSessionController, manager: DownloadManager, store: OfflineDownloadStore,
        episode: Bool, progressMilliseconds: Int?
    ) throws -> URL {
        let contentID = episode ? "series:severance" : "movie:heat"
        let episodeID = episode ? "episode:1" : nil
        let title = episode ? "Pilot" : "Heat"
        let mediaItemID = episode ? "episode:1" : "movie:heat"
        let manifest = try downloadTestManifest(
            downloadID: downloadID, contentID: contentID, title: title, expectedBytes: 12,
            type: episode ? "episode" : "movie", episodeID: episodeID,
            seriesTitle: episode ? "Severance" : nil,
            seasonNumber: episode ? 1 : nil, episodeNumber: episode ? 1 : nil)
        let entry = DownloadEntry(
            id: downloadID, contentID: contentID, episodeID: episodeID, status: "ready")
        let record = OfflineDownloadRecord(
            serverURL: baseURL.absoluteString, profileID: profileID, entry: entry,
            title: title, subtitle: episode ? "Severance · S1 E1" : nil,
            kind: episode ? "episode" : "movie",
            seriesID: episode ? contentID : nil,
            seasonNumber: episode ? 1 : nil, episodeNumber: episode ? 1 : nil, phase: .ready)
        record.hasManifest = true
        record.mediaFileName = "media.mp4"
        record.durationSeconds = 120
        record.fileSize = 12
        record.bytesDownloaded = 12
        controller.modelContext.insert(record)
        if let progressMilliseconds {
            controller.modelContext.insert(OfflineProgressRecord(
                serverURL: baseURL.absoluteString, profileID: profileID,
                mediaItemID: mediaItemID, positionMs: progressMilliseconds,
                durationMs: 120_000,
                updatedAt: "2026-01-01T00:00:00.000Z"))
        }
        try controller.modelContext.save()
        try store.ensureDirectory(
            serverURL: baseURL.absoluteString, profileID: profileID, downloadID: downloadID)
        try store.writeManifest(
            manifest.raw, serverURL: baseURL.absoluteString, profileID: profileID,
            downloadID: downloadID)
        let mediaURL = store.mediaURL(
            serverURL: baseURL.absoluteString, profileID: profileID,
            downloadID: downloadID, fileName: "media.mp4")
        try Data("0123456789ab".utf8).write(to: mediaURL)
        manager.reloadLocal()
        return mediaURL
    }

    private func makeHarness(
        episode: Bool = false, progressMilliseconds: Int? = nil
    ) throws -> Harness {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "astrid-offline-resume-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let (controller, manager) = try makeController(root: root)
        let mediaURL = try seedDownload(
            controller: controller, manager: manager,
            store: OfflineDownloadStore(root: root), episode: episode,
            progressMilliseconds: progressMilliseconds)
        let log = OfflineResumeEventLog()
        controller.emit = { event, payload in log.append(event, payload) }
        return Harness(
            controller: controller, manager: manager, root: root,
            mediaURL: mediaURL, log: log)
    }

    private func startPosition(of request: PlaybackRequest) async throws -> Double {
        let transport = try #require(request.transport as? OfflinePlaybackTransport)
        guard case .playable(let plan) = try await transport.start(request.startRequest) else {
            Issue.record("expected an offline playable decision")
            return .nan
        }
        return plan.timeline.playerStartSeconds
    }

    @Test
    func partialFilmResumePromptResumesTheDownloadedFile() async throws {
        let harness = try makeHarness(progressMilliseconds: 42_000)
        defer { harness.cleanup() }
        // No HomeModel scope: local progress and playback need no server.
        harness.controller.homeModel = nil
        var started: [PlaybackRequest] = []
        harness.controller.offlinePlaybackStartHandler = { request in started.append(request) }

        try await harness.controller.handleDownloadsPlay(["downloadID": .string(downloadID)])
        #expect(harness.log.names(WebBridgeEvents.resume).count == 1)
        let event = try #require(harness.log.names(WebBridgeEvents.resume).first?.payload)
        let prompt = try event.decode(WebResumePrompt.self)
        #expect(prompt.itemID == "movie:heat")
        #expect(prompt.title == "Heat")
        #expect(prompt.positionSeconds == 42)
        #expect(harness.controller.resumePrompt?.offlineDownloadID == downloadID)
        #expect(harness.controller.playback.mode == .hidden)
        #expect(started.isEmpty)

        try await harness.controller.handleAnswerResume([
            "itemID": .string("movie:heat"), "resume": .bool(true)
        ])
        #expect(harness.controller.resumePrompt == nil)
        let request = try #require(started.first)
        #expect(request.isOfflinePlayback)
        #expect(request.itemID == "movie:heat")
        #expect(request.startRequest.startPositionSeconds == 42)
        #expect(try await startPosition(of: request) == 42)
        let transport = try #require(request.transport as? OfflinePlaybackTransport)
        #expect(transport.plan.stream.url == harness.mediaURL.absoluteString)
        #expect(harness.log.names(WebBridgeEvents.playbackFailure).isEmpty)
    }

    @Test
    func startOverPromptPlaysTheDownloadedFileFromTheBeginning() async throws {
        let harness = try makeHarness(progressMilliseconds: 42_000)
        defer { harness.cleanup() }
        harness.controller.homeModel = nil
        var started: [PlaybackRequest] = []
        harness.controller.offlinePlaybackStartHandler = { request in started.append(request) }

        try await harness.controller.handleDownloadsPlay(["downloadID": .string(downloadID)])
        try await harness.controller.handleAnswerResume([
            "itemID": .string("movie:heat"), "resume": .bool(false)
        ])
        let request = try #require(started.first)
        #expect(request.isOfflinePlayback)
        #expect(request.startRequest.startPositionSeconds == 0)
        #expect(try await startPosition(of: request) == 0)
        let transport = try #require(request.transport as? OfflinePlaybackTransport)
        #expect(transport.plan.stream.url == harness.mediaURL.absoluteString)
    }

    @Test
    func unwatchedAndCompletedDownloadsStartWithoutAPrompt() async throws {
        let harness = try makeHarness()
        defer { harness.cleanup() }
        harness.controller.homeModel = nil
        var started: [PlaybackRequest] = []
        harness.controller.offlinePlaybackStartHandler = { request in started.append(request) }

        try await harness.controller.handleDownloadsPlay(["downloadID": .string(downloadID)])
        #expect(harness.log.names(WebBridgeEvents.resume).isEmpty)
        #expect(harness.controller.resumePrompt == nil)
        let first = try #require(started.first)
        #expect(first.isOfflinePlayback)
        #expect(first.startRequest.startPositionSeconds == 0)

        for positionMilliseconds in [20_000, 115_000] {
            harness.manager.queueProgress(
                mediaItemID: "movie:heat", positionSeconds: Double(positionMilliseconds) / 1000,
                durationSeconds: 120, immediate: true)
            let data = try #require(
                harness.manager.offlinePlaybackData(downloadID: downloadID))
            #expect(data.savedResumePosition == nil)
            try await harness.controller.handleDownloadsPlay([
                "downloadID": .string(downloadID)
            ])
            #expect(harness.log.names(WebBridgeEvents.resume).isEmpty)
        }
        #expect(started.allSatisfy { $0.isOfflinePlayback })
        #expect(started.allSatisfy { $0.startRequest.startPositionSeconds == 0 })
    }

    @Test
    func partialEpisodeResumeUsesTheEpisodeIDAndLocalProgress() async throws {
        let harness = try makeHarness(episode: true, progressMilliseconds: 45_000)
        defer { harness.cleanup() }
        harness.controller.homeModel = nil
        var started: [PlaybackRequest] = []
        harness.controller.offlinePlaybackStartHandler = { request in started.append(request) }

        try await harness.controller.handleDownloadsPlay(["downloadID": .string(downloadID)])
        let event = try #require(harness.log.names(WebBridgeEvents.resume).first?.payload)
        let prompt = try event.decode(WebResumePrompt.self)
        #expect(prompt.itemID == "episode:1")
        #expect(prompt.title == "Pilot")
        #expect(prompt.positionSeconds == 45)
        #expect(harness.controller.resumePrompt?.itemID == "episode:1")

        try await harness.controller.handleAnswerResume([
            "itemID": .string("episode:1"), "resume": .bool(true)
        ])
        let request = try #require(started.first)
        #expect(request.itemID == "episode:1")
        #expect(request.watch.isEpisode)
        #expect(request.isOfflinePlayback)
        #expect(request.startRequest.startPositionSeconds == 45)
        #expect(try await startPosition(of: request) == 45)
        let transport = try #require(request.transport as? OfflinePlaybackTransport)
        #expect(transport.plan.stream.url == harness.mediaURL.absoluteString)
    }

    @Test
    func dismissingOrAnsweringAStalePromptNeverStartsPlayback() async throws {
        let harness = try makeHarness(progressMilliseconds: 42_000)
        defer { harness.cleanup() }
        harness.controller.homeModel = nil
        var started: [PlaybackRequest] = []
        harness.controller.offlinePlaybackStartHandler = { request in started.append(request) }

        try await harness.controller.handleDownloadsPlay(["downloadID": .string(downloadID)])
        #expect(harness.controller.resumePrompt != nil)
        try await harness.controller.handleAnswerResume([
            "itemID": .string("other:item"), "resume": .bool(true)
        ])
        #expect(harness.controller.resumePrompt != nil)
        #expect(started.isEmpty)

        _ = try await harness.controller.handle(
            command: WebBridgeCommands.playbackDismissResume, payload: [:])
        #expect(harness.controller.resumePrompt == nil)
        try await harness.controller.handleAnswerResume([
            "itemID": .string("movie:heat"), "resume": .bool(true)
        ])
        #expect(started.isEmpty)
        #expect(harness.log.names(WebBridgeEvents.resume).count == 1)
    }
}
