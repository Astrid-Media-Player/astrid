//
//  WebSessionController+BulkEdit.swift
//  Astrid
//
//  Changes made to many selected titles at once: what the server offers, and
//  one command that applies a change and reports which titles took it.
//

import Foundation

extension WebBridgeCommands {
    static let bulkSupport = "bulk.support"
    static let bulkApply = "bulk.apply"

    static let bulk: Set<String> = [bulkSupport, bulkApply]
}

/// `bulk.support`: the actions a selection may offer.
nonisolated struct WebBulkSupport: Codable, Equatable, Sendable {
    static let schemaVersion = "bulk.support.v1"
    /// Each refreshed title is a job of its own that Astrid follows to its end.
    static let refreshLimit = 25

    var schema = schemaVersion
    let watched: Bool
    let favorites: Bool
    let watchlist: Bool
    let collections: Bool
    /// The card kinds Silo can mark watched.
    var watchedKinds = ["movie", "episode", "audiobook", "season", "series"]
    /// The most titles one metadata refresh may name.
    var refreshLimit = Self.refreshLimit
}

/// `bulk.apply`: History returns a batch result instead of per-title lists.
nonisolated struct WebBulkResult: Codable, Equatable, Sendable {
    static let schemaVersion = "bulk.result.v1"

    var schema = schemaVersion
    var historyRemoval: HistoryRemovalResult?
    let changedIDs: [String]
    let failedIDs: [String]
    /// Why the first title that did not change was refused.
    let message: String?
}

extension WebSessionController {
    func handleBulkCommand(_ command: String, _ payload: [String: WebJSON]?) async throws -> WebJSON? {
        switch command {
        case WebBridgeCommands.bulkSupport:
            return try await WebJSON.encode(handleBulkSupport(payload))
        case WebBridgeCommands.bulkApply:
            return try await WebJSON.encode(handleBulkApply(payload))
        default:
            throw WebBridgeError(.unknownCommand, "unknown command \"\(command)\"")
        }
    }

    func handleBulkSupport(_ payload: [String: WebJSON]?) async throws -> WebBulkSupport {
        _ = try Self.requireObject(payload, allowed: [])
        guard let scope = await homeModel?.scope() else { throw WebBridgeError(.internalError, "not on the home screen") }
        let support = await (bulkTitleEditor ?? HomeClient()).bulkTitleSupport(scope)
        return WebBulkSupport(
            watched: support.watched, favorites: support.favorites,
            watchlist: support.watchlist, collections: support.collections)
    }

    /// `bulk.apply`: makes one change to every title in `itemIDs`.
    func handleBulkApply(_ payload: [String: WebJSON]?) async throws -> WebBulkResult {
        let fields = try Self.requireObject(payload, allowed: ["action", "itemIDs", "value", "collectionID"])
        let action = try Self.stringField(fields, "action")
        let itemIDs = try Self.bulkItemIDs(fields)
        if action == "refreshMetadata" { return try await refreshMetadata(of: itemIDs) }

        let edit = try Self.bulkEdit(action, fields)
        guard let model = homeModel, let scope = await model.scope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let outcome = await SiloDiagnostics.withOperation("bulk.apply") {
            await BulkTitleEditor.apply(edit, itemIDs: itemIDs, with: bulkTitleEditor ?? HomeClient(), scope)
        }
        // Another profile may have been chosen while the server worked.
        if homeModel === model {
            await bulkEditDidChange(edit, itemIDs: edit == .removeFromHistory ? itemIDs : outcome.changedIDs)
        }
        return WebBulkResult(
            historyRemoval: outcome.historyRemoval, changedIDs: outcome.changedIDs, failedIDs: outcome.failedIDs, message: outcome.message)
    }

    private static func bulkItemIDs(_ fields: [String: WebJSON]) throws -> [String] {
        guard let values = fields["itemIDs"]?.arrayValue else {
            throw WebBridgeError.invalidPayload("\"itemIDs\" must be an array")
        }
        var seen = Set<String>()
        let itemIDs = values.compactMap(\.stringValue).filter { !$0.isEmpty && seen.insert($0).inserted }
        guard !itemIDs.isEmpty, itemIDs.count == values.count else {
            throw WebBridgeError.invalidPayload("\"itemIDs\" must hold different, non-empty strings")
        }
        return itemIDs
    }

    private static func bulkEdit(_ action: String, _ fields: [String: WebJSON]) throws -> BulkTitleEdit {
        switch action {
        case "watched": .watched(try boolField(fields, "value"))
        case "favorite": .favorite(try boolField(fields, "value"))
        case "watchlist": .watchlist(try boolField(fields, "value"))
        case "collection":
            .collection(id: try stringField(fields, "collectionID"), isMember: try boolField(fields, "value"))
        case "removeFromHistory": .removeFromHistory
        default: throw WebBridgeError.invalidPayload("unknown bulk action \"\(action)\"")
        }
    }

    /// Brings Astrid's own copies in line with the server, including after an uncertain removal.
    private func bulkEditDidChange(_ edit: BulkTitleEdit, itemIDs: [String]) async {
        guard let first = itemIDs.first else { return }
        switch edit {
        case .watched, .removeFromHistory:
            // One announcement re-reads the visible page for all of them.
            watchedDidChange(itemID: first)
        case .favorite(let value):
            homeModel?.applyConfirmedFlags(favorite: value, inWatchlist: nil, cardIDs: Set(itemIDs))
            for itemID in itemIDs { propagateConfirmedFavorite(itemID: itemID, isFavorite: value) }
            favoritesDidChange()
        case .watchlist(let value):
            homeModel?.applyConfirmedFlags(favorite: nil, inWatchlist: value, cardIDs: Set(itemIDs))
            for itemID in itemIDs { propagateConfirmedWatchlist(itemID: itemID, inWatchlist: value) }
            watchlistDidChange()
        case .collection(let id, _):
            await collectionEditors["user/\(id)"]?.reload()
            await collectionsDidChange()
        }
    }

    /// Starts one refresh job per title. A title that is already refreshing
    /// counts as started.
    private func refreshMetadata(of itemIDs: [String]) async throws -> WebBulkResult {
        guard itemIDs.count <= WebBulkSupport.refreshLimit else {
            throw WebBridgeError.invalidPayload("too many titles to refresh")
        }
        let model = itemRefreshModelIfNeeded()
        var started: [String] = []
        var failed: [String] = []
        var message: String?
        for itemID in itemIDs {
            switch await model.refresh(itemID) {
            case .accepted, .alreadyInProgress:
                started.append(itemID)
            case .failed(let reason):
                failed.append(itemID)
                message = message ?? reason
            }
        }
        return WebBulkResult(changedIDs: started, failedIDs: failed, message: message)
    }
}
