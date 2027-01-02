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
    /// extra request. A card that cannot be completed stays as it was sent, and
    /// so does one still unread after `budget`: the list has already arrived,
    /// so a slow server must not keep it off the screen.
    func completingEpisodes(
        in page: BrowsePage, scope: ProfileScope, budget: Duration = .seconds(3)
    ) async throws -> BrowsePage {
        let incomplete = page.items.filter { $0.isEpisode && !$0.namesSeries }.map(\.id)
        guard !incomplete.isEmpty else { return page }
        let details = await episodeDetails(incomplete, scope: scope, budget: budget)
        try Task.checkCancellation()
        return BrowsePage(
            items: page.items.map { card in details[card.id].map(card.namingSeries(from:)) ?? card },
            nextCursor: page.nextCursor)
    }

    private enum EpisodeRead: Sendable {
        case detail(TitleDetail)
        case unavailable
        /// The server stopped answering, or the budget ran out.
        case stop
    }

    private func episodeDetails(
        _ ids: [String], scope: ProfileScope, budget: Duration
    ) async -> [String: TitleDetail] {
        await withTaskGroup(of: EpisodeRead.self) { group in
            group.addTask {
                try? await Task.sleep(for: budget)
                return .stop
            }
            var pending = ids.makeIterator()
            for _ in 0..<Self.episodeCompletionLimit {
                guard let id = pending.next() else { break }
                group.addTask { await self.readEpisode(id, scope: scope) }
            }
            var details: [String: TitleDetail] = [:]
            var remaining = ids.count
            reading: for await read in group {
                switch read {
                case .detail(let detail): details[detail.id] = detail
                case .unavailable: break
                case .stop: break reading
                }
                remaining -= 1
                if remaining == 0 { break }
                if let id = pending.next() {
                    group.addTask { await self.readEpisode(id, scope: scope) }
                }
            }
            group.cancelAll()
            return details
        }
    }

    private func readEpisode(_ id: String, scope: ProfileScope) async -> EpisodeRead {
        do {
            return .detail(try await item(itemID: id, scope, posterWidth: nil, backdropWidth: nil))
        } catch SiloAPIError.network {
            return .stop
        } catch {
            return .unavailable
        }
    }
}
