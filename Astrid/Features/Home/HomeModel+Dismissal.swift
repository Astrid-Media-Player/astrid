//
//  HomeModel+Dismissal.swift
//  Astrid
//

import Foundation

extension HomeModel {
    /// Hides a card from a home surface — Continue Watching or Next Up — for
    /// the acting profile, and refreshes that surface from Silo.
    ///
    /// The request uses the documented `HomeDismissal` contract: `PUT
    /// /api/v2/home/dismissals/{surface}/{item_id}`. The row is found by its
    /// `section_type` (the home surface), never by the section's own `id` —
    /// Silo names the built-in Continue Watching section
    /// `default-continue-watching`, while the path parameter is the fixed
    /// surface enum `continue_watching`. The surface and body are chosen from
    /// the card (`HomeDismissalPlan`): an in-progress card goes to
    /// `continue_watching` with its `progress_updated_at`; a Next Up episode
    /// inside the combined Continue Watching row has no progress stamp and
    /// goes to `next_up` with its `series_id`.
    ///
    /// The card is not removed locally until Silo confirms the mutation with a
    /// 2xx. On success the surface row is re-read from Silo; a failed refresh
    /// keeps the confirmed removal locally rather than bringing the card back.
    /// Any read that was already in flight when the dismissal succeeded has
    /// the dismissed card filtered out so a stale answer cannot reintroduce it.
    @discardableResult
    func dismiss(surface: String, cardID: String) async -> HomeDismissResult {
        if let existing = activeDismissals[cardID] {
            dismissalJoinCount += 1
            return await existing.value
        }
        let task = Task { [weak self] in
            guard let self else { return HomeDismissResult.failed(HomeDismissFailure.notDismissed()) }
            let result = await self.performDismiss(surface: surface, cardID: cardID)
            self.activeDismissals[cardID] = nil
            return result
        }
        activeDismissals[cardID] = task
        return await task.value
    }

    func performDismiss(surface: String, cardID: String) async -> HomeDismissResult {
        guard let scope = await scopeProvider() else {
            return .failed(HomeDismissFailure.signedOut())
        }
        // The home surface is the row's `section_type`, not its section id:
        // the server names the built-in row `default-continue-watching` while
        // the API's path parameter is the fixed enum `continue_watching`.
        guard let row = rows.first(where: { row in
            (row.sectionType == surface || row.id == surface)
                && row.items.contains { $0.id == cardID }
        }), let card = row.items.first(where: { $0.id == cardID }) else {
            return .failed(HomeDismissFailure.cardMissing(cardID: cardID, surface: surface))
        }
        let rowSurface = row.sectionType.isEmpty ? surface : row.sectionType
        // Which Silo surface carries this card, and its body, comes from the
        // card: an in-progress card has `progress_updated_at`
        // (`continue_watching`); a Next Up episode has none and is keyed by its
        // `series_id` (`next_up`). Sending `continue_watching` without a stamp
        // is a 422 from Silo.
        let plan = HomeDismissalPlan(card: card)
        guard plan != .unsupported else {
            HomeLog.sectionFailed(rowSurface, reason: "card has no progress timestamp or series id")
            return .failed(HomeDismissFailure.unsupported(surface: rowSurface))
        }
        do {
            try await client.dismissCard(surface: plan.surface, itemID: cardID, body: plan.body, scope)
        } catch {
            HomeLog.sectionFailed(rowSurface, reason: Self.failure(for: error).title)
            return .failed(HomeDismissFailure.error(error, surface: rowSurface))
        }
        // Silo drops the entire show from both playback surfaces. A movie
        // dismissal only affects that item. Other Home shelves stay intact.
        dismissalEpoch += 1
        dismissedAt[cardID] = dismissalEpoch
        if let seriesID = card.seriesID, !seriesID.isEmpty {
            dismissedAt[seriesID] = dismissalEpoch
        }
        let revision = layoutRevision
        do {
            let refreshed = try await client.sectionItems(
                sectionID: row.id, scope, itemLimit: Self.rowItemLimit
            )
            // A full layout may have superseded this read, including after
            // playback made a dismissed title eligible again.
            if revision == layoutRevision,
               let current = rows.firstIndex(where: { $0.id == row.id }) {
                if refreshed.isEmpty {
                    rows.remove(at: current)
                } else {
                    rows[current] = refreshed.withDisplayTitle(terminology)
                }
            }
        } catch {
            HomeLog.sectionFailed(rowSurface, reason: Self.failure(for: error).title)
        }
        // A lagging refresh can include this and earlier dismissals. Apply
        // every confirmation still outstanding, even if the refresh failed.
        rows = filteringStaleDismissals(in: rows, startedAt: 0)
        return .dismissed
    }

    func filteringStaleDismissals(in rows: [HomeSection], startedAt epoch: Int) -> [HomeSection] {
        guard epoch < dismissalEpoch else { return rows }
        return rows.compactMap { row in
            let surface = row.sectionType.isEmpty ? row.id : row.sectionType
            guard surface == "continue_watching" || surface == "next_up" else { return row }
            let items = row.items.filter { card in
                let itemEpoch = dismissedAt[card.id] ?? 0
                let showEpoch = card.seriesID.flatMap { dismissedAt[$0] } ?? 0
                return max(itemEpoch, showEpoch) <= epoch
            }
            guard items.count != row.items.count else { return row }
            guard !items.isEmpty || !row.collections.isEmpty else { return nil }
            return row.withItems(items)
        }
    }
}
