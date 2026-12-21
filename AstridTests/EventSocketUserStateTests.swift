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

/// The `user_state` channel of Silo's events socket: `user_state.changed`
/// frames (including the documented `playback_stopped` flag on a finalized
/// playback stop) and the realtime model forwarding them to the session.
/// `ScanRealtimeStub` and `waitUntilAsync` live in `LibraryAdminRealtimeTests.swift`.
@MainActor
struct EventSocketUserStateTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let fastSleep: @Sendable (Duration) async throws -> Void = { _ in try await Task.sleep(for: .milliseconds(2)) }

    @Test
    func userStateChangedFramesParseWithPlaybackStopFlag() throws {
        // docs/realtime-api.md "Playback stop events": a finalized playback
        // stop publishes `user_state.changed` with `playback_stopped: true`.
        let stopped = Data((#"{"type":"event","channel":"user_state","event":"user_state.changed","event_id":"u1","# +
            #""timestamp":"2026-11-19T23:42:54Z","data":{"profile_id":"profile-1","content_id":"episode-1","# +
            #""series_id":"series-1","change":"progress","playback_stopped":true}}"#).utf8)
        #expect(ScanRealtimeFrame.parse(stopped) == .userStateChanged(UserStateChangedEvent(
            profileID: "profile-1", contentID: "episode-1", seriesID: "series-1",
            change: "progress", playbackStopped: true
        )))

        // An ordinary progress write omits `playback_stopped`.
        let heartbeat = Data((#"{"type":"event","channel":"user_state","event":"user_state.changed","event_id":"u2","# +
            #""timestamp":"2026-11-19T23:42:55Z","data":{"profile_id":"profile-1","content_id":"movie:heat","# +
            #""change":"progress"}}"#).utf8)
        let parsed = try #require(ScanRealtimeFrame.parse(heartbeat))
        guard case .userStateChanged(let change) = parsed else {
            Issue.record("expected a user_state change")
            return
        }
        #expect(change.profileID == "profile-1")
        #expect(change.contentID == "movie:heat")
        #expect(change.seriesID == nil)
        #expect(change.playbackStopped == false)

        // A favorite change carries its flag and is not a playback stop.
        let favorite = Data((#"{"type":"event","channel":"user_state","event":"user_state.changed","event_id":"u3","# +
            #""timestamp":"2026-11-19T23:42:56Z","data":{"profile_id":"profile-1","content_id":"movie:heat","# +
            #""change":"favorite","is_favorite":true}}"#).utf8)
        #expect(ScanRealtimeFrame.parse(favorite) == .userStateChanged(UserStateChangedEvent(
            profileID: "profile-1", contentID: "movie:heat", change: "favorite", isFavorite: true
        )))
    }

    @Test
    func aPlaybackStopUserStateEventIsForwardedToTheSession() async {
        let realtime = ScanRealtimeStub()
        let scope = ProfileScope(baseURL: base, accessToken: "tok", profileID: "p-parent", profileToken: nil)
        let model = RealtimeEventsModel(scope: { scope }, sleep: fastSleep)
        model.client = realtime
        defer { model.reset() }
        var received: [UserStateChangedEvent] = []
        model.onUserStateChanged = { received.append($0) }

        model.start()
        await waitForCondition { await realtime.opens == 1 }

        // Another client's stop: Silo publishes `user_state.changed` with
        // `playback_stopped: true` on the acting profile's `user_state` channel.
        let stopped = UserStateChangedEvent(
            profileID: "p-parent", contentID: "episode:severance-s01e02",
            seriesID: "series:severance", change: "progress", playbackStopped: true)
        await realtime.send(.userStateChanged(stopped))
        await waitForCondition { received.count == 1 }

        #expect(received == [stopped])
        #expect(received.first?.playbackStopped == true)
    }
}

/// Waits until `condition` holds, polling every 5 ms (bounded).
@MainActor
private func waitForCondition(
    timeout: Duration = .seconds(3), _ condition: @MainActor () async -> Bool
) async {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
}
