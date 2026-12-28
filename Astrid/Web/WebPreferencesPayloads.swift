//
//  WebPreferencesPayloads.swift
//  Astrid
//
//  The account preferences wire shapes, in lockstep with the matching payload
//  types in Frontend/src/bridge/types.ts.
//

import Foundation

// MARK: - Preferences

/// The answer to `home.toggleCard`: what was asked for, whether the server
/// accepted it, and the flag's new value.
nonisolated struct WebCardToggleResult: Codable, Equatable, Sendable {
    let kind: String
    let itemID: String
    let accepted: Bool
    /// The new flag value (true = added, false = removed), nil when refused.
    let added: Bool?
    /// Why the write was refused, when known.
    var failureMessage: String?
}

nonisolated struct WebPreferenceOption: Codable, Equatable, Sendable {
    let value: String
    let label: String
}

nonisolated struct WebPreferenceItem: Codable, Equatable, Sendable {
    let key: String
    let title: String
    let detail: String
    let category: String
    /// `boolean`, `enum`, `segmented`, `enum_number`, `integer`, `number` or `language`.
    let kind: String
    let options: [WebPreferenceOption]
    /// The effective value: a bool, a string (enum) or a number.
    let value: WebJSON?
    /// The manifest's default value, for resetting.
    let defaultValue: WebJSON?
    let isSet: Bool
    let source: String
    /// The scope a write lands at (`profile`).
    let writeScope: String
    /// For a `language` setting: how the unset value reads ("Original
    /// language", "None", "Match device").
    let unsetLabel: String?
    /// Numeric bounds for an `integer` setting.
    let minimum: Double?
    let maximum: Double?
    /// The declared step for a `number` setting (playback speed: 0.05).
    let step: Double?
    /// The manifest's `unit` (seconds, kbps, minutes), when declared.
    let unit: String?
    /// Whether the value may be cleared (nullable schema).
    let nullable: Bool
    /// Whether a write is in flight for this key.
    let isWriting: Bool
    /// Why the last write failed, when it did.
    let writeError: String?

    init(
        key: String, title: String, detail: String, category: String, kind: String,
        options: [WebPreferenceOption], value: WebJSON?, defaultValue: WebJSON?, isSet: Bool,
        source: String, writeScope: String, unsetLabel: String? = nil, minimum: Double? = nil,
        maximum: Double? = nil, step: Double? = nil, unit: String? = nil, nullable: Bool = false,
        isWriting: Bool, writeError: String? = nil
    ) {
        self.key = key
        self.title = title
        self.detail = detail
        self.category = category
        self.kind = kind
        self.options = options
        self.value = value
        self.defaultValue = defaultValue
        self.isSet = isSet
        self.source = source
        self.writeScope = writeScope
        self.unsetLabel = unsetLabel
        self.minimum = minimum
        self.maximum = maximum
        self.step = step
        self.unit = unit
        self.nullable = nullable
        self.isWriting = isWriting
        self.writeError = writeError
    }
}

nonisolated struct WebPreferenceGroup: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let items: [WebPreferenceItem]
}

/// The signed-in account shown on the Settings page's Account tab.
nonisolated struct WebSettingsAccount: Codable, Equatable, Sendable {
    let id: String
    let username: String
    let email: String
    /// `admin` or `user`.
    let role: String
    let permissions: [String]
    let downloadAllowed: Bool
    let profileName: String
    let profileID: String
    let profileHasPIN: Bool
    let profileIsChild: Bool
    let profilePhotoURL: String?
}

/// The acting profile, editable from the Settings page's Profile sections.
nonisolated struct WebSettingsProfile: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let hasPIN: Bool
    let isChild: Bool
    let isPrimary: Bool
    /// `preset:farm-cow` for a preset, empty when none.
    let avatar: String
    /// `none`, `preset` or `upload`.
    let avatarSource: String
    let avatarURL: String?
    let restrictions: WebProfileRestrictions
}

/// A profile's restrictions, for Settings and the household editor. Empty, nil
/// and false mean no limit.
nonisolated struct WebProfileRestrictions: Codable, Equatable, Sendable {
    let maxContentRating: String
    let maxAdvisoryAge: Int?
    let requireAdvisoryAge: Bool
    let requestsAllowed: Bool
    let libraryRestrictionsEnabled: Bool
    let allowedLibraryIDs: [String]
    let maxPlaybackQuality: String
    let excludedTags: [String]
    /// Whether the server accepts each member that older servers refuse.
    let maxAdvisoryAgeSupported: Bool
    let requireAdvisoryAgeSupported: Bool
    let requestsAllowedSupported: Bool
    let excludedTagsSupported: Bool

    init(_ record: ProfileRecord, support: ProfileRestrictionSupport) {
        maxContentRating = record.maxContentRating
        maxAdvisoryAge = record.maxAdvisoryAge
        requireAdvisoryAge = record.requireAdvisoryAge
        requestsAllowed = record.requestsAllowed
        libraryRestrictionsEnabled = record.libraryRestrictionsEnabled
        allowedLibraryIDs = record.allowedLibraryIDs
        maxPlaybackQuality = record.maxPlaybackQuality
        excludedTags = record.excludedTags
        maxAdvisoryAgeSupported = support.maxAdvisoryAge
        requireAdvisoryAgeSupported = support.requireAdvisoryAge
        requestsAllowedSupported = support.requestsAllowed
        excludedTagsSupported = support.excludedTags
    }
}

/// `profile.restrictions`: the picker after the read, with the restrictions
/// absent when the manager's PIN is needed or the read was refused.
nonisolated struct WebHouseholdRestrictions: Codable, Equatable, Sendable {
    let picker: WebProfilePickerState
    let profileID: String
    let restrictions: WebProfileRestrictions?
    let libraries: [WebSettingsLibrary]
}

/// One library the profile may browse, for the library-restrictions picker.
nonisolated struct WebSettingsLibrary: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let type: String
}

/// Whether requests (and watchlist auto-request) apply to this viewer.
nonisolated struct WebSettingsRequestsStatus: Codable, Equatable, Sendable {
    let requestsEnabled: Bool
    let watchlistRequests: Bool
}

/// One preset profile photo choice (`AvatarPreset` in the API), with its URL
/// resolved.
nonisolated struct WebProfilePhotoPreset: Codable, Equatable, Sendable {
    let id: String
    let label: String
    let url: String
}

nonisolated struct WebProfilePhotoCategory: Codable, Equatable, Sendable {
    let id: String
    let label: String
    let presets: [WebProfilePhotoPreset]
}

/// The connected Silo server shown on the Settings page's Server tab.
nonisolated struct WebSettingsServer: Codable, Equatable, Sendable {
    /// Only primary administrators receive connection and contract details.
    let baseURL: String?
    /// The server's own name from its public branding.
    let name: String?
    /// The origin/address the server is reached at.
    let address: String?
    let loginSubtitle: String?
    let serverID: String?
    let version: String?
    let apiMajor: Int?
    let openAPIURL: String?
    let apiDocsURL: String?
    let manifestRevision: Int?
    let definitionCount: Int?
    let contractDigest: String?
}

/// The server's theme-audio capability for the acting profile
/// (`getThemeSongsCapability`), shown on the Settings page beside the
/// theme-music switches so the page can say when the server cannot serve it.
nonisolated struct WebThemeSongsCapability: Codable, Equatable, Sendable {
    let state: String
    let allowed: Bool
    let delivery: String
    let transcode: Bool
    let clusterRouting: Bool
    let grantLifetimeSeconds: Int
    let revision: String
}

nonisolated struct WebPreferencesState: Codable, Equatable, Sendable {
    static let schemaVersion = "settings.state.v1"
    /// The fields `profileError` belongs to; empty for the whole card.
    var profileErrorFields: [InputField] = []

    let schema: String
    let loading: WebLoadingState
    let failure: WebLoadFailure?
    let accountName: String
    let accountEmail: String
    let role: String
    let account: WebSettingsAccount?
    let server: WebSettingsServer?
    let profile: WebSettingsProfile?
    let profilePhotoCategories: [WebProfilePhotoCategory]
    let profilePhotoUploadEnabled: Bool
    let farmProfilePhotosSupported: Bool
    let isUpdatingProfile: Bool
    let profileError: String?
    let groups: [WebPreferenceGroup]
    /// The libraries the profile may browse, for library restrictions.
    let libraries: [WebSettingsLibrary]
    /// Whether requests (and watchlist auto-request) apply to this viewer.
    let requestsStatus: WebSettingsRequestsStatus?
    /// The server's theme-audio capability (`getThemeSongsCapability`), when
    /// it answered.
    let themeSongsCapability: WebThemeSongsCapability?
    let isSyncing: Bool
    /// Why the last sync failed, if it did; the previous data stays on screen.
    let syncError: String?
    /// When the data was last read from the server, as an ISO 8601 instant.
    let loadedAt: String?

    init(
        loading: WebLoadingState,
        failure: WebLoadFailure?,
        accountName: String,
        accountEmail: String,
        role: String,
        account: WebSettingsAccount? = nil,
        server: WebSettingsServer? = nil,
        profile: WebSettingsProfile? = nil,
        profilePhotoCategories: [WebProfilePhotoCategory] = [],
        profilePhotoUploadEnabled: Bool = false,
        farmProfilePhotosSupported: Bool = true,
        isUpdatingProfile: Bool = false,
        profileError: String? = nil,
        groups: [WebPreferenceGroup],
        libraries: [WebSettingsLibrary] = [],
        requestsStatus: WebSettingsRequestsStatus? = nil,
        themeSongsCapability: WebThemeSongsCapability? = nil,
        isSyncing: Bool,
        syncError: String?,
        loadedAt: String?
    ) {
        schema = Self.schemaVersion
        self.loading = loading
        self.failure = failure
        self.accountName = accountName
        self.accountEmail = accountEmail
        self.role = role
        self.account = account
        self.server = server
        self.profile = profile
        self.profilePhotoCategories = profilePhotoCategories
        self.profilePhotoUploadEnabled = profilePhotoUploadEnabled
        self.farmProfilePhotosSupported = farmProfilePhotosSupported
        self.isUpdatingProfile = isUpdatingProfile
        self.profileError = profileError
        self.groups = groups
        self.libraries = libraries
        self.requestsStatus = requestsStatus
        self.themeSongsCapability = themeSongsCapability
        self.isSyncing = isSyncing
        self.syncError = syncError
        self.loadedAt = loadedAt
    }
}

// MARK: - Account settings material (password, sessions, identities, devices)

/// The account-password capability as the bridge carries it (camelCase keys,
/// always the same shape the TypeScript payload expects). The domain
/// `AccountPasswordCapability` decodes the server's snake_case document; this
/// is the wire copy sent to the frontend.
nonisolated struct WebAccountPasswordCapability: Codable, Equatable, Sendable {
    let state: String
    let allowed: Bool
    let requiresCurrentPassword: Bool
    let minimumPasswordLength: Int
    let maximumPasswordBytes: Int
    let signOutOtherSessions: Bool
    let addPassword: Bool
    let revision: String

    init(_ capability: AccountPasswordCapability) {
        state = capability.state
        allowed = capability.allowed
        requiresCurrentPassword = capability.requiresCurrentPassword
        minimumPasswordLength = capability.minimumPasswordLength
        maximumPasswordBytes = capability.maximumPasswordBytes
        signOutOtherSessions = capability.signOutOtherSessions
        addPassword = capability.addPassword
        revision = capability.revision
    }
}

/// The server's password policy as the bridge carries it.
nonisolated struct WebPasswordPolicy: Codable, Equatable, Sendable {
    let minimumLength: Int
    let maximumBytes: Int
    let requireUppercase: Bool
    let requireSpecial: Bool

    init(_ policy: PasswordPolicy) {
        minimumLength = policy.minimumLength
        maximumBytes = policy.maximumBytes
        requireUppercase = policy.requireUppercase
        requireSpecial = policy.requireSpecial
    }
}

/// The account-password capability and the server's password policy, as the
/// Account section shows them.
nonisolated struct WebAccountPasswordState: Codable, Equatable, Sendable {
    let capability: WebAccountPasswordCapability
    let policy: WebPasswordPolicy?

    init(capability: AccountPasswordCapability, policy: PasswordPolicy? = nil) {
        self.capability = WebAccountPasswordCapability(capability)
        self.policy = policy.map(WebPasswordPolicy.init)
    }
}

/// `getLoginSessionCapabilities` as the bridge carries it.
nonisolated struct WebLoginSessionCapabilities: Codable, Equatable, Sendable {
    let state: String
    let available: Bool
    let lastSeen: Bool
    let revokeOtherSessions: Bool
    let revision: String

    init(_ capabilities: LoginSessionCapabilities) {
        state = capabilities.state
        available = capabilities.available
        lastSeen = capabilities.lastSeen
        revokeOtherSessions = capabilities.revokeOtherSessions
        revision = capabilities.revision
    }
}

/// One live login session as the Account → Sessions section shows it.
nonisolated struct WebLoginSession: Codable, Equatable, Sendable {
    let id: String
    let deviceName: String
    let devicePlatform: String?
    let ipAddress: String
    let createdAt: String
    let expiresAt: String
    let lastSeenAt: String?
    let current: Bool

    private enum CodingKeys: String, CodingKey {
        case id, ipAddress, current
        case deviceName, devicePlatform, createdAt, expiresAt, lastSeenAt
    }
}

/// The login-session capability plus the first page of sessions.
nonisolated struct WebLoginSessionsState: Codable, Equatable, Sendable {
    let capabilities: WebLoginSessionCapabilities?
    let sessions: [WebLoginSession]
    let currentSession: WebLoginSession?
    let hasMore: Bool
    let nextCursor: String?
}

/// One linked external sign-in identity.
nonisolated struct WebAccountIdentity: Codable, Equatable, Sendable {
    let id: String
    let providerID: String
    let providerName: String
    let username: String
    let email: String
    let displayName: String
    let linkedAt: String
    let lastSignInAt: String?
}

/// The account's linked identities, with whether this profile may unlink one.
nonisolated struct WebAccountIdentitiesState: Codable, Equatable, Sendable {
    let items: [WebAccountIdentity]
    let canUnlink: Bool
    let canLink: Bool
}

/// One settings device as the Account → Devices section (acting profile's
/// devices) shows it.
nonisolated struct WebSettingsDeviceState: Codable, Equatable, Sendable {
    let deviceID: String
    let deviceName: String
    let devicePlatform: String
    let customName: String?
    let profileID: String
    let profileName: String
    let isCurrentDevice: Bool
    let changedCount: Int
    let lastSeenAt: String
}

/// One enrolled app/device key as the Account → App keys card shows it.
nonisolated struct WebAppKey: Codable, Equatable, Sendable {
    let id: String
    let kind: String
    let name: String
    let platform: String
    let status: String
    let enrolledAt: String
    let lastUsedAt: String?
}

/// The account's enrolled app/device keys and whether this session can see
/// and revoke them.
nonisolated struct WebAppKeysState: Codable, Equatable, Sendable {
    let canList: Bool
    let canManage: Bool
    let keys: [WebAppKey]
}

/// One section of the Account settings data.
nonisolated struct WebAccountSecurityState: Codable, Equatable, Sendable {
    let password: WebAccountPasswordState?
    let sessions: WebLoginSessionsState?
    let identities: WebAccountIdentitiesState?
    let devices: [WebSettingsDeviceState]
    let appKeys: WebAppKeysState?
    /// A failure for one of the reads, reported beside the rest so one
    /// unavailable section never hides the others.
    let failures: [String: String]

    init(
        password: WebAccountPasswordState? = nil,
        sessions: WebLoginSessionsState? = nil,
        identities: WebAccountIdentitiesState? = nil,
        devices: [WebSettingsDeviceState] = [],
        appKeys: WebAppKeysState? = nil,
        failures: [String: String] = [:]
    ) {
        self.password = password
        self.sessions = sessions
        self.identities = identities
        self.devices = devices
        self.appKeys = appKeys
        self.failures = failures
    }
}
