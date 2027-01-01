//
//  PersonalState.swift
//  Astrid
//
//  What a profile says about a title besides its lists: a star rating, Not
//  Interested, and removing it from the watch history.
//

import Foundation

/// Which of these the server offers this profile.
nonisolated struct PersonalStateSupport: Codable, Equatable, Sendable {
    let ratings: Bool
    let notInterested: Bool
    /// The kinds of scope the profile may shuffle.
    var shuffle: [String] = []
    var requests = false
    var inbox = false
}

nonisolated protocol PersonalStateWriting: Sendable {
    /// `setRating` / `deleteRating`: 1 to 10, or nil to remove it.
    func setRating(_ rating: Int?, itemID: String, _ scope: ProfileScope) async throws
    /// `markNotInterested` / `unmarkNotInterested`: a film or series only.
    func setNotInterested(_ value: Bool, itemID: String, _ scope: ProfileScope) async throws
}

private nonisolated struct FeatureCapability: Decodable {
    let state: String
    let allowed: Bool
}

private nonisolated struct InboxCapability: Decodable, Sendable {
    struct Channel: Decodable, Sendable { let enabled: Bool }

    let allowed: Bool
    let channel: Channel
    var isOffered: Bool { allowed && channel.enabled }
    private enum CodingKeys: String, CodingKey { case allowed, channel = "in_app" }
}

private nonisolated struct RatingSources: Decodable {
    struct Source: Decodable { let source: String }

    let sources: [Source]
}

extension HomeClient: PersonalStateWriting {
    /// A server without a capability route does not offer the feature.
    func personalStateSupport(_ scope: ProfileScope) async -> PersonalStateSupport {
        func offers(_ name: String) async -> Bool {
            let url = SiloRequestURL.make(path: "/api/v2/capabilities/\(name)", baseURL: scope.baseURL)
            let answer = try? await get(url, scope: scope, decoding: FeatureCapability.self)
            return answer?.allowed == true && answer?.state == "available"
        }
        async let ratings = offers("ratings")
        async let notInterested = offers("not-interested")
        async let shuffle = shuffleKinds(scope)
        async let requests = try? requestsStatus(scope)
        async let inbox = try? get(
            SiloRequestURL.make(path: "/api/v2/notifications/capabilities", baseURL: scope.baseURL),
            scope: scope, decoding: InboxCapability.self)
        return await PersonalStateSupport(
            ratings: ratings, notInterested: notInterested, shuffle: shuffle,
            requests: requests?.requestsEnabled == true, inbox: inbox?.isOffered == true)
    }

    /// `getRatingsCapability`: which rating sources title pages show.
    func shownRatingSources(_ scope: ProfileScope) async throws -> Set<String> {
        let url = SiloRequestURL.make(path: "/api/v2/capabilities/ratings", baseURL: scope.baseURL)
        return Set(try await get(url, scope: scope, decoding: RatingSources.self).sources.map(\.source))
    }

    func setRating(_ rating: Int?, itemID: String, _ scope: ProfileScope) async throws {
        let url = TitleRequestURL.rating(itemID: itemID, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = rating == nil ? "DELETE" : "PUT"
        if let rating {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try diagnostics.encodeBody(
                ["rating": rating], method: "PUT", url: url, context: .profile(scope), operationName: "setRating")
        }
        try await sendWithoutResponse(request, scope: scope, operationName: rating == nil ? "deleteRating" : "setRating")
    }

    func setNotInterested(_ value: Bool, itemID: String, _ scope: ProfileScope) async throws {
        var request = URLRequest(url: TitleRequestURL.notInterested(itemID: itemID, baseURL: scope.baseURL))
        request.httpMethod = value ? "PUT" : "DELETE"
        try await sendWithoutResponse(
            request, scope: scope, operationName: value ? "markNotInterested" : "unmarkNotInterested")
    }

    /// `removeHistoryEntries`. Never repeated on a lost answer: a second
    /// removal could take a viewing that happened in between.
    func removeFromHistory(itemIDs: [String], wholeShow: Bool, _ scope: ProfileScope) async throws {
        let url = SiloRequestURL.make(path: "/api/v2/history/remove", baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            ["targets": itemIDs.map { ["content_id": $0, "scope": wholeShow ? "show" : "item"] }],
            method: "POST", url: url, context: .profile(scope), operationName: "removeHistoryEntries")
        try await sendWithoutResponse(request, scope: scope, operationName: "removeHistoryEntries")
    }
}

extension TitleDetailModel {
    /// Rates the title from 1 to 10, or removes the rating with nil.
    func setRating(_ rating: Int?) async -> ActionResult {
        guard !isApplyingAction else {
            return ActionResult(changed: false, toast: .rating(.busy))
        }
        var result = await writePersonalState { client, scope in
            try await client.setRating(rating, itemID: itemID, scope)
        } apply: { $0.userRating = rating }
        if result.changed {
            result.toast = .rating(rating.map(RatingToast.saved) ?? .removed)
        }
        return result
    }

    @discardableResult
    func setNotInterested(_ value: Bool) async -> Bool {
        let result = await writePersonalState { client, scope in
            try await client.setNotInterested(value, itemID: itemID, scope)
        } apply: { $0.viewerState.isNotInterested = value }
        if let feedback = result.toast { toast = feedback }
        return result.changed
    }

    private func writePersonalState(
        _ write: (any PersonalStateWriting, ProfileScope) async throws -> Void,
        apply: (inout TitleDetail) -> Void
    ) async -> ActionResult {
        guard detail != nil, let writer = client as? any PersonalStateWriting, beginTitleAction() else {
            return ActionResult(changed: false, toast: nil)
        }
        defer { endTitleAction() }
        guard let scope = await scope() else {
            return ActionResult(changed: false, toast: .failed(LoadFailure(kind: .signedOut)))
        }
        do {
            try await write(writer, scope)
            if var current = detail {
                apply(&current)
                detail = current
            }
            return ActionResult(changed: true, toast: nil)
        } catch {
            return ActionResult(changed: false, toast: .failed(Self.failure(for: error)))
        }
    }
}
