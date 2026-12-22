//
//  ContinueWatchingDismissalModelTests.swift
//  AstridTests
//
//  Model-level regression coverage for "Remove from Continue Watching": the
//  row is found by its home surface, Silo confirms the mutation before the
//  card leaves, the surface row is refreshed, and a stale read cannot bring
//  the removed card back.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
@Suite("Continue Watching dismissal flow")
struct ContinueWatchingDismissalModelTests {
    private let base = URL(string: "http://10.0.0.2:8090")!

    private func makeModel(_ client: DismissHomeStub, scope: ProfileScope? = nil) -> HomeModel {
        let defaultScope = ProfileScope(
            baseURL: URL(string: "http://10.0.0.2:8090")!,
            accessToken: "token", profileID: "p-owner", profileToken: nil
        )
        return HomeModel(
            client: client,
            baseURL: base,
            profile: standardScopeProfile,
            accountName: "laura",
            scope: { scope ?? defaultScope },
            posterWidth: { nil }
        )
    }

    private func makeStub() -> DismissHomeStub {
        let stub = DismissHomeStub(layout: DismissFixture.decode(HomeLayout.self, DismissFixture.layout))
        return stub
    }

    /// Root cause regression: the server's row is `default-continue-watching`
    /// (section_type `continue_watching`). The dismissal must find the row by
    /// surface, send the PUT and drop the card after the refresh.
    @Test
    func removingACardFromTheServersDefaultContinueWatchingRowWorks() async throws {
        let stub = makeStub()
        await stub.setSection(
            "default-continue-watching",
            to: DismissFixture.decode(HomeSection.self, DismissFixture.refreshedWithoutHeat)
        )
        let model = makeModel(stub)
        await model.load()
        #expect(model.rows.first?.id == "default-continue-watching")

        let result = await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995")

        #expect(result == .dismissed)
        let sent = try #require(stub.dismissed.first)
        #expect(sent.surface == "continue_watching")
        #expect(sent.itemID == "movie:heat-1995")
        #expect(sent.body.progressUpdatedAt == "2026-01-02T03:04:05.000Z")
        #expect(sent.body.seriesID == nil)
        // The layout did not include Next Up's cards, so loading fetched that
        // row; the dismissal then refreshed the Continue Watching row only.
        #expect(stub.sectionCalls == ["system-next-up", "default-continue-watching"])
        // The refreshed row replaced the old one and still has the episode.
        let row = try #require(model.rows.first { $0.sectionType == "continue_watching" })
        #expect(row.items.map(\.id) == ["episode:severance-s01e02"])
        #expect(!model.rows.contains { row in row.items.contains { $0.id == "movie:heat-1995" } })
    }

    /// The request includes the active profile context.
    @Test
    func theDismissalUsesTheActiveProfileScope() async throws {
        let stub = makeStub()
        await stub.setSection(
            "default-continue-watching",
            to: DismissFixture.decode(HomeSection.self, DismissFixture.refreshedWithoutHeat)
        )
        let model = makeModel(stub)
        await model.load()
        _ = await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995")
        #expect(stub.lastScope?.profileID == "p-owner")
    }

    /// A missing profile/session scope refuses cleanly without a request.
    @Test
    func aMissingScopeFailsWithoutSendingARequest() async throws {
        let stub = makeStub()
        let model = HomeModel(
            client: stub, baseURL: base, profile: standardScopeProfile, accountName: "laura",
            scope: { nil }, posterWidth: { nil }
        )
        await model.load()
        let result = await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995")
        guard case .failed(let failure) = result else {
            Issue.record("Expected a failure, got \(result)")
            return
        }
        #expect(failure.code == "no_scope")
        #expect(failure.message.contains("session has ended"))
        #expect(stub.dismissed.isEmpty)
    }

    /// An item that is not in the surface row (invalid/stale ID) is reported,
    /// not silently ignored, and nothing is sent.
    @Test
    func anInvalidMediaItemIDFailsWithoutSendingARequest() async throws {
        let stub = makeStub()
        let model = makeModel(stub)
        await model.load()
        let result = await model.dismiss(surface: "continue_watching", cardID: "movie:does-not-exist")
        guard case .failed(let failure) = result else {
            Issue.record("Expected a failure, got \(result)")
            return
        }
        #expect(failure.code == "not_in_row")
        #expect(stub.dismissed.isEmpty)
    }

    /// Silo's 404 (unknown media item) is reported with its status and detail,
    /// and the card stays in place.
    @Test
    func a404KeepsTheCardAndReportsTheServerReason() async throws {
        let stub = makeStub()
        await stub.setDismissalError(SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/not_found",
            title: "Not found", status: 404, detail: "Item not found",
            instance: "urn:silo:request:1",
            errors: [ProblemError(location: "path.item_id", code: "invalid", detail: "Item not found")]
        )))
        let model = makeModel(stub)
        await model.load()

        let result = await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995")

        guard case .failed(let failure) = result else {
            Issue.record("Expected a failure, got \(result)")
            return
        }
        #expect(failure.statusCode == 404)
        #expect(failure.code == "not_found")
        #expect(failure.message.contains("HTTP 404"))
        #expect(failure.message.contains("Item not found"))
        #expect(failure.message.contains("path.item_id"))
        #expect(model.rows.contains { row in row.items.contains { $0.id == "movie:heat-1995" } })
        // The only section read was Next Up's initial load; a refused
        // dismissal must not refresh Continue Watching.
        #expect(stub.sectionCalls == ["system-next-up"])
    }

    /// Permission failures (403) keep Silo's explanation.
    @Test
    func a403ReportsPermissionDenied() async throws {
        let stub = makeStub()
        await stub.setDismissalError(SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/permission_denied",
            title: "Permission denied", status: 403, detail: "This profile may not change this item",
            instance: "urn:silo:request:1"
        )))
        let model = makeModel(stub)
        await model.load()

        let result = await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995")
        guard case .failed(let failure) = result else {
            Issue.record("Expected a failure, got \(result)")
            return
        }
        #expect(failure.statusCode == 403)
        #expect(failure.code == "permission_denied")
        #expect(failure.message.contains("This profile may not change this item"))
    }

    /// Every documented HTTP error status reaches the failure with its status.
    @Test(arguments: [400, 403, 404, 409, 500])
    func serverErrorStatusesArePreserved(status: Int) async throws {
        let stub = makeStub()
        await stub.setDismissalError(SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/problem_\(status)",
            title: "Refused", status: status, detail: "Reason for \(status)",
            instance: "urn:silo:request:1"
        )))
        let model = makeModel(stub)
        await model.load()
        let result = await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995")
        guard case .failed(let failure) = result else {
            Issue.record("Expected a failure for \(status), got \(result)")
            return
        }
        #expect(failure.statusCode == status)
        #expect(failure.message.contains("HTTP \(status)"))
        #expect(failure.message.contains("Reason for \(status)"))
        #expect(model.rows.contains { row in row.items.contains { $0.id == "movie:heat-1995" } })
    }

    /// A timeout and a refused connection are reported in plain language and
    /// leave the card in the row.
    @Test
    func transportFailuresLeaveTheCardAndSayWhy() async throws {
        let stub = makeStub()
        await stub.setDismissalError(SiloAPIError.network(URLError(.timedOut)))
        let model = makeModel(stub)
        await model.load()

        let result = await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995")
        guard case .failed(let failure) = result else {
            Issue.record("Expected a failure, got \(result)")
            return
        }
        #expect(failure.code == "network_error")
        #expect(failure.message.contains("timed out"))
        #expect(model.rows.contains { row in row.items.contains { $0.id == "movie:heat-1995" } })
    }

    /// A successful mutation followed by a Silo read that is behind its own
    /// write (a stale cached response) must not reintroduce the removed card.
    @Test
    func aStaleRefreshAnswerDoesNotReintroduceTheRemovedCard() async throws {
        let stub = makeStub()
        // The refresh read still lists the movie, as a stale server cache would.
        await stub.setSection(
            "default-continue-watching",
            to: DismissFixture.decode(HomeSection.self, DismissFixture.staleStillHasHeat)
        )
        let model = makeModel(stub)
        await model.load()

        let result = await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995")

        #expect(result == .dismissed)
        #expect(!model.rows.contains { row in row.items.contains { $0.id == "movie:heat-1995" } })
        let row = try #require(model.rows.first { $0.sectionType == "continue_watching" })
        #expect(row.items.map(\.id) == ["episode:severance-s01e02"])
    }

    /// A read made *after* the dismissal answers from the server as it is
    /// then: the filter on the stale refresh is one-shot, so an item the
    /// profile plays again later can legitimately come back.
    @Test
    func aLaterFreshReadCanShowTheItemAgainOnceSiloListsIt() async throws {
        let stub = makeStub()
        await stub.setSection(
            "default-continue-watching",
            to: DismissFixture.decode(HomeSection.self, DismissFixture.staleStillHasHeat)
        )
        let model = makeModel(stub)
        await model.load()
        #expect(await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995") == .dismissed)
        #expect(!model.rows.contains { row in row.items.contains { $0.id == "movie:heat-1995" } })

        // A fresh page load after the dismissal trusts Silo's answer.
        await model.reload()

        #expect(model.rows.contains { row in row.items.contains { $0.id == "movie:heat-1995" } })
    }

    /// When the post-dismissal refresh itself fails, the confirmed removal is
    /// kept locally rather than bringing the card back.
    @Test
    func aFailedRefreshKeepsTheConfirmedRemoval() async throws {
        let stub = makeStub()
        await stub.setSectionError(SiloAPIError.network(URLError(.timedOut)))
        let model = makeModel(stub)
        await model.load()

        let result = await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995")

        #expect(result == .dismissed)
        #expect(!model.rows.contains { row in row.items.contains { $0.id == "movie:heat-1995" } })
    }

    /// Repeated clicks for the same card join the first dismissal instead of
    /// sending a second request.
    @Test
    func repeatedDismissalsJoinTheFirstRequest() async throws {
        let stub = makeStub()
        await stub.setSection(
            "default-continue-watching",
            to: DismissFixture.decode(HomeSection.self, DismissFixture.refreshedWithoutHeat)
        )
        let model = makeModel(stub)
        await model.load()

        stub.holdDismissals()
        defer { stub.releaseDismissals() }
        let first = Task { await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995") }
        await waitUntil { !stub.dismissed.isEmpty }
        guard !stub.dismissed.isEmpty else {
            Issue.record("The first dismissal never reached the client")
            first.cancel()
            return
        }
        let joinCount = model.dismissalJoinCount
        let second = Task { await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995") }
        await waitUntil { model.dismissalJoinCount > joinCount }
        #expect(model.dismissalJoinCount > joinCount, "the second call must join the in-flight dismissal")
        stub.releaseDismissals()
        let results = await [first.value, second.value]

        #expect(results == [.dismissed, .dismissed])
        #expect(stub.dismissed.count <= 1, "a repeated click must not send a second PUT")
        #expect(!model.rows.contains { row in row.items.contains { $0.id == "movie:heat-1995" } })
    }

    @Test
    func aLaggingSecondRefreshCannotRestoreTheFirstRemoval() async throws {
        let stub = makeStub()
        stub.setSection(
            "default-continue-watching",
            to: DismissFixture.decode(HomeSection.self, DismissFixture.staleStillHasHeat)
        )
        let model = makeModel(stub)
        await model.load()

        let recent = HomeSection(
            id: "recent", sectionType: "recently_added", title: "Recently Added",
            isFeatured: false, isCustom: false, items: try #require(model.rows.first).items,
            collections: [], hasMore: false
        )
        model.rows.append(recent)

        let movie = await model.dismiss(surface: "continue_watching", cardID: "movie:heat-1995")
        let episode = await model.dismiss(surface: "continue_watching", cardID: "episode:severance-s01e02")

        #expect(movie == .dismissed)
        #expect(episode == .dismissed)
        #expect(model.rows == [recent])
    }

    /// The Next Up surface works the same way with its `series_id` body.
    @Test
    func nextUpDismissalFindsTheRowBySurfaceAndSendsTheSeriesID() async throws {
        let stub = makeStub()
        await stub.setSection("system-next-up", to: DismissFixture.decode(HomeSection.self, DismissFixture.nextUpOneCard))
        let model = makeModel(stub)
        await model.load()

        let result = await model.dismiss(surface: "next_up", cardID: "episode:severance-s02e01")

        #expect(result == .dismissed)
        let sent = try #require(stub.dismissed.first)
        #expect(sent.surface == "next_up")
        #expect(sent.body.seriesID == "series:severance")
        #expect(sent.body.progressUpdatedAt == nil)
        #expect(!model.rows.contains { $0.sectionType == "next_up" })
        // Silo drops the show, including its other in-progress episode.
        #expect(model.rows.flatMap(\.items).map(\.id) == ["movie:heat-1995"])
    }

}
