//
//  WebSessionControllerLibraryAdminTests.swift
//  AstridTests
//
//  The bridge's `libraryAdmin.*` commands follow Silo's acting-admin policy:
//  only the admin role on the household's primary profile may scan a
//  library's files or refresh its metadata. Anyone else — a regular account,
//  or an admin on a non-primary profile — is refused without asking the
//  server; `libraryAdmin.state` answers `available: false`.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// A scripted home reading for the model the controller needs on the home
/// screen. The library management calls go through the injected
/// `libraryAdminClient`.
actor LibraryAdminHomeReadingStub: HomeReading {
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

/// A scripted library-management client counting every request.
actor ControllerLibraryAdminStub: LibraryAdminClientProtocol {
    private(set) var scanCalls: [String] = []
    private(set) var refreshCalls: [(libraryID: String, mode: LibraryRefreshBody.Mode)] = []
    private(set) var jobCalls: [String] = []
    private(set) var capabilityCalls = 0

    private(set) var capability = ScanCapabilities(state: "available", allowed: true, revision: "r1")
    private(set) var scanFailure: SiloAPIError?
    private(set) var refreshFailure: SiloAPIError?
    private(set) var acceptedJob = LibraryJob(id: "job-2", kind: "library_refresh", state: "queued", terminal: false, cancelable: true)
    private(set) var jobResult: LibraryJob = LibraryJob(
        id: "job-2", kind: "library_refresh", state: "succeeded", terminal: true, cancelable: false,
        refreshResult: LibraryRefreshJobResult(libraryID: "1", refreshed: 5, failed: 0)
    )

    init(scanFailure: SiloAPIError? = nil, refreshFailure: SiloAPIError? = nil) {
        self.scanFailure = scanFailure
        self.refreshFailure = refreshFailure
    }

    func scanCapabilities(_ scope: ProfileScope) async throws -> ScanCapabilities {
        capabilityCalls += 1
        return capability
    }

    private(set) var libraryRefreshJobCalls = 0
    private(set) var activeRefreshJobs: [AdminJob] = []

    func setActiveRefreshJobs(_ jobs: [AdminJob]) {
        activeRefreshJobs = jobs
    }

    func adminLibraries(_ scope: ProfileScope) async throws -> [Library] { [] }

    func libraryRefreshJobs(_ scope: ProfileScope) async throws -> [AdminJob] {
        libraryRefreshJobCalls += 1
        return activeRefreshJobs
    }

    func startLibraryScan(libraryID: String, _ scope: ProfileScope) async throws -> LibraryScanStartResponse {
        scanCalls.append(libraryID)
        if let scanFailure { throw scanFailure }
        return LibraryScanStartResponse(status: "accepted", mode: "library", libraryID: libraryID)
    }

    func refreshLibraryMetadata(
        libraryID: String, mode: LibraryRefreshBody.Mode, _ scope: ProfileScope
    ) async throws -> LibraryJob {
        refreshCalls.append((libraryID, mode))
        if let refreshFailure { throw refreshFailure }
        return acceptedJob
    }

    func libraryJob(jobID: String, ifNoneMatch: String?, _ scope: ProfileScope) async throws -> LibraryJobPollResult {
        jobCalls.append(jobID)
        return LibraryJobPollResult(job: jobResult, etag: "e1", retryAfter: 1)
    }

    func cancelLibraryJob(jobID: String, _ scope: ProfileScope) async throws -> LibraryJob {
        acceptedJob
    }
}

/// A scans realtime stream that never sends anything, so tests of the
/// library-admin bridge do not open a live WebSocket.
struct IdleScanRealtimeStub: ScanRealtimeStreaming {
    func openScanStream(_ scope: ProfileScope) async throws -> ScanRealtimeSession {
        let (stream, continuation) = AsyncStream<ScanRealtimeUpdate>.makeStream()
        return ScanRealtimeSession(updates: stream, onClose: { continuation.finish() })
    }
}

@MainActor
struct WebSessionControllerLibraryAdminTests {
    private let baseURL = URL(string: "http://10.10.0.2:8090")!

    private let primary = AccountProfile(
        id: "p-parent", name: "Parent", avatarURL: nil, hasPIN: true, isChild: false, isPrimary: true
    )
    private let kid = AccountProfile(
        id: "p-kid", name: "Kid", avatarURL: nil, hasPIN: false, isChild: true, isPrimary: false
    )

    private func account(role: SignedInAccount.Role, permissions: [String] = []) -> SignedInAccount {
        SignedInAccount(
            id: "a-admin", username: "admin", email: "", role: role, permissions: permissions,
            downloadAllowed: false, passwordChangeRequired: false
        )
    }

    private func makeController(
        account: SignedInAccount,
        profile: AccountProfile,
        client: ControllerLibraryAdminStub,
        realtime: (any ScanRealtimeStreaming)? = nil,
        serverURL: URL? = nil
    ) async throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        let store = StubCredentialStore()
        try store.save(
            StoredCredentials(accessToken: "token", refreshToken: "refresh", account: account),
            for: CredentialKey.forServer(at: baseURL)
        )
        let signIn = SignInModel(
            flow: SignInFlow(client: StubAuthenticator(), openBrowser: { _ in }),
            baseURL: baseURL, serverID: "srv-1", store: store
        )
        controller.signInModel = signIn
        await signIn.loadOffer()
        controller.homeModel = HomeModel(
            client: LibraryAdminHomeReadingStub(),
            baseURL: baseURL,
            profile: profile,
            accountName: account.username,
            scope: {
                ProfileScope(baseURL: serverURL ?? self.baseURL, accessToken: "token", profileID: profile.id, profileToken: nil)
            },
            posterWidth: { nil }
        )
        controller.libraryAdminClient = client
        // The realtime events connection is scripted (no live socket in tests)
        // and opened as soon as the profile's Home is active, as in the app.
        controller.realtimeClient = realtime ?? IdleScanRealtimeStub()
        controller.startRealtimeEventsIfNeeded()
        return controller
    }

    @Test
    func theActingAdministratorCanScanTheSelectedLibrary() async throws {
        let client = ControllerLibraryAdminStub()
        let controller = try await makeController(account: account(role: .admin), profile: primary, client: client)

        let result = try await controller.handleLibraryAdminScan(["libraryID": .string("7")])

        #expect(result.outcome == .accepted)
        #expect(result.action == "scan")
        #expect(result.libraryID == "7")
        #expect(await client.scanCalls == ["7"])
        // Only the scan ran.
        #expect(await client.refreshCalls.isEmpty)
    }

    @Test
    func theActingAdministratorCanRefreshMetadataAndTheJobIsMonitored() async throws {
        let client = ControllerLibraryAdminStub()
        let controller = try await makeController(account: account(role: .admin), profile: primary, client: client)

        let result = try await controller.handleLibraryAdminRefresh(["libraryID": .string("7"), "mode": .string("full")])

        #expect(result.outcome == .accepted)
        #expect(result.action == "refresh")
        #expect(result.libraryID == "7")
        #expect(await client.refreshCalls.map(\.libraryID) == ["7"])
        #expect(await client.refreshCalls.map(\.mode) == [.full])
        #expect(await client.scanCalls.isEmpty)

        // The accepted job's state is visible to the sidebar.
        let state = try await controller.handleLibraryAdminState(nil)
        #expect(state.available)
        #expect(state.libraries.first(where: { $0.libraryID == "7" })?.refresh.phase == "running")
    }

    @Test
    func anAdminOnANonPrimaryProfileIsRefusedWithoutARequest() async throws {
        let client = ControllerLibraryAdminStub()
        let controller = try await makeController(account: account(role: .admin), profile: kid, client: client)

        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleLibraryAdminScan(["libraryID": .string("7")])
        }
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleLibraryAdminRefresh(["libraryID": .string("7"), "mode": .string("full")])
        }
        let state = try await controller.handleLibraryAdminState(nil)
        #expect(!state.available)
        #expect(state.libraries.isEmpty)
        #expect(await client.scanCalls.isEmpty)
        #expect(await client.refreshCalls.isEmpty)
        #expect(await client.capabilityCalls == 0)
    }

    @Test
    func aRegularAccountIsRefusedWithoutARequest() async throws {
        let client = ControllerLibraryAdminStub()
        let controller = try await makeController(account: account(role: .user), profile: primary, client: client)

        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleLibraryAdminScan(["libraryID": .string("7")])
        }
        #expect(await client.scanCalls.isEmpty)
        #expect(await client.refreshCalls.isEmpty)
    }

    @Test
    func aScanAndRefreshRejectMissingOrUnknownPayloadFields() async throws {
        let client = ControllerLibraryAdminStub()
        let controller = try await makeController(account: account(role: .admin), profile: primary, client: client)

        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleLibraryAdminScan([:])
        }
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleLibraryAdminScan(["libraryID": .string("7"), "extra": .bool(true)])
        }
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handleLibraryAdminRefresh([:])
        }
        #expect(await client.scanCalls.isEmpty)
    }

    @Test
    func aForbiddenServerAnswerBecomesAFailedOutcomeWithThePermissionMessage() async throws {
        let client = ControllerLibraryAdminStub(scanFailure: .problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/permission_denied",
            title: "Permission denied", status: 403, detail: "", instance: ""
        )))
        let controller = try await makeController(account: account(role: .admin), profile: primary, client: client)

        let result = try await controller.handleLibraryAdminScan(["libraryID": .string("7")])

        #expect(result.outcome == .failed)
        #expect(result.message?.contains("administrator") == true)
    }

    @Test
    func theStateReadRestoresActiveRefreshJobsFromSilo() async throws {
        let client = ControllerLibraryAdminStub()
        await client.setActiveRefreshJobs([
            AdminJob(
                id: "job-9", kind: "library_refresh", state: "running", terminal: false,
                progress: JobProgress(current: 2, total: 10, unit: "items"), libraryID: "7"
            )
        ])
        let controller = try await makeController(account: account(role: .admin), profile: primary, client: client)

        let state = try await controller.handleLibraryAdminState(nil)

        #expect(state.available)
        let library = state.libraries.first(where: { $0.libraryID == "7" })
        #expect(library?.refresh.phase == "running")
        #expect(library?.refresh.progress == 0.2)
        #expect(await client.libraryRefreshJobCalls == 1)
    }

    /// Silo refuses the capability document to everyone but an administrator,
    /// so a curator's own permissions decide.
    @Test(arguments: [["metadata_curation"], []])
    func aCuratorWhoIsNotAnAdministratorMayEditMetadata(permissions: [String]) async throws {
        let host = SiloStubHost([.problem(403, """
        {"type":"https://siloserver.org/docs/api/v2/problems/permission_denied","title":"Permission denied",
         "status":403,"detail":"Admin access required","instance":"urn:silo:request:1"}
        """)])
        defer { host.tearDown() }
        let controller = try await makeController(
            account: account(role: .user, permissions: permissions), profile: primary,
            client: ControllerLibraryAdminStub(), serverURL: host.baseURL)
        controller.metadataClient = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())

        let capabilities = try await controller.handleMetadataCapabilities([:])

        #expect(capabilities.canCurate == !permissions.isEmpty)
        #expect(capabilities.offersReset == !permissions.isEmpty)
    }

    @Test
    func catalogItemChangedEventsAreEmittedToTheFrontend() async throws {
        let client = ControllerLibraryAdminStub()
        let realtime = ScanRealtimeStub()
        let controller = try await makeController(
            account: account(role: .admin), profile: primary, client: client, realtime: realtime
        )
        var emitted: [(event: String, payload: WebJSON?)] = []
        controller.emit = { event, payload in emitted.append((event, payload)) }

        // The events connection opened with the profile's Home (no admin
        // action needed), and carries the catalog channel.
        var opened = await realtime.opens
        var tries = 0
        while opened == 0 && tries < 200 {
            try await Task.sleep(for: .milliseconds(5))
            opened = await realtime.opens
            tries += 1
        }
        #expect(opened == 1)
        await realtime.send(.catalogItemChanged(
            CatalogItemChangedEvent(contentID: "series:new-show", change: "metadata_updated", libraryID: "3")
        ))
        tries = 0
        while !emitted.contains(where: { $0.event == WebBridgeEvents.catalogItemChanged }) && tries < 200 {
            try await Task.sleep(for: .milliseconds(5))
            tries += 1
        }

        let event = emitted.last(where: { $0.event == WebBridgeEvents.catalogItemChanged })
        #expect(event != nil)
        let payload = event?.payload
        #expect(payload?.objectValue?["schema"]?.stringValue == "catalog.itemChanged.v1")
        #expect(payload?.objectValue?["contentID"]?.stringValue == "series:new-show")
        #expect(payload?.objectValue?["change"]?.stringValue == "metadata_updated")
        #expect(payload?.objectValue?["libraryID"]?.stringValue == "3")

        // Events sent while disconnected are lost, so a reconnect counts as a
        // change to everything.
        emitted.removeAll()
        await realtime.end(.reconnectNow)
        await waitUntilAsync { emitted.contains { $0.event == WebBridgeEvents.catalogChanged } }
        let changed = emitted.last(where: { $0.event == WebBridgeEvents.catalogChanged })
        #expect(changed?.payload?.objectValue?["schema"]?.stringValue == "catalog.changed.v1")
        #expect(changed?.payload?.objectValue?["libraryIDs"] == nil)
        controller.catalogSync.reset()
        controller.stopRealtimeEvents()
        controller.libraryAdminModel?.reset()
    }

    @Test
    func clearingThePageCachesResetsTheLibraryAdminState() async throws {
        let client = ControllerLibraryAdminStub()
        let controller = try await makeController(account: account(role: .admin), profile: primary, client: client)
        _ = try await controller.handleLibraryAdminRefresh(["libraryID": .string("7"), "mode": .string("full")])

        controller.clearPageCaches()

        let state = try await controller.handleLibraryAdminState(nil)
        #expect(state.available)
        #expect(state.libraries.isEmpty)
    }
}
