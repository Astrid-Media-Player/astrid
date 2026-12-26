//
//  OfflineReadinessTests.swift
//  AstridTests
//
//  Offline lifecycle regressions: cached artwork is available to the native
//  player without touching the network, downloaded manifests keep their
//  selected audio track and episode metadata, and downloads issue no server
//  requests while connectivity is known to be unavailable.
//

import CoreGraphics
import Foundation
import ImageIO
import SwiftData
import Testing
import UniformTypeIdentifiers

@testable import Astrid

private struct OfflineReadinessHomeReading: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout { HomeLayout(sections: [], includedSections: []) }
    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        throw SiloAPIError.network(URLError(.unsupportedURL))
    }
    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

private final class OfflineReadinessCapabilityReader: DownloadCapabilityReading, @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    let capability: DownloadCapability

    init(capability: DownloadCapability = managerCapability()) {
        self.capability = capability
    }

    var callCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    func downloadCapability(_ scope: ProfileScope) async throws -> DownloadCapability {
        lock.lock()
        calls += 1
        lock.unlock()
        return capability
    }
}

private func offlineManifest(
    _ response: DownloadManifestResponse, mutate: (inout [String: Any]) throws -> Void
) throws -> DownloadManifestResponse {
    guard let root = try JSONSerialization.jsonObject(with: response.raw) as? [String: Any] else {
        throw CocoaError(.coderInvalidValue)
    }
    var copy = root
    try mutate(&copy)
    let data = try JSONSerialization.data(withJSONObject: copy, options: [.sortedKeys])
    return DownloadManifestResponse(
        manifest: try JSONDecoder().decode(DownloadManifest.self, from: data), raw: data)
}

@MainActor
private func makeOfflineFixtureManager(root: URL, scope: ProfileScope) throws -> (DownloadManager, ModelContainer) {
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
    return (manager, container)
}

private struct OfflineFixtureMetadata {
    let downloadID: String
    let entryEpisodeID: String?
    let title: String
    let kind: String
    let seriesID: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    let artwork: [String]
}

@MainActor
private func seedOfflineFixture(
    manager: DownloadManager, scope: ProfileScope, manifest: DownloadManifestResponse,
    metadata: OfflineFixtureMetadata
) throws -> OfflineDownloadRecord {
    let entry = DownloadEntry(
        id: metadata.downloadID, contentID: "series:show",
        episodeID: metadata.entryEpisodeID, status: "ready")
    let record = OfflineDownloadRecord(
        serverURL: scope.baseURL.absoluteString, profileID: "p1", entry: entry,
        title: metadata.title, subtitle: "Show · S1 E1", kind: metadata.kind,
        seriesID: metadata.seriesID, seasonNumber: metadata.seasonNumber,
        episodeNumber: metadata.episodeNumber, phase: .ready)
    record.hasManifest = true
    record.mediaFileName = "media.mp4"
    record.durationSeconds = 120
    record.fileSize = 12
    record.bytesDownloaded = 12
    manager.modelContext.insert(record)
    try manager.modelContext.save()
    let store = manager.store
    let base = scope.baseURL.absoluteString
    let downloadID = metadata.downloadID
    try store.ensureDirectory(serverURL: base, profileID: "p1", downloadID: downloadID)
    try store.writeManifest(manifest.raw, serverURL: base, profileID: "p1", downloadID: downloadID)
    try Data("0123456789ab".utf8).write(to: store.mediaURL(
        serverURL: base, profileID: "p1", downloadID: downloadID, fileName: "media.mp4"))
    for kind in metadata.artwork {
        let data = kind == "poster" ? ArtworkTestFixtures.png : ArtworkTestFixtures.jpeg
        try store.writeAsset(
            kind: kind, data: data, serverURL: base, profileID: "p1", downloadID: downloadID)
    }
    manager.reloadLocal()
    return record
}

private final class OfflineReadinessProbe: ConnectionProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var reachable: Bool

    init(reachable: Bool) { self.reachable = reachable }

    func setReachable(_ value: Bool) {
        lock.lock()
        reachable = value
        lock.unlock()
    }

    func verify(baseURL: URL) async throws {
        lock.lock()
        let value = reachable
        lock.unlock()
        if !value { throw SiloAPIError.network(URLError(.cannotConnectToHost)) }
    }
}

/// Counts the monitor's pauses; the first follows its initial health check.
private final class OfflineReadinessSleepCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var sleeps = 0

    var sleepCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return sleeps
    }

    func recordSleep() {
        lock.lock()
        sleeps += 1
        lock.unlock()
    }
}

private final class OfflineReadinessRealtimeStub: ScanRealtimeStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private var opens = 0
    private var continuations: [AsyncStream<ScanRealtimeUpdate>.Continuation] = []

    var openCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return opens
    }

    func openScanStream(_ scope: ProfileScope) async throws -> ScanRealtimeSession {
        let (stream, continuation) = AsyncStream<ScanRealtimeUpdate>.makeStream()
        lock.lock()
        opens += 1
        continuations.append(continuation)
        lock.unlock()
        return ScanRealtimeSession(updates: stream, onClose: { continuation.finish() })
    }
}

@MainActor
private func makeOfflineController(
    container: ModelContainer, scope: ProfileScope, manager: DownloadManager? = nil
) -> WebSessionController {
    let controller = WebSessionController(
        modelContext: ModelContext(container), openExternal: { _ in })
    controller.homeModel = HomeModel(
        client: OfflineReadinessHomeReading(), baseURL: scope.baseURL,
        profile: AccountProfile(
            id: "p1", name: "Laura", avatarURL: nil,
            hasPIN: false, isChild: false, isPrimary: true),
        accountName: "laura", scope: { scope }, posterWidth: { nil })
    controller.downloadsManager = manager
    return controller
}

@MainActor
struct OfflineReadinessTests {
    private let scope = ProfileScope(
        baseURL: URL(string: "http://a.test:8090")!, accessToken: "token",
        profileID: "p1", profileToken: nil)

    private func tempRoot() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "offline-readiness-\(UUID().uuidString)")
    }

    @Test
    func cachedArtworkReadsLocalFileAndRawFileURLsRemainRejected() async throws {
        let root = tempRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "poster.png")
        try ArtworkTestFixtures.png.write(to: file)
        let pipeline = ArtworkImagePipeline(
            diagnostics: SiloDiagnostics(), cacheRoot: root.appending(path: "cache"))
        let request = ArtworkImageRequest(
            url: file, kind: .poster, mediaID: "movie:heat", server: nil)
        let image = try await pipeline.load(request)
        #expect(image.data == ArtworkTestFixtures.png)
        #expect(image.mimeType == "image/png")
        #expect(image.pixelWidth == 2 && image.pixelHeight == 2)
        #expect(image.resolvedURL == file.standardizedFileURL)
        let cached = try await pipeline.load(request)
        #expect(cached.cache == .memoryHit)

        // A raw string reference, including one from Silo or the web UI, may
        // never opt into local file reads.
        await #expect(throws: ArtworkImageError.resolution(.unsupportedScheme("file"))) {
            _ = try await pipeline.load(ArtworkImageRequest(
                rawURL: file.absoluteString, kind: .poster, mediaID: "movie:heat"))
        }
        let missing = root.appending(path: "missing.png")
        await #expect(throws: ArtworkImageError.localFileUnavailable) {
            _ = try await pipeline.load(ArtworkImageRequest(
                url: missing, kind: .poster, mediaID: "movie:heat"))
        }
        let watchJSON = """
        {"content_id":"movie:heat","type":"movie","title":"Heat",
         "backdrop_url":"file:///etc/passwd","poster_url":"/api/v2/artwork/poster"}
        """
        let watch = try WatchState(
            data: Data(watchJSON.utf8),
            baseURL: URL(string: "https://silo.example.test")!)
        #expect(watch.backdropURL == nil)
        #expect(watch.posterURL?.absoluteString == "https://silo.example.test/api/v2/artwork/poster")
    }

    @Test
    func offlineRequestKeepsCachedArtworkSelectedAudioAndMetadata() async throws {
        let root = tempRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (manager, _) = try makeOfflineFixtureManager(root: root, scope: scope)
        defer { manager.retire() }
        let manifest = try offlineManifest(try downloadTestManifest(
            downloadID: "dl-ep", contentID: "series:show", title: "Pilot",
            expectedBytes: 12, type: "episode", episodeID: "episode:1",
            seriesTitle: "Show", seasonNumber: 1, episodeNumber: 1)) { root in
            root["overview"] = "An episode overview."
            root["runtime"] = 42
            root["audio_tracks"] = [
                ["index": 0, "language": "en", "codec": "aac", "default": true],
                ["index": 1, "language": "fr", "codec": "aac", "default": false]
            ]
            root["selected_audio_track_index"] = 1
        }
        _ = try seedOfflineFixture(
            manager: manager, scope: scope, manifest: manifest,
            metadata: OfflineFixtureMetadata(
                downloadID: "dl-ep", entryEpisodeID: "episode:1", title: "Pilot",
                kind: "episode", seriesID: "series:show",
                seasonNumber: 1, episodeNumber: 1, artwork: ["poster", "backdrop"]))
        let data = try #require(manager.offlinePlaybackData(downloadID: "dl-ep"))
        #expect(data.posterURL?.lastPathComponent == "poster")
        #expect(data.backdropURL?.lastPathComponent == "backdrop")
        let request = OfflinePlaybackBuilder.makeRequest(data: data, manager: manager, scope: scope)
        #expect(request.backdropURL == data.backdropURL)
        #expect(request.artwork?.url == data.posterURL)
        #expect(request.artwork?.kind == .poster)
        #expect(request.watch.posterURL == data.posterURL)
        #expect(request.watch.backdropURL == data.backdropURL)
        #expect(request.startRequest.audioTrack?.index == 1)
        #expect(request.startRequest.audioTrack?.id == "file:42:audio:1")
        let transport = try #require(request.transport as? OfflinePlaybackTransport)
        guard case .playable(let plan) = try await transport.start(request.startRequest) else {
            Issue.record("expected a playable offline plan")
            return
        }
        #expect(plan.selectedTracks.audio?.index == 1)
        #expect(plan.selectedTracks.audio?.id == "file:42:audio:1")
    }

    @Test
    func downloadsIssueNoServerRequestsWhileUnavailableAndResumeOnRestore() async throws {
        let root = tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = ScriptedDownloadService()
        service.setListSnapshot([DownloadEntry(
            id: "dl-1", contentID: "movie:heat", status: "ready")])
        let manager = try makeTestDownloadManager(root: root, service: service)
        defer { manager.retire() }
        manager.serverAvailable = { false }
        manager.queueProgress(
            mediaItemID: "movie:heat", positionSeconds: 42, durationSeconds: 120, immediate: true)
        manager.sync()
        manager.syncSubscriptionsIfNeeded()
        manager.refreshAll()
        try await Task.sleep(for: .milliseconds(40))
        #expect(service.progressBatches.isEmpty)
        #expect(service.listCursors.isEmpty)
        #expect(manager.pendingProgressCount == 1)
        #expect(manager.records.isEmpty || manager.records.allSatisfy { !$0.isPlayable })

        manager.serverAvailable = { true }
        manager.flushOfflineProgress()
        await waitForDownload { service.progressBatches.count == 1 }
        #expect(manager.pendingProgressCount == 0)
        manager.sync()
        await waitForDownload { !service.listCursors.isEmpty }
        #expect(!service.listCursors.isEmpty)
    }

    @Test
    func controllerSkipsForegroundCapabilityAndDownloadNetworkReadsWhileOffline() async throws {
        let root = tempRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
            DownloadReplacementRecord.self, DownloadWaitRecord.self, DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let service = ScriptedDownloadService()
        service.setListSnapshot([])
        let reader = OfflineReadinessCapabilityReader()
        let controller = makeOfflineController(container: container, scope: scope)
        controller.downloadsCapabilityReader = reader
        controller.downloadsService = service
        controller.downloadsFileTransfer = ScriptedFileTransfer()
        controller.downloadsStore = OfflineDownloadStore(root: root)
        defer { controller.stop() }
        controller.interruption.isInterrupted = true

        controller.refreshDownloadCapability()
        controller.handleDownloadDidWake()
        controller.handleDownloadNetworkChange(satisfied: false)
        controller.handleDownloadNetworkChange(satisfied: true)
        try await Task.sleep(for: .milliseconds(40))
        #expect(controller.downloadsManager != nil)
        #expect(reader.callCount == 0)
        #expect(service.listCursors.isEmpty)

        controller.interruption.isInterrupted = false
        controller.refreshDownloadCapability()
        await waitForDownload { reader.callCount == 1 && !service.listCursors.isEmpty }
        #expect(reader.callCount == 1)
        #expect(!service.listCursors.isEmpty)
    }

    @Test
    func localManifestIdentityResolvesAndCarriesCachedEpisodeMetadata() throws {
        let root = tempRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (manager, container) = try makeOfflineFixtureManager(root: root, scope: scope)
        defer { manager.retire() }
        let manifest = try offlineManifest(try downloadTestManifest(
            downloadID: "dl-manifest-id", contentID: "series:show", title: "Manifest Pilot",
            expectedBytes: 12, type: "episode", episodeID: "episode:manifest",
            seriesTitle: "Show", seasonNumber: 1, episodeNumber: 1)) { root in
            root["overview"] = "Manifest overview."
            root["runtime"] = 44
        }
        _ = try seedOfflineFixture(
            manager: manager, scope: scope, manifest: manifest,
            metadata: OfflineFixtureMetadata(
                downloadID: "dl-manifest-id", entryEpisodeID: nil, title: "Manifest Pilot",
                kind: "episode", seriesID: "series:show",
                seasonNumber: 1, episodeNumber: 1, artwork: ["poster"]))
        let controller = makeOfflineController(
            container: container, scope: scope, manager: manager)
        defer { controller.stop() }
        let resolver = controller.playbackSourceResolver
        let local = try #require(resolver.localDownload(forItemID: "episode:manifest"))
        #expect(local.data.mediaItemID == "episode:manifest")
        let episodes = resolver.localEpisodes(seriesID: "series:show", season: 1)
        #expect(episodes.count == 1)
        #expect(episodes.first?.id == "episode:manifest")
        #expect(episodes.first?.title == "Manifest Pilot")
        #expect(episodes.first?.overview == "Manifest overview.")
        #expect(episodes.first?.runtimeMinutes == 44)
        #expect(episodes.first?.stillURL?.isFileURL == true)
    }

    @Test
    func offlineLaunchOffersDownloadsOnlyWhenTheMediaFileStillExists() throws {
        let root = tempRoot()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
            DownloadReplacementRecord.self, DownloadWaitRecord.self, DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(
            modelContext: ModelContext(container), openExternal: { _ in })
        defer { controller.stop() }
        let base = URL(string: "http://a.test:8090")!
        controller.savedServer = WebSessionController.SavedServerRef(
            baseURL: base, serverID: "srv", rememberedProfileID: "p1")
        controller.pageProfileID = "p1"
        let store = OfflineDownloadStore(root: root)
        controller.downloadsStore = store
        let record = OfflineDownloadRecord(
            serverURL: base.absoluteString, profileID: "p1",
            entry: DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready"),
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready)
        record.hasManifest = true
        record.mediaFileName = "media.mp4"
        controller.modelContext.insert(record)
        try controller.modelContext.save()
        #expect(!controller.hasLocalPlayableDownload())
        try store.ensureDirectory(
            serverURL: base.absoluteString, profileID: "p1", downloadID: "dl-1")
        try Data("0123456789ab".utf8).write(to: store.mediaURL(
            serverURL: base.absoluteString, profileID: "p1",
            downloadID: "dl-1", fileName: "media.mp4"))
        #expect(controller.hasLocalPlayableDownload())
    }

    @Test
    func realtimeReconnectLoopPausesDuringOutageAndRestartsOnRestore() async throws {
        let container = try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
            DownloadReplacementRecord.self, DownloadWaitRecord.self, DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = makeOfflineController(container: container, scope: scope)
        defer { controller.stop() }
        controller.savedServer = WebSessionController.SavedServerRef(
            baseURL: scope.baseURL, serverID: "srv", rememberedProfileID: "p1")
        let realtime = OfflineReadinessRealtimeStub()
        controller.realtimeClient = realtime
        let probe = OfflineReadinessProbe(reachable: true)
        let healthLoop = OfflineReadinessSleepCounter()
        let monitor = ConnectionAvailabilityMonitor(
            probe: probe,
            sleep: { _ in
                healthLoop.recordSleep()
                try await Task.sleep(for: .seconds(3600))
            })
        controller.interruption.monitor = monitor
        monitor.delegate = controller
        controller.startWatchingAvailability()
        controller.startRealtimeEventsIfNeeded()
        // The first health check must settle before the outage: an observed
        // failure joins a check in flight, which may have already seen the server.
        await waitUntil { realtime.openCount == 1 && healthLoop.sleepCount == 1 }
        #expect(healthLoop.sleepCount == 1)

        probe.setReachable(false)
        monitor.observeUnreachableFailure()
        await waitUntil { monitor.isUnavailable }
        #expect(controller.interruption.isInterrupted)
        // No further reconnect attempts are opened while the server is down.
        try await Task.sleep(for: .milliseconds(30))
        let opensWhileOffline = realtime.openCount
        #expect(opensWhileOffline == 1)

        probe.setReachable(true)
        _ = try await controller.handleConnectionRetry(nil)
        await waitUntil { realtime.openCount == 2 }
        #expect(realtime.openCount == 2)
        #expect(!controller.interruption.isInterrupted)
    }
}
