//
//  HomeClient+EpisodeGroups.swift
//  Astrid
//

import Foundation

extension HomeClient {
    /// Episode cards carry a series ID and a group number. Look up each parent
    /// once for this page, with limited concurrency and no artwork preparation.
    func namingEpisodeGroups(
        in cards: [CatalogCard], scope: ProfileScope, libraryID: String? = nil
    ) async -> [CatalogCard] {
        let seriesIDs = Set(cards.compactMap { card -> String? in
            guard card.isEpisode, card.seasonNumber != nil, let id = card.seriesID, !id.isEmpty else { return nil }
            return id
        })
        guard !seriesIDs.isEmpty else { return cards }

        let groups = await episodeGroups(for: seriesIDs, scope: scope, libraryID: libraryID)
        return cards.map { card in
            guard card.isEpisode, let id = card.seriesID, let number = card.seasonNumber,
                  let group = groups[id]?[number] else { return card }
            var named = card
            named.episodeGroupTitle = group.title
            named.episodeGroupIsSpecials = group.isSpecials
            return named
        }
    }

    func episodeGroups(
        for seriesIDs: Set<String>, scope: ProfileScope, libraryID: String? = nil
    ) async -> [String: [Int: SeasonSummary]] {
        await withTaskGroup(of: (String?, [Int: SeasonSummary]?).self) { tasks in
            guard !seriesIDs.isEmpty else { return [:] }
            tasks.addTask {
                try? await Task.sleep(for: .seconds(2))
                return (nil, nil)
            }
            var pending = seriesIDs.sorted().makeIterator()
            for _ in 0..<4 {
                guard let id = pending.next() else { break }
                tasks.addTask { await (id, self.readEpisodeGroups(seriesID: id, scope: scope, libraryID: libraryID)) }
            }
            var remaining = seriesIDs.count
            var results: [String: [Int: SeasonSummary]] = [:]
            for await (id, seasons) in tasks {
                guard let id, !Task.isCancelled else { break }
                results[id] = seasons
                remaining -= 1
                if remaining == 0 { break }
                if let next = pending.next() {
                    tasks.addTask { await (next, self.readEpisodeGroups(seriesID: next, scope: scope, libraryID: libraryID)) }
                }
            }
            tasks.cancelAll()
            return results
        }
    }

    private func readEpisodeGroups(
        seriesID: String, scope: ProfileScope, libraryID: String?
    ) async -> [Int: SeasonSummary]? {
        var components = URLComponents(
            url: TitleRequestURL.seasons(seriesID: seriesID, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false)
        var query = [URLQueryItem(name: "include_artwork", value: "false")]
        if let libraryID { query.append(URLQueryItem(name: "library_id", value: libraryID)) }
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
