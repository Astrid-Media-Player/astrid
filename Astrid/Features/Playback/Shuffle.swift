//
//  Shuffle.swift
//  Astrid
//
//  Silo keeps a shuffle: it picks each item, and the client says when one has
//  finished. The player is given the current pick and the one after it.
//

import Foundation

private nonisolated struct ShuffleItem: Decodable {
    let id: String
    private enum CodingKeys: String, CodingKey { case id = "content_id" }
}

private nonisolated struct ShuffleCapability: Decodable {
    let state: String
    let allowed: Bool
    let kinds: [String]
    private enum CodingKeys: String, CodingKey { case state, allowed, kinds = "scope_kinds" }
}

nonisolated struct Shuffle: Decodable, Equatable, Sendable {
    let id: String
    let currentID: String
    let nextID: String

    private enum CodingKeys: String, CodingKey { case id, current, next }

    init(id: String, currentID: String, nextID: String) {
        self.id = id
        self.currentID = currentID
        self.nextID = nextID
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        currentID = try container.decode(ShuffleItem.self, forKey: .current).id
        nextID = try container.decode(ShuffleItem.self, forKey: .next).id
    }

    /// A scope with one playable item names it twice.
    var queue: [String] { currentID == nextID ? [currentID] : [currentID, nextID] }
}

nonisolated enum ShuffleScopeKind: String, Codable, Sendable {
    case library, series, season
    case libraryCollection = "library_collection"
    case userCollection = "user_collection"
}

extension HomeClient {
    /// `getShuffleCapability`: the kinds of scope the profile may shuffle.
    func shuffleKinds(_ scope: ProfileScope) async -> [String] {
        let url = SiloRequestURL.make(path: "/api/v2/shuffles/capabilities", baseURL: scope.baseURL)
        guard let answer = try? await get(url, scope: scope, decoding: ShuffleCapability.self),
              answer.allowed, answer.state == "available" else { return [] }
        return answer.kinds
    }

    /// `createShuffle`.
    func createShuffle(kind: ShuffleScopeKind, id: String, _ scope: ProfileScope) async throws -> Shuffle {
        try await sendShuffle(
            path: "/api/v2/shuffles", body: ["scope": ["kind": kind.rawValue, "id": id]],
            operationName: "createShuffle", scope)
    }

    /// `advanceShuffle`: moves on from an item that finished. Silo ignores a
    /// repeat for an item that is no longer current.
    func advanceShuffle(_ shuffle: Shuffle, _ scope: ProfileScope) async throws -> Shuffle {
        try await sendShuffle(
            path: "/api/v2/shuffles/\(ProfileRequestURL.escapedSegment(shuffle.id))/advance",
            body: ["from_content_id": shuffle.currentID], operationName: "advanceShuffle", scope)
    }

    private func sendShuffle(
        path: String, body: some Encodable, operationName: String, _ scope: ProfileScope
    ) async throws -> Shuffle {
        let url = SiloRequestURL.make(path: path, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            body, method: "POST", url: url, context: .profile(scope), operationName: operationName)
        return try await sendJSONRequest(request, scope: scope, decoding: Shuffle.self, operationName: operationName)
    }
}
