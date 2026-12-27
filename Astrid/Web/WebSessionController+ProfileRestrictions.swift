//
//  WebSessionController+ProfileRestrictions.swift
//  Astrid
//
//  A profile's restrictions over the bridge. Silo lets only the household's
//  primary profile change them, so the profile picker edits any profile with
//  the manager's authority and Settings edits only a primary profile's own.
//

import Foundation

extension WebSessionController {
    static let profileRestrictionFields: Set<String> = [
        "maxContentRating", "maxAdvisoryAge", "requireAdvisoryAge", "requestsAllowed",
        "libraryRestrictionsEnabled", "allowedLibraryIDs", "maxPlaybackQuality", "excludedTags"
    ]

    /// The restriction members of a payload as a partial update. Absent fields
    /// stay unchanged and null removes a limit.
    static func profileRestrictions(from fields: [String: WebJSON]) throws -> ProfileUpdateBody {
        var body = ProfileUpdateBody()
        if let raw = fields["maxContentRating"] {
            let rating = try stringOrNull(raw, field: "maxContentRating")?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            body.maxContentRating = rating.isEmpty ? .clear : .value(rating)
        }
        if let raw = fields["maxAdvisoryAge"] {
            body.maxAdvisoryAge = try optionalInt(raw, field: "maxAdvisoryAge")
                .map { .value(max(1, min(21, $0))) } ?? .clear
        }
        if fields["requireAdvisoryAge"] != nil { body.requireAdvisoryAge = try boolField(fields, "requireAdvisoryAge") }
        if fields["requestsAllowed"] != nil { body.requestsAllowed = try boolField(fields, "requestsAllowed") }
        if fields["libraryRestrictionsEnabled"] != nil {
            body.libraryRestrictionsEnabled = try boolField(fields, "libraryRestrictionsEnabled")
        }
        if let raw = fields["allowedLibraryIDs"] {
            body.allowedLibraryIDs = unique(try stringArray(raw, field: "allowedLibraryIDs"))
        }
        if let raw = fields["maxPlaybackQuality"] {
            let quality = try stringOrNull(raw, field: "maxPlaybackQuality") ?? ""
            guard ["", "1080p", "2160p"].contains(quality) else {
                throw WebBridgeError.invalidPayload("\"maxPlaybackQuality\" must be 1080p, 2160p or null")
            }
            body.maxPlaybackQuality = quality.isEmpty ? .clear : .value(quality)
        }
        if let raw = fields["excludedTags"] {
            body.excludedTags = unique(try stringArray(raw, field: "excludedTags")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty })
        }
        return body
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    /// `profile.restrictions`: reads one household profile's restrictions for
    /// the editor, asking for the manager's PIN first when it is needed.
    func handleProfileRestrictions(_ payload: [String: WebJSON]?) async throws -> WebHouseholdRestrictions {
        let fields = try Self.requireObject(payload, allowed: ["profileID"])
        let profileID = try Self.stringField(fields, "profileID")
        guard let model = profileModel else { throw WebBridgeError(.internalError, "not on the profile picker") }
        let loaded = await model.loadRestrictions(of: profileID)
        reconcile()
        return WebHouseholdRestrictions(
            picker: profileState(model), profileID: profileID,
            restrictions: loaded.map { WebProfileRestrictions($0.record, support: $0.support) },
            libraries: loaded?.libraries.map { WebSettingsLibrary(id: $0.id, name: $0.name, type: $0.type) } ?? [])
    }
}
