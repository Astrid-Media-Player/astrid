//
//  WebSessionController+PersonalState.swift
//  Astrid
//
//  The profile's personal actions that are not lists.
//

import Foundation

extension WebBridgeCommands {
    static let personalSupport = "personal.support"
    static let personalRemoveHistory = "personal.removeHistory"
    static let personalNotInterested = "personal.notInterested"
    static let personalLibraryPlayback = "personal.libraryPlayback"
    static let personalShuffle = "personal.shuffle"
    static let personalRequestsSearch = "personal.requestsSearch"
    static let personalRequests = "personal.requests"
    static let personalRequestCreate = "personal.requestCreate"
    static let personalRequestCancel = "personal.requestCancel"
    static let personalInbox = "personal.inbox"
    static let personalInboxRead = "personal.inboxRead"
    static let personalBoxSet = "personal.boxSet"
    static let personalHomeLayout = "personal.homeLayout"
    static let personalHomeLayoutSave = "personal.homeLayoutSave"
    static let personalHomeLayoutReset = "personal.homeLayoutReset"

    static let personal: Set<String> = [
        personalSupport, personalRemoveHistory, personalNotInterested, personalLibraryPlayback,
        personalShuffle, personalRequestsSearch, personalRequests, personalRequestCreate, personalRequestCancel,
        personalInbox, personalInboxRead, personalBoxSet, personalHomeLayout, personalHomeLayoutSave,
        personalHomeLayoutReset
    ]
}

extension WebSessionController {
    func handlePersonalCommand(_ command: String, _ payload: [String: WebJSON]?) async throws -> WebJSON? {
        switch command {
        case WebBridgeCommands.personalSupport:
            return try await WebJSON.encode(handlePersonalSupport(payload))
        case WebBridgeCommands.personalNotInterested:
            try await writePersonalState(payload, allowed: ["itemID"]) { client, itemID, _, scope in
                try await client.setNotInterested(true, itemID: itemID, scope)
            }
            return nil
        case WebBridgeCommands.personalRemoveHistory:
            try await writePersonalState(payload, allowed: ["itemID", "wholeShow"]) { client, itemID, fields, scope in
                try await client.removeFromHistory(
                    itemIDs: [itemID], wholeShow: fields["wholeShow"]?.boolValue() == true, scope)
            }
            return nil
        case WebBridgeCommands.personalShuffle:
            try await handleShuffle(payload)
            return nil
        case WebBridgeCommands.personalLibraryPlayback:
            return try await WebJSON.encode(handleLibraryPlayback(payload))
        case WebBridgeCommands.personalHomeLayout, WebBridgeCommands.personalHomeLayoutSave,
             WebBridgeCommands.personalHomeLayoutReset:
            return try await handleHomeLayoutCommand(command, payload)
        default:
            return try await handleRequestsCommand(command, payload)
        }
    }

    /// `personal.support`: which personal actions this profile may take.
    private func handlePersonalSupport(_ payload: [String: WebJSON]?) async throws -> PersonalStateSupport {
        _ = try Self.requireObject(payload, allowed: [])
        guard let scope = await homeModel?.scope() else { throw WebBridgeError(.internalError, "not on the home screen") }
        return await HomeClient().personalStateSupport(scope)
    }

    /// `personal.libraryPlayback`: the per-library audio and subtitle choices,
    /// after saving `changes` to one library when the payload carries them.
    private func handleLibraryPlayback(_ payload: [String: WebJSON]?) async throws -> LibraryPlaybackSettingsState {
        let fields = try Self.requireObject(payload, allowed: ["libraryID", "changes", "resetSubtitles", "libraryIDs"])
        guard let scope = await homeModel?.scope() else { throw WebBridgeError(.internalError, "not on the home screen") }
        let client = HomeClient()
        let ids = fields["libraryIDs"]?.arrayValue?.compactMap(\.stringValue) ?? []
        let capabilities = ids.isEmpty ? nil : try? await client.settingsContractCapabilities(scope)
        let canRead = capabilities?.supportsSubtitleFallback == true && capabilities?.supportsBatchedEffective == true
        let canReset = canRead && capabilities?.supportsBatchedWrites == true
        do {
            if fields["resetSubtitles"]?.boolValue() == true {
                guard canReset, fields["changes"] == nil else {
                    throw WebBridgeError.invalidPayload("subtitle reset unavailable")
                }
                try await client.resetLibrarySubtitles(Self.stringField(fields, "libraryID"), scope)
            } else if let changes = fields["changes"]?.objectValue {
                let id = try Self.stringField(fields, "libraryID")
                if let fallback = changes["subtitle_fallback_language"] {
                    guard canRead, changes.count == 1, fallback == .null || fallback.stringValue != nil else {
                        throw WebBridgeError.invalidPayload("fallback subtitle language unavailable")
                    }
                    try await client.setLibrarySubtitleFallback(fallback, libraryID: id, scope)
                } else if Set(changes.keys).isSubset(of: LibraryPlaybackPreference.fields) {
                    try await client.updateLibraryPlaybackPreference(libraryID: id, changes: changes, scope)
                } else {
                    throw WebBridgeError.invalidPayload("unknown library preference")
                }
            }
            async let items = client.libraryPlaybackPreferences(scope)
            let subtitles = canRead ? (try? await client.librarySubtitleSettings(ids, scope)) ?? [] : []
            return try await LibraryPlaybackSettingsState(
                items: items, subtitles: subtitles, canResetSubtitles: canReset)
        } catch let error as SiloAPIError {
            throw WebBridgeError(.internalError, LoadFailure.describe(error).message)
        }
    }

    /// The rating sources the administrator shows, or nil when the server does
    /// not say.
    func shownRatingSources() async -> Set<String>? {
        guard let scope = await homeModel?.scope() else { return nil }
        return try? await HomeClient().shownRatingSources(scope)
    }

    /// Runs one write for a card's title, then refreshes what it changes.
    private func writePersonalState(
        _ payload: [String: WebJSON]?, allowed: Set<String>,
        _ write: (HomeClient, String, [String: WebJSON], ProfileScope) async throws -> Void
    ) async throws {
        let fields = try Self.requireObject(payload, allowed: allowed)
        let itemID = try Self.stringField(fields, "itemID")
        guard let model = homeModel, let scope = await model.scope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        do {
            try await write(HomeClient(), itemID, fields, scope)
        } catch {
            throw WebBridgeError(.internalError, LoadFailure.describe(error).message)
        }
        if homeModel === model { watchedDidChange(itemID: itemID) }
    }

    /// The title page's rating and Not Interested. Answers the item whose
    /// recommendations changed.
    func applyPersonalAction(
        _ type: String, fields: [String: WebJSON], itemID: String, to model: TitleDetailModel,
        changes: inout TitleActionChanges
    ) async throws -> String? {
        switch type {
        case "rating":
            let rating = try Self.optionalInt(fields["value"] ?? .null, field: "value")
            guard rating.map((1 ... 10).contains) ?? true else {
                throw WebBridgeError.invalidPayload("\"value\" must be 1 to 10 or null")
            }
            changes.toast = await model.setRating(rating).toast
            changes.includesToast = true
            return nil
        case "notInterested":
            return await model.setNotInterested(try Self.boolField(fields, "value")) ? itemID : nil
        default:
            throw WebBridgeError.invalidPayload("unknown title action \"\(type)\"")
        }
    }
}
