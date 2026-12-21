//
//  WebSessionController+SeriesFacts.swift
//  Astrid
//
//  `catalog.seriesCounts`: the season and episode counts for series cards, so
//  a show's poster can say "2 seasons" under its title instead of its first
//  air year. Read the same library seasons as the detail page
//  and cache the result for the session/profile.
//

import Foundation

/// Library counts for a series card.
nonisolated struct WebSeriesCounts: Codable, Equatable, Sendable {
    let seasonCount: Int
    let episodeCount: Int

    static func from(_ seasons: [SeasonSummary]) -> Self {
        let episodes = seasons.reduce(0) { total, season in
            let (sum, overflow) = total.addingReportingOverflow(max(0, season.episodeCount))
            return overflow ? Int.max : sum
        }
        return Self(seasonCount: seasons.librarySeasonCount, episodeCount: episodes)
    }
}

nonisolated struct WebSeriesCountsResult: Codable, Equatable, Sendable {
    let counts: [String: WebSeriesCounts]
}

extension WebSessionController {
    // A scan can report every episode separately, without its parent series.
    // Wait for the burst to settle before re-reading visible series.
    func scheduleSeriesRefresh(after delay: Duration = .seconds(2)) {
        seriesRefreshTask?.cancel()
        seriesRefreshTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.invalidateSeriesCounts()
            self.emitEvent(WebBridgeEvents.seriesInvalidated, WebJSON.null)
        }
    }

    func invalidateSeriesCounts() {
        seriesGeneration += 1
        seriesCounts.removeAll()
        seriesCountInFlight.removeAll()
        staleSeriesPages = Set(titleModels.keys)
    }

    /// The cache keyed by series content id for the acting profile.
    /// `seriesCounts` (the dictionary) and `seriesCountInFlight` (requests in
    /// flight) live on the controller; both are cleared when the profile
    /// changes, like the page caches.
    func handleSeriesCounts(_ payload: [String: WebJSON]?) async throws -> WebSeriesCountsResult {
        let fields = try Self.requireObject(payload, allowed: ["seriesIDs"])
        guard case .array(let raw)? = fields["seriesIDs"] else {
            throw WebBridgeError.invalidPayload("\"seriesIDs\" must be an array of strings")
        }
        let ids = raw.compactMap { $0.stringValue }.filter { !$0.isEmpty }
        guard let home = homeModel, let scope = await home.scope() else {
            return WebSeriesCountsResult(counts: [:])
        }
        var missing: [String] = []
        for id in Set(ids) where seriesCounts[id] == nil && !seriesCountInFlight.contains(id) {
            missing.append(id)
        }
        if !missing.isEmpty {
            await fetchSeriesCounts(missing, scope: scope)
        }
        var counts: [String: WebSeriesCounts] = [:]
        for id in ids {
            if let value = seriesCounts[id] { counts[id] = value }
        }
        return WebSeriesCountsResult(counts: counts)
    }

    /// Forgets a title's cached counts after its metadata changes (a re-match
    /// can change how many seasons a show has).
    func forgetSeriesCounts(for itemID: String) {
        let ids = [itemID, "series:\(itemID)"]
        for id in ids { seriesCounts.removeValue(forKey: id) }
    }

    /// Reads `listSeriesSeasons` for the missing series, a few at a time.
    private func fetchSeriesCounts(_ ids: [String], scope: ProfileScope) async {
        let generation = seriesGeneration
        seriesCountInFlight.formUnion(ids)
        defer {
            if generation == seriesGeneration { seriesCountInFlight.subtract(ids) }
        }
        let client = HomeClient()
        let perBatch = 4
        for start in stride(from: 0, to: ids.count, by: perBatch) {
            guard generation == seriesGeneration else { return }
            let batch = Array(ids[start..<min(start + perBatch, ids.count)])
            await withTaskGroup(of: (String, WebSeriesCounts?).self) { group in
                for id in batch {
                    group.addTask {
                        guard let seasons = try? await client.seasons(seriesID: id, scope) else { return (id, nil) }
                        return (id, WebSeriesCounts.from(seasons))
                    }
                }
                for await (id, counts) in group {
                    // A series the server could not describe stays uncached so
                    // a later request tries again; a series with no counts is
                    // cached as zero so it is not refetched in a loop.
                    if generation == seriesGeneration, let counts { seriesCounts[id] = counts }
                }
            }
        }
    }
}
