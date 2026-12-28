import Foundation
import Testing

@testable import Astrid

@MainActor
struct PlaybackControlTests {
    private func command(_ name: String, session: String = "session-1", payload: String = "{}") throws -> PlaybackControl.Frame {
        try JSONDecoder().decode(PlaybackControl.Frame.self, from: Data("""
        {"type":"command","command_id":"c","session_id":"\(session)","name":"\(name)",
         "issued_by":{"kind":"admin"},"reason":" Maintenance ","payload":\(payload)}
        """.utf8))
    }

    private func makeSession(
        transport: ScriptedSubtitleTransport = ScriptedSubtitleTransport()
    ) async -> SubtitleBrowseSessionHarness {
        let harness = await SubtitleBrowseSessionTests().makeSession(transport: transport, engine: ScriptedSubtitleEngine())
        // `begin` connects this; the harness adopts a plan without it.
        harness.model.onPlay = { [weak session = harness.session] in session?.play() }
        return harness
    }

    @Test
    func repeatedShortRetryHintsStillBackOff() {
        var backoff = PlaybackControl.Backoff()
        let delays = [" 5 ", "1", "1", "bad", "-1", "1", "1", "999"].map {
            backoff.next(retryAfter: $0)
        }
        #expect(delays == [5, 2, 4, 8, 16, 30, 30, 60].map { Duration.seconds($0) })
    }

    @Test
    func upgradeRetryRespectsAuthorityAndServerDelay() throws {
        let url = try #require(URL(string: "https://silo.test/control/ws"))
        var backoff = PlaybackControl.Backoff()
        func delay(_ status: Int) -> Duration? {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Retry-After": "12"])
            return backoff.afterDisconnect(closeCode: nil, response: response)
        }
        #expect(delay(503) == .seconds(12))
        #expect(delay(404) != nil)
        #expect(delay(403) == nil)
        #expect(delay(409) == nil)
        #expect(backoff.afterDisconnect(closeCode: 4002, response: nil) == nil)
    }

    @Test
    func progressNotFoundWaitsForControlDuringReconnectOnly() async {
        let harness = await makeSession()
        let task = Task<Void, Never> { try? await Task.sleep(for: .seconds(60)) }
        defer { task.cancel() }
        harness.session.controlTask = task
        harness.session.controlReconnecting = true
        await harness.session.handleProgressFailure(.sessionGone)
        #expect(!task.isCancelled)
        #expect(harness.coordinator.currentPlan?.sessionID == "session-1")
        #expect(harness.model.wantsToPlay)

        // Without a recovering socket, keep the older server's fresh-attempt path.
        harness.session.controlReconnecting = false
        await harness.session.handleProgressFailure(.sessionGone)
        #expect(task.isCancelled)
    }

    @Test
    func aSupersededSocketCannotPauseTheSameSession() async throws {
        let harness = await makeSession()
        let frame = try command("pause")
        let previous = Task { await harness.session.handleControl(frame) }
        previous.cancel()
        #expect(await previous.value == false)
        #expect(harness.model.wantsToPlay)
    }

    @Test
    func administratorPauseAndResumeReportNormalProgress() async throws {
        let transport = ScriptedSubtitleTransport()
        let harness = await makeSession(transport: transport)
        for (index, name) in ["pause", "unpause"].enumerated() {
            let frame = try command(name)
            #expect(await harness.session.handleControl(frame))
            await waitUntil { transport.progressSamples.count > index }
        }
        let samples = transport.progressSamples
        #expect(samples.map(\.isPaused) == [true, false])
        #expect(samples.map(\.sequence) == [1, 2])
    }

    @Test
    func playbackCommandsRespectSessionAndExplicitState() async throws {
        let harness = await makeSession()
        let session = harness.session
        let stale = try command("pause", session: "old")
        #expect(await session.handleControl(stale) == false)
        #expect(harness.model.wantsToPlay)
        for name in ["pause", "pause", "unpause", "unpause", "play_pause"] {
            let frame = try command(name)
            #expect(PlaybackControl.commands.contains(name))
            #expect(await session.handleControl(frame))
            #expect(harness.model.wantsToPlay == (name == "unpause"))
        }
        let unknown = try command("unknown")
        #expect(await session.handleControl(unknown) == false)
    }

    @Test
    func messagesAndWarningsLeavePlaybackRunning() async throws {
        let harness = await makeSession()
        var notices: [PlayerServerNotice] = []
        harness.session.onServerNotice = { notices.append($0) }
        let empty = try command("display_message", payload: #"{"message":" "}"#)
        #expect(await harness.session.handleControl(empty) == false)
        let frame = try command("display_message", payload: #"{"title":"News","message":"**Hello**"}"#)
        #expect(await harness.session.handleControl(frame))
        for name in ["server_restarting", "server_shutting_down"] {
            let warning = try command(name)
            #expect(await harness.session.handleControl(warning))
        }
        #expect(notices.map(\.warning) == [false, true, true])
        #expect(notices.first?.title == "News")
        #expect(notices.first?.message == "**Hello**")
        #expect(harness.model.wantsToPlay)
    }

    @Test
    func endedSessionOnReconnectClosesWithoutACommand() async {
        let harness = await makeSession()
        var stopped = false
        var notice: PlayerServerNotice?
        harness.model.onStop = { stopped = true }
        harness.session.onServerNotice = { notice = $0 }
        await harness.session.leave(reason: .administrator)
        #expect(stopped)
        #expect(notice?.title == PlaybackNotice.endedByAdministrator.message)
        #expect(notice?.message == nil)
    }

    @Test(arguments: ["stop", "terminate"])
    func closesBeforeDisplayingReason(_ name: String) async throws {
        let harness = await makeSession()
        var events: [String] = []
        harness.model.onStop = { events.append("stop") }
        harness.session.onServerNotice = { events.append($0.message ?? "") }
        let frame = try command(name)
        #expect(frame.endsSession)
        #expect(await harness.session.handleControl(frame))
        #expect(events == ["stop", "Maintenance"])
    }
}
