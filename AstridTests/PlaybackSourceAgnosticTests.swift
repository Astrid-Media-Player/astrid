//
//  PlaybackSourceAgnosticTests.swift
//  AstridTests
//
//  Source-agnostic playback: native source resolution chooses a valid local
//  copy by default, Continue Watching carries media identity not source, mixed
//  downloaded/streamed episodes resolve independently for previous/next and
//  automatic continuation, offline playback works without the server, and
//  streamed/local progress and watched state share one local progress row.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

struct SourceAgnosticHomeReading: HomeReading {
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

enum SourceAgnosticTestError: Error, Equatable {
    case noManager
}

final class SourceAgnosticPlaybackClient: PlaybackStarting, @unchecked Sendable {
    private let lock = NSLock()
    private var watchByItem: [String: WatchState] = [:]
    private var items: [String] = []
    let capabilitiesValue: PlaybackCapabilities

    init(watchByItem: [String: WatchState], capabilities: PlaybackCapabilities = PlaybackStartingTests.capabilities) {
        self.watchByItem = watchByItem
        capabilitiesValue = capabilities
    }

    var watchItems: [String] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    func watchState(itemID: String, scope: ProfileScope) async throws -> WatchState {
        lock.lock()
        items.append(itemID)
        let watch = watchByItem[itemID]
        lock.unlock()
        guard let watch else { throw PlaybackSourceError.episodeUnavailable }
        return watch
    }

    func capabilities(scope: ProfileScope) async throws -> PlaybackCapabilities { capabilitiesValue }
    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings {
        EffectiveSettings(items: [])
    }
}

struct SourceAgnosticNavigationReader: PlayingNextReading {
    let episodes: [EpisodeSummary]
    private(set) var seasonCalls = 0

    func item(
        itemID: String, _ scope: ProfileScope, posterWidth: Int?, backdropWidth: Int?
    ) async throws -> TitleDetail {
        throw PlaybackStartError.noVersions
    }

    func seasonEpisodes(seriesID: String, season: Int, scope: ProfileScope) async throws -> [EpisodeSummary] {
        episodes
    }

    func inProgress(scope: ProfileScope) async throws -> [ProgressEntry] { [] }
}

@MainActor
final class SourceAgnosticEventLog {
    private(set) var entries: [(event: String, payload: WebJSON?)] = []

    func append(_ event: String, _ payload: WebJSON?) { entries.append((event, payload)) }
    func names(_ name: String) -> [(event: String, payload: WebJSON?)] {
        entries.filter { $0.event == name }
    }
}

@MainActor
struct SourceAgnosticHarness {
    let controller: WebSessionController
    let manager: DownloadManager
    let store: OfflineDownloadStore
    let root: URL
    let baseURL: URL
    let log: SourceAgnosticEventLog
    let service: ScriptedDownloadService
    let preferencesSuiteName: String

    func cleanup() {
        controller.stop()
        try? FileManager.default.removeItem(at: root)
        UserDefaults().removePersistentDomain(forName: preferencesSuiteName)
    }
}

@MainActor
func makeSourceAgnosticHarness() throws -> SourceAgnosticHarness {
    let baseURL = URL(string: "http://a.test:8090")!
    let root = FileManager.default.temporaryDirectory
        .appending(path: "astrid-source-agnostic-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let container = try ModelContainer(
        for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
        DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
        DownloadReplacementRecord.self, DownloadWaitRecord.self, DownloadStoragePreference.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let controller = WebSessionController(
        modelContext: ModelContext(container), openExternal: { _ in })
    let store = OfflineDownloadStore(root: root)
    let service = ScriptedDownloadService()
    controller.downloadsStore = store
    controller.downloadsService = service
    controller.downloadsFileTransfer = ScriptedFileTransfer()
    let scope = ProfileScope(
        baseURL: baseURL, accessToken: "token", profileID: "p1", profileToken: nil)
    controller.homeModel = HomeModel(
        client: SourceAgnosticHomeReading(), baseURL: baseURL,
        profile: AccountProfile(
            id: "p1", name: "Laura", avatarURL: nil,
            hasPIN: false, isChild: false, isPrimary: true),
        accountName: "laura", scope: { scope }, posterWidth: { nil })
    guard let manager = controller.makeDownloadsManagerIfNeeded() else {
        throw SourceAgnosticTestError.noManager
    }
    let preferencesSuiteName = "astrid-source-agnostic-\(UUID().uuidString)"
    let preferencesDefaults = try #require(UserDefaults(suiteName: preferencesSuiteName))
    controller.playbackSourceResolver.preferencesStore = OfflinePlaybackPreferencesStore(
        defaults: preferencesDefaults)
    let log = SourceAgnosticEventLog()
    controller.emit = { event, payload in log.append(event, payload) }
    return SourceAgnosticHarness(
        controller: controller, manager: manager, store: store,
        root: root, baseURL: baseURL, log: log, service: service,
        preferencesSuiteName: preferencesSuiteName)
}

@MainActor
func seedEpisodeDownload(
    _ harness: SourceAgnosticHarness, number: Int,
    progressMilliseconds: Int? = nil, pending: Bool = true
) throws {
    let downloadID = "dl-ep\(number)"
    let episodeID = "episode:\(number)"
    let manifest = try downloadTestManifest(
        downloadID: downloadID, contentID: "series:show", title: "Episode \(number)",
        expectedBytes: 12, type: "episode", episodeID: episodeID,
        seriesTitle: "Show", seasonNumber: 1, episodeNumber: number)
    let entry = DownloadEntry(
        id: downloadID, contentID: "series:show", episodeID: episodeID, status: "ready")
    let record = OfflineDownloadRecord(
        serverURL: harness.baseURL.absoluteString, profileID: "p1", entry: entry,
        title: "Episode \(number)", subtitle: "Show · S1 E\(number)", kind: "episode",
        seriesID: "series:show", seasonNumber: 1, episodeNumber: number, phase: .ready)
    record.hasManifest = true
    record.mediaFileName = "media.mp4"
    record.durationSeconds = 120
    record.fileSize = 12
    record.bytesDownloaded = 12
    harness.controller.modelContext.insert(record)
    if let progressMilliseconds {
        let progress = OfflineProgressRecord(
            serverURL: harness.baseURL.absoluteString, profileID: "p1",
            mediaItemID: episodeID, positionMs: progressMilliseconds, durationMs: 120_000,
            updatedAt: "2026-01-01T00:00:00.000Z")
        progress.pending = pending
        harness.controller.modelContext.insert(progress)
    }
    try harness.controller.modelContext.save()
    try harness.store.ensureDirectory(
        serverURL: harness.baseURL.absoluteString, profileID: "p1", downloadID: downloadID)
    try harness.store.writeManifest(
        manifest.raw, serverURL: harness.baseURL.absoluteString, profileID: "p1",
        downloadID: downloadID)
    let mediaURL = harness.store.mediaURL(
        serverURL: harness.baseURL.absoluteString, profileID: "p1",
        downloadID: downloadID, fileName: "media.mp4")
    try Data("0123456789ab".utf8).write(to: mediaURL)
    harness.manager.reloadLocal()
}

@MainActor
func episodeWatch(
    id: String, number: Int, seriesID: String = "series:show",
    position: Double? = nil, duration: Double? = nil, played: Bool = false
) throws -> WatchState {
    var root: [String: Any] = [
        "content_id": id, "type": "episode", "title": "Episode \(number)",
        "series_title": "Show", "series_id": seriesID,
        "season_number": 1, "episode_number": number,
        "versions": [[
            "file_id": "42", "resolution": "1080p", "codec_video": "h264",
            "codec_audio": "aac", "hdr": false, "container": "mp4", "file_size": 1000
        ]]
    ]
    var userData: [String: Any] = [
        "watched_count": 0, "unplayed_count": 1, "in_progress_count": 0, "played": played
    ]
    if let position { userData["position_seconds"] = position }
    if let duration { userData["duration_seconds"] = duration }
    root["user_data"] = userData
    return try WatchState(data: JSONSerialization.data(withJSONObject: root))
}

func episodeSummary(_ number: Int) -> EpisodeSummary {
    EpisodeSummary(
        id: "episode:\(number)", seasonNumber: 1, episodeNumber: number,
        episodeNumberEnd: nil, title: "Episode \(number)", overview: "",
        runtimeMinutes: 2, airDate: "", stillURL: nil, hasReadableFile: true,
        progress: nil, seriesTitle: "Show")
}

func playablePlan(
    for request: PlaybackRequest
) async throws -> (transport: PlaybackTransport, plan: PlaybackPlan) {
    let transport = request.transport
    let decision = try await transport.start(request.startRequest)
    guard case .playable(let plan) = decision else {
        throw PlaybackSourceError.downloadUnavailable
    }
    return (transport, plan)
}

@MainActor
struct PlaybackSourceAgnosticTests {
    @Test
    func continueWatchingUsesMediaIdentityAndPrefersTheDownloadedCopyOffline() async throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1, progressMilliseconds: 42_000)
        let watch = try episodeWatch(id: "episode:1", number: 1, position: 600, duration: 7200)
        let client = SourceAgnosticPlaybackClient(watchByItem: ["episode:1": watch])
        harness.controller.playback.playbackStartClient = client
        harness.controller.playbackCapabilityProbe = PlaybackStartingTests.probe
        harness.controller.interruption.isInterrupted = true
        var started: [PlaybackRequest] = []
        harness.controller.offlinePlaybackStartHandler = { started.append($0) }

        // Continue Watching carries the episode's media identity; automatic
        // resolution finds the downloaded copy without asking the server.
        try await harness.controller.handleStartItem(["itemID": .string("episode:1")])
        await waitUntil { harness.log.names(WebBridgeEvents.resume).count == 1 }
        let prompt = try #require(harness.controller.resumePrompt)
        #expect(prompt.itemID == "episode:1")
        #expect(prompt.offlineDownloadID == "dl-ep1")
        #expect(prompt.position == 42)
        #expect(client.watchItems.isEmpty)

        try await harness.controller.handleAnswerResume([
            "itemID": .string("episode:1"), "resume": .bool(true)
        ])
        await waitUntil { started.count == 1 }
        #expect(started.first?.isOfflinePlayback == true)
        #expect(started.first?.startRequest.startPositionSeconds == 42)
        #expect(started.first?.itemID == "episode:1")
        #expect(client.watchItems.isEmpty)
    }

    @Test
    func streamedProgressMirrorsIntoTheLocalRowAndLocalCompletionStartsOver() async throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1)
        let watch = try episodeWatch(id: "episode:1", number: 1, position: 900, duration: 120)
        let client = SourceAgnosticPlaybackClient(watchByItem: ["episode:1": watch])
        harness.controller.playback.playbackStartClient = client
        harness.controller.playbackCapabilityProbe = PlaybackStartingTests.probe
        let streamed = try await PlaybackStarter(client: client).prepare(
            itemID: "episode:1", scope: PlaybackStartingTests.scope,
            attemptID: "attempt-abcdefgh", capabilitiesProbe: PlaybackStartingTests.probe,
            startPosition: 72, queue: ["episode:1"])
        #expect(!streamed.isOfflinePlayback)

        harness.controller.mirrorPlaybackProgress(request: streamed, position: 72, duration: 120)
        var local = try #require(harness.manager.localProgress(for: "episode:1"))
        #expect(local.positionSeconds == 72)
        #expect(local.pending == false)
        #expect(local.savedResumePosition == 72)
        let localRequest = try #require(
            harness.controller.playbackSourceResolver.localDownload(forItemID: "episode:1"))
        let localMade = harness.controller.playbackSourceResolver.makeLocalRequest(
            localRequest, startPosition: local.savedResumePosition)
        #expect(localMade.isOfflinePlayback)
        #expect(localMade.startRequest.startPositionSeconds == 72)

        // Near the end, both sources treat the item as completed and start
        // over rather than offering a stale resume point.
        harness.controller.mirrorPlaybackProgress(request: streamed, position: 119, duration: 120)
        local = try #require(harness.manager.localProgress(for: "episode:1"))
        #expect(local.isComplete)
        #expect(local.savedResumePosition == nil)
        let restarted = harness.controller.playbackSourceResolver.makeLocalRequest(
            localRequest, startPosition: 0)
        #expect(restarted.startRequest.startPositionSeconds == 0)
    }

    @Test
    func localFinalProgressIsWrittenBeforeTheOfflineStopSettles() async throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1)
        let local = try #require(
            harness.controller.playbackSourceResolver.localDownload(forItemID: "episode:1"))
        let request = harness.controller.playbackSourceResolver.makeLocalRequest(
            local, startPosition: 0)
        let (transport, plan) = try await playablePlan(for: request)
        let sample = ProgressSample(
            installationID: "offline", sequence: 1, positionSeconds: 119, isPaused: true)
        _ = try await transport.stop(
            StopRequest(installationID: "offline", stopID: "stop", finalSample: sample),
            sessionID: plan.sessionID)
        let progress = try #require(harness.manager.localProgress(for: "episode:1"))
        #expect(progress.positionSeconds == 119)
        #expect(progress.pending == true)
    }

    @Test
    func offlineStopWaitsForFinalProgressBeforeRefreshingThePlaybackSurface() async throws {
        let harness = try makeSourceAgnosticHarness()
        defer { harness.cleanup() }
        try seedEpisodeDownload(harness, number: 1)
        harness.service.progressSync = { items, _ in
            try await Task.sleep(for: .milliseconds(80))
            return DownloadProgressSyncResponse(items: items.enumerated().map { index, item in
                DownloadProgressSyncResult(
                    index: index, mediaItemID: item.mediaItemID, status: "success")
            })
        }
        let resolver = harness.controller.playbackSourceResolver
        let local = try #require(resolver.localDownload(forItemID: "episode:1"))
        let request = resolver.makeLocalRequest(local, startPosition: 0)
        harness.manager.queueProgress(
            mediaItemID: "episode:1", positionSeconds: 119, durationSeconds: 120, immediate: true)
        harness.controller.playbackDidStop(request)
        #expect(harness.log.names(WebBridgeEvents.playbackStopped).isEmpty)
        await waitUntil { harness.log.names(WebBridgeEvents.playbackStopped).count == 1 }
        #expect(harness.service.progressBatches.last?.first?.mediaItemID == "episode:1")
        #expect(harness.service.progressBatches.last?.first?.positionMs == 119_000)
        #expect(harness.manager.pendingProgressCount == 0)
    }
}
