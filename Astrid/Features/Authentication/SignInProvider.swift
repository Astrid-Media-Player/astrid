//
//  SignInProvider.swift
//  Astrid
//

import Foundation

/// One way a Silo server lets someone sign in, as `listAuthProviders`
/// describes it.
///
/// Everything a button shows comes from the server: its label, its icon and
/// its mode. Astrid names no provider of its own, so a server that adds or
/// renames one needs no client change.
nonisolated struct SignInProvider: Identifiable, Equatable, Sendable {
    /// Provider id, and the value `login` takes as `provider`.
    let id: String
    /// Label for the sign-in button.
    let displayName: String
    /// How the provider authenticates.
    let mode: Mode
    /// Icon shown next to the button, when the provider ships one.
    let iconURL: URL?
    /// Path of `startNativeOAuthLogin` below the server base, for an oauth
    /// provider while native OAuth sign-in is served.
    let nativeStartPath: String?
    /// Whether this is the provider a login without a name would use.
    let isDefault: Bool

    /// How a provider authenticates. The contract says clients ignore modes
    /// they do not know, so an unknown one is kept as `other` rather than
    /// failing the whole response.
    enum Mode: Equatable, Sendable {
        case credentials
        case oauth
        case network
        case other(String)
    }

    /// Whether Astrid can complete this sign-in on its own.
    ///
    /// Only the native handoff is implemented: the provider must be an oauth
    /// provider that advertises the start path, because that is the flow that
    /// returns to this app and is redeemed at the server the person saved.
    var supportsNativeSignIn: Bool {
        guard mode == .oauth else { return false }
        guard let nativeStartPath else { return false }
        return nativeStartPath.wholeMatch(of: /\/api\/v2\/auth\/oauth\/[0-9]+\/native\/start/) != nil
    }
}

extension SignInProvider: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case mode
        case iconURL = "icon_url"
        case nativeStartPath = "native_start_path"
        case isDefault = "default"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        displayName = try container.decode(String.self, forKey: .displayName)
        mode = Self.mode(from: try container.decodeIfPresent(String.self, forKey: .mode))
        iconURL = Self.iconURL(from: try container.decodeIfPresent(String.self, forKey: .iconURL))
        nativeStartPath = try container.decodeIfPresent(String.self, forKey: .nativeStartPath)
        isDefault = try container.decode(Bool.self, forKey: .isDefault)
    }

    /// `icon_url` is a URI reference, not necessarily absolute: a live server
    /// answers `/api/v2/plugin-content/...`, which is below the server base
    /// and keeps its reverse-proxy path prefix. A relative reference is stored
    /// here and resolved against the saved base when the icon is shown; a value
    /// that is not a usable URL at all is "no icon", never a failed response.
    private static func iconURL(from value: String?) -> URL? {
        guard let value, !value.isEmpty else { return nil }
        if value.hasPrefix("/") {
            // A path below the server base; resolved with the base's prefix.
            return URL(string: "silo-icon:\(value)")
        }
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    /// The icon as a URL the app can load for a server at `baseURL`: an
    /// absolute URL is used as given, and a path below the server base is
    /// joined to that base, keeping any reverse-proxy path prefix.
    func resolvedIconURL(against baseURL: URL) -> URL? {
        guard let iconURL else { return nil }
        let raw = iconURL.scheme == "silo-icon"
            ? String(iconURL.absoluteString.dropFirst("silo-icon:".count))
            : iconURL.absoluteString
        switch ArtworkURLResolver.resolve(raw, against: baseURL) {
        case .success(let resolved): return resolved.url
        case .failure: return nil
        }
    }

    private static func mode(from wireValue: String?) -> Mode {
        switch wireValue?.lowercased() {
        case "credentials": .credentials
        case "oauth": .oauth
        case "network": .network
        case let other?: .other(other)
        case nil: .other("")
        }
    }
}

/// The providers a server offers, and whether any takes a password.
nonisolated struct SignInProviderList: Equatable, Sendable {
    let providers: [SignInProvider]
    /// `password_login`: whether any listed provider takes a username and
    /// password. False on a server whose only sign-in is an identity provider.
    let passwordLogin: Bool
}

extension SignInProviderList: Decodable {
    private enum CodingKeys: String, CodingKey {
        case items
        case passwordLogin = "password_login"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        providers = try container.decode([SignInProvider].self, forKey: .items)
        // Absent is read as "no password login known", the safe answer for a
        // client that decides whether to show a password form.
        passwordLogin = try container.decodeIfPresent(Bool.self, forKey: .passwordLogin) ?? false
    }
}
