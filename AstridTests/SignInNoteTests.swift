//
//  SignInNoteTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// The lines under the sign-in buttons. Each one exists because the server
/// said so, so these tests pin both when a note appears and when it must not.
@MainActor
struct SignInNoteTests {
    private func sso() -> SignInProvider {
        SignInProvider(
            id: "plugin:5:oidc", displayName: "Single sign-on", mode: .oauth, iconURL: nil,
            nativeStartPath: "/api/v2/auth/oauth/5/native/start", isDefault: true
        )
    }

    private func local() -> SignInProvider {
        SignInProvider(id: "local", displayName: "Silo account", mode: .credentials,
                       iconURL: nil, nativeStartPath: nil, isDefault: false)
    }

    private func offer(
        providers: [SignInProvider],
        passwordLogin: Bool,
        native: Bool = true
    ) -> SignInFlow.Offer {
        SignInFlow.Offer(providers: providers, passwordLoginAvailable: passwordLogin, nativeSignInServed: native)
    }

    private var passwordDisabledNote: WebSessionController.Note? {
        WebSessionController.signInNotes(offer(providers: [sso()], passwordLogin: false))
            .first { $0.id == "password-sign-in-disabled" }
    }

    /// The live server's answer: one SSO provider, `password_login: false`, and
    /// no `local` provider, which is how the server says passwords are off.
    @Test
    func aServerWithoutALocalProviderAndWithoutPasswordLoginSaysPasswordsAreDisabled() {
        let note = passwordDisabledNote
        #expect(note?.text == "Signing in with passwords is disabled for this Silo instance.")
    }

    /// A fresh server lists no `local` provider and answers `password_login:
    /// false`, but password sign-in is still on and signup creates the account.
    /// Calling that "disabled" would tell a person their password is useless.
    @Test
    func anEmptyServerDoesNotClaimPasswordsAreDisabled() {
        #expect(WebSessionController.signInNotes(offer(providers: [], passwordLogin: false)).isEmpty)
    }

    /// A password-capable instance must not be called disabled.
    @Test
    func aServerThatStillTakesPasswordsIsNotCalledDisabled() {
        let notes = WebSessionController.signInNotes(offer(providers: [sso(), local()], passwordLogin: true))
        #expect(!notes.contains { $0.id == "password-sign-in-disabled" })
    }

    /// `local` still listed with `password_login: false` has an exact meaning in
    /// the contract ("no listed provider takes a password"), not the switch, so
    /// this screen does not claim the switch is off.
    @Test
    func aListedLocalProviderAloneIsNotTheSwitchBeingOff() {
        let notes = WebSessionController.signInNotes(offer(providers: [sso(), local()], passwordLogin: false))
        #expect(!notes.contains { $0.id == "password-sign-in-disabled" })
    }

    @Test
    func passwordFormNeedsNoNotice() {
        let notes = WebSessionController.signInNotes(offer(providers: [sso()], passwordLogin: true))
        #expect(notes.isEmpty)
    }

    @Test
    func aServerWithoutTheAppHandoffSaysToUseItsWebPage() {
        let notes = WebSessionController.signInNotes(offer(providers: [sso()], passwordLogin: false, native: false))
        #expect(notes.map(\.id) == ["password-sign-in-disabled", "no-native-handoff"])
    }

    /// An ordinary working sign-in says nothing extra.
    @Test
    func healthySSOAndPasswordNeedNoNotice() {
        let notes = WebSessionController.signInNotes(offer(providers: [sso(), local()], passwordLogin: true))
        #expect(notes.isEmpty)
    }
}
