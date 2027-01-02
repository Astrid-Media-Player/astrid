//
//  WebSessionController+DefaultLibraryTab.swift
//  Astrid
//
//  The client-side "Default library tab" preference: a Mac-local browsing
//  preference scoped to the saved server, signed-in account and acting
//  profile, plus the shared collections-capability read that decides whether
//  Collections is offered.
//

import Foundation

extension WebSessionController {
    // MARK: - Preference scope and value

    /// The scope the default-library-tab preference is stored under for the
    /// current session. Nil until a server, account and profile are selected.
    var libraryTabScope: DefaultLibraryTabScope? {
        guard let savedServer,
              let account = signInModel?.signedInAccount,
              !account.id.isEmpty else { return nil }
        let server = savedServer.serverID ?? savedServer.baseURL.absoluteString
        let profileID: String?
        if let homeModel {
            profileID = homeModel.profile.id
        } else if let profileModel, case .selected(let profile) = profileModel.stage {
            profileID = profile.id
        } else {
            profileID = nil
        }
        guard let profileID, !profileID.isEmpty else { return nil }
        return DefaultLibraryTabScope(server: server, account: account.id, profile: profileID)
    }

    /// The stored default tab for the acting profile (Recommended when unset).
    var currentDefaultLibraryTab: DefaultLibraryTab? {
        guard let scope = libraryTabScope else { return nil }
        return defaultLibraryTabStore.tab(for: scope)
    }

    func saveDefaultLibraryTab(_ tab: DefaultLibraryTab) throws {
        guard let scope = libraryTabScope else {
            throw WebBridgeError.invalidPayload("No profile is selected")
        }
        defaultLibraryTabStore.save(tab, for: scope)
        emitSnapshotIfChanged()
    }

    func resetDefaultLibraryTab() throws {
        guard let scope = libraryTabScope else {
            throw WebBridgeError.invalidPayload("No profile is selected")
        }
        defaultLibraryTabStore.remove(for: scope)
        emitSnapshotIfChanged()
    }

    /// The local Navigation preferences, including the dynamic default library
    /// tab option set (Collections appears only when Silo reports it available).
    func localNavigationItems() -> [WebPreferenceItem] {
        let stored = libraryTabScope.flatMap { defaultLibraryTabStore.storedTab(for: $0) }
        return [
            .defaultLibraryTab(
                stored: stored,
                collectionsAvailable: collectionCapabilities?.isAvailable == true)
        ]
    }

    /// `preferences.set` for a Mac-local preference: the scoped default library
    /// tab or one of the global local switches.
    func handleLocalPreferenceSet(
        key: String,
        fields: [String: WebJSON],
        model: AccountPreferencesModel
    ) async throws -> WebPreferencesState {
        if key == WebPreferenceItem.defaultLibraryTabKey {
            guard fields["allDevices"] == nil, case .string(let raw) = fields["value"],
                  let tab = DefaultLibraryTab(rawValue: raw) else {
                throw WebBridgeError.invalidPayload("Expected a default library tab")
            }
            if tab == .collections {
                let capabilities = await ensureCollectionCapabilitiesForActiveProfile()
                guard capabilities?.isAvailable == true else {
                    throw WebBridgeError.invalidPayload(
                        "Collections are not available for this profile")
                }
            }
            try saveDefaultLibraryTab(tab)
            return preferencesState(model)
        }
        try saveLocalBooleanPreference(key: key, fields: fields)
        return preferencesState(model)
    }

    func saveLocalBooleanPreference(key: String, fields: [String: WebJSON]) throws {
        guard fields["allDevices"] == nil, case .bool(let enabled) = fields["value"] else {
            throw WebBridgeError.invalidPayload("Expected a local boolean")
        }
        localPreferences.set(enabled, forKey: key)
        emitSnapshotIfChanged()
    }

    /// `preferences.reset` for a Mac-local preference.
    func handleLocalPreferenceReset(
        key: String,
        model: AccountPreferencesModel
    ) throws -> WebPreferencesState {
        if key == WebPreferenceItem.defaultLibraryTabKey {
            try resetDefaultLibraryTab()
            return preferencesState(model)
        }
        localPreferences.removeObject(forKey: key)
        emitSnapshotIfChanged()
        return preferencesState(model)
    }

    // MARK: - Collections availability

    /// Reads `getCollectionCapabilities` once for the active profile (or joins
    /// an in-flight read) and updates the shared cache and snapshot. A `404` or
    /// `501` (or a capability state other than `available`) records
    /// unavailable; a transient failure leaves availability unknown so a later
    /// Settings open or Collections tab can try again.
    @discardableResult
    func ensureCollectionCapabilitiesForActiveProfile() async -> CollectionCapabilities? {
        if let cached = collectionCapabilities { return cached }
        guard let home = homeModel, let scope = await home.scope() else { return nil }
        if let task = collectionCapabilitiesTask {
            _ = await task.value
            return collectionCapabilities
        }
        let reader: any CollectionCapabilityReading = collectionCapabilitiesReader ?? HomeClient()
        let task = Task { () -> CollectionCapabilities? in
            do {
                return try await reader.collectionCapabilities(scope)
            } catch let error as SiloAPIError where Self.isUnsupportedCapability(error) {
                return CollectionCapabilities(state: "unsupported", allowed: false)
            } catch {
                return nil
            }
        }
        collectionCapabilitiesTask = task
        let result = await task.value
        if collectionCapabilitiesTask == task { collectionCapabilitiesTask = nil }
        guard let result, homeModel === home else { return nil }
        return applyCollectionCapabilities(result)
    }

    /// Stores a fresh capability document for the active profile and announces
    /// the availability change on the app-state snapshot.
    @discardableResult
    func applyCollectionCapabilities(_ capabilities: CollectionCapabilities) -> CollectionCapabilities {
        let changed = collectionCapabilities != capabilities
        collectionCapabilities = capabilities
        if changed { emitSnapshotIfChanged() }
        return capabilities
    }
}
