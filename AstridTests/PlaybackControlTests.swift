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

    private func makeSession() async -> SubtitleBrowseSessionHarness {
        await SubtitleBrowseSessionTests().makeSession(transport: ScriptedSubtitleTransport(), engine: ScriptedSubtitleEngine())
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
