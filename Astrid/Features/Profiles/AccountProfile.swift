//
//  AccountProfile.swift
//  Astrid
//

import Foundation

/// One household profile on the account, as `listProfiles` describes it.
///
/// A profile is who the person is watching as: it carries the profile photo the
/// picker shows and the PIN, if any, that must be entered before it can be
/// used. The
/// account may hold several, so signing in is followed by choosing one.
nonisolated struct AccountProfile: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// `avatar_url`, a URI reference relative to the server base (for example
    /// `/profile-avatars/farm-cow.png`), or absent when there is none to fetch.
    let avatarURL: URL?
    let isUpload: Bool
    /// `has_pin`: whether entering the profile needs its PIN.
    let hasPIN: Bool
    /// `is_child`: a child profile, shown under parental controls.
    let isChild: Bool
    /// `is_primary`: the household parent (not the server admin role).
    let isPrimary: Bool
    /// `max_playback_quality`: the profile's playback quality ceiling
    /// (`1080p`, `2160p`, or absent/empty for none). Used to narrow download
    /// offers when the server did not fold it into the capability.
    let maxPlaybackQuality: String?

    init(
        id: String, name: String, avatarURL: URL?, hasPIN: Bool, isChild: Bool, isPrimary: Bool,
        maxPlaybackQuality: String? = nil, isUpload: Bool = false
    ) {
        self.id = id
        self.name = name
        self.avatarURL = avatarURL
        self.isUpload = isUpload
        self.hasPIN = hasPIN
        self.isChild = isChild
        self.isPrimary = isPrimary
        self.maxPlaybackQuality = maxPlaybackQuality
    }

    /// Whether the profile still needs its PIN entered for this session.
    var requiresUnlock: Bool { hasPIN }

    /// A copy with the same identity and the given editable details, used
    /// when the server confirms a change made on the Settings page.
    func replacing(
        name: String, profilePhotoURL: URL?, hasPIN: Bool, isChild: Bool, isUpload: Bool = false
    ) -> AccountProfile {
        AccountProfile(
            id: id, name: name, avatarURL: profilePhotoURL, hasPIN: hasPIN, isChild: isChild,
            isPrimary: isPrimary, maxPlaybackQuality: maxPlaybackQuality, isUpload: isUpload
        )
    }
}

/// What `listProfiles` answers: the page of profiles, without the settings the
/// picker does not show, and how many profiles the account may hold.
nonisolated struct AccountProfileList: Equatable, Sendable {
    let profiles: [AccountProfile]
    /// `max_profiles`: the household profile limit, when the server reported
    /// one. Absent means the server could not read it; creation stays the
    /// check.
    let maxProfiles: Int?

    let farmProfilePhotosSupported: Bool

    init(profiles: [AccountProfile], maxProfiles: Int? = nil, farmProfilePhotosSupported: Bool = false) {
        self.farmProfilePhotosSupported = farmProfilePhotosSupported
        self.profiles = profiles
        self.maxProfiles = maxProfiles
    }
}

extension AccountProfile: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case avatarURL = "avatar_url"
        case avatarSource = "avatar_source"
        case hasPIN = "has_pin"
        case isChild = "is_child"
        case isPrimary = "is_primary"
        case maxPlaybackQuality = "max_playback_quality"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        isUpload = try container.decodeIfPresent(String.self, forKey: .avatarSource) == "upload"
        avatarURL = AccountProfile.profilePhotoURL(from: try container.decodeIfPresent(String.self, forKey: .avatarURL))
        // Members the contract always sends; absent only if a build omits them,
        // where the safe reading is "no PIN", "not a child", "not primary".
        hasPIN = try container.decodeIfPresent(Bool.self, forKey: .hasPIN) ?? false
        isChild = try container.decodeIfPresent(Bool.self, forKey: .isChild) ?? false
        isPrimary = try container.decodeIfPresent(Bool.self, forKey: .isPrimary) ?? false
        let ceiling = try container.decodeIfPresent(String.self, forKey: .maxPlaybackQuality)
        maxPlaybackQuality = ceiling?.isEmpty == true ? nil : ceiling
    }

    /// `avatar_url` is a URI reference, as the SSO icon was: a path below the
    /// server base keeps its reverse-proxy prefix when resolved. Anything
    /// unusable is "no profile photo", never a failed response.
    private static func profilePhotoURL(from value: String?) -> URL? {
        guard let value, !value.isEmpty else { return nil }
        if value.hasPrefix("/") { return URL(string: "silo-avatar:\(value)") }
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    /// The profile photo as a URL the app can load for a server at `baseURL`.
    func resolvedProfilePhotoURL(against baseURL: URL) -> URL? {
        guard let avatarURL else { return nil }
        // The marker scheme relative paths carry is internal only.
        let raw = avatarURL.scheme == "silo-avatar"
            ? String(avatarURL.absoluteString.dropFirst("silo-avatar:".count))
            : avatarURL.absoluteString
        return Self.resolvedPhoto(raw, source: isUpload ? "upload" : "preset", against: baseURL)
    }

    static func resolvedPhoto(_ raw: String?, source: String, against baseURL: URL) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        // Uploads can use direct object storage. Presets always belong to Silo.
        if source == "upload", case .success(let resolved) = ArtworkURLResolver.resolve(raw, against: baseURL),
           !resolved.wasRelative, !ArtworkURLResolver.isSignedPreset(resolved.url),
           resolved.url.user == nil, resolved.url.password == nil {
            return resolved.url
        }
        return ArtworkURLResolver.profilePhotoURL(raw, against: baseURL)
    }
}

extension AccountProfileList: Decodable {
    private enum CodingKeys: String, CodingKey {
        case items
        case maxProfiles = "max_profiles"
        case farmProfilePhotosSupported = "farm_avatars_supported"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        farmProfilePhotosSupported = try container.decodeIfPresent(Bool.self, forKey: .farmProfilePhotosSupported) ?? false
        profiles = try container.decode([AccountProfile].self, forKey: .items)
        maxProfiles = try container.decodeIfPresent(Int.self, forKey: .maxProfiles)
    }
}

/// `verifyProfilePIN`: whether the PIN matched, and the proof to send with it.
///
/// The token is bound to the login session and to the profile's current PIN, so
/// entering the PIN again after either changes is expected.
nonisolated struct ProfilePINVerification: Equatable, Sendable {
    let valid: Bool
    /// Absent when the PIN did not match.
    let profileToken: String?
    /// When the token stops being accepted; nil when there is none or it does
    /// not expire.
    let expiresAt: Date?

    var usableToken: String? {
        guard valid, let profileToken, !profileToken.isEmpty,
              expiresAt.map({ $0 > Date() }) ?? true else { return nil }
        return profileToken
    }
}

extension ProfilePINVerification: Decodable {
    private enum CodingKeys: String, CodingKey {
        case valid
        case profileToken = "profile_token"
        case expiresAt = "expires_at"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        valid = try container.decode(Bool.self, forKey: .valid)
        profileToken = try container.decodeIfPresent(String.self, forKey: .profileToken)
        if let value = try container.decodeIfPresent(String.self, forKey: .expiresAt) {
            guard let expiry = Self.instant(value) else {
                throw DecodingError.dataCorruptedError(forKey: .expiresAt, in: container, debugDescription: "Invalid PIN proof expiry")
            }
            expiresAt = expiry
        } else {
            expiresAt = nil
        }
    }

    /// The contract's instants are RFC 3339 with millisecond precision.
    private static func instant(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}
