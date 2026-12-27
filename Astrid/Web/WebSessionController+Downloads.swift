//
//  WebSessionController+Downloads.swift
//  Astrid
//
//  The session's download capability on the bridge. The controller owns the
//  model's lifetime and decides when it is read again; `DownloadPolicy` decides
//  what the answer means.
//
//  Re-read when a profile's Home opens, Astrid returns to the foreground, the
//  connection is restored, the realtime events socket (re)connects (Silo closes
//  it when the account's access changes) and the Downloads page opens.
//

import Foundation
import SwiftData

extension WebSessionController {

    /// The capability model for the acting profile, made on first use and
    /// retired with the page caches.
    func makeDownloadsModelIfNeeded() -> DownloadCapabilityModel? {
        if let downloadsModel { return downloadsModel }
        guard let home = homeModel else { return nil }
        let model = DownloadCapabilityModel(
            reader: downloadsCapabilityReader ?? HomeClient(),
            scope: { [home] in await home.scope() },
            originalResolutionCeiling: {
                DownloadPolicy.resolutionHeight(home.profile.maxPlaybackQuality)
            }
        )
        model.onChange = { [weak self] state in
            self?.emitEvent(WebBridgeEvents.downloadsCapabilityChanged, WebDownloadsCapabilityState(state))
        }
        downloadsModel = model
        return model
    }

    /// The local download library for the acting profile, made on first use
    /// and retired with the page caches.
    func makeDownloadsManagerIfNeeded() -> DownloadManager? {
        if let downloadsManager { return downloadsManager }
        guard let home = homeModel else { return nil }
        let capabilityModel = makeDownloadsModelIfNeeded()
        // The download library owns its own context: saves, rollbacks and
        // stale-row refreshes there can never affect session preferences or
        // saved-server mutations held in the controller's context.
        let downloadContext = AstridPersistence.makeContext(for: modelContext.container)
        let manager = DownloadManager(
            serverURL: home.baseURL.absoluteString,
            profileID: home.profile.id,
            modelContext: downloadContext,
            scope: { [home] in await home.scope() },
            capability: { [weak capabilityModel] in await capabilityModel?.policyRefreshing() ?? nil },
            service: downloadsService ?? HomeClient(),
            fileTransfer: downloadsFileTransfer ?? DownloadFileClient(),
            store: activeDownloadStore(),
            availableDiskBytesProvider: downloadsAvailableDiskBytes,
            episodeFactsResolver: { [weak self] episodeID, seriesID in
                guard let self else { return nil }
                return await self.downloadEpisodeFacts(
                    episodeID: episodeID, seriesID: seriesID)
            },
            isMovingStorage: isMovingDownloads,
            previousServerURLs: ServerAddressHistory(defaults: localPreferences)
                .previousAddresses(of: home.baseURL.absoluteString))
        manager.serverAvailable = { [weak self] in !(self?.isServerUnavailable ?? false) }
        manager.onChange = { [weak self] in self?.emitDownloadsLibraryChanged() }
        manager.onQualityOutcome = { [weak self] outcome in
            self?.emitEvent(WebBridgeEvents.downloadsQualityOutcome, outcome)
        }
        manager.onSettled = { [weak self] in self?.noteDownloadsSettled($0) }
        downloadsManager = manager
        applyNetworkLimit()
        startObservingDownloadLifecycle()
        return manager
    }

    /// Reads the capability again in the background; a change reaches the
    /// frontend as an event.
    func refreshDownloadCapability() {
        guard let model = makeDownloadsModelIfNeeded() else { return }
        let manager = makeDownloadsManagerIfNeeded()
        // An offline launch still needs the local library, but no capability
        // read or registry sync may run while the server is known unreachable.
        guard !isServerUnavailable else {
            manager?.reloadLocal()
            manager?.notify()
            return
        }
        Task { [weak self] in
            await model.refresh()
            self?.downloadsManager?.refreshAll()
        }
    }

    /// Forwards the manager's latest library state to the frontend.
    func emitDownloadsLibraryChanged() {
        guard let downloadsManager else { return }
        downloadDockPercent = downloadsManager.activeDockPercent()
        emitEvent(
            WebBridgeEvents.downloadsLibraryChanged,
            downloadsLibraryState(downloadsManager))
    }

    /// The server, account or profile is changing: nothing it was told about
    /// downloads applies to the next one.
    func retireDownloadsModel() {
        stopObservingDownloadLifecycle()
        clearPendingDownloadDirectory()
        downloadsManager?.retire()
        downloadsManager = nil
        downloadsModel?.retire()
        downloadsModel = nil
        downloadDockPercent = nil
    }

    /// `downloads.capability`: a fresh answer for the Downloads page.
    func handleDownloadsCapability(_ payload: [String: WebJSON]?) async throws -> WebDownloadsCapabilityState {
        _ = try Self.requireObject(payload, allowed: [])
        guard let model = makeDownloadsModelIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        return WebDownloadsCapabilityState(await model.refresh())
    }

    /// `downloads.eligibility`: whether a loaded title, or one of its episodes
    /// or seasons, can be offered for download. The frontend names the item;
    /// every fact about it comes from the native page model.
    func handleDownloadsEligibility(_ payload: [String: WebJSON]?) async throws -> WebDownloadEligibility {
        let fields = try Self.requireObject(payload, allowed: ["itemID", "episodeID", "seasonNumber"])
        let itemID = try Self.stringField(fields, "itemID")
        let episodeID = fields["episodeID"] == nil ? nil : try Self.stringField(fields, "episodeID")
        let seasonNumber = fields["seasonNumber"] == nil ? nil : try Self.intField(fields, "seasonNumber")
        guard episodeID == nil || seasonNumber == nil else {
            throw WebBridgeError.invalidPayload("Name an episode or a season, not both")
        }
        guard let title = titleModels[itemID] else {
            throw WebBridgeError.invalidPayload("title not loaded")
        }
        guard let model = makeDownloadsModelIfNeeded() else {
            throw WebBridgeError(.internalError, "not on the home screen")
        }
        let eligibility: DownloadEligibility
        switch title.downloadSubject(episodeID: episodeID, seasonNumber: seasonNumber) {
        case .success(let subject): eligibility = await model.eligibility(for: subject)
        case .failure(let error): eligibility = .refused(error.refusal)
        }
        let policy = await model.currentPolicy()
        return WebDownloadEligibility(
            itemID: itemID, episodeID: episodeID, seasonNumber: seasonNumber,
            // The session can end while the capability is read.
            eligibility: downloadsModel === model ? eligibility : .refused(.unknown),
            canDownload: downloadsModel === model && policy?.canTransfer == true,
            canDownloadSeasons: downloadsModel === model && policy?.canBatch == true,
            canMonitorSeries: downloadsModel === model && policy?.canMonitorSeries == true,
            monitoringModes: downloadsModel === model ? policy?.capability.monitoringModes ?? [] : [],
            availableQualities: downloadsModel === model ? policy?.qualities ?? [] : []
        )
    }

    /// `404 not_found` or `501 capability_unsupported` on a capability
    /// document itself: this server does not know the feature.
    static func isUnsupportedCapability(_ error: SiloAPIError) -> Bool {
        guard case .problem(let problem) = error else { return false }
        return problem.status == 404 || problem.status == 501
    }
}
