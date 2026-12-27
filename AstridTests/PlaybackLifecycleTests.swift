//
//  PlaybackLifecycleTests.swift
//  AstridTests
//
//  What the viewer chose, what the server is told, and how a download recovers.
//

import Foundation
import MediaPlayer
import Testing

@testable import Astrid

@MainActor
struct PlaybackIntentTests {
    @Test
    func pausingWhileTheMediaLoadsKeepsItPaused() async {
        let harness = LifecycleHarness(HeldTransport())
        defer { harness.session.finish() }
        harness.engine.holdNextLoad()
        let begin = Task { await harness.session.begin(request: LifecycleHarness.request()) }
        await waitUntil { harness.engine.loaded.count == 1 }
        harness.session.pause()
        harness.engine.releaseLoad()
        await begin.value
        #expect(harness.engine.playCalls == 0)
        #expect(harness.model.stage == .paused)

        harness.session.play()
        #expect(harness.engine.playing)
    }

    @Test
    func theLatestOfSeveralTogglesDuringAReplacementIsKept() async {
        let harness = LifecycleHarness(HeldTransport())
        defer { harness.session.finish() }
        await harness.session.begin(request: LifecycleHarness.request())
        harness.session.pause()
        harness.engine.holdNextLoad()
        harness.session.requestReplan(operation: .qualityChange, qualityPreference: "720p")
        await waitUntil { harness.engine.loaded.count == 2 }
        harness.session.play()
        harness.session.pause()
        harness.session.play()
        harness.engine.releaseLoad()
        await harness.session.replanTask?.value
        #expect(harness.engine.playing)
        #expect(harness.model.wantsToPlay)
    }

    @Test
    func changesMadeDuringAReplanAllReachTheServer() async {
        let transport = HeldTransport()
        let harness = LifecycleHarness(transport)
        let session = harness.session
        defer { session.finish() }
        await session.begin(request: LifecycleHarness.request())
        transport.hold(.replan)
        session.requestReplan(operation: .qualityChange, qualityPreference: "720p")
        await waitUntil { transport.replans.count == 1 }
        session.select(audio: TrackIdentity(id: "", index: 1))
        session.requestReplan(operation: .trackChange, subtitle: .some(PlaybackPlan.lifecycleSubtitle))
        session.requestReplan(operation: .seekReanchor, positionSeconds: 3000)
        session.requestReplan(operation: .seekReanchor, positionSeconds: 4000)
        transport.release(.replan)
        await session.replanTask?.value

        let sent = transport.replans
        #expect(sent.map(\.operation) == [.qualityChange, .seekReanchor, .trackChange])
        #expect(sent.dropFirst().map(\.positionSeconds) == [4000, 4000])
        #expect(sent.last?.selectedTracks?.audio?.index == 1)
        #expect(sent.last?.selectedTracks?.subtitle?.id == PlaybackPlan.lifecycleSubtitle.trackID)
    }

    @Test
    func theAudioMenuNamesATrackOnlyOnceItPlays() async {
        let transport = HeldTransport()
        transport.startAnswers = [
            .success(.playable(.lifecycle("session-1", position: 0, audio: 1, delivery: .originalHTTP)))
        ]
        let harness = LifecycleHarness(transport)
        defer { harness.session.finish() }
        harness.engine.audio = (0...1).map {
            AudioTrackOption(index: $0, id: "\($0)", name: "Track \($0)", language: nil, isSelected: $0 == 0)
        }
        await harness.session.begin(request: LifecycleHarness.request())
        await waitUntil { harness.engine.askedAudio == 1 && !harness.model.audioOptions.isEmpty }
        #expect(harness.model.selectedAudio?.index == 0)
        harness.engine.confirmAudio(1)
        await waitUntil { harness.model.selectedAudio?.index == 1 }
        #expect(harness.model.selectedAudio?.index == 1)
    }
}

@MainActor
struct PlaybackBufferingOfferTests {
    /// A session whose attempt has played, stalled long enough to act on, with
    /// a clock that sends no more ticks.
    private func stalled(quality: String, transport: HeldTransport) async -> LifecycleHarness {
        let harness = LifecycleHarness(transport)
        await harness.session.begin(request: LifecycleHarness.request(quality: quality))
        let now = nowSeconds()
        harness.session.accounting.firstFrame(at: now - 60)
        harness.session.accounting.waitBegan(at: now - 7, bufferedAheadSeconds: 0, onSoftwareRoute: false)
        harness.session.noteWaitingForMedia()
        return harness
    }

    @Test
    func aLongStallLowersAutoWhileTheClockStandsStill() async {
        let transport = HeldTransport()
        let harness = await stalled(quality: "auto", transport: transport)
        defer { harness.session.finish() }
        await waitUntil { !transport.replans.isEmpty }
        #expect(transport.replans.first?.qualityPreference == "auto")
        #expect(transport.replans.first?.bandwidthEstimateKbps == 5600)
    }

    @Test
    func aPickedQualityAsksAndStepsDownOneRung() async {
        let transport = HeldTransport()
        let harness = await stalled(quality: "1080p", transport: transport)
        defer { harness.session.finish() }
        await waitUntil { harness.session.pendingBufferingLowering != nil }
        #expect(transport.replans.isEmpty)
        harness.session.handleNoticePrimaryAction()
        await waitUntil { !transport.replans.isEmpty }
        #expect(transport.replans.first?.qualityPreference == "720p")
        #expect(transport.replans.first?.bandwidthEstimateKbps == nil)
    }

    @Test
    func anUnansweredPromptMayReturnTwoMinutesAfterItAppeared() async {
        let harness = await stalled(quality: "1080p", transport: HeldTransport())
        let session = harness.session
        defer { session.finish() }
        await waitUntil { session.pendingBufferingLowering != nil }
        let shownAt = nowSeconds() - 200
        session.bufferingPromptExpired(shownAt: shownAt)
        #expect(session.bufferingReofferNotBefore == shownAt + 120)
        #expect(session.accounting.stalls.isEmpty)
        #expect(!session.bufferingQualityAnswered)
        session.handleBufferingTrigger(.init(estimateKbps: 5600, observedThroughputKbps: nil))
        #expect(session.pendingBufferingLowering != nil)
    }

    @Test
    func headroomMeasuredByTheEngineReachesTheSession() {
        let engine = HeldEngine()
        engine.headroom = 9000
        #expect(PlaybackEngineRouter(scriptedEngine: engine).headroomKbps(cleanPlayedMs: 120_000) == 9000)
    }
}

@MainActor
struct PlaybackReportingTests {
    @Test
    func aRefusedReplanKeepsThePlansSummaryForLater() async {
        let transport = HeldTransport()
        transport.replanAnswers = [.failure(.conflict)]
        let harness = LifecycleHarness(transport)
        await harness.session.begin(request: LifecycleHarness.request())
        harness.session.requestReplan(operation: .qualityChange, qualityPreference: "720p")
        await harness.session.replanTask?.value
        #expect(transport.events.isEmpty)
        harness.session.finish()
        await waitUntil { !transport.events.isEmpty }
        #expect(transport.events.map(\.event) == ["plan_summary"])
    }

    @Test
    func onlyTheStartTheViewerAskedForIsTimed() async {
        let transport = HeldTransport()
        let harness = LifecycleHarness(transport)
        let session = harness.session
        defer { session.finish() }
        session.playRequestedAt = nowSeconds() - 2
        await session.begin(request: LifecycleHarness.request(quality: "1080p"))
        harness.showPicture()
        session.requestReplan(operation: .qualityChange, qualityPreference: "720p")
        await session.replanTask?.value
        harness.showPicture(at: 700)
        await waitUntil { transport.events.count { $0.event == "first_frame" } == 2 }

        let frames = transport.events.filter { $0.event == "first_frame" }.map(\.diagnostics)
        let elapsed = frames.first?["first_frame_ms"].flatMap(Int.init) ?? 0
        #expect((2000..<20_000).contains(elapsed))
        #expect(Set(frames.compactMap { $0["requested_quality"] }) == ["1080p", "720p"])
        #expect(frames.count { $0["first_frame_ms"] != nil } == 1)
    }

    @Test
    func mediaKeysLetGoOfAPlayerThatStopped() {
        var active = 0
        let targets = RemoteCommandTargets(
            add: { _, _ in
                active += 1
                return active
            },
            remove: { _, _ in active -= 1 })
        for _ in 0..<3 {
            let player = PlayerNowPlaying(center: SilentNowPlayingCenter(), commandTargets: targets)
            player.start(title: "Film", subtitle: nil, duration: nil)
            player.start(title: "Film", subtitle: nil, duration: nil)
            #expect(active == 4)
            player.stop()
            #expect(active == 0)
        }
    }

    @Test
    func aControlTicketIsMintedAgainWithARenewedToken() async throws {
        let body = try SiloContractFixture.authenticationRequired.data()
        let host = SiloStubHost([
            .problem(401, try #require(String(bytes: body, encoding: .utf8))),
            .json(200, #"{"ticket":"t","protocol":"silo.playback-control.v2"}"#)
        ])
        let session = SiloStubProtocol.session()
        let coordinator = SessionCoordinator(
            client: SessionStub(), store: StubCredentialStore(), serverKey: host.baseURL.absoluteString,
            baseURL: host.baseURL, tokens: .init(accessToken: "held", refreshToken: "renew", expiresIn: 3600),
            account: nil)
        defer {
            coordinator.detach()
            session.invalidateAndCancel()
            host.tearDown()
        }
        var request = URLRequest(url: host.baseURL.appending(path: "api/v2/playback/sessions/s/control/ws-ticket"))
        request.httpMethod = "POST"
        request.setValue("Bearer held", forHTTPHeaderField: "Authorization")
        let answer = try await PlaybackControl.mintTicket(request, session: session)
        #expect(answer?.1.statusCode == 200)
        #expect(host.captured.compactMap { $0.header("Authorization") } == ["Bearer held", "Bearer new-access"])
    }

    @Test
    func aSeekBeforeTheItemIsReadyKeepsItsTolerance() async {
        let engine = AVFoundationEngine()
        await engine.seek(toPlayerPosition: 30, tolerance: 2)
        #expect(engine.pendingSeek == 30)
        #expect(engine.pendingSeekTolerance == 2)
        await engine.seek(toPlayerPosition: 40)
        #expect(engine.pendingSeekTolerance == 0)
    }
}

@MainActor
struct OfflineRecoveryTests {
    @Test
    func retryReopensTheFileWhereItStopped() async {
        var plan = PlaybackPlan.lifecycle("offline", position: 600, delivery: .originalHTTP)
        plan.selectedTracks.audio = nil
        let harness = LifecycleHarness(OfflinePlaybackTransport(plan: plan) { _, _ in })
        let session = harness.session
        defer { session.finish() }
        await session.begin(request: LifecycleHarness.request(at: 600))
        harness.showPicture(at: 2400)

        harness.engine.send(.failed(.lostStream, beforeFirstFrame: false, message: nil))
        #expect(harness.model.canRetry)
        #expect(harness.model.notice?.kind == .failure)
        #expect(harness.model.notice?.message != PlaybackNotice.connectionLost.message)
        #expect(!harness.engine.playing)

        session.retry()
        await session.attemptTask?.value
        #expect(harness.engine.loaded.map(\.timeline.playerStartSeconds) == [600, 2400.5])
        #expect(harness.engine.playing)
    }

    @Test
    func aFileThatWillNotOpenOffersRetry() async {
        let plan = PlaybackPlan.lifecycle("offline", position: 0, delivery: .originalHTTP)
        let harness = LifecycleHarness(OfflinePlaybackTransport(plan: plan) { _, _ in })
        defer { harness.session.finish() }
        harness.engine.loadError = URLError(.cannotDecodeRawData)
        await harness.session.begin(request: LifecycleHarness.request(at: 0))
        #expect(harness.model.canRetry)
        #expect(harness.model.notice?.message == L10n.string("The downloaded file could not be played."))
    }
}

@MainActor
private final class SilentNowPlayingCenter: NowPlayingInfoCenterProtocol {
    var nowPlayingInfo: [String: Any]?
    var playbackState: MPNowPlayingPlaybackState = .unknown
}
