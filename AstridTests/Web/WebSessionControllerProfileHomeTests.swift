//
//  WebSessionControllerProfileHomeTests.swift
//  AstridTests
//
//  Regression tests for the profile-switch Home transaction: a home read that
//  arrives immediately after a profile is selected must never answer the idle
//  empty placeholder, and a new profile must never inherit the previous
//  profile's cached pages.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// A stub Home client whose layout answer can be held open until the test
/// releases it, so the request and the session's own load can overlap.
actor GatedHomeReading: HomeReading {
    private(set) var layoutCalls = 0
    private(set) var libraryScopes: [String] = []
    private let layoutData: Data
    private let libraryData: Data
    private var gate: CheckedContinuation<Void, Never>?
    private var gateReached: CheckedContinuation<Void, Never>?
    private var isGated = false
    private var layoutFailure: SiloAPIError?

    init(layout: Data, libraries: Data) {
        layoutData = layout
        libraryData = libraries
    }

    func holdLayouts() { isGated = true }

    func setLayoutFailure(_ failure: SiloAPIError?) { layoutFailure = failure }

    /// Waits until the first layout request is inside `layout(_:)`.
    func waitForLayoutRequest() async {
        if gate != nil { return }
        await withCheckedContinuation { gateReached = $0 }
    }

    func releaseLayouts() {
        isGated = false
        gate?.resume()
        gate = nil
    }

    func layout(
        _ scope: ProfileScope,
        includeCards: Int,
        itemLimit: Int,
        posterWidth: Int?
    ) async throws -> HomeLayout {
        layoutCalls += 1
        if isGated {
            await withCheckedContinuation { continuation in
                gate = continuation
                gateReached?.resume()
                gateReached = nil
            }
        }
        if let layoutFailure { throw layoutFailure }
        return try JSONDecoder().decode(HomeLayout.self, from: layoutData)
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        try JSONDecoder().decode(HomeSection.self, from: layoutData)
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] {
        libraryScopes.append(scope.profileID)
        return try JSONDecoder().decode(LibraryList.self, from: libraryData).items
    }

    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

@MainActor
struct WebSessionControllerProfileHomeTests {
    private static let layout = Data(#"""
    {"sections": [{"id": "continue_watching", "section_type": "continue_watching",
       "title": "Continue Watching", "featured": false, "is_custom": false}],
     "included_sections": [{"id": "continue_watching", "section_type": "continue_watching",
       "title": "Continue Watching", "featured": false, "is_custom": false,
       "items": [{"content_id": "movie:heat-1995", "type": "movie", "title": "Heat"}]}]}
    """#.utf8)

    private static let libraries = Data(#"""
    {"items": [{"id": "1", "name": "Movies", "type": "movies"}]}
    """#.utf8)

    private func makeController(reading: GatedHomeReading, profile: AccountProfile) throws -> WebSessionController {
        let container = try Self.makeContainer()
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        controller.homeModel = HomeModel(
            client: reading,
            baseURL: URL(string: "http://10.0.0.2:8090")!,
            profile: profile,
            accountName: "laura",
            scope: {
                ProfileScope(
                    baseURL: URL(string: "http://10.0.0.2:8090")!,
                    accessToken: "token",
                    profileID: profile.id,
                    profileToken: nil
                )
            },
            posterWidth: { nil }
        )
        return controller
    }

    private static func makeContainer(server: SavedServer? = nil) throws -> ModelContainer {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        if let server {
            let context = ModelContext(container)
            context.insert(server)
            try context.save()
        }
        return container
    }

    private let profile = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )

    /// The bridge's `home.layout` request arrives right after a profile is
    /// selected, overlapping the session's own background load. It must wait
    /// for that load and answer the loaded rows, not the idle empty page.
    @Test
    func homeLayoutRequestRightAfterSelectionReturnsTheLoadedRows() async throws {
        let reading = GatedHomeReading(layout: Self.layout, libraries: Self.libraries)
        await reading.holdLayouts()
        let controller = try makeController(reading: reading, profile: profile)

        let sessionLoad = Task { try await controller.handleHomeLayout(nil) }
        await reading.waitForLayoutRequest()
        // The bridge request arrives while the background load is held open.
        let request = Task { try await controller.handleHomeLayout(nil) }

        await reading.releaseLayouts()
        let state = try await request.value
        _ = try await sessionLoad.value

        #expect(state.loading == .loaded)
        #expect(state.rows.map(\.id) == ["continue_watching"])
        #expect(state.libraries.map(\.id) == ["1"])
        #expect(state.librariesLoaded == true)
        #expect(await reading.layoutCalls == 1)
    }

    @Test
    func invalidationDuringAHomeReadRefreshesLayoutAndLibrariesBeforeReturning() async throws {
        let reading = GatedHomeReading(layout: Self.layout, libraries: Self.libraries)
        await reading.holdLayouts()
        let controller = try makeController(reading: reading, profile: profile)
        let home = try #require(controller.homeModel)
        let request = Task { try await controller.handleHomeLayout(nil) }
        await reading.waitForLayoutRequest()
        home.invalidate()
        await reading.releaseLayouts()
        _ = try await request.value
        #expect(await reading.layoutCalls == 2)
        #expect(await reading.libraryScopes.count == 2)
        home.invalidate()
        _ = try await controller.handleHomeLayout(nil)
        #expect(await reading.libraryScopes.count == 3)
    }

    @Test
    func explicitHomeRefreshReadsLayoutAndLibrariesAgain() async throws {
        let reading = GatedHomeReading(layout: Self.layout, libraries: Self.libraries)
        let controller = try makeController(reading: reading, profile: profile)
        _ = try await controller.handleHomeLayout(nil)
        _ = try await controller.handleHomeLayout(["refresh": .bool(false)])
        #expect(await reading.layoutCalls == 1)

        let refreshed = try await controller.handleHomeLayout(["refresh": .bool(true)])

        #expect(refreshed.rows.map(\.id) == ["continue_watching"])
        #expect(await reading.layoutCalls == 2)
        #expect(await reading.libraryScopes.count == 2)
    }

    @Test
    func explicitHomeRefreshReportsFailureAndKeepsCachedRows() async throws {
        let reading = GatedHomeReading(layout: Self.layout, libraries: Self.libraries)
        let controller = try makeController(reading: reading, profile: profile)
        let original = try await controller.handleHomeLayout(nil)
        let refresh: [String: WebJSON] = ["refresh": .bool(true)]
        await reading.setLayoutFailure(.network(URLError(.timedOut)))

        let failed = try await controller.handleHomeLayout(refresh)
        #expect(failed.loading == .loaded)
        #expect(failed.failure?.kind == .unreachable)
        #expect(failed.failure?.canRetry == true)
        #expect(failed.rows == original.rows)
        #expect(failed.libraries == original.libraries)
        #expect(try await controller.handleHomeLayout(nil).failure == nil)

        await reading.setLayoutFailure(nil)
        #expect(try await controller.handleHomeLayout(refresh).failure == nil)
    }

    @Test
    func navigationWritesAndResetsRefreshTheServerLayout() async throws {
        let reading = GatedHomeReading(layout: Self.layout, libraries: Self.libraries)
        let controller = try makeController(reading: reading, profile: profile)
        let home = try #require(controller.homeModel)
        let client = ProfileSettingsStub(profile: ProfileRecord(
            id: profile.id, name: profile.name, hasPIN: false, isChild: false, isPrimary: true,
            avatar: "", avatarSource: "none", avatarURL: nil))
        client.definitions = ["home.hide_watched_items", "ui.next_up_new_releases_first"].map { key in
            SettingsManifestDefinition(
                key: key, label: key, description: "", category: "navigation", allowedScopes: ["profile"],
                valueSchema: SettingsValueSchema(type: "boolean"), defaultValue: .bool(false), deprecated: false)
        } + [
            SettingsManifestDefinition(
                key: "ui.next_up_mode", label: "Next up episodes", description: "", category: "navigation",
                allowedScopes: ["profile"], valueSchema: SettingsValueSchema(type: "enum", values: [
                    SettingsSchemaValue(value: .string("combined"), label: "With Continue Watching"),
                    SettingsSchemaValue(value: .string("separate"), label: "Separate row")
                ]), defaultValue: .string("combined"), deprecated: false)
        ]
        let settings = AccountPreferencesModel(client: client, scope: { await home.scope() })
        controller.preferencesModel = settings
        await settings.load()
        var changes: [WebJSON] = []
        controller.emit = { event, payload in
            if event == WebBridgeEvents.homePreferencesChanged, let payload { changes.append(payload) }
        }
        _ = try await controller.handleHomeLayout(nil)
        for definition in client.definitions {
            let key = WebJSON.string(definition.key)
            let value: WebJSON = definition.key == "ui.next_up_mode" ? .string("separate") : .bool(true)
            _ = try await controller.handlePreferencesSet(["key": key, "value": value])
            _ = try await controller.handleHomeLayout(nil)
            _ = try await controller.handlePreferencesReset(["key": key])
            _ = try await controller.handleHomeLayout(nil)
            #expect(changes.suffix(2) == [key, key])
        }
        #expect(await reading.layoutCalls == 7)
    }

    /// The Settings page writes the acting profile's record; after the server
    /// confirms the write, the session's selected profile and the snapshot the
    /// account menu and greeting read must carry the new name, not the one
    /// read at profile selection.
    @Test
    func renamingTheProfileInSettingsUpdatesTheSessionSnapshot() async throws {
        let url = try #require(URL(string: "http://10.0.0.2:8090"))
        let controller = try await makeSignedInController(at: url)
        controller.savedServer = WebSessionController.SavedServerRef(
            baseURL: url, serverID: "srv-1", rememberedProfileID: profile.id
        )
        let picker = ProfilePickerModel(
            client: ProfileListStub(profiles: [profile]),
            baseURL: url,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
        controller.profileModel = picker
        await picker.load()
        controller.didResumeProfile = true
        await picker.choose(profile)
        controller.makeHome(profile)
        controller.emitSnapshotIfChanged()
        #expect(controller.currentSnapshot().profile?.name == "Laura")

        let settings = AccountPreferencesModel(
            client: ProfileSettingsStub(profile: ProfileRecord(
                id: profile.id, name: "Laura", hasPIN: false, isChild: false, isPrimary: true,
                avatar: "", avatarSource: "none", avatarURL: nil)),
            scope: { await picker.scope(for: profile) },
            details: { nil }
        )
        controller.preferencesModel = settings
        await settings.load()

        let state = try await controller.handlePreferencesProfile(["name": .string("Alex")])
        #expect(state.profile?.name == "Alex")
        #expect(picker.stage == .selected(AccountProfile(
            id: profile.id, name: "Alex", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
        )))
        #expect(controller.profileModel === picker)
        #expect(controller.currentSnapshot().profile?.name == "Alex")
        #expect(picker.profiles.first?.name == "Alex")
    }

    @Test
    func signingOutOfTheOnlyRestoredServerPublishesReadyChoices() async throws {
        let url = try #require(URL(string: "https://only.example.test"))
        let controller = try await makeSignedInController(at: url)
        defer { controller.stop() }
        controller.observeSignIn()
        controller.reconcile()
        let model = try #require(controller.signInModel)
        #expect(model.signedInAccount != nil)
        #expect(model.offer == nil)
        var updates: [WebSignInState] = []
        controller.emit = { name, payload in
            if name == WebBridgeEvents.signInChanged, let state = try? payload?.decode(WebSignInState.self) {
                updates.append(state)
            }
        }
        _ = try await controller.handle(command: WebBridgeCommands.signOut, payload: [:])
        #expect(controller.currentStage == .signIn)
        #expect(controller.savedServer?.baseURL == url)
        #expect(controller.profileModel == nil)
        #expect(updates.last?.stage == "ready")
        #expect(updates.last?.passwordLoginAvailable == true)
        #expect(updates.last?.signedInAccount == nil)
    }

    /// A controller on the saved-server/sign-in stage whose restored session
    /// is signed in, so its profile stage is not cleared by the boot read.
    private func makeSignedInController(at url: URL) async throws -> WebSessionController {
        let address = try #require(ServerAddress(url))
        let server = SavedServer(verified: VerifiedServer(address: address, needsSetup: false, serverID: "srv-1"))
        server.isLastUsed = true
        let container = try Self.makeContainer(server: server)
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        let store = StubCredentialStore()
        try store.save(
            StoredCredentials(
                accessToken: "token", refreshToken: "refresh",
                account: SignedInAccount(
                    id: "a1", username: "laura", email: "", role: .user, permissions: [],
                    downloadAllowed: true, passwordChangeRequired: false
                )
            ),
            for: CredentialKey.forServer(at: url)
        )
        let signIn = SignInModel(
            flow: SignInFlow(client: StubAuthenticator(), openBrowser: { _ in }),
            baseURL: url, serverID: "srv-1", store: store
        )
        controller.signInModel = signIn
        await signIn.loadOffer()
        return controller
    }

    /// Leaving a profile for another must not hand the new profile the
    /// previous profile's cached library pages.
    @Test
    func switchingProfilesClearsThePreviousProfilePageCaches() async throws {
        let reading = GatedHomeReading(layout: Self.layout, libraries: Self.libraries)
        let controller = try makeController(reading: reading, profile: profile)
        let other = AccountProfile(
            id: "p-kid", name: "Kid", avatarURL: nil, hasPIN: false, isChild: true, isPrimary: false
        )
        let picker = ProfilePickerModel(
            client: ProfileListStub(profiles: [profile, other]),
            baseURL: URL(string: "http://10.0.0.2:8090")!,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
        controller.profileModel = picker
        await picker.load()
        await picker.choose(other)
        controller.reconcile()
        controller.libraryModels["1"] = LibraryModel(
            client: HomeClient(),
            baseURL: URL(string: "http://10.0.0.2:8090")!,
            library: Library(id: "1", name: "Movies", kind: .movies),
            scope: { nil },
            posterWidth: { nil }
        )

        // Leaving the selected profile drops it and its cached pages.
        picker.switchProfile()
        controller.reconcile()
        #expect(controller.homeModel == nil)
        #expect(controller.libraryModels.isEmpty)
        #expect(controller.pageProfileID == nil)

        // Choosing the same profile again still starts a fresh page cache.
        await picker.choose(profile)
        controller.reconcile()
        #expect(controller.homeModel?.profile.id == profile.id)
        #expect(controller.pageProfileID == profile.id)
        #expect(controller.forYouModel == nil)
    }
}

/// A static profile list for the picker, so the test never touches the network.
nonisolated struct ProfileListStub: ProfileListing {
    let profiles: [AccountProfile]

    func profiles(_ credentials: ProfileCredentials) async throws -> AccountProfileList {
        AccountProfileList(profiles: profiles)
    }

    func verifyPIN(
        profileID: String, pin: String, credentials: ProfileCredentials
    ) async throws -> ProfilePINVerification {
        ProfilePINVerification(valid: false, profileToken: nil, expiresAt: nil)
    }

    func createProfile(
        name: String, isChild: Bool, credentials: ProfileCredentials
    ) async throws -> AccountProfile {
        AccountProfile(id: "p-new", name: name, avatarURL: nil, hasPIN: false, isChild: isChild, isPrimary: false)
    }
}

extension WebSessionControllerProfileHomeTests {
    @Test
    func expiredPresetRefreshesByProfileOrCatalogIDAndRetriesOnce() async throws {
        let pixel = try #require(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        let expired = SiloStubResponse(status: 404, headers: ["Cache-Control": "no-store"])
        let png = SiloStubResponse(status: 200, headers: ["Content-Type": "image/png"], body: pixel)
        let stub = SiloStubHost([expired, png, expired, png])
        let base = stub.baseURL.appending(path: "silo")
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer {
            stub.tearDown()
            try? FileManager.default.removeItem(at: root)
        }
        let old = "/api/v2/profile-avatars/farm-cow.5d41402abc4b2a76b9719d911017c592.png?exp=1&sig=old"
        let new = "/api/v2/profile-avatars/farm-cow.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.png?exp=2&sig=new"
        func profile(_ path: String) throws -> AccountProfile {
            let json = #"{"id":"p-owner","name":"Laura","avatar_source":"preset","avatar_url":"\#(path)"}"#
            return try JSONDecoder().decode(AccountProfile.self, from: Data(json.utf8))
        }
        func catalog(_ path: String) -> ProfilePhotoCatalog {
            ProfilePhotoCatalog(categories: [
                ProfilePhotoCategory(id: "animals", label: "Animals", presets: [
                    ProfilePhotoPreset(id: "farm-cow", label: "Cow", url: "/profile-avatars/farm-cow.png", imageURL: path)
                ])
            ])
        }
        let client = try ProfileStub(profiles: [profile(new)])
        client.catalog = catalog(new)
        let model = ProfilePickerModel(
            client: client, baseURL: base, accountName: "laura", accessToken: { "secret" }, endSession: { _ in })
        model.applyProfileList(try AccountProfileList(profiles: [profile(old)], farmProfilePhotosSupported: true))
        model.profilePhotoCatalog = catalog(old)
        model.photoCache = ProfilePhotoCache(server: base, root: root, session: SiloStubProtocol.session())
        let controller = try WebSessionController(modelContext: ModelContext(Self.makeContainer()), openExternal: { _ in })
        controller.profileModel = model
        let result = try await controller.handleProfilePhoto(["profileID": .string("p-owner")])
        guard case .string(let data) = result else {
            Issue.record("Expected a decoded profile photo")
            return
        }
        #expect(data.hasPrefix("data:image/png;base64,"))
        let pipeline = ArtworkImagePipeline(session: SiloStubProtocol.session(), cacheRoot: root.appending(path: "catalog"))
        let handler = WebArtworkSchemeHandler(controller: controller, pipeline: pipeline)
        let url = try #require(URL(string: base.absoluteString + old))
        let image = try await handler.load(.init(resolvedURL: url, kind: .unknown, mediaID: nil))
        #expect(image.data == pixel)
        #expect(stub.captured.map(\.url.absoluteString) == [old, new, old, new].map { base.absoluteString + $0 })
        #expect(stub.captured.allSatisfy { $0.header("Authorization") == nil })
    }
}
