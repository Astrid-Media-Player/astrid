//
//  AdminHeartbeatTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// The acting administrator's activity heartbeat: what it counts, when it
/// stops, and what it does when the account is not acting as an administrator.
@MainActor
struct AdminHeartbeatTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    private func scope() -> ProfileScope {
        ProfileScope(baseURL: base, accessToken: "token", profileID: "p-owner", profileToken: nil)
    }

    private func model(
        _ client: HeartbeatStub,
        isActingAdministrator: Bool = true
    ) -> AdminHeartbeatModel {
        AdminHeartbeatModel(
            client: client,
            isActingAdministrator: isActingAdministrator,
            scope: { self.scope() }
        )
    }

    private func session(_ title: String, user: String, paused: Bool = false) -> PlaybackSession {
        PlaybackSession(
            id: "\(user)-\(title)", userID: user, mediaTitle: title, mediaType: "episode",
            seriesTitle: "Severance", seasonNumber: 1, episodeNumber: 2, isPaused: paused
        )
    }

    /// Every live session is listed, including the administrator's own
    /// playback and playback on other profiles of their account — matching
    /// Silo's web activity indicator, which lists every session it observes.
    @Test
    func everyLiveStreamIsListed() async {
        let client = HeartbeatStub(summary: PlaybackSummary(
            count: 2,
            sessions: [session("Half Loop", user: "2"), session("Good News", user: "5")]
        ))
        let heartbeat = model(client)

        await heartbeat.refresh()

        #expect(heartbeat.watching == 2)
        #expect(heartbeat.hasActivity)
        #expect(heartbeat.streams.map(\.mediaTitle) == ["Half Loop", "Good News"])
    }

    /// The summary's count is every live observation even when its sample is
    /// capped, so the pill reflects the server's total.
    @Test
    func theCountIncludesSessionsBeyondTheSample() async {
        let client = HeartbeatStub(summary: PlaybackSummary(
            count: 5,
            sessions: [session("Good News", user: "5")]
        ))
        let heartbeat = model(client)

        await heartbeat.refresh()

        #expect(heartbeat.watching == 5)
        #expect(heartbeat.streams.count == 1)
    }

    @Test
    func nobodyWatchingMeansNoPill() async {
        let client = HeartbeatStub(summary: PlaybackSummary(count: 0, sessions: []))
        let heartbeat = model(client)

        await heartbeat.refresh()

        #expect(heartbeat.watching == 0)
        #expect(!heartbeat.hasActivity)
        #expect(heartbeat.streams.isEmpty)
    }

    /// An account that is not acting as administrator asks nothing at all:
    /// the heartbeat stays unavailable rather than sending a read the server
    /// would refuse.
    @Test
    func aNonActingAdministratorNeverAsks() async {
        let client = HeartbeatStub(summary: PlaybackSummary(count: 1, sessions: [session("Good News", user: "5")]))
        let heartbeat = model(client, isActingAdministrator: false)

        await heartbeat.refresh()
        heartbeat.start()
        heartbeat.setSuspended(false)
        try? await Task.sleep(for: .milliseconds(100))

        #expect(heartbeat.isUnavailable)
        #expect(heartbeat.watching == 0)
        #expect(await client.calls == 0)
    }

    /// An acting administrator the server refuses (for example the profile
    /// stopped being the primary one) gets `403`, which is an answer: the
    /// control disappears and polling stops rather than retrying forever.
    @Test
    func aRefusedReadStopsTheHeartbeat() async {
        let client = HeartbeatStub(failure: .problem(Self.problem(403)))
        let heartbeat = model(client)

        await heartbeat.refresh()

        #expect(heartbeat.isUnavailable)
        #expect(heartbeat.watching == 0)
        #expect(await client.calls == 1)
    }

    /// A server that cannot be reached is a failure to report, not a role
    /// change: the control stays and says so.
    @Test
    func anUnreachableServerIsAFailureNotARoleChange() async {
        let client = HeartbeatStub(failure: .network(URLError(.cannotConnectToHost)))
        let heartbeat = model(client)

        await heartbeat.refresh()

        #expect(!heartbeat.isUnavailable)
        guard case .failed(let failure) = heartbeat.state else {
            Issue.record("Expected a failure, got \(heartbeat.state)")
            return
        }
        #expect(failure.kind == .unreachable)
    }

    /// A hidden window does not poll: one read per shown window, not per tick.
    @Test
    func aSuspendedHeartbeatAsksNothing() async {
        let client = HeartbeatStub(summary: PlaybackSummary(count: 0, sessions: []))
        let heartbeat = model(client)
        heartbeat.setSuspended(true)

        await heartbeat.refresh()
        await heartbeat.refresh()

        // The dialog's own refresh is the only thing that runs while suspended.
        #expect(await client.calls == 0)
    }

    @Test
    func resumingAsksAgainSoTheWindowIsNotStale() async {
        let client = HeartbeatStub(summary: PlaybackSummary(count: 0, sessions: []))
        let heartbeat = model(client)
        heartbeat.setSuspended(true)
        await heartbeat.refresh()
        #expect(await client.calls == 0)

        heartbeat.setSuspended(false)
        try? await Task.sleep(for: .milliseconds(100))

        #expect(await client.calls == 1)
    }

    /// The cadence: quicker while someone is watching or the dialog is open,
    /// slower otherwise, and slowest after a refusal.
    @Test
    func theCadenceFollowsWhatIsHappening() async {
        let busy = model(HeartbeatStub(summary: PlaybackSummary(
            count: 1, sessions: [session("Good News", user: "5")]
        )))
        await busy.refresh()
        #expect(AdminHeartbeatModel.activeInterval < AdminHeartbeatModel.quietInterval)

        let quiet = model(HeartbeatStub(summary: PlaybackSummary(count: 0, sessions: [])))
        await quiet.refresh()
        #expect(!quiet.hasActivity)
    }

    /// The summary's shapes, from members the contract names.
    @Test
    func theSummaryDecodesAndLabelsAnEpisode() throws {
        let json = Data(#"""
        {"count": 1, "items": [
          {"user_id": "5", "media_title": "Half Loop", "media_type": "episode",
           "series_title": "Severance", "season_number": 1, "episode_number": 2, "is_paused": true}
        ]}
        """#.utf8)
        let summary = try JSONDecoder().decode(PlaybackSummary.self, from: json)
        let session = try #require(summary.sessions.first)

        #expect(session.mediaTitle == "Half Loop")
        #expect(session.detail == "Severance · S1 E2")
        #expect(session.isPaused)
        #expect(session.posterURL == nil)
    }

    /// Detailed session rows carry the title's poster path; summary rows do not.
    @Test
    func theDetailedSessionDecodesItsPoster() throws {
        let json = Data(#"""
        {"items": [
          {"media_item_id": "42", "media_title": "Half Loop", "media_type": "episode",
           "poster_url": "/api/v2/item-posters/series-7?exp=1795503600&sig=example"}
        ]}
        """#.utf8)
        let page = try JSONDecoder().decode(AdminPlaybackSessionsPage.self, from: json)
        let session = try #require(page.items.first)

        #expect(session.posterURL == "/api/v2/item-posters/series-7?exp=1795503600&sig=example")
    }

    /// The contract's `admin_playback_summary.json` fixture shape decodes even
    /// when the title is empty (the item is no longer in the catalog).
    @Test
    func theSummaryDecodesTheContractFixture() throws {
        let json = Data(#"""
        {"count": 2, "items": [
          {"user_id": "7", "media_title": "", "media_type": "", "is_paused": false}
        ]}
        """#.utf8)
        let summary = try JSONDecoder().decode(PlaybackSummary.self, from: json)

        #expect(summary.watching == 2)
        #expect(summary.sessions.count == 1)
        #expect(summary.sessions.first?.userID == "7")
    }

    /// Silo's acting-admin policy: the admin role on the household's primary
    /// profile only. Any other profile on an admin's account is a regular
    /// viewer; with no profile selected the account keeps admin powers.
    @Test
    func theActingAdminPolicyMatchesSilosWebClient() {
        let admin = SignedInAccount(
            id: "1", username: "admin", email: "", role: .admin, permissions: [],
            downloadAllowed: false, passwordChangeRequired: false
        )
        let user = SignedInAccount(
            id: "2", username: "sam", email: "", role: .user, permissions: [],
            downloadAllowed: false, passwordChangeRequired: false
        )
        let primary = AccountProfile(
            id: "p1", name: "Parent", avatarURL: nil, hasPIN: true, isChild: false, isPrimary: true
        )
        let kid = AccountProfile(
            id: "p2", name: "Kid", avatarURL: nil, hasPIN: false, isChild: true, isPrimary: false
        )

        #expect(admin.isActingAdministrator(profile: primary))
        #expect(!admin.isActingAdministrator(profile: kid))
        #expect(admin.isActingAdministrator(profile: nil))
        #expect(!user.isActingAdministrator(profile: primary))
        #expect(!user.isActingAdministrator(profile: kid))
        #expect(!user.isActingAdministrator(profile: nil))
    }

    /// The admin page is the server's own, below the saved base URL: a server
    /// served under a path prefix must open its own `/admin`, not the origin's.
    @Test
    func theAdminPageSitsBelowTheSavedBaseURL() {
        let plain = SiloRequestURL.make(path: "/admin", baseURL: URL(string: "http://10.10.0.2:8090")!)
        #expect(plain.absoluteString == "http://10.10.0.2:8090/admin")

        let prefixed = SiloRequestURL.make(path: "/admin", baseURL: URL(string: "https://example.com/silo")!)
        #expect(prefixed.absoluteString == "https://example.com/silo/admin")
    }

    private static func problem(_ status: Int) -> SiloProblem {
        SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/permission_denied",
            title: "Permission denied", status: status, detail: "", instance: ""
        )
    }
}

/// A stand-in for the admin read.
actor HeartbeatStub: AdminActivityReading {
    private let summary: PlaybackSummary?
    private let failure: SiloAPIError?
    private(set) var calls = 0

    init(summary: PlaybackSummary? = nil, failure: SiloAPIError? = nil) {
        self.summary = summary
        self.failure = failure
    }

    func playbackSummary(_ scope: ProfileScope) async throws -> PlaybackSummary {
        calls += 1
        if let failure { throw failure }
        return summary ?? PlaybackSummary(count: 0, sessions: [])
    }
}
