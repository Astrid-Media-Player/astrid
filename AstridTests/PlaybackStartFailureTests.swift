//
//  PlaybackStartFailureTests.swift
//  AstridTests
//
//  A start's 404 reports the source media file missing or out of reach, not a
//  vanished session: the first attempt and a retry both keep the media notice
//  and offer Retry instead of claiming the connection was lost.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct PlaybackStartFailureTests {
    private let baseURL = URL(string: "https://silo.example.com")!

    @Test
    func aStart404IsAMediaFailureWhileASession404StillRestarts() {
        let offline = Data("""
        {
          "type": "https://siloserver.org/docs/api/v2/problems/not_found",
          "title": "Not Found",
          "status": 404,
          "detail": "Source media file can't be reached right now. Its storage may be offline.",
          "instance": "/api/v2/playback/start"
        }
        """.utf8)
        #expect(PlaybackAPIClient.mapFailure(status: 404, body: offline, isStart: true) == .mediaUnavailable)
        #expect(PlaybackAPIClient.mapFailure(status: 404, body: offline) == .sessionGone)
        // A bare 404 without Silo's `not_found` problem is not missing media,
        // for example an unavailable start route.
        #expect(PlaybackAPIClient.mapFailure(status: 404, body: Data(), isStart: true)
            == .refused(reason: "http_404", message: nil, retryable: false))
    }

    @Test
    func mediaUnavailableShowsAMediaNoticeNotConnectionLost() {
        let notice = PlaybackNotice.from(transportError: .mediaUnavailable)
        #expect(notice == PlaybackNotice(
            kind: .failure,
            message: L10n.string("This title's media file is unavailable right now. Its storage may be offline.")))
        #expect(notice != .connectionLost)
    }

    @Test
    func mediaUnavailableOffersManualRetryInsteadOfRouteRecovery() {
        let context = PlaybackRecoveryContext(
            phase: .loading, delivery: .originalHTTP, attemptCount: 0,
            reconnecting: false, progressiveDropRepeated: false)
        let action = PlaybackRecoveryPolicy.action(for: .transport(.mediaUnavailable), in: context)
        #expect(action == .gaveUp)
    }

    @Test
    func anInitialStart404ShowsTheMediaNoticeAndOffersRetry() async {
        let transport = ReacquireTransport()
        transport.startError = .mediaUnavailable
        let harness = makeSession(transport: transport)
        defer { harness.session.finish() }

        await harness.session.begin(request: Self.startRequest)

        #expect(harness.model.notice == PlaybackNotice.from(transportError: .mediaUnavailable))
        #expect(harness.model.notice != .connectionLost)
        #expect(harness.model.canRetry)
    }

    @Test
    func aRetryAfterAStart404KeepsTheMediaNoticeAndOffersRetry() async {
        let transport = ReacquireTransport()
        transport.startError = .mediaUnavailable
        let harness = makeSession(transport: transport)
        defer { harness.session.finish() }
        harness.session.originalRequest = Self.startRequest
        harness.model.update(canRetry: true)

        harness.session.retry()
        await harness.session.attemptTask?.value

        #expect(harness.model.notice == PlaybackNotice.from(transportError: .mediaUnavailable))
        #expect(harness.model.notice != .connectionLost)
        #expect(harness.model.canRetry)
        #expect(harness.coordinator.currentPlan == nil)
        #expect(transport.starts.count == 1)
    }

    // MARK: - Helpers

    private func makeSession(transport: ReacquireTransport) -> SessionHarness {
        let engine = SessionEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = PlaybackCoordinator(
            transport: transport, engine: router, mediaBaseURL: baseURL)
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

    private static let startRequest = StartRequest(
        installationID: "install-1",
        fileID: 42, profileID: "p", playbackAttemptID: "attempt-aaaaaaaa",
        clientFeatures: [], qualityPreference: nil, subtitleFidelityPreference: .compatible,
        startPositionSeconds: nil, progressPersistence: .server,
        audioTrack: nil, subtitleTrack: nil, metered: nil,
        bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
        capabilities: PlaybackConnectionInterruptionTests.capabilities,
        playbackContext: PlaybackConnectionInterruptionTests.context)
}
