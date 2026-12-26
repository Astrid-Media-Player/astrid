//
//  PlaybackSkipTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

@MainActor
struct PlaybackSkipTests {
    private static let startRequest = StartRequest(
        installationID: "install-1",
        fileID: 42, profileID: "p", playbackAttemptID: "attempt-aaaaaaaa",
        clientFeatures: [], qualityPreference: nil, subtitleFidelityPreference: .compatible,
        startPositionSeconds: nil, progressPersistence: .server,
        audioTrack: nil, subtitleTrack: nil, metered: nil,
        bandwidthEstimateKbps: nil, bandwidthEstimateSource: nil,
        capabilities: PlaybackConnectionInterruptionTests.capabilities,
        playbackContext: PlaybackConnectionInterruptionTests.context)

    /// Skips may land near the target; the scrubber stays exact. A tolerant
    /// landing is reported as the real position, not the requested one.
    @Test func skipsAreTolerantAndScrubbingStaysExact() async {
        let transport = ReacquireTransport()
        let engine = SessionEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let model = PlayerModel(title: "Film", subtitle: nil, itemID: "movie:1")
        let session = PlayerSession(
            model: model, engine: router,
            coordinator: PlaybackCoordinator(
                transport: transport, engine: router,
                mediaBaseURL: URL(string: "https://silo.example.com")!),
            nowPlaying: PlayerNowPlaying(), installationID: "install-1", transport: transport,
            capabilities: PlaybackConnectionInterruptionTests.capabilities,
            playbackContext: PlaybackConnectionInterruptionTests.context,
            clientFeatures: [], serverFeatures: [])
        defer { session.finish() }
        await session.begin(request: Self.startRequest)
        engine.send(.firstFrame)
        model.update(positionSeconds: 100)

        model.skip(by: 10)
        await waitUntil { engine.seeks.count == 1 }
        #expect(model.positionSeconds == 110)
        engine.send(.seeking)
        engine.send(.position(108.5))
        engine.send(.seeked)
        #expect(model.positionSeconds == 108.5)

        model.seek(toSourcePosition: 300)
        await waitUntil { engine.seeks.count == 2 }
        #expect(engine.seeks == [110, 300])
        #expect(engine.tolerances == [2, 0])
    }

    @Test func skipToleranceScalesWithDistanceAndKeepsTheEndsExact() {
        #expect(PlayerSession.skipTolerance(from: 100, to: 160, duration: 500) == 2)
        #expect(PlayerSession.skipTolerance(from: 100, to: 95, duration: nil) == 1.25)
        #expect(PlayerSession.skipTolerance(from: 5, to: 0, duration: 500) == 0)
        #expect(PlayerSession.skipTolerance(from: 495, to: 500, duration: 500) == 0)
    }
}
