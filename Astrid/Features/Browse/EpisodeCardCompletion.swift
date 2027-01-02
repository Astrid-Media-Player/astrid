//
//  EpisodeCardCompletion.swift
//  Astrid
//

import Foundation

extension HomeClient {
    /// How many of a page's episodes are read at once.
    private static let episodeCompletionLimit = 6

    /// A favourites or watchlist page whose episodes name their show and group.
    func namedPersonalList(_ page: BrowsePage, scope: ProfileScope) async throws -> BrowsePage {
        let complete = try await completingEpisodes(in: page, scope: scope)
        let items = await namingEpisodeGroups(in: complete.items, scope: scope)
        try Task.checkCancellation()
        return BrowsePage(items: items, nextCursor: complete.nextCursor)
    }

    /// Names the show on episode cards a personal list sent without one.
    ///
    /// Servers before silo-server#5415 send favourite and watchlist episodes
    /// with only their own title. `getCatalogItem` names the show on those
    /// servers, which do not have the batch read. A complete page costs no
    /// extra request. A card that cannot be completed stays as it was sent.
    private func completingEpisodes(in page: BrowsePage, scope: ProfileScope) async throws -> BrowsePage {
        let incomplete = page.items.filter { $0.isEpisode && !$0.namesSeries }.map(\.id)
        guard !incomplete.isEmpty else { return page }
        var details: [String: TitleDetail] = [:]
        for start in stride(from: 0, to: incomplete.count, by: Self.episodeCompletionLimit) {
            let ids = incomplete[start..<min(start + Self.episodeCompletionLimit, incomplete.count)]
            let reads = await withTaskGroup(of: (String, Result<TitleDetail, any Error>).self) { group in
                for id in ids {
                    group.addTask {
                        do {
                            return (id, .success(try await self.item(
                                itemID: id, scope, posterWidth: nil, backdropWidth: nil)))
                        } catch {
                            return (id, .failure(error))
                        }
                    }
                }
                return await group.reduce(into: []) { $0.append($1) }
            }
            try Task.checkCancellation()
            var isUnreachable = false
            for (id, read) in reads {
                switch read {
                case .success(let detail): details[id] = detail
                case .failure(SiloAPIError.network): isUnreachable = true
                case .failure: break
                }
            }
            // The list itself arrived. Do not hold it for a server that stopped answering.
            if isUnreachable { break }
        }
        return BrowsePage(
            items: page.items.map { card in details[card.id].map(card.namingSeries(from:)) ?? card },
            nextCursor: page.nextCursor)
    }
}
