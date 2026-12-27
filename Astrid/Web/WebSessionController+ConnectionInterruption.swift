//
//  WebSessionController+ConnectionInterruption.swift
//  Astrid
//
//  Coordinates session availability, manual checks and restoration.
//

import AppKit
import Foundation
import Observation
import SwiftData

/// Session state mirrored in app snapshots and connection events.
@MainActor
@Observable
final class ConnectionInterruptionState {
    var monitor: ConnectionAvailabilityMonitor?
    var isInterrupted = false
    /// Whether the interruption was raised while an active playback session
    /// was preserved through the outage (reported to the frontend).
    var preservedPlayback = false
    /// Whether an interrupted playback stream had to be re-established when
    /// the connection returned (reported to the frontend).
    var playbackReacquired = false
    /// Whether the monitor's health check has been started for the current
    /// session, including restoration of a saved sign-in.
    var isWatchingAvailability = false
    /// App-lifecycle observers (backgrounding pauses automatic reconnection).
    var unavailableObservation: NSObjectProtocol?
    var activeObservation: NSObjectProtocol?

    /// Resets the bookkeeping to its healthy values.
    func clearInterruption() {
        isInterrupted = false
        preservedPlayback = false
        playbackReacquired = false
    }

    func removeLifecycleObservers() {
        let center = NotificationCenter.default
        if let unavailableObservation { center.removeObserver(unavailableObservation) }
        unavailableObservation = nil
        if let activeObservation { center.removeObserver(activeObservation) }
        activeObservation = nil
    }
}

extension WebSessionController: ConnectionAvailabilityDelegate {

    // MARK: - Remembered profile

    /// The server's identity key in the remembered-profile store.
    var rememberedProfileServerKey: String {
        savedServer.map { CredentialKey.forServer(at: $0.baseURL) }
            ?? CredentialKey.forServer(at: Self.fallbackBaseURL)
    }

    /// The remembered profile snapshot for the offline-launch fallback, when
    /// it matches the saved server's remembered profile id.
    func rememberedProfileSnapshot() -> AccountProfile? {
        let snapshot = rememberedProfiles.profile(forServerKey: rememberedProfileServerKey)
        if let rememberedID = savedServer?.rememberedProfileID, snapshot?.id != rememberedID {
            return nil
        }
        return snapshot
    }

    // MARK: - Watch lifecycle

    /// Creates the monitor on first use and
    /// routes its outage/recovery notifications to this controller. The probe
    /// is a live URLSession client, so nothing is built for controllers that
    /// never watch a server (the connection and sign-in screens).
    func prepareConnectionMonitor() {
        guard interruption.monitor == nil else { return }
        let monitor = ConnectionAvailabilityMonitor(probe: SiloConnectionProbe())
        monitor.delegate = self
        interruption.monitor = monitor
    }

    /// Starts watching the session's server for availability. Idempotent for
    /// the same server; a different server stops the old watch and starts over.
    func startWatchingAvailability() {
        guard let baseURL = savedServer?.baseURL ?? homeModel?.baseURL else { return }
        prepareConnectionMonitor()
        observeAppLifecycle()
        observeWake()
        interruption.monitor?.start(baseURL: baseURL)
        interruption.isWatchingAvailability = true
    }

    /// Stops watching and clears the interruption state: used when the
    /// profile/session is leaving (sign-out, profile change, connection
    /// screen). If the banner was up, the frontend is told it is
    /// dismissed — the stage change that follows replaces the interface.
    func stopWatchingAvailability() {
        interruption.monitor?.stop()
        interruption.isWatchingAvailability = false
        interruption.removeLifecycleObservers()
        stopObservingWake()
        let wasInterrupted = interruption.isInterrupted
        interruption.clearInterruption()
        if wasInterrupted {
            emitEvent(
                WebBridgeEvents.connectionRestored,
                WebConnectionRestoredPayload(playbackReacquired: false)
            )
        }
    }

    /// A screen or playback request observed an unreachable server: asked
    /// once, the monitor confirms with a probe before showing the
    /// banner.
    func noteUnreachableFailure(_ error: Error) {
        guard interruption.isWatchingAvailability else { return }
        guard SiloTransportFailure.isUnreachable(error) else { return }
        interruption.monitor?.observeUnreachableFailure()
    }

    // MARK: - Monitor delegate

    // A newly loaded web view may have missed the original interruption event.
    var currentInterruption: WebConnectionInterruptedPayload? {
        guard interruption.isInterrupted else { return nil }
        return WebConnectionInterruptedPayload(
            serverAddress: savedServer?.baseURL.absoluteString ?? homeModel?.baseURL.absoluteString,
            playbackPreserved: interruption.preservedPlayback,
            hasLocalDownloads: hasLocalPlayableDownload()
        )
    }

    /// Whether the acting profile has a playable local download. The manager
    /// owns the live list when it exists; before it is created (an offline
    /// launch) the same persisted rows supply the snapshot.
    func hasLocalPlayableDownload() -> Bool {
        if let downloadsManager {
            guard downloadsManager.isStorageAvailable else { return false }
            return downloadsManager.records.contains { record in
                record.isPlayable && downloadsManager.hasLocalMediaFile(record)
            }
        }
        guard let serverURL = savedServer?.baseURL.absoluteString ?? homeModel?.baseURL.absoluteString else {
            return false
        }
        guard let profileID = pageProfileID
            ?? homeModel?.profile.id
            ?? savedServer?.rememberedProfileID else { return false }
        let descriptor = FetchDescriptor<OfflineDownloadRecord>(
            predicate: #Predicate {
                $0.serverURL == serverURL && $0.profileID == profileID
            })
        let records: [OfflineDownloadRecord]
        do {
            records = try modelContext.fetch(descriptor)
        } catch {
            AstridPersistenceDiagnostics.recordReadFailure(
                error, operation: "hasLocalPlayableDownload.fetch",
                storeURL: AstridPersistence.storeURL(for: modelContext.container))
            return false
        }
        let store = activeDownloadStore()
        return records.contains { record in
            guard record.isPlayable, let fileName = record.mediaFileName else { return false }
            let media = store.mediaURL(
                serverURL: serverURL, profileID: profileID,
                downloadID: record.downloadID, fileName: fileName)
            return FileManager.default.fileExists(atPath: media.path)
        }
    }

    /// Whether the server is currently known to be unreachable: server-only
    /// playback actions are disabled and native requests reject early.
    var isServerUnavailable: Bool {
        interruption.isInterrupted || interruption.monitor?.isUnavailable == true
    }

    /// Availability changes never detach a buffered stream or local player.
    var isPlayerPresentationVisible: Bool {
        playerPresentationAvailable()
    }

    /// Whether a live player is currently both active and presented.
    var isPlayerPresented: Bool {
        playback.mode != .hidden && isPlayerPresentationVisible
    }

    /// Terminates a playback that cannot be presented, so audio never keeps
    /// running behind an inaccessible interface.
    @discardableResult
    func terminateUnpresentedPlayerIfNeeded(failureMessage: String) -> Bool {
        guard playback.mode != .hidden else { return true }
        guard isPlayerPresented else {
            playback.stop()
            emitPlaybackFailure(failureMessage)
            return false
        }
        return true
    }

    func monitorDidLoseConnection(_ monitor: ConnectionAvailabilityMonitor, reason: ConnectionLossReason) {
        guard interruption.isWatchingAvailability, !interruption.isInterrupted else { return }
        // A repeated loss after a restoration replaces the interruption
        // bookkeeping; it never stacks a second banner or snapshot.
        interruption.isInterrupted = true
        interruption.preservedPlayback = playbackPreservedThroughOutage
        // Pause the events socket's reconnect loop while the server is known
        // unreachable; restoration starts it again with the rest of the session.
        realtimeEvents?.reset()
        playback.session?.connectionLost()
        playback.channel?.connectionLost()
        emitSnapshotIfChanged()
        emitEvent(WebBridgeEvents.connectionInterrupted, currentInterruption)
    }

    func monitorDidRestoreConnection(_ monitor: ConnectionAvailabilityMonitor) {
        guard interruption.isWatchingAvailability, interruption.isInterrupted else { return }
        let reacquired = playback.session?.playbackReacquired ?? false
        interruption.playbackReacquired = reacquired
        interruption.isInterrupted = false
        interruption.preservedPlayback = false
        emitSnapshotIfChanged()
        catalogDidChange(.everything)
        scheduleSeriesRefresh()
        // The frontend dismisses the banner and reconciles the
        // listings. The interface underneath (route, history, scroll, open
        // overlays) was never unmounted, so it resumes exactly where it was.
        emitEvent(
            WebBridgeEvents.connectionRestored,
            WebConnectionRestoredPayload(playbackReacquired: reacquired)
        )
        // Playback: the server is confirmed back. A stream that was lost is
        // re-acquired at the last confirmed position (never from the start),
        // a reconnect cycle still waiting retries at once, and a preserved
        // stream (still playing or paused) is left untouched.
        playback.session?.connectionRestored()
        playback.channel?.connectionRestored()
        liveTVMayHaveMoved()
        // A remembered profile entered while the server was down has a
        // placeholder list; read the server's own list now so switching
        // profile offers the household's profiles again.
        if homeModel != nil {
            Task { [weak self, weak model = profileModel] in
                guard let model else { return }
                await model.refreshProfilesInBackground()
                guard let self, self.profileModel === model else { return }
                if case .selected(let current) = model.stage { self.homeModel?.updateProfile(current) }
                self.reconcile()
            }
        }
        // The language preference may have changed on the server while the
        // connection was out: re-read it now that Silo answers again.
        Task { [weak self] in await self?.refreshAppLanguage() }
        startRealtimeEventsIfNeeded()
        downloadsManager?.flushOfflineProgress()
        refreshDownloadCapability()
    }

    /// A page load failed in the way "the server did not answer" does: the
    /// monitor confirms with one probe before the banner appears.
    /// A refused answer (signed out, no access, unreadable) is not a
    /// connectivity loss and is ignored here.
    func notePageFailure(_ failure: LoadFailure) {
        guard case .unreachable = failure.kind else { return }
        guard interruption.isWatchingAvailability, !interruption.isInterrupted else { return }
        interruption.monitor?.observeUnreachableFailure()
    }

    /// Whether an active player session is being carried through the outage:
    /// a session exists in any state other than ended, or its stream was lost
    /// and the session holds the last confirmed position, media identity and
    /// pause state for re-acquisition after restoration. Playback that already
    /// finished or failed for another reason is not preserved.
    var playbackPreservedThroughOutage: Bool {
        guard let model = playbackModel else { return false }
        switch model.stage {
        case .ended:
            return false
        case .failed:
            return playback.session?.playbackReacquired == true
        default:
            return true
        }
    }

    /// The current playback snapshot, when a player session exists.
    var playbackModel: WebPlaybackStateSnapshot? {
        guard let model = playback.model else { return nil }
        return WebPlaybackStateSnapshot(model: model, mode: playback.mode)
    }

    // MARK: - Manual retry

    /// Manual checks join the monitor's automatic recovery attempt.
    func handleConnectionRetry(_ payload: [String: WebJSON]?) async throws -> WebConnectionRetryResult {
        _ = try Self.requireObject(payload, allowed: [])
        guard interruption.isInterrupted, let monitor = interruption.monitor else {
            // A retry with no interruption showing (already restored, or a
            // duplicate arriving just after a restore) answers the current
            // state without starting a new attempt.
            return WebConnectionRetryResult(connected: true)
        }
        let connected = await monitor.retryNow()
        return WebConnectionRetryResult(connected: connected && !monitor.isUnavailable)
    }

    // MARK: - App lifecycle

    /// Backgrounding pauses automatic health checks and reconnection;
    /// foregrounding resumes them and checks immediately, so a server that
    /// came back while Astrid was away is noticed at once instead of after a
    /// backoff step.
    func observeAppLifecycle() {
        guard interruption.unavailableObservation == nil, interruption.activeObservation == nil else { return }
        let center = NotificationCenter.default
        interruption.unavailableObservation = center.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.interruption.monitor?.setAppActive(false)
            }
        }
        interruption.activeObservation = center.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.interruption.monitor?.setAppActive(true)
                self?.reconcileUnwatchedCatalog()
                self?.refreshLiveTVCapability()
            }
        }
    }
}
