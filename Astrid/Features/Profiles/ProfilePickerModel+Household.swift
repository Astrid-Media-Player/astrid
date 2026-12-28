//
//  ProfilePickerModel+Household.swift
//  Astrid
//

import Foundation
import Observation

/// One profile's restrictions, as the household manager may edit them.
nonisolated struct HouseholdRestrictions: Equatable, Sendable {
    let record: ProfileRecord
    let support: ProfileRestrictionSupport
    let libraries: [UserLibrary]
}

@MainActor
extension ProfilePickerModel {
    /// Reads the catalog once for the editor, or again after a signed image
    /// returns 404. A transient failure keeps any existing catalog.
    func loadProfilePhotoCatalog(force: Bool = false) async {
        guard farmProfilePhotosSupported else { return }
        if let profilePhotoCatalogTask {
            await profilePhotoCatalogTask.value
            return
        }
        guard force || profilePhotoCatalog == nil else { return }
        let task = Task {
            guard let credentials = await credentials(), !Task.isCancelled else { return }
            let manager = managerCredentials(accessToken: credentials.accessToken)
            let client = client
            let catalog = try? await ProfilePhotoCatalog.read { try await client.profilePhotoCatalog(manager) }
            if let catalog, !Task.isCancelled {
                profilePhotoCatalog = catalog
            }
        }
        profilePhotoCatalogTask = task
        await task.value
        if profilePhotoCatalogTask == task { profilePhotoCatalogTask = nil }
    }

    func applyProfileList(_ list: AccountProfileList) {
        farmProfilePhotosSupported = list.farmProfilePhotosSupported
        if !farmProfilePhotosSupported {
            profilePhotoCatalogTask?.cancel()
            profilePhotoCatalogTask = nil
            profilePhotoCatalog = nil
        }
        maxProfiles = list.maxProfiles
        profiles = list.profiles
    }

    /// Applies a partial profile edit (`updateProfile`) and refreshes the
    /// list. Returns whether the server accepted it; a refusal is reported
    /// through `errorMessage`.
    @discardableResult
    func updateProfile(
        _ profile: AccountProfile,
        name: String? = nil,
        isChild: Bool? = nil,
        pin: String? = nil,
        clearPIN: Bool = false,
        profilePhotoPreset: String?? = nil,
        restrictions: ProfileUpdateBody = ProfileUpdateBody()
    ) async -> Bool {
        guard !isUpdatingProfile else { return false }
        errorMessage = nil
        guard let credentials = await credentials() else {
            errorMessage = L10n.string("Your session has ended. Sign in again to choose a profile.")
            return false
        }
        // Editing a household profile is a manager action in Silo: a
        // PIN-locked primary profile must be verified first.
        guard !needsManagerPIN else {
            requestManagerPIN()
            return false
        }
        var changes = restrictions
        if let isChild { changes.isChild = isChild }
        if let profilePhotoPreset {
            // The API member is still named `avatar`; nil clears the photo.
            changes.avatar = profilePhotoPreset.map { .value("preset:\($0)") } ?? .clear
        }
        guard let body = makeUpdateBody(changes, name: name, pin: pin, clearPIN: clearPIN) else { return false }
        isUpdatingProfile = true
        defer { isUpdatingProfile = false }
        do {
            let record = try await client.updateProfile(
                profileID: profile.id, body: body, credentials: managerCredentials(accessToken: credentials.accessToken)
            )
            // The write is authoritative even if the subsequent list read fails.
            if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
                profiles[index] = profile.replacing(
                    name: record.name, profilePhotoURL: record.resolvedProfilePhotoURL(against: baseURL),
                    hasPIN: record.hasPIN, isChild: record.isChild, isUpload: record.avatarSource == "upload")
            }
            await reloadProfiles(credentials)
            // A changed PIN ends the tokens minted for the old one; forget a
            // cached token for this profile (and, if it is the manager, the
            // proof the next household write will need again).
            if clearPIN || pin != nil { profileTokens[profile.id] = nil }
            return true
        } catch {
            inputFailure = InputFailure(Self.describeWrite(
                error, fallback: L10n.string("The profile could not be saved. Check the server and try again.")
            ), refusedBy: error)
            return false
        }
    }

    /// Reads a profile's restrictions and the libraries it can be limited to.
    /// Nil when the manager's PIN is needed first, or when the read failed and
    /// `errorMessage` says why.
    func loadRestrictions(of profileID: String) async -> HouseholdRestrictions? {
        errorMessage = nil
        guard let credentials = await credentials() else {
            errorMessage = L10n.string("Your session has ended. Sign in again to choose a profile.")
            return nil
        }
        guard !needsManagerPIN else {
            requestManagerPIN()
            return nil
        }
        let manager = managerCredentials(accessToken: credentials.accessToken)
        do {
            async let household = client.household(manager)
            async let libraries = client.libraries(manager)
            let (collection, available) = try await (household, libraries)
            guard let record = collection.items.first(where: { $0.id == profileID }) else {
                errorMessage = L10n.string("That profile is no longer on this account.")
                return nil
            }
            return HouseholdRestrictions(
                record: record, support: collection.restrictionSupport, libraries: available)
        } catch {
            errorMessage = Self.describeWrite(
                error, fallback: L10n.string("The restrictions could not be loaded. Check the server and try again."))
            return nil
        }
    }

    /// Adds the name and PIN to a partial profile update, reporting a missing
    /// one through `errorMessage`. Returns nil when validation fails.
    func makeUpdateBody(
        _ changes: ProfileUpdateBody, name: String?, pin: String?, clearPIN: Bool
    ) -> ProfileUpdateBody? {
        var body = changes
        if let name {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                inputFailure = InputFailure(L10n.string("Enter a name for the profile."), fields: [.name])
                return nil
            }
            body.name = trimmed
        }
        if clearPIN {
            body.pin = .clear
        } else if let pin {
            let trimmed = pin.trimmingCharacters(in: .whitespacesAndNewlines)
            guard ProfilePINFormat.accepts(trimmed) else {
                inputFailure = .invalidPIN
                return nil
            }
            body.pin = .value(trimmed)
        }
        return body
    }

    /// Deletes a household profile (`deleteProfile`) and refreshes the list.
    /// Returns whether it was deleted; a refusal is reported through
    /// `errorMessage`.
    @discardableResult
    func deleteProfile(_ profile: AccountProfile) async -> Bool {
        guard canDeleteProfile(profile) else { return false }
        errorMessage = nil
        guard let credentials = await credentials() else {
            errorMessage = L10n.string("Your session has ended. Sign in again to choose a profile.")
            return false
        }
        guard !needsManagerPIN else {
            requestManagerPIN()
            return false
        }
        isUpdatingProfile = true
        defer { isUpdatingProfile = false }
        do {
            try await client.deleteProfile(
                profileID: profile.id, credentials: managerCredentials(accessToken: credentials.accessToken)
            )
            profiles.removeAll { $0.id == profile.id }
            await reloadProfiles(credentials)
            profileTokens[profile.id] = nil
            if unlocking == profile.id { cancelUnlock() }
            if activeProfileID == profile.id { activeProfileID = nil }
            return true
        } catch {
            errorMessage = Self.describeWrite(
                error, fallback: L10n.string("The profile could not be deleted. Check the server and try again."))
            return false
        }
    }

    /// Reloads the household list from the server, keeping the list on screen
    /// if the read fails (the write already succeeded).
    func reloadProfiles(_ credentials: ProfileCredentials) async {
        if let list = try? await client.profiles(credentials) {
            applyProfileList(list)
        }
    }

    /// A refused profile write, in the server's own terms where it gives
    /// them: the primary profile, a conflict, a rate limit, or the fallback.
    static func describeWrite(_ error: Error, fallback: String) -> String {
        if let apiError = error as? SiloAPIError, case .problem(let problem) = apiError {
            let guidance = problem.guidance
            if !guidance.isEmpty { return guidance }
            switch problem.status {
            case 403:
                return L10n.string("Only the household's primary profile can change these details.")
            case 404:
                return L10n.string("That profile is no longer on this account.")
            case 409:
                return L10n.string("The primary profile cannot be deleted, or that name is already in use.")
            case 429:
                return L10n.string("Too many attempts. Wait a moment, then try again.")
            case 503:
                return L10n.string("Another profile change is in progress. Try again in a moment.")
            default:
                return String(localized: "The server refused the request: \(problem.title).")
            }
        }
        return fallback
    }

    /// Enters a profile and remembers it.
    func enter(_ profile: AccountProfile) {
        rememberProfile(profile)
        activeProfileID = nil
        stage = .selected(profile)
    }

    /// Resumes the profile this server was last used with, if the profile list
    /// still holds it.
    ///
    /// Called after `load()` has the current list from the server, which is the
    /// only proof that the profile still exists: a profile deleted elsewhere,
    /// or one this account no longer holds, is simply absent from it. When the
    /// remembered profile cannot be resumed the screen says so and stays on the
    /// picker, rather than opening a page the server will refuse.
    func resumeRememberedProfile(_ profileID: String?) async {
        guard let profileID, stage == .choosing else { return }
        guard let profile = profiles.first(where: { $0.id == profileID }) else {
            restoredProfileNotice = L10n.string("The profile you were watching as is no longer on this server. Choose another one.")
            return
        }
        // A PIN-locked profile still needs its PIN for this session: the token
        // from a previous launch is bound to that session and is gone with it.
        await choose(profile)
        if profile.requiresUnlock, stage == .choosing {
            restoredProfileNotice = String(
                localized: "Welcome back. Enter the PIN for \(profile.name) to carry on."
            )
        }
    }

    /// Called once the screen has shown the notice, so it is not repeated.
    func clearRestoredProfileNotice() {
        restoredProfileNotice = nil
    }

    /// The `X-Profile-Token` for a profile, when it needed one.
    func profileToken(for profile: AccountProfile) -> String? {
        guard let token = profileTokens[profile.id]?.usableToken else {
            profileTokens[profile.id] = nil
            return nil
        }
        return token
    }

    /// What the chosen profile acts as: the session's base and token, plus the
    /// profile headers every profile-scoped read requires.
    ///
    /// Returns nil once the session has ended, so a screen never sends a
    /// credential the server already refused.
    func scope(for profile: AccountProfile) async -> ProfileScope? {
        guard let token = await accessToken() else { return nil }
        return ProfileScope(
            baseURL: baseURL,
            accessToken: token,
            profileID: profile.id,
            profileToken: profileToken(for: profile)
        )
    }

    /// Signs the account out from the picker.
    ///
    /// The button is disabled while this runs, because the session end is a
    /// round trip to the server, and a second press would start it twice. The
    /// screen behind the picker takes over once the session is gone.
    func signOut(openURL: @escaping @MainActor (URL) -> Void) async {
        guard !isSigningOut else { return }
        isSigningOut = true
        defer { isSigningOut = false }
        await endSession(openURL)
    }

    /// Goes back to the picker so someone else can watch.
    ///
    /// The account stays signed in: only the choice of profile changes. Every
    /// PIN proof is dropped, because someone else may be at the Mac now: a
    /// locked profile, and the primary profile's household changes, ask for
    /// their PIN again. Any half-finished PIN entry is cleared, so nobody
    /// returns to a stale prompt.
    ///
    /// The profile being left is remembered (`activeProfileID`) so the picker
    /// can mark the profile that is signed in with a quiet "Signed in" cue.
    func switchProfile() {
        if case .selected(let profile) = stage {
            activeProfileID = profile.id
        }
        cancelUnlock()
        profileTokens.removeAll()
        errorMessage = nil
        stage = .choosing
    }

    func credentials() async -> ProfileCredentials? {
        guard let token = await accessToken() else { return nil }
        return ProfileCredentials(baseURL: baseURL, accessToken: token)
    }

    /// A refused creation. Silo answers 409 both for a taken name and for a
    /// full household, so its own wording decides which is said.
    static func describeCreate(_ error: Error) -> String {
        if let apiError = error as? SiloAPIError, case .problem(let problem) = apiError {
            let guidance = problem.guidance
            if !guidance.isEmpty { return guidance }
            switch problem.status {
            case 409:
                return L10n.string("That name is already in use, or this account has no room for another profile.")
            case 422:
                return L10n.string("The server refused that profile.")
            default:
                return String(localized: "The server refused the request: \(problem.title).")
            }
        }
        return L10n.string("The profile could not be created. Check the server and try again.")
    }

    static func describe(_ error: Error) -> String {
        if let apiError = error as? SiloAPIError, case .problem(let problem) = apiError {
            switch problem.code {
            case "rate_limited":
                return L10n.string("Too many attempts. Wait a moment, then try again.")
            case "not_found":
                return L10n.string("That profile is no longer on this account.")
            default:
                return String(localized: "The server refused the request: \(problem.title).")
            }
        }
        return L10n.string("The profiles could not be loaded. Check the server and try again.")
    }
}
