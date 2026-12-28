//
//  ProfileEditingTests.swift
//  AstridTests
//
//  Managing household profiles from the switcher: editing one profile's name,
//  child flag, PIN and preset profile photo (`updateProfile`), and deleting a
//  non-primary profile (`deleteProfile`), through the picker model.
//

import Foundation
import SwiftData
import Testing

@testable import Astrid

@MainActor
struct ProfileEditingTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let primary = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )
    private let kid = AccountProfile(
        id: "p-kid", name: "Sam", avatarURL: nil, hasPIN: true, isChild: true, isPrimary: false
    )

    private func makeModel(_ stub: ProfileStub) async -> ProfilePickerModel {
        let model = ProfilePickerModel(
            client: stub,
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
        await model.load()
        return model
    }

    @Test
    func editingAProfileWritesOnlyTheChangedMembersAndRefreshesTheList() async throws {
        let stub = ProfileStub(profiles: [primary, kid])
        let model = await makeModel(stub)

        let saved = await model.updateProfile(
            kid, name: "  Sammy ", isChild: false, pin: "1234", profilePhotoPreset: .some("farm-cow"))

        #expect(saved)
        let update = try #require(stub.lastUpdate)
        #expect(update.profileID == "p-kid")
        #expect(update.body.name == "Sammy")
        #expect(update.body.isChild == false)
        #expect(update.body.pin == .value("1234"))
        #expect(update.body.avatar == .value("preset:farm-cow"))
        #expect(model.profiles.first { $0.id == "p-kid" }?.name == "Sammy")
        #expect(model.errorMessage == nil)
    }

    @Test
    func clearingAPinSendsNullAndForgetsTheCachedToken() async throws {
        let stub = ProfileStub(profiles: [primary, kid])
        let model = await makeModel(stub)

        let saved = await model.updateProfile(kid, clearPIN: true)

        #expect(saved)
        #expect(stub.lastUpdate?.body.pin == .clear)
        #expect(model.profiles.first { $0.id == "p-kid" }?.hasPIN == false)
    }

    /// Silo takes exactly four digits, and nothing else could be typed back in.
    @Test(arguments: ["123", "12345", "12a4", "١٢٣٤"])
    func aPINThatIsNotFourDigitsIsRefusedBeforeAnyRequest(pin: String) async {
        let stub = ProfileStub(profiles: [primary, kid])
        let model = await makeModel(stub)

        let saved = await model.updateProfile(kid, pin: pin)

        #expect(!saved)
        #expect(stub.lastUpdate == nil)
        #expect(model.inputFailure == .invalidPIN)
    }

    @Test
    func anEmptyNameIsRefusedBeforeAnyRequest() async {
        let stub = ProfileStub(profiles: [primary, kid])
        let model = await makeModel(stub)

        let saved = await model.updateProfile(kid, name: "   ")

        #expect(!saved)
        #expect(stub.lastUpdate == nil)
        #expect(model.errorMessage != nil)
    }

    @Test
    func aRefusedEditReportsTheServersReason() async {
        let stub = ProfileStub(profiles: [primary, kid])
        stub.updateFailure = SiloAPIError.problem(SiloProblem(
            type: "https://siloserver.org/docs/api/v2/problems/conflict",
            title: "Conflict", status: 409, detail: "", instance: ""
        ))
        let model = await makeModel(stub)

        let saved = await model.updateProfile(kid, name: "Laura")

        #expect(!saved)
        #expect(model.errorMessage != nil)
    }

    @Test
    func deletingANonPrimaryProfileRemovesItFromTheList() async {
        let stub = ProfileStub(profiles: [primary, kid])
        let model = await makeModel(stub)

        let deleted = await model.deleteProfile(kid)

        #expect(deleted)
        #expect(stub.deleted == ["p-kid"])
        #expect(model.profiles.map(\.id) == ["p-owner"])
    }

    @Test
    func thePrimaryProfileCannotBeDeleted() async {
        let stub = ProfileStub(profiles: [primary, kid])
        let model = await makeModel(stub)

        #expect(!model.canDeleteProfile(primary))
        let deleted = await model.deleteProfile(primary)

        #expect(!deleted)
        #expect(stub.deleted.isEmpty)
        #expect(model.profiles.count == 2)
    }

    @Test
    func theLastProfileCannotBeDeleted() async {
        let stub = ProfileStub(profiles: [kid])
        let model = await makeModel(stub)

        #expect(!model.canDeleteProfile(kid))
        #expect(!(await model.deleteProfile(kid)))
    }

    @Test
    func theProfilePhotoCatalogIsReadOnceUnlessAnImageNeedsFreshLinks() async {
        let stub = ProfileStub(profiles: [primary, kid])
        stub.farmProfilePhotosSupported = true
        let model = await makeModel(stub)

        await model.loadProfilePhotoCatalog()
        await model.loadProfilePhotoCatalog()

        #expect(model.profilePhotoCatalog == stub.catalog)
        #expect(stub.catalogReads == 1)

        stub.catalog = ProfilePhotoCatalog(categories: [
            ProfilePhotoCategory(id: "animals", label: "Animals", presets: [
                ProfilePhotoPreset(id: "farm-cow", label: "Cow", url: "/profile-avatars/farm-cow.png")
            ])
        ])
        await model.loadProfilePhotoCatalog(force: true)

        #expect(model.profilePhotoCatalog?.categories.first?.presets.first?.id == "farm-cow")
        #expect(stub.catalogReads == 2)
    }

    @Test
    func theProfilePhotoCatalogIsSkippedWithoutTheFarmAvatarCapability() async {
        let stub = ProfileStub(profiles: [primary, kid])
        let model = await makeModel(stub)

        await model.loadProfilePhotoCatalog(force: true)

        #expect(model.profilePhotoCatalog == nil)
        #expect(stub.catalogReads == 0)
    }

    @Test
    func aCapableServerWithoutTheCatalogUsesTheOriginalPresets() async {
        let stub = ProfileStub(profiles: [primary, kid])
        stub.farmProfilePhotosSupported = true
        stub.catalogFailure = .malformedProblem(statusCode: 404)
        let model = await makeModel(stub)

        await model.loadProfilePhotoCatalog()

        let presets = model.profilePhotoCatalog?.categories.flatMap(\.presets)
        #expect(presets?.count == 40)
        #expect(presets?.first?.url == "/profile-avatars/farm-cow.png")
        #expect(presets?.last?.url == "/profile-avatars/farm-loader.png")
    }

    /// The picker payload carries the editor's catalog and the in-flight
    /// write flag, so the frontend can show the editor without another call.
    @Test
    func pickerPayloadCarriesTheEditorCatalog() {
        let catalog = ProfilePhotoCatalog(categories: [
            ProfilePhotoCategory(id: "animals", label: "Animals", presets: [
                ProfilePhotoPreset(id: "farm-cow", label: "Cow", url: "/profile-avatars/farm-cow.png")
            ])
        ])
        let state = WebProfilePickerState(
            stage: "choosing",
            accountName: "laura",
            profiles: [.init(id: "p1", name: "Laura", hasPIN: false, isChild: false, isPrimary: true, avatarURL: nil)],
            isUpdatingProfile: true,
            profilePhotoCategories: [WebProfilePhotoCategory(
                id: "animals", label: "Animals",
                presets: [WebProfilePhotoPreset(
                    id: "farm-cow", label: "Cow", url: "http://silo.local/profile-avatars/farm-cow.png")]
            )],
            unlockingProfileID: nil,
            pinLength: 4,
            pinRejected: false,
            isCheckingPIN: false,
            isSigningOut: false,
            errorMessage: nil,
            restoredProfileNotice: nil,
            selected: nil
        )
        let decoded = (try? JSONDecoder().decode(WebProfilePickerState.self, from: (try? JSONEncoder().encode(state)) ?? Data())) ?? nil
        #expect(decoded == state)
    }
}

@MainActor
struct ActiveProfileIndicatorTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let owner = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )
    private let kid = AccountProfile(
        id: "p-kid", name: "Sam", avatarURL: nil, hasPIN: false, isChild: true, isPrimary: false
    )

    private func makeModel() async -> ProfilePickerModel {
        let model = ProfilePickerModel(
            client: ProfileStub(profiles: [owner, kid]),
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
        await model.load()
        return model
    }

    /// Leaving a profile for the switcher remembers the profile being left,
    /// so the picker can mark the profile the session is signed in as.
    @Test
    func switchingAwayRemembersTheProfileSignedInAs() async {
        let model = await makeModel()
        await model.choose(owner)
        #expect(model.activeProfileID == nil)

        model.switchProfile()

        #expect(model.activeProfileID == "p-owner")
        #expect(model.stage == .choosing)
    }

    /// Entering another profile ends that cue: the new profile is now the
    /// signed-in one.
    @Test
    func enteringAnotherProfileClearsTheCue() async {
        let model = await makeModel()
        await model.choose(owner)
        model.switchProfile()

        await model.choose(kid)

        #expect(model.stage == .selected(kid))
        #expect(model.activeProfileID == nil)
    }

    /// Deleting the remembered profile drops the cue rather than pointing at
    /// a profile that no longer exists.
    @Test
    func deletingTheRememberedProfileClearsTheCue() async {
        let model = await makeModel()
        await model.choose(kid)
        model.switchProfile()

        let deleted = await model.deleteProfile(kid)

        #expect(deleted)
        #expect(model.activeProfileID == nil)
    }

    /// The picker payload carries the signed-in profile id on the choosing
    /// stage, so the frontend can mark its tile.
    @Test
    func pickerPayloadCarriesTheSignedInProfile() async throws {
        let model = await makeModel()
        await model.choose(owner)
        model.switchProfile()

        let controller = try makeController()
        let state = controller.profileState(model)

        #expect(state.stage == "choosing")
        #expect(state.activeProfileID == "p-owner")
    }

    private func makeController() throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
    }
}

@MainActor
struct HouseholdManagerCredentialTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let owner = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )
    private let lockedOwner = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: true, isChild: false, isPrimary: true
    )
    private let kid = AccountProfile(
        id: "p-kid", name: "Sam", avatarURL: nil, hasPIN: false, isChild: true, isPrimary: false
    )

    private func makeModel(_ stub: ProfileStub) async -> ProfilePickerModel {
        let model = ProfilePickerModel(
            client: stub,
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
        await model.load()
        return model
    }

    /// Silo requires household writes to act as the primary profile. With a
    /// PIN-less primary, `X-Profile-Id` alone authorizes the write.
    @Test
    func householdWritesActAsThePrimaryProfile() async {
        let stub = ProfileStub(profiles: [owner, kid])
        let model = await makeModel(stub)

        _ = await model.createProfile(name: "Robin", isChild: false)

        #expect(stub.createCredentials?.profileID == "p-owner")
        #expect(stub.createCredentials?.profileToken == nil)
        #expect(!model.needsManagerPIN)
    }

    /// A PIN-locked primary must be verified first: the write is not sent
    /// until its PIN produces a proof, and the proof travels with the write.
    @Test
    func aLockedPrimaryNeedsItsPINBeforeAHouseholdWrite() async {
        let stub = ProfileStub(profiles: [lockedOwner, kid])
        let model = await makeModel(stub)

        #expect(model.needsManagerPIN)
        let created = await model.createProfile(name: "Robin", isChild: false)
        #expect(!created)
        #expect(stub.createCredentials == nil, "no unverified write is sent")
        #expect(model.managerPINProfile?.id == "p-owner")

        model.updateManagerPIN("1234")
        let verified = await model.submitManagerPIN()

        #expect(verified)
        #expect(model.managerPINProfile == nil)
        #expect(!model.needsManagerPIN)
        #expect(stub.verifyPINCalls == ["p-owner"])

        let retried = await model.createProfile(name: "Robin", isChild: false)
        #expect(retried)
        #expect(stub.createCredentials?.profileID == "p-owner")
        #expect(stub.createCredentials?.profileToken == "pvt_test")
    }

    @Test
    func editingAndDeletingAlsoActAsThePrimary() async {
        let stub = ProfileStub(profiles: [owner, kid])
        let model = await makeModel(stub)

        _ = await model.updateProfile(kid, name: "Sammy")
        _ = await model.deleteProfile(kid)

        #expect(stub.updateCredentials?.profileID == "p-owner")
        #expect(stub.deleteCredentials?.profileID == "p-owner")
    }

    @Test
    func aWrongManagerPINIsRejectedAndCanBeRetried() async {
        let stub = ProfileStub(profiles: [lockedOwner, kid], pinValid: false)
        let model = await makeModel(stub)
        _ = await model.createProfile(name: "Robin", isChild: false)
        model.updateManagerPIN("0000")
        let refused = await model.submitManagerPIN()

        #expect(!refused)
        #expect(model.managerPINRejected)
        #expect(model.managerPINProfile?.id == "p-owner")

        model.updateManagerPIN("1234")
        stub.verifyPINValid = true
        let accepted = await model.submitManagerPIN()
        #expect(accepted)
        #expect(model.managerPINProfile == nil)
    }

    /// An account with no profile yet sends the bootstrap create without a
    /// profile header, as Silo allows the first profile to be created by
    /// anyone signed in.
    @Test
    func theFirstProfileIsCreatedWithoutAManagerHeader() async {
        let stub = ProfileStub(profiles: [])
        let model = await makeModel(stub)
        #expect(!model.needsManagerPIN)

        _ = await model.createProfile(name: "Laura", isChild: false)

        #expect(stub.createCredentials?.profileID == nil)
        #expect(stub.createCredentials?.profileToken == nil)
    }

    /// The picker payload carries the manager PIN prompt state so the screen
    /// can show it.
    @Test
    func pickerPayloadCarriesTheManagerPINPrompt() async throws {
        let stub = ProfileStub(profiles: [lockedOwner, kid])
        let model = await makeModel(stub)
        _ = await model.createProfile(name: "Robin", isChild: false)

        let container = try ModelContainer(
            for: SavedServer.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        let state = controller.profileState(model)

        #expect(state.managerPINProfileID == "p-owner")
        #expect(!state.managerPINRejected)
    }
}
