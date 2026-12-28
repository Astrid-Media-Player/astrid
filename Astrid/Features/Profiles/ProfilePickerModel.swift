//
//  ProfilePickerModel.swift
//  Astrid
//

import Foundation
import Observation

/// Drives the profile picker shown once someone is signed in.
///
/// The screen is "welcome, <name>" and the household's profiles; choosing one
/// selects it for the session. A PIN-locked profile asks for its PIN on its own
/// card, and only an accepted PIN lets that profile be chosen.
@MainActor
@Observable
final class ProfilePickerModel {
    enum Stage: Equatable {
        /// Reading the house' profiles.
        case loading
        /// The profiles are on screen.
        case choosing
        /// A profile was chosen.
        case selected(AccountProfile)
    }

    var stage: Stage = .loading
    @ObservationIgnored lazy var photoCache = ProfilePhotoCache(server: baseURL)
    @ObservationIgnored var onProfilesChanged: (() -> Void)?
    var profiles: [AccountProfile] = [] {
        didSet { if !serverUnreachable { onProfilesChanged?() } }
    }
    /// Why the last action failed, with the fields to correct.
    var inputFailure: InputFailure?
    /// Setting a message alone reports a failure of the whole form.
    var errorMessage: String? {
        get { inputFailure?.message }
        set { inputFailure = newValue.map { InputFailure($0) } }
    }
    /// `max_profiles`: how many profiles the account may hold, when the server
    /// reported one. Absent means unknown; the server stays the check.
    var maxProfiles: Int?
    /// True while a new profile is being created.
    var isCreatingProfile = false
    /// True while a profile is being edited or deleted.
    var isUpdatingProfile = false
    /// The server's preset profile photos, refreshed if a signed image expires.
    var profilePhotoCatalog: ProfilePhotoCatalog?
    var farmProfilePhotosSupported = false
    @ObservationIgnored var profilePhotoCatalogTask: Task<Void, Never>?

    /// The profile whose PIN is being entered, and what has been typed.
    var unlocking: String?
    /// The PIN as typed. Astrid's profiles have four-digit PINs, so anything
    /// else is dropped as it arrives rather than sent and refused: a field that
    /// accepted six characters would make the mistake the server's to report.
    /// Set through ``pinEntry``'s setter, which keeps it to four digits.
    var pinEntry: String = ""
    @ObservationIgnored private var verificationID = UUID()
    var isCheckingPIN = false

    private func invalidateVerification() {
        verificationID = UUID()
        isCheckingPIN = false
        isCheckingManagerPIN = false
    }
    /// Set when the server refused a PIN, so the card can say so.
    var pinRejected = false

    /// The account displayed in the welcome line.
    let accountName: String
    /// Resolves a relative profile photo path against the saved server.
    let baseURL: URL

    @ObservationIgnored let client: any ProfileListing
    @ObservationIgnored let accessToken: @MainActor () async -> String?
    /// Ends the session. Supplied by the screen that owns it, so signing out
    /// from the picker runs exactly the same path as signing out from the
    /// signed-in screen: the provider's end-session page, the server, the
    /// Keychain, in that order. The closure receives the action that opens the
    /// provider's page, so this model never opens a browser itself.
    @ObservationIgnored let endSession: @MainActor (@escaping @MainActor (URL) -> Void) async -> Void
    /// The token minted for a PIN-locked profile, kept for the session.
    @ObservationIgnored var profileTokens: [String: ProfilePINVerification] = [:]
    /// The profile whose PIN Settings is changing, and whether Silo refused
    /// its old proof meanwhile.
    @ObservationIgnored var renewingVerificationOf: String?
    @ObservationIgnored var refusedDuringRenewal = false
    /// Writes down the profile now chosen, so the next launch can resume it.
    @ObservationIgnored let rememberProfile: @MainActor (AccountProfile) -> Void
    /// The profile this Mac was last watching as on the server, when one is
    /// remembered. Used only when the server cannot be reached at launch, so
    /// the person lands on that profile's Home (with the connection screen)
    /// instead of an empty profile picker. A PIN-locked profile is never
    /// entered this way.
    @ObservationIgnored var offlineRememberedProfile: AccountProfile?
    /// The profile a launch tried to resume, and why it could not be resumed.
    /// Cleared once the screen has said so.
    var restoredProfileNotice: String?
    var isSigningOut = false

    init(
        client: any ProfileListing,
        baseURL: URL,
        accountName: String,
        accessToken: @escaping @MainActor () async -> String?,
        endSession: @escaping @MainActor (@escaping @MainActor (URL) -> Void) async -> Void,
        rememberProfile: @escaping @MainActor (AccountProfile) -> Void = { _ in },
        rememberedProfile: AccountProfile? = nil
    ) {
        self.client = client
        self.baseURL = baseURL
        self.accountName = accountName
        self.accessToken = accessToken
        self.endSession = endSession
        self.rememberProfile = rememberProfile
        offlineRememberedProfile = rememberedProfile
    }

    /// The profile the picker is asking a PIN for, when one is.
    var unlockingProfile: AccountProfile? {
        unlocking.flatMap { id in profiles.first { $0.id == id } }
    }

    /// Applies the details the server confirmed for the profile the person is
    /// watching as (the Settings page writes the same record), so every screen
    /// that reads the acting profile sees the change. Returns whether the
    /// profile changed.
    @discardableResult
    func updateActingProfile(
        name: String, profilePhotoURL: URL?, hasPIN: Bool, isChild: Bool, isUpload: Bool = false
    ) -> Bool {
        guard case .selected(let selected) = stage else { return false }
        let updated = selected.replacing(
            name: name, profilePhotoURL: profilePhotoURL, hasPIN: hasPIN, isChild: isChild, isUpload: isUpload)
        guard updated != selected else { return false }
        profiles = profiles.map { $0.id == updated.id ? updated : $0 }
        stage = .selected(updated)
        return true
    }

    /// The account's primary profile — the household manager Silo requires
    /// for creating, editing and deleting profiles once there is more than
    /// one. Nil only when the list has not been read or is empty.
    var primaryProfile: AccountProfile? {
        profiles.first(where: \.isPrimary)
    }

    /// The PIN the manager prompt is asking for: the primary profile, when it
    /// has a PIN this session has not verified yet and a household write needs
    /// it. Set while the prompt is up; cleared once verified or dismissed.
    var managerPINProfile: AccountProfile?
    /// True while the manager PIN just entered is being checked.
    var isCheckingManagerPIN = false
    /// Set when the server refused the manager PIN, so the prompt can say so.
    var managerPINRejected = false

    /// Whether a household write needs the primary profile's PIN before it
    /// can be sent: the primary has a PIN and this session holds no proof of
    /// it yet.
    var needsManagerPIN: Bool {
        guard let primary = primaryProfile, primary.hasPIN else { return false }
        return profileToken(for: primary) == nil
    }

    /// The credentials a household write acts with: the account token plus
    /// the primary profile's `X-Profile-Id` (and its `X-Profile-Token` once
    /// verified). With no primary profile (an account whose first profile is
    /// still to be created) it stays account-level, which the server allows
    /// for that first-profile bootstrap.
    func managerCredentials(accessToken: String) -> ProfileCredentials {
        guard let primary = primaryProfile else {
            return ProfileCredentials(baseURL: baseURL, accessToken: accessToken)
        }
        return ProfileCredentials(
            baseURL: baseURL,
            accessToken: accessToken,
            profileID: primary.id,
            profileToken: profileToken(for: primary)
        )
    }

    /// Asks for the primary profile's PIN before a household write. The prompt
    /// carries the primary's profile so the screen can name it.
    func requestManagerPIN() {
        guard needsManagerPIN, let primary = primaryProfile else { return }
        managerPINProfile = primary
        invalidateVerification()
        managerPINRejected = false
        pinEntry = ""
    }

    /// Dismisses the manager PIN prompt without verifying.
    func cancelManagerPIN() {
        invalidateVerification()
        errorMessage = nil
        managerPINProfile = nil
        managerPINRejected = false
        pinEntry = ""
    }

    /// Takes what was typed into the manager PIN field, keeping the digits.
    func updateManagerPIN(_ typed: String) {
        pinEntry = String(typed.filter(\.isNumber).prefix(Self.pinLength))
    }

    /// Whether enough has been typed to check the manager PIN.
    var canSubmitManagerPIN: Bool { pinEntry.count == Self.pinLength && !isCheckingManagerPIN }

    /// The profile list read in flight, so a second caller waits for it.
    /// The profile the session is currently signed in as while the picker is
    /// showing: the one left behind by ``switchProfile()``. Cleared as soon as
    /// another profile is entered, and when that profile is deleted.
    var activeProfileID: String?
    private(set) var listLoadFailed = false
    private(set) var serverUnreachable = false
    @ObservationIgnored var loadTask: Task<Void, Never>?

    /// Reads the profiles. Safe to call again after a failure, and when the
    /// picker screen asks while the session's own read is already running:
    /// the second caller waits for that read rather than seeing an empty
    /// loading state.
    func load() async {
        if let loadTask {
            await loadTask.value
            return
        }
        guard stage == .loading || listLoadFailed else { return }
        stage = .loading
        errorMessage = nil
        listLoadFailed = false
        serverUnreachable = false
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performLoad()
        }
        loadTask = task
        await task.value
        if loadTask == task {
            loadTask = nil
        }
    }

    func performLoad() async {
        guard let credentials = await credentials() else {
            listLoadFailed = true
            stage = .choosing
            errorMessage = L10n.string("Your session has ended. Sign in again to choose a profile.")
            return
        }
        do {
            let list = try await client.profiles(credentials)
            applyProfileList(list)
            stage = .choosing
            if profiles.isEmpty {
                errorMessage = L10n.string("This account has no profiles yet.")
            }
        } catch {
            // The server could not be reached at launch: open the remembered
            // profile's Home directly (the connection banner
            // takes over) instead of an empty picker. The server's own profile
            // list replaces it once the connection is back.
            serverUnreachable = SiloTransportFailure.isUnreachable(error)
            if serverUnreachable,
               let remembered = offlineRememberedProfile,
               !remembered.requiresUnlock {
                profiles = [remembered]
                maxProfiles = nil
                errorMessage = nil
                stage = .selected(remembered)
                return
            }
            listLoadFailed = true
            stage = .choosing
            errorMessage = Self.describe(error)
        }
    }

    /// Re-reads the household profiles in the background (after the server
    /// comes back while a remembered profile was entered offline). Keeps the
    /// current stage; the list is there for a later profile switch.
    func refreshProfilesInBackground() async {
        let original = profiles
        guard let credentials = await credentials() else { return }
        if let list = try? await client.profiles(credentials), profiles == original {
            serverUnreachable = false
            applyProfileList(list)
            guard case .selected(let previous) = stage else { return }
            guard let current = profiles.first(where: { $0.id == previous.id }) else {
                stage = .choosing
                await resumeRememberedProfile(previous.id)
                return
            }
            if current.requiresUnlock, profileToken(for: current) == nil {
                stage = .choosing
                await choose(current)
            } else if current != previous {
                stage = .selected(current)
            }
        }
    }

    /// Choosing a profile: straight in when it has no PIN, otherwise its card
    /// asks for the PIN.
    func choose(_ profile: AccountProfile) async {
        invalidateVerification()
        errorMessage = nil
        guard profile.requiresUnlock, profileToken(for: profile) == nil else {
            enter(profile)
            return
        }
        unlocking = profile.id
        pinEntry = ""
        pinRejected = false
    }

    /// Takes what was typed into the PIN field, keeping the four digits.
    func updatePIN(_ typed: String) {
        pinEntry = String(typed.filter(\.isNumber).prefix(Self.pinLength))
    }

    static let pinLength = ProfilePINFormat.length

    /// Whether enough has been typed to check.
    var canSubmitPIN: Bool { pinEntry.count == Self.pinLength && !isCheckingPIN }

    func cancelUnlock() {
        invalidateVerification()
        errorMessage = nil
        unlocking = nil
        pinEntry = ""
        pinRejected = false
    }

    /// Checks the typed PIN. A wrong PIN is shown on the card and can be tried
    /// again; it does not end the sign-in.
    func submitPIN() async {
        guard let profile = unlockingProfile, !isCheckingPIN else { return }
        guard pinEntry.count == Self.pinLength else { return }
        let attempt = UUID()
        verificationID = attempt
        let pin = pinEntry
        isCheckingPIN = true
        pinRejected = false
        errorMessage = nil
        defer {
            if verificationID == attempt {
                isCheckingPIN = false
                pinEntry = ""
            }
        }
        let current = await credentials()
        guard verificationID == attempt, !Task.isCancelled else { return }
        guard let credentials = current else {
            errorMessage = L10n.string("Your session has ended. Sign in again to choose a profile.")
            return
        }
        do {
            let verification = try await client.verifyPIN(
                profileID: profile.id, pin: pin, credentials: credentials
            )
            guard verificationID == attempt, !Task.isCancelled else { return }
            guard verification.usableToken != nil else {
                pinRejected = true
                pinEntry = ""
                return
            }
            profileTokens[profile.id] = verification
            unlocking = nil
            pinEntry = ""
            pinRejected = false
            enter(profile)
        } catch {
            guard verificationID == attempt, !Task.isCancelled else { return }
            // A refused PIN comes back as 200 with valid=false; anything that
            // throws is a real failure and is shown as one.
            errorMessage = Self.describe(error)
        }
    }

    /// Whether a new profile may be offered: the household is under its limit
    /// (or the server did not report one).
    var canCreateProfile: Bool {
        guard !listLoadFailed, stage != .loading else { return false }
        guard let maxProfiles else { return true }
        return profiles.count < maxProfiles
    }

    /// Whether a profile may be deleted: the server's primary profile can
    /// never be deleted, and the household keeps at least one profile.
    func canDeleteProfile(_ profile: AccountProfile) -> Bool {
        !profile.isPrimary && profiles.count > 1 && !isUpdatingProfile
    }

    /// Creates a household profile (`createProfile`) with its name and whether
    /// it is a child profile, then reads the list again so the new profile
    /// lands in the same order the server puts it in. Returns whether it was
    /// created; a refusal is reported through `errorMessage`.
    @discardableResult
    func createProfile(name rawName: String, isChild: Bool) async -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !listLoadFailed, !name.isEmpty, !isCreatingProfile else { return false }
        errorMessage = nil
        guard let credentials = await credentials() else {
            errorMessage = L10n.string("Your session has ended. Sign in again to choose a profile.")
            return false
        }
        // Adding a profile after the first is a manager action in Silo: the
        // request must act as the primary profile, verified by its PIN when
        // it has one.
        guard !needsManagerPIN else {
            requestManagerPIN()
            return false
        }
        isCreatingProfile = true
        defer { isCreatingProfile = false }
        do {
            _ = try await client.createProfile(
                name: name, isChild: isChild, credentials: managerCredentials(accessToken: credentials.accessToken)
            )
            if let list = try? await client.profiles(credentials) {
                applyProfileList(list)
            } else {
                let list = try await client.profiles(credentials)
                applyProfileList(list)
            }
            return true
        } catch {
            inputFailure = InputFailure(Self.describeCreate(error), refusedBy: error)
            return false
        }
    }

}

extension ProfilePickerModel {
    /// Checks the primary profile's PIN through `verifyProfilePIN` and keeps
    /// the proof for this session's household writes. A wrong PIN is shown and
    /// can be tried again. Returns whether it was accepted.
    @discardableResult
    func submitManagerPIN() async -> Bool {
        guard let primary = managerPINProfile, !isCheckingManagerPIN, pinEntry.count == Self.pinLength else {
            return false
        }
        let attempt = UUID()
        verificationID = attempt
        let pin = pinEntry
        isCheckingManagerPIN = true
        managerPINRejected = false
        errorMessage = nil
        defer {
            if verificationID == attempt {
                isCheckingManagerPIN = false
                pinEntry = ""
            }
        }
        let current = await credentials()
        guard verificationID == attempt, !Task.isCancelled else { return false }
        guard let credentials = current else {
            errorMessage = L10n.string("Your session has ended. Sign in again to choose a profile.")
            return false
        }
        do {
            let verification = try await client.verifyPIN(
                profileID: primary.id, pin: pin, credentials: credentials
            )
            guard verificationID == attempt, !Task.isCancelled else { return false }
            guard verification.usableToken != nil else {
                managerPINRejected = true
                pinEntry = ""
                return false
            }
            profileTokens[primary.id] = verification
            managerPINProfile = nil
            managerPINRejected = false
            pinEntry = ""
            return true
        } catch {
            guard verificationID == attempt, !Task.isCancelled else { return false }
            errorMessage = Self.describe(error)
            return false
        }
    }
}
