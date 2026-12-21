//
//  SettingsAccount.swift
//  Astrid
//
//  The account-level (not profile-level) settings operations: the account's
//  password change, the account's live login sessions and their revocation,
//  linked sign-in identities, and the acting profile's settings devices.
//
//  Every operation is a documented Silo API v2 operation:
//  - `getAccountPasswordCapability` (GET /api/v2/account/password/capability)
//  - `getPasswordPolicy`             (GET /api/v2/auth/password-policy)
//  - `changePassword`                (POST /api/v2/account/password)
//  - `addAccountPassword`            (POST /api/v2/account/password/add)
//  - `getLoginSessionCapabilities`   (GET /api/v2/auth/sessions/capabilities)
//  - `listSessions`                  (GET /api/v2/auth/sessions)
//  - `deleteSession`                 (DELETE /api/v2/auth/sessions/{id})
//  - `listAccountIdentities`         (GET /api/v2/account/identities)
//  - `deleteAccountIdentity`         (DELETE /api/v2/account/identities/{id})
//  - `listDevices`                   (GET /api/v2/devices)
//  - `updateDevice`                  (PATCH /api/v2/devices/{device_id})
//  - `forgetDevice`                  (DELETE /api/v2/devices/{device_id})
//  - `clearDeviceSettings`           (DELETE /api/v2/devices/{device_id}/settings)
//

import Foundation

// MARK: - Request bodies

/// `changePassword` body. `sign_out_other_sessions` is sent only when the
/// capability reports the server accepts it.
nonisolated struct ChangePasswordBody: Encodable, Equatable, Sendable {
    let currentPassword: String
    let newPassword: String
    let signOutOtherSessions: Bool?

    private enum CodingKeys: String, CodingKey {
        case currentPassword = "current_password"
        case newPassword = "new_password"
        case signOutOtherSessions = "sign_out_other_sessions"
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(currentPassword, forKey: .currentPassword)
        try container.encode(newPassword, forKey: .newPassword)
        if let signOutOtherSessions {
            try container.encode(signOutOtherSessions, forKey: .signOutOtherSessions)
        }
    }
}

/// `addAccountPassword` body: `{ "new_password": … }`.
nonisolated struct AddAccountPasswordBody: Encodable, Equatable, Sendable {
    let newPassword: String

    private enum CodingKeys: String, CodingKey {
        case newPassword = "new_password"
    }
}

/// `updateDevice` body: the device's custom name, or null to clear it.
nonisolated struct DeviceUpdateBody: Encodable, Equatable, Sendable {
    let customName: String?

    private enum CodingKeys: String, CodingKey { case customName = "custom_name" }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let customName {
            try container.encode(customName, forKey: .customName)
        } else {
            try container.encodeNil(forKey: .customName)
        }
    }
}

// MARK: - Protocol

/// The account-level settings operations (password, sessions, identities and
/// devices). Separate from `SettingsProfileReading` (the acting profile) and
/// `PreferencesReading` (the settings values).
nonisolated protocol SettingsAccountReading: Sendable {
    func passwordCapability(_ scope: ProfileScope) async throws -> AccountPasswordCapability
    func passwordPolicy(_ scope: ProfileScope) async throws -> PasswordPolicy
    func changePassword(current: String, new: String, signOutOthers: Bool?, _ scope: ProfileScope) async throws
    func addAccountPassword(_ new: String, _ scope: ProfileScope) async throws
    func loginSessionCapabilities(_ scope: ProfileScope) async throws -> LoginSessionCapabilities
    func loginSessions(cursor: String?, limit: Int, _ scope: ProfileScope) async throws -> LoginSessionCollection
    func revokeLoginSession(id: String, _ scope: ProfileScope) async throws
    func accountIdentities(_ scope: ProfileScope) async throws -> AccountIdentityCollection
    func unlinkAccountIdentity(id: String, _ scope: ProfileScope) async throws
    func settingsDevices(_ scope: ProfileScope) async throws -> SettingsDeviceCollection
    func renameSettingsDevice(deviceID: String, customName: String?, _ scope: ProfileScope) async throws -> SettingsDevice
    func forgetSettingsDevice(deviceID: String, _ scope: ProfileScope) async throws
    func clearSettingsDeviceSettings(deviceID: String, _ scope: ProfileScope) async throws
    func userLibrariesCapability(_ scope: ProfileScope) async throws -> UserLibrariesCapability
    func appKeySessionAccess(_ scope: ProfileScope) async throws -> AppKeySessionAccess
    func appKeys(_ scope: ProfileScope) async throws -> AppKeyList
    func revokeAppKey(id: String, _ scope: ProfileScope) async throws
}

extension SettingsAccountReading {
    /// Stubs that predate the capability answer "available" so the library
    /// list is still read.
    func userLibrariesCapability(_ scope: ProfileScope) async throws -> UserLibrariesCapability {
        UserLibrariesCapability(state: "available", available: true)
    }

    func appKeySessionAccess(_ scope: ProfileScope) async throws -> AppKeySessionAccess {
        AppKeySessionAccess(list: false, manage: false, approve: false, signInAgain: false)
    }

    func appKeys(_ scope: ProfileScope) async throws -> AppKeyList {
        AppKeyList(devices: [])
    }

    func revokeAppKey(id: String, _ scope: ProfileScope) async throws {}
}

// MARK: - URL helper

/// Identifier-bearing settings routes, joined to the saved base so a value
/// with a slash cannot reach another operation.
nonisolated enum SettingsRequestURL {
    static func session(id: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/auth/sessions/\(ProfileRequestURL.escapedSegment(id))", baseURL: baseURL)
    }

    static func identity(id: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/account/identities/\(ProfileRequestURL.escapedSegment(id))", baseURL: baseURL)
    }

    static func device(deviceID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/devices/\(ProfileRequestURL.escapedSegment(deviceID))", baseURL: baseURL)
    }

    static func deviceSettings(deviceID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(
            path: "/api/v2/devices/\(ProfileRequestURL.escapedSegment(deviceID))/settings", baseURL: baseURL)
    }

    static func requestStatus(baseURL: URL) -> URL {
        SiloRequestURL.make(entryPoint: .requestsStatus, baseURL: baseURL)
    }
}

// MARK: - Client

extension HomeClient: SettingsAccountReading {
    func passwordCapability(_ scope: ProfileScope) async throws -> AccountPasswordCapability {
        try await get(
            SiloRequestURL.make(entryPoint: .accountPasswordCapability, baseURL: scope.baseURL),
            scope: scope, decoding: AccountPasswordCapability.self,
            operationName: "getAccountPasswordCapability"
        )
    }

    func passwordPolicy(_ scope: ProfileScope) async throws -> PasswordPolicy {
        try await get(
            SiloRequestURL.make(entryPoint: .passwordPolicy, baseURL: scope.baseURL),
            scope: scope, decoding: PasswordPolicy.self,
            operationName: "getPasswordPolicy"
        )
    }

    func changePassword(
        current: String, new: String, signOutOthers: Bool?, _ scope: ProfileScope
    ) async throws {
        let url = SiloRequestURL.make(entryPoint: .changePassword, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            ChangePasswordBody(currentPassword: current, newPassword: new, signOutOtherSessions: signOutOthers),
            method: "POST", url: url, context: .profile(scope), operationName: "changePassword"
        )
        try await sendWithoutResponse(request, scope: scope, operationName: "changePassword")
    }

    func addAccountPassword(_ new: String, _ scope: ProfileScope) async throws {
        let url = SiloRequestURL.make(entryPoint: .addAccountPassword, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            AddAccountPasswordBody(newPassword: new),
            method: "POST", url: url, context: .profile(scope), operationName: "addAccountPassword"
        )
        try await sendWithoutResponse(request, scope: scope, operationName: "addAccountPassword")
    }

    func loginSessionCapabilities(_ scope: ProfileScope) async throws -> LoginSessionCapabilities {
        try await get(
            SiloRequestURL.make(entryPoint: .loginSessionCapabilities, baseURL: scope.baseURL),
            scope: scope, decoding: LoginSessionCapabilities.self,
            operationName: "getLoginSessionCapabilities"
        )
    }

    func loginSessions(
        cursor: String?, limit: Int, _ scope: ProfileScope
    ) async throws -> LoginSessionCollection {
        var components = URLComponents(
            url: SiloRequestURL.make(entryPoint: .loginSessions, baseURL: scope.baseURL),
            resolvingAgainstBaseURL: false
        )
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor, !cursor.isEmpty {
            query.append(URLQueryItem(name: "cursor", value: cursor))
        }
        components?.queryItems = query
        guard let url = components?.url else { throw SiloAPIError.malformedProblem(statusCode: 0) }
        return try await get(url, scope: scope, decoding: LoginSessionCollection.self, operationName: "listSessions")
    }

    func revokeLoginSession(id: String, _ scope: ProfileScope) async throws {
        var request = URLRequest(url: SettingsRequestURL.session(id: id, baseURL: scope.baseURL))
        request.httpMethod = "DELETE"
        try await sendWithoutResponse(request, scope: scope, operationName: "deleteSession")
    }

    func accountIdentities(_ scope: ProfileScope) async throws -> AccountIdentityCollection {
        try await get(
            SiloRequestURL.make(entryPoint: .accountIdentities, baseURL: scope.baseURL),
            scope: scope, decoding: AccountIdentityCollection.self,
            operationName: "listAccountIdentities"
        )
    }

    func unlinkAccountIdentity(id: String, _ scope: ProfileScope) async throws {
        var request = URLRequest(url: SettingsRequestURL.identity(id: id, baseURL: scope.baseURL))
        request.httpMethod = "DELETE"
        try await sendWithoutResponse(request, scope: scope, operationName: "deleteAccountIdentity")
    }

    func settingsDevices(_ scope: ProfileScope) async throws -> SettingsDeviceCollection {
        try await get(
            SiloRequestURL.make(entryPoint: .devices, baseURL: scope.baseURL),
            scope: scope, decoding: SettingsDeviceCollection.self, operationName: "listDevices"
        )
    }

    func renameSettingsDevice(
        deviceID: String, customName: String?, _ scope: ProfileScope
    ) async throws -> SettingsDevice {
        let url = SettingsRequestURL.device(deviceID: deviceID, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try diagnostics.encodeBody(
            DeviceUpdateBody(customName: customName),
            method: "PATCH", url: url, context: .profile(scope), operationName: "updateDevice"
        )
        return try await sendJSONRequest(request, scope: scope, decoding: SettingsDevice.self)
    }

    func forgetSettingsDevice(deviceID: String, _ scope: ProfileScope) async throws {
        var request = URLRequest(url: SettingsRequestURL.device(deviceID: deviceID, baseURL: scope.baseURL))
        request.httpMethod = "DELETE"
        try await sendWithoutResponse(request, scope: scope, operationName: "forgetDevice")
    }

    func clearSettingsDeviceSettings(deviceID: String, _ scope: ProfileScope) async throws {
        var request = URLRequest(url: SettingsRequestURL.deviceSettings(deviceID: deviceID, baseURL: scope.baseURL))
        request.httpMethod = "DELETE"
        try await sendWithoutResponse(request, scope: scope, operationName: "clearDeviceSettings")
    }

    func userLibrariesCapability(_ scope: ProfileScope) async throws -> UserLibrariesCapability {
        try await get(
            SiloRequestURL.make(entryPoint: .userLibrariesCapabilities, baseURL: scope.baseURL),
            scope: scope, decoding: UserLibrariesCapability.self,
            operationName: "getUserLibrariesCapabilities"
        )
    }

    func appKeySessionAccess(_ scope: ProfileScope) async throws -> AppKeySessionAccess {
        try await get(
            SiloRequestURL.make(entryPoint: .appKeySessionAccess, baseURL: scope.baseURL),
            scope: scope, decoding: AppKeySessionAccess.self,
            operationName: "getAppKeySessionAccess"
        )
    }

    func appKeys(_ scope: ProfileScope) async throws -> AppKeyList {
        try await get(
            SiloRequestURL.make(entryPoint: .appKeys, baseURL: scope.baseURL),
            scope: scope, decoding: AppKeyList.self, operationName: "listAppKeys"
        )
    }

    func revokeAppKey(id: String, _ scope: ProfileScope) async throws {
        let url = SiloRequestURL.make(
            path: "/api/v2/auth/keys/devices/\(ProfileRequestURL.escapedSegment(id))", baseURL: scope.baseURL
        )
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        try await sendWithoutResponse(request, scope: scope, operationName: "revokeAppDeviceKey")
    }
}
