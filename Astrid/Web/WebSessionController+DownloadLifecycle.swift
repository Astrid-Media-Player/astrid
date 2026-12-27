//
//  WebSessionController+DownloadLifecycle.swift
//  Astrid
//
//  Sleep/wake, network-path changes and termination hooks for downloads.
//  These complement the app-activation hooks that already re-read the
//  capability and keep connection recovery running.
//

import AppKit
import Foundation
import Network

extension WebSessionController {
    /// Installs sleep, wake and volume observers and a network path monitor
    /// once per downloads-manager lifetime. `retireDownloadsModel` removes them.
    /// macOS posts the workspace events on `NSWorkspace`'s own centre only,
    /// never on the default one.
    func startObservingDownloadLifecycle() {
        guard downloadLifecycleObservers.isEmpty else { return }
        let center = workspaceNotifications
        let sleepObserver = center.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleDownloadWillSleep()
            }
        }
        let wakeObserver = center.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleDownloadDidWake()
            }
        }
        let mountObserver = center.addObserver(
            forName: NSWorkspace.didMountNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleDownloadVolumeChange()
            }
        }
        let unmountObserver = center.addObserver(
            forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleDownloadVolumeChange()
            }
        }
        downloadLifecycleObservers = [sleepObserver, wakeObserver, mountObserver, unmountObserver]
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            let isLimited = path.isExpensive || path.isConstrained
            Task { @MainActor [weak self] in
                self?.noteDownloadNetwork(isLimited: isLimited)
                self?.handleDownloadNetworkChange(satisfied: satisfied)
            }
        }
        downloadsPathMonitor = monitor
        monitor.start(queue: DispatchQueue(label: "astrid.downloads.network"))
    }

    func stopObservingDownloadLifecycle() {
        for observer in downloadLifecycleObservers {
            workspaceNotifications.removeObserver(observer)
        }
        downloadLifecycleObservers.removeAll()
        downloadsPathMonitor?.cancel()
        downloadsPathMonitor = nil
        downloadsPathSatisfied = true
    }

    func handleDownloadWillSleep() {
        downloadsManager?.prepareForSleep()
    }

    func handleDownloadDidWake() {
        guard downloadsManager != nil else { return }
        handleDownloadVolumeChange()
        downloadsManager?.handleWake()
        interruption.monitor?.setAppActive(true)
        if downloadsModel != nil {
            refreshDownloadCapability()
        }
    }

    /// Called from the network path monitor. Only the transition from an
    /// unsatisfied path to satisfied triggers work, so normal path updates do
    /// not re-sync or restart transfers; initial .satisfied delivery is ignored.
    func handleDownloadNetworkChange(satisfied: Bool) {
        let wasSatisfied = downloadsPathSatisfied
        downloadsPathSatisfied = satisfied
        guard satisfied, !wasSatisfied, downloadsManager != nil else { return }
        downloadsManager?.refreshAll()
        interruption.monitor?.setAppActive(true)
    }

    func prepareForTermination() {
        downloadsManager?.prepareForTermination()
    }
}
