//
//  WebSessionController+Requests.swift
//  Astrid
//
//  Media requests, the notification inbox and a title's box set.
//

import Foundation

nonisolated struct WebRequestableTitle: Encodable, Sendable {
    let mediaType: String
    let tmdbID: Int
    let title: String
    let year: Int?
    let overview: String
    /// The title is already in the library.
    let itemID: String?
    let requestable: Bool
    let requested: Bool
}

nonisolated struct WebMediaRequest: Encodable, Sendable {
    let id: String
    let title: String
    let year: Int?
    let state: String
    let reason: String?
    let itemID: String?
}

nonisolated struct WebInboxItem: Encodable, Sendable {
    let id: String
    let type: String
    let createdAt: String
    let isRead: Bool
    /// "Severance · S1 E2 · Half Loop", or empty for a notice about no title.
    let subject: String
    let itemID: String?
}

nonisolated struct WebInbox: Encodable, Sendable {
    let items: [WebInboxItem]
    let cutoff: String
}

nonisolated struct WebBoxSet: Encodable, Sendable {
    let title: String
    let items: [WebCatalogCard]
}

extension WebSessionController {
    func handleRequestsCommand(_ command: String, _ payload: [String: WebJSON]?) async throws -> WebJSON? {
        let fields = payload ?? [:]
        guard let scope = await homeModel?.scope() else { throw WebBridgeError(.internalError, "not on the home screen") }
        let client = HomeClient()
        do {
            switch command {
            case WebBridgeCommands.personalInbox:
                return try await WebJSON.encode(WebInbox(client.inbox(scope)))
            case WebBridgeCommands.personalInboxRead:
                try await client.markInboxRead(through: Self.stringField(fields, "cutoff"), scope)
            case WebBridgeCommands.personalBoxSet:
                let set = try await client.boxSet(itemID: Self.stringField(fields, "itemID"), scope)
                return try set.map { set in
                    try WebJSON.encode(WebBoxSet(
                        title: set.title, items: set.items.map { WebFeatureMapper.card($0, baseURL: scope.baseURL) }))
                }
            default:
                return try await handleMediaRequest(command, fields, client, scope)
            }
            return nil
        } catch let error as SiloAPIError {
            // Silo says why: a limit reached, or a title already requested.
            throw WebBridgeError(.internalError, AccountPreferencesModel.describeWriteFailure(error))
        }
    }

    private func handleMediaRequest(
        _ command: String, _ fields: [String: WebJSON], _ client: HomeClient, _ scope: ProfileScope
    ) async throws -> WebJSON? {
        switch command {
        case WebBridgeCommands.personalRequestsSearch:
            let found = try await client.searchRequests(try Self.stringField(fields, "query"), scope)
            return try WebJSON.encode(found.map(WebRequestableTitle.init))
        case WebBridgeCommands.personalRequests:
            return try await WebJSON.encode(client.myRequests(scope).map(WebMediaRequest.init))
        case WebBridgeCommands.personalRequestCreate:
            let type = try Self.stringField(fields, "mediaType")
            guard ["movie", "series"].contains(type) else { throw WebBridgeError.invalidPayload("unknown media type") }
            try await client.createRequest(
                mediaType: type, tmdbID: Self.intField(fields, "tmdbID"),
                title: Self.stringField(fields, "title"),
                year: Self.optionalInt(fields["year"] ?? .null, field: "year"), scope)
        case WebBridgeCommands.personalRequestCancel:
            try await client.cancelRequest(id: Self.stringField(fields, "id"), scope)
        default:
            throw WebBridgeError(.unknownCommand, "unknown command \"\(command)\"")
        }
        return nil
    }
}

private nonisolated extension WebRequestableTitle {
    init(_ title: RequestableTitle) {
        self.init(
            mediaType: title.mediaType, tmdbID: title.tmdbID, title: title.title, year: title.year,
            overview: title.overview ?? "", itemID: title.libraryContentID.flatMap { $0.isEmpty ? nil : $0 },
            requestable: title.request.requestable, requested: title.request.requestedByViewer)
    }
}

private nonisolated extension WebMediaRequest {
    init(_ request: MediaRequest) {
        self.init(
            id: request.id, title: request.title, year: request.year, state: request.state,
            reason: request.outcomeReason, itemID: request.libraryContentID.flatMap { $0.isEmpty ? nil : $0 })
    }
}

private nonisolated extension WebInbox {
    init(_ inbox: Inbox) {
        self.init(items: inbox.items.map { item in
            let numbering = item.seasonNumber.flatMap { season in
                item.episodeNumber.map { "S\(season) E\($0)" }
            }
            return WebInboxItem(
                id: item.id, type: item.type, createdAt: item.createdAt, isRead: item.readAt != nil,
                subject: [item.seriesTitle, numbering, item.episodeTitle]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                itemID: [item.episodeID, item.seriesID].compactMap { $0 }.first { !$0.isEmpty })
        }, cutoff: inbox.readCutoff)
    }
}
