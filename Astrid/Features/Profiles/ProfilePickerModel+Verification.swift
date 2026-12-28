//
//  ProfilePickerModel+Verification.swift
//  Astrid
//
//  What happens when Silo stops accepting a profile's PIN proof.
//

import Foundation

extension ProfilePickerModel {
    /// Drops a refused proof and, when it was the acting profile's, asks for
    /// the PIN again. Other profiles keep their proofs: Silo binds each one to
    /// its own profile's PIN. Returns whether the acting profile was locked.
    @discardableResult
    func verificationRefused(_ refusal: ProfileVerificationRefusal) -> Bool {
        // A request sent before the PIN was entered again can still answer.
        guard refusal.isFrom(server: baseURL),
              profileTokens[refusal.profileID]?.usableToken == refusal.profileToken else { return false }
        if renewingVerificationOf == refusal.profileID {
            refusedDuringRenewal = true
            return false
        }
        profileTokens[refusal.profileID] = nil
        guard case .selected(let acting) = stage, acting.id == refusal.profileID else { return false }
        lock(acting)
        return true
    }

    /// Runs a PIN change made in Settings, then proves the new PIN so whoever
    /// just typed it is not asked for it again.
    func renewingVerification(pin: String?, change: () async -> Bool) async -> Bool {
        guard case .selected(let acting) = stage else { return await change() }
        renewingVerificationOf = acting.id
        refusedDuringRenewal = false
        let changed = await change()
        let verification = changed ? await proof(of: pin, for: acting) : nil
        renewingVerificationOf = nil
        // Someone may have switched profile meanwhile, which drops every proof.
        guard case .selected(let current) = stage, current.id == acting.id else { return changed }
        if changed {
            profileTokens[acting.id] = verification
            if pin != nil, verification?.usableToken == nil { lock(current) }
        } else if refusedDuringRenewal {
            profileTokens[acting.id] = nil
            lock(current)
        }
        return changed
    }

    private func proof(of pin: String?, for profile: AccountProfile) async -> ProfilePINVerification? {
        guard let pin, let credentials = await credentials() else { return nil }
        return try? await client.verifyPIN(profileID: profile.id, pin: pin, credentials: credentials)
    }

    /// Returns to the picker with this profile's PIN entry open. The profile
    /// is marked locked because its first PIN may have been set elsewhere.
    private func lock(_ profile: AccountProfile) {
        cancelUnlock()
        profiles = profiles.map {
            $0.id == profile.id ? $0.replacing(
                name: $0.name, profilePhotoURL: $0.avatarURL, hasPIN: true, isChild: $0.isChild, isUpload: $0.isUpload)
                : $0
        }
        activeProfileID = profile.id
        errorMessage = nil
        unlocking = profile.id
        restoredProfileNotice = String(localized: "Silo needs the PIN for \(profile.name) again. Enter it to carry on.")
        stage = .choosing
    }
}
