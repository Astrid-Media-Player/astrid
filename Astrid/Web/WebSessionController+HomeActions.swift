//
//  WebSessionController+HomeActions.swift
//  Astrid
//
//  Card actions on the home page: dismissing a Continue Watching card and
//  toggling a card's favourite or watchlist flag.
//

import Foundation

extension WebSessionController {

    /// `home.dismiss`: hides a card from a home surface (Continue Watching or
    /// Next Up) per the documented `HomeDismissal` contract, then answers the
    /// refreshed page. A refusal is thrown with the server's own reason (HTTP
    /// status, problem code, detail and field errors) so the UI can show
    /// something meaningful instead of a generic message.
    func handleHomeDismiss(_ payload: [String: WebJSON]?) async throws -> WebHomeState {
        let fields = try Self.requireObject(payload, allowed: ["surface", "itemID"])
        let surface = try Self.stringField(fields, "surface")
        guard surface == "continue_watching" || surface == "next_up" else {
            throw WebBridgeError.invalidPayload("\"surface\" must be \"continue_watching\" or \"next_up\"")
        }
        let itemID = try Self.stringField(fields, "itemID")
        guard let model = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        let result = await SiloDiagnostics.withOperation("home.dismiss") {
            await model.dismiss(surface: surface, cardID: itemID)
        }
        switch result {
        case .dismissed:
            return homeState(model)
        case .failed(let failure):
            throw WebBridgeError(.internalError, failure.message)
        }
    }

    /// `home.toggleCard`: flips a card's favourite or watchlist flag for the
    /// acting profile. Answers what was asked and the flag's new value so the
    /// screen that asked can re-read its own list (Home, a library, a grid).
    ///
    /// The card may come from any screen — the watchlist grid, a library
    /// listing, search — not only a Home row. Callers that already know the
    /// value the flag should take (the card menu flips the flag it shows) pass
    /// it as `value`; without it the card's current state is read first. A
    /// confirmed watchlist change drops the cached watchlist grid so the next
    /// read lists the server's current watchlist.
    func handleHomeToggleCard(_ payload: [String: WebJSON]?) async throws -> WebCardToggleResult {
        let fields = try Self.requireObject(payload, allowed: ["kind", "itemID", "value"])
        let kind = try Self.stringField(fields, "kind")
        guard ["favorite", "watchlist", "watched"].contains(kind) else {
            throw WebBridgeError.invalidPayload("unknown card action \"\(kind)\"")
        }
        let itemID = try Self.stringField(fields, "itemID")
        guard let model = homeModel else { throw WebBridgeError(.internalError, "not on the home screen") }
        let result: Bool?
        if kind == "watched" {
            let watched = try Self.boolField(fields, "value")
            guard let scope = await model.scope() else { throw WebBridgeError.invalidPayload("No profile") }
            try await HomeClient().setWatched(watched, itemID: itemID, scope)
            result = watched
            if homeModel === model {
                watchedDidChange(itemID: itemID)
            }
        } else if kind == "favorite" {
            if let value = fields["value"]?.boolValue() {
                result = await model.setFavorite(value, cardID: itemID)
            } else {
                result = await model.toggleFavorite(cardID: itemID)
            }
        } else if let value = fields["value"]?.boolValue() {
            result = await model.setWatchlist(value, cardID: itemID)
        } else {
            result = await model.toggleWatchlist(cardID: itemID)
        }
        if kind == "watchlist", result != nil {
            // The confirmed write changed the profile's watchlist: the cached
            // watchlist grid would still show a removed item (or miss an
            // added one), so the next read of that page comes from the server.
            watchlistDidChange()
        }
        if kind == "favorite", result != nil {
            // The same for favourites: a confirmed change makes the cached
            // favourites grid stale, so the next read comes from the server.
            favoritesDidChange()
        }
        return WebCardToggleResult(
            kind: kind,
            itemID: itemID,
            accepted: result != nil,
            added: result,
            failureMessage: result == nil ? model.takeCardFailure(cardID: itemID)?.message : nil
        )
    }
}
