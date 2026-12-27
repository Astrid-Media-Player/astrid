//
//  WebSessionController+SettingsAccount.swift
//  Astrid
//
//  The account-level settings bridge: the account material read (password,
//  login sessions, identities, devices, app keys) and the account mutations.
//  Split out of WebSessionController+Settings.swift so each file stays within
//  the lint file-length limit.
//

import AppKit
import Foundation
import Observation
import SwiftData

// MARK: - Account settings material (password, sessions, identities, devices)

extension WebSessionController {
    /// The scope the account settings operations act as: the acting profile's
    /// scope (the server requires `X-Profile-Id` on settings routes and uses it
    /// to decide whether the caller may change the password or unlink an
    /// identity).
    private func settingsScope() async -> ProfileScope? {
        await homeModel?.scope()
    }

    /// `settings.account`: reads the account-level settings material in
    /// parallel. Each section reports its own failure so one unavailable read
    /// never hides the others.
    func handleSettingsAccount(_ payload: [String: WebJSON]?) async throws -> WebAccountSecurityState {
        _ = try Self.requireObject(payload, allowed: [])
        guard let scope = await settingsScope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let client = HomeClient()
        let failures = SectionFailures()
        async let passwordRead: WebAccountPasswordState? = Self.readSection(failures, "password") {
            try await Self.readAccountPassword(client, scope: scope)
        }
        async let sessionsRead: WebLoginSessionsState? = Self.readSection(failures, "sessions") {
            try await Self.readLoginSessions(client, scope: scope)
        }
        async let identitiesRead: WebAccountIdentitiesState? = Self.readSection(failures, "identities") {
            try await Self.readAccountIdentities(client, scope: scope)
        }
        async let devicesRead: [WebSettingsDeviceState]? = Self.readSection(failures, "devices") {
            try await client.settingsDevices(scope).items.map(Self.settingsDevice)
        }
        async let appKeysRead: WebAppKeysState? = Self.readSection(failures, "appKeys") {
            try await Self.readAppKeys(client, scope: scope)
        }
        let (password, sessions, identities, devices, appKeys) =
            await (passwordRead, sessionsRead, identitiesRead, devicesRead, appKeysRead)
        return WebAccountSecurityState(
            password: password, sessions: sessions, identities: identities,
            devices: devices ?? [], appKeys: appKeys, failures: failures.values
        )
    }

    /// The per-section failures collected by the parallel account-settings
    /// reads.
    private final class SectionFailures: @unchecked Sendable {
        var values: [String: String] = [:]
    }

    /// Runs one section read, recording its failure under `section` and
    /// answering nil for it.
    private static func readSection<Value>(
        _ failures: SectionFailures,
        _ section: String,
        _ read: () async throws -> Value
    ) async -> Value? {
        do {
            return try await read()
        } catch {
            failures.values[section] = AccountPreferencesModel.describeWriteFailure(error)
            return nil
        }
    }

    private static func readAccountPassword(
        _ client: HomeClient, scope: ProfileScope
    ) async throws -> WebAccountPasswordState {
        async let capability = client.passwordCapability(scope)
        async let policy: PasswordPolicy? = try? await client.passwordPolicy(scope)
        return WebAccountPasswordState(capability: try await capability, policy: await policy)
    }

    private static func readLoginSessions(
        _ client: HomeClient, scope: ProfileScope
    ) async throws -> WebLoginSessionsState {
        async let capabilities: LoginSessionCapabilities? = try? await client.loginSessionCapabilities(scope)
        let collection = try await client.loginSessions(cursor: nil, limit: 50, scope)
        return WebLoginSessionsState(
            capabilities: await capabilities.map(WebLoginSessionCapabilities.init),
            sessions: collection.items.map(Self.loginSession),
            currentSession: collection.currentSession.map(Self.loginSession),
            hasMore: collection.hasMore, nextCursor: collection.nextCursor
        )
    }

    private static func readAccountIdentities(
        _ client: HomeClient, scope: ProfileScope
    ) async throws -> WebAccountIdentitiesState {
        let collection = try await client.accountIdentities(scope)
        return WebAccountIdentitiesState(
            items: collection.items.map {
                WebAccountIdentity(
                    id: $0.id, providerID: $0.providerID, providerName: $0.providerName,
                    username: $0.username, email: $0.email, displayName: $0.displayName,
                    linkedAt: $0.linkedAt, lastSignInAt: $0.lastSignInAt
                )
            },
            canUnlink: collection.canUnlink, canLink: collection.canLink
        )
    }

    private static func readAppKeys(
        _ client: HomeClient, scope: ProfileScope
    ) async throws -> WebAppKeysState {
        let access = try await client.appKeySessionAccess(scope)
        guard access.list else {
            return WebAppKeysState(canList: false, canManage: access.manage, keys: [])
        }
        let list = try await client.appKeys(scope)
        return WebAppKeysState(
            canList: true, canManage: access.manage,
            keys: list.devices.map {
                WebAppKey(
                    id: $0.id, kind: $0.kind, name: $0.name, platform: $0.platform,
                    status: $0.status, enrolledAt: $0.enrolledAt, lastUsedAt: $0.lastUsedAt
                )
            }
        )
    }

    /// `settings.revokeAppKey`: revokes one enrolled app/device key and ends
    /// the sessions it opened.
    func handleSettingsRevokeAppKey(_ payload: [String: WebJSON]?) async throws -> WebAccountSecurityState {
        let fields = try Self.requireObject(payload, allowed: ["id"])
        let id = try Self.stringField(fields, "id")
        guard let scope = await settingsScope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        try await HomeClient().revokeAppKey(id: id, scope)
        return try await handleSettingsAccount(nil)
    }

    /// `settings.changePassword`: replaces the account password. Sends
    /// `sign_out_other_sessions` only when the capability says the server
    /// accepts it.
    func handleSettingsChangePassword(_ payload: [String: WebJSON]?) async throws -> WebAccountSecurityState {
        let fields = try Self.requireObject(payload, allowed: ["currentPassword", "newPassword", "signOutOthers"])
        let current = try Self.stringField(fields, "currentPassword")
        let new = try Self.stringField(fields, "newPassword")
        let signOut = fields["signOutOthers"]?.boolValue() ?? false
        guard let scope = await settingsScope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let client = HomeClient()
        let capability = try await client.passwordCapability(scope)
        try await client.changePassword(
            current: current, new: new,
            signOutOthers: capability.signOutOtherSessions ? signOut : nil, scope
        )
        return try await handleSettingsAccount(nil)
    }

    /// `settings.addPassword`: sets a first password on an account that has
    /// none.
    func handleSettingsAddPassword(_ payload: [String: WebJSON]?) async throws -> WebAccountSecurityState {
        let fields = try Self.requireObject(payload, allowed: ["newPassword"])
        let new = try Self.stringField(fields, "newPassword")
        guard let scope = await settingsScope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        try await HomeClient().addAccountPassword(new, scope)
        return try await handleSettingsAccount(nil)
    }

    /// `settings.revokeSession`: ends one of the caller's other login sessions.
    func handleSettingsRevokeSession(_ payload: [String: WebJSON]?) async throws -> WebAccountSecurityState {
        let fields = try Self.requireObject(payload, allowed: ["id"])
        let id = try Self.stringField(fields, "id")
        guard let scope = await settingsScope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        try await HomeClient().revokeLoginSession(id: id, scope)
        return try await handleSettingsAccount(nil)
    }

    /// `settings.unlinkIdentity`: disconnects a linked external sign-in
    /// identity. The server refuses unlinking the last way to sign in.
    func handleSettingsUnlinkIdentity(_ payload: [String: WebJSON]?) async throws -> WebAccountSecurityState {
        let fields = try Self.requireObject(payload, allowed: ["id"])
        let id = try Self.stringField(fields, "id")
        guard let scope = await settingsScope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        try await HomeClient().unlinkAccountIdentity(id: id, scope)
        return try await handleSettingsAccount(nil)
    }

    /// `settings.renameDevice`: gives a settings device a custom name, or
    /// clears it with null / an empty string.
    func handleSettingsRenameDevice(_ payload: [String: WebJSON]?) async throws -> WebAccountSecurityState {
        let fields = try Self.requireObject(payload, allowed: ["deviceID", "customName"])
        let deviceID = try Self.stringField(fields, "deviceID")
        let name = try Self.stringOrNull(fields["customName"] ?? .null, field: "customName")
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scope = await settingsScope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        _ = try await HomeClient().renameSettingsDevice(
            deviceID: deviceID, customName: (trimmed?.isEmpty ?? true) ? nil : trimmed, scope
        )
        return try await handleSettingsAccount(nil)
    }

    /// `settings.forgetDevice`: forgets a settings device (clears its settings
    /// and its registry entry).
    func handleSettingsForgetDevice(_ payload: [String: WebJSON]?) async throws -> WebAccountSecurityState {
        let fields = try Self.requireObject(payload, allowed: ["deviceID"])
        let deviceID = try Self.stringField(fields, "deviceID")
        guard let scope = await settingsScope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        try await HomeClient().forgetSettingsDevice(deviceID: deviceID, scope)
        return try await handleSettingsAccount(nil)
    }

    /// `settings.clearDeviceSettings`: clears a device's stored settings while
    /// keeping the device.
    func handleSettingsClearDeviceSettings(_ payload: [String: WebJSON]?) async throws -> WebAccountSecurityState {
        let fields = try Self.requireObject(payload, allowed: ["deviceID"])
        let deviceID = try Self.stringField(fields, "deviceID")
        guard let scope = await settingsScope() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        try await HomeClient().clearSettingsDeviceSettings(deviceID: deviceID, scope)
        return try await handleSettingsAccount(nil)
    }

    static func loginSession(_ session: LoginSession) -> WebLoginSession {
        WebLoginSession(
            id: session.id, deviceName: session.deviceName, devicePlatform: session.devicePlatform,
            ipAddress: session.ipAddress, createdAt: session.createdAt, expiresAt: session.expiresAt,
            lastSeenAt: session.lastSeenAt, current: session.current
        )
    }

    static func settingsDevice(_ device: SettingsDevice) -> WebSettingsDeviceState {
        WebSettingsDeviceState(
            deviceID: device.deviceID, deviceName: device.deviceName, devicePlatform: device.devicePlatform,
            customName: device.customName, profileID: device.profileID, profileName: device.profileName,
            isCurrentDevice: device.isCurrentDevice, changedCount: device.changedCount,
            lastSeenAt: device.lastSeenAt
        )
    }

    /// A string-or-null payload field: null becomes nil, a string its value,
    /// anything else is refused.
    static func stringOrNull(_ value: WebJSON, field: String) throws -> String? {
        switch value {
        case .null: return nil
        case .string(let text): return text
        default: throw WebBridgeError.invalidPayload("\"\(field)\" must be a string or null")
        }
    }

    static func optionalInt(_ value: WebJSON, field: String) throws -> Int? {
        switch value {
        case .null: return nil
        case .number(let number):
            if let whole = Int(exactly: number.rounded(.towardZero)) { return whole }
        default: break
        }
        throw WebBridgeError.invalidPayload("\"\(field)\" must be an integer or null")
    }

    static func stringArray(_ value: WebJSON, field: String) throws -> [String] {
        guard case .array(let items) = value else {
            throw WebBridgeError.invalidPayload("\"\(field)\" must be an array of strings")
        }
        return try items.map { item in
            guard case .string(let text) = item else {
                throw WebBridgeError.invalidPayload("\"\(field)\" must be an array of strings")
            }
            return text
        }
    }
}
