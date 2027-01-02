//
//  HomeClient+EpisodeGroups.swift
//  Astrid
//

import Foundation

private nonisolated struct EpisodeGroupLookup: Hashable, Sendable {
    let seriesID: String
    let libraryID: String?

    init(seriesID: String, libraryID: String?) {
        self.seriesID = seriesID
        self.libraryID = libraryID
    }

    init?(card: CatalogCard, libraryID: String?) {
        guard card.isEpisode, card.seasonNumber != nil, let id = card.seriesID, !id.isEmpty else { return nil }
        self.init(seriesID: id, libraryID: libraryID)
    }
}

extension HomeClient {
    func namingEpisodeGroups(in layout: HomeLayout, scope: ProfileScope) async -> HomeLayout {
        let rows = await namingEpisodeGroups(in: layout.includedSections, scope: scope)
        return HomeLayout(sections: layout.sections, includedSections: rows)
    }

    /// Rows share one lookup per series. `libraryID` is the page's own library,
    /// for rows that do not name one.
    func namingEpisodeGroups(
        in rows: [HomeSection], scope: ProfileScope, libraryID: String? = nil
    ) async -> [HomeSection] {
        let lookups = rows.flatMap { row in
            row.items.compactMap { EpisodeGroupLookup(card: $0, libraryID: row.libraryID ?? libraryID) }
        }
        let groups = await episodeGroups(for: lookups, scope: scope)
        return rows.map { row in
            row.withItems(applyingEpisodeGroups(groups, to: row.items, libraryID: row.libraryID ?? libraryID))
        }
    }

    func namingEpisodeGroups(
        in page: SectionPage, scope: ProfileScope, libraryID: String? = nil
    ) async -> SectionPage {
        let items = await namingEpisodeGroups(in: page.items, scope: scope, libraryID: libraryID)
        return SectionPage(items: items, total: page.total, totalExact: page.totalExact, nextCursor: page.nextCursor)
    }

    /// Episode cards carry a series ID and a group number. Look up each parent
    /// once for this page, with limited concurrency and no artwork preparation.
    func namingEpisodeGroups(
        in cards: [CatalogCard], scope: ProfileScope, libraryID: String? = nil
    ) async -> [CatalogCard] {
        let lookups = cards.compactMap { EpisodeGroupLookup(card: $0, libraryID: libraryID) }
        let groups = await episodeGroups(for: lookups, scope: scope)
        return applyingEpisodeGroups(groups, to: cards, libraryID: libraryID)
    }

    private func applyingEpisodeGroups(
        _ groups: [EpisodeGroupLookup: [Int: SeasonSummary]], to cards: [CatalogCard], libraryID: String?
    ) -> [CatalogCard] {
        guard !groups.isEmpty else { return cards }
        return cards.map { card in
            guard let lookup = EpisodeGroupLookup(card: card, libraryID: libraryID), let number = card.seasonNumber,
                  let group = groups[lookup]?[number] else { return card }
            var named = card
            named.episodeGroupTitle = group.title
            named.episodeGroupIsSpecials = group.isSpecials
            return named
        }
    }

    func episodeGroups(
        for seriesIDs: Set<String>, scope: ProfileScope, libraryID: String? = nil
    ) async -> [String: [Int: SeasonSummary]] {
        let lookups = seriesIDs.sorted().map { EpisodeGroupLookup(seriesID: $0, libraryID: libraryID) }
        let groups = await episodeGroups(for: lookups, scope: scope)
        return Dictionary(uniqueKeysWithValues: groups.map { ($0.key.seriesID, $0.value) })
    }

    private func episodeGroups(
        for lookups: [EpisodeGroupLookup], scope: ProfileScope
    ) async -> [EpisodeGroupLookup: [Int: SeasonSummary]] {
        guard !lookups.isEmpty, !Task.isCancelled else { return [:] }
        var seen = Set<EpisodeGroupLookup>()
        let unique = lookups.filter { seen.insert($0).inserted }
        return await withTaskGroup(of: (EpisodeGroupLookup?, [Int: SeasonSummary]?).self) { tasks in
            tasks.addTask {
                try? await Task.sleep(for: .seconds(2))
                return (nil, nil)
            }
            var pending = unique.makeIterator()
            for _ in 0..<4 {
                guard let lookup = pending.next() else { break }
                tasks.addTask { await (lookup, self.readEpisodeGroups(for: lookup, scope: scope)) }
            }
            var remaining = unique.count
            var results: [EpisodeGroupLookup: [Int: SeasonSummary]] = [:]
            for await (lookup, seasons) in tasks {
                guard let lookup, !Task.isCancelled else { break }
                results[lookup] = seasons
                remaining -= 1
                if remaining == 0 { break }
                if let next = pending.next() {
                    tasks.addTask { await (next, self.readEpisodeGroups(for: next, scope: scope)) }
                }
            }
            tasks.cancelAll()
            return results
        }
    }

    private func readEpisodeGroups(
        for lookup: EpisodeGroupLookup, scope: ProfileScope
    ) async -> [Int: SeasonSummary]? {
        var components = URLComponents(
            url: TitleRequestURL.seasons(seriesID: lookup.seriesID, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false)
        var query = [URLQueryItem(name: "include_artwork", value: "false")]
        if let libraryID = lookup.libraryID { query.append(URLQueryItem(name: "library_id", value: libraryID)) }
        components?.queryItems = query
        guard let url = components?.url,
              let list = try? await get(
                  url, scope: scope, decoding: SeasonList.self, operationName: "listSeriesSeasons", timeout: 2)
        else { return nil }
        return Dictionary(
            list.items.filter(\.hasSeasonNumber).map { ($0.seasonNumber, $0) },
            uniquingKeysWith: { first, _ in first })
    }
}
