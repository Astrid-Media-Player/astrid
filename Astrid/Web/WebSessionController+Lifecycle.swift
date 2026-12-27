//
//  WebSessionController+Lifecycle.swift
//  Astrid
//
//  The session controller's teardown (`stop()`), boot, snapshot and event
//  emitters. Kept apart from WebSessionController.swift so that file stays
//  within the lint file-length and type-body limits.
//

import AppKit
import Foundation
import Observation
import SwiftData

extension WebSessionController {

    /// Tears the controller down (removes observers, stops playback) when the
    /// hosted window closes.
    func stop() {
        serverDraft?.stop()
        connectionModel?.stop()
        signInModel?.detach()
        signInModel = nil
        clearPageCaches()
        if let observer = redirectObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        redirectObserver = nil
        if let observer = commandObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        commandObserver = nil
        if let observer = verificationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        verificationObserver = nil
        stopObservingLanguage()
        stopObservingSeasonalDate()
        stopDownloadStorageAccess()
        interruption.removeLifecycleObservers()
        stopObservingWake()
        interruption.monitor?.stop()
        interruption.isWatchingAvailability = false
        playback.stop()
        webRuntimeStatus = WebRuntimeDiagnosticStatus()
        if AstridDiagnosticHub.shared.controller === self {
            AstridDiagnosticHub.shared.controller = nil
        }
    }

    /// The player asked to open its title's page. Title pages need the server,
    /// so during an outage the player stays as it is.
    func openItemFromPlayer(_ itemID: String) {
        guard !isServerUnavailable else { return }
        playback.minimise()
        emitNavigation(itemID)
    }

    /// Asks the frontend to navigate to a title.
    func emitNavigation(_ itemID: String) {
        emitEvent(WebBridgeEvents.navigation, WebNavigation(itemID: itemID))
    }

    /// Remembers the acting profile for an offline launch and updates the
    /// saved server's last profile.
    func rememberProfile(_ profile: AccountProfile) {
        let previousRemembered = savedServer?.rememberedProfileID
        savedServer?.rememberedProfileID = profile.id
        let key = rememberedProfileServerKey
        do {
            let servers = try modelContext.fetch(FetchDescriptor<SavedServer>())
            for record in servers where record.addressKey == key || record.baseURL == savedServer?.baseURL.absoluteString {
                record.lastProfileID = profile.id
            }
            if modelContext.hasChanges,
               !modelContext.saveReportingFailure(
                   operation: "rememberProfile",
                   storeURL: AstridPersistence.storeURL(for: modelContext.container)) {
                savedServer?.rememberedProfileID = previousRemembered
            }
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "rememberProfile.fetch",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
        }
        // The profile's public description is kept for an offline launch: its
        // Home opens with the connection screen instead of an empty picker.
        rememberedProfiles.save(profile, forServerKey: rememberedProfileServerKey)
    }

    /// Drop the remembered profile when its session ends, so another account
    /// signing in on this server cannot inherit it.
    func forgetRememberedProfile() {
        let key = rememberedProfileServerKey
        rememberedProfiles.remove(forServerKey: key)
        savedServer?.rememberedProfileID = nil
        do {
            let servers = try modelContext.fetch(FetchDescriptor<SavedServer>())
            for record in servers where record.addressKey == key || record.baseURL == savedServer?.baseURL.absoluteString {
                record.lastProfileID = nil
            }
            if modelContext.hasChanges {
                _ = modelContext.saveReportingFailure(
                    operation: "forgetRememberedProfile",
                    storeURL: AstridPersistence.storeURL(for: modelContext.container))
            }
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "forgetRememberedProfile.fetch",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
        }
    }

    // MARK: - Boot

    func begin() {
        if let server = readSavedServer() {
            savedServer = server
            enterSignIn()
        } else {
            enterConnection()
        }
        reconcile()
    }

    func readSavedServer() -> SavedServerRef? {
        let servers: [SavedServer]
        do {
            servers = try modelContext.fetch(FetchDescriptor<SavedServer>())
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "readSavedServer",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            return nil
        }
        guard let record = servers.first(where: \.isLastUsed) ?? servers.first,
              let baseURL = URL(string: record.baseURL), ServerAddress(baseURL)?.identityKey == record.addressKey else {
            return nil
        }
        return SavedServerRef(
            baseURL: baseURL,
            serverID: record.serverID,
            rememberedProfileID: record.lastProfileID
        )
    }

    // MARK: - Snapshot

    var currentStage: WebAppStateSnapshot.Stage {
        if let profileModel, case .selected = profileModel.stage { return .home }
        if signInModel?.signedInAccount != nil { return .profilePicker }
        if signInModel != nil { return .signIn }
        return .connection
    }

    func currentSnapshot() -> WebAppStateSnapshot {
        var server: WebAppStateSnapshot.ServerSummary?
        if let savedServer {
            server = WebAppStateSnapshot.ServerSummary(
                baseURL: savedServer.baseURL.absoluteString, serverID: savedServer.serverID)
        }
        var account: WebAppStateSnapshot.AccountSummary?
        if let signed = signInModel?.signedInAccount {
            account = WebAppStateSnapshot.AccountSummary(
                id: signed.id, username: signed.username, isAdministrator: signed.isAdministrator,
                canCurateMetadata: signed.canCurateMetadata)
        }
        var profile: WebAppStateSnapshot.ProfileSummary?
        if let profileModel, case .selected(let selected) = profileModel.stage {
            profile = WebAppStateSnapshot.ProfileSummary(
                id: selected.id,
                name: selected.name,
                hasPIN: selected.hasPIN,
                isChild: selected.isChild,
                isPrimary: selected.isPrimary,
                profilePhotoURL: selected.resolvedProfilePhotoURL(against: profileModel.baseURL)?.absoluteString)
        }
        let defaultLibraryTab = currentDefaultLibraryTab
        let hasSelectedProfile = profile != nil || homeModel != nil
        let collectionsAvailable = hasSelectedProfile
            ? collectionCapabilities.map(\.isAvailable) : nil
        return WebAppStateSnapshot(
            stage: currentStage, server: server, account: account, profile: profile,
            smoothScrolling: WebPreferenceItem.smoothScrollingEnabled(in: localPreferences),
            posterGlow: localPreferences.bool(forKey: WebPreferenceItem.posterGlowKey),
            seasonalDecoration: currentSeasonalDecoration,
            defaultLibraryTab: defaultLibraryTab?.rawValue,
            collectionsAvailable: collectionsAvailable,
            language: currentLanguageTag, interruption: currentInterruption
        )
    }

    func emitSnapshotIfChanged() {
        let snapshot = currentSnapshot()
        if snapshot != lastSnapshot {
            lastSnapshot = snapshot
            emitEvent(WebBridgeEvents.stateChanged, snapshot)
        }
    }

    func emitSignInChanged() {
        guard let signInModel else { return }
        emitEvent(WebBridgeEvents.signInChanged, Self.signInState(signInModel))
    }

    func emitConnectionChanged() {
        guard let connectionModel else { return }
        emitEvent(WebBridgeEvents.connectionChanged, connectionState(connectionModel))
    }

    func emitEvent<T: Encodable>(_ event: String, _ payload: T?) {
        emit?(event, payload.flatMap { try? WebJSON.encode($0) })
    }

    func resumeRememberedIfPossible() {
        guard let profileModel, !didResumeProfile else { return }
        guard case .choosing = profileModel.stage, !profileModel.profiles.isEmpty else { return }
        didResumeProfile = true
        let remembered = savedServer?.rememberedProfileID
        Task { [weak self] in
            guard let self else { return }
            await profileModel.resumeRememberedProfile(remembered)
            self.reconcile()
        }
    }

    /// Brings the coarse stage, the models that own it and the emitted snapshot
    /// in line after any mutation or observed change.
    func reconcile() {
        if let signInModel, signInModel.signedInAccount != nil, profileModel == nil {
            makePicker()
        }
        if let profileModel {
            switch profileModel.stage {
            case .selected(let profile):
                if homeModel == nil || homeModel?.profile.id != profile.id {
                    makeHome(profile)
                }
                if !didResumeProfile {
                    // Nothing further to resume once a profile is chosen.
                    didResumeProfile = true
                }
            case .loading, .choosing:
                if homeModel != nil {
                    homeModel = nil
                    // The profile pages captured the departing profile's scope.
                    clearPageCaches()
                }
                resumeRememberedIfPossible()
            }
        }
        if let signInModel, signInModel.signedInAccount == nil, profileModel != nil {
            profileModel = nil
            homeModel = nil
            didResumeProfile = false
            clearPageCaches()
        }
        emitSnapshotIfChanged()
    }
}
