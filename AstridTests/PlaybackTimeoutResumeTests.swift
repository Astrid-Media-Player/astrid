//
//  PlaybackTimeoutResumeTests.swift
//  AstridTests
//
//  The pause-timeout prompt's resume path: it must use the current profile
//  scope even after a token refresh, start a fresh attempt at the paused source
//  position, and never repeat the prompt on failure or repeated presses.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private struct TimeoutResumeTestError: Error {}

private actor TimeoutResumeHomeReadingStub: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }

    func sectionItems(
        sectionID: String, _ scope: ProfileScope, itemLimit: Int?
    ) async throws -> HomeSection {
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

private final class RecordingPlaybackStarterClient: PlaybackStarting, @unchecked Sendable {
    private let lock = NSLock()
    private var scopes: [ProfileScope] = []
    let watch: WatchState
    let capabilitiesValue: PlaybackCapabilities
    let effective: EffectiveSettings
    let failure: Error?

    init(
        watch: WatchState,
        capabilities: PlaybackCapabilities = PlaybackStartingTests.capabilities,
        effective: EffectiveSettings = EffectiveSettings(items: []),
        failure: Error? = nil
    ) {
        self.watch = watch
        self.capabilitiesValue = capabilities
        self.effective = effective
        self.failure = failure
    }

    var recordedScopes: [ProfileScope] {
        lock.lock()
        defer { lock.unlock() }
        return scopes
    }

    private func record(_ scope: ProfileScope) {
        lock.lock()
        scopes.append(scope)
        lock.unlock()
    }

    func watchState(itemID: String, scope: ProfileScope) async throws -> WatchState {
        record(scope)
        return watch
    }

    func capabilities(scope: ProfileScope) async throws -> PlaybackCapabilities {
        record(scope)
        if let failure { throw failure }
        return capabilitiesValue
    }

    func effectiveSettings(_ scope: ProfileScope) async throws -> EffectiveSettings {
        record(scope)
        return effective
    }
}

@MainActor
private final class ScopeBox {
    var scope: ProfileScope?

    init(_ scope: ProfileScope?) {
        self.scope = scope
    }
}

@MainActor
struct PlaybackTimeoutResumeTests {
    private let baseURL = URL(string: "https://silo.example.com")!

    private func watch() throws -> WatchState {
        try WatchState(data: PlaybackStartingTests.watchDocument(
            fileIDs: ["42"], position: 99, duration: 7200))
    }

    private func makeController(scopeBox: ScopeBox) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        let profile = AccountProfile(
            id: "profile-1", name: "Viewer", avatarURL: nil,
            hasPIN: false, isChild: false, isPrimary: true
        )
        controller.homeModel = HomeModel(
            client: TimeoutResumeHomeReadingStub(),
            baseURL: baseURL,
            profile: profile,
            accountName: "viewer",
            scope: { scopeBox.scope },
            posterWidth: { nil }
        )
        return controller
    }

    private func makeSession(transport: ReacquireTransport) -> SessionHarness {
        let engine = SessionEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = PlaybackCoordinator(transport: transport, engine: router, mediaBaseURL: baseURL)
        let model = PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1")
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator,
            nowPlaying: PlayerNowPlaying(), installationID: "install-1",
            transport: transport,
            capabilities: PlaybackConnectionInterruptionTests.capabilities,
            playbackContext: PlaybackConnectionInterruptionTests.context,
            clientFeatures: [], serverFeatures: [])
        return SessionHarness(session: session, model: model, coordinator: coordinator, engine: engine)
    }

    @Test
    func resumeAfterTimeoutUsesRotatedCredentialsAndDismissesItsPrompt() async throws {
        let oldScope = ProfileScope(
            baseURL: baseURL, accessToken: "old-token", profileID: "profile-1", profileToken: nil)
        let scopeBox = ScopeBox(oldScope)
        let controller = try makeController(scopeBox: scopeBox)
        let watch = try watch()
        let prompt = ResumePrompt(
            itemID: "movie-1", scope: oldScope, watch: watch,
            position: 512.75, queue: ["movie-1"], tracks: nil)
        controller.playback.pausedTimeoutPrompt = prompt

        // The pause outlived the access token, so the current scope carries
        // refreshed credentials (and a freshly minted profile proof).
        scopeBox.scope = ProfileScope(
            baseURL: baseURL, accessToken: "new-token",
            profileID: "profile-1", profileToken: "fresh-profile-token")
        let client = RecordingPlaybackStarterClient(
            watch: watch, failure: TimeoutResumeTestError())
        controller.playback.playbackStartClient = client
        controller.playbackCapabilityProbe = PlaybackStartingTests.probe
        var failures = 0
        controller.emit = { event, _ in
            if event == WebBridgeEvents.playbackFailure { failures += 1 }
        }

        await controller.resumeAfterTimeout(prompt)

        #expect(client.recordedScopes.map(\.accessToken) == ["new-token"])
        #expect(client.recordedScopes.first?.profileToken == "fresh-profile-token")
        #expect(controller.playback.pausedTimeoutPrompt == nil)
        #expect(controller.playback.session == nil)
        #expect(failures == 1)

        // A second press for the already-consumed prompt neither starts again
        // nor presents another notice.
        await controller.resumeAfterTimeout(prompt)
        #expect(client.recordedScopes.count == 1)
        #expect(failures == 1)
        #expect(controller.playback.pausedTimeoutPrompt == nil)
    }

    @Test
    func resumeAfterTimeoutDoesNotStartForAnotherProfileOrAStalePrompt() async throws {
        let oldScope = ProfileScope(
            baseURL: baseURL, accessToken: "old-token", profileID: "profile-1", profileToken: nil)
        let scopeBox = ScopeBox(oldScope)
        let controller = try makeController(scopeBox: scopeBox)
        let watch = try watch()
        let prompt = ResumePrompt(
            itemID: "movie-1", scope: oldScope, watch: watch,
            position: 512.75, queue: ["movie-1"], tracks: nil)
        controller.playback.pausedTimeoutPrompt = prompt
        let client = RecordingPlaybackStarterClient(watch: watch)
        controller.playback.playbackStartClient = client
        controller.playbackCapabilityProbe = PlaybackStartingTests.probe

        // A stale answer for an earlier prompt leaves the current one alone.
        let stale = ResumePrompt(
            itemID: "movie-1", scope: oldScope, watch: watch,
            position: 512.75, queue: ["movie-1"], tracks: nil)
        await controller.resumeAfterTimeout(stale)
        #expect(controller.playback.pausedTimeoutPrompt?.id == prompt.id)
        #expect(client.recordedScopes.isEmpty)

        // The profile changed while the prompt was open: dismiss it, but never
        // start the old profile's playback under the new profile.
        scopeBox.scope = ProfileScope(
            baseURL: baseURL, accessToken: "new-token", profileID: "profile-2", profileToken: nil)
        await controller.resumeAfterTimeout(prompt)
        #expect(controller.playback.pausedTimeoutPrompt == nil)
        #expect(client.recordedScopes.isEmpty)
        #expect(controller.playback.session == nil)
    }

    @Test
    func aResumeRequestUsesTheRefreshedScopeAndPausedPosition() async throws {
        let freshScope = ProfileScope(
            baseURL: baseURL, accessToken: "new-token",
            profileID: "profile-1", profileToken: "fresh-profile-token")
        let scopeBox = ScopeBox(freshScope)
        let controller = try makeController(scopeBox: scopeBox)
        let watch = try watch()
        let client = RecordingPlaybackStarterClient(watch: watch)
        controller.playback.playbackStartClient = client
        controller.playbackCapabilityProbe = PlaybackStartingTests.probe
        let prompt = ResumePrompt(
            itemID: "movie-1", scope: freshScope, watch: watch,
            position: 512.75, queue: ["movie-1"], tracks: nil)

        let request = try await controller.makePlaybackRequest(
            prompt, startPosition: prompt.position, queue: nil)

        #expect(request.startRequest.startPositionSeconds == 512.75)
        #expect(request.startRequest.fileID == 42)
        #expect(request.startRequest.profileID == "profile-1")
        let transport = try #require(request.transport as? PlaybackAPIClient)
        #expect(transport.accessToken == "new-token")
        #expect(transport.profileToken == "fresh-profile-token")
        #expect(client.recordedScopes.allSatisfy { $0 == freshScope })
    }

    @Test
    func repeatedPausedTimeoutsResumeOnceAtEachPausedPosition() async throws {
        let watch = try watch()
        let starterClient = FakePlaybackClient(
            watch: watch, capabilities: PlaybackStartingTests.capabilities)
        let transport = ReacquireTransport()
        var startPosition: Double = 0

        for (cycle, pausedPosition) in [512.75, 640.5].enumerated() {
            let request = try await PlaybackStarter(client: starterClient)
                .prepare(
                    itemID: "movie-1", scope: PlaybackStartingTests.scope,
                    attemptID: "attempt-\(cycle)",
                    capabilitiesProbe: PlaybackStartingTests.probe,
                    watch: watch, startPosition: startPosition)
            let harness = makeSession(transport: transport)
            await harness.session.begin(request: request.startRequest)
            #expect(transport.starts.count == cycle + 1)
            #expect(transport.starts.last?.startPositionSeconds == startPosition)

            harness.model.update(positionSeconds: pausedPosition)
            harness.coordinator.notePlayerPosition(pausedPosition)
            harness.model.update(wantsToPlay: false)
            harness.model.update(stage: .paused)
            var callbacks: [Double] = []
            harness.session.onPausedTimeout = { [weak session = harness.session] position, _ in
                callbacks.append(position)
                session?.finish()
            }
            await harness.session.handleProgressFailure(.sessionPausedTimeout)
            await harness.session.handleProgressFailure(.sessionPausedTimeout)
            #expect(callbacks == [pausedPosition])
            #expect(harness.session.finished)
            #expect(harness.model.notice == nil)
            startPosition = pausedPosition
        }

        let resumed = try await PlaybackStarter(client: starterClient)
            .prepare(
                itemID: "movie-1", scope: PlaybackStartingTests.scope,
                attemptID: "attempt-final",
                capabilitiesProbe: PlaybackStartingTests.probe,
                watch: watch, startPosition: startPosition)
        let finalHarness = makeSession(transport: transport)
        await finalHarness.session.begin(request: resumed.startRequest)
        defer { finalHarness.session.finish() }

        #expect(transport.starts.count == 3)
        #expect(transport.starts.last?.startPositionSeconds == 640.5)
        await finalHarness.session.report()
        #expect(transport.progress.last?.sequence == 1)
        #expect(transport.progress.last?.positionSeconds == 640.5)
        #expect(transport.progress.last?.isPaused == false)
    }
}
