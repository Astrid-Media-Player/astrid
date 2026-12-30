//
//  LiveSessionControllerTests.swift
//  AstridTests
//
//  One player's live channel sessions: starting, switching, refusals and ends
//  (`docs/tv-api.md`, "Live channels").
//

import Foundation
import Testing

@testable import Astrid

@Suite("Live TV sessions") @MainActor
struct LiveSessionControllerTests {
    private struct Beat {
        let id: String
        let paused: Bool
        let stalls: TVLiveStalls
    }

    /// A server with one live source. Sessions are ready at once unless told otherwise.
    private final class Server {
        var starts: [(channelID: String, body: TVLiveStart)] = []
        var canWait = false
        var reads: [Bool] = []
        var cancelled: [String] = []
        var waitFailure: TVRequestRefusal?
        var beats: [Beat] = []
        var released: [String] = []
        var stopped: [String] = []
        var sessions: [String: TVLiveSession] = [:]
        /// Taken in turn by starts. The last one stays.
        var onStart: [(TVLiveSession) throws -> TVLiveSession] = [{ $0 }]
        var capabilities = TVClientCapabilities.baseline

        func start(_ channelID: String, _ body: TVLiveStart) throws -> TVLiveSession {
            starts.append((channelID, body))
            let answer = onStart.count > 1 ? onStart.removeFirst() : onStart[0]
            let session = try answer(LiveSessionControllerTests.session("s\(starts.count)", channelID))
            sessions[session.id] = session
            if session.state == "ready", let old = body.replaceSessionID { end(old, "replaced") }
            return session
        }

        func end(_ id: String, _ reason: String) {
            sessions[id]?.state = "ended"
            sessions[id]?.endReason = reason
        }

        func read(_ id: String) throws -> TVLiveSession {
            guard let session = sessions[id] else { throw LiveSessionControllerTests.refusal(404, "not_found") }
            return session
        }
    }

    private let clock = LiveTVTestClock()
    private let server = Server()

    private nonisolated static func session(_ id: String, _ channelID: String, state: String = "ready") -> TVLiveSession {
        TVLiveSession(
            id: id, channelID: channelID, state: state, heartbeatIntervalSeconds: 15,
            playlistURL: "/api/v2/tv/live/s/\(id)/master.m3u8", timeshiftWindowSeconds: 300)
    }

    private nonisolated static func refusal(
        _ status: Int, _ type: String, code: String? = nil, after: Double? = nil
    ) -> TVRequestRefusal {
        TVRequestRefusal(
            problem: SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/\(type)", title: "", status: status, detail: "",
                instance: "", errors: code.map { [ProblemError(location: "", code: $0, detail: "")] } ?? []),
            retryAfterSeconds: after)
    }

    private func makeController() -> LiveSessionController {
        LiveSessionController(service: .init(
            start: { [server] in try server.start($0, $1) },
            canWait: { [server] in server.canWait },
            read: { [server, clock] id, wait in
                server.reads.append(wait)
                if wait {
                    if let failure = server.waitFailure { throw failure }
                    do { try await clock.sleep(.seconds(10)) } catch {
                        server.cancelled.append(id)
                        throw error
                    }
                }
                return try server.read(id)
            },
            heartbeat: { [server] id, paused, stalls in
                server.beats.append(Beat(id: id, paused: paused, stalls: stalls))
                let session = try server.read(id)
                if session.isEnded { throw Self.refusal(410, "tv_session_ended") }
                return session
            },
            stop: { [server] id, release in
                if release { server.released.append(id) }
                server.stopped.append(id)
                server.end(id, "stopped")
            },
            installationID: { "installation" }, capabilities: { [server] _, _ in server.capabilities },
            now: { [clock] in clock.now }, sleep: { [clock] in try await clock.sleep($0) }))
    }

    private func playing(_ controller: LiveSessionController) -> String? {
        if case .playing(_, let session, _) = controller.state { return session.id }
        return nil
    }

    @Test func aStartingChannelIsPolledUntilItIsReady() async throws {
        server.onStart = [{ var session = $0; session.state = "starting"; return session }]
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        #expect(controller.state == .starting(channelID: "a"))
        await clock.advance(2)
        #expect(server.reads == [false, false])
        #expect(playing(controller) == nil)
        server.sessions["s1"]?.state = "ready"
        await clock.advance(1)
        #expect(playing(controller) == "s1")
        controller.leave()
    }

    @Test func switchingNamesTheSessionItReplacesAndKeepsItUntilTheNewOneIsReady() async throws {
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        server.onStart = [{ var session = $0; session.state = "starting"; return session }]
        controller.watch("b")
        await clock.settle()
        #expect(server.starts[1].body.replaceSessionID == "s1")
        // One player, one id, and a new attempt for each press.
        #expect(server.starts[0].body.playerInstanceID == server.starts[1].body.playerInstanceID)
        #expect(server.starts[0].body.attemptID != server.starts[1].body.attemptID)
        #expect(server.stopped.isEmpty)
        await clock.advance(16)
        #expect(server.beats.contains { $0.id == "s1" })
        server.sessions["s2"]?.state = "ready"
        await clock.advance(1)
        #expect(playing(controller) == "s2")
        controller.leave()
        await clock.settle()
        #expect(server.stopped == ["s2"])
    }

    @Test func aRefusedSwitchOffersTheChannelBefore() async throws {
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        server.onStart = [{ _ in throw Self.refusal(409, "tv_stream_limit_reached", code: "source") }]
        controller.watch("b")
        await clock.settle()
        #expect(controller.state == .refused(channelID: "b", refusal: .streamLimit(.source), backTo: "a"))
        // The old session was never ended, so going back takes no new stream.
        controller.watch("a")
        await clock.settle()
        #expect(playing(controller) == "s1")
        #expect(server.starts.count == 2)
        controller.leave()
    }

    @Test func finalRefusalsAreNotRetried() async throws {
        for (error, expected) in [
            (Self.refusal(409, "tv_stream_limit_reached", code: "account"), LiveRefusal.streamLimit(.account)),
            (Self.refusal(409, "tv_stream_limit_reached", code: "later"), .streamLimit(.unknown)),
            (Self.refusal(422, "tv_unsupported_source"), .unsupported),
            (Self.refusal(422, "tv_source_refused"), .sourceRefused),
            (Self.refusal(409, "tv_stream_stopped"), .stoppedByAdministrator),
            (Self.refusal(403, "permission_denied"), .denied),
            (Self.refusal(404, "not_found"), .notFound),
            (Self.refusal(503, "dependency_unavailable", code: "repeating_clip", after: 5), .repeatingClip)
        ] {
            server.starts = []
            server.onStart = [{ _ in throw error }]
            let controller = makeController()
            controller.watch("a")
            await clock.advance(120)
            #expect(controller.state == .refused(channelID: "a", refusal: expected, backTo: nil))
            #expect(server.starts.count == 1, "\(expected)")
            controller.leave()
        }
    }

    @Test func aSourceThatIsNotAnsweringIsTriedAgainNoSoonerThanAsked() async throws {
        server.onStart = [{ _ in throw Self.refusal(503, "dependency_unavailable", after: 40) }, { $0 }]
        let controller = makeController()
        controller.watch("a")
        await clock.advance(39)
        #expect(server.starts.count == 1)
        await clock.advance(2)
        #expect(playing(controller) == "s2")
        #expect(server.starts[0].body.attemptID != server.starts[1].body.attemptID)
        controller.leave()
    }

    @Test func onlyALostAnswerRepeatsTheSameAttempt() async throws {
        server.onStart = [{ _ in throw URLError(.networkConnectionLost) }, { $0 }]
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        #expect(controller.state == .recovering(channelID: "a"))
        await clock.advance(2)
        #expect(playing(controller) != nil)
        #expect(server.starts[0].body == server.starts[1].body)
        controller.leave()
    }

    @Test func anExpiredSessionStartsAgainAndAnAdministratorsStopDoesNot() async throws {
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        server.end("s1", "expired")
        await clock.advance(16)
        #expect(playing(controller) == "s2")
        controller.sessionEnded(TVSessionEndedEvent(sessionID: "another", reason: "outranked"))
        #expect(playing(controller) == "s2")
        controller.sessionEnded(TVSessionEndedEvent(sessionID: "s2", reason: "stopped_by_admin"))
        await clock.advance(60)
        #expect(controller.state == .ended(channelID: "a", reason: "stopped_by_admin"))
        #expect(server.starts.count == 2)
        controller.leave()
    }

    @Test func aSessionThatKeepsEndingIsNotStartedForever() async throws {
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        for _ in 0..<10 {
            if let id = playing(controller) {
                controller.sessionEnded(TVSessionEndedEvent(sessionID: id, reason: "ingest_ended"))
            }
            await clock.settle()
        }
        #expect(controller.state == .ended(channelID: "a", reason: "ingest_ended"))
        #expect(server.starts.count == 1 + LiveSessionController.maximumRestarts)
        controller.leave()
    }

    @Test func aPausedPictureRestsUntilTheViewerPlays() async throws {
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        controller.setPaused(true)
        await clock.advance(16)
        #expect(server.beats.last?.paused == true)
        controller.sessionEnded(TVSessionEndedEvent(sessionID: "s1", reason: "expired"))
        await clock.advance(60)
        #expect(controller.state == .resting(channelID: "a"))
        #expect(server.starts.count == 1)
        controller.retry()
        await clock.settle()
        #expect(playing(controller) == "s2")
        controller.leave()
    }

    @Test func aFailedPictureReadsTheSessionBeforeItLoadsAgain() async throws {
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        controller.playerFailed(isDecoding: false)
        #expect(controller.state == .recovering(channelID: "a"))
        await clock.advance(2)
        guard case .playing(_, let session, let load) = controller.state else {
            return #expect(Bool(false), "the session still lives")
        }
        // The same session, loaded anew.
        #expect(session.id == "s1" && load == 2)
        #expect(server.starts.count == 1)
        controller.leave()
    }

    @Test func hevcThatDoesNotDecodeIsAskedForOnceWithoutIt() async throws {
        server.capabilities = TVClientCapabilities(videoCodecs: ["hevc"], maxWidth: 3840, maxHeight: 2160)
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        #expect(server.starts[0].body.clientCapabilities.takesHEVC)
        controller.playerFailed(isDecoding: true)
        await clock.settle()
        #expect(playing(controller) == "s2")
        #expect(!server.starts[1].body.clientCapabilities.takesHEVC)
        controller.leave()
    }

    @Test func anAbandonedStartHoldsNoStream() async throws {
        let controller = makeController()
        controller.watch("a")
        controller.leave()
        await clock.settle()
        #expect(controller.state == .idle)
        #expect(Set(server.sessions.keys).isSubset(of: Set(server.stopped)))
    }

    @Test func aChangeOfDisplayReplacesTheSession() async throws {
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        controller.outputChanged()
        await clock.settle()
        #expect(server.starts[1].body.replaceSessionID == "s1")
        #expect(playing(controller) == "s2")
        controller.leave()
    }

    @Test func stallsAreReportedAsTotals() async throws {
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        controller.noteStall(milliseconds: 400)
        controller.noteStall(milliseconds: 600)
        await clock.advance(31)
        #expect(server.beats.map(\.stalls) == Array(repeating: TVLiveStalls(count: 2, milliseconds: 1_000), count: 2))
        controller.leave()
    }

}

extension LiveSessionControllerTests {
    private func directController() async -> LiveSessionController {
        server.capabilities.direct = .init(videoCodecs: ["h264"], audioCodecs: ["aac"], dynamicRanges: nil)
        server.onStart = [{
            var session = $0
            session.delivery = "direct"
            session.streamURL = "/api/v2/tv/live/s/grant/stream.ts"
            return session
        }, { $0 }]
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        return controller
    }

    @Test func pausedDirectStreamWaitsForPlayAfterEOF() async {
        let controller = await directController()
        defer { controller.leave() }
        controller.setPaused(true)
        controller.directFailed(.eof)
        controller.connectionRestored()
        await clock.advance(60)
        #expect(controller.state == .resting(channelID: "a"))
        #expect(controller.isPaused)
        #expect(controller.loads == 1)
        #expect(server.starts.count == 1)
        #expect(server.released == ["s1"])

        controller.retry()
        await clock.settle()
        #expect(!controller.isPaused)
        #expect(playing(controller) == "s2")
    }

    @Test func threeEndsWithinAMinuteReplaceDirectWithHLS() async throws {
        let controller = await directController()
        defer { controller.leave() }
        for delay in [1, 2] {
            controller.directFailed(.eof)
            await clock.advance(Double(delay))
            #expect(playing(controller) == "s1")
        }
        #expect(controller.loads == 3)
        controller.directFailed(.eof)
        await clock.settle()
        #expect(playing(controller) == "s2")
        let replacement = try #require(server.starts.last?.body)
        #expect(replacement.clientCapabilities.direct == nil)
        #expect(replacement.replaceSessionID == "s1")
    }

    @Test func directReopensAndWaitsForRetryAfterWithoutUsingAnotherSlot() async {
        let controller = await directController()
        defer { controller.leave() }
        controller.directFailed(.jump)
        #expect(controller.loads == 2)
        controller.directFailed(.retry(8))
        controller.connectionRestored()
        await clock.advance(7)
        #expect(playing(controller) == nil)
        await clock.advance(1)
        #expect(playing(controller) == "s1")
        #expect(server.starts.count == 1)
    }

    @Test func expiredGrantChecksForRevocationBeforeReopening() async {
        let controller = await directController()
        defer { controller.leave() }
        server.end("s1", "access_changed")
        controller.directFailed(.expired)
        await clock.settle()
        #expect(controller.state == .ended(channelID: "a", reason: "access_changed"))
        #expect(server.starts.count == 1)
    }

    @Test func decoderFailureGetsOneSoftwareLoadBeforeHLS() async {
        let controller = await directController()
        defer { controller.leave() }
        controller.directFailed(.decoder)
        #expect(controller.held?.softwareOnly == true)
        #expect(controller.loads == 2)
        controller.directFailed(.decoder)
        await clock.settle()
        #expect(playing(controller) == "s2")
        #expect(server.starts.last?.body.clientCapabilities.direct == nil)
    }

    @Test func changingDirectChannelReleasesTheSlotAndIgnoresALateEnd() async {
        let controller = await directController()
        defer { controller.leave() }
        controller.watch("b")
        controller.sessionEnded(.init(sessionID: "s1", reason: "source_changed"))
        await clock.settle()
        #expect(server.released == ["s1"])
        #expect(server.starts.map(\.channelID) == ["a", "b"])
        #expect(playing(controller) == "s2")
    }

    @Test func changedSourceRenegotiatesButRevokedAccessStops() async {
        let controller = await directController()
        defer { controller.leave() }
        controller.sessionEnded(.init(sessionID: "s1", reason: "source_changed"))
        await clock.settle()
        #expect(playing(controller) == "s2")
        #expect(server.starts.last?.body.clientCapabilities.direct != nil)
        controller.sessionEnded(.init(sessionID: "s2", reason: "access_changed"))
        #expect(controller.state == .ended(channelID: "a", reason: "access_changed"))
    }

    @Test func mixedClusterRetriesOnceWithANewAttempt() async throws {
        server.capabilities.direct = .init(videoCodecs: ["h264"], audioCodecs: [], dynamicRanges: nil)
        server.onStart = [{ _ in throw Self.refusal(422, "validation_failed") }, { $0 }]
        let controller = makeController()
        defer { controller.leave() }
        controller.watch("a")
        await clock.settle()
        try #require(server.starts.count == 2)
        #expect(server.starts[0].body.clientCapabilities.direct != nil)
        #expect(server.starts[1].body.clientCapabilities.direct == nil)
        #expect(server.starts[0].body.attemptID != server.starts[1].body.attemptID)
    }
}

extension LiveSessionControllerTests {
    private func startingController() async -> LiveSessionController {
        server.canWait = true
        server.onStart = [{ var session = $0; session.state = "starting"; return session }, { $0 }]
        let controller = makeController()
        controller.watch("a")
        await clock.settle()
        return controller
    }

    @Test func waitsImmediatelyAndKeepsTheStartingSessionAlive() async {
        let controller = await startingController()
        defer { controller.leave() }
        #expect(server.reads == [true])
        await clock.advance(15)
        #expect(server.reads == [true, true])
        #expect(server.beats.map(\.id) == ["s1"])
        server.sessions["s1"]?.state = "ready"
        await clock.advance(5)
        #expect(playing(controller) == "s1")
        #expect(server.reads.count == 2)
    }

    @Test(arguments: [422, 503])
    func rejectedWaitFallsBackImmediatelyThenPolls(_ status: Int) async {
        server.waitFailure = Self.refusal(status, status == 422 ? "validation_failed" : "dependency_unavailable")
        let controller = await startingController()
        defer { controller.leave() }
        #expect(server.reads == [true, false])
        server.sessions["s1"]?.state = "ready"
        await clock.advance(1)
        #expect(server.reads == [true, false, false])
        #expect(playing(controller) == "s1")
    }

    @Test(arguments: [true, false])
    func changingOrLeavingCancelsTheHeldRead(_ switching: Bool) async {
        let controller = await startingController()
        defer { controller.leave() }
        if switching { controller.watch("b") } else { controller.leave() }
        await clock.advance(11)
        #expect(server.cancelled == ["s1"])
        #expect(server.reads == [true])
        #expect(playing(controller) == (switching ? "s2" : nil))
    }

    @Test func endDuringWaitReadsTheReasonWithoutWaiting() async {
        let controller = await startingController()
        defer { controller.leave() }
        server.end("s1", "stopped_by_admin")
        controller.sessionEnded(.init(sessionID: "s1", reason: "stopped_by_admin"))
        await clock.settle()
        #expect(server.cancelled == ["s1"])
        #expect(server.reads == [true, false])
        #expect(controller.state == .refused(channelID: "a", refusal: .stoppedByAdministrator, backTo: nil))
    }
}
