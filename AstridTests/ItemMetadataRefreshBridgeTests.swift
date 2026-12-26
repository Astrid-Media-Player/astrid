//
//  ItemMetadataRefreshBridgeTests.swift
//  AstridTests
//
//  The bridge's `metadata.itemRefresh` command and `metadata.itemRefreshChanged`
//  event: the command targets exactly one item's per-item refresh (never the
//  library-wide route), acceptance is not announced as a title change, and a
//  completed job reconciles that item (and only it) and announces
//  `catalog.titleChanged`.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// A scripted home reading the controller needs for the profile scope.
actor ItemRefreshHomeReadingStub: HomeReading {
    func layout(_ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?) async throws -> HomeLayout {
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

@MainActor
struct WebSessionControllerItemRefreshTests {
    private let baseURL = URL(string: "http://10.10.0.2:8090")!
    private let profile = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )

    private func makeController(client: ItemRefreshClientStub) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        controller.homeModel = HomeModel(
            client: ItemRefreshHomeReadingStub(),
            baseURL: baseURL,
            profile: profile,
            accountName: "laura",
            scope: {
                ProfileScope(baseURL: self.baseURL, accessToken: "token", profileID: self.profile.id, profileToken: nil)
            },
            posterWidth: { nil }
        )
        controller.itemRefreshClient = client
        // The job poll settles (or progresses) without real Retry-After delays.
        controller.itemRefreshSleep = { _ in try await Task.sleep(for: .milliseconds(2)) }
        return controller
    }

    /// The command targets exactly the one item and starts its job; acceptance
    /// is not announced as a title change (completion is).
    @Test
    func thePerItemRefreshCommandQueuesOnlyThatItemsJobAndDoesNotClaimCompletion() async throws {
        let client = ItemRefreshClientStub()
        let controller = try makeController(client: client)
        var events: [(String, WebJSON?)] = []
        controller.emit = { event, payload in events.append((event, payload)) }

        // Plant a cached title page for the item and another one.
        controller.titleModels["movie:heat"] = TitleDetailModel(
            client: HomeClient(), itemID: "movie:heat", scope: { nil },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        controller.titleModels["movie:other"] = TitleDetailModel(
            client: HomeClient(), itemID: "movie:other", scope: { nil },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )

        let result = try await controller.handleMetadataItemRefresh(["itemID": .string("movie:heat")])

        #expect(result.itemID == "movie:heat")
        #expect(result.outcome == .accepted)
        #expect(result.jobID == "job-7")
        #expect(result.state.phase == "running")
        #expect(result.state.isBusy)
        // Only the clicked item was requested, and only the per-item route.
        #expect(client.startCalls.map(\.itemID) == ["movie:heat"])
        #expect(client.startCalls.first?.libraryID == nil)
        // Acceptance is not completion: no title-changed event yet, and the
        // caches are still warm until the job finishes.
        #expect(events.contains(where: { $0.0 == WebBridgeEvents.titleChanged }) == false)
        #expect(controller.titleModels["movie:heat"] != nil)
        #expect(controller.titleModels["movie:other"] != nil)
        let changed = try #require(events.last(where: { $0.0 == WebBridgeEvents.itemMetadataRefreshChanged })?.1)
        #expect(changed.objectValue?["itemID"]?.stringValue == "movie:heat")
        #expect(changed.objectValue?["state"]?.objectValue?["phase"]?.stringValue == "running")
        controller.clearPageCaches()
    }

    /// The job finishing drops the item's cached pages (and only its pages)
    /// and emits `catalog.titleChanged` so the visible screen re-reads it.
    @Test
    func aCompletedJobReconcilesThatItemAndAnnouncesIt() async throws {
        let client = ItemRefreshClientStub(jobResults: [
            .success(AdminJobPollResult(
                job: AdminJob(
                    id: "job-7", kind: "item_refresh", state: "succeeded", terminal: true, progress: nil,
                    itemResult: ItemRefreshResult(
                        requestedContentID: "movie:heat", refreshContentID: "movie:heat", newFiles: 0
                    )
                ),
                etag: "e1", retryAfter: nil
            ))
        ])
        let controller = try makeController(client: client)
        var events: [(String, WebJSON?)] = []
        controller.emit = { event, payload in events.append((event, payload)) }
        controller.titleModels["movie:heat"] = TitleDetailModel(
            client: HomeClient(), itemID: "movie:heat", scope: { nil },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        controller.titleModels["movie:other"] = TitleDetailModel(
            client: HomeClient(), itemID: "movie:other", scope: { nil },
            artworkWidths: { TitleDetailModel.ArtworkWidths(poster: nil, backdrop: nil) }
        )
        controller.seriesCounts["movie:heat"] = WebSeriesCounts(seasonCount: 1, episodeCount: 2)

        _ = try await controller.handleMetadataItemRefresh(["itemID": .string("movie:heat")])
        await waitForItemRefresh {
            events.contains(where: { $0.0 == WebBridgeEvents.titleChanged })
        }

        // The refreshed item's cached page is gone; another item's stays.
        #expect(controller.titleModels["movie:heat"] == nil)
        #expect(controller.titleModels["movie:other"] != nil)
        #expect(controller.seriesCounts["movie:heat"] == nil)
        #expect(controller.seriesCounts["movie:other"] == nil)
        let changed = try #require(events.first(where: { $0.0 == WebBridgeEvents.titleChanged })?.1)
        #expect(changed.objectValue?["schema"]?.stringValue == "catalog.titleChanged.v1")
        #expect(changed.objectValue?["itemID"]?.stringValue == "movie:heat")
        // The terminal state was broadcast too.
        let terminal = events.last(where: { $0.0 == WebBridgeEvents.itemMetadataRefreshChanged })?.1
        #expect(terminal?.objectValue?["state"]?.objectValue?["phase"]?.stringValue == "succeeded")
        controller.clearPageCaches()
    }

    @Test
    func theEditorsResetRunsAsTheSameMonitoredJob() async throws {
        let client = ItemRefreshClientStub()
        let controller = try makeController(client: client)
        let result = try await controller.handleMetadataItemRefresh([
            "itemID": .string("movie:heat"), "mode": .string("reset")
        ])
        #expect(client.modes == [.reset])
        #expect(result.state.mode == "reset")
        #expect(result.state.isBusy)
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleMetadataItemRefresh([
                "itemID": .string("movie:heat"), "mode": .string("wipe")
            ])
        }
        controller.clearPageCaches()
    }

    /// A second press while the job is running answers "already in progress"
    /// without sending another request.
    @Test
    func aSecondPressWhileRunningJoinsTheExistingJob() async throws {
        let client = ItemRefreshClientStub()
        let controller = try makeController(client: client)

        let first = try await controller.handleMetadataItemRefresh(["itemID": .string("movie:heat")])
        let second = try await controller.handleMetadataItemRefresh(["itemID": .string("movie:heat")])

        #expect(first.outcome == .accepted)
        #expect(second.outcome == .alreadyInProgress)
        #expect(client.startCalls.count == 1)
        controller.clearPageCaches()
    }

    /// A failed submission answers `failed` with the server's reason and emits
    /// no title change.
    @Test
    func aFailedSubmissionAnswersFailedWithTheReason() async throws {
        let client = ItemRefreshClientStub(startResults: [.failure(itemProblem(403))])
        let controller = try makeController(client: client)
        var events: [(String, WebJSON?)] = []
        controller.emit = { event, payload in events.append((event, payload)) }

        let result = try await controller.handleMetadataItemRefresh(["itemID": .string("movie:heat")])

        #expect(result.outcome == .failed)
        #expect(result.state.phase == "failed")
        #expect(result.state.message?.contains("can't refresh metadata") == true)
        #expect(!result.state.isBusy)
        #expect(events.contains(where: { $0.0 == WebBridgeEvents.titleChanged }) == false)
        controller.clearPageCaches()
    }

    /// The command validates its payload: a missing `itemID` is rejected and
    /// no request is made.
    @Test
    func theCommandRequiresAnItemID() async throws {
        let client = ItemRefreshClientStub()
        let controller = try makeController(client: client)

        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleMetadataItemRefresh([:])
        }
        #expect(client.startCalls.isEmpty)
    }
}
