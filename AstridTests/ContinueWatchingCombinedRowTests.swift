//
//  ContinueWatchingCombinedRowTests.swift
//  AstridTests
//
//  Regression coverage for removing a Next Up episode from the combined
//  Continue Watching row (the default `ui.next_up_mode: combined`): such a
//  card has no `progress_updated_at` and is dismissed on the `next_up`
//  surface with its parent `series_id`.
//

import Foundation
import Testing

@testable import Astrid

@MainActor
@Suite("Continue Watching combined row dismissal")
struct ContinueWatchingCombinedRowTests {
    private let base = URL(string: "http://10.0.0.2:8090")!

    private func makeModel(_ client: DismissHomeStub) -> HomeModel {
        let defaultScope = ProfileScope(
            baseURL: URL(string: "http://10.0.0.2:8090")!,
            accessToken: "token", profileID: "p-owner", profileToken: nil
        )
        return HomeModel(
            client: client,
            baseURL: base,
            profile: standardScopeProfile,
            accountName: "laura",
            scope: { defaultScope },
            posterWidth: { nil }
        )
    }

    private func combinedStub() async -> DismissHomeStub {
        let stub = DismissHomeStub(
            layout: DismissFixture.decode(HomeLayout.self, DismissFixture.combinedLayoutWithNextUp)
        )
        await stub.setSection(
            "default-continue-watching",
            to: DismissFixture.decode(HomeSection.self, DismissFixture.combinedRefreshedWithoutNextUp)
        )
        return stub
    }

    /// Regression: a Next Up episode in the combined Continue Watching row
    /// has no `progress_updated_at` (Next Up episodes have no progress row).
    /// Sending `continue_watching` with an empty body is a 422 from Silo
    /// (`progress_updated_at is required`); the dismissal must go to the
    /// `next_up` surface with the card's `series_id`.
    @Test
    func removingANextUpCardFromContinueWatchingUsesTheNextUpSurfaceAndSeriesID() async throws {
        let stub = await combinedStub()
        let model = makeModel(stub)
        await model.load()
        #expect(model.rows.first?.items.map(\.id) == [
            "movie:heat-1995", "episode:severance-s01e02", "episode:andor-s02e01"
        ])

        // The frontend always asks for the Continue Watching surface; native
        // picks the surface the card actually needs.
        let result = await model.dismiss(surface: "continue_watching", cardID: "episode:andor-s02e01")

        #expect(result == .dismissed)
        let sent = try #require(stub.dismissed.first)
        #expect(sent.surface == "next_up")
        #expect(sent.itemID == "episode:andor-s02e01")
        #expect(sent.body.seriesID == "series:andor")
        #expect(sent.body.progressUpdatedAt == nil)
        // The refreshed row replaced the old one and the show's card is gone.
        let row = try #require(model.rows.first { $0.sectionType == "continue_watching" })
        #expect(row.items.map(\.id) == ["movie:heat-1995", "episode:severance-s01e02"])
        #expect(!model.rows.contains { row in row.items.contains { $0.id == "episode:andor-s02e01" } })
    }

    /// An in-progress episode carries both `progress_updated_at` and
    /// `series_id`. The progress stamp wins: the dismissal goes to
    /// `continue_watching` with the stamp only (never `series_id`).
    @Test
    func anInProgressEpisodeInContinueWatchingKeepsTheProgressSurface() async throws {
        let stub = await combinedStub()
        let model = makeModel(stub)
        await model.load()

        let result = await model.dismiss(surface: "continue_watching", cardID: "episode:severance-s01e02")

        #expect(result == .dismissed)
        let sent = try #require(stub.dismissed.first)
        #expect(sent.surface == "continue_watching")
        #expect(sent.body.progressUpdatedAt == "2026-01-03T04:05:06.000Z")
        #expect(sent.body.seriesID == nil)
    }

    /// A card with neither a progress stamp nor a series id cannot be
    /// represented by either documented surface: refuse clearly and send
    /// nothing rather than provoking a 422.
    @Test
    func aCardWithNoProgressStampOrSeriesIDFailsWithoutSendingARequest() async throws {
        let stub = DismissHomeStub(
            layout: DismissFixture.decode(HomeLayout.self, DismissFixture.layoutWithUnrepresentableCard)
        )
        let model = makeModel(stub)
        await model.load()

        let result = await model.dismiss(surface: "continue_watching", cardID: "movie:mystery")

        guard case .failed(let failure) = result else {
            Issue.record("Expected a failure, got \(result)")
            return
        }
        #expect(failure.code == "unsupported_item")
        #expect(failure.message.contains("Continue Watching"))
        #expect(stub.dismissed.isEmpty)
        #expect(model.rows.contains { row in row.items.contains { $0.id == "movie:mystery" } })
    }

    /// The plan picks the surface from the card exactly as the official Silo
    /// Apple client's `HomeDismissal` does.
    @Test
    func dismissalPlanFollowsTheCardsProgressStampOrSeries() {
        let progressCard = CatalogCard(
            id: "episode:1", kind: "episode", title: "X", seriesTitle: "Show", seriesID: "series:show",
            year: nil, overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: 10, durationSeconds: 100, progressUpdatedAt: "2026-01-02T03:04:05.000Z",
            itemSource: "in_progress", episodeNumber: 1, seasonNumber: 1, userState: nil
        )
        #expect(HomeDismissalPlan(card: progressCard) == .continueWatching(
            progressUpdatedAt: "2026-01-02T03:04:05.000Z"
        ))
        #expect(HomeDismissalPlan(card: progressCard).surface == "continue_watching")
        #expect(HomeDismissalPlan(card: progressCard).body.progressUpdatedAt == "2026-01-02T03:04:05.000Z")
        #expect(HomeDismissalPlan(card: progressCard).body.seriesID == nil)

        let nextUpCard = CatalogCard(
            id: "episode:andor-s02e01", kind: "episode", title: "One Year Later", seriesTitle: "Andor",
            seriesID: "series:andor", year: nil, overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil,
            itemSource: "next_up", episodeNumber: 1, seasonNumber: 2, userState: nil
        )
        #expect(HomeDismissalPlan(card: nextUpCard) == .nextUp(seriesID: "series:andor"))
        #expect(HomeDismissalPlan(card: nextUpCard).surface == "next_up")
        #expect(HomeDismissalPlan(card: nextUpCard).body.progressUpdatedAt == nil)
        #expect(HomeDismissalPlan(card: nextUpCard).body.seriesID == "series:andor")

        let emptyCard = CatalogCard(
            id: "movie:mystery", kind: "movie", title: "Mystery", seriesTitle: nil, seriesID: nil,
            year: nil, overview: "", genres: [], posterURL: nil, backdropURL: nil,
            positionSeconds: nil, durationSeconds: nil, progressUpdatedAt: nil,
            itemSource: "in_progress", episodeNumber: nil, seasonNumber: nil, userState: nil
        )
        #expect(HomeDismissalPlan(card: emptyCard) == .unsupported)
    }
}
