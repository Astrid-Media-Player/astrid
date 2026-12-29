//
//  WrappedTests.swift
//  AstridTests
//
//  Silo Wrapped: what reaches the server, which years and sessions are
//  offered, and that an invitation is asked for once.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@Suite("Silo Wrapped years")
struct WrappedYearTests {
    @Test(arguments: [
        ("2026-12-16", nil), ("2026-12-17", 2026), ("2026-12-31", 2026), ("2027-01-01", 2026),
        ("2027-01-16", 2026), ("2027-01-17", nil), ("2026-07-01", nil)
    ] as [(String, Int?)])
    func theSeasonBelongsToOneYear(day: String, expected: Int?) throws {
        #expect(WrappedYear.invited(on: try wrappedDate(day), timeZone: .gmt) == expected)
    }

    @Test func theLocalDayDecides() throws {
        // Midday UTC on New Year's Eve is already 2027 in Kiritimati (UTC+14).
        let instant = try wrappedDate("2026-12-31")
        let kiritimati = try #require(TimeZone(identifier: "Pacific/Kiritimati"))
        #expect(WrappedYear.current(on: instant, timeZone: .gmt) == 2026)
        #expect(WrappedYear.current(on: instant, timeZone: kiritimati) == 2027)
        #expect(WrappedYear.invited(on: instant, timeZone: kiritimati) == 2026)
    }
}

private func wrappedDate(_ day: String) throws -> Date {
    try Date("\(day)T12:00:00Z", strategy: .iso8601)
}

@Suite("Silo Wrapped") @MainActor
struct WrappedTests {
    private static func json(_ fixture: SiloContractFixture) throws -> SiloStubResponse {
        SiloStubResponse(status: 200, headers: ["Content-Type": "application/json"], body: try fixture.data())
    }

    private static func capabilities(_ text: String) -> SiloStubResponse { .json(200, text) }

    private func model(
        on day: String = "2026-12-27",
        zone: String = "Europe/London",
        preferences: UserDefaults = .standard
    ) throws -> WrappedModel {
        let date = try wrappedDate(day)
        let timeZone = try #require(TimeZone(identifier: zone))
        return WrappedModel(
            client: HomeClient(session: SiloStubProtocol.session()), preferences: preferences,
            now: { date }, timeZone: { timeZone })
    }

    private func scope(_ host: SiloStubHost, profile: String = "p1") -> ProfileScope {
        ProfileScope(baseURL: host.baseURL, accessToken: "access", profileID: profile, profileToken: "pin")
    }

    // MARK: - Availability

    @Test func theFixtureOffersTheSeasonsRecap() async throws {
        let host = SiloStubHost([try Self.json(.wrappedCapabilities)])
        defer { host.tearDown() }
        let state = try await model(on: "2027-01-05").state(scope(host))
        #expect(state == WebWrappedState(available: true, year: 2026, showPresent: true, invitationYear: 2026))
        let request = try #require(host.captured.first)
        #expect(request.url.path == "/api/v2/history/wrapped/capabilities")
        #expect(request.header("X-Profile-Id") == "p1" && request.header("X-Profile-Token") == "pin")
    }

    @Test func outsideTheSeasonThisYearOpensWithoutAnInvitation() async throws {
        let host = SiloStubHost([try Self.json(.wrappedCapabilities)])
        defer { host.tearDown() }
        let state = try await model(on: "2026-07-01").state(scope(host))
        #expect(state == WebWrappedState(available: true, year: 2026, invitationYear: nil))
    }

    @Test(arguments: [
        #"{"revision":"r","state":"unsupported","allowed":true}"#,
        #"{"revision":"r","state":"available","allowed":false,"invitations":true}"#,
        #"{"revision":"r","state":"something_new","allowed":true}"#
    ])
    func anUnsupportedOrDeniedSessionIsNotOffered(body: String) async throws {
        let host = SiloStubHost([Self.capabilities(body)])
        defer { host.tearDown() }
        let model = try model()
        #expect(try await model.state(scope(host)) == WebWrappedState(available: false))
        #expect(await model.claimInvitation(scope(host)) == false)
        #expect(host.captured.count == 1)
    }

    @Test func anOlderServerIsNotOfferedAndAnOutageIsAFailure() async throws {
        let model = try model()
        for body in [SiloStubResponse.problem(
            404, String(bytes: try SiloContractFixture.notFound.data(), encoding: .utf8) ?? ""), .json(404, "gone")] {
            let host = SiloStubHost([body])
            defer { host.tearDown() }
            #expect(try await model.state(scope(host)) == WebWrappedState(available: false))
        }
        let down = SiloStubHost([SiloStubResponse(transportError: URLError(.cannotConnectToHost))])
        defer { down.tearDown() }
        await #expect(throws: SiloAPIError.self) { _ = try await model.state(scope(down)) }
    }

    @Test func aSessionWithoutInvitationsKeepsTheRecap() async throws {
        let host = SiloStubHost([Self.capabilities(#"{"revision":"r","state":"available","allowed":true}"#)])
        defer { host.tearDown() }
        let model = try model()
        #expect(try await model.state(scope(host))
            == WebWrappedState(available: true, year: 2026, showPresent: true, invitationYear: nil))
        #expect(await model.claimInvitation(scope(host)) == false)
        await model.dismissInvitation(scope(host))
        #expect(host.captured.count == 1)
    }

    // MARK: - Report

    @Test func theFixtureReportKeepsAbsentHighlightsAbsent() async throws {
        let host = SiloStubHost([try Self.json(.wrappedReport)])
        defer { host.tearDown() }
        let answer = try await model().report(year: 2026, scope(host))
        let report = answer.report
        #expect(report.watchSeconds == 18_000 && report.months.count == 12 && !report.estimated)
        #expect(report.topMovies?.first?.title == "Glass Harbor" && report.rewatch?.watches == 2)
        #expect(report.usualHour == 0)
        #expect(report.weekday == nil && report.series == nil && report.originTitle == nil)
        #expect(answer.hasEarlierYear && !answer.hasLaterYear)

        let query = URLComponents(url: try #require(host.captured.first).url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(query == [URLQueryItem(name: "year", value: "2026"), URLQueryItem(name: "tz", value: "Europe/London")])

        // The bridge carries camelCase, and no member for a missing highlight.
        let wire = try WebJSON.encode(answer).objectValue?["report"]?.objectValue
        #expect(wire?["watchSeconds"] == .number(18_000))
        #expect(wire?["weekday"] == nil && wire?["originTitle"] == nil)
    }

    @Test func aSparseYearDecodesAndItsArtworkIsAddressed() async throws {
        let empty = #"""
        {"year":2025,"tz":"UTC","watch_seconds":0,"estimated":false,"active_days":0,"busiest_day_seconds":0,
         "months":[0,0,0,0,0,0,0,0,0,0,0,0],"movies":0,"episodes":0,"imports":[],"actor_photo_url":"/a/actor.jpg",
         "top_movies":[{"title":"A","kind":"movie","poster_url":"/a/poster.jpg"}],"unknown_member":{"x":1}}
        """#
        let host = SiloStubHost([.json(200, empty)])
        defer { host.tearDown() }
        let answer = try await model().report(year: 2025, scope(host))
        #expect(answer.report.topMovies?.first?.posterUrl?.hasPrefix(host.baseURL.absoluteString) == true)
        #expect(answer.report.actorPhotoUrl?.hasPrefix(host.baseURL.absoluteString) == true)
        #expect(!answer.hasEarlierYear && answer.hasLaterYear)
    }

    @Test func aFutureYearNeverReachesTheServer() async throws {
        let host = SiloStubHost([try Self.json(.wrappedReport)])
        defer { host.tearDown() }
        let model = try model()
        for year in [0, 2027] {
            await #expect(throws: WebBridgeError.self) { _ = try await model.report(year: year, scope(host)) }
        }
        #expect(host.captured.isEmpty)
    }

    // MARK: - Invitation

    private func invitingHost(_ answers: SiloStubResponse...) throws -> SiloStubHost {
        SiloStubHost([try Self.json(.wrappedCapabilities)] + answers)
    }

    @Test func aClaimIsSentOnceAndSurvivesThePageReloading() async throws {
        let host = try invitingHost(try Self.json(.wrappedInvitation))
        defer { host.tearDown() }
        let model = try model(on: "2027-01-05")
        _ = try await model.state(scope(host))
        async let first = model.claimInvitation(scope(host))
        async let second = model.claimInvitation(scope(host))
        #expect(await [first, second] == [true, true])
        let claims = host.captured.dropFirst()
        #expect(claims.count == 1)
        let claim = try #require(claims.first)
        #expect(claim.method == "POST" && claim.url.path == "/api/v2/history/wrapped/invitation")
        #expect(claim.bodyJSON as? [String: AnyHashable]
            == ["year": 2026, "tz": "Europe/London", "action": "claim"])

        // Answering it needs no second write: the claim used up the prompt.
        await model.dismissInvitation(scope(host))
        #expect(await model.claimInvitation(scope(host)) == false)
        #expect(host.captured.count == 2)
    }

    @Test func aLostClaimIsNotRetried() async throws {
        let host = try invitingHost(SiloStubResponse(transportError: URLError(.networkConnectionLost)))
        defer { host.tearDown() }
        let model = try model()
        _ = try await model.state(scope(host))
        #expect(await model.claimInvitation(scope(host)) == false)
        #expect(await model.claimInvitation(scope(host)) == false)
        #expect(host.captured.count == 2)
    }

    @Test func anotherDeviceAlreadyHadThePrompt() async throws {
        let host = try invitingHost(.json(200, #"{"state":"hidden"}"#))
        defer { host.tearDown() }
        let model = try model()
        _ = try await model.state(scope(host))
        #expect(await model.claimInvitation(scope(host)) == false)
    }

    @Test func openingTheRecapFirstDismissesTheInvitationOnce() async throws {
        let host = try invitingHost(.json(200, #"{"state":"hidden"}"#))
        defer { host.tearDown() }
        let model = try model()
        _ = try await model.state(scope(host))
        await model.dismissInvitation(scope(host))
        await model.dismissInvitation(scope(host))
        #expect(await model.claimInvitation(scope(host)) == false)
        #expect(host.captured.count == 2)
        #expect(host.captured.last?.bodyJSON?["action"] as? String == "dismiss")
    }

    @Test func profilesHaveTheirOwnInvitations() async throws {
        let host = try invitingHost(try Self.json(.wrappedInvitation))
        defer { host.tearDown() }
        let model = try model()
        _ = try await model.state(scope(host))
        #expect(await model.claimInvitation(scope(host, profile: "p2")) == false)
        #expect(host.captured.count == 1)
        #expect(await model.claimInvitation(scope(host)))
    }

    // MARK: - Bridge

    @MainActor
    private final class Acting {
        var scopes: [ProfileScope]
        init(_ scopes: [ProfileScope]) { self.scopes = scopes }
        func next() -> ProfileScope { scopes.count > 1 ? scopes.removeFirst() : scopes[0] }
    }

    private func controller(_ acting: Acting) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        controller.homeModel = HomeModel(
            client: HomeStub(layout: nil), baseURL: acting.scopes[0].baseURL,
            profile: AccountProfile(id: "p1", name: "A", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true),
            accountName: "a", scope: { await acting.next() }, posterWidth: { nil })
        controller.wrapped = try model()
        return controller
    }

    @Test func dismissingThePresentIsLocalToOneProfileServerAndEdition() async throws {
        let suite = "WrappedTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let capabilities = try Self.json(.wrappedCapabilities)
        let host = SiloStubHost([capabilities, capabilities, capabilities])
        let other = SiloStubHost([capabilities])
        defer {
            host.tearDown()
            other.tearDown()
        }
        let controller = try controller(Acting([scope(host)]))
        controller.wrapped = try model(preferences: defaults)
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handle(command: "wrapped.dismissPresent", payload: ["year": .number(2027)])
        }
        _ = try await controller.handle(command: "wrapped.dismissPresent", payload: ["year": .number(2026)])
        #expect(host.captured.isEmpty)

        let reopened = try model(on: "2027-01-05", preferences: #require(UserDefaults(suiteName: suite)))
        #expect(try await reopened.state(scope(host)) == WebWrappedState(available: true, year: 2026))
        #expect(await reopened.claimInvitation(scope(host)) == false)
        #expect(try await reopened.state(scope(host, profile: "p2")).showPresent)
        #expect(try await reopened.state(scope(other)).showPresent)
        let next = try model(on: "2027-12-20", preferences: defaults)
        #expect(try await next.state(scope(host)).invitationYear == 2027)
        #expect(host.captured.allSatisfy { $0.method == "GET" })
    }

    @Test func anAnswerForThePreviousProfileIsDropped() async throws {
        let host = SiloStubHost([try Self.json(.wrappedReport)])
        defer { host.tearDown() }
        let controller = try controller(Acting([scope(host), scope(host, profile: "p2")]))
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handle(command: "wrapped.report", payload: ["year": .number(2026)])
        }
        #expect(host.captured.count == 1)
    }

    @Test func aLockedProfileIsToldItHasNoAccess() async throws {
        let locked = String(bytes: try SiloContractFixture.wrappedProfileLocked.data(), encoding: .utf8) ?? ""
        let host = SiloStubHost([.problem(403, locked)])
        defer { host.tearDown() }
        let controller = try controller(Acting([scope(host)]))
        do {
            _ = try await controller.handle(command: "wrapped.report", payload: ["year": .number(2026)])
            #expect(Bool(false), "opened a locked profile's recap")
        } catch let error as WebBridgeError {
            #expect(error.message == LoadFailure(kind: .noAccess).message)
        }
    }
}
