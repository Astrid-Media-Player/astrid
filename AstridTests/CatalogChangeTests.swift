//
//  CatalogChangeTests.swift
//  AstridTests
//
//  The `catalog` channel's events reduced to what they put out of date, and
//  the folding of event bursts into spaced refreshes.
//

import Foundation
import os
import Testing

@testable import Astrid

/// Payloads as `docs/realtime-api.md` ("Catalog item changes") documents them
/// and as a Silo server at 189807c sent them during a scan.
struct CatalogChangeWireTests {
    private func frame(_ event: String, _ data: String) -> ScanRealtimeFrame {
        ScanRealtimeFrame.parse(Data(
            #"{"type":"event","channel":"catalog","event":"\#(event)","event_id":"01J","data":\#(data)}"#.utf8
        ))
    }

    /// All a regular viewer hears about a scan's added and removed titles.
    @Test(arguments: ["catalog.library.changed", "library.changed"])
    func aLibraryEventNamesItsLibraryAndNoItem(event: String) {
        let parsed = frame(event, """
        {"library_id":"1","matched_files":1,"missing":1,"new":1,"reason":"scan","retried_items":0,"updated":0}
        """)
        #expect(parsed == .catalogChanged(CatalogChange(libraryID: "1", itemID: nil)))
    }

    @Test
    func theRemainingScopeEventsAreRead() {
        #expect(frame("library.item_added", #"{"library_id":"1","new":1}"#)
            == .catalogChanged(CatalogChange(libraryID: "1", itemID: nil)))
        #expect(frame("metadata.updated", #"{"content_id":"movie-tmdb-949","library_id":"1"}"#)
            == .catalogChanged(CatalogChange(libraryID: "1", itemID: "movie-tmdb-949")))
        // An older node sends the library as a number.
        #expect(frame("library.changed", #"{"library_id":3}"#)
            == .catalogChanged(CatalogChange(libraryID: "3", itemID: nil)))
    }

    @Test
    func anUnreadableScopeStillMeansTheCatalogChanged() {
        #expect(frame("catalog.library.changed", "null") == .catalogChanged(.everything))
        #expect(frame("catalog.library.changed", #"{"library_id":""}"#) == .catalogChanged(.everything))
    }

    @Test
    func anUnknownCatalogEventIsIgnored() {
        #expect(frame("catalog.something.else", #"{"library_id":"1"}"#) == .ignore)
    }

    @Test
    func mergingWidensAndNeverNarrows() {
        let films = CatalogChange(libraryID: "1", itemID: "a")
        let shows = CatalogChange(libraryID: "2", itemID: nil)
        let both = films.union(shows)
        #expect(both.libraryIDs == ["1", "2"])
        #expect(both.itemIDs == ["a"])
        #expect(both.hasUnnamedItems)
        #expect(both.affects(libraryID: "1") && !both.affects(libraryID: "3"))
        // A page across libraries shows every change.
        #expect(both.affects(libraryID: nil))

        // An artwork edit names no library, so any library may show it.
        let unscoped = both.union(CatalogChange(libraryID: nil, itemID: "b"))
        #expect(unscoped.libraryIDs == nil)
        #expect(unscoped.affects(libraryID: "3"))
        #expect(unscoped.union(films).libraryIDs == nil)
    }

    @Test
    func closeCodesSayHowToReconnect() {
        #expect(ScanRealtimeEnd(closeCode: 4001) == .reconnectNow)
        #expect(ScanRealtimeEnd(closeCode: 4002) == .credentialInvalid)
        #expect(ScanRealtimeEnd(closeCode: 4003) == .reconnectNow)
        #expect(ScanRealtimeEnd(closeCode: 4004) == .retryable)
        #expect(ScanRealtimeEnd(closeCode: 0) == .retryable)
    }
}

/// A clock that stands still until a test lets the next wait finish.
final class StepClock: Sendable {
    private struct State {
        var waits: [Duration] = []
        var released = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Every wait asked for so far, in order.
    var waits: [Duration] { state.withLock { $0.waits } }

    func sleep(_ duration: Duration) async throws {
        let turn = state.withLock { state in
            state.waits.append(duration)
            return state.waits.count
        }
        while state.withLock({ $0.released < turn }) {
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Finishes the wait in progress and returns once the next one started.
    func step() async {
        let next = state.withLock { state in
            state.released = state.waits.count
            return state.waits.count + 1
        }
        await waitUntilAsync(timeout: .milliseconds(500)) { self.waits.count >= next }
    }
}

@MainActor
struct CatalogChangeCoalescerTests {
    private final class Deliveries {
        var all: [(change: CatalogChange, pass: CatalogChangeCoalescer.Pass)] = []
    }

    private let clock = StepClock()
    private let deliveries = Deliveries()
    private let coalescer: CatalogChangeCoalescer

    init() {
        let clock = clock
        let deliveries = deliveries
        coalescer = CatalogChangeCoalescer(
            sleep: { try await clock.sleep($0) },
            deliver: { deliveries.all.append(($0, $1)) }
        )
    }

    @Test
    func aBurstBecomesOneDeliveryPerWindow() async {
        defer { coalescer.reset() }
        for index in 0..<300 { coalescer.note(CatalogChange(libraryID: "1", itemID: "m\(index)")) }
        await waitUntilAsync { clock.waits.count == 1 }
        #expect(deliveries.all.isEmpty)

        await clock.step()
        #expect(deliveries.all.count == 1)
        #expect(deliveries.all[0].change.itemIDs.count == 300)

        // Events inside the window wait for its end, together.
        coalescer.note(CatalogChange(libraryID: "2", itemID: "x"))
        coalescer.note(CatalogChange(libraryID: "3", itemID: "y"))
        #expect(deliveries.all.count == 1)
        await clock.step()
        #expect(deliveries.all.count == 2)
        #expect(deliveries.all[1].change.libraryIDs == ["2", "3"])
    }

    @Test
    func theWindowWidensWhileEventsKeepComing() async {
        defer { coalescer.reset() }
        for _ in 0..<4 {
            coalescer.note(CatalogChange(libraryID: "1", itemID: "m"))
            await waitUntilAsync { !clock.waits.isEmpty }
            await clock.step()
        }
        #expect(clock.waits.prefix(5) == [
            CatalogChangeCoalescer.leadDelay, CatalogChangeCoalescer.window, CatalogChangeCoalescer.window,
            CatalogChangeCoalescer.sustainedWindow, CatalogChangeCoalescer.sustainedWindow
        ])
    }

    /// Silo may answer the first read from rows it cached before the scan.
    @Test
    func theWholeBurstIsDeliveredAgainOnceEventsStop() async {
        defer { coalescer.reset() }
        coalescer.note(CatalogChange(libraryID: "1", itemID: nil))
        await waitUntilAsync { clock.waits.count == 1 }
        await clock.step()
        coalescer.note(CatalogChange(libraryID: "2", itemID: nil))
        for _ in 0..<5 { await clock.step() }

        #expect(deliveries.all.map(\.pass) == [.changed, .changed, .settled, .settled, .settled])
        #expect(deliveries.all.last?.change.libraryIDs == ["1", "2"])
        // Nothing repeats after that.
        #expect(clock.waits.suffix(3) == CatalogChangeCoalescer.settleDelays[...])
        #expect(clock.waits.count == 6)
    }

    /// The sidebar spins beside a library only while its events keep coming.
    @Test
    func activityFollowsTheLibrariesStillChanging() async {
        var reports: [Set<String>] = []
        let clock = clock
        let coalescer = CatalogChangeCoalescer(
            sleep: { try await clock.sleep($0) }, deliver: { _, _ in }, report: { reports.append($0) })
        defer { coalescer.reset() }
        coalescer.note(CatalogChange(libraryID: "1", itemID: "a"))
        // Naming no library says nothing about which one is busy.
        coalescer.note(.everything)
        await waitUntilAsync { clock.waits.count == 1 }
        #expect(reports.isEmpty)
        await clock.step()
        #expect(reports == [["1"]])

        coalescer.note(CatalogChange(libraryID: "2", itemID: "b"))
        await clock.step()
        #expect(reports == [["1"], ["2"]])
        await clock.step()
        #expect(reports == [["1"], ["2"], []])

        // The settled passes are Astrid catching up, not the server changing.
        for _ in CatalogChangeCoalescer.settleDelays { await clock.step() }
        #expect(reports.count == 3)
    }

    @Test
    func aReconnectAloneShowsNoActivity() async {
        var reports: [Set<String>] = []
        let clock = clock
        let coalescer = CatalogChangeCoalescer(
            sleep: { try await clock.sleep($0) }, deliver: { _, _ in }, report: { reports.append($0) })
        coalescer.note(.everything)
        await waitUntilAsync { clock.waits.count == 1 }
        await clock.step()
        await clock.step()
        coalescer.reset()
        #expect(reports.isEmpty)
    }

    @Test
    func resetDropsWhatWasQueued() async {
        coalescer.note(.everything)
        await waitUntilAsync { clock.waits.count == 1 }
        coalescer.reset()
        await clock.step()
        #expect(deliveries.all.isEmpty)

        coalescer.note(CatalogChange(libraryID: "9", itemID: nil))
        await waitUntilAsync { clock.waits.count >= 2 }
        await clock.step()
        #expect(deliveries.all.map(\.change) == [CatalogChange(libraryID: "9", itemID: nil)])
        coalescer.reset()
    }
}
