//
//  DefaultLibraryTabTests.swift
//  AstridTests
//
//  The client-side default library tab preference: its persistence scope,
//  Collections availability gating, fallback resolution and bridge commands.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@Suite("Default library tab preference")
struct DefaultLibraryTabPreferenceTests {
    private func makeDefaults() throws -> (UserDefaults, String) {
        let suite = "astrid.tests.defaultLibraryTab.\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: suite)), suite)
    }

    @Test
    func existingUsersDefaultToRecommended() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DefaultLibraryTabStore(defaults: defaults)
        let scope = DefaultLibraryTabScope(server: "srv-1", account: "a1", profile: "p1")
        #expect(store.storedTab(for: scope) == nil)
        #expect(store.tab(for: scope) == .recommended)
    }

    @Test
    func choicePersistsAcrossStoreInstances() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let scope = DefaultLibraryTabScope(server: "srv-1", account: "a1", profile: "p1")
        DefaultLibraryTabStore(defaults: defaults).save(.collections, for: scope)
        // A new store on the same defaults stands in for an app restart.
        let reopened = DefaultLibraryTabStore(defaults: defaults)
        #expect(reopened.storedTab(for: scope) == .collections)
        #expect(reopened.tab(for: scope) == .collections)
        reopened.remove(for: scope)
        #expect(DefaultLibraryTabStore(defaults: defaults).tab(for: scope) == .recommended)
    }

    @Test
    func preferencesAreScopedToServerAccountAndProfile() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DefaultLibraryTabStore(defaults: defaults)
        let original = DefaultLibraryTabScope(server: "srv-1", account: "a1", profile: "p1")
        store.save(.library, for: original)

        #expect(store.tab(for: original) == .library)
        #expect(store.tab(for: DefaultLibraryTabScope(server: "srv-2", account: "a1", profile: "p1")) == .recommended)
        #expect(store.tab(for: DefaultLibraryTabScope(server: "srv-1", account: "a2", profile: "p1")) == .recommended)
        #expect(store.tab(for: DefaultLibraryTabScope(server: "srv-1", account: "a1", profile: "p2")) == .recommended)
        #expect(DefaultLibraryTabStore.key(for: DefaultLibraryTabScope(server: "", account: "a1", profile: "p1")) == nil)
    }

    @Test
    func unknownStoredValuesFallBackToRecommended() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let scope = DefaultLibraryTabScope(server: "srv-1", account: "a1", profile: "p1")
        let key = try #require(DefaultLibraryTabStore.key(for: scope))
        defaults.set("future-tab", forKey: key)
        #expect(DefaultLibraryTabStore(defaults: defaults).storedTab(for: scope) == nil)
        #expect(DefaultLibraryTabStore(defaults: defaults).tab(for: scope) == .recommended)
    }

    @Test
    func resolutionFallsBackToLibraryOnlyWhenCollectionsIsUnavailable() {
        #expect(DefaultLibraryTab.resolve(.recommended, collectionsAvailable: false) == .recommended)
        #expect(DefaultLibraryTab.resolve(.recommended, collectionsAvailable: true) == .recommended)
        #expect(DefaultLibraryTab.resolve(.library, collectionsAvailable: false) == .library)
        #expect(DefaultLibraryTab.resolve(.library, collectionsAvailable: true) == .library)
        #expect(DefaultLibraryTab.resolve(.collections, collectionsAvailable: false) == .library)
        #expect(DefaultLibraryTab.resolve(.collections, collectionsAvailable: true) == .collections)
    }

    @Test
    func preferenceItemOffersCollectionsOnlyWhenAvailable() {
        let withCollections = WebPreferenceItem.defaultLibraryTab(
            stored: .collections, collectionsAvailable: true)
        #expect(withCollections.key == WebPreferenceItem.defaultLibraryTabKey)
        #expect(withCollections.title == "Default library tab")
        #expect(withCollections.detail == "Choose which tab opens when entering a library.")
        #expect(withCollections.kind == "segmented")
        #expect(withCollections.options.map(\.value) == ["recommended", "library", "collections"])
        #expect(withCollections.value == .string("collections"))
        #expect(withCollections.isSet)
        #expect(withCollections.writeScope == "client_local")
        #expect(WebPreferenceItem.isLocalKey(WebPreferenceItem.defaultLibraryTabKey))

        let withoutCollections = WebPreferenceItem.defaultLibraryTab(
            stored: .collections, collectionsAvailable: false)
        #expect(withoutCollections.options.map(\.value) == ["recommended", "library"])
        // The stored choice stays Collections, but the effective value falls
        // back to Library while Silo reports collections unavailable.
        #expect(withoutCollections.value == .string("library"))
        #expect(withoutCollections.isSet)
    }

    @Test
    func collectionsCapabilityRequiresAvailableStateAndPermission() {
        #expect(CollectionCapabilities(state: "available", allowed: true).isAvailable)
        #expect(!CollectionCapabilities(state: "available", allowed: false).isAvailable)
        #expect(!CollectionCapabilities(state: "disabled", allowed: true).isAvailable)
        #expect(!CollectionCapabilities(state: "not_configured", allowed: true).isAvailable)
        #expect(!CollectionCapabilities(state: "unsupported", allowed: true).isAvailable)
    }
}

@MainActor
@Suite("Default library tab session")
struct DefaultLibraryTabSessionTests {
    private let baseURL = URL(string: "http://10.0.0.2:8090")!
    private let profile = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )

    private func makeDefaults() throws -> (UserDefaults, String) {
        let suite = "astrid.tests.defaultLibraryTab.session.\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: suite)), suite)
    }

    private func makeController(
        defaults: UserDefaults,
        serverID: String = "srv-1",
        accountID: String = "a1",
        profile: AccountProfile? = nil,
        capabilities: CollectionCapabilities? = nil
    ) async throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        let selected = profile ?? self.profile
        controller.defaultLibraryTabStore = DefaultLibraryTabStore(defaults: defaults)
        controller.savedServer = WebSessionController.SavedServerRef(
            baseURL: baseURL, serverID: serverID, rememberedProfileID: selected.id
        )
        let store = StubCredentialStore()
        try store.save(
            StoredCredentials(
                accessToken: "token", refreshToken: "refresh",
                account: SignedInAccount(
                    id: accountID, username: "laura", email: "", role: .user, permissions: [],
                    downloadAllowed: true, passwordChangeRequired: false
                )
            ),
            for: CredentialKey.forServer(at: baseURL)
        )
        let signIn = SignInModel(
            flow: SignInFlow(client: StubAuthenticator(), openBrowser: { _ in }),
            baseURL: baseURL, serverID: serverID, store: store
        )
        controller.signInModel = signIn
        await signIn.loadOffer()
        controller.homeModel = HomeModel(
            client: EmptyDefaultTabHomeReading(),
            baseURL: baseURL,
            profile: selected,
            accountName: "laura",
            scope: {
                ProfileScope(
                    baseURL: self.baseURL, accessToken: "token", profileID: selected.id,
                    profileToken: nil)
            },
            posterWidth: { nil }
        )
        controller.collectionCapabilitiesReader = DefaultTabCapabilityReader(capabilities: capabilities)
        if let capabilities {
            controller.collectionCapabilities = capabilities
        }
        return controller
    }

    private func payload(_ json: String) throws -> [String: WebJSON] {
        try #require(try JSONDecoder().decode(WebJSON.self, from: Data(json.utf8)).objectValue)
    }

    @Test
    func settingAndResettingTheDefaultTabPersistsAndUpdatesTheSnapshot() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = try await makeController(
            defaults: defaults,
            capabilities: CollectionCapabilities(state: "available", allowed: true)
        )
        #expect(controller.currentSnapshot().defaultLibraryTab == "recommended")
        #expect(controller.currentSnapshot().collectionsAvailable == true)

        let cached = try await controller.handlePreferencesState(["cachedOnly": .bool(true)])
        #expect(cached.loading == .idle)
        #expect(cached.groups.flatMap(\.items).contains { $0.key == WebPreferenceItem.defaultLibraryTabKey })
        await #expect(throws: WebBridgeError.self) {
            try await controller.handlePreferencesState(["cachedOnly": .string("true")])
        }
        let state = try await controller.handlePreferencesSet(
            try payload(#"{"key": "astrid.defaultLibraryTab", "value": "library"}"#))
        // Local settings remain available before any Silo preferences have loaded.
        let items = state.groups.flatMap(\.items)
        #expect(items.allSatisfy { $0.writeScope == "client_local" })
        #expect(items.contains { $0.key == WebPreferenceItem.defaultLibraryTabKey && $0.value == .string("library") })
        #expect(items.contains { $0.key == WebPreferenceItem.posterGlowKey })
        #expect(items.contains { $0.key == StillWatching.key })
        #expect(controller.currentSnapshot().defaultLibraryTab == "library")
        #expect(controller.defaultLibraryTabStore.tab(for: try #require(controller.libraryTabScope)) == .library)

        _ = try await controller.handlePreferencesSet(
            try payload(#"{"key": "astrid.defaultLibraryTab", "value": "collections"}"#))
        #expect(controller.currentSnapshot().defaultLibraryTab == "collections")

        _ = try await controller.handlePreferencesReset(
            try payload(#"{"key": "astrid.defaultLibraryTab"}"#))
        #expect(controller.currentSnapshot().defaultLibraryTab == "recommended")
        #expect(controller.defaultLibraryTabStore.storedTab(for: try #require(controller.libraryTabScope)) == nil)
    }

    @Test
    func collectionsCannotBeSelectedWhenUnavailable() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = try await makeController(
            defaults: defaults,
            capabilities: CollectionCapabilities(state: "disabled", allowed: false)
        )
        await #expect(throws: WebBridgeError.self) {
            _ = try await controller.handlePreferencesSet(
                try payload(#"{"key": "astrid.defaultLibraryTab", "value": "collections"}"#))
        }
        #expect(controller.currentSnapshot().defaultLibraryTab == "recommended")
        #expect(controller.currentSnapshot().collectionsAvailable == false)
        let item = controller.localNavigationItems().first {
            $0.key == WebPreferenceItem.defaultLibraryTabKey
        }
        #expect(item?.options.map(\.value) == ["recommended", "library"])
    }

    @Test
    func unavailableStoredCollectionsFallsBackToLibraryInSettings() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let scope = DefaultLibraryTabScope(server: "srv-1", account: "a1", profile: profile.id)
        DefaultLibraryTabStore(defaults: defaults).save(.collections, for: scope)
        let controller = try await makeController(
            defaults: defaults,
            capabilities: CollectionCapabilities(state: "not_configured", allowed: false)
        )
        #expect(controller.currentSnapshot().defaultLibraryTab == "collections")
        #expect(controller.currentSnapshot().collectionsAvailable == false)
        let item = try #require(controller.localNavigationItems().first {
            $0.key == WebPreferenceItem.defaultLibraryTabKey
        })
        #expect(item.options.map(\.value) == ["recommended", "library"])
        #expect(item.value == .string("library"))
        // The stored choice is kept for when the server offers collections again.
        #expect(controller.defaultLibraryTabStore.storedTab(for: scope) == .collections)
    }

    @Test
    func switchingServerOrProfileUsesThatScopesPreference() async throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = try await makeController(
            defaults: defaults,
            capabilities: CollectionCapabilities(state: "available", allowed: true)
        )
        _ = try await first.handlePreferencesSet(
            try payload(#"{"key": "astrid.defaultLibraryTab", "value": "library"}"#))

        let sameServerOtherProfile = try await makeController(
            defaults: defaults,
            profile: AccountProfile(
                id: "p-kid", name: "Kid", avatarURL: nil, hasPIN: false, isChild: true, isPrimary: false),
            capabilities: CollectionCapabilities(state: "available", allowed: true)
        )
        #expect(sameServerOtherProfile.currentSnapshot().defaultLibraryTab == "recommended")

        let otherServer = try await makeController(
            defaults: defaults,
            serverID: "srv-2",
            capabilities: CollectionCapabilities(state: "available", allowed: true)
        )
        #expect(otherServer.currentSnapshot().defaultLibraryTab == "recommended")

        let otherAccount = try await makeController(
            defaults: defaults,
            accountID: "a2",
            capabilities: CollectionCapabilities(state: "available", allowed: true)
        )
        #expect(otherAccount.currentSnapshot().defaultLibraryTab == "recommended")

        // Reopening the original session restores its saved choice.
        let reopened = try await makeController(
            defaults: defaults,
            capabilities: CollectionCapabilities(state: "available", allowed: true)
        )
        #expect(reopened.currentSnapshot().defaultLibraryTab == "library")
    }
}

private nonisolated struct EmptyDefaultTabHomeReading: HomeReading {
    func layout(
        _ scope: ProfileScope, includeCards: Int, itemLimit: Int, posterWidth: Int?
    ) async throws -> HomeLayout {
        HomeLayout(sections: [], includedSections: [])
    }

    func sectionItems(sectionID: String, _ scope: ProfileScope, itemLimit: Int?) async throws -> HomeSection {
        HomeSection(
            id: sectionID, sectionType: "continue_watching", title: "", isFeatured: false,
            isCustom: false, items: [], collections: [], hasMore: false, libraryID: nil)
    }

    func libraries(_ scope: ProfileScope) async throws -> [Library] { [] }
    func dismissCard(surface: String, itemID: String, body: HomeDismissal, _ scope: ProfileScope) async throws {}
    func setFavorite(_ favorite: Bool, itemID: String, _ scope: ProfileScope) async throws {}
    func setWatchlist(_ inWatchlist: Bool, itemID: String, _ scope: ProfileScope) async throws {}
}

private actor DefaultTabCapabilityReader: CollectionCapabilityReading {
    private let capabilities: CollectionCapabilities?

    init(capabilities: CollectionCapabilities?) {
        self.capabilities = capabilities
    }

    func collectionCapabilities(_ scope: ProfileScope) async throws -> CollectionCapabilities {
        guard let capabilities else {
            throw SiloAPIError.malformedProblem(statusCode: 404)
        }
        return capabilities
    }
}
