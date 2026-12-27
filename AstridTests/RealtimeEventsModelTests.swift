//
//  RealtimeEventsModelTests.swift
//  AstridTests
//
//  The session's events connection: what it forwards, when it says events were
//  missed, and how it reconnects. `ScanRealtimeStub` lives in
//  LibraryAdminRealtimeTests.swift.
//

import Foundation
import os
import Testing

@testable import Astrid

@MainActor
struct RealtimeEventsModelTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let fastSleep: @Sendable (Duration) async throws -> Void = { _ in try await Task.sleep(for: .milliseconds(2)) }

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "tok", profileID: "p-parent", profileToken: nil)
    }

    /// A session realtime model with a scripted events stream.
    private func makeModel(_ realtime: ScanRealtimeStub) -> RealtimeEventsModel {
        let model = RealtimeEventsModel(scope: { self.scope() }, sleep: fastSleep)
        model.client = realtime
        return model
    }

    @Test
    func theEventsConnectionOpensWithoutAnyAstridActionAndSignalsConnected() async {
        let realtime = ScanRealtimeStub()
        let model = makeModel(realtime)
        defer { model.reset() }
        var connected = 0
        model.onConnected = { _ in connected += 1 }

        model.start()
        await waitUntilAsync { await realtime.opens == 1 }
        await waitUntilAsync { connected == 1 }

        // The connection opens on its own (no scan/refresh was invoked) and
        // reports the connect so the listings can be reconciled.
        #expect(await realtime.opens == 1)
        #expect(connected == 1)
        #expect(model.isConnected)
    }

    @Test
    func startingTwiceDoesNotOpenASecondConnection() async {
        let realtime = ScanRealtimeStub()
        let model = makeModel(realtime)
        defer { model.reset() }

        model.start()
        await waitUntilAsync { await realtime.opens == 1 }
        model.start()
        try? await Task.sleep(for: .milliseconds(30))

        #expect(await realtime.opens == 1)
    }

    @Test
    func aCatalogItemChangedEventIsForwardedIndependentlyOfAnyScan() async {
        let realtime = ScanRealtimeStub()
        let model = makeModel(realtime)
        defer { model.reset() }
        var received: [CatalogItemChangedEvent] = []
        model.onCatalogItemChanged = { received.append($0) }

        model.start()
        await waitUntilAsync { await realtime.opens == 1 }

        // A scan started outside Astrid (scheduler, API, script) produces the
        // same per-item catalog events; no admin action is involved here.
        let updated = CatalogItemChangedEvent(contentID: "series:new-show", change: "metadata_updated", libraryID: "3")
        let added = CatalogItemChangedEvent(contentID: "movie:new-2026", change: "added", libraryID: "3")
        await realtime.send(.catalogItemChanged(updated))
        await realtime.send(.catalogItemChanged(added))
        await waitUntilAsync { received.count == 2 }

        #expect(received == [updated, added])
    }

    @Test
    func scanSnapshotAndEventsAreForwardedForTheLibraryManagementModel() async {
        let realtime = ScanRealtimeStub()
        let model = makeModel(realtime)
        defer { model.reset() }
        var snapshots: [[ScanRunEvent]] = []
        var events: [ScanRunEvent] = []
        model.onScanSnapshot = { snapshots.append($0) }
        model.onScanEvent = { events.append($0) }

        model.start()
        await waitUntilAsync { await realtime.opens == 1 }

        let running = ScanRunEvent(id: "s1", libraryID: "2", status: "running")
        let completed = ScanRunEvent(id: "s1", libraryID: "2", status: "completed")
        await realtime.send(.snapshot([running]))
        await realtime.send(.event(completed))
        await waitUntilAsync { snapshots.count == 1 && events.count == 1 }

        #expect(snapshots == [[running]])
        #expect(events == [completed])
    }

    @Test
    func aDroppedSocketReconnectsAndSignalsConnectedAgain() async {
        let realtime = ScanRealtimeStub()
        let model = makeModel(realtime)
        defer { model.reset() }
        var connected = 0
        model.onConnected = { _ in connected += 1 }

        model.start()
        await waitUntilAsync { await realtime.opens == 1 && connected == 1 }

        await realtime.end(.retryable)
        await waitUntilAsync { await realtime.opens >= 2 && connected >= 2 }

        #expect(await realtime.opens >= 2)
        // The reconnect signals again so the listings re-read state missed
        // while disconnected.
        #expect(connected >= 2)
    }

    @Test
    func aRefusedOrUnsupportedEventsServiceStopsRetrying() async {
        let realtime = ScanRealtimeStub()
        await realtime.setOpenFailures([problem(403)])
        let model = makeModel(realtime)
        defer { model.reset() }

        model.start()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(await realtime.opens == 1)

        // A final end (e.g. the server refused the channels) also stops.
        let second = ScanRealtimeStub()
        let model2 = makeModel(second)
        defer { model2.reset() }
        model2.start()
        await waitUntilAsync { await second.opens == 1 }
        await second.end(.final)
        try? await Task.sleep(for: .milliseconds(60))
        #expect(await second.opens == 1)
    }

    /// The first connection opens alongside the first page reads, so nothing
    /// can have been missed; every later one may follow a gap.
    @Test
    func onlyAReconnectReportsMissedEvents() async {
        let realtime = ScanRealtimeStub()
        let model = makeModel(realtime)
        defer { model.reset() }
        var missed: [Bool] = []
        model.onConnected = { missed.append($0) }

        model.start()
        await waitUntilAsync { missed.count == 1 }
        await realtime.end(.reconnectNow)
        await waitUntilAsync { missed.count == 2 }

        #expect(missed == [false, true])
    }

    @Test
    func aFirstConnectionThatHadToRetryReportsMissedEvents() async {
        let realtime = ScanRealtimeStub()
        await realtime.setOpenFailures([problem(503)])
        let model = makeModel(realtime)
        defer { model.reset() }
        var missed: [Bool] = []
        model.onConnected = { missed.append($0) }

        model.start()
        await waitUntilAsync { missed.count == 1 }
        #expect(missed == [true])
    }

    /// A proxy may issue tickets and still refuse sockets. Such a connection is
    /// not live, must not trigger refreshes, and is retried ever more slowly.
    @Test
    func aSocketThatNeverSubscribesBacksOffWithoutReportingAConnection() async {
        let realtime = ScanRealtimeStub()
        realtime.setSubscribes(false)
        let waits = OSAllocatedUnfairLock(initialState: [Duration]())
        let model = RealtimeEventsModel(scope: { self.scope() }, sleep: { duration in
            waits.withLock { $0.append(duration) }
            try await Task.sleep(for: .milliseconds(1))
        })
        model.client = realtime
        defer { model.reset() }
        var connected = 0
        model.onConnected = { _ in connected += 1 }

        model.start()
        for attempt in 1...6 {
            await waitUntilAsync { await realtime.opens == attempt }
            await realtime.end(.retryable)
        }
        await waitUntilAsync { waits.withLock { $0.count } >= 6 }

        #expect(connected == 0)
        #expect(!model.isConnected)
        let steps: [Double] = [1, 2, 4, 8, 16, 30]
        for (wait, step) in zip(waits.withLock { $0 }, steps) {
            #expect(wait >= .seconds(step / 2) && wait <= .seconds(step))
        }
    }

    /// Silo ends a connection on purpose every five minutes and whenever the
    /// account's access changes; neither is a fault to back off from. One that
    /// keeps happening is.
    @Test
    func anIntendedCloseReconnectsAtOnceButNotInALoop() async {
        let realtime = ScanRealtimeStub()
        let waits = OSAllocatedUnfairLock(initialState: 0)
        let model = RealtimeEventsModel(scope: { self.scope() }, sleep: { _ in
            waits.withLock { $0 += 1 }
            try await Task.sleep(for: .milliseconds(1))
        })
        model.client = realtime
        defer { model.reset() }

        model.start()
        await waitUntilAsync { model.isConnected }
        await realtime.end(.reconnectNow)
        await waitUntilAsync { await realtime.opens == 2 }
        #expect(waits.withLock { $0 } == 0)
        await waitUntilAsync { model.isConnected }
        await realtime.end(.reconnectNow)
        await waitUntilAsync { await realtime.opens == 3 }
        #expect(waits.withLock { $0 } == 1)
    }

    /// The access token may only have failed to refresh for the moment.
    @Test
    func aRejectedTokenIsTriedAgainLater() async {
        let realtime = ScanRealtimeStub()
        await realtime.setOpenFailures([problem(401)])
        let model = makeModel(realtime)
        defer { model.reset() }

        model.start()
        await waitUntilAsync { model.isConnected }

        #expect(await realtime.opens == 2)
        #expect(!model.isUnavailable)
    }

    /// The PIN changed: the session proves the new one, then events carry on.
    @Test
    func aLockedProfileDoesNotEndTheEventsConnection() async {
        let realtime = ScanRealtimeStub()
        await realtime.setOpenFailures([SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/profile_verification_required",
            title: "Profile verification required", status: 403, detail: "", instance: ""))])
        let model = makeModel(realtime)
        defer { model.reset() }

        model.start()
        await waitUntilAsync { model.isConnected }

        #expect(!model.isUnavailable)
    }

    @Test(arguments: [403, 404, 501])
    func aServerWithoutEventsIsReportedOnce(status: Int) async {
        let realtime = ScanRealtimeStub()
        await realtime.setOpenFailures([problem(status)])
        let model = makeModel(realtime)
        defer { model.reset() }
        var reports = 0
        model.onUnavailable = { reports += 1 }

        model.start()
        await waitUntilAsync { reports == 1 }
        model.reconnect()
        model.start()
        try? await Task.sleep(for: .milliseconds(30))

        #expect(model.isUnavailable)
        #expect(reports == 1)
        #expect(await realtime.opens == 1)
    }

    @Test
    func reconnectingReplacesTheSocketInsteadOfAddingOne() async {
        let realtime = ScanRealtimeStub()
        let model = makeModel(realtime)
        defer { model.reset() }
        var missed: [Bool] = []
        model.onConnected = { missed.append($0) }
        model.start()
        await waitUntilAsync { missed.count == 1 }

        model.reconnect()
        await waitUntilAsync { missed.count == 2 && realtime.closes == 1 }

        #expect(await realtime.opens == 2)
        #expect(realtime.closes == 1)
        #expect(missed == [false, true])
        #expect(model.isConnected)
    }

    @Test
    func resetStopsTheConnectionAndLetsTheNextStartOpenAFreshOne() async {
        let realtime = ScanRealtimeStub()
        let model = makeModel(realtime)

        model.start()
        await waitUntilAsync { await realtime.opens == 1 }
        model.reset()
        #expect(!model.isConnected)

        model.start()
        await waitUntilAsync { await realtime.opens == 2 }
        #expect(await realtime.opens == 2)
        model.reset()
    }
}
