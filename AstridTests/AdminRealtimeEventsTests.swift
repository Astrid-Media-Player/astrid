//
//  AdminRealtimeEventsTests.swift
//  AstridTests
//
//  Silo's admin `sessions` and `jobs` channels as cues to read again
//  (`docs/realtime-api.md`).
//

@testable import Astrid
import Foundation
import os
import Testing

@MainActor
struct AdminRealtimeEventsTests {
    private func frame(_ json: String) -> ScanRealtimeFrame { ScanRealtimeFrame.parse(Data(json.utf8)) }

    /// Channels that are live, and a clock that only counts.
    private func liveEvents() -> AdminRealtimeEvents {
        let events = AdminRealtimeEvents(sleep: { _ in try await Task.sleep(for: .milliseconds(1)) })
        events.isConnected = { true }
        events.connectionDidStart()
        events.apply(.sessionsSubscribed)
        events.apply(.jobsSubscribed)
        return events
    }

    /// How many seconds a job is waited on. `onSecond` runs as each one starts.
    private func secondsWaited(
        _ events: AdminRealtimeEvents, delay: Duration = .seconds(5), onSecond: @escaping @MainActor (Int) -> Void = { _ in }
    ) async throws -> Int {
        let ticks = OSAllocatedUnfairLock(initialState: 0)
        try await AdminRealtimeEvents.wait(for: "job-1", delay: delay, events: events) { duration in
            let tick = ticks.withLock { ticks in
                ticks += Int(duration.components.seconds)
                return ticks
            }
            await onSecond(tick)
        }
        return ticks.withLock { $0 }
    }

    @Test
    func framesOnTheAdminChannelsAreCues() {
        #expect(frame(#"{"type":"snapshot","channel":"sessions","data":null}"#) == .adminChanged(.sessionsSubscribed))
        #expect(frame(#"{"type":"snapshot","channel":"jobs","data":[]}"#) == .adminChanged(.jobsSubscribed))
        #expect(frame(#"{"type":"event","channel":"sessions","event":"sessions.replaced","data":null}"#)
            == .adminChanged(.sessionsChanged))
        #expect(frame(#"{"type":"event","channel":"jobs","event":"job.progress","data":{"id":"j","status":"running"}}"#)
            == .adminChanged(.jobChanged(id: "j", isProgress: true)))
        #expect(frame(#"{"type":"event","channel":"jobs","event":"job.completed","data":{"id":"j"}}"#)
            == .adminChanged(.jobChanged(id: "j", isProgress: false)))
        #expect(frame(#"{"type":"event","channel":"jobs","event":"job.completed","data":null}"#) == .ignore)
    }

    @Test
    func eventsAreLiveOnlyOnceBothChannelsOpenedOnThisConnection() {
        let events = AdminRealtimeEvents()
        var connected = true
        events.isConnected = { connected }
        events.apply(.sessionsSubscribed)
        #expect(!events.isLive)
        events.apply(.jobsSubscribed)
        #expect(events.isLive)
        connected = false
        #expect(!events.isLive)
        connected = true
        events.connectionDidStart()
        #expect(!events.isLive)
        events.reset()
    }

    @Test
    func aBurstOfChangesIsAnnouncedOnce() async {
        let events = AdminRealtimeEvents(sleep: { _ in try await Task.sleep(for: .milliseconds(20)) })
        var announced = 0
        events.onActivityChanged = { announced += 1 }
        for _ in 0 ..< 5 { events.apply(.sessionsChanged) }
        await waitUntilAsync { announced == 1 }
        try? await Task.sleep(for: .milliseconds(60))
        #expect(announced == 1)
        events.apply(.jobChanged(id: "a", isProgress: false))
        await waitUntilAsync { announced == 2 }
        #expect(announced == 2)
    }

    @Test
    func anEndedJobDoesNotWaitForASlowerProgressAnnouncement() async {
        let waits = OSAllocatedUnfairLock(initialState: [Duration]())
        let events = AdminRealtimeEvents(sleep: { duration in
            waits.withLock { $0.append(duration) }
            try await Task.sleep(for: duration == AdminRealtimeEvents.progressDelay ? .seconds(60) : .milliseconds(1))
        })
        var announced = 0
        events.onActivityChanged = { announced += 1 }
        events.apply(.jobChanged(id: "a", isProgress: true))
        await waitUntilAsync { waits.withLock { $0.count } == 1 }
        events.apply(.jobChanged(id: "a", isProgress: false))
        await waitUntilAsync { announced == 1 }
        #expect(announced == 1)
        #expect(waits.withLock { $0 } == [AdminRealtimeEvents.progressDelay, AdminRealtimeEvents.activityDelay])
    }

    @Test
    func withoutEventsAJobIsReadAtTheServersInterval() async throws {
        #expect(try await secondsWaited(AdminRealtimeEvents()) == 5)
    }

    @Test
    func aQuietJobIsReadOnceAMinute() async throws {
        #expect(try await secondsWaited(liveEvents()) == 60)
    }

    @Test
    func anEndedJobIsReadAtOnceAndARunningOneNoSoonerThanAsked() async throws {
        let events = liveEvents()
        let ended = try await secondsWaited(events) {
            if $0 == 2 { events.apply(.jobChanged(id: "job-1", isProgress: false)) }
        }
        #expect(ended == 2)
        let progressed = try await secondsWaited(events) {
            if $0 == 1 { events.apply(.jobChanged(id: "job-1", isProgress: true)) }
        }
        #expect(progressed == 5)
        let other = try await secondsWaited(events) {
            if $0 == 1 { events.apply(.jobChanged(id: "job-2", isProgress: false)) }
        }
        #expect(other == 60)
    }

    /// It can end before the first wait begins.
    @Test
    func anEventBeforeTheWaitIsNotLost() async throws {
        let events = liveEvents()
        events.apply(.jobChanged(id: "job-1", isProgress: false))
        events.apply(.jobChanged(id: "job-1", isProgress: true))
        #expect(try await secondsWaited(events) == 1)
    }

    @Test
    func aReconnectReadsTheJobAgain() async throws {
        let events = liveEvents()
        #expect(try await secondsWaited(events) { if $0 == 7 { events.connectionDidStart() } } == 7)
    }
}
