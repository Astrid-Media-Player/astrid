//
//  SettingsAccountShapes.swift
//  Astrid
//
//  Wire shapes decoded by the account-level settings operations.
//

import Foundation

// MARK: - Wire shapes

/// `getAccountPasswordCapability` (`AccountPasswordCapability`).
nonisolated struct AccountPasswordCapability: Decodable, Equatable, Sendable {
    let state: String
    let allowed: Bool
    let requiresCurrentPassword: Bool
    let minimumPasswordLength: Int
    let maximumPasswordBytes: Int
    let signOutOtherSessions: Bool
    let addPassword: Bool
    let revision: String

    private enum CodingKeys: String, CodingKey {
        case state, allowed, revision
        case requiresCurrentPassword = "requires_current_password"
        case minimumPasswordLength = "minimum_password_length"
        case maximumPasswordBytes = "maximum_password_bytes"
        case signOutOtherSessions = "sign_out_other_sessions"
        case addPassword = "add_password"
    }

    init(
        state: String, allowed: Bool, requiresCurrentPassword: Bool = true,
        minimumPasswordLength: Int = 8, maximumPasswordBytes: Int = 72,
        signOutOtherSessions: Bool = false, addPassword: Bool = false, revision: String = ""
    ) {
        self.state = state
        self.allowed = allowed
        self.requiresCurrentPassword = requiresCurrentPassword
        self.minimumPasswordLength = minimumPasswordLength
        self.maximumPasswordBytes = maximumPasswordBytes
        self.signOutOtherSessions = signOutOtherSessions
        self.addPassword = addPassword
        self.revision = revision
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? "available"
        allowed = try container.decodeIfPresent(Bool.self, forKey: .allowed) ?? false
        requiresCurrentPassword = try container.decodeIfPresent(Bool.self, forKey: .requiresCurrentPassword) ?? true
        minimumPasswordLength = try container.decodeIfPresent(Int.self, forKey: .minimumPasswordLength) ?? 8
        maximumPasswordBytes = try container.decodeIfPresent(Int.self, forKey: .maximumPasswordBytes) ?? 72
        signOutOtherSessions = try container.decodeIfPresent(Bool.self, forKey: .signOutOtherSessions) ?? false
        addPassword = try container.decodeIfPresent(Bool.self, forKey: .addPassword) ?? false
        revision = try container.decodeIfPresent(String.self, forKey: .revision) ?? ""
    }

    /// Whether this caller can change a password right now.
    var canChange: Bool { allowed && state == "available" }
    /// Whether this caller can set a first password right now.
    var canAdd: Bool { addPassword && state == "available" }
}

/// `getPasswordPolicy`: the server's rules for a new password.
nonisolated struct PasswordPolicy: Decodable, Equatable, Sendable {
    let minimumLength: Int
    let maximumBytes: Int
    let requireUppercase: Bool
    let requireSpecial: Bool

    private enum CodingKeys: String, CodingKey {
        case minimumLength = "minimum_length"
        case maximumBytes = "maximum_bytes"
        case requireUppercase = "require_uppercase"
        case requireSpecial = "require_special"
    }

    init(minimumLength: Int = 8, maximumBytes: Int = 72, requireUppercase: Bool = false, requireSpecial: Bool = false) {
        self.minimumLength = minimumLength
        self.maximumBytes = maximumBytes
        self.requireUppercase = requireUppercase
        self.requireSpecial = requireSpecial
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        minimumLength = try container.decodeIfPresent(Int.self, forKey: .minimumLength) ?? 8
        maximumBytes = try container.decodeIfPresent(Int.self, forKey: .maximumBytes) ?? 72
        requireUppercase = try container.decodeIfPresent(Bool.self, forKey: .requireUppercase) ?? false
        requireSpecial = try container.decodeIfPresent(Bool.self, forKey: .requireSpecial) ?? false
    }
}

/// One live login session from `listSessions` (`LoginSession`).
nonisolated struct LoginSession: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let deviceName: String
    let devicePlatform: String?
    let deviceID: String?
    let ipAddress: String
    let createdAt: String
    let expiresAt: String
    let lastSeenAt: String?
    let current: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case deviceName = "device_name"
        case devicePlatform = "device_platform"
        case deviceID = "device_id"
        case ipAddress = "ip_address"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case lastSeenAt = "last_seen_at"
        case current
    }

    init(
        id: String, deviceName: String, devicePlatform: String? = nil, deviceID: String? = nil,
        ipAddress: String = "", createdAt: String, expiresAt: String, lastSeenAt: String? = nil,
        current: Bool = false
    ) {
        self.id = id
        self.deviceName = deviceName
        self.devicePlatform = devicePlatform
        self.deviceID = deviceID
        self.ipAddress = ipAddress
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.lastSeenAt = lastSeenAt
        self.current = current
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        deviceName = try container.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
        devicePlatform = try container.decodeIfPresent(String.self, forKey: .devicePlatform)
        deviceID = try container.decodeIfPresent(String.self, forKey: .deviceID)
        ipAddress = try container.decodeIfPresent(String.self, forKey: .ipAddress) ?? ""
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        expiresAt = try container.decodeIfPresent(String.self, forKey: .expiresAt) ?? ""
        lastSeenAt = try container.decodeIfPresent(String.self, forKey: .lastSeenAt)
        current = try container.decodeIfPresent(Bool.self, forKey: .current) ?? false
    }
}

/// `listSessions` (`LoginSessionCollection`).
nonisolated struct LoginSessionCollection: Decodable, Equatable, Sendable {
    let items: [LoginSession]
    let currentSession: LoginSession?
    let hasMore: Bool
    let nextCursor: String?

    private enum CodingKeys: String, CodingKey {
        case items
        case currentSession = "current_session"
        case page
    }

    init(items: [LoginSession], currentSession: LoginSession? = nil, hasMore: Bool = false, nextCursor: String? = nil) {
        self.items = items
        self.currentSession = currentSession
        self.hasMore = hasMore
        self.nextCursor = nextCursor
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([LoginSession].self, forKey: .items) ?? []
        currentSession = try container.decodeIfPresent(LoginSession.self, forKey: .currentSession)
        let page = try container.decodeIfPresent(LoginSessionPage.self, forKey: .page)
        hasMore = page?.hasMore ?? false
        nextCursor = page?.nextCursor
    }
}

/// `getLoginSessionCapabilities` (`LoginSessionCapabilities`).
nonisolated struct LoginSessionCapabilities: Decodable, Equatable, Sendable {
    let state: String
    let available: Bool
    let lastSeen: Bool
    let revokeOtherSessions: Bool
    let revision: String

    private enum CodingKeys: String, CodingKey {
        case state, available, revision
        case lastSeen = "last_seen"
        case revokeOtherSessions = "revoke_other_sessions"
    }

    init(
        state: String = "available", available: Bool = true, lastSeen: Bool = false,
        revokeOtherSessions: Bool = true, revision: String = ""
    ) {
        self.state = state
        self.available = available
        self.lastSeen = lastSeen
        self.revokeOtherSessions = revokeOtherSessions
        self.revision = revision
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? "available"
        available = try container.decodeIfPresent(Bool.self, forKey: .available) ?? false
        lastSeen = try container.decodeIfPresent(Bool.self, forKey: .lastSeen) ?? false
        revokeOtherSessions = try container.decodeIfPresent(Bool.self, forKey: .revokeOtherSessions) ?? false
        revision = try container.decodeIfPresent(String.self, forKey: .revision) ?? ""
    }
}

/// One linked external sign-in identity from `listAccountIdentities`.
nonisolated struct AccountIdentity: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let installationID: String
    let providerID: String
    let providerName: String
    let username: String
    let email: String
    let displayName: String
    let linkedAt: String
    let lastSignInAt: String?
    let lastCheckedAt: String?

    private enum CodingKeys: String, CodingKey {
        case id, username, email
        case installationID = "installation_id"
        case providerID = "provider_id"
        case providerName = "provider_name"
        case displayName = "display_name"
        case linkedAt = "linked_at"
        case lastSignInAt = "last_sign_in_at"
        case lastCheckedAt = "last_checked_at"
    }

    init(
        id: String, installationID: String = "", providerID: String, providerName: String = "",
        username: String = "", email: String = "", displayName: String = "",
        linkedAt: String, lastSignInAt: String? = nil, lastCheckedAt: String? = nil
    ) {
        self.id = id
        self.installationID = installationID
        self.providerID = providerID
        self.providerName = providerName
        self.username = username
        self.email = email
        self.displayName = displayName
        self.linkedAt = linkedAt
        self.lastSignInAt = lastSignInAt
        self.lastCheckedAt = lastCheckedAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        installationID = try container.decodeIfPresent(String.self, forKey: .installationID) ?? ""
        providerID = try container.decodeIfPresent(String.self, forKey: .providerID) ?? ""
        providerName = try container.decodeIfPresent(String.self, forKey: .providerName) ?? ""
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        email = try container.decodeIfPresent(String.self, forKey: .email) ?? ""
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        linkedAt = try container.decodeIfPresent(String.self, forKey: .linkedAt) ?? ""
        lastSignInAt = try container.decodeIfPresent(String.self, forKey: .lastSignInAt)
        lastCheckedAt = try container.decodeIfPresent(String.self, forKey: .lastCheckedAt)
    }
}

/// `listAccountIdentities` (`AccountIdentityCollection`).
nonisolated struct AccountIdentityCollection: Decodable, Equatable, Sendable {
    let items: [AccountIdentity]
    let canUnlink: Bool
    let canLink: Bool

    private enum CodingKeys: String, CodingKey {
        case items
        case canUnlink = "can_unlink"
        case canLink = "can_link"
    }

    init(items: [AccountIdentity], canUnlink: Bool = false, canLink: Bool = false) {
        self.items = items
        self.canUnlink = canUnlink
        self.canLink = canLink
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([AccountIdentity].self, forKey: .items) ?? []
        canUnlink = try container.decodeIfPresent(Bool.self, forKey: .canUnlink) ?? false
        canLink = try container.decodeIfPresent(Bool.self, forKey: .canLink) ?? false
    }
}

/// One settings device from `listDevices` (`DeviceSettings`): a device that
/// has stored this profile's settings, with whether it is this Mac and
/// whether it carries a custom name.
nonisolated struct SettingsDevice: Decodable, Equatable, Sendable, Identifiable {
    let deviceID: String
    let deviceName: String
    let devicePlatform: String
    let customName: String?
    let profileID: String
    let profileName: String
    let isCurrentDevice: Bool
    let changedCount: Int
    let lastSeenAt: String

    var id: String { deviceID }

    /// The name shown for the device: its custom name when one was given.
    var displayName: String { customName ?? deviceName }

    private enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case deviceName = "device_name"
        case devicePlatform = "device_platform"
        case customName = "custom_name"
        case profileID = "profile_id"
        case profileName = "profile_name"
        case isCurrentDevice = "is_current_device"
        case changedCount = "changed_count"
        case lastSeenAt = "last_seen_at"
    }

    init(
        deviceID: String, deviceName: String, devicePlatform: String = "macOS", customName: String? = nil,
        profileID: String = "", profileName: String = "", isCurrentDevice: Bool = false,
        changedCount: Int = 0, lastSeenAt: String = ""
    ) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.devicePlatform = devicePlatform
        self.customName = customName
        self.profileID = profileID
        self.profileName = profileName
        self.isCurrentDevice = isCurrentDevice
        self.changedCount = changedCount
        self.lastSeenAt = lastSeenAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try container.decode(String.self, forKey: .deviceID)
        deviceName = try container.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
        devicePlatform = try container.decodeIfPresent(String.self, forKey: .devicePlatform) ?? ""
        customName = try container.decodeIfPresent(String.self, forKey: .customName)
        profileID = try container.decodeIfPresent(String.self, forKey: .profileID) ?? ""
        profileName = try container.decodeIfPresent(String.self, forKey: .profileName) ?? ""
        isCurrentDevice = try container.decodeIfPresent(Bool.self, forKey: .isCurrentDevice) ?? false
        changedCount = try container.decodeIfPresent(Int.self, forKey: .changedCount) ?? 0
        lastSeenAt = try container.decodeIfPresent(String.self, forKey: .lastSeenAt) ?? ""
    }
}

/// `listDevices` (`DeviceSettingsCollection`).
nonisolated struct SettingsDeviceCollection: Decodable, Equatable, Sendable {
    let items: [SettingsDevice]

    private enum CodingKeys: String, CodingKey { case items }

    init(items: [SettingsDevice]) { self.items = items }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([SettingsDevice].self, forKey: .items) ?? []
    }
}

/// `getUserLibrariesCapabilities`: whether the viewer library list is served.
/// Only the state and availability are read; the rest is additive.
nonisolated struct UserLibrariesCapability: Decodable, Equatable, Sendable {
    let state: String
    let available: Bool
    /// Whether the list can include libraries the profile hid itself.
    let supportsIncludeHidden: Bool

    private enum CodingKeys: String, CodingKey {
        case state, available
        case supportsIncludeHidden = "supports_include_hidden"
    }

    init(state: String = "available", available: Bool = true, supportsIncludeHidden: Bool = false) {
        self.state = state
        self.available = available
        self.supportsIncludeHidden = supportsIncludeHidden
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = try container.decodeIfPresent(String.self, forKey: .state) ?? "available"
        available = try container.decodeIfPresent(Bool.self, forKey: .available) ?? false
        supportsIncludeHidden = try container.decodeIfPresent(Bool.self, forKey: .supportsIncludeHidden) ?? false
    }

    var isAvailable: Bool { available && state == "available" }
}

/// `getAppKeySessionAccess`: what this session may do with the account's keys.
nonisolated struct AppKeySessionAccess: Decodable, Equatable, Sendable {
    let list: Bool
    let manage: Bool
    let approve: Bool
    let signInAgain: Bool

    private enum CodingKeys: String, CodingKey {
        case list, manage, approve
        case signInAgain = "sign_in_again"
    }

    init(list: Bool = false, manage: Bool = false, approve: Bool = false, signInAgain: Bool = false) {
        self.list = list
        self.manage = manage
        self.approve = approve
        self.signInAgain = signInAgain
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        list = try container.decodeIfPresent(Bool.self, forKey: .list) ?? false
        manage = try container.decodeIfPresent(Bool.self, forKey: .manage) ?? false
        approve = try container.decodeIfPresent(Bool.self, forKey: .approve) ?? false
        signInAgain = try container.decodeIfPresent(Bool.self, forKey: .signInAgain) ?? false
    }
}

/// One enrolled device or app key from `listAppKeys` (`AppDeviceKey`).
nonisolated struct AppDeviceKey: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let kid: String
    /// `device` (an install of the person's own app) or `app` (another app).
    let kind: String
    let name: String
    let platform: String
    /// `active` or `pending` (an administrator's device waiting for approval).
    let status: String
    let enrolledAt: String
    let lastUsedAt: String?

    private enum CodingKeys: String, CodingKey {
        case id, kid, kind, name, platform, status
        case enrolledAt = "enrolled_at"
        case lastUsedAt = "last_used_at"
    }

    init(
        id: String, kid: String = "", kind: String = "device", name: String = "",
        platform: String = "", status: String = "active", enrolledAt: String = "",
        lastUsedAt: String? = nil
    ) {
        self.id = id
        self.kid = kid
        self.kind = kind
        self.name = name
        self.platform = platform
        self.status = status
        self.enrolledAt = enrolledAt
        self.lastUsedAt = lastUsedAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kid = try container.decodeIfPresent(String.self, forKey: .kid) ?? ""
        kind = try container.decodeIfPresent(String.self, forKey: .kind) ?? "device"
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        platform = try container.decodeIfPresent(String.self, forKey: .platform) ?? ""
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "active"
        enrolledAt = try container.decodeIfPresent(String.self, forKey: .enrolledAt) ?? ""
        lastUsedAt = try container.decodeIfPresent(String.self, forKey: .lastUsedAt)
    }
}

/// `listAppKeys` (`AppKeyList`): the account's enrolled keys.
nonisolated struct AppKeyList: Decodable, Equatable, Sendable {
    let devices: [AppDeviceKey]

    private enum CodingKeys: String, CodingKey { case devices }

    init(devices: [AppDeviceKey]) { self.devices = devices }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        devices = try container.decodeIfPresent([AppDeviceKey].self, forKey: .devices) ?? []
    }
}

private nonisolated struct LoginSessionPage: Decodable {
    let hasMore: Bool
    let nextCursor: String?

    private enum CodingKeys: String, CodingKey {
        case hasMore = "has_more"
        case nextCursor = "next_cursor"
    }
}
