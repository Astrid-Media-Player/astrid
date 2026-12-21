//
//  OfflineProfileTests.swift
//  AstridTests
//
//  Launching while the Silo server is unreachable opens the remembered
//  profile's Home (with the connection-interruption screen) instead of an
//  empty profile picker, and recovers the server's own profile list once the
//  connection returns.
//

import Foundation
import Testing

@testable import Astrid

/// A profile listing that fails the way an unreachable server does.
private final class UnreachableProfileListing: ProfileListing, @unchecked Sendable {
    private(set) var profileCalls = 0
    var reachable = false
    var profilesValue: [AccountProfile] = []

    func profiles(_ credentials: ProfileCredentials) async throws -> AccountProfileList {
        profileCalls += 1
        if !reachable { throw SiloAPIError.network(URLError(.cannotConnectToHost)) }
        return AccountProfileList(profiles: profilesValue)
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

/// A profile listing that refuses with an HTTP problem (the server answered).
private final class RefusingProfileListing: ProfileListing, @unchecked Sendable {
    func profiles(_ credentials: ProfileCredentials) async throws -> AccountProfileList {
        throw SiloAPIError.problem(SiloProblem(
            type: "about:blank", title: "Forbidden", status: 403, detail: "", instance: "/api/v2/profiles"))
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

@MainActor
struct OfflineProfileTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let laura = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )
    private let locked = AccountProfile(
        id: "p-child", name: "Sam", avatarURL: nil, hasPIN: true, isChild: true, isPrimary: false
    )

    private func makePicker(
        client: any ProfileListing,
        remembered: AccountProfile?
    ) -> ProfilePickerModel {
        ProfilePickerModel(
            client: client,
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in },
            rememberProfile: { _ in },
            rememberedProfile: remembered
        )
    }

    // MARK: - Remembered profile store

    @Test
    func theRememberedProfileRoundTripsThroughDefaults() {
        let defaults = UserDefaults(suiteName: "offline-profile-\(UUID().uuidString)")!
        let store = RememberedProfileStore(defaults: defaults)
        // The account's `avatar_url` relative path is carried as the internal
        // `silo-avatar:` marker, exactly as the profile decoder produces it.
        let withAvatar = AccountProfile(
            id: "p-owner", name: "Laura",
            avatarURL: URL(string: "silo-avatar:/profile-avatars/laura.png"),
            hasPIN: false, isChild: false, isPrimary: true)

        store.save(withAvatar, forServerKey: "server-a")

        #expect(store.profile(forServerKey: "server-a") == withAvatar)
        #expect(store.profile(forServerKey: "server-b") == nil, "one server's profile is not another's")
        store.remove(forServerKey: "server-a")
        #expect(store.profile(forServerKey: "server-a") == nil)
    }

    // MARK: - Launch fallback

    /// The server is off at launch: the remembered profile's Home opens
    /// directly instead of an empty picker with "Add profile".
    @Test
    func anUnreachableServerOpensTheRememberedProfileInsteadOfAnEmptyPicker() async {
        let client = UnreachableProfileListing()
        let picker = makePicker(client: client, remembered: laura)

        await picker.load()

        #expect(picker.stage == .selected(laura))
        #expect(picker.errorMessage == nil)
    }

    /// A PIN-locked profile is never entered from the local record: its PIN
    /// can only be checked by the server.
    @Test
    func aPinLockedRememberedProfileIsNotEnteredOffline() async {
        let client = UnreachableProfileListing()
        let picker = makePicker(client: client, remembered: locked)

        await picker.load()

        #expect(picker.stage == .choosing)
        #expect(picker.errorMessage != nil)
        #expect(!picker.canCreateProfile)
        #expect(picker.serverUnreachable)

        client.reachable = true
        client.profilesValue = [locked]
        await picker.load()
        #expect(picker.stage == .choosing)
        #expect(picker.profiles == [locked])
        #expect(picker.errorMessage == nil)
    }

    @Test
    func aSuccessfulEmptyListAllowsCreationAfterAnOutage() async {
        let client = UnreachableProfileListing()
        let picker = makePicker(client: client, remembered: nil)
        await picker.load()
        #expect(picker.listLoadFailed)
        #expect(!picker.canCreateProfile)

        client.reachable = true
        await picker.load()
        #expect(!picker.listLoadFailed)
        #expect(!picker.serverUnreachable)
        #expect(picker.canCreateProfile)
        #expect(client.profileCalls == 2)
    }

    /// With nothing remembered there is no profile to open: the picker
    /// reports the failure as before.
    @Test
    func withNothingRememberedThePickerStillReportsTheFailure() async {
        let client = UnreachableProfileListing()
        let picker = makePicker(client: client, remembered: nil)

        await picker.load()

        #expect(picker.stage == .choosing)
        #expect(picker.errorMessage == "The profiles could not be loaded. Check the server and try again.")
    }

    /// A server that answered with a refusal is reachable: the fallback is
    /// only for an unreachable server, never for a refused request.
    @Test
    func aRefusedProfileListDoesNotUseTheOfflineFallback() async {
        let picker = makePicker(client: RefusingProfileListing(), remembered: laura)

        await picker.load()
        #expect(!picker.serverUnreachable)
        #expect(!picker.canCreateProfile)

        #expect(picker.stage == .choosing)
        #expect(picker.errorMessage != nil)
    }

    @Test
    func aRemovedProfileDoesNotKeepItsOfflineHome() async {
        let client = UnreachableProfileListing()
        let picker = makePicker(client: client, remembered: laura)
        await picker.load()
        client.reachable = true
        client.profilesValue = [locked]
        await picker.refreshProfilesInBackground()
        #expect(picker.stage == .choosing)
        #expect(picker.profiles == [locked])
        #expect(picker.restoredProfileNotice != nil)
    }

    /// Once the server answers again, the picker's background refresh gives it
    /// the household's real profile list for a later profile switch.
    @Test
    func theProfileListIsRefreshedOnceTheServerAnswersAgain() async {
        let client = UnreachableProfileListing()
        let picker = makePicker(client: client, remembered: laura)
        await picker.load()
        #expect(picker.stage == .selected(laura))

        client.reachable = true
        client.profilesValue = [laura, locked]
        await picker.refreshProfilesInBackground()

        #expect(picker.stage == .selected(laura), "the active profile is unchanged")
        #expect(picker.profiles.map(\.id) == ["p-owner", "p-child"])
    }
}
