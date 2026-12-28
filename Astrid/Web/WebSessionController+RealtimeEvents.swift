//
//  WebSessionController+RealtimeEvents.swift
//  Astrid
//
//  The session-level realtime events connection (Silo's events socket). It is
//  started as soon as a profile's Home is active — independently of any scan,
//  refresh or other Astrid action — and carries:
//
//  * the `catalog` channel (every authenticated profile), whose
//    `catalog.item.changed` events are forwarded to the frontend as
//    `catalog.itemChanged` so per-item loading state follows Silo wherever
//    the scan or metadata change originated, and whose every event marks the
//    pages it affects (WebSessionController+CatalogSync.swift);
//  * the admin-only `scans` channel, whose events feed the library-management
//    model's scan state (sidebar indicator);
//  * the `user_settings` channel, which names a changed setting so an open
//    player can follow the profile's skip intervals.
//
//  The catalog channel has no snapshot, so a reconnect after a gap counts as a
//  change to everything: the listings are Silo's documented current state. A
//  connection replaced before its lifetime ran out leaves no gap.
//

import Foundation

extension WebSessionController {

    /// Starts the session events connection for the active profile if it is
    /// not running yet. Called when a profile's Home is made active (in
    /// `makeHome`) and after the page caches are cleared (profile switch).
    func startRealtimeEventsIfNeeded() {
        guard homeModel != nil, !isServerUnavailable else { return }
        if realtimeEvents == nil {
            let model = RealtimeEventsModel(scope: { [weak self] in
                guard let home = self?.homeModel else { return nil }
                return await home.scope()
            })
            model.client = realtimeClient ?? WebSocketScanRealtimeClient()
            model.onAdminChanged = { [weak self] in self?.adminEvents.apply($0) }
            model.onConnected = { [weak self] missedEvents in
                self?.adminEvents.connectionDidStart()
                self?.scheduleSeriesRefresh()
                // Silo closes the socket when the account's access changes, so
                // a reconnect may follow a changed download permission.
                self?.refreshDownloadCapability()
                self?.refreshLiveTVCapability()
                if missedEvents {
                    self?.catalogSync.hasUnseenProgress = false
                    self?.catalogDidChange(.everything)
                    self?.refreshOpenPlayerSkipIntervals()
                    self?.refreshAccess()
                }
            }
            model.onRenewed = { [weak self] in self?.realtimeEventsDidRenew() }
            model.onUnavailable = { [weak self] in self?.startCatalogFallback() }
            model.onCatalogItemChanged = { [weak self] change in
                self?.scheduleSeriesRefresh()
                self?.catalogDidChange(CatalogChange(change))
                self?.emitEvent(WebBridgeEvents.catalogItemChanged, WebCatalogItemChangedPayload(change))
            }
            model.onCatalogChanged = { [weak self] change in
                self?.scheduleSeriesRefresh()
                self?.catalogDidChange(change)
            }
            model.onUserStateChanged = { [weak self] change in
                self?.handleUserStateChanged(change)
            }
            model.onUserSettingsChanged = { [weak self] in self?.handleUserSettingsChanged($0) }
            model.onDownloadEvent = { [weak self] _ in
                self?.downloadsManager?.handleRealtimeDownloadEvent()
            }
            model.onTVEvent = { [weak self] in self?.handleTVEvent($0) }
            model.onScanSnapshot = { [weak self] runs in
                self?.libraryAdminModel?.applyRealtimeScanSnapshot(runs)
            }
            model.onScanEvent = { [weak self] run in
                self?.libraryAdminModel?.applyRealtimeScanEvent(run)
            }
            realtimeEvents = model
        }
        realtimeEvents?.start()
    }

    /// No event was missed, so only what Silo sends no event for is read again:
    /// changed permissions, and progress made on another client.
    private func realtimeEventsDidRenew() {
        refreshDownloadCapability()
        refreshLiveTVCapability()
        refreshAccess()
        refreshUnseenProgress()
    }

    /// Reads the account and the household again, so the actions offered
    /// follow a permission or profile change made elsewhere. Silo still
    /// decides every request.
    func refreshAccess() {
        guard homeModel != nil else { return }
        Task { [weak self, weak signIn = signInModel, weak model = profileModel] in
            await signIn?.coordinator?.refreshAccount()
            guard let model else { return }
            await model.refreshProfilesInBackground()
            guard let self, self.profileModel === model else { return }
            if case .selected(let current) = model.stage { self.homeModel?.updateProfile(current) }
            self.reconcile()
        }
    }

    /// Stops the session events connection (profile change, sign-out).
    func stopRealtimeEvents() {
        realtimeEvents?.reset()
        realtimeEvents = nil
        adminEvents.reset()
    }
}
