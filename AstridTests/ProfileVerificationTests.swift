//
//  ProfileVerificationTests.swift
//  AstridTests
//
//  Silo stops accepting a profile's PIN proof once the PIN changes.
//

@testable import Astrid
import Foundation
import SwiftData
import Testing

@MainActor
struct ProfileVerificationTests {
    /// `get_subtitle_preference_profile_verification_required.json`.
    private static let refusalBody = #"""
    {"type": "https://siloserver.org/docs/api/v2/problems/profile_verification_required",
     "title": "Profile verification required", "status": 403,
     "detail": "The declared profile is locked; verify it and retry with X-Profile-Token.",
     "instance": "urn:silo:request:00000000000000000000001e"}
    """#

    private let host: String
    private let server: URL

    init() throws {
        host = "verify-\(UUID().uuidString.lowercased()).test"
        server = try #require(URL(string: "http://\(host):8090"))
    }

    private func picker(
        hasPIN: Bool = true, isPrimary: Bool = false, stub: ProfileStub? = nil
    ) async -> (ProfilePickerModel, ProfileStub) {
        let profile = AccountProfile(
            id: "p-child", name: "Sam", avatarURL: nil, hasPIN: hasPIN, isChild: false, isPrimary: isPrimary)
        let stub = stub ?? ProfileStub(profiles: [profile])
        let model = ProfilePickerModel(
            client: stub, baseURL: server, accountName: "laura",
            accessToken: { "token" }, endSession: { _ in })
        await model.load()
        await model.choose(profile)
        if hasPIN {
            model.updatePIN("1234")
            await model.submitPIN()
        }
        return (model, stub)
    }

    private func refusal(_ token: String?, server: URL? = nil) -> ProfileVerificationRefusal {
        ProfileVerificationRefusal(url: server ?? self.server, profileID: "p-child", profileToken: token)
    }

    @Test
    func aRefusedProofAsksForThePINAgain() async throws {
        let (model, _) = await picker()
        let kept = ProfilePINVerification(valid: true, profileToken: "other", expiresAt: nil)
        model.profileTokens["p-owner"] = kept
        #expect(model.verificationRefused(refusal("pvt_test")))
        #expect(model.stage == .choosing)
        #expect(model.unlockingProfile?.id == "p-child")
        #expect(model.restoredProfileNotice?.contains("Sam") == true)
        #expect(model.profileTokens == ["p-owner": kept])

        model.updatePIN("5678")
        await model.submitPIN()
        guard case .selected(let entered) = model.stage else {
            Issue.record("the profile was not entered")
            return
        }
        #expect(entered.id == "p-child")
        // An answer to a request sent before the PIN was entered again.
        #expect(!model.verificationRefused(refusal("old")))
        #expect(model.stage == .selected(entered))
    }

    /// Astrid read the profile before its first PIN was set, so choosing it
    /// again must not walk straight back in.
    @Test
    func aFirstPINSetElsewhereLocksTheProfile() async {
        let (model, _) = await picker(hasPIN: false)
        #expect(model.verificationRefused(refusal(nil)))
        #expect(model.unlockingProfile?.requiresUnlock == true)
    }

    @Test
    func anotherServersRefusalIsIgnored() async throws {
        let (model, _) = await picker()
        let other = try #require(URL(string: "http://elsewhere.test:8090"))
        #expect(!model.verificationRefused(refusal("pvt_test", server: other)))
        #expect(model.stage != .choosing)
    }

    /// The primary profile's proof backs household changes made from the picker.
    @Test
    func aRefusedManagerProofIsDroppedWithoutLeavingThePicker() async {
        let (model, _) = await picker(isPrimary: true)
        model.stage = .choosing
        #expect(!model.needsManagerPIN)
        #expect(!model.verificationRefused(refusal("pvt_test")))
        #expect(model.needsManagerPIN)
        #expect(model.unlocking == nil)
    }

    // MARK: - Changing the PIN in Settings

    @Test
    func changingThePINHereProvesTheNewOne() async {
        let (model, stub) = await picker()
        model.profileTokens["p-child"] = ProfilePINVerification(valid: true, profileToken: "old", expiresAt: nil)
        let changed = await model.renewingVerification(pin: "5678") {
            // Another request was refused between the change and the new proof.
            #expect(!model.verificationRefused(refusal("old")))
            return true
        }
        #expect(changed)
        #expect(stub.verifyPINCalls.count == 2)
        #expect(model.stage != .choosing)
        #expect(model.profileTokens["p-child"]?.usableToken == "pvt_test")
    }

    @Test
    func anUnprovenNewPINAsksForIt() async {
        let (model, stub) = await picker()
        stub.verifyPINValid = false
        #expect(await model.renewingVerification(pin: "5678") { true })
        #expect(model.unlocking == "p-child")
    }

    @Test
    func clearingThePINKeepsTheProfileOpen() async {
        let (model, stub) = await picker()
        #expect(await model.renewingVerification(pin: nil) { true })
        #expect(stub.verifyPINCalls.count == 1)
        #expect(model.stage != .choosing)
        #expect(model.profileTokens["p-child"] == nil)
    }

    /// The change itself was refused, because the PIN changed elsewhere first.
    @Test
    func aChangeRefusedForAnOldProofAsksForThePIN() async {
        let (model, _) = await picker()
        let changed = await model.renewingVerification(pin: "5678") {
            model.verificationRefused(refusal("pvt_test"))
        }
        #expect(!changed)
        #expect(model.unlocking == "p-child")
    }

    /// Switching profile drops every proof; a late answer must not add one.
    @Test
    func leavingDuringAPINChangeKeepsNoProof() async {
        let (model, _) = await picker()
        _ = await model.renewingVerification(pin: "5678") {
            model.switchProfile()
            return true
        }
        #expect(model.profileTokens.isEmpty)
        #expect(model.unlocking == nil)
    }

    // MARK: - From the wire

    private func controller(_ picker: ProfilePickerModel) throws -> WebSessionController {
        let container = try ModelContainer(
            for: SavedServer.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let controller = WebSessionController(modelContext: ModelContext(container), openExternal: { _ in })
        controller.profileModel = picker
        controller.didResumeProfile = true
        guard case .selected(let profile) = picker.stage else { return controller }
        controller.homeModel = HomeModel(
            client: HomeClient(session: SiloStubProtocol.session()), baseURL: server, profile: profile,
            accountName: "laura", scope: { await picker.scope(for: profile) }, posterWidth: { nil })
        return controller
    }

    private func refuse(_ body: String, for picker: ProfilePickerModel) async throws {
        SiloStubRegistry.shared.register(host, [.problem(403, body)])
        defer { SiloStubRegistry.shared.remove(host: host) }
        guard case .selected(let profile) = picker.stage, let scope = await picker.scope(for: profile) else {
            Issue.record("no profile selected")
            return
        }
        let client = HomeClient(session: SiloStubProtocol.session(), diagnostics: SiloDiagnostics())
        await #expect(throws: SiloAPIError.self) { _ = try await client.libraries(scope) }
    }

    @Test
    func anyRefusedRequestReturnsTheSessionToPINEntry() async throws {
        let (picker, _) = await picker()
        let controller = try controller(picker)
        defer { controller.stop() }
        try await refuse(Self.refusalBody, for: picker)
        await waitUntilAsync { controller.homeModel == nil }
        #expect(controller.homeModel == nil)
        #expect(picker.unlocking == "p-child")
    }

    @Test
    func anOrdinaryDenialLeavesTheProfileOpen() async throws {
        let (picker, _) = await picker()
        let controller = try controller(picker)
        defer { controller.stop() }
        try await refuse(
            Self.refusalBody.replacingOccurrences(of: "profile_verification_required", with: "permission_denied"),
            for: picker)
        #expect(controller.homeModel != nil)
        #expect(picker.stage != .choosing)
    }
}
