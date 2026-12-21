//
//  PlaybackFullScreenIntegrationTests.swift
//  AstridTests
//
//  Live-server integration test for the full-screen playback bug.
//
//  The bug: entering full screen posted a screen-change notification that made
//  the session send an `output_change` replan. When the server refused it, the
//  recovery policy left the session (`leave(.administrator)`): the player
//  showed "Playback was stopped on the server.", sent a final `is_paused: true`
//  progress sample and a `DELETE`, so Silo reported the session as paused while
//  playback and the subtitle overlay froze — a video that still looked like it
//  was playing locally was enough to hide that Silo had already lost the
//  session.
//
//  A unit test with a scripted transport cannot prove the fix: the refusal came
//  from the real server's request validation, the session state is the
//  server's, and the subtitles are rendered by the overlay from the artifact
//  the real server serves. This test therefore drives Astrid's real
//  `PlaybackStarter`, `PlaybackAPIClient` and `PlayerSession` against a live
//  Silo server and asserts, around the display change, three things together:
//
//    1. Server-side session state — the live session row
//       (`GET /api/v2/admin/sessions`) is still present, not paused, keeps
//       advancing its position and carries the selected subtitle; the
//       finalized history entry (`GET /api/v2/admin/playback-history/{id}`)
//       does not exist — until the viewer's own stop, which finalizes it as
//       `stopped`.
//    2. Actual subtitle rendering — the overlay's artifact fetch went through
//       the server, parsed real cues and `model.subtitleCueText` shows the cue
//       for the engine's reported position, before and after the change.
//    3. Playback continuity — the engine loaded one plan and was never paused
//       or reloaded, the session's stage stays `.playing`, and progress reports
//       keep telling the server `is_paused: false`.
//
//  Two display-change shapes are exercised against the live server:
//
//    - Entering full screen on the same display: the measurement equals the one
//      the start negotiated (the start now probes the player's screen), so no
//      `output_change` replan is sent at all.
//    - A real output change (another display, or a start that negotiated no
//      output): one `output_change` replan is sent with the measured output,
//      accepted by the server, and the answered plan is the same transport
//      with a freshly signed stream URL — adopted in place, no reload.
//
//  Enabled only when `ASTRID_TEST_SILO_BASE_URL` is set, like
//  `ProbeAgainstLocalServerTests`; skipped otherwise so no unit test ever
//  needs a server. Setup:
//
//    ASTRID_TEST_SILO_BASE_URL   the server, e.g. http://127.0.0.1:58080
//    ASTRID_TEST_SILO_TOKEN      an access token
//    ASTRID_TEST_SILO_PROFILE_ID the acting profile id (an administrator: the
//                                test reads the server's session state through
//                                the admin API)
//    ASTRID_TEST_SILO_ITEM_ID    a playable movie item with a text subtitle
//                                track the plan lists (sidecar or converted)
//

import AppKit
import Foundation
import Testing

@testable import Astrid

// MARK: - Live test

@Suite(.serialized)
@MainActor
struct PlaybackFullScreenIntegrationTests {
    /// A live Silo server with a playable movie that has a text subtitle
    /// track is required, provided through the environment (see the header).
    /// Without it the suite is skipped: no unit test may need a server.
    private static let environment = FullScreenLiveEnvironment.fromEnvironment()

    /// One live playback through Astrid's real start, subtitle selection,
    /// progress and stop, wrapped around the scripted engine and the recording
    /// transport. The harness is shared by the two display-change shapes.
    private struct LivePlayback {
        let session: PlayerSession
        let model: PlayerModel
        let coordinator: PlaybackCoordinator
        let engine: FullScreenLiveEngine
        let transport: RecordingTransport
        let observer: LiveServerSessionObserver
        let sessionID: String
        let subtitleTrack: SubtitleTrack
        let probes: FullScreenProbes
    }

    struct FullScreenProbes {
        let firstCue: SubtitleCue
        let laterCue: SubtitleCue
        let renderedAtFirstCue: String
    }

    /// Starts a playback against the live server, selects the plan's overlay
    /// subtitle and parks the engine inside its first cue, with every piece
    /// verified on the server.
    private func startLivePlayback(env: FullScreenLiveEnvironment) async throws -> LivePlayback {
        let client = PlaybackAPIClient(baseURL: env.baseURL, profileID: env.profileID, accessToken: env.accessToken)
        let transport = RecordingTransport(base: client)
        let scope = ProfileScope(baseURL: env.baseURL, accessToken: env.accessToken, profileID: env.profileID, profileToken: nil)
        let observer = LiveServerSessionObserver(baseURL: env.baseURL, accessToken: env.accessToken)

        // What Play does: prepare from Silo's watch state and capabilities.
        let request = try await PlaybackStarter(client: HomeClient())
            .prepare(itemID: env.itemID, scope: scope, attemptID: UUID().uuidString, startPosition: 0)

        let engine = FullScreenLiveEngine()
        let router = PlaybackEngineRouter(scriptedEngine: engine)
        let coordinator = PlaybackCoordinator(transport: transport, engine: router, mediaBaseURL: env.baseURL)
        let model = PlayerModel(title: request.title, subtitle: request.subtitle, itemID: request.itemID)
        let session = PlayerSession(
            model: model, engine: router, coordinator: coordinator, nowPlaying: PlayerNowPlaying(),
            installationID: request.startRequest.installationID, transport: transport,
            capabilities: request.startRequest.capabilities,
            playbackContext: request.startRequest.playbackContext,
            clientFeatures: request.startRequest.clientFeatures,
            serverFeatures: request.serverFeatures)
        session.originalScope = scope
        session.originalWatch = request.watch
        session.originalFilePath = request.watch.preferredVersion?.filePath ?? request.watch.preferredVersion?.fileName
        session.originalPreferredSubtitleLanguage = request.preferredSubtitleLanguage

        await session.begin(request: request.startRequest)

        // The start succeeded against the live server: one plan, the player
        // loaded it once.
        let plan = try #require(coordinator.currentPlan, "start produced no plan; notice=\(String(describing: model.notice))")
        #expect(engine.loadedPlans.count == 1, "the start loaded \(engine.loadedPlans.count) plans")
        let sessionID = plan.sessionID

        // The engine reports that playback is running and its clock starts.
        engine.emit(.playing)
        engine.emit(.firstFrame)
        engine.tick(to: 0)
        #expect(model.isWaitingForPlayback)
        engine.tick(to: 0.25)
        #expect(model.stage == .playing, "the session did not enter the playing stage: \(model.stage)")

        let subtitleTrack = try await selectOverlaySubtitle(
            session: session, model: model, engine: engine, transport: transport)

        // The overlay shows the first cue at the engine's position, and the
        // server's live session row reports the selected subtitle.
        let cues = session.subtitleTimeline.cues
        let firstCue = try #require(cues.first)
        let laterCue = try #require(cues.dropFirst().first, "the test subtitle needs a second cue")
        let probePosition = (firstCue.start + firstCue.end) / 2
        engine.tick(to: probePosition)
        let rendered = try #require(model.subtitleCueText, "the overlay shows no cue at \(probePosition)s")
        #expect(rendered.contains(firstCue.lines.first ?? "\u{0}"))

        session.reportProgressNow()
        await waitUntil(timeout: .seconds(30)) {
            guard let live = try? await observer.liveSession(id: sessionID) else { return false }
            return live.effectivePositionSeconds() >= probePosition - 1 && live.subtitle != nil
        }
        let liveBefore = try #require(try await observer.liveSession(id: sessionID), "server has no live session for \(sessionID)")
        #expect(liveBefore.isPaused == false, "server sees the session paused before the display change")
        #expect(liveBefore.effectivePositionSeconds() >= probePosition - 1,
                "server's position \(liveBefore.positionSeconds) did not reach \(probePosition)")
        #expect(liveBefore.subtitle?.trackID == subtitleTrack.trackID,
                "server's session subtitle \(String(describing: liveBefore.subtitle?.trackID)) is not \(subtitleTrack.trackID)")
        #expect(try await observer.historyEntry(id: sessionID) == nil, "server finalized the session before the display change")

        return LivePlayback(
            session: session, model: model, coordinator: coordinator, engine: engine,
            transport: transport, observer: observer, sessionID: sessionID, subtitleTrack: subtitleTrack,
            probes: FullScreenProbes(firstCue: firstCue, laterCue: laterCue, renderedAtFirstCue: rendered))

    }

    /// Selects the plan's overlay-rendered text subtitle track and verifies
    /// the track_change replan was adopted in place (no reload).
    private func selectOverlaySubtitle(
        session: PlayerSession,
        model: PlayerModel,
        engine: FullScreenLiveEngine,
        transport: RecordingTransport
    ) async throws -> SubtitleTrack {
        let coordinator = session.coordinator
        let plan = try #require(coordinator.currentPlan)
        // Pick the subtitle from the plan's own inventory, as the menu does:
        // a sidecar/converted text track the overlay draws from a server
        // artifact.
        let subtitleTrack = try #require(
            plan.subtitle.inventory.first { track in
                (track.delivery == .sidecar || track.delivery == .other)
                    && !track.isUnplayable
                    && track.hlsRendition == nil
                    && !track.isNativelySelectable
            },
            "the test item has no overlay-rendered text subtitle in its plan inventory")
        session.select(subtitle: subtitleTrack)

        // The overlay's artifact came from the server and parsed to cues.
        let artifactURL = try #require(subtitleTrack.url, "the subtitle track has no artifact URL")
        let loadState = await session.awaitSubtitleArtifactLoad(of: artifactURL, timeoutSeconds: 15)
        guard case .loaded(_, let cueCount)? = loadState else {
            Issue.record("subtitle artifact did not load from the live server: \(String(describing: loadState))")
            throw CancellationError()
        }
        #expect(cueCount > 0)
        #expect(model.isOverlaySubtitleActive)

        // The track_change replan was accepted and answered with a plan that
        // keeps the running transport (same path, freshly signed URL): the
        // player must not have been reopened for the subtitle.
        await waitUntil { session.replanTask == nil && coordinator.currentPlan?.planID != plan.planID }
        #expect(transport.replans.count == 1)
        #expect(transport.replans.last?.operation == .trackChange)
        guard case .success(let decision)? = transport.replanOutcomes.last, let selectedPlan = decision.plan else {
            Issue.record("the track_change replan was refused: \(String(describing: transport.replanOutcomes.last))")
            throw CancellationError()
        }
        #expect(engine.loadedPlans.count == 1, "the subtitle switch reopened the player (\(engine.loadedPlans.count) loads)")
        #expect(model.isOverlaySubtitleActive)
        return subtitleTrack
    }

    /// Asserts the three things together after a display change: the server's
    /// session is alive and playing, the overlay still renders the cue for
    /// the engine's position, and the player was never reopened or paused.
    private func assertSurvivedTheDisplayChange(_ playback: LivePlayback, expectedReplans: Int) async throws {
        let (session, model, engine, transport, observer) = (
            playback.session, playback.model, playback.engine, playback.transport, playback.observer)

        // 3. Playback continuity: no reload, no pause, no leave, still playing.
        #expect(engine.loadedPlans.count == 1, "the display change reloaded the plan (\(engine.loadedPlans.count) loads)")
        #expect(engine.pauseCalls == 0, "the display change paused the player")
        #expect(playback.coordinator.currentPlan?.sessionID == playback.sessionID,
                "the display change dropped the session")
        #expect(model.stage != .ended, "the display change ended the session")
        #expect(model.notice != .endedByAdministrator,
                "the display change showed the stopped-on-server notice")
        #expect(model.wantsToPlay)
        #expect(transport.replans.count == expectedReplans,
                "unexpected replans across the display change: \(transport.replans.map(\.operation))")
        #expect(model.isOverlaySubtitleActive,
                "the overlay stopped being active after the display change")

        // 2. Actual subtitle rendering survives: the same cue is on screen and
        // the engine's next tick still drives the cue lookup.
        #expect(model.subtitleCueText == playback.probes.renderedAtFirstCue,
                "the rendered cue changed across the display change")
        let advanceTo = (playback.probes.laterCue.start + playback.probes.laterCue.end) / 2
        engine.tick(to: advanceTo)
        #expect(model.subtitleCueText?.contains(playback.probes.laterCue.lines.first ?? "\u{0}") == true,
                "the overlay stopped tracking the engine position after the display change")

        // 1. Server-side session state: still live, still playing, still
        // carrying the subtitle, and the position keeps advancing.
        session.reportProgressNow()
        await waitUntil(timeout: .seconds(30)) {
            guard let live = try? await observer.liveSession(id: playback.sessionID) else { return false }
            return live.effectivePositionSeconds() >= advanceTo - 1
        }
        let liveAfter = try #require(try await observer.liveSession(id: playback.sessionID),
                                     "server lost the live session after the display change (a leave/DELETE was sent)")
        #expect(liveAfter.isPaused == false, "server reports the session paused after the display change")
        #expect(liveAfter.effectivePositionSeconds() >= advanceTo - 1,
                "the server's position stopped advancing: \(liveAfter.positionSeconds)")
        #expect(liveAfter.subtitle?.trackID == playback.subtitleTrack.trackID,
                "the server's session lost the subtitle after the display change")
        #expect(try await observer.historyEntry(id: playback.sessionID) == nil,
                "the display change finalized the server session")
        // Every progress sample the session sent across the change told the
        // server the viewer was playing.
        #expect(transport.progressSamples.last?.isPaused == false,
                "the last progress sample told the server playback was paused")
    }

    /// Stops the session the way the viewer closes the player and checks the
    /// server finalized it with the viewer's own stop.
    private func stopAndCheckFinalized(_ playback: LivePlayback) async throws {
        let stopID = playback.session.stopID
        playback.session.finish()
        await waitUntil(timeout: .seconds(15)) {
            (try? await playback.observer.historyEntry(id: playback.sessionID)) != nil
        }
        let final = try await playback.observer.historyEntry(id: playback.sessionID)
        #expect(final?.sessionID == playback.sessionID)
        #expect(final?.endReason == "stopped", "server finalized the session as \(String(describing: final?.endReason))")
        #expect(playback.transport.stops.count == 1)
        #expect(playback.transport.stops.first?.stopID == stopID)
        #expect(stopID == stopID.lowercased(), "the stop id is not a canonical (lowercase) UUID")
    }

    // MARK: - The full-screen scenario

    /// Entering full screen on the display the playback started on posts a
    /// screen-change notification whose measurement is the output the start
    /// negotiated. No replan is due; the server session, the rendered subtitle
    /// and playback all continue unchanged, and the viewer's own stop later
    /// finalizes the session as `stopped`.
    @Test(.enabled(if: environment != nil))
    func fullScreenOnTheSameDisplayLeavesTheServerSessionPlaybackAndSubtitlesAlive() async throws {
        let env = try #require(Self.environment)
        let playback = try await startLivePlayback(env: env)
        defer { playback.session.finish() }

        // --- Enter full screen as macOS reports it -------------------------
        // The window re-homes to its display's full-screen Space and
        // `NSWindow.didChangeScreenNotification` fires with the window's
        // display. The stage observer calls exactly this session entry point.
        playback.session.noteDisplayChanged(screen: NSScreen.main)
        // Give the replan queue and any recovery path time to run, exactly as
        // the app would have after the notification.
        try? await Task.sleep(for: .milliseconds(1500))
        await waitUntil { playback.session.replanTask == nil }

        // The start negotiated the display's measured output, so the
        // notification is not an output change: nothing is sent.
        #expect(playback.transport.replans.count == 1, "the full-screen notification sent a replan")
        try await assertSurvivedTheDisplayChange(playback, expectedReplans: 1)
        try await stopAndCheckFinalized(playback)
    }

    // MARK: - The real output-change scenario

    /// An output change that genuinely differs from what the playback
    /// negotiated (another display, or a start that probed no display) sends
    /// one `output_change` replan carrying the measured output. The real
    /// server validates and accepts it; its answered plan is the same
    /// transport with a freshly signed stream URL, adopted in place — no
    /// reload, the same rendered cue, and the server's session row stays
    /// alive, unpaused and subtitle-carrying.
    @Test(.enabled(if: environment != nil))
    func anOutputChangeReplanIsAcceptedAndAdoptedInPlace() async throws {
        let env = try #require(Self.environment)
        let playback = try await startLivePlayback(env: env)
        defer { playback.session.finish() }

        // Make the session's negotiated output differ from what the display
        // now measures — the shape of a start that probed no display (before
        // `PlaybackStarter` measured the player's screen) or a move to another
        // panel. The server's validation is real: the replan carries the full
        // measured capability document.
        guard let current = playback.session.playbackContext.output else {
            Issue.record("the start negotiated no output; the test needs a measured display")
            throw CancellationError()
        }
        let movedOutput = OutputContext(
            hdrDetails: current.hdrDetails,
            sinkType: current.sinkType,
            display: DisplayEvidence(
                hdrEvidence: .exact,
                hdrTypes: HDRDetails(hdr10: false, hlg: false),
                displayID: "\(current.display?.displayID ?? "screen")-moved"))
        playback.session.playbackContext = ClientPlaybackContext(
            formFactor: playback.session.playbackContext.formFactor,
            appVersion: playback.session.playbackContext.appVersion,
            appBuild: playback.session.playbackContext.appBuild,
            devicePlatform: playback.session.playbackContext.devicePlatform,
            deviceOSVersion: playback.session.playbackContext.deviceOSVersion,
            output: movedOutput,
            deliveries: playback.session.playbackContext.deliveries)

        let planBefore = playback.coordinator.currentPlan
        playback.session.noteDisplayChanged(screen: NSScreen.main)
        try? await Task.sleep(for: .milliseconds(1500))
        await waitUntil { playback.session.replanTask == nil }

        // One output_change replan went out, and the real server accepted it.
        #expect(playback.transport.replans.count == 2)
        #expect(playback.transport.replans.last?.operation == .outputChange)
        guard case .success(let decision)? = playback.transport.replanOutcomes.last, let answered = decision.plan else {
            Issue.record("the server refused the output_change replan: \(String(describing: playback.transport.replanOutcomes.last))")
            return
        }
        // The answered plan is what the session adopted, and it streams the
        // same transport (the server may even answer the same plan id when
        // the route does not change): adopted in place, not reloaded.
        let planAfter = try #require(playback.coordinator.currentPlan)
        #expect(planAfter.planID == answered.planID, "the output_change plan was not adopted")
        #expect(planAfter.keepsTransport(from: planBefore ?? planAfter), "the output_change changed the transport")
        // The context sent and the one the session now holds is the measured
        // one (the server accepted it).
        let measured = PlaybackCapabilityProbe.forThisMac(screen: NSScreen.main).context(server: nil).output
        #expect(playback.session.playbackContext.output == measured)

        try await assertSurvivedTheDisplayChange(playback, expectedReplans: 2)
        try await stopAndCheckFinalized(playback)
    }

    /// Waits (bounded) until `condition` is true, polling on the main actor.
    private func waitUntil(
        _ condition: @escaping @MainActor () async -> Bool,
        timeout: Duration = .seconds(8)
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }
}
