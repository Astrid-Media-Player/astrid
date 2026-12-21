//
//  ProfileRequestURL.swift
//  Astrid
//

import Foundation

/// A path the server published, with an identifier in it, joined to the saved
/// server base.
///
/// `verifyProfilePIN` lives at `/api/v2/profiles/{id}/verify-pin`, but
/// `SiloAPIEntryPoint` deliberately has no free-form path: a case proves an
/// operation is documented, and a parameter is not free-form. The identifier
/// is therefore percent-encoded into the documented pattern, so a profile id
/// containing a slash cannot escape its segment and reach another operation.
nonisolated enum ProfileRequestURL {
    /// The documented `verifyProfilePIN` path for one profile.
    static func verifyPIN(profileID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/profiles/\(escapedSegment(profileID))/verify-pin", baseURL: baseURL)
    }

    /// `updateProfile`: `PATCH /api/v2/profiles/{id}`.
    static func profile(profileID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/profiles/\(escapedSegment(profileID))", baseURL: baseURL)
    }

    /// `uploadProfileAvatar` / `deleteProfileAvatar`:
    /// `/api/v2/profiles/{id}/avatar` (the API's route name).
    static func profilePhoto(profileID: String, baseURL: URL) -> URL {
        SiloRequestURL.make(path: "/api/v2/profiles/\(escapedSegment(profileID))/avatar", baseURL: baseURL)
    }

    /// An identifier made safe as one path segment.
    ///
    /// `.urlPathAllowed` permits `/`, which would make an id reach a different
    /// route, so the characters that mean something in a path are escaped
    /// explicitly: everything outside the RFC 3986 segment set becomes
    /// percent-encoded.
    static func escapedSegment(_ identifier: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~!$&'()*+,;=:@")
        return identifier.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
