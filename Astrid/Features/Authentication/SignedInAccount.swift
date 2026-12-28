//
//  SignedInAccount.swift
//  Astrid
//

import Foundation

/// The account a sign-in produced, as `completeOAuthLogin` returns it.
///
/// Only what the contract calls a required member is required here. A server
/// that adds members needs no client change; one that stops sending an
/// optional member must not fail a sign-in that actually worked.
nonisolated struct SignedInAccount: Identifiable, Equatable, Sendable {
    let id: String
    let username: String
    let email: String
    let role: Role
    /// Assignable permissions after the account's access group. An admin's
    /// role grants every permission while acting as administrator, so this is
    /// not a complete picture of what an admin may do.
    let permissions: [String]
    /// Whether the account may edit catalog metadata without being an
    /// administrator (`metadata_curation`).
    var canCurateMetadata: Bool { permissions.contains("metadata_curation") }
    let downloadAllowed: Bool
    /// Whether the account holds a temporary password. Until it is replaced,
    /// the session may only read the account, change the password and log out.
    let passwordChangeRequired: Bool

    enum Role: Equatable, Sendable {
        case admin
        case user
        case other(String)
    }

    /// Whether the login account holds the server's administrator role. This is
    /// the account's role; admin powers while browsing belong to the acting
    /// administrator only (see `isActingAdministrator(profile:)`).
    var isAdministrator: Bool { role == .admin }

    /// Whether the account is acting with admin powers on the given profile.
    ///
    /// Silo's own web client defines this policy once (`isActingAdmin(user,
    /// profile)`): the admin role grants admin powers only on the account's
    /// primary (household parent) profile. Every other profile on the account
    /// is treated as a regular viewer by the server's `acting_admin` gate, so
    /// admin options must not be shown there either. With no profile selected
    /// yet the account keeps admin powers, as the server does while no profile
    /// has a PIN or an access limit; the screens gate their own flow before
    /// opening anything admin-only.
    func isActingAdministrator(profile: AccountProfile?) -> Bool {
        guard isAdministrator else { return false }
        guard let profile else { return true }
        return profile.isPrimary
    }

    /// What to call the person on screen: their username, which the contract
    /// always sends. The email is contact detail, not a greeting.
    var displayName: String { username }
}

extension SignedInAccount: Codable {
    private enum CodingKeys: String, CodingKey {
        case id
        case username
        case email
        case role
        case permissions
        case downloadAllowed = "download_allowed"
        case passwordChangeRequired = "password_change_required"
    }

    /// Written back in the server's own spelling, so the stored copy reads like
    /// the response it came from.
    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(username, forKey: .username)
        try container.encode(email, forKey: .email)
        try container.encode(Self.wireValue(of: role), forKey: .role)
        try container.encode(permissions, forKey: .permissions)
        try container.encode(downloadAllowed, forKey: .downloadAllowed)
        try container.encode(passwordChangeRequired, forKey: .passwordChangeRequired)
    }

    private static func wireValue(of role: Role) -> String {
        switch role {
        case .admin: "admin"
        case .user: "user"
        case .other(let value): value
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        username = try container.decode(String.self, forKey: .username)
        email = try container.decodeIfPresent(String.self, forKey: .email) ?? ""
        role = Self.role(from: try container.decodeIfPresent(String.self, forKey: .role))
        permissions = try container.decodeIfPresent([String].self, forKey: .permissions) ?? []
        downloadAllowed = try container.decodeIfPresent(Bool.self, forKey: .downloadAllowed) ?? false
        passwordChangeRequired = try container.decodeIfPresent(Bool.self, forKey: .passwordChangeRequired) ?? false
    }

    private static func role(from wireValue: String?) -> Role {
        switch wireValue?.lowercased() {
        case "admin": .admin
        case "user": .user
        case let other?: .other(other)
        case nil: .other("")
        }
    }
}

/// A token pair and the account it belongs to, from `completeOAuthLogin`.
nonisolated struct AuthSession: Equatable, Sendable {
    let accessToken: String
    let refreshToken: String
    /// Access token lifetime in seconds.
    let expiresIn: Int
    let account: SignedInAccount

    /// When the access token stops being accepted, judged conservatively.
    var accessTokenExpiry: Date {
        Date(timeIntervalSinceNow: max(TimeInterval(expiresIn) - 30, 0))
    }
}

/// A token pair from `refreshSession` (`RefreshedTokens`).
///
/// The contract: a refresh issues a **new refresh token too**, so the previous
/// one must be replaced, not kept.
nonisolated struct RefreshedTokens: Equatable, Sendable {
    let accessToken: String
    let refreshToken: String
    let expiresIn: Int

    /// When the new access token stops being accepted, judged conservatively.
    var accessTokenExpiry: Date {
        Date(timeIntervalSinceNow: max(TimeInterval(expiresIn) - 30, 0))
    }
}

extension RefreshedTokens: Decodable {
    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        refreshToken = try container.decode(String.self, forKey: .refreshToken)
        expiresIn = try container.decode(Int.self, forKey: .expiresIn)
    }
}

/// `getProviderLogout`: where to send the browser after Silo ends the session.
///
/// Empty when the provider offers no end-session URL, and always empty for an
/// API key or an impersonation session. An empty value means: sign out of
/// Silo only, and open nothing.
nonisolated struct ProviderLogout: Equatable, Sendable {
    let endSessionURL: URL?
}

extension ProviderLogout: Decodable {
    private enum CodingKeys: String, CodingKey {
        case endSessionURL = "end_session_url"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let value = try container.decodeIfPresent(String.self, forKey: .endSessionURL) ?? ""
        guard let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host() != nil, url.user == nil, url.password == nil else {
            endSessionURL = nil
            return
        }
        endSessionURL = url
    }
}

extension AuthSession: Decodable {
    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case user
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try container.decode(String.self, forKey: .accessToken)
        refreshToken = try container.decode(String.self, forKey: .refreshToken)
        expiresIn = try container.decode(Int.self, forKey: .expiresIn)
        account = try container.decode(SignedInAccount.self, forKey: .user)
    }
}

/// The account a completed sign-in belongs to, for the screen.
struct AccountSession: Equatable {
    let account: SignedInAccount
    let provider: SignInProvider
}

extension AccountSession {
    init(session: AuthSession, provider: SignInProvider) {
        self.init(account: session.account, provider: provider)
    }
}
