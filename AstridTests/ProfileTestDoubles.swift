//
//  ProfileTestDoubles.swift
//  AstridTests
//

import Foundation

@testable import Astrid

/// The official fixtures.
enum ProfileFixture {
    /// `list_profiles_ok.json`.
    static let listProfiles = Data(#"""
    {
      "items": [
        {
          "id": "p-owner",
          "name": "Laura",
          "avatar": "preset:farm-cow",
          "avatar_url": "/profile-avatars/farm-cow.png",
          "avatar_source": "preset",
          "has_pin": false,
          "is_child": false,
          "is_primary": true,
          "max_content_rating": "",
          "max_advisory_age": null,
          "require_advisory_age": false,
          "requests_allowed": true,
          "quality_preference": "auto",
          "language": "en",
          "preferred_metadata_language": "",
          "subtitle_language": "",
          "subtitle_mode": "auto",
          "auto_skip_intro": true,
          "auto_skip_credits": false,
          "auto_skip_recap": false,
          "auto_play_next_preview": false,
          "show_forced_subtitles": false,
          "library_restrictions_enabled": false,
          "allowed_library_ids": ["3"],
          "max_playback_quality": "1080p",
          "created_at": "2026-01-02T03:04:05.000Z",
          "updated_at": "2026-01-02T03:04:05.000Z"
        }
      ],
      "avatar_upload_enabled": false,
      "max_advisory_age_supported": true,
      "require_advisory_age_supported": true,
      "requests_allowed_supported": true,
      "farm_avatars_supported": true
    }
    """#.utf8)

    /// `verify_profile_pin_ok.json`.
    static let pinAccepted = Data(#"""
    {"valid": true, "profile_token": "pvt_fixture", "expires_at": "2026-01-02T15:04:05.678Z"}
    """#.utf8)

    /// `verify_profile_pin_wrong.json`.
    static let pinRefused = Data(#"""
    {"valid": false, "expires_at": null}
    """#.utf8)
}

/// A stand-in for the profile operations.
final class ProfileStub: ProfileListing, @unchecked Sendable {
    static let lockedChild = AccountProfile(
        id: "p-child", name: "Sam", avatarURL: nil, hasPIN: true, isChild: true, isPrimary: false
    )

    private var listed: [AccountProfile]
    private let maxProfiles: Int?
    private let pinValid: Bool
    /// What `createProfile` was called with, and the created profile it answers.
    private(set) var created: (name: String, isChild: Bool)?
    /// The credentials each household write was sent with.
    private(set) var createCredentials: ProfileCredentials?
    private(set) var updateCredentials: ProfileCredentials?
    private(set) var deleteCredentials: ProfileCredentials?
    private(set) var verifyPINCalls: [String] = []
    var verifyPINValid: Bool
    var createFailure: Error?
    var nextCreatedID = "p-new"
    var farmProfilePhotosSupported = false

    init(profiles: [AccountProfile]? = nil, pinValid: Bool = true, maxProfiles: Int? = nil) {
        listed = profiles ?? [Self.lockedChild]
        self.maxProfiles = maxProfiles
        self.pinValid = pinValid
        self.verifyPINValid = pinValid
    }

    func profiles(_ credentials: ProfileCredentials) async throws -> AccountProfileList {
        AccountProfileList(
            profiles: listed, maxProfiles: maxProfiles, farmProfilePhotosSupported: farmProfilePhotosSupported)
    }

    func createProfile(
        name: String, isChild: Bool, credentials: ProfileCredentials
    ) async throws -> AccountProfile {
        created = (name, isChild)
        createCredentials = credentials
        if let createFailure { throw createFailure }
        let profile = AccountProfile(
            id: nextCreatedID, name: name, avatarURL: nil, hasPIN: false, isChild: isChild, isPrimary: false
        )
        listed.append(profile)
        return profile
    }

    func verifyPIN(
        profileID: String,
        pin: String,
        credentials: ProfileCredentials
    ) async throws -> ProfilePINVerification {
        verifyPINCalls.append(profileID)
        let accepted = verifyPINValid
        return ProfilePINVerification(
            valid: accepted,
            profileToken: accepted ? "pvt_test" : nil,
            expiresAt: nil
        )
    }

    // MARK: Editing and deletion

    private(set) var lastUpdate: (profileID: String, body: ProfileUpdateBody)?
    private(set) var deleted: [String] = []
    var updateFailure: Error?
    var deleteFailure: Error?
    var catalog = ProfilePhotoCatalog(categories: [])
    var catalogFailure: SiloAPIError?
    private(set) var catalogReads = 0

    func profilePhotoCatalog(_ credentials: ProfileCredentials) async throws -> ProfilePhotoCatalog {
        catalogReads += 1
        if let catalogFailure { throw catalogFailure }
        return catalog
    }

    var household = ProfileCollection(items: [])
    var libraries: [UserLibrary] = []
    private(set) var householdCredentials: ProfileCredentials?

    func household(_ credentials: ProfileCredentials) async throws -> ProfileCollection {
        householdCredentials = credentials
        return household
    }

    func libraries(_ credentials: ProfileCredentials) async throws -> [UserLibrary] { libraries }

    func updateProfile(
        profileID: String, body: ProfileUpdateBody, credentials: ProfileCredentials
    ) async throws -> ProfileRecord {
        lastUpdate = (profileID, body)
        updateCredentials = credentials
        if let updateFailure { throw updateFailure }
        guard let index = listed.firstIndex(where: { $0.id == profileID }) else {
            throw SiloAPIError.problem(SiloProblem(
                type: "https://siloserver.org/docs/api/v2/problems/not_found",
                title: "Not Found", status: 404, detail: "", instance: ""
            ))
        }
        let current = listed[index]
        var pin = current.hasPIN
        switch body.pin {
        case .omit: break
        case .clear: pin = false
        case .value: pin = true
        }
        let updated = AccountProfile(
            id: current.id, name: body.name ?? current.name, avatarURL: current.avatarURL,
            hasPIN: pin, isChild: body.isChild ?? current.isChild, isPrimary: current.isPrimary
        )
        listed[index] = updated
        return ProfileRecord(
            id: updated.id, name: updated.name, hasPIN: updated.hasPIN, isChild: updated.isChild,
            isPrimary: updated.isPrimary, avatar: "", avatarSource: "none", avatarURL: nil
        )
    }

    func deleteProfile(profileID: String, credentials: ProfileCredentials) async throws {
        deleteCredentials = credentials
        if let deleteFailure { throw deleteFailure }
        deleted.append(profileID)
        listed.removeAll { $0.id == profileID }
    }
}

/// Records that the picker asked the session to end, and what opened.
actor SignOutProbe {
    private(set) var didEnd = false
    private(set) var opened: URL?

    func record() { didEnd = true }
    func recordOpened(_ url: URL) { opened = url }
}
