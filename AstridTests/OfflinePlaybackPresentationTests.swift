//
//  OfflinePlaybackPresentationTests.swift
//  AstridTests
//
//  Player presentation across outages and genuine presentation failures.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

private final class PresentationProbe: ConnectionProbing, @unchecked Sendable {
    private let lock = NSLock()
    private var reachable: Bool

    init(reachable: Bool) { self.reachable = reachable }

    func setReachable(_ value: Bool) {
        lock.lock()
        reachable = value
        lock.unlock()
    }

    func verify(baseURL: URL) async throws {
        lock.lock()
        let value = reachable
        lock.unlock()
        if !value { throw SiloAPIError.network(URLError(.cannotConnectToHost)) }
    }
}

private struct PresentationHomeReading: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }
    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        throw SiloAPIError.network(URLError(.unsupportedURL))
    }
    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

@MainActor
struct OfflinePlaybackPresentationTests {
    private let baseURL = URL(string: "http://10.0.0.2:8090")!
    private let profile = AccountProfile(
        id: "p1", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true)

    private struct Harness {
        let controller: WebSessionController
        let probe: PresentationProbe
        let monitor: ConnectionAvailabilityMonitor
        let events: EventLog
    }

    @MainActor
    private final class EventLog {
        private(set) var entries: [(event: String, payload: WebJSON?)] = []
        func append(_ event: String, _ payload: WebJSON?) { entries.append((event, payload)) }
        func names(_ name: String) -> [(event: String, payload: WebJSON?)] {
            entries.filter { $0.event == name }
        }
    }

    private func makeHarness(reachable: Bool) throws -> Harness {
        let container = try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
            DownloadReplacementRecord.self, DownloadWaitRecord.self, DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(
            modelContext: ModelContext(container), openExternal: { _ in })
        controller.savedServer = WebSessionController.SavedServerRef(
            baseURL: baseURL, serverID: "srv-1", rememberedProfileID: profile.id)
        controller.pageProfileID = profile.id
        controller.homeModel = HomeModel(
            client: PresentationHomeReading(), baseURL: baseURL, profile: profile,
            accountName: "laura",
            scope: {
                ProfileScope(
                    baseURL: self.baseURL, accessToken: "token",
                    profileID: self.profile.id, profileToken: nil)
            },
            posterWidth: { nil })
        let log = EventLog()
        controller.emit = { event, payload in log.append(event, payload) }
        let probe = PresentationProbe(reachable: reachable)
        let monitor = ConnectionAvailabilityMonitor(probe: probe)
        monitor.delegate = controller
        controller.interruption.monitor = monitor
        controller.startWatchingAvailability()
        return Harness(controller: controller, probe: probe, monitor: monitor, events: log)
    }

    private func watch() throws -> WatchState {
        try WatchState(data: Data("{}".utf8))
    }

    private func enterInterruption(_ harness: Harness) async {
        harness.probe.setReachable(false)
        harness.monitor.observeUnreachableFailure()
        await waitUntil { harness.monitor.isUnavailable && harness.controller.interruption.isInterrupted }
    }

    @Test
    func bufferedAndLocalPlaybackStayPresentedAcrossFailedAndSuccessfulChecks() async throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }
        let online = harness.controller.playback.prepare(watch: try watch(), itemID: "movie:online")
        await enterInterruption(harness)
        #expect(harness.controller.isPlayerPresented)
        let failed = try await harness.controller.handleConnectionRetry(nil)
        #expect(!failed.connected)
        #expect(harness.controller.playback.model === online)
        #expect(harness.controller.isPlayerPresented)

        let local = harness.controller.playback.prepare(
            watch: try watch(), itemID: "movie:heat", offline: true)
        #expect(local.isOfflinePlayback)
        #expect(harness.controller.playback.isOfflinePlayback)
        #expect(harness.controller.isPlayerPresented)

        harness.probe.setReachable(true)
        let retry = try await harness.controller.handleConnectionRetry(nil)
        #expect(retry.connected)
        #expect(!harness.controller.interruption.isInterrupted)
        #expect(harness.controller.playback.model === local)
        #expect(harness.controller.isPlayerPresented)
    }

    @Test
    func repeatedOfflinePlaybacksStayPresentedDuringOneOutage() async throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }
        await enterInterruption(harness)

        for index in 0..<2 {
            let local = harness.controller.playback.prepare(
                watch: try watch(), itemID: "movie:\(index)", offline: true)
            #expect(local.isOfflinePlayback)
            #expect(harness.controller.isPlayerPresented)
            harness.controller.playback.stop()
            #expect(harness.controller.playback.mode == .hidden)
            #expect(!harness.controller.isPlayerPresented)
        }
        #expect(harness.controller.interruption.isInterrupted)
    }

    @Test
    func openingATitleFromThePlayerWaitsForTheServer() async throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }
        _ = harness.controller.playback.prepare(watch: try watch(), itemID: "movie:online")
        await enterInterruption(harness)

        harness.controller.openItemFromPlayer("movie:online")
        #expect(harness.controller.playback.mode == .full)
        #expect(harness.events.names(WebBridgeEvents.navigation).isEmpty)

        harness.probe.setReachable(true)
        _ = try await harness.controller.handleConnectionRetry(nil)
        harness.controller.openItemFromPlayer("movie:online")
        #expect(harness.controller.playback.mode == .mini)
        #expect(harness.events.names(WebBridgeEvents.navigation).count == 1)
    }

    @Test
    func unpresentablePlaybackIsTerminatedAndReportsFailure() throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }

        harness.controller.playerPresentationAvailable = { false }
        _ = harness.controller.playback.prepare(
            watch: try watch(), itemID: "movie:heat", offline: true)
        #expect(harness.controller.playback.mode == .full)
        #expect(!harness.controller.isPlayerPresented)

        let kept = harness.controller.terminateUnpresentedPlayerIfNeeded(
            failureMessage: "The downloaded file could not be played.")
        #expect(!kept)
        #expect(harness.controller.playback.mode == .hidden)
        #expect(harness.controller.playback.model == nil)
        #expect(harness.controller.playback.session == nil)
        #expect(harness.controller.playback.isOfflinePlayback == false)
        let failure = try #require(harness.events.names(WebBridgeEvents.playbackFailure).first)
        #expect(
            try failure.payload?.decode(WebPlaybackFailure.self).message
                == "The downloaded file could not be played.")
    }

    @Test
    func presentedPlaybackIsNotTerminated() throws {
        let harness = try makeHarness(reachable: true)
        defer { harness.controller.stop() }

        _ = harness.controller.playback.prepare(
            watch: try watch(), itemID: "movie:heat", offline: true)
        #expect(
            harness.controller.terminateUnpresentedPlayerIfNeeded(
                failureMessage: "The downloaded file could not be played."))
        #expect(harness.controller.playback.mode == .full)
        #expect(harness.events.names(WebBridgeEvents.playbackFailure).isEmpty)
    }
}
