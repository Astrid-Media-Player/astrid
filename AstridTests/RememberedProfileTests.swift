//
//  RememberedProfileTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// Resuming the profile a server was last used with.
@MainActor
struct RememberedProfileTests {
    private let base = URL(string: "http://10.10.0.2:8090")!
    private let open = AccountProfile(
        id: "p-owner", name: "Laura", avatarURL: nil, hasPIN: false, isChild: false, isPrimary: true
    )
    private let locked = AccountProfile(
        id: "p-child", name: "Sam", avatarURL: nil, hasPIN: true, isChild: true, isPrimary: false
    )

    private func makeModel(
        profiles: [AccountProfile],
        pinValid: Bool = true
    ) -> (ProfilePickerModel, RememberedProfiles) {
        let remembered = RememberedProfiles()
        let model = ProfilePickerModel(
            client: ProfileStub(profiles: profiles, pinValid: pinValid),
            baseURL: base,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in },
            rememberProfile: { remembered.id = $0.id }
        )
        return (model, remembered)
    }

    /// Choosing writes the profile down, so the next launch can resume it.
    @Test
    func choosingAProfileRemembersIt() async throws {
        let (model, remembered) = makeModel(profiles: [open])
        await model.load()

        await model.choose(open)

        #expect(remembered.id == "p-owner")
    }

    /// A remembered profile the list still holds is resumed without a click.
    @Test
    func aRememberedProfileIsResumed() async {
        let (model, _) = makeModel(profiles: [open, locked])
        await model.load()

        await model.resumeRememberedProfile("p-owner")

        #expect(model.stage == .selected(open))
        #expect(model.restoredProfileNotice == nil)
    }

    /// The report: a profile that is gone sends the person to the picker with a
    /// message, instead of opening a page the server would refuse.
    @Test
    func aProfileThatIsGoneReturnsToThePickerWithANotice() async {
        let (model, _) = makeModel(profiles: [open])
        await model.load()

        await model.resumeRememberedProfile("p-deleted")

        #expect(model.stage == .choosing)
        #expect(model.restoredProfileNotice?.contains("no longer on this server") == true)
        #expect(model.restoredProfileNotice?.contains("Choose another") == true)
    }

    /// A PIN-locked profile is resumed to its PIN prompt, not let in: the token
    /// from a previous launch belonged to that session.
    @Test
    func aLockedProfileIsResumedToItsPIN() async {
        let (model, _) = makeModel(profiles: [open, locked])
        await model.load()

        await model.resumeRememberedProfile("p-child")

        #expect(model.stage == .choosing)
        #expect(model.unlocking == "p-child")
        #expect(model.restoredProfileNotice?.contains("Enter the PIN") == true)
    }

    /// Nothing remembered, nothing resumed: the picker is simply shown.
    @Test
    func withNothingRememberedThePickerIsJustShown() async {
        let (model, _) = makeModel(profiles: [open])
        await model.load()

        await model.resumeRememberedProfile(nil)

        #expect(model.stage == .choosing)
        #expect(model.restoredProfileNotice == nil)
        #expect(model.unlocking == nil)
    }

    /// A resume cannot run before the list has arrived: the list is the only
    /// evidence a profile still exists.
    @Test
    func nothingIsResumedBeforeTheListLoads() async {
        let (model, _) = makeModel(profiles: [open])

        await model.resumeRememberedProfile("p-owner")

        #expect(model.stage == .loading)
        #expect(model.restoredProfileNotice == nil)
    }
}

/// The PIN field takes four digits, and only those.
@MainActor
struct ProfilePINTests {
    private func model(_ stub: ProfileStub) -> ProfilePickerModel {
        ProfilePickerModel(
            client: stub,
            baseURL: URL(string: "http://10.10.0.2:8090")!,
            accountName: "laura",
            accessToken: { "token" },
            endSession: { _ in }
        )
    }

    @Test
    func theFieldKeepsFourDigitsAndDropsTheRest() {
        let picker = model(ProfileStub())
        picker.updatePIN("123456")
        #expect(picker.pinEntry == "1234")
    }

    @Test
    func lettersAreDroppedAsTheyArrive() {
        let picker = model(ProfileStub())
        picker.updatePIN("12ab34")
        #expect(picker.pinEntry == "1234")
    }

    /// Continue waits for the fourth digit, so a half-typed PIN is never sent
    /// to be counted as a wrong attempt.
    @Test
    func continueIsOnlyAvailableAtFourDigits() {
        let picker = model(ProfileStub())
        #expect(!picker.canSubmitPIN)

        picker.updatePIN("12")
        #expect(!picker.canSubmitPIN)

        picker.updatePIN("1234")
        #expect(picker.canSubmitPIN)
    }

    @Test
    func aShortPinIsNotSubmitted() async {
        let stub = ProfileStub(profiles: [ProfileStub.lockedChild])
        let picker = model(stub)
        await picker.load()
        await picker.choose(ProfileStub.lockedChild)
        picker.updatePIN("12")

        await picker.submitPIN()

        #expect(picker.stage == .choosing, "an incomplete PIN never reaches the server")
        #expect(picker.unlocking == "p-child")
    }
}

/// Records what the picker asked to remember.
final class RememberedProfiles: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?

    var id: String? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
