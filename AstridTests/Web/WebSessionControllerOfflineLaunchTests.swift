//
//  WebSessionControllerOfflineLaunchTests.swift
//  AstridTests
//
//  Launching while the Silo server is unreachable: the controller remembers
//  the profile the server was last watched as, offers it to the picker as the
//  offline fallback, and the session reaches the Home stage (with the
//  connection-interruption screen over it) instead of an empty profile picker.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

/// A profile listing that cannot reach the server at all.
private final class OfflineProfileListing: ProfileListing, @unchecked Sendable {
    func profiles(_ credentials: ProfileCredentials) async throws -> AccountProfileList {
        throw SiloAPIError.network(URLError(.cannotConnectToHost))
    }

    func verifyPIN(
        profileID: String, pin: String, credentials: ProfileCredentials
    ) async throws -> ProfilePINVerification {
        ProfilePINVerification(valid: false, profileToken: nil, expiresAt: nil)
    }

    func createProfile(name: String, isChild: Bool, credentials: ProfileCredentials) async throws -> AccountProfile {
        throw SiloAPIError.network(URLError(.cannotConnectToHost))
    }
}

/// A probe that always fails, so the availability monitor is deterministic.
private final class OfflineProbe: ConnectionProbing, @unchecked Sendable {
    func verify(baseURL: URL) async throws {
        throw SiloAPIError.network(URLError(.cannotConnectToHost))
    }
}

@MainActor
struct WebSessionControllerOfflineLaunchTests {
    private let baseURL = URL(string: "http://10.0.0.2:8090")!
    private let profile = AccountProfile(
        id: "p1", name: "Laura", avatarURL: URL(string: "silo-avatar:/profile-avatars/laura.png"),
        hasPIN: false, isChild: false, isPrimary: true
    )

    private func makeController() throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self, OfflineDownloadRecord.self, OfflineProgressRecord.self,
            DownloadSubscriptionRecord.self, DownloadQueuePriorityRecord.self,
            DownloadReplacementRecord.self, DownloadWaitRecord.self, DownloadStoragePreference.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(
            modelContext: ModelContext(container),
            openExternal: { _ in }
        )
        controller.savedServer = WebSessionController.SavedServerRef(
            baseURL: baseURL, serverID: "srv-1", rememberedProfileID: profile.id)
        // Keep the remembered-profile store out of the app's real defaults.
        controller.rememberedProfiles = RememberedProfileStore(
            defaults: UserDefaults(suiteName: "offline-launch-\(UUID().uuidString)")!)
        return controller
    }

    // MARK: - Remembering

    @Test
    func choosingAProfileRemembersItsSnapshotBesideItsID() throws {
        let controller = try makeController()
        defer { controller.stop() }

        controller.rememberProfile(profile)

        #expect(controller.savedServer?.rememberedProfileID == profile.id)
        #expect(controller.rememberedProfileSnapshot() == profile)
    }

    /// A snapshot for a different profile than the remembered id is not
    /// offered: it belongs to a profile the server was no longer using.
    @Test
    func aSnapshotForAnotherProfileIsNotOffered() throws {
        let controller = try makeController()
        defer { controller.stop() }
        controller.rememberProfile(profile)
        controller.savedServer?.rememberedProfileID = "p-other"

        #expect(controller.rememberedProfileSnapshot() == nil)
    }

    @Test
    func forgettingTheRememberedProfileClearsTheStoreAndSavedRecord() throws {
        let controller = try makeController()
        defer { controller.stop() }
        let address = try #require(ServerAddress(baseURL))
        let server = SavedServer(verified: VerifiedServer(address: address, needsSetup: false, serverID: "srv-1"))
        server.isLastUsed = true
        controller.modelContext.insert(server)
        try controller.modelContext.save()

        controller.rememberProfile(profile)
        #expect(server.lastProfileID == profile.id)
        #expect(controller.rememberedProfileSnapshot() == profile)

        controller.forgetRememberedProfile()
        #expect(server.lastProfileID == nil)
        #expect(controller.savedServer?.rememberedProfileID == nil)
        #expect(controller.rememberedProfileSnapshot() == nil)
    }

    @Test
    func unreachableWithoutASavedProfileShowsReconnectionInsteadOfCreation() async throws {
        let controller = try makeController()
        defer { controller.stop() }
        let monitor = ConnectionAvailabilityMonitor(probe: OfflineProbe())
        monitor.delegate = controller
        controller.interruption.monitor = monitor
        controller.profileModel = ProfilePickerModel(
            client: OfflineProfileListing(), baseURL: baseURL, accountName: "laura",
            accessToken: { "token" }, endSession: { _ in }
        )

        let state = try await controller.handleProfileList(nil)
        #expect(controller.currentSnapshot().interruption != nil)
        #expect(state.listLoadFailed)
        #expect(!state.canCreateProfile)
        #expect(controller.homeModel == nil)
    }

    // MARK: - Offline launch reaches Home

    /// The server is unreachable when the profile list is first requested: the
    /// picker selects the remembered profile and the session reaches the Home
    /// stage with the availability monitor watching the server.
    @Test
    func anOfflineProfileListOpensTheRememberedProfilesHome() async throws {
        let controller = try makeController()
        defer { controller.stop() }
        let monitor = ConnectionAvailabilityMonitor(probe: OfflineProbe())
        monitor.delegate = controller
        controller.interruption.monitor = monitor
        controller.rememberProfile(profile)

        controller.homeModel = nil
        controller.profileModel = ProfilePickerModel(
            client: OfflineProfileListing(),
            baseURL: baseURL,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in },
            rememberProfile: { [weak controller] in controller?.rememberProfile($0) },
            rememberedProfile: controller.rememberedProfileSnapshot()
        )
        controller.observeProfiles()

        let pickerState = try await controller.handleProfileList(nil)
        #expect(pickerState.stage == "selected", "the remembered profile is entered without a picker click")

        // The Home stage is built for that profile and availability watching
        // starts (the connection-interruption screen will take over from here).
        #expect(controller.currentSnapshot().stage == .home)
        #expect(controller.homeModel?.profile == profile)
        #expect(controller.interruption.isWatchingAvailability)
        #expect(controller.homeModel?.profile.id == controller.pageProfileID)
    }
    /// An offline launch with playable local media reports it in the
    /// interruption payload even before a download manager has been created,
    /// so the connection screen can offer the offline Downloads library.
    @Test
    func offlineLaunchReportsPlayableLocalDownloadsBeforeTheManagerExists() async throws {
        let controller = try makeController()
        defer { controller.stop() }
        let root = FileManager.default.temporaryDirectory
            .appending(path: "astrid-offline-launch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = OfflineDownloadStore(root: root)
        controller.downloadsStore = store
        let record = OfflineDownloadRecord(
            serverURL: baseURL.absoluteString, profileID: profile.id,
            entry: DownloadEntry(id: "dl-1", contentID: "movie:heat", status: "ready"),
            title: "Heat", subtitle: nil, kind: "movie",
            seriesID: nil, seasonNumber: nil, episodeNumber: nil, phase: .ready)
        record.hasManifest = true
        record.mediaFileName = "media.mp4"
        controller.modelContext.insert(record)
        try controller.modelContext.save()
        let media = store.mediaURL(
            serverURL: baseURL.absoluteString, profileID: profile.id,
            downloadID: "dl-1", fileName: "media.mp4")
        try FileManager.default.createDirectory(
            at: media.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("0123456789ab".utf8).write(to: media)

        let monitor = ConnectionAvailabilityMonitor(probe: OfflineProbe())
        monitor.delegate = controller
        controller.interruption.monitor = monitor
        controller.rememberProfile(profile)
        controller.homeModel = nil
        controller.profileModel = ProfilePickerModel(
            client: OfflineProfileListing(),
            baseURL: baseURL,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in },
            rememberProfile: { [weak controller] in controller?.rememberProfile($0) },
            rememberedProfile: controller.rememberedProfileSnapshot()
        )
        controller.observeProfiles()
        #expect(controller.downloadsManager == nil)
        #expect(controller.hasLocalPlayableDownload())

        let pickerState = try await controller.handleProfileList(nil)
        #expect(pickerState.stage == "selected")
        await waitUntil { controller.currentSnapshot().interruption != nil }
        let interruption = try #require(controller.currentSnapshot().interruption)
        #expect(interruption.hasLocalDownloads)
        #expect(controller.downloadsManager?.records.contains(where: \.isPlayable) == true)
    }

}
