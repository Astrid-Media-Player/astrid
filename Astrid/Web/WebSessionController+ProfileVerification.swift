//
//  WebSessionController+ProfileVerification.swift
//  Astrid
//
//  Leaves a profile whose PIN proof Silo no longer accepts, and keeps the
//  proof current when the PIN is changed here.
//

import Foundation

extension WebSessionController {
    func observeProfileVerification() {
        verificationObserver = NotificationCenter.default.addObserver(
            forName: .astridProfileVerificationRefused, object: nil, queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, let refusal = notification.object as? ProfileVerificationRefusal,
                      self.profileModel?.verificationRefused(refusal) == true else { return }
                self.reconcile()
            }
        }
    }

    /// Silo ends the profile's proof when its PIN changes, so the session
    /// proves the new PIN as part of changing it.
    func setProfilePIN(_ pin: String?, in model: AccountPreferencesModel) async -> Bool {
        guard let profileModel, case .selected(let acting) = profileModel.stage,
              acting.id == model.profile?.id else { return await model.setProfilePIN(pin) }
        let trimmed = pin?.trimmingCharacters(in: .whitespacesAndNewlines)
        let changed = await profileModel.renewingVerification(pin: trimmed?.isEmpty == false ? trimmed : nil) {
            await model.setProfilePIN(pin)
        }
        reconcile()
        return changed
    }
}
