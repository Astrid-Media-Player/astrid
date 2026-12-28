//
//  AccountProfileTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// Profiles, decoded from the contract's own fixtures, and the picker built on
/// them.
struct AccountProfileTests {
    @Test
    func theOfficialProfilesFixtureDecodes() throws {
        let list = try JSONDecoder().decode(AccountProfileList.self, from: ProfileFixture.listProfiles)

        let profile = try #require(list.profiles.first)
        #expect(list.profiles.count == 1)
        #expect(profile.id == "p-owner")
        #expect(profile.name == "Laura")
        #expect(profile.hasPIN == false)
        #expect(profile.isPrimary)
        #expect(!profile.isChild)
        #expect(!profile.requiresUnlock)
    }

    /// `avatar_url` is relative, like the SSO icon: resolved against the saved
    /// server base and keeping a reverse-proxy prefix.
    @Test
    func theRelativeProfilePhotoResolvesAgainstTheServerBase() throws {
        let list = try JSONDecoder().decode(AccountProfileList.self, from: ProfileFixture.listProfiles)
        let profile = try #require(list.profiles.first)
        let base = try #require(URL(string: "https://example.com/silo"))

        #expect(
            profile.resolvedProfilePhotoURL(against: base)?.absoluteString
                == "https://example.com/silo/profile-avatars/farm-cow.png"
        )
    }

    @Test
    func aProfileWithNoProfilePhotoResolvesToNothing() throws {
        let json = Data(#"{"items":[{"id":"p","name":"Sam","has_pin":false,"is_child":false,"is_primary":false}]}"#.utf8)
        let list = try JSONDecoder().decode(AccountProfileList.self, from: json)
        let base = try #require(URL(string: "https://silo.example"))
        #expect(list.profiles.first?.resolvedProfilePhotoURL(against: base) == nil)
    }

    @Test
    func anAcceptedPinCarriesItsToken() throws {
        let verification = try JSONDecoder().decode(ProfilePINVerification.self, from: ProfileFixture.pinAccepted)
        #expect(verification.valid)
        #expect(verification.profileToken == "pvt_fixture")
        #expect(verification.expiresAt != nil)
    }

    /// The refused answer is `valid: false` with no token and no expiry.
    @Test
    func expiredOrMalformedProofCannotUnlockAProfile() {
        let proof = ProfilePINVerification(valid: true, profileToken: "expired", expiresAt: .distantPast)
        #expect(proof.usableToken == nil)
        let data = Data(#"{"valid":true,"profile_token":"example","expires_at":"invalid"}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ProfilePINVerification.self, from: data) }
    }

    @Test
    func aRefusedPinCarriesNoToken() throws {
        let verification = try JSONDecoder().decode(ProfilePINVerification.self, from: ProfileFixture.pinRefused)
        #expect(!verification.valid)
        #expect(verification.profileToken == nil)
        #expect(verification.expiresAt == nil)
    }
}

/// The profile endpoints: paths built from documented patterns, and the picker
/// that drives them.
@MainActor
struct ProfileEndpointsTests {
    private let base = URL(string: "http://10.10.0.2:8090")!

    @Test
    func theVerifyPinPathIsTheDocumentedOneBelowTheServerBase() throws {
        let url = ProfileRequestURL.verifyPIN(profileID: "p-owner", baseURL: base)
        #expect(url.absoluteString == "http://10.10.0.2:8090/api/v2/profiles/p-owner/verify-pin")
    }

    /// An identifier cannot escape its path segment and reach another
    /// operation. `URL.path` reads back decoded, so the wire form is what is
    /// asserted: `a%2Fb` stays one segment.
    @Test
    func anIdentifierCannotEscapeItsSegment() throws {
        let url = ProfileRequestURL.verifyPIN(profileID: "a/b", baseURL: base)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.percentEncodedPath == "/api/v2/profiles/a%2Fb/verify-pin")
    }

    @Test
    func choosingAProfileWithoutAPinSelectsItAtOnce() async throws {
        let open = AccountProfile(
            id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
        )
        let model = ProfilePickerModel(
            client: ProfileStub(profiles: [open]),
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
        await model.load()
        let profile = try #require(model.profiles.first)

        await model.choose(profile)

        #expect(model.stage == .selected(profile))
        #expect(model.unlocking == nil)
    }

    @Test
    func choosingAPinLockedProfileAsksForThePinFirst() async throws {
        let model = ProfilePickerModel(
            client: ProfileStub(profiles: [ProfileStub.lockedChild]),
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
        await model.load()
        let profile = try #require(model.profiles.first)

        await model.choose(profile)

        #expect(model.unlocking == profile.id)
        #expect(model.unlockingProfile?.name == profile.name)
        #expect(model.stage == .choosing)
    }

    @Test
    func cancellingWhileObtainingCredentialsCannotUnlockAProfile() async throws {
        let client = ProfileStub(profiles: [ProfileStub.lockedChild])
        var cancel: (() -> Void)?
        let model = ProfilePickerModel(client: client, baseURL: base, accountName: "test",
                                       accessToken: { cancel?(); return "token" }, endSession: { _ in })
        await model.load()
        let profile = try #require(model.profiles.first)
        await model.choose(profile)
        model.updatePIN("1234")
        cancel = { [weak model] in model?.cancelUnlock() }
        await model.submitPIN()
        #expect(model.stage == .choosing)
        #expect(model.profileToken(for: profile) == nil)
        #expect(!model.isCheckingPIN)
        #expect(model.pinEntry.isEmpty)
    }

    @Test
    func awrongPinIsReportedAndCanBeTriedAgain() async throws {
        let client = ProfileStub(profiles: [ProfileStub.lockedChild], pinValid: false)
        let model = ProfilePickerModel(client: client, baseURL: base, accountName: "laura", accessToken: { "token" }, endSession: { _ in })
        await model.load()
        await model.choose(try #require(model.profiles.first))
        model.updatePIN("0000")

        await model.submitPIN()

        #expect(model.pinRejected)
        #expect(model.stage == .choosing, "a wrong PIN must not sign anyone in")
        #expect(model.pinEntry.isEmpty, "the field clears so the next try starts clean")
    }

    @Test
    func anacceptedPinSelectsTheProfileAndKeepsTheToken() async throws {
        let client = ProfileStub(profiles: [ProfileStub.lockedChild])
        let model = ProfilePickerModel(client: client, baseURL: base, accountName: "laura", accessToken: { "token" }, endSession: { _ in })
        await model.load()
        let profile = try #require(model.profiles.first)
        await model.choose(profile)
        model.updatePIN("1234")

        await model.submitPIN()

        #expect(model.stage == .selected(profile))
        #expect(model.profileToken(for: profile) == "pvt_test")
    }

    /// Switching goes back to the picker without ending the sign-in: only the
    /// choice of who is watching changes.
    @Test
    func switchingReturnsToThePickerWithEveryProfileStillListed() async throws {
        let owner = AccountProfile(
            id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
        )
        let model = ProfilePickerModel(
            client: ProfileStub(profiles: [owner, ProfileStub.lockedChild]),
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
        await model.load()
        await model.choose(owner)
        #expect(model.stage == .selected(owner))

        model.switchProfile()

        #expect(model.stage == .choosing)
        #expect(model.profiles.count == 2)
        #expect(model.errorMessage == nil)
    }

    /// Whoever is at the picker after a switch may not be the person who typed
    /// the PIN, so no earlier proof opens the profile or its household changes.
    @Test
    func switchingBackToALockedProfileAsksForItsPinAgain() async throws {
        let model = ProfilePickerModel(
            client: ProfileStub(profiles: [ProfileStub.lockedChild]),
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
        await model.load()
        let profile = try #require(model.profiles.first)
        await model.choose(profile)
        model.updatePIN("1234")
        await model.submitPIN()
        #expect(model.stage == .selected(profile))

        model.switchProfile()
        await model.choose(profile)

        #expect(model.stage == .choosing)
        #expect(model.unlocking == profile.id)
        #expect(model.profileToken(for: profile) == nil)
    }

    @Test
    func switchingAbandonsAHalfTypedPin() async throws {
        let model = ProfilePickerModel(
            client: ProfileStub(profiles: [ProfileStub.lockedChild]),
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
        await model.load()
        await model.choose(try #require(model.profiles.first))
        model.updatePIN("12")

        model.switchProfile()

        #expect(model.unlocking == nil)
        #expect(model.pinEntry.isEmpty)
        #expect(!model.pinRejected)
    }

    /// Signing out from the picker runs the session's own sign-out, which is
    /// what opens the provider's end-session page afterwards. The picker must
    /// not reimplement it.
    @Test
    func creatingAProfileAddsItToThePicker() async throws {
        let client = ProfileStub(profiles: [ProfileStub.lockedChild], maxProfiles: 5)
        let model = ProfilePickerModel(client: client, baseURL: base, accountName: "laura", accessToken: { "token" }, endSession: { _ in })
        await model.load()
        #expect(model.canCreateProfile)

        let created = await model.createProfile(name: "  Alex  ", isChild: true)

        #expect(created)
        #expect(client.created?.name == "Alex")
        #expect(client.created?.isChild == true)
        #expect(model.profiles.map(\.name) == ["Sam", "Alex"])
        #expect(model.errorMessage == nil)
    }

    @Test
    func aProfileAtTheHouseholdLimitIsNotOfferedAndARefusalIsExplained() async throws {
        let client = ProfileStub(profiles: [ProfileStub.lockedChild], maxProfiles: 1)
        let model = ProfilePickerModel(client: client, baseURL: base, accountName: "laura", accessToken: { "token" }, endSession: { _ in })
        await model.load()
        #expect(!model.canCreateProfile)

        client.createFailure = SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/conflict",
            title: "Conflict", status: 409, detail: "", instance: ""
        ))
        let created = await model.createProfile(name: "Alex", isChild: false)
        #expect(!created)
        #expect(model.errorMessage == "That name is already in use, or this account has no room for another profile.")
    }

    @Test
    func signingOutFromThePickerEndsTheSession() async throws {
        let ended = SignOutProbe()
        let model = ProfilePickerModel(
            client: ProfileStub(),
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { openURL in
                await ended.record()
                openURL(URL(string: "https://id.example.test/logout")!)
            }
        )

        await model.signOut { url in
            Task { await ended.recordOpened(url) }
        }

        #expect(await ended.didEnd)
        // The browser action is fire-and-forget inside the closure.
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await ended.opened == URL(string: "https://id.example.test/logout"))
        #expect(!model.isSigningOut, "the button re-enables once the session is gone")
    }

    /// A profile edit confirmed on the Settings page is applied to the profile
    /// the person is watching as, so every screen reading it shows the new
    /// details without re-selecting the profile.
    @MainActor
    @Test
    func updatingTheActingProfileChangesTheSelectedProfileAndKeepsItInTheList() async throws {
        let owner = AccountProfile(
            id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
        )
        let model = ProfilePickerModel(
            client: ProfileStub(profiles: [owner, ProfileStub.lockedChild]),
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
        await model.load()
        await model.choose(owner)

        let changed = model.updateActingProfile(
            name: "Alex", profilePhotoURL: nil, hasPIN: true, isChild: false
        )

        #expect(changed)
        #expect(model.stage == .selected(AccountProfile(
            id: "p-owner", name: "Alex", avatarURL: nil, hasPIN: true, isChild: false, isPrimary: true
        )))
        #expect(model.profiles.first?.name == "Alex")
        #expect(model.profiles.first?.hasPIN == true)
        #expect(model.profiles.last?.name == "Sam", "other profiles are untouched")
        #expect(model.profileToken(for: owner) == nil)
    }

    /// A write is only applied to a profile currently being watched as.
    @MainActor
    @Test
    func updatingTheActingProfileDoesNothingWhileChoosing() async {
        let model = ProfilePickerModel(
            client: ProfileStub(profiles: [ProfileStub.lockedChild]),
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
        await model.load()

        let changed = model.updateActingProfile(name: "Alex", profilePhotoURL: nil, hasPIN: false, isChild: false)

        #expect(!changed)
        #expect(model.profiles.first?.name == "Sam")
    }

    @Test
    func aSessionThatHasEndedSaysSoInsteadOfLoading() async {
        let model = ProfilePickerModel(
            client: ProfileStub(),
            baseURL: base,
            accountName: "laura",
            accessToken: { nil },
            endSession: { _ in }
        )
        await model.load()

        #expect(model.profiles.isEmpty)
        #expect(model.errorMessage?.contains("session has ended") == true)
    }
}
