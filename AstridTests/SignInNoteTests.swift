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

    @Test
    func aServerWithoutMethodsHasNoProviderNote() {
        #expect(WebSessionController.signInNotes(offer(providers: [], passwordLogin: false)).isEmpty)
    }

    @Test
    func aNativeBrowserMethodNeedsNoAdditionalNotice() {
        #expect(WebSessionController.signInNotes(offer(providers: [sso()], passwordLogin: false)).isEmpty)
    }

    @Test
    func passwordFormNeedsNoNotice() {
        let notes = WebSessionController.signInNotes(offer(providers: [sso()], passwordLogin: true))
        #expect(notes.isEmpty)
    }

    @Test
    func aServerWithoutTheAppHandoffSaysToUseItsWebPage() {
        let notes = WebSessionController.signInNotes(offer(providers: [sso()], passwordLogin: false, native: false))
        #expect(notes.map(\.id) == ["no-native-handoff"])
    }

    @Test
    func anAvailablePasswordMethodTakesPrecedenceOverUnsupportedBrowserSignIn() {
        let notes = WebSessionController.signInNotes(offer(providers: [sso()], passwordLogin: true, native: false))
        #expect(notes.isEmpty)
    }

    /// An ordinary working sign-in says nothing extra.
    @Test
    func healthySSOAndPasswordNeedNoNotice() {
        let notes = WebSessionController.signInNotes(offer(providers: [sso(), local()], passwordLogin: true))
        #expect(notes.isEmpty)
    }
}
