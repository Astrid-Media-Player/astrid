//
//  WebSessionControllerPlaybackSourceTests.swift
//  AstridTests
//
//  Explicit playback source for a downloaded episode: local remains the
//  default, while `source: "server"` streams the same item through the shared
//  resume prompt and server progress path. Server playback is refused while
//  the local download or the connection is unavailable.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct PlaybackSourceHomeReading: HomeReading {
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

private struct PlaybackSourceTestError: Error {}

private enum PlaybackSourceHarnessError: Error {
    case noManager
}

@MainActor
private final class PlaybackSourceEventLog {
    private(set) var entries: [(event: String, payload: WebJSON?)] = []

    func append(_ event: String, _ payload: WebJSON?) {
        entries.append((event, payload))
    }

    func names(_ name: String) -> [(event: String, payload: WebJSON?)] {
        entries.filter { $0.event == name }
    }
}

private final class SourceRecordingPlaybackClient: PlaybackStarting, @unchecked Sendable {
    let watch: WatchState
    let capabilitiesValue: PlaybackCapabilities
    let failure: Error?
    private let lock = NSLock()
    private var items: [String] = []
    private var capabilityCalls = 0

    init(
        watch: WatchState, capabilities: PlaybackCapabilities = PlaybackStartingTests.capabilities,
        failure: Error? = nil
    ) {
        self.watch = watch
        capabilitiesValue = capabilities
        self.failure = failure
    }

    var watchItems: [String] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    var capabilitiesCalls: Int {
        lock.lock()
        defer { lock.unlock() }
        return capabilityCalls
    }

    func watchState(itemID: String, scope: ProfileScope) async throws -> WatchState {
        lock.lock()
        items.append(itemID)
        lock.unlock()
        return watch
    }

    func capabilities(scope: ProfileScope) async throws -> PlaybackCapabilities {
        lock.lock()
        capabilityCalls += 1
        lock.unlock()
        if let failure { throw failure }
        return capabilitiesValue
    }

    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings {
        EffectiveSettings(items: [])
    }
}

@MainActor
private struct PlaybackSourceHarness {
    let controller: WebSessionController
    let manager: DownloadManager
    let root: URL
    let log: PlaybackSourceEventLog

    func cleanup() {
        controller.stop()
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor
private func seedPlaybackSourceDownload(
    controller: WebSessionController, manager: DownloadManager, store: OfflineDownloadStore,
    baseURL: URL, localProgressMilliseconds: Int?
) throws {
    let manifest = try downloadTestManifest(
        downloadID: "dl-source", contentID: "series:severance", title: "Pilot",
        expectedBytes: 12, type: "episode", episodeID: "episode:1",
        seriesTitle: "Severance", seasonNumber: 1, episodeNumber: 1)
    let entry = DownloadEntry(
        id: "dl-source", contentID: "series:severance", episodeID: "episode:1",
        status: "ready")
    let record = OfflineDownloadRecord(
        serverURL: baseURL.absoluteString, profileID: "p1", entry: entry,
        title: "Pilot", subtitle: "Severance · S1 E1", kind: "episode",
        seriesID: "series:severance", seasonNumber: 1, episodeNumber: 1, phase: .ready)
    record.hasManifest = true
    record.mediaFileName = "media.mp4"
    record.durationSeconds = 120
    record.fileSize = 12
    record.bytesDownloaded = 12
    controller.modelContext.insert(record)
    if let localProgressMilliseconds {
        controller.modelContext.insert(OfflineProgressRecord(
            serverURL: baseURL.absoluteString, profileID: "p1", mediaItemID: "episode:1",
            positionMs: localProgressMilliseconds, durationMs: 120_000,
            updatedAt: "2026-01-01T00:00:00.000Z"))
    }
    try controller.modelContext.save()
    try store.ensureDirectory(
        serverURL: baseURL.absoluteString, profileID: "p1", downloadID: "dl-source")
    try store.writeManifest(
        manifest.raw, serverURL: baseURL.absoluteString, profileID: "p1",
        downloadID: "dl-source")
    let mediaURL = store.mediaURL(
        serverURL: baseURL.absoluteString, profileID: "p1",
        downloadID: "dl-source", fileName: "media.mp4")
    try Data("0123456789ab".utf8).write(to: mediaURL)
    manager.reloadLocal()
}

@MainActor
private func makePlaybackSourceHarness(localProgressMilliseconds: Int?) throws -> PlaybackSourceHarness {
    let baseURL = URL(string: "http://a.test:8090")!
    let root = FileManager.default.temporaryDirectory
        .appending(path: "astrid-playback-source-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let container = try ModelContainer(
        for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
        DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
        DownloadReplacementRecord.self, DownloadWaitRecord.self, DownloadStoragePreference.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let controller = WebSessionController(
        modelContext: ModelContext(container), openExternal: { _ in })
    let store = OfflineDownloadStore(root: root)
    controller.downloadsStore = store
    controller.downloadsService = ScriptedDownloadService()
    controller.downloadsFileTransfer = ScriptedFileTransfer()
    let scope = ProfileScope(
        baseURL: baseURL, accessToken: "token", profileID: "p1", profileToken: nil)
    controller.homeModel = HomeModel(
        client: PlaybackSourceHomeReading(), baseURL: baseURL,
        profile: AccountProfile(
            id: "p1", name: "Laura", avatarURL: nil,
            hasPIN: false, isChild: false, isPrimary: true),
        accountName: "laura", scope: { scope }, posterWidth: { nil })
    guard let manager = controller.makeDownloadsManagerIfNeeded() else {
        throw PlaybackSourceHarnessError.noManager
    }
    try seedPlaybackSourceDownload(
        controller: controller, manager: manager, store: store, baseURL: baseURL,
        localProgressMilliseconds: localProgressMilliseconds)
    let log = PlaybackSourceEventLog()
    controller.emit = { event, payload in log.append(event, payload) }
    return PlaybackSourceHarness(
        controller: controller, manager: manager, root: root, log: log)
}

@MainActor
struct WebSessionControllerPlaybackSourceTests {
    private func serverWatch() throws -> WatchState {
        try WatchState(data: PlaybackStartingTests.watchDocument(
            fileIDs: ["42"], position: 754.5, duration: 7200))
    }

    @Test
    func explicitServerSourceOffersServerResumePromptAndBuildsStreamedRequests() async throws {
        let harness = try makePlaybackSourceHarness(localProgressMilliseconds: 42_000)
        defer { harness.cleanup() }
        let client = SourceRecordingPlaybackClient(watch: try serverWatch())
        harness.controller.playback.playbackStartClient = client
        harness.controller.playbackCapabilityProbe = PlaybackStartingTests.probe
        var offlineStarted: [PlaybackRequest] = []
        harness.controller.offlinePlaybackStartHandler = { offlineStarted.append($0) }

        try await harness.controller.handleDownloadsPlay([
            "downloadID": .string("dl-source"), "source": .string("server")
        ])
        await waitUntil { harness.log.names(WebBridgeEvents.resume).count == 1 }
        let event = try #require(harness.log.names(WebBridgeEvents.resume).first?.payload)
        let promptPayload = try event.decode(WebResumePrompt.self)
        #expect(promptPayload.itemID == "episode:1")
        #expect(abs(promptPayload.positionSeconds - 754.5) < 0.001)
        #expect(harness.controller.resumePrompt?.offlineDownloadID == nil)
        #expect(harness.controller.resumePrompt?.position == 754.5)
        #expect(client.watchItems == ["episode:1"])
        #expect(offlineStarted.isEmpty)

        let prompt = try #require(harness.controller.resumePrompt)
        let resumed = try await harness.controller.makePlaybackRequest(
            prompt, startPosition: 754.5, queue: nil)
        let restarted = try await harness.controller.makePlaybackRequest(
            prompt, startPosition: 0, queue: nil)
        for request in [resumed, restarted] {
            #expect(request.itemID == "episode:1")
            #expect(!request.isOfflinePlayback)
            #expect(!(request.transport is OfflinePlaybackTransport))
        }
        #expect(resumed.startRequest.startPositionSeconds == 754.5)
        #expect(restarted.startRequest.startPositionSeconds == 0)
    }

    @Test
    func serverSourceAnswersUseTheStreamedStartForResumeAndStartOver() async throws {
        let harness = try makePlaybackSourceHarness(localProgressMilliseconds: 42_000)
        defer { harness.cleanup() }
        let watch = try serverWatch()
        harness.controller.playbackCapabilityProbe = PlaybackStartingTests.probe
        var offlineStarted: [PlaybackRequest] = []
        harness.controller.offlinePlaybackStartHandler = { offlineStarted.append($0) }

        for (index, resume) in [true, false].enumerated() {
            harness.controller.playback.playbackStartClient = SourceRecordingPlaybackClient(
                watch: watch, failure: PlaybackSourceTestError())
            try await harness.controller.handleDownloadsPlay([
                "downloadID": .string("dl-source"), "source": .string("server")
            ])
            await waitUntil { harness.log.names(WebBridgeEvents.resume).count == index + 1 }
            try await harness.controller.handleAnswerResume([
                "itemID": .string("episode:1"), "resume": .bool(resume)
            ])
            await waitUntil { harness.log.names(WebBridgeEvents.playbackFailure).count == index + 1 }
        }
        #expect(offlineStarted.isEmpty)
        #expect(harness.controller.playback.mode == .hidden)
    }

    @Test
    func serverSourceIsRefusedWhileUnavailableButLocalDefaultStillPlays() async throws {
        let harness = try makePlaybackSourceHarness(localProgressMilliseconds: nil)
        defer { harness.cleanup() }
        let client = SourceRecordingPlaybackClient(watch: try serverWatch())
        harness.controller.playback.playbackStartClient = client
        harness.controller.interruption.isInterrupted = true
        var offlineStarted: [PlaybackRequest] = []
        harness.controller.offlinePlaybackStartHandler = { offlineStarted.append($0) }

        try await harness.controller.handleDownloadsPlay([
            "downloadID": .string("dl-source"), "source": .string("server")
        ])
        #expect(client.watchItems.isEmpty)
        #expect(offlineStarted.isEmpty)
        #expect(harness.log.names(WebBridgeEvents.playbackFailure).count == 1)

        try await harness.controller.handleDownloadsPlay(["downloadID": .string("dl-source")])
        #expect(client.watchItems.isEmpty)
        #expect(offlineStarted.count == 1)
        #expect(offlineStarted.first?.isOfflinePlayback == true)
    }

    @Test
    func serverSourceRequiresAPlayableLocalDownloadAndValidSource() async throws {
        let harness = try makePlaybackSourceHarness(localProgressMilliseconds: nil)
        defer { harness.cleanup() }
        let client = SourceRecordingPlaybackClient(watch: try serverWatch())
        harness.controller.playback.playbackStartClient = client

        try await harness.controller.handleDownloadsPlay([
            "downloadID": .string("missing"), "source": .string("server")
        ])
        #expect(client.watchItems.isEmpty)
        #expect(harness.log.names(WebBridgeEvents.playbackFailure).count == 1)

        await #expect(throws: WebBridgeError.self) {
            try await harness.controller.handleDownloadsPlay([
                "downloadID": .string("dl-source"), "source": .string("other")
            ])
        }
        #expect(client.watchItems.isEmpty)
    }
}
