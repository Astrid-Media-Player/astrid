//
//  WrappedModel.swift
//  Astrid
//
//  Reads Silo Wrapped and keeps track of the seasonal invitation.
//

import Foundation

/// What the interface may offer. Mirrored in Frontend/src/bridge/types.ts.
nonisolated struct WebWrappedState: Codable, Equatable, Sendable {
    let available: Bool
    /// The recap to open first: the season's, or this year's outside it.
    var year: Int?
    /// The toolbar offers this edition until the viewer dismisses it.
    var showPresent = false
    /// The recap the viewer may be invited to now.
    var invitationYear: Int?
}

nonisolated struct WebWrappedReport: Codable, Equatable, Sendable {
    let report: WrappedReport
    let hasEarlierYear: Bool
    let hasLaterYear: Bool
}

/// `WrappedInvitationCommand`: the body both invitation actions send.
private nonisolated struct InvitationCommand: Encodable {
    let year: Int
    let timeZone: String
    let action: String

    private enum CodingKeys: String, CodingKey {
        case year, action
        case timeZone = "tz"
    }
}

/// Lives as long as the session controller, because Silo awards an invitation
/// once. A prompt won for a profile must survive the page behind it reloading.
@MainActor
final class WrappedModel {
    private struct ProfileKey: Hashable {
        let baseURL: URL
        let profileID: String

        init(_ scope: ProfileScope) {
            baseURL = scope.baseURL
            profileID = scope.profileID
        }
    }

    private struct InvitationKey: Hashable {
        let profile: ProfileKey
        let year: Int
    }

    private enum Invitation {
        /// Claimed once. The task's value is whether Silo awarded the prompt.
        case claimed(Task<Bool, Never>)
        /// Answered, or retired by opening the recap.
        case settled
    }

    private struct InvitationAnswer: Decodable {
        let state: String
    }

    private let client: HomeClient
    private let preferences: UserDefaults
    private let now: () -> Date
    private let timeZone: () -> TimeZone
    private var invitingProfiles: Set<ProfileKey> = []
    private var invitations: [InvitationKey: Invitation] = [:]

    init(
        client: HomeClient = HomeClient(),
        preferences: UserDefaults = .standard,
        now: @escaping () -> Date = { .now },
        timeZone: @escaping () -> TimeZone = { .current }
    ) {
        self.client = client
        self.preferences = preferences
        self.now = now
        self.timeZone = timeZone
    }

    private var currentYear: Int { WrappedYear.current(on: now(), timeZone: timeZone()) }
    private var invitedYear: Int? { WrappedYear.invited(on: now(), timeZone: timeZone()) }

    // The toolbar preference belongs to this Mac. It never answers a Silo invitation.
    private func dismissalKey(_ scope: ProfileScope) -> String {
        "wrapped.dismissedYear.\(scope.baseURL.absoluteString)#\(scope.profileID)"
    }

    func dismissPresent(year: Int, _ scope: ProfileScope) throws {
        guard year == invitedYear else {
            throw WebBridgeError.invalidPayload("expected the current Wrapped edition")
        }
        preferences.set(year, forKey: dismissalKey(scope))
        invitingProfiles.remove(ProfileKey(scope))
    }

    // MARK: - Reads

    /// A server without the endpoint answers 404, which is "not offered"
    /// rather than a failure.
    func state(_ scope: ProfileScope) async throws -> WebWrappedState {
        let profile = ProfileKey(scope)
        let capabilities: WrappedCapabilities
        do {
            capabilities = try await client.get(
                SiloRequestURL.make(entryPoint: .wrappedCapabilities, baseURL: scope.baseURL),
                scope: scope, decoding: WrappedCapabilities.self, operationName: "getWrappedCapabilities")
        } catch SiloAPIError.problem(let problem) where problem.status == 404 {
            invitingProfiles.remove(profile)
            return WebWrappedState(available: false)
        } catch SiloAPIError.malformedProblem(statusCode: 404) {
            invitingProfiles.remove(profile)
            return WebWrappedState(available: false)
        }
        guard capabilities.isAvailable else {
            invitingProfiles.remove(profile)
            return WebWrappedState(available: false)
        }
        let season = invitedYear
        let present = season.flatMap { preferences.integer(forKey: dismissalKey(scope)) == $0 ? nil : $0 }
        if capabilities.invitations == true, present != nil {
            invitingProfiles.insert(profile)
        } else {
            invitingProfiles.remove(profile)
        }
        return WebWrappedState(
            available: true, year: season ?? currentYear, showPresent: present != nil,
            invitationYear: capabilities.invitations == true ? present : nil)
    }

    /// Nothing here is cached: Silo marks the report `no-store`.
    func report(year: Int, _ scope: ProfileScope) async throws -> WebWrappedReport {
        let zone = timeZone()
        let latest = currentYear
        guard (1...max(latest, 1)).contains(year) else {
            throw WebBridgeError.invalidPayload("\"year\" must be this year or an earlier one")
        }
        let url = SiloRequestURL.make(entryPoint: .wrapped, baseURL: scope.baseURL).appending(queryItems: [
            URLQueryItem(name: "year", value: String(year)),
            URLQueryItem(name: "tz", value: zone.identifier)
        ])
        let data = try await client.rawGet(url, scope: scope, operationName: "getWrapped")
        let report: WrappedReport
        do {
            report = try WrappedReport.decoder.decode(WrappedReport.self, from: data)
        } catch {
            throw SiloAPIError.decodingFailed(
                statusCode: 200, detail: SiloDiagnosticExchange.describe(decodingError: error))
        }
        let firstYear = report.firstWatchedAt
            .flatMap(TVInstant.parse)
            .map { WrappedYear.current(on: $0, timeZone: zone) }
        return WebWrappedReport(
            report: report.resolvingArtwork(against: scope.baseURL),
            hasEarlierYear: firstYear.map { $0 < year } ?? false,
            hasLaterYear: year < latest)
    }

    // MARK: - Invitation

    private func invitationKey(_ scope: ProfileScope) -> InvitationKey? {
        let profile = ProfileKey(scope)
        guard let year = invitedYear, invitingProfiles.contains(profile) else { return nil }
        return InvitationKey(profile: profile, year: year)
    }

    /// Whether to show the invitation. Silo is asked once: a claim whose answer
    /// was lost may still have used up the prompt, so it is never sent again.
    func claimInvitation(_ scope: ProfileScope) async -> Bool {
        guard let key = invitationKey(scope) else { return false }
        let claim: Task<Bool, Never>
        switch invitations[key] {
        case .settled: return false
        case .claimed(let running): claim = running
        case nil:
            claim = Task { await self.send("claim", year: key.year, scope) }
            invitations[key] = .claimed(claim)
        }
        let awarded = await claim.value
        if case .settled = invitations[key] { return false }
        return awarded
    }

    /// The viewer answered the invitation or opened the season's recap. Silo
    /// is told only when this Mac has not already used up the prompt.
    func dismissInvitation(_ scope: ProfileScope) async {
        guard let key = invitationKey(scope) else { return }
        let previous = invitations[key]
        invitations[key] = .settled
        switch previous {
        case .settled: return
        case .claimed(let claim): if await claim.value { return }
        case nil: break
        }
        _ = await send("dismiss", year: key.year, scope)
    }

    /// One attempt. A failure reads as hidden: the recap stays in History.
    private func send(_ action: String, year: Int, _ scope: ProfileScope) async -> Bool {
        var request = URLRequest(
            url: SiloRequestURL.make(entryPoint: .wrappedInvitation, baseURL: scope.baseURL))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONEncoder().encode(
                InvitationCommand(year: year, timeZone: timeZone().identifier, action: action))
            let answer = try await client.sendJSONRequest(
                request, scope: scope, decoding: InvitationAnswer.self, operationName: "updateWrappedInvitation")
            return answer.state == "prompt"
        } catch {
            return false
        }
    }
}
