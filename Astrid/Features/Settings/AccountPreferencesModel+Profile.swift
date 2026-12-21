//
//  AccountPreferencesModel+Profile.swift
//  Astrid
//
//  Writing the acting profile from the Settings page: display name, child
//  flag, preset profile photo, uploaded profile photo, clearing the profile
//  photo, and setting or clearing the PIN — each through `updateProfile` /
//  the profile photo routes and applied from the server's answer.
//

import Foundation

extension AccountPreferencesModel {
    /// Writes one partial profile update and adopts the profile the server
    /// answers with. Returns whether it was accepted.
    @discardableResult
    func updateProfile(_ body: ProfileUpdateBody) async -> Bool {
        guard let profile, !isUpdatingProfile else { return false }
        guard let reader = client as? any SettingsProfileReading else {
            profileError = L10n.string("This server doesn't support editing profiles here.")
            return false
        }
        guard let scope = await scopeProvider() else {
            profileError = LoadFailure(kind: .signedOut).message
            return false
        }
        isUpdatingProfile = true
        profileError = nil
        defer { isUpdatingProfile = false }
        do {
            let updated = try await reader.updateProfile(profileID: profile.id, body: body, scope)
            self.profile = updated
            return true
        } catch {
            profileError = Self.describeProfileFailure(error)
            return false
        }
    }

    /// Renames the acting profile (trimmed; the server trims and validates).
    @discardableResult
    func updateProfileName(_ name: String) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != profile?.name else { return false }
        return await updateProfile(ProfileUpdateBody(name: trimmed))
    }

    @discardableResult
    func setProfileChild(_ isChild: Bool) async -> Bool {
        guard isChild != profile?.isChild else { return false }
        return await updateProfile(ProfileUpdateBody(isChild: isChild))
    }

    /// Chooses a preset profile photo (`preset:<id>`), or clears the profile
    /// photo with nil.
    @discardableResult
    func setProfilePhotoPreset(_ presetID: String?) async -> Bool {
        let body = ProfileUpdateBody(avatar: presetID.map { .value("preset:\($0)") } ?? .clear)
        return await updateProfile(body)
    }

    /// Sets a new PIN, or clears it with nil. The contract refuses an empty
    /// string as a PIN, so a blank PIN input means "clear".
    @discardableResult
    func setProfilePIN(_ pin: String?) async -> Bool {
        let trimmed = pin?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            guard profile?.hasPIN == true else { return true }
            return await updateProfile(ProfileUpdateBody(pin: .clear))
        }
        return await updateProfile(ProfileUpdateBody(pin: .value(trimmed)))
    }

    /// Sets or clears the content-rating ceiling (`max_content_rating`):
    /// empty clears it.
    @discardableResult
    func setProfileMaxContentRating(_ rating: String) async -> Bool {
        let trimmed = rating.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != profile?.maxContentRating else { return false }
        return await updateProfile(ProfileUpdateBody(
            maxContentRating: trimmed.isEmpty ? .clear : .value(trimmed)
        ))
    }

    /// Sets or clears the advisory-age limit (`max_advisory_age`, 1–21; nil
    /// removes it).
    @discardableResult
    func setProfileMaxAdvisoryAge(_ age: Int?) async -> Bool {
        let value = age.map { max(1, min(21, $0)) }
        guard value != profile?.maxAdvisoryAge else { return false }
        return await updateProfile(ProfileUpdateBody(
            maxAdvisoryAge: value.map { .value($0) } ?? .clear
        ))
    }

    @discardableResult
    func setProfileRequireAdvisoryAge(_ required: Bool) async -> Bool {
        guard required != profile?.requireAdvisoryAge else { return false }
        return await updateProfile(ProfileUpdateBody(requireAdvisoryAge: required))
    }

    @discardableResult
    func setProfileRequestsAllowed(_ allowed: Bool) async -> Bool {
        guard allowed != profile?.requestsAllowed else { return false }
        return await updateProfile(ProfileUpdateBody(requestsAllowed: allowed))
    }

    /// Enables or disables the profile's library restrictions. Turning them
    /// on with no libraries selected allows none; the server enforces the
    /// allowlist either way.
    @discardableResult
    func setProfileLibraryRestrictions(enabled: Bool) async -> Bool {
        guard enabled != profile?.libraryRestrictionsEnabled else { return false }
        return await updateProfile(ProfileUpdateBody(libraryRestrictionsEnabled: enabled))
    }

    /// Replaces the profile's library allowlist (`allowed_library_ids`).
    @discardableResult
    func setProfileAllowedLibraries(_ ids: [String]) async -> Bool {
        var seen = Set<String>()
        let unique = ids.filter { seen.insert($0).inserted }
        guard unique != profile?.allowedLibraryIDs else { return false }
        return await updateProfile(ProfileUpdateBody(allowedLibraryIDs: unique))
    }

    /// Uploads a photo as the profile's profile photo (`uploadProfileAvatar`
    /// in the API).
    @discardableResult
    func uploadProfilePhoto(data: Data, filename: String, contentType: String) async -> Bool {
        guard let profile, !isUpdatingProfile else { return false }
        guard let reader = client as? any SettingsProfileReading else {
            profileError = L10n.string("This server doesn't support profile photo uploads.")
            return false
        }
        guard let scope = await scopeProvider() else {
            profileError = LoadFailure(kind: .signedOut).message
            return false
        }
        isUpdatingProfile = true
        profileError = nil
        defer { isUpdatingProfile = false }
        do {
            let updated = try await reader.uploadProfileAvatar(
                profileID: profile.id, data: data, filename: filename, contentType: contentType, scope)
            self.profile = updated
            return true
        } catch {
            profileError = Self.describeProfileFailure(error)
            return false
        }
    }

    /// Removes the uploaded profile photo (`deleteProfileAvatar` in the API);
    /// a preset profile photo is left as is by the server.
    @discardableResult
    func removeUploadedProfilePhoto() async -> Bool {
        guard let profile, profile.avatarSource == "upload", !isUpdatingProfile else { return false }
        guard let reader = client as? any SettingsProfileReading else { return false }
        guard let scope = await scopeProvider() else {
            profileError = LoadFailure(kind: .signedOut).message
            return false
        }
        isUpdatingProfile = true
        profileError = nil
        defer { isUpdatingProfile = false }
        do {
            try await reader.deleteProfileAvatar(profileID: profile.id, scope)
            // The delete answers 204; re-read the list for the profile's new
            // profile photo fields without blocking on more than that.
            if let collection = try? await reader.profileCollection(scope),
               let fresh = collection.items.first(where: { $0.id == profile.id }) {
                self.profile = fresh
            }
            return true
        } catch {
            profileError = Self.describeProfileFailure(error)
            return false
        }
    }

    /// The server's own explanation for a refused profile write (a validation
    /// problem names the field; a conflict or rate limit says what happened).
    nonisolated static func describeProfileFailure(_ error: Error) -> String {
        if case .problem(let problem) = error as? SiloAPIError {
            let explanation = problem.explanation
            if !explanation.isEmpty { return explanation }
            switch problem.status {
            case 403:
                return L10n.string("Only the household's primary profile can change these details.")
            case 409:
                return L10n.string("That conflicts with another change. Try again.")
            case 429:
                return L10n.string("Too many attempts. Wait a moment, then try again.")
            default:
                return problem.title
            }
        }
        return LoadFailure.describe(error).message
    }
}
