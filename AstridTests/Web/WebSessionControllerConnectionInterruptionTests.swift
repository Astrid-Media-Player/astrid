//
//  WebSessionControllerConnectionInterruptionTests.swift
//  AstridTests
//
//  The session controller's connection-interruption flow: `connection.interrupted`
//  and `connection.restored` are emitted once per outage, the `connection.retry`
//  command funnels through the monitor's single-flight recovery, and a failed
//  retry leaves the preserved state and the interruption in place.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// A probe driven by a mutable flag, sharing the monitor doubles in
/// ConnectionAvailabilityMonitorTests.
private final class ToggleProbe: ConnectionProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var reachable: Bool
    private(set) var calls = 0

    init(reachable: Bool) { self.reachable = reachable }

    func setReachable(_ value: Bool) {
        lock.lock()
        reachable = value
        lock.unlock()
    }

    func verify(baseURL: URL) async throws {
        lock.lock()
        calls += 1
        let value = reachable
        lock.unlock()
        if !value { throw SiloAPIError.network(URLError(.cannotConnectToHost)) }
    }
}

/// A sleep that never returns on its own: the automatic reconnect loop parks
/// on it, so the test drives attempts explicitly through `connection.retry`.
private final class ParkingSleep: @unchecked Sendable {
    var sleep: @Sendable (Duration) async throws -> Void {
        { _ in
            try await Task.sleep(for: .seconds(3600))
        }
    }
}

@MainActor
struct ConnectionInterruptionControllerTests {
    private let baseURL = URL(string: "http://10.10.0.2:8090")!
    private let profile = AccountProfile(
        id: "p1", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )

    private struct Harness {
        let controller: WebSessionController
        let probe: ToggleProbe
        let monitor: ConnectionAvailabilityMonitor
        let events: EventLog
    }

    /// Captures every event the controller emits, so tests can assert exactly
    /// which bridge events reached the frontend and in what order.
    @MainActor
    private final class EventLog {
        private(set) var entries: [(event: String, payload: WebJSON?)] = []

        func append(_ event: String, _ payload: WebJSON?) {
            entries.append((event, payload))
        }

        func names(_ name: String) -> [(event: String, payload: WebJSON?)] {
            entries.filter { $0.event == name }
        }
    }

    private func makeHarness(reachable: Bool) throws -> Harness {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        controller.savedServer = WebSessionController.SavedServerRef(
            baseURL: baseURL, serverID: "srv-1", rememberedProfileID: profile.id)
        controller.pageProfileID = profile.id
        controller.homeModel = HomeModel(
            client: StubHomeReading(),
            baseURL: baseURL,
            profile: profile,
            accountName: "laura",
            scope: {
                ProfileScope(baseURL: self.baseURL, accessToken: "token", profileID: self.profile.id, profileToken: nil)
            },
            posterWidth: { nil }
        )
        let log = EventLog()
        controller.emit = { event, payload in
            log.append(event, payload)
        }
        // Replace the production monitor with a scripted one before the watch
        // begins.
        let probe = ToggleProbe(reachable: reachable)
        let monitor = ConnectionAvailabilityMonitor(probe: probe, sleep: ParkingSleep().sleep)
        monitor.delegate = controller
        controller.interruption.monitor = monitor
        controller.startWatchingAvailability()
        return Harness(controller: controller, probe: probe, monitor: monitor, events: log)
    }

    @Test
    func settingsCheckProbesWithoutInterruptingTheSession() async throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }

        let success = try await harness.controller.handle(command: "connection.check", payload: [:])
        #expect(success == .object(["connected": .bool(true)]))

        harness.probe.setReachable(false)
        let failure = try await harness.controller.handle(command: "connection.check", payload: [:])
        #expect(failure == .object(["connected": .bool(false)]))
        #expect(!harness.monitor.isUnavailable)
        #expect(harness.events.names(WebBridgeEvents.connectionInterrupted).isEmpty)
    }

    // MARK: - Interruption and restoration

    @Test
    func snapshotRecoversAnInterruptionMissedBeforeBridgeReady() async throws {
        let harness = try makeHarness(reachable: false)
        defer { harness.controller.stop() }
        harness.controller.emit = nil
        await waitUntil { harness.monitor.isUnavailable }

        let snapshot = try WebJSON.encode(harness.controller.currentSnapshot())
        let payload = try #require(snapshot.objectValue?["interruption"])
        #expect(try payload.decode(WebConnectionInterruptedPayload.self).serverAddress == "http://10.10.0.2:8090")

        harness.probe.setReachable(true)
        _ = try await harness.controller.handleConnectionRetry(nil)
        let restored = try WebJSON.encode(harness.controller.currentSnapshot())
        #expect(restored.objectValue?["interruption"] == nil)
    }

    @Test
    func losingTheConnectionEmitsConnectionInterruptedOnce() async throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }

        // The server goes away: an observed failure is confirmed by the probe
        // and the interruption is emitted.
        harness.probe.setReachable(false)
        harness.monitor.observeUnreachableFailure()
        await waitUntil { harness.monitor.isUnavailable }

        #expect(harness.events.names(WebBridgeEvents.connectionInterrupted).count == 1)
        let payload = try #require(harness.events.names(WebBridgeEvents.connectionInterrupted).first?.payload)
        let interrupted = try payload.decode(WebConnectionInterruptedPayload.self)
        #expect(interrupted.serverAddress == "http://10.10.0.2:8090")
        #expect(interrupted.playbackPreserved == false)
        #expect(payload.objectValue?["schema"]?.stringValue == "connection.interrupted.v1")
        #expect(harness.events.names(WebBridgeEvents.connectionRestored).isEmpty)
    }

    @Test
    func restoringTheConnectionEmitsConnectionRestoredAndClearsTheInterruption() async throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }

        harness.probe.setReachable(false)
        harness.monitor.observeUnreachableFailure()
        await waitUntil { harness.monitor.isUnavailable }
        #expect(harness.controller.interruption.isInterrupted)

        harness.probe.setReachable(true)
        let connected = try await harness.controller.handleConnectionRetry(nil)
        #expect(connected.connected)
        #expect(!harness.controller.interruption.isInterrupted)
        #expect(!harness.monitor.isUnavailable)

        #expect(harness.events.names(WebBridgeEvents.connectionRestored).count == 1)
        let payload = try #require(harness.events.names(WebBridgeEvents.connectionRestored).first?.payload)
        let restored = try payload.decode(WebConnectionRestoredPayload.self)
        #expect(restored.playbackReacquired == false)
        #expect(payload.objectValue?["schema"]?.stringValue == "connection.restored.v1")
        #expect(harness.events.names(WebBridgeEvents.connectionInterrupted).count == 1)
    }

    // MARK: - Manual retry

    @Test
    func aFailedRetryKeepsTheInterruptionAndRestoresNothing() async throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }

        harness.probe.setReachable(false)
        harness.monitor.observeUnreachableFailure()
        await waitUntil { harness.monitor.isUnavailable && !harness.monitor.isAttempting }

        let result = try await harness.controller.handleConnectionRetry(nil)
        #expect(result.connected == false)
        #expect(result.schema == "connection.retry.v1")
        #expect(harness.controller.interruption.isInterrupted)
        #expect(harness.monitor.isUnavailable)
        #expect(harness.events.names(WebBridgeEvents.connectionRestored).isEmpty)
        // Still exactly one interruption: a failed retry does not re-report it.
        #expect(harness.events.names(WebBridgeEvents.connectionInterrupted).count == 1)
    }

    @Test
    func aRetryWithNoInterruptionShowingAnswersConnectedWithoutProbing() async throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }

        let callsBefore = harness.probe.calls
        let result = try await harness.controller.handleConnectionRetry(nil)
        #expect(result.connected)
        #expect(harness.probe.calls == callsBefore, "no probe runs when there is no interruption to recover")
        #expect(harness.events.names(WebBridgeEvents.connectionRestored).isEmpty)
    }

    @Test
    func theRetryCommandValidatesItsPayload() async throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }

        await #expect(throws: WebBridgeError.self) {
            _ = try await harness.controller.handleConnectionRetry(["unexpected": .string("value")])
        }
    }

    // MARK: - Preservation across the interruption

    @Test
    func theSessionStateIsUnchangedByAnInterruption() async throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }

        let homeBefore = harness.controller.homeModel
        let profileIDBefore = harness.controller.pageProfileID
        let savedBefore = harness.controller.savedServer?.baseURL

        harness.probe.setReachable(false)
        harness.monitor.observeUnreachableFailure()
        await waitUntil { harness.monitor.isUnavailable }
        harness.probe.setReachable(true)
        _ = try await harness.controller.handleConnectionRetry(nil)

        // The model graph the interface reads was never replaced or cleared:
        // same Home model (same profile scope), same page caches, same server.
        #expect(harness.controller.homeModel === homeBefore)
        #expect(harness.controller.pageProfileID == profileIDBefore)
        #expect(harness.controller.savedServer?.baseURL == savedBefore)
    }

    // MARK: - Repeated interruptions

    @Test
    func repeatedInterruptionsEmitOnceEachWithoutStacking() async throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }

        for _ in 0..<3 {
            harness.probe.setReachable(false)
            harness.monitor.observeUnreachableFailure()
            await waitUntil { harness.monitor.isUnavailable }
            #expect(harness.controller.interruption.isInterrupted)
            // An extra observation while already interrupted does nothing.
            harness.monitor.observeUnreachableFailure()
            try? await Task.sleep(for: .milliseconds(20))
            #expect(harness.events.names(WebBridgeEvents.connectionInterrupted).count == harness.monitor.interruptionCount)

            harness.probe.setReachable(true)
            let retry = try await harness.controller.handleConnectionRetry(nil)
            #expect(retry.connected)
            #expect(!harness.controller.interruption.isInterrupted)
        }
        #expect(harness.events.names(WebBridgeEvents.connectionInterrupted).count == 3)
        #expect(harness.events.names(WebBridgeEvents.connectionRestored).count == 3)
        #expect(harness.monitor.interruptionCount == 3)
    }

    // MARK: - Request failure classification

    @Test
    func onlyTransportFailuresCountAsAnObservedOutage() {
        // Refused answers from a reachable server are not transport failures.
        #expect(!SiloTransportFailure.isUnreachable(SiloAPIError.problem(
            SiloProblem(type: "about:blank", title: "Not found", status: 404,
                        detail: "", instance: "/api/v2/x"))))
        #expect(!SiloTransportFailure.isUnreachable(SiloAPIError.decodingFailed(statusCode: 200, detail: "x")))
        // A deliberate cancellation is not an outage.
        #expect(!SiloTransportFailure.isUnreachable(URLError(.cancelled)))
        // A server that cannot be reached is.
        #expect(SiloTransportFailure.isUnreachable(URLError(.cannotConnectToHost)))
        #expect(SiloTransportFailure.isUnreachable(SiloAPIError.network(URLError(.networkConnectionLost))))
        #expect(SiloTransportFailure.isUnreachable(SiloAPIError.network(URLError(.timedOut))))
        #expect(SiloTransportFailure.isUnreachable(SiloAPIError.network(URLError(.cannotFindHost))))
    }
}

/// A Home reading that answers empty pages, for the controller's Home model.
private actor StubHomeReading: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        HomeSection(
            id: sectionID, sectionType: "section", title: "Section",
            isFeatured: false, isCustom: false, items: [], collections: [], hasMore: false
        )
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}
