//
//  SignInProviderTests.swift
//  AstridTests
//

import Foundation
import Testing

@testable import Astrid

/// Decoding pinned to the official contract fixture
/// `list_auth_providers_ok.json` from the Silo Server repository, so the models
/// are checked against what the server publishes rather than a hand-made shape.
struct SignInProviderTests {
    @Test
    func theOfficialFixtureDecodesWithEveryServerSuppliedDetail() throws {
        let list = try JSONDecoder().decode(SignInProviderList.self, from: Fixture.listAuthProviders)

        #expect(list.passwordLogin)
        #expect(list.providers.map(\.id) == ["local", "plugin-3"])

        let local = try #require(list.providers.first)
        #expect(local.displayName == "Silo account")
        #expect(local.mode == .credentials)
        #expect(local.isDefault)
        #expect(local.nativeStartPath == nil)
        #expect(!local.supportsNativeSignIn)

        let sso = try #require(list.providers.last)
        #expect(sso.displayName == "Example SSO")
        #expect(sso.mode == .oauth)
        #expect(sso.iconURL == URL(string: "https://plugins.example.test/icon.svg"))
        #expect(sso.nativeStartPath == "/api/v2/auth/oauth/3/native/start")
        #expect(sso.supportsNativeSignIn)
    }

    /// The contract says clients ignore modes they do not know: a future mode
    /// must not fail the whole list, only that provider.
    @Test
    func anUnknownModeIsKeptWithoutBreakingTheList() throws {
        let json = Data(#"""
        {"items":[
          {"id":"x","display_name":"Future","mode":"passkey","default":false},
          {"id":"y","display_name":"SSO","mode":"oauth","default":true,
           "native_start_path":"/api/v2/auth/oauth/9/native/start"}
        ],"password_login":false}
        """#.utf8)
        let list = try JSONDecoder().decode(SignInProviderList.self, from: json)

        #expect(list.providers.map(\.mode) == [.other("passkey"), .oauth])
        #expect(!list.providers[0].supportsNativeSignIn)
        #expect(list.providers[1].supportsNativeSignIn)
    }

    /// An oauth provider without the native start offers no native sign-in;
    /// the contract says an app must not invent one.
    @Test
    func anOAuthProviderWithoutNativeStartIsNotOffered() throws {
        let json = Data(#"""
        {"items":[{"id":"p","display_name":"No handoff","mode":"oauth","default":false}],
         "password_login":false}
        """#.utf8)
        let list = try JSONDecoder().decode(SignInProviderList.self, from: json)
        #expect(!list.providers[0].supportsNativeSignIn)
    }

    /// A missing icon is "the provider ships none", never a failed response,
    /// and an icon that is not a URL is no icon either.
    @Test
    func anUnusableIconIsNoIcon() throws {
        let json = Data(#"""
        {"items":[{"id":"p","display_name":"P","mode":"oauth","default":false,"icon_url":"not a url"}],
         "password_login":true}
        """#.utf8)
        let list = try JSONDecoder().decode(SignInProviderList.self, from: json)
        #expect(list.providers[0].iconURL == nil)
    }

    /// A live server answered `icon_url: "/api/v2/plugin-content/...sso.png"`:
    /// a path below the server base, to be resolved against it with any
    /// reverse-proxy prefix, not an absolute URL.
    @Test
    func aRelativeIconIsResolvedAgainstTheSavedServerBase() throws {
        let json = Data(#"""
        {"items":[{"id":"plugin:5:oidc","display_name":"Single sign-on","mode":"oauth","default":true,
          "icon_url":"/api/v2/plugin-content/plugins/5/assets/sso.png",
          "installation_id":"5","native_start_path":"/api/v2/auth/oauth/5/native/start"}],
         "password_login":false}
        """#.utf8)
        let list = try JSONDecoder().decode(SignInProviderList.self, from: json)
        let provider = try #require(list.providers.first)
        let base = try #require(URL(string: "https://example.com/silo"))

        #expect(provider.supportsNativeSignIn)
        #expect(
            provider.resolvedIconURL(against: base)?.absoluteString
                == "https://example.com/silo/api/v2/plugin-content/plugins/5/assets/sso.png"
        )
    }

    @Test
    func anAbsoluteIconIsUsedAsGiven() throws {
        let base = try #require(URL(string: "https://example.com/silo"))
        let provider = try #require(
            try JSONDecoder().decode(SignInProviderList.self, from: Fixture.listAuthProviders).providers.last
        )
        #expect(provider.resolvedIconURL(against: base)?.absoluteString == "https://plugins.example.test/icon.svg")
    }

    @Test
    func theHandshakeFixtureDecodes() throws {
        let capabilities = try JSONDecoder().decode(OAuthCapabilities.self, from: Fixture.oauthCapabilities)
        #expect(capabilities.native)
        #expect(capabilities.state == .available)
        #expect(capabilities.supportsNativeSignIn)
    }

    @Test
    func aServerWithoutTheNativeHandoffIsNotOffered() throws {
        let json = Data(#"{"state":"not_configured","available":false,"native":false}"#.utf8)
        let capabilities = try JSONDecoder().decode(OAuthCapabilities.self, from: json)
        #expect(capabilities.state == .notConfigured)
        #expect(!capabilities.supportsNativeSignIn)
    }
}

/// Copies of the fixtures the Silo Server repository publishes under
/// `contracts/api/v2/fixtures`, so the models are checked against the
/// contract's own examples.
///
/// A literal, not a property: a `#require` inside a computed property is
/// reported against the property, not the test that failed.
enum Fixture {
    static let listAuthProviders = Data(#"""
    {
      "items": [
        {
          "id": "local",
          "display_name": "Silo account",
          "mode": "credentials",
          "default": true
        },
        {
          "id": "plugin-3",
          "display_name": "Example SSO",
          "mode": "oauth",
          "default": false,
          "icon_url": "https://plugins.example.test/icon.svg",
          "installation_id": "3",
          "native_start_path": "/api/v2/auth/oauth/3/native/start"
        }
      ],
      "password_login": true
    }
    """#.utf8)

    /// `get_oauth_handshake_capabilities_ok.json`.
    static let oauthCapabilities = Data(#"""
    {
      "revision": "e99dc8041e638f8e503180660dae50ef92a7243a6738287f15a35e8067900fd9",
      "state": "available",
      "available": true,
      "native": true,
      "linking": true,
      "provider_logout": true,
      "stable_callback": true,
      "select_account": true
    }
    """#.utf8)

    /// `complete_oauth_login_native_ok.json`.
    static let completeOAuthLoginNative = Data(#"""
    {
      "access_token": "acc",
      "refresh_token": "ref",
      "expires_in": 3600,
      "next": "/",
      "user": {
        "id": "1",
        "username": "laura",
        "email": "laura@example.test",
        "role": "user",
        "permissions": ["marker_edit"],
        "download_allowed": true,
        "password_change_required": false
      }
    }
    """#.utf8)
}
