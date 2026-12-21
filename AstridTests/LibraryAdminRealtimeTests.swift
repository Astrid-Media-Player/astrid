//
//  LibraryAdminRealtimeTests.swift
//  AstridTests
//
//  The realtime scans channel over the events socket: frame parsing, stream
//  subscription and the realtime model's reconnect and state behaviour.
//

import Foundation
import os
import Testing

@testable import Astrid

// MARK: - Bridge payload shape

struct LibraryAdminPayloadShapeTests {
    @Test
    func snapshotAndResultUseTheCamelCaseWireKeys() throws {
        let snapshot = LibraryAdminSnapshot(available: true, libraries: [
            .init(
                libraryID: "1",
                scan: .init(phase: "running", progress: nil, detail: nil, message: nil, isBusy: true),
                refresh: .init(phase: "succeeded", progress: 1, detail: "12 refreshed", message: nil, isBusy: false)
            )
        ])
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snapshot)) as? [String: Any]
        #expect(object?["schema"] as? String == "library.admin.v1")
        #expect(object?["available"] as? Bool == true)
        let libraries = object?["libraries"] as? [[String: Any]]
        #expect(libraries?.first?["libraryID"] as? String == "1")
        let refresh = libraries?.first?["refresh"] as? [String: Any]
        #expect(refresh?["phase"] as? String == "succeeded")
        #expect(refresh?["detail"] as? String == "12 refreshed")
        #expect(refresh?["isBusy"] as? Bool == false)

        let result = WebLibraryAdminResult(
            action: "refresh", libraryID: "1", outcome: .accepted, message: nil, jobID: "job-2"
        )
        let resultObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(result)) as? [String: Any]
        #expect(resultObject?["schema"] as? String == "library.admin.result.v1")
        #expect(resultObject?["action"] as? String == "refresh")
        #expect(resultObject?["libraryID"] as? String == "1")
        #expect(resultObject?["outcome"] as? String == "accepted")
        #expect(resultObject?["jobID"] as? String == "job-2")
    }
}

// MARK: - Realtime scans channel (events socket)

/// A scripted `scans` realtime stream: each `openScanStream` returns a fresh
/// session whose updates the test can push, and it records how many times the
/// model opened (so reconnect behaviour is observable).
final class ScanRealtimeStub: ScanRealtimeStreaming, @unchecked Sendable {
    private struct State: Sendable {
        var opens = 0
        var openFailures: [SiloAPIError] = []
        var continuations: [AsyncStream<ScanRealtimeUpdate>.Continuation] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var opens: Int {
        get async { state.withLock { $0.opens } }
    }

    func setOpenFailures(_ failures: [SiloAPIError]) async {
        state.withLock { $0.openFailures = failures }
    }

    func openScanStream(_ scope: ProfileScope) async throws -> ScanRealtimeSession {
        let failure = state.withLock { state -> SiloAPIError? in
            state.opens += 1
            guard state.openFailures.isEmpty else {
                return state.openFailures.removeFirst()
            }
            return nil
        }
        if let failure { throw failure }
        let (stream, continuation) = AsyncStream<ScanRealtimeUpdate>.makeStream()
        state.withLock { $0.continuations.append(continuation) }
        return ScanRealtimeSession(updates: stream, onClose: {})
    }

    /// Pushes one update into the most recently opened session.
    func send(_ update: ScanRealtimeUpdate) async {
        state.withLock { $0.continuations.last?.yield(update) }
    }

    /// Ends the most recently opened session's stream with `reason`.
    func end(_ reason: ScanRealtimeEnd) async {
        let continuation = state.withLock { $0.continuations.last }
        continuation?.yield(.ended(reason))
        continuation?.finish()
    }
}

struct ScanRealtimeWireTests {
    @Test
    func scanRunEventsDecodeTheNumericLibraryIDAndStatusHelpers() throws {
        let active = Data((#"{"id":"scan-1","library_id":7,"mode":"library","trigger":"manual","status":"running","# +
            #""started_at":"2026-01-02T03:04:05.678Z"}"#).utf8)
        let run = try JSONDecoder().decode(ScanRunEvent.self, from: active)
        #expect(run.libraryID == "7")
        #expect(run.isActive)
        #expect(!run.isTerminal)

        let completedData = Data(#"{"id":"scan-1","library_id":"7","status":"completed"}"#.utf8)
        let completed = try JSONDecoder().decode(ScanRunEvent.self, from: completedData)
        #expect(completed.libraryID == "7")
        #expect(completed.isCompleted && completed.isTerminal)

        let failedData = Data(#"{"id":"scan-2","library_id":7,"status":"failed","error_message":"root unavailable"}"#.utf8)
        let failed = try JSONDecoder().decode(ScanRunEvent.self, from: failedData)
        #expect(failed.isFailed && failed.isTerminal)
        #expect(failed.errorMessage == "root unavailable")
        let cancelledData = Data(#"{"id":"scan-3","library_id":7,"status":"cancelled"}"#.utf8)
        let cancelled = try JSONDecoder().decode(ScanRunEvent.self, from: cancelledData)
        #expect(cancelled.isCancelled && cancelled.isTerminal)
    }

    @Test
    func helloOffersTheScansChannelAndSubscribeFrameNamesIt() throws {
        let hello = Data((#"{"type":"hello","schema_version":2,"connection_id":"c1","available_channels":["catalog","scans"],"# +
            #""required_action":"subscribe"}"#).utf8)
        #expect(ScanRealtimeFrame.parse(hello) == .hello(availableChannels: ["catalog", "scans"]))
        let frame = ScanRealtimeFrame.subscribeFrame()
        let object = try #require(try JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any])
        #expect(object["type"] as? String == "subscribe")
        #expect(object["channels"] as? [String] == ["scans", "catalog", "user_state"])
    }

    @Test
    func subscribedRejectionAndScanFramesParse() {
        let rejected = Data((#"{"type":"subscribed","request_id":"req-1","channels":[],"rejected":[{"channel":"scans","# +
            #""code":"forbidden","message":"no"}]}"#).utf8)
        #expect(ScanRealtimeFrame.parse(rejected) == .subscribed(rejected: ["scans"]))

        let snapshot = Data((#"{"type":"snapshot","channel":"scans","timestamp":"2026-01-02T03:04:05.678Z","# +
            #""data":[{"id":"scan-1","library_id":2,"status":"running"}]}"#).utf8)
        #expect(ScanRealtimeFrame.parse(snapshot) == .snapshot([
            ScanRunEvent(id: "scan-1", libraryID: "2", mode: "", trigger: "", status: "running")
        ]))

        let event = Data((#"{"type":"event","channel":"scans","event":"scan.completed","event_id":"e1","# +
            #""timestamp":"2026-01-02T03:04:05.678Z","data":{"id":"scan-1","library_id":2,"status":"completed"}}"#).utf8)
        #expect(ScanRealtimeFrame.parse(event) == .event(
            ScanRunEvent(id: "scan-1", libraryID: "2", mode: "", trigger: "", status: "completed")
        ))

        // Another channel's snapshot or an unknown type is ignored.
        let otherChannel = Data(#"{"type":"snapshot","channel":"catalog","data":null}"#.utf8)
        #expect(ScanRealtimeFrame.parse(otherChannel) == .ignore)
        #expect(ScanRealtimeFrame.parse(Data(#"{"type":"access_changed"}"#.utf8)) == .accessChanged)
        #expect(ScanRealtimeFrame.parse(Data("not json".utf8)) == .ignore)
    }

    @Test
    func catalogItemChangedEventsParseForPerItemMetadataState() throws {
        // metadata_updated reaches every subscriber; it tells the frontend the
        // item's metadata was written (its per-item processing finished).
        let metadata = Data((#"{"type":"event","channel":"catalog","event":"catalog.item.changed","event_id":"e1","# +
            #""timestamp":"2026-01-02T03:04:05.678Z","# +
            #""data":{"library_id":"3","content_id":"series:new-show","change":"metadata_updated"}}"#).utf8)
        #expect(ScanRealtimeFrame.parse(metadata) == .catalogItemChanged(
            CatalogItemChangedEvent(contentID: "series:new-show", change: "metadata_updated", libraryID: "3")
        ))

        // An administrator also receives `added` for a newly discovered item.
        let added = Data((#"{"type":"event","channel":"catalog","event":"catalog.item.changed","event_id":"e2","# +
            #""timestamp":"2026-01-02T03:04:05.678Z","# +
            #""data":{"library_id":"3","content_id":"movie:new-2026","change":"added"}}"#).utf8)
        #expect(ScanRealtimeFrame.parse(added) == .catalogItemChanged(
            CatalogItemChangedEvent(contentID: "movie:new-2026", change: "added", libraryID: "3")
        ))

        // An edit outside one library carries no library_id; it still parses.
        let unscoped = Data((#"{"type":"event","channel":"catalog","event":"catalog.item.changed","event_id":"e3","# +
            #""timestamp":"2026-01-02T03:04:05.678Z","# +
            #""data":{"content_id":"movie:heat-1995","change":"metadata_updated"}}"#).utf8)
        #expect(ScanRealtimeFrame.parse(unscoped) == .catalogItemChanged(
            CatalogItemChangedEvent(contentID: "movie:heat-1995", change: "metadata_updated", libraryID: nil)
        ))

        // The subscription asks for all three channels (a channel the
        // connection does not offer is filtered out at `hello`).
        let frame = ScanRealtimeFrame.subscribeFrame()
        let object = try #require(try JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any])
        #expect(object["channels"] as? [String] == ["scans", "catalog", "user_state"])
    }

    @Test
    func theSocketURLKeepsTheSchemeUpgradeAndPathPrefix() {
        let http = URL(string: "http://10.10.0.2:8090")!
        #expect(WebSocketScanRealtimeClient.socketURL(baseURL: http)?.absoluteString == "ws://10.10.0.2:8090/api/v2/events/ws")
        let https = URL(string: "https://silo.example.com/silo")!
        #expect(WebSocketScanRealtimeClient.socketURL(baseURL: https)?.absoluteString == "wss://silo.example.com/silo/api/v2/events/ws")
    }

    @Test
    func mintingATicketPostsToTheWsTicketRoute() async throws {
        let host = SiloStubHost([
            .json(200, #"{"ticket":"abc123","expires_in":30,"max_connection_seconds":300,"protocol":"silo.events.v2"}"#)
        ])
        defer { host.tearDown() }
        let client = WebSocketScanRealtimeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        let scope = ProfileScope(baseURL: host.baseURL, accessToken: "tok", profileID: "p-parent", profileToken: "pvt_pin")

        let ticket = try await client.mintTicket(scope)

        #expect(ticket.ticket == "abc123")
        #expect(ticket.protocol == "silo.events.v2")
        #expect(ticket.maxConnectionSeconds == 300)
        let request = try #require(host.captured.first)
        #expect(request.method == "POST")
        #expect(request.url.path == "/api/v2/events/ws-ticket")
        #expect(request.header("Authorization") == "Bearer tok")
        #expect(request.header("X-Profile-Id") == "p-parent")
        #expect(request.header("X-Profile-Token") == "pvt_pin")
    }
}

/// Waits until `condition` holds, polling every 5 ms (bounded).
@MainActor
private func waitUntilAsync(
    timeout: Duration = .seconds(3), _ condition: @MainActor () async -> Bool
) async {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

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
        model.onConnected = { connected += 1 }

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
        model.onConnected = { connected += 1 }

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

@MainActor
struct LibraryAdminRealtimeModelTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let fastSleep: @Sendable (Duration) async throws -> Void = { _ in try await Task.sleep(for: .milliseconds(2)) }

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "tok", profileID: "p-parent", profileToken: nil)
    }

    private func makeModel(_ client: LibraryAdminStub) -> LibraryAdminModel {
        LibraryAdminModel(
            client: client,
            isActingAdministrator: { true },
            scope: { self.scope() },
            sleep: fastSleep
        )
    }

    @Test
    func aCompletedScanEventClearsTheScanIndicatorImmediately() async {
        let model = makeModel(LibraryAdminStub())
        defer { model.reset() }

        model.applyRealtimeScanEvent(ScanRunEvent(id: "s1", libraryID: "1", status: "running"))
        #expect(model.isScanActive("1"))

        model.applyRealtimeScanEvent(ScanRunEvent(id: "s1", libraryID: "1", status: "completed"))
        #expect(!model.isScanActive("1"))
        #expect(model.snapshot().libraries.first(where: { $0.libraryID == "1" })?.scan.phase == "idle")
    }

    @Test
    func aFailedScanEventStopsTheIndicatorWithTheServersReason() async {
        let model = makeModel(LibraryAdminStub())
        defer { model.reset() }

        model.applyRealtimeScanEvent(ScanRunEvent(id: "s1", libraryID: "1", status: "running"))
        model.applyRealtimeScanEvent(ScanRunEvent(id: "s1", libraryID: "1", status: "failed", errorMessage: "root unavailable"))
        let library = model.snapshot().libraries.first(where: { $0.libraryID == "1" })
        #expect(library?.scan.phase == "failed")
        #expect(library?.scan.message == "root unavailable")
        #expect(!model.isScanActive("1"))
    }

    @Test
    func theSubscriptionSnapshotAdoptsActiveScansAndClearsThoseNoLongerRunning() async {
        let model = makeModel(LibraryAdminStub())
        defer { model.reset() }

        model.applyRealtimeScanSnapshot([ScanRunEvent(id: "s1", libraryID: "2", status: "running")])
        #expect(model.isScanActive("2"))
        #expect(!model.isScanActive("1"))

        // A later reconnect snapshot without library 2 clears its indicator.
        model.applyRealtimeScanSnapshot([])
        #expect(!model.isScanActive("2"))
    }

    @Test
    func aCancelledScanEventClearsTheScanIndicator() async {
        let model = makeModel(LibraryAdminStub())
        defer { model.reset() }

        model.applyRealtimeScanEvent(ScanRunEvent(id: "s1", libraryID: "3", status: "accepted"))
        #expect(model.isScanActive("3"))
        model.applyRealtimeScanEvent(ScanRunEvent(id: "s1", libraryID: "3", status: "cancelled"))
        #expect(!model.isScanActive("3"))
        #expect(model.snapshot().libraries.first(where: { $0.libraryID == "3" })?.scan.phase == "idle")
    }

    @Test
    func anExternallyStartedScanShownByTheSnapshotAlsoGetsTheFallbackMonitor() async {
        // A scan started outside Astrid (scheduler/API): the snapshot reports
        // it running; the model adopts it and its last_scanned_at monitor is
        // the fallback until the terminal scan event arrives.
        let base = Library(id: "2", name: "Shows", kind: .tvShows, lastScannedAt: "2026-01-01T00:00:00.000Z")
        let client = LibraryAdminStub(librarySnapshots: [[base], [base]])
        let model = makeModel(client)
        defer { model.reset() }

        model.applyRealtimeScanSnapshot([ScanRunEvent(id: "ext-1", libraryID: "2", status: "running")])
        #expect(model.isScanActive("2"))

        // The terminal event clears it.
        model.applyRealtimeScanEvent(ScanRunEvent(id: "ext-1", libraryID: "2", status: "completed"))
        #expect(!model.isScanActive("2"))
    }
}
