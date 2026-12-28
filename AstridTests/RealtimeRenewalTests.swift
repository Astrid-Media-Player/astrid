//
//  RealtimeRenewalTests.swift
//  AstridTests
//
//  Silo ends every events socket after five minutes. A replacement opened
//  shortly before must leave no gap, so nothing is read again for it.
//  `ScanRealtimeStub` lives in LibraryAdminRealtimeTests.swift.
//

import Foundation
import os
import Testing

@testable import Astrid

/// Lets `renewals` renewals start at once and holds the rest. The overlap
/// lasts until `finishOverlap()` when `holdsOverlap` is set.
private final class RenewalClock: Sendable {
    private struct State {
        var renewals: Int
        var holdsOverlap: Bool
        var waits: [Duration] = []
    }

    private let state: OSAllocatedUnfairLock<State>

    init(renewals: Int, holdsOverlap: Bool = false) {
        state = OSAllocatedUnfairLock(initialState: State(renewals: renewals, holdsOverlap: holdsOverlap))
    }

    var waits: [Duration] { state.withLock { $0.waits } }

    func allowRenewal() { state.withLock { $0.renewals += 1 } }

    func finishOverlap() { state.withLock { $0.holdsOverlap = false } }

    func sleep(_ duration: Duration) async throws {
        state.withLock { $0.waits.append(duration) }
        while duration > .seconds(60), !takeRenewal() {
            try await Task.sleep(for: .milliseconds(1))
        }
        while duration == RealtimeEventsModel.renewalOverlap, state.withLock({ $0.holdsOverlap }) {
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    private func takeRenewal() -> Bool {
        state.withLock { state in
            guard state.renewals > 0 else { return false }
            state.renewals -= 1
            return true
        }
    }
}

@MainActor
struct RealtimeRenewalTests {
    private func makeModel(_ realtime: ScanRealtimeStub, _ clock: RenewalClock) -> RealtimeEventsModel {
        realtime.setLifetime(.seconds(300))
        let scope = ProfileScope(
            baseURL: URL(string: "http://10.10.0.2:8090")!, accessToken: "tok", profileID: "p", profileToken: nil)
        let model = RealtimeEventsModel(scope: { scope }, sleep: { try await clock.sleep($0) })
        model.client = realtime
        return model
    }

    @Test
    func aConnectionIsReplacedBeforeItsLifetimeEndsWithoutReportingAGap() async {
        let realtime = ScanRealtimeStub()
        let clock = RenewalClock(renewals: 1)
        let model = makeModel(realtime, clock)
        defer { model.reset() }
        var missed: [Bool] = []
        var renewed = 0
        model.onConnected = { missed.append($0) }
        model.onRenewed = { renewed += 1 }

        model.start()
        await waitUntilAsync { renewed == 1 }

        #expect(clock.waits.prefix(2) == [.seconds(270), .seconds(2)])
        #expect(await realtime.opens == 2)
        #expect(realtime.closes == 1)
        #expect(missed == [false])
        #expect(model.isConnected)
    }

    @Test
    func eventsOnBothSocketsArriveOldSocketFirst() async {
        let realtime = ScanRealtimeStub()
        let clock = RenewalClock(renewals: 1, holdsOverlap: true)
        let model = makeModel(realtime, clock)
        defer { model.reset() }
        var received: [String?] = []
        var renewed = 0
        model.onUserStateChanged = { received.append($0.contentID) }
        model.onRenewed = { renewed += 1 }

        model.start()
        await waitUntilAsync { clock.waits.count == 2 }
        realtime.send(.userStateChanged(UserStateChangedEvent(profileID: "p", contentID: "new", change: "watched")), toSession: 1)
        realtime.send(.userStateChanged(UserStateChangedEvent(profileID: "p", contentID: "late", change: "watched")), toSession: 0)
        await waitUntilAsync { received.count == 1 }
        #expect(received == ["late"])

        clock.finishOverlap()
        await waitUntilAsync { received.count == 2 }
        #expect(received == ["late", "new"])
        #expect(renewed == 1)
    }

    @Test
    func aSocketThatEndsDuringTheOverlapReportsAGap() async {
        let realtime = ScanRealtimeStub()
        let clock = RenewalClock(renewals: 1, holdsOverlap: true)
        let model = makeModel(realtime, clock)
        defer { model.reset() }
        var missed: [Bool] = []
        model.onConnected = { missed.append($0) }

        model.start()
        await waitUntilAsync { clock.waits.count == 2 }
        realtime.send(.ended(.retryable), toSession: 0)
        clock.finishOverlap()
        await waitUntilAsync { missed.count == 2 }

        #expect(missed == [false, true])
        #expect(await realtime.opens == 2)
    }

    @Test
    func aFailedRenewalKeepsTheOldSocketAndReconnectsWhenItEnds() async {
        let realtime = ScanRealtimeStub()
        let clock = RenewalClock(renewals: 0)
        let model = makeModel(realtime, clock)
        defer { model.reset() }
        var missed: [Bool] = []
        var received = 0
        model.onConnected = { missed.append($0) }
        model.onUserStateChanged = { _ in received += 1 }

        model.start()
        await waitUntilAsync { missed.count == 1 }
        // Opened but never confirmed, as behind a proxy that refuses sockets.
        realtime.setSubscribes(false)
        clock.allowRenewal()
        await waitUntilAsync { await realtime.opens == 2 }
        await realtime.end(.retryable)
        await waitUntilAsync { realtime.closes == 1 }
        realtime.send(.userStateChanged(UserStateChangedEvent(profileID: "p", contentID: "a", change: "watched")), toSession: 0)
        await waitUntilAsync { received == 1 }
        #expect(model.isConnected)

        realtime.setSubscribes(true)
        realtime.finish(session: 0, .reconnectNow)
        await waitUntilAsync { missed.count == 2 }
        #expect(missed == [false, true])
    }

    /// Silo can drop events for a slow connection without saying so.
    @Test
    func everySixthRenewalReadsEverythingAgain() async {
        let realtime = ScanRealtimeStub()
        let clock = RenewalClock(renewals: 7)
        let model = makeModel(realtime, clock)
        defer { model.reset() }
        var log: [String] = []
        model.onConnected = { log.append($0 ? "missed" : "first") }
        model.onRenewed = { log.append("renewed") }

        model.start()
        await waitUntilAsync { log.count == 8 }

        #expect(log == ["first"] + Array(repeating: "renewed", count: 5) + ["missed", "renewed"])
    }

    @Test
    func resettingDuringTheOverlapClosesBothSockets() async {
        let realtime = ScanRealtimeStub()
        let clock = RenewalClock(renewals: 1, holdsOverlap: true)
        let model = makeModel(realtime, clock)

        model.start()
        await waitUntilAsync { clock.waits.count == 2 }
        model.reset()
        await waitUntilAsync { realtime.closes >= 2 }

        #expect(realtime.closes == 2)
        #expect(!model.isConnected)
    }
}
