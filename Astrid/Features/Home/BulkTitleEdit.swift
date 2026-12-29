//
//  BulkTitleEdit.swift
//  Astrid
//
//  One change made to many selected titles, through Silo's documented
//  multi-title operations. History reports only a batch result. The
//  other operations report which groups changed.
//

import Foundation

/// A change that one request can make to many titles.
nonisolated enum BulkTitleEdit: Equatable, Sendable {
    /// `patchWatched`.
    case watched(Bool)
    /// `patchFavorites`.
    case favorite(Bool)
    /// `patchWatchlist`.
    case watchlist(Bool)
    /// `patchCollectionItems`, on the profile's own manual collection.
    case collection(id: String, isMember: Bool)
    /// `removeHistoryEntries`, for each title itself and never its whole show.
    case removeFromHistory
}

/// History has no per-target acknowledgement, even for a successful request.
nonisolated enum HistoryRemovalResult: String, Codable, Sendable {
    case updated, notFound, unconfirmed
}

/// Which multi-title changes the server offers this profile.
nonisolated struct BulkTitleSupport: Equatable, Sendable {
    var watched = false
    var favorites = false
    var watchlist = false
    var collections = false
}

/// What happened to every title in a selection.
nonisolated struct BulkTitleOutcome: Equatable, Sendable {
    var historyRemoval: HistoryRemovalResult?
    var changedIDs: [String] = []
    var failedIDs: [String] = []
    /// Why the first refused title was refused.
    var message: String?
}

nonisolated protocol BulkTitleEditing: Sendable {
    func bulkTitleSupport(_ scope: ProfileScope) async -> BulkTitleSupport
    /// Makes one change to titles that fit in a single request.
    func applyBulkEdit(_ edit: BulkTitleEdit, itemIDs: [String], _ scope: ProfileScope) async throws
}

nonisolated enum BulkTitleEditor {
    /// The documented cap of `patchWatched`, `patchFavorites` and
    /// `patchWatchlist`. Collections accept more, but use the same groups.
    static let requestLimit = 100
    /// How many extra requests may be spent finding the titles that made Silo
    /// refuse a group.
    static let splitLimit = 40

    /// Makes `edit` to every title and says which ones changed.
    ///
    /// Silo refuses a whole group for one title that is gone, hidden or of the
    /// wrong kind. That group is halved until the title is found, so the others
    /// still change.
    static func apply(
        _ edit: BulkTitleEdit, itemIDs: [String], with client: any BulkTitleEditing, _ scope: ProfileScope
    ) async -> BulkTitleOutcome {
        // Silo chooses a cutoff per POST. Send the snapshot once, without
        // splitting, retrying or inferring which targets were accessible.
        if edit == .removeFromHistory {
            do {
                try await client.applyBulkEdit(edit, itemIDs: itemIDs, scope)
                return BulkTitleOutcome(historyRemoval: .updated)
            } catch SiloAPIError.problem(let problem) where problem.status == 404 {
                return BulkTitleOutcome(historyRemoval: .notFound)
            } catch SiloAPIError.malformedProblem(404) {
                return BulkTitleOutcome(historyRemoval: .notFound)
            } catch {
                return BulkTitleOutcome(historyRemoval: .unconfirmed)
            }
        }
        var pending = stride(from: 0, to: itemIDs.count, by: requestLimit).map {
            Array(itemIDs[$0..<min($0 + requestLimit, itemIDs.count)])
        }
        var outcome = BulkTitleOutcome()
        var splits = 0
        while !pending.isEmpty {
            let group = pending.removeFirst()
            do {
                try await client.applyBulkEdit(edit, itemIDs: group, scope)
                outcome.changedIDs += group
            } catch {
                if group.count > 1, splits < splitLimit, refusesTitles(error) {
                    splits += 2
                    let middle = group.count / 2
                    pending.insert(contentsOf: [Array(group[..<middle]), Array(group[middle...])], at: 0)
                    continue
                }
                outcome.failedIDs += group
                if outcome.message == nil { outcome.message = message(for: error) }
                // Without a server or a session, the rest would fail the same way.
                if !isAnswer(error) {
                    outcome.failedIDs += pending.flatMap(\.self)
                    break
                }
            }
        }
        return outcome
    }

    /// `404` for a title this profile cannot see, `422` for one the change does
    /// not suit or a group that covers too many episodes.
    private static func refusesTitles(_ error: any Error) -> Bool {
        guard case SiloAPIError.problem(let problem) = error else { return false }
        return problem.status == 404 || problem.status == 422
    }

    private static func isAnswer(_ error: any Error) -> Bool {
        switch error {
        case SiloAPIError.problem(let problem): problem.status != 401
        case SiloAPIError.malformedProblem: true
        default: false
        }
    }

    private static func message(for error: any Error) -> String {
        if case SiloAPIError.problem(let problem) = error {
            if problem.status == 404 { return L10n.string("The server can't find them, or this profile can't open them.") }
            if let reason = problem.errors.first?.detail, !reason.isEmpty { return reason }
        }
        return LoadFailure.describe(error).message
    }
}

private nonisolated struct PersonalListsCapability: Decodable {
    let state: String
    let allowed: Bool
    let favorites: Bool?
    let watchlist: Bool?

    private enum CodingKeys: String, CodingKey {
        case state, allowed
        case favorites = "batch_favorites"
        case watchlist = "batch_watchlist"
    }
}

private nonisolated struct WatchedCapability: Decodable {
    let state: String
    let allowed: Bool
    let watched: Bool?

    private enum CodingKeys: String, CodingKey {
        case state, allowed
        case watched = "batch_watched"
    }
}

extension HomeClient: BulkTitleEditing {
    /// A server that does not advertise an operation does not offer it.
    func bulkTitleSupport(_ scope: ProfileScope) async -> BulkTitleSupport {
        @Sendable func read<Value: Decodable & Sendable>(_ path: String, _ type: Value.Type) async -> Value? {
            try? await get(SiloRequestURL.make(path: path, baseURL: scope.baseURL), scope: scope, decoding: type)
        }
        async let listsAnswer = read("/api/v2/capabilities/personal-lists", PersonalListsCapability.self)
        async let watchedAnswer = read("/api/v2/progress/capabilities", WatchedCapability.self)
        async let collectionsAnswer = try? collectionCapabilities(scope)
        let (lists, watched, collections) = await (listsAnswer, watchedAnswer, collectionsAnswer)
        let offersLists = lists?.allowed == true && lists?.state == "available"
        return BulkTitleSupport(
            watched: watched?.allowed == true && watched?.state == "available" && watched?.watched == true,
            favorites: offersLists && lists?.favorites == true,
            watchlist: offersLists && lists?.watchlist == true,
            collections: collections?.isAvailable == true && collections?.itemsBatch == true
                && (collections?.maxItemsPerPatch ?? BulkTitleEditor.requestLimit) >= BulkTitleEditor.requestLimit
        )
    }

    func applyBulkEdit(_ edit: BulkTitleEdit, itemIDs: [String], _ scope: ProfileScope) async throws {
        switch edit {
        case .watched(let value):
            try await patch(
                "/api/v2/watched", [value ? "watched" : "unwatched": itemIDs], "patchWatched", scope)
        case .favorite(let value):
            try await patch(
                "/api/v2/favorites", [value ? "add" : "remove": itemIDs], "patchFavorites", scope)
        case .watchlist(let value):
            try await patch(
                "/api/v2/watchlist", [value ? "add" : "remove": itemIDs], "patchWatchlist", scope)
        case .collection(let id, let isMember):
            try await patch(
                "/api/v2/collections/\(encodedCollectionID(id))/items",
                [isMember ? "add" : "remove": itemIDs], "patchCollectionItems", scope)
        case .removeFromHistory:
            try await removeFromHistory(itemIDs: itemIDs, wholeShow: false, scope)
        }
    }

    private func patch(
        _ path: String, _ body: [String: [String]], _ operationName: String, _ scope: ProfileScope
    ) async throws {
        let url = SiloRequestURL.make(path: path, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            body, method: "PATCH", url: url, context: .profile(scope), operationName: operationName)
        try await sendWithoutResponse(request, scope: scope, operationName: operationName)
    }
}
