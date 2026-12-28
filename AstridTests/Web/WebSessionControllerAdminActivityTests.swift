//
//  WebSessionControllerAdminActivityTests.swift
//  AstridTests
//
//  The bridge's `admin.activity` command follows Silo's acting-admin policy:
//  only the admin role on the household's primary profile may see server
//  activity. Anyone else — a regular account, or an admin watching on a
//  non-primary profile — answers `available: false` without asking the server.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// A scripted `HomeReading` for the Home model the controller needs on the
/// home screen. The admin activity reads go through the injected
/// `adminActivityClient`, so this only has to answer the Home layout.
actor AdminHomeReadingStub: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        HomeSection(
            id: sectionID, sectionType: "section", title: "Section",
            isFeatured: false, isCustom: false, items: [], collections: [], hasMore: false
        )
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

/// A scripted admin activity reader counting every request it receives.
actor AdminActivityStub: WebAdminActivityClient {
    private let summary: PlaybackSummary
    private let jobs: AdminJobsPage
    private let failure: SiloAPIError?
    private(set) var sessionCalls = 0
    private(set) var summaryCalls = 0
    private(set) var jobCalls = 0

    init(
        summary: PlaybackSummary = PlaybackSummary(count: 0, sessions: []),
        jobs: AdminJobsPage = AdminJobsPage(items: []),
        failure: SiloAPIError? = nil
    ) {
        self.summary = summary
        self.jobs = jobs
        self.failure = failure
    }

    func playbackSummary(_ scope: ProfileScope) async throws -> PlaybackSummary {
        summaryCalls += 1
        if let failure { throw failure }
        return summary
    }

    func playbackSessions(_ scope: ProfileScope) async throws -> [PlaybackSession] {
        sessionCalls += 1
        let data = Data("""
        {"items":[
          {"media_item_id":"42","media_file_id":"44","media_title":"Half Loop","media_type":"episode",
           "poster_url":"/api/v2/item-posters/series-7?exp=1795503600&sig=example"},
          {"media_file_id":"41","media_title":"Half Loop","media_type":"episode"}
        ],"page":{"has_more":false}}
        """.utf8)
        return try JSONDecoder().decode(AdminPlaybackSessionsPage.self, from: data).items
    }

    func jobs(_ scope: ProfileScope) async throws -> AdminJobsPage {
        jobCalls += 1
        if let failure { throw failure }
        return jobs
    }
}

@MainActor
struct WebSessionControllerAdminActivityTests {
    private let baseURL = URL(string: "http://10.10.0.2:8090")!

    private let primary = AccountProfile(
        id: "p-parent", name: "Parent", avatarURL: nil, hasPIN: true, isChild: false, isPrimary: true
    )
    private let kid = AccountProfile(
        id: "p-kid", name: "Kid", avatarURL: nil, hasPIN: false, isChild: true, isPrimary: false
    )

    private func adminAccount(role: SignedInAccount.Role) -> SignedInAccount {
        SignedInAccount(
            id: "a-admin", username: "admin", email: "", role: role, permissions: [],
            downloadAllowed: false, passwordChangeRequired: false
        )
    }

    /// Builds a controller on the home screen, signed in as the given account
    /// and watching the given profile, with a scripted admin activity reader.
    private func makeController(
        account: SignedInAccount,
        profile: AccountProfile,
        client: AdminActivityStub,
        openExternal: @escaping (URL) -> Void = { _ in }
    ) async throws -> (WebSessionController, AdminHomeReadingStub) {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: openExternal
        )
        let store = StubCredentialStore()
        try store.save(
            StoredCredentials(
                accessToken: "token", refreshToken: "refresh", account: account
            ),
            for: CredentialKey.forServer(at: baseURL)
        )
        let signIn = SignInModel(
            flow: SignInFlow(client: StubAuthenticator(), openBrowser: { _ in }),
            baseURL: baseURL, serverID: "srv-1", store: store
        )
        controller.signInModel = signIn
        await signIn.loadOffer()

        let reading = AdminHomeReadingStub()
        controller.homeModel = HomeModel(
            client: reading,
            baseURL: baseURL,
            profile: profile,
            accountName: account.username,
            scope: {
                ProfileScope(baseURL: self.baseURL, accessToken: "token", profileID: profile.id, profileToken: nil)
            },
            posterWidth: { nil }
        )
        controller.adminActivityClient = client
        return (controller, reading)
    }

    /// The admin account on the household's primary profile is the acting
    /// administrator: the read is made and live streams are listed.
    @Test
    func theActingAdministratorGetsTheLiveStreams() async throws {
        let session = PlaybackSession(
            id: "7-Half Loop", userID: "7", mediaTitle: "Half Loop", mediaType: "episode",
            seriesTitle: "Severance", seasonNumber: 1, episodeNumber: 2, isPaused: false
        )
        let client = AdminActivityStub(summary: PlaybackSummary(count: 1, sessions: [session]))
        let (controller, _) = try await makeController(
            account: adminAccount(role: .admin), profile: primary, client: client
        )

        let state = try await controller.handleAdminActivity(nil)

        #expect(state.available)
        #expect(state.watchingCount == 1)
        #expect(state.streams.map(\.mediaTitle) == ["Half Loop"])
        #expect(state.streams.first?.detail == "Severance · S1 E2")
        #expect(state.streams.first?.posterURL == nil)
        #expect(await client.summaryCalls == 1)
        #expect(await client.jobCalls == 1)
        #expect(await client.sessionCalls == 0)

        let open = try await controller.handleAdminActivity(["includeSessions": .bool(true)])
        #expect(await client.sessionCalls == 1)
        #expect(open.streams.map(\.itemID) == ["42", nil])
        #expect(
            open.streams.first?.posterURL
                == "http://10.10.0.2:8090/api/v2/item-posters/series-7?exp=1795503600&sig=example"
        )
        #expect(open.streams.last?.posterURL == nil)
    }

    @Test(arguments: [true, false])
    func theActivityButtonIsToldOfChangesOnlyForTheActingAdministrator(isPrimary: Bool) async throws {
        let (controller, _) = try await makeController(
            account: adminAccount(role: .admin), profile: isPrimary ? primary : kid, client: AdminActivityStub()
        )
        defer { controller.stopRealtimeEvents() }
        let realtime = ScanRealtimeStub()
        controller.realtimeClient = realtime
        var announced = 0
        controller.emit = { event, _ in announced += event == WebBridgeEvents.adminActivityChanged ? 1 : 0 }
        controller.startRealtimeEventsIfNeeded()
        await waitUntilAsync { controller.realtimeEvents?.isConnected == true }
        #expect(try await !controller.handleAdminActivity(nil).isLive)

        await realtime.send(.adminChanged(.sessionsSubscribed))
        await realtime.send(.adminChanged(.jobsSubscribed))
        await waitUntilAsync { controller.adminEvents.isLive }
        #expect(try await controller.handleAdminActivity(nil).isLive == isPrimary)
        if isPrimary {
            await waitUntilAsync { announced == 1 }
        } else {
            try await Task.sleep(for: AdminRealtimeEvents.activityDelay * 2)
        }
        #expect(announced == (isPrimary ? 1 : 0))
    }

    /// A server-relative poster path keeps a reverse-proxy prefix when
    /// resolved for the web view; absolute and empty values behave sensibly.
    @Test
    func streamPosterPathsResolveAgainstTheServer() {
        let prefixed = URL(string: "https://example.com/silo")!
        #expect(
            WebSessionController.resolvedStreamPosterURL(
                "/api/v2/item-posters/series-7?exp=1&sig=example", baseURL: prefixed
            ) == "https://example.com/silo/api/v2/item-posters/series-7?exp=1&sig=example"
        )
        #expect(
            WebSessionController.resolvedStreamPosterURL(
                "https://cdn.example.test/poster.jpg", baseURL: prefixed
            ) == "https://cdn.example.test/poster.jpg"
        )
        #expect(WebSessionController.resolvedStreamPosterURL("", baseURL: prefixed) == nil)
    }

    /// The admin role on a non-primary profile is not the acting
    /// administrator (Silo's `acting_admin` gate): the activity stays hidden
    /// and the server is never asked, so nothing leaks.
    @Test
    func anAdminOnANonPrimaryProfileNeverAsks() async throws {
        let client = AdminActivityStub(summary: PlaybackSummary(
            count: 1,
            sessions: [PlaybackSession(
                id: "5-Good News", userID: "5", mediaTitle: "Good News", mediaType: "movie",
                seriesTitle: nil, seasonNumber: nil, episodeNumber: nil, isPaused: false
            )]
        ))
        let (controller, _) = try await makeController(
            account: adminAccount(role: .admin), profile: kid, client: client
        )

        let state = try await controller.handleAdminActivity(nil)

        #expect(!state.available)
        #expect(state.streams.isEmpty)
        #expect(state.watchingCount == 0)
        #expect(await client.summaryCalls == 0)
        #expect(await client.jobCalls == 0)
    }

    /// A regular account on the primary profile is not an administrator.
    @Test
    func aRegularAccountNeverAsks() async throws {
        let client = AdminActivityStub()
        let (controller, _) = try await makeController(
            account: adminAccount(role: .user), profile: primary, client: client
        )

        let state = try await controller.handleAdminActivity(nil)

        #expect(!state.available)
        #expect(await client.summaryCalls == 0)
    }

    /// A server that refuses the acting-admin read answers `403`: the activity
    /// reads as unavailable rather than a failure.
    @Test
    func aRefusedReadIsUnavailable() async throws {
        let problem = SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/permission_denied",
            title: "Permission denied", status: 403, detail: "", instance: ""
        )
        let client = AdminActivityStub(failure: .problem(problem))
        let (controller, _) = try await makeController(
            account: adminAccount(role: .admin), profile: primary, client: client
        )

        let state = try await controller.handleAdminActivity(nil)

        #expect(!state.available)
        #expect(state.failure == nil)
    }

    /// The snapshot carries whether the selected profile is the primary one,
    /// so the frontend can apply the same acting-admin policy.
    @Test
    func theSnapshotCarriesTheProfilesPrimaryFlag() async throws {
        let client = AdminActivityStub()
        let (controller, _) = try await makeController(
            account: adminAccount(role: .admin), profile: kid, client: client
        )
        let picker = ProfilePickerModel(
            client: ProfileListStub(profiles: [primary, kid]),
            baseURL: baseURL,
            accountName: "admin",
            accessToken: { "token" },
            endSession: { _ in }
        )
        controller.profileModel = picker
        await picker.load()
        await picker.choose(kid)

        let nonPrimary = controller.currentSnapshot()
        #expect(nonPrimary.account?.isAdministrator == true)
        #expect(nonPrimary.profile?.id == kid.id)
        #expect(nonPrimary.profile?.isPrimary == false)

        // A primary profile without a PIN enters directly (a PIN-locked one
        // would wait for the PIN prompt first).
        let unlockedPrimary = AccountProfile(
            id: "p-parent-open", name: "Parent", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
        )
        picker.switchProfile()
        await picker.choose(unlockedPrimary)
        let acting = controller.currentSnapshot()
        #expect(acting.profile?.id == unlockedPrimary.id)
        #expect(acting.profile?.isPrimary == true)
    }

    /// `system.openAdmin` is offered only while acting as administrator.
    @Test
    func openingTheAdminPageRequiresTheActingAdministrator() async throws {
        let opened = OpenedURLs()
        let client = AdminActivityStub()
        let (controller, _) = try await makeController(
            account: adminAccount(role: .admin), profile: kid, client: client,
            openExternal: { url in Task { await opened.record(url) } }
        )
        controller.savedServer = WebSessionController.SavedServerRef(
            baseURL: baseURL, serverID: "srv-1", rememberedProfileID: nil
        )

        #expect(throws: WebBridgeError.self) { try controller.handleOpenAdmin() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(await opened.values.isEmpty)

        // Switch to the primary profile: now acting as administrator.
        controller.homeModel = HomeModel(
            client: AdminHomeReadingStub(), baseURL: baseURL, profile: primary, accountName: "admin",
            scope: { ProfileScope(baseURL: self.baseURL, accessToken: "token", profileID: self.primary.id, profileToken: nil) },
            posterWidth: { nil }
        )
        try controller.handleOpenAdmin()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await opened.values.map(\.path) == ["/admin"])
    }
}
