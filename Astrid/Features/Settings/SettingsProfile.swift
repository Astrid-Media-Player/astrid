//
//  SettingsProfile.swift
//  Astrid
//
//  The Settings page's profile, profile photo and server-branding reads and
//  writes: the acting profile's editable details and its preset profile photos
//  (`listProfiles`, `getAvatarCatalog`, `updateProfile`, `uploadProfileAvatar`,
//  `deleteProfileAvatar`) and the server's own name and branding
//  (`getBranding`), so the Settings modal can show and edit them.
//

import Foundation

// MARK: - Wire shapes

/// The profile members the Settings page shows and edits, from `Profile`
/// (`listProfiles`, `updateProfile`, `uploadProfileAvatar`). The members keep
/// the API's `avatar` names (`avatar`, `avatar_source`, `avatar_url`).
nonisolated struct ProfileRecord: Decodable, Equatable, Sendable {
    let id: String
    let name: String
    let hasPIN: Bool
    let isChild: Bool
    let isPrimary: Bool
    /// The profile photo reference: `preset:farm-cow` for a preset, empty
    /// when none.
    let avatar: String
    /// `none`, `preset` or `upload`.
    let avatarSource: String
    /// Server-relative profile photo path, resolved against the base URL.
    let avatarURL: String?
    /// Profile restrictions (`Profile`): the content-rating ceiling, advisory
    /// age and library limits. Empty / nil / false mean "no limit".
    let maxContentRating: String
    let maxAdvisoryAge: Int?
    let requireAdvisoryAge: Bool
    let requestsAllowed: Bool
    let libraryRestrictionsEnabled: Bool
    let allowedLibraryIDs: [String]
    /// `1080p`, `2160p`, or empty for no ceiling.
    let maxPlaybackQuality: String
    /// Custom tags whose titles are hidden from the profile.
    let excludedTags: [String]

    private enum CodingKeys: String, CodingKey {
        case id, name, avatar
        case hasPIN = "has_pin"
        case isChild = "is_child"
        case isPrimary = "is_primary"
        case avatarSource = "avatar_source"
        case avatarURL = "avatar_url"
        case maxContentRating = "max_content_rating"
        case maxAdvisoryAge = "max_advisory_age"
        case requireAdvisoryAge = "require_advisory_age"
        case requestsAllowed = "requests_allowed"
        case libraryRestrictionsEnabled = "library_restrictions_enabled"
        case allowedLibraryIDs = "allowed_library_ids"
        case maxPlaybackQuality = "max_playback_quality"
        case excludedTags = "excluded_tags"
    }

    init(
        id: String, name: String, hasPIN: Bool, isChild: Bool, isPrimary: Bool,
        avatar: String, avatarSource: String, avatarURL: String?,
        maxContentRating: String = "", maxAdvisoryAge: Int? = nil,
        requireAdvisoryAge: Bool = false, requestsAllowed: Bool = true,
        libraryRestrictionsEnabled: Bool = false, allowedLibraryIDs: [String] = [],
        maxPlaybackQuality: String = "", excludedTags: [String] = []
    ) {
        self.id = id
        self.name = name
        self.hasPIN = hasPIN
        self.isChild = isChild
        self.isPrimary = isPrimary
        self.avatar = avatar
        self.avatarSource = avatarSource
        self.avatarURL = avatarURL
        self.maxContentRating = maxContentRating
        self.maxAdvisoryAge = maxAdvisoryAge
        self.requireAdvisoryAge = requireAdvisoryAge
        self.requestsAllowed = requestsAllowed
        self.libraryRestrictionsEnabled = libraryRestrictionsEnabled
        self.allowedLibraryIDs = allowedLibraryIDs
        self.maxPlaybackQuality = maxPlaybackQuality
        self.excludedTags = excludedTags
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        hasPIN = try container.decodeIfPresent(Bool.self, forKey: .hasPIN) ?? false
        isChild = try container.decodeIfPresent(Bool.self, forKey: .isChild) ?? false
        isPrimary = try container.decodeIfPresent(Bool.self, forKey: .isPrimary) ?? false
        avatar = try container.decodeIfPresent(String.self, forKey: .avatar) ?? ""
        avatarSource = try container.decodeIfPresent(String.self, forKey: .avatarSource) ?? "none"
        avatarURL = try container.decodeIfPresent(String.self, forKey: .avatarURL)
        maxContentRating = try container.decodeIfPresent(String.self, forKey: .maxContentRating) ?? ""
        maxAdvisoryAge = try container.decodeIfPresent(Int.self, forKey: .maxAdvisoryAge)
        requireAdvisoryAge = try container.decodeIfPresent(Bool.self, forKey: .requireAdvisoryAge) ?? false
        requestsAllowed = try container.decodeIfPresent(Bool.self, forKey: .requestsAllowed) ?? true
        libraryRestrictionsEnabled = try container.decodeIfPresent(Bool.self, forKey: .libraryRestrictionsEnabled) ?? false
        allowedLibraryIDs = try container.decodeIfPresent([String].self, forKey: .allowedLibraryIDs) ?? []
        maxPlaybackQuality = try container.decodeIfPresent(String.self, forKey: .maxPlaybackQuality) ?? ""
        excludedTags = try container.decodeIfPresent([String].self, forKey: .excludedTags) ?? []
    }

    /// The profile photo path as an absolute URL against the saved server.
    func resolvedProfilePhotoURL(against baseURL: URL) -> URL? {
        AccountProfile.resolvedPhoto(avatarURL, source: avatarSource, against: baseURL)
    }
}

/// The restriction members this server accepts on a profile write. An older
/// server refuses a whole write that names a member it does not know.
nonisolated struct ProfileRestrictionSupport: Equatable, Sendable {
    var maxAdvisoryAge = false
    var requireAdvisoryAge = false
    var requestsAllowed = false
    var excludedTags = false
}

/// `listProfiles` (`ProfileCollection`): every profile and whether the server
/// accepts profile photo uploads and preset writes.
nonisolated struct ProfileCollection: Decodable, Equatable, Sendable {
    let items: [ProfileRecord]
    let profilePhotoUploadEnabled: Bool
    let farmProfilePhotosSupported: Bool
    let restrictionSupport: ProfileRestrictionSupport

    private enum CodingKeys: String, CodingKey {
        case items
        case profilePhotoUploadEnabled = "avatar_upload_enabled"
        case farmProfilePhotosSupported = "farm_avatars_supported"
        case maxAdvisoryAgeSupported = "max_advisory_age_supported"
        case requireAdvisoryAgeSupported = "require_advisory_age_supported"
        case requestsAllowedSupported = "requests_allowed_supported"
        case excludedTagsSupported = "excluded_tags_supported"
    }

    init(
        items: [ProfileRecord], profilePhotoUploadEnabled: Bool = false, farmProfilePhotosSupported: Bool = false,
        restrictionSupport: ProfileRestrictionSupport = ProfileRestrictionSupport()
    ) {
        self.items = items
        self.profilePhotoUploadEnabled = profilePhotoUploadEnabled
        self.farmProfilePhotosSupported = farmProfilePhotosSupported
        self.restrictionSupport = restrictionSupport
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([ProfileRecord].self, forKey: .items) ?? []
        profilePhotoUploadEnabled =
            try container.decodeIfPresent(Bool.self, forKey: .profilePhotoUploadEnabled) ?? false
        farmProfilePhotosSupported =
            try container.decodeIfPresent(Bool.self, forKey: .farmProfilePhotosSupported) ?? false
        restrictionSupport = ProfileRestrictionSupport(
            maxAdvisoryAge: try container.decodeIfPresent(Bool.self, forKey: .maxAdvisoryAgeSupported) ?? false,
            requireAdvisoryAge: try container.decodeIfPresent(Bool.self, forKey: .requireAdvisoryAgeSupported) ?? false,
            requestsAllowed: try container.decodeIfPresent(Bool.self, forKey: .requestsAllowedSupported) ?? false,
            excludedTags: try container.decodeIfPresent(Bool.self, forKey: .excludedTagsSupported) ?? false)
    }
}

/// `updateProfile` (`ProfileUpdate`): a partial edit. Omitted members are
/// unchanged; nullable members explicitly null clear the value.
nonisolated struct ProfileUpdateBody: Encodable, Equatable, Sendable {
    enum NullableField<Value: Encodable & Sendable>: Encodable, Equatable, Sendable {
        case omit
        case value(Value)
        case clear

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .omit: break
            case .value(let value): try container.encode(value)
            case .clear: try container.encodeNil()
            }
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            switch (lhs, rhs) {
            case (.omit, .omit), (.clear, .clear): return true
            case (.value(let first), .value(let second)):
                return (try? JSONEncoder().encode(first)) == (try? JSONEncoder().encode(second))
            default: return false
            }
        }
    }

    var name: String?
    var isChild: Bool?
    /// Preset reference (`preset:farm-cow`); nil clears the profile photo.
    /// The API names this member `avatar`.
    var avatar: NullableField<String> = .omit
    /// New PIN; nil clears it. An empty string is rejected, not a clear.
    var pin: NullableField<String> = .omit
    /// Content-rating ceiling; nil clears it.
    var maxContentRating: NullableField<String> = .omit
    /// Advisory-age limit (1–21); nil removes it.
    var maxAdvisoryAge: NullableField<Int> = .omit
    var requireAdvisoryAge: Bool?
    var requestsAllowed: Bool?
    var libraryRestrictionsEnabled: Bool?
    /// Replaces the library allowlist; an empty array allows none.
    var allowedLibraryIDs: [String]?
    /// Playback ceiling (`1080p` or `2160p`); nil removes it.
    var maxPlaybackQuality: NullableField<String> = .omit
    /// Replaces the excluded tags; an empty array clears them.
    var excludedTags: [String]?

    private enum CodingKeys: String, CodingKey {
        case name, isChild = "is_child", avatar, pin
        case maxContentRating = "max_content_rating"
        case maxAdvisoryAge = "max_advisory_age"
        case requireAdvisoryAge = "require_advisory_age"
        case requestsAllowed = "requests_allowed"
        case libraryRestrictionsEnabled = "library_restrictions_enabled"
        case allowedLibraryIDs = "allowed_library_ids"
        case maxPlaybackQuality = "max_playback_quality"
        case excludedTags = "excluded_tags"
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(isChild, forKey: .isChild)
        let clearable: [(NullableField<String>, CodingKeys)] = [
            (avatar, .avatar), (pin, .pin), (maxContentRating, .maxContentRating),
            (maxPlaybackQuality, .maxPlaybackQuality)
        ]
        for (field, key) in clearable where field != .omit { try container.encode(field, forKey: key) }
        if maxAdvisoryAge != .omit { try container.encode(maxAdvisoryAge, forKey: .maxAdvisoryAge) }
        try container.encodeIfPresent(requireAdvisoryAge, forKey: .requireAdvisoryAge)
        try container.encodeIfPresent(requestsAllowed, forKey: .requestsAllowed)
        try container.encodeIfPresent(libraryRestrictionsEnabled, forKey: .libraryRestrictionsEnabled)
        try container.encodeIfPresent(allowedLibraryIDs, forKey: .allowedLibraryIDs)
        try container.encodeIfPresent(excludedTags, forKey: .excludedTags)
    }
}

/// `getBranding` (`BrandingConfiguration`): the server's public branding —
/// its name, the sign-in subtitle, an optional accent colour.
nonisolated struct ServerBranding: Decodable, Equatable, Sendable {
    let serverName: String
    let loginSubtitle: String
    let accentColor: String?

    private enum CodingKeys: String, CodingKey {
        case serverName = "server_name"
        case loginSubtitle = "login_subtitle"
        case accentColor = "accent_color"
    }

    init(serverName: String = "", loginSubtitle: String = "", accentColor: String? = nil) {
        self.serverName = serverName
        self.loginSubtitle = loginSubtitle
        self.accentColor = accentColor
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        serverName = try container.decodeIfPresent(String.self, forKey: .serverName) ?? ""
        loginSubtitle = try container.decodeIfPresent(String.self, forKey: .loginSubtitle) ?? ""
        accentColor = try container.decodeIfPresent(String.self, forKey: .accentColor)
    }
}

// MARK: - Protocol and client

/// The profile, profile photo and branding operations the Settings page needs.
/// Separate from `PreferencesReading` so the settings stub stays small.
/// The method names match the Silo operation names where they are part of the
/// contract (`uploadProfileAvatar`, `deleteProfileAvatar`).
nonisolated protocol SettingsProfileReading: Sendable {
    func branding(_ scope: ProfileScope) async throws -> ServerBranding
    func profileCollection(_ scope: ProfileScope) async throws -> ProfileCollection
    func profilePhotoCatalog(_ scope: ProfileScope) async throws -> ProfilePhotoCatalog
    func updateProfile(
        profileID: String, body: ProfileUpdateBody, _ scope: ProfileScope
    ) async throws -> ProfileRecord
    func uploadProfileAvatar(
        profileID: String, data: Data, filename: String, contentType: String, _ scope: ProfileScope
    ) async throws -> ProfileRecord
    func deleteProfileAvatar(profileID: String, _ scope: ProfileScope) async throws
}

extension HomeClient: SettingsProfileReading {
    func branding(_ scope: ProfileScope) async throws -> ServerBranding {
        try await get(
            SiloRequestURL.make(entryPoint: .themeBranding, baseURL: scope.baseURL),
            scope: scope,
            decoding: ServerBranding.self
        )
    }

    func profileCollection(_ scope: ProfileScope) async throws -> ProfileCollection {
        try await get(
            SiloRequestURL.make(entryPoint: .listProfiles, baseURL: scope.baseURL),
            scope: scope,
            decoding: ProfileCollection.self
        )
    }

    func profilePhotoCatalog(_ scope: ProfileScope) async throws -> ProfilePhotoCatalog {
        try await get(
            SiloRequestURL.make(entryPoint: .profileAvatarCatalog, baseURL: scope.baseURL),
            scope: scope,
            decoding: ProfilePhotoCatalog.self
        )
    }

    func updateProfile(
        profileID: String, body: ProfileUpdateBody, _ scope: ProfileScope
    ) async throws -> ProfileRecord {
        let url = ProfileRequestURL.profile(profileID: profileID, baseURL: scope.baseURL)
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try SiloDiagnostics.shared.encodeBody(
            body, method: "PATCH", url: url, context: .profile(scope), operationName: "updateProfile"
        )
        return try await sendJSONRequest(request, scope: scope, decoding: ProfileRecord.self)
    }

    /// `uploadProfileAvatar`: `PUT /api/v2/profiles/{id}/avatar`, multipart
    /// form, part `avatar` (the API's names).
    func uploadProfileAvatar(
        profileID: String, data: Data, filename: String, contentType: String, _ scope: ProfileScope
    ) async throws -> ProfileRecord {
        let boundary = "astrid-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data(
            "Content-Disposition: form-data; name=\"avatar\"; filename=\"\(filename.replacingOccurrences(of: "\"", with: ""))\"\r\n".utf8))
        body.append(Data("Content-Type: \(contentType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: ProfileRequestURL.profilePhoto(profileID: profileID, baseURL: scope.baseURL))
        request.httpMethod = "PUT"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await sendJSONRequest(request, scope: scope, decoding: ProfileRecord.self)
    }

    /// `deleteProfileAvatar`: `DELETE /api/v2/profiles/{id}/avatar`, 204; a
    /// preset profile photo is left as is.
    func deleteProfileAvatar(profileID: String, _ scope: ProfileScope) async throws {
        var request = URLRequest(url: ProfileRequestURL.profilePhoto(profileID: profileID, baseURL: scope.baseURL))
        request.httpMethod = "DELETE"
        try await sendWithoutResponse(request, scope: scope)
    }
}

/// One option set in the manifest (`option_sets[name]`): a list of values,
/// used by language-tag settings whose `suggested_options` names the set.
nonisolated struct SettingsOptionSet: Decodable, Equatable, Sendable {
    let type: String
    let options: [SettingsOptionSetEntry]

    private enum CodingKeys: String, CodingKey { case type, options }

    init(type: String, options: [SettingsOptionSetEntry]) {
        self.type = type
        self.options = options
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        options = try container.decodeIfPresent([SettingsOptionSetEntry].self, forKey: .options) ?? []
    }
}

nonisolated struct SettingsOptionSetEntry: Decodable, Equatable, Sendable {
    let value: WebJSON
    let label: String?

    init(value: WebJSON, label: String? = nil) {
        self.value = value
        self.label = label
    }
}
