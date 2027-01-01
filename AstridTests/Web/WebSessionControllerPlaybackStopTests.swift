//
//  WebSessionControllerPlaybackStopTests.swift
//  AstridTests
//
//  Continue Watching refresh after playback (mirrors Silo Web's playback
//  surface refresh):
//
//  * `playback.stopped` is emitted once a stopped session's DELETE has settled
//    — never before the stop's final sample was written — and the cached Home
//    page is invalidated so the frontend's re-read asks the server for current
//    progress.
//  * `user_state.changed` with `playback_stopped: true` from Silo's events
//    socket (another client's stop) is forwarded as `playback.progressChanged`
//    with the same invalidation; an ordinary progress heartbeat is left to the
//    frontend's own cadence and touches no cache.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// A home reading stub for the controller (the Home model itself is never
/// queried for rows in these tests).
private actor PlaybackStopHomeReadingStub: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }
    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        HomeSection(
            id: sectionID, sectionType: "section", title: "Section",
            isFeatured: false, isCustom: false, items: [], collections: [], hasMore: false
        )
    }
    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

/// A transport whose stop answers only when the test releases it, so a test
/// can prove `playback.stopped` waits for the stop to settle.
private final class HeldStopTransport: PlaybackTransport, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var stopRequests: [StopRequest] = []
    private var held = true
    private var waiter: CheckedContinuation<Void, Never>?

    var stopCount: Int { lock.sync { stopRequests.count } }

    func releaseStop() {
        let continuation = lock.sync { () -> CheckedContinuation<Void, Never>? in
            held = false
            let pending = waiter
            waiter = nil
            return pending
        }
        continuation?.resume()
    }

    func capabilities() async throws -> PlaybackCapabilities {
        PlaybackCapabilities(installationID: "install-1", revision: nil, state: nil,
                             isAllowed: true, protocolVersions: [3], features: [], deliveries: [])
    }

    func start(_ request: StartRequest) async throws -> PlaybackDecision {
        .playable(ReacquireTransport.plan(position: request.startPositionSeconds ?? 0))
    }

    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision {
        throw PlaybackTransportError.sessionGone
    }

    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt {
        .applied
    }

    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        await withCheckedContinuation { continuation in
            lock.lock()
            stopRequests.append(request)
            if held {
                waiter = continuation
                lock.unlock()
            } else {
                lock.unlock()
                continuation.resume()
            }
        }
        return StopReceipt(outcome: "stopped", stopID: request.stopID)
    }

    func reportRouteEvent(_ event: RouteEvent) async throws {}
    func fetchSubtitle(artifactURL: String) async throws -> Data { Data() }
}

private extension NSLock {
    func sync<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}

@MainActor
struct WebSessionControllerPlaybackStopTests {
    private let baseURL = URL(string: "http://10.10.0.2:8090")!

    private func waitUntil(
        timeout: Duration = .seconds(3), _ condition: @MainActor () async -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func makeController(
        homeClient: any HomeReading = PlaybackStopHomeReadingStub()
    ) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        let profile = AccountProfile(
            id: "p-parent", name: "Parent", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
        )
        controller.homeModel = HomeModel(
            client: homeClient,
            baseURL: baseURL,
            profile: profile,
            accountName: "laura",
            scope: {
                ProfileScope(
                    baseURL: URL(string: "http://10.10.0.2:8090")!,
                    accessToken: "token",
                    profileID: profile.id,
                    profileToken: nil
                )
            },
            posterWidth: { nil }
        )
        return controller
    }

    @Test
    func leavingTheProfileStopsMinimisedPlayback() throws {
        let controller = try makeController()
        let watch = try WatchState(data: Data("{}".utf8))
        _ = controller.playback.prepare(watch: watch, itemID: "movie:1")
        controller.playback.minimise()
        #expect(controller.playback.mode == .mini)
        controller.clearPageCaches()
        #expect(controller.playback.mode == .hidden)
        #expect(controller.playback.model == nil)
    }

    @Test
    func playbackStoppedEmitsAndInvalidatesTheSettledHomePage() async throws {
        let controller = try makeController()
        let home = try #require(controller.homeModel)
        // A settled page: `invalidate()` drops the settled read so the next
        // `load()` goes to the server for fresh rows.
        await home.load()
        #expect(home.loading == .loaded)

        var emitted: [(event: String, payload: WebJSON?)] = []
        controller.emit = { event, payload in emitted.append((event, payload)) }

        controller.playbackDidStop(nil)

        let event = try #require(emitted.last(where: { $0.event == WebBridgeEvents.playbackStopped }))
        let object = try #require(event.payload?.objectValue)
        #expect(object["schema"]?.stringValue == "playback.stopped.v1")
        #expect(home.loading == .idle)
    }

    @Test
    func playbackStoppedNamesTheItemThatWasPlaying() throws {
        let controller = try makeController()
        var emitted: [(event: String, payload: WebJSON?)] = []
        controller.emit = { event, payload in emitted.append((event, payload)) }

        controller.playbackDidStop(itemID: "episode:severance-s01e02", seriesID: "series:severance")

        let event = try #require(emitted.last(where: { $0.event == WebBridgeEvents.playbackStopped }))
        let object = try #require(event.payload?.objectValue)
        #expect(object["itemID"]?.stringValue == "episode:severance-s01e02")
        #expect(object["seriesID"]?.stringValue == "series:severance")
    }

    @Test
    func aRemoteRewatchStopRefreshesTheServerSelectedEpisodeOnHome() async throws {
        let sectionID = "default-continue-watching"
        let seriesID = "series:severance"
        let mainEpisodeID = "episode:severance-s06e02"
        let rewatchID = "episode:severance-s01e02"
        let layout = HomeLayout(sections: [
            HomeSectionEntry(
                id: sectionID, sectionType: "continue_watching", title: "Continue Watching",
                titleKey: nil, titleArgs: nil, isFeatured: false, isCustom: false, itemLimit: nil)
        ], includedSections: [])
        let client = HomeStub(layout: layout)
        // Card fields follow Silo's get_home_section_items_ok fixture.
        func row(for episodeID: String, position: Int, played: Bool, updatedAt: String) -> Data {
            Data("""
            {"id":"\(sectionID)","section_type":"continue_watching","title":"Continue Watching",
             "items":[{"content_id":"\(episodeID)","type":"episode","title":"Episode 2","series_id":"\(seriesID)",
             "position_seconds":\(position),"duration_seconds":2700,"item_source":"in_progress",
             "progress_updated_at":"\(updatedAt)","user_state":{"played":\(played)}}]}
            """.utf8)
        }
        client.setSection(sectionID, to: row(
            for: mainEpisodeID, position: 1200, played: false, updatedAt: "2026-01-02T03:04:05.000Z"))
        let controller = try makeController(homeClient: client)
        let home = try #require(controller.homeModel)
        await home.load()
        #expect(home.rows.first?.items.map(\.id) == [mainEpisodeID])
        client.setSection(sectionID, to: row(
            for: rewatchID, position: 300, played: true, updatedAt: "2026-01-03T03:04:05.000Z"))
        var emitted: [(event: String, payload: WebJSON?)] = []
        controller.emit = { event, payload in emitted.append((event, payload)) }

        controller.handleUserStateChanged(UserStateChangedEvent(
            profileID: "p-parent",
            contentID: rewatchID,
            seriesID: seriesID,
            change: "progress",
            playbackStopped: true
        ))

        let event = try #require(emitted.last(where: { $0.event == WebBridgeEvents.playbackProgressChanged }))
        let object = try #require(event.payload?.objectValue)
        #expect(object["schema"]?.stringValue == "playback.progressChanged.v1")
        #expect(object["itemID"]?.stringValue == rewatchID)
        #expect(object["seriesID"]?.stringValue == seriesID)
        #expect(object["playbackStopped"]?.boolValue() == true)
        #expect(home.loading == .idle)
        await home.load()

        #expect(home.rows.first?.items.map(\.id) == [rewatchID])
        #expect(home.rows.first?.items.first?.positionSeconds == 300)
        #expect(home.rows.first?.items.first?.userState?.played == true)
    }

    @Test
    func watchedChangesFromAnotherClientShareOneRefreshOfServerCollections() async throws {
        let controller = try makeController()
        let home = try #require(controller.homeModel)
        await home.load()
        _ = controller.currentCollectionsModel()
        _ = controller.collectionEditor(source: "library", collectionID: "server")
        _ = controller.collectionEditor(source: "user", collectionID: "personal")
        var emitted: [String] = []
        controller.emit = { event, _ in emitted.append(event) }

        for index in 0..<40 {
            controller.handleUserStateChanged(UserStateChangedEvent(
                profileID: "p-parent", contentID: "movie:\(index)", change: "watched", played: true))
        }
        #expect(emitted.isEmpty)
        await controller.catalogSync.watchedRefreshTask?.value

        #expect(emitted == [WebBridgeEvents.titleChanged])
        #expect(controller.collectionsModel == nil)
        #expect(Array(controller.collectionEditors.keys) == ["user/personal"])
        #expect(home.loading == .idle)

        // A later change gets its own refresh.
        controller.handleUserStateChanged(UserStateChangedEvent(
            profileID: "p-parent", contentID: "movie:1", change: "watched", played: false))
        await controller.catalogSync.watchedRefreshTask?.value
        #expect(emitted.count == 2)
    }

    @Test
    func leavingTheProfileDropsAPendingWatchedRefresh() async throws {
        let controller = try makeController()
        var emitted: [String] = []
        controller.emit = { event, _ in emitted.append(event) }
        controller.handleUserStateChanged(UserStateChangedEvent(
            profileID: "p-parent", contentID: "movie:1", change: "watched", played: true))
        let pending = try #require(controller.catalogSync.watchedRefreshTask)

        controller.clearPageCaches()
        await pending.value

        #expect(!emitted.contains(WebBridgeEvents.titleChanged))
        #expect(controller.catalogSync.watchedRefreshTask == nil)
    }

    @Test
    func ordinaryProgressHeartbeatsDoNotEmitOrInvalidate() async throws {
        let controller = try makeController()
        let home = try #require(controller.homeModel)
        await home.load()
        var emitted: [(event: String, payload: WebJSON?)] = []
        controller.emit = { event, payload in emitted.append((event, payload)) }

        // A periodic heartbeat / progress sync: not a stop.
        controller.handleUserStateChanged(UserStateChangedEvent(
            profileID: "p-parent", contentID: "movie:heat", change: "progress", playbackStopped: false
        ))
        // A favorite change is not a playback stop either.
        controller.handleUserStateChanged(UserStateChangedEvent(
            profileID: "p-parent", contentID: "movie:heat", change: "favorite", isFavorite: true
        ))

        #expect(emitted.isEmpty)
        #expect(home.loading == .loaded)
    }

    @Test
    func aSessionStopSettlesThePlaybackStoppedCallOnlyAfterTheDeleteAnswers() async throws {
        // PlayerSession.finish only invokes the settled callback after its
        // DELETE has answered (or failed): the shell's `playback.stopped` —
        // and the Continue Watching re-read it drives — waits for the stop's
        // final sample to be written.
        let transport = HeldStopTransport()
        let engine = SessionEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = PlaybackCoordinator(transport: transport, engine: router, mediaBaseURL: baseURL)
        let model = PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1")
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator, nowPlaying: PlayerNowPlaying(),
            installationID: "install-1", transport: transport,
            capabilities: PlaybackConnectionInterruptionTests.capabilities,
            playbackContext: PlaybackConnectionInterruptionTests.context,
            clientFeatures: [], serverFeatures: [])
        await session.begin(request: StartRequest(
            installationID: "install-1", fileID: 42, profileID: "p",
            playbackAttemptID: "attempt-aaaaaaaa", clientFeatures: [],
            qualityPreference: nil, subtitleFidelityPreference: .compatible,
            startPositionSeconds: 500, progressPersistence: .server,
            audioTrack: nil, subtitleTrack: nil, metered: nil,
            bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
            capabilities: PlaybackConnectionInterruptionTests.capabilities,
            playbackContext: PlaybackConnectionInterruptionTests.context))
        model.update(positionSeconds: 500)
        coordinator.notePlayerPosition(500)
        model.update(wantsToPlay: true)
        model.update(stage: .playing)

        var settled = 0
        session.finish { settled += 1 }

        // The DELETE is in flight: nothing has settled yet.
        await waitUntil { transport.stopCount == 1 }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(settled == 0)
        #expect(transport.stopRequests.first?.finalSample != nil)
        #expect(transport.stopRequests.first?.finalSample?.positionSeconds == 500)

        transport.releaseStop()
        await waitUntil { settled == 1 }
        #expect(settled == 1)
    }

    @Test
    func aFailedStopStillSettlesSoThePageRefreshes() async throws {
        // The network is down when the viewer exits: the stop's DELETE fails,
        // and the settled callback still runs (so the page re-reads what it
        // can) rather than leaving the shell waiting forever.
        let transport = FailingStopTransport()
        let engine = SessionEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = PlaybackCoordinator(transport: transport, engine: router, mediaBaseURL: baseURL)
        let model = PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1")
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator, nowPlaying: PlayerNowPlaying(),
            installationID: "install-1", transport: transport,
            capabilities: PlaybackConnectionInterruptionTests.capabilities,
            playbackContext: PlaybackConnectionInterruptionTests.context,
            clientFeatures: [], serverFeatures: [])
        await session.begin(request: StartRequest(
            installationID: "install-1", fileID: 42, profileID: "p",
            playbackAttemptID: "attempt-bbbbbbbb", clientFeatures: [],
            qualityPreference: nil, subtitleFidelityPreference: .compatible,
            startPositionSeconds: 300, progressPersistence: .server,
            audioTrack: nil, subtitleTrack: nil, metered: nil,
            bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
            capabilities: PlaybackConnectionInterruptionTests.capabilities,
            playbackContext: PlaybackConnectionInterruptionTests.context))
        model.update(positionSeconds: 300)
        coordinator.notePlayerPosition(300)
        model.update(wantsToPlay: true)
        model.update(stage: .playing)

        var settled = 0
        session.finish { settled += 1 }

        await waitUntil(timeout: .seconds(6)) { settled == 1 }
        #expect(settled == 1)
        // The final sample was offered on the failed stop too.
        #expect(transport.stopRequests.first?.finalSample?.positionSeconds == 300)
    }
}

/// A transport whose stop always fails like a lost connection; everything
/// else behaves like `HeldStopTransport`.
private final class FailingStopTransport: PlaybackTransport, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var stopRequests: [StopRequest] = []

    func capabilities() async throws -> PlaybackCapabilities {
        PlaybackCapabilities(installationID: "install-1", revision: nil, state: nil,
                             isAllowed: true, protocolVersions: [3], features: [], deliveries: [])
    }

    func start(_ request: StartRequest) async throws -> PlaybackDecision {
        .playable(ReacquireTransport.plan(position: request.startPositionSeconds ?? 0))
    }

    func replan(_ request: ReplanRequest) async throws -> PlaybackDecision {
        throw PlaybackTransportError.sessionGone
    }

    func reportProgress(_ sample: ProgressSample, sessionID: String) async throws -> ProgressReceipt {
        .applied
    }

    func stop(_ request: StopRequest, sessionID: String) async throws -> StopReceipt {
        lock.lock()
        stopRequests.append(request)
        lock.unlock()
        throw PlaybackTransportError.unavailable
    }

    func reportRouteEvent(_ event: RouteEvent) async throws {}
    func fetchSubtitle(artifactURL: String) async throws -> Data { Data() }
}
