//
//  WebSessionController+Mac.swift
//  Astrid
//
//  What this Mac adds to the session: servers found on the network, how
//  downloads behave here, and the display settings the interface follows.
//

import AppKit
import Foundation
import Network

/// The session's Mac-only state.
@MainActor
final class MacFeatures {
    var discovery = ServerDiscovery()
    var alerts: any DownloadAlertPosting = SystemDownloadAlerts()
    /// Whether the viewer is looking at Astrid, and so needs no alert.
    var isAppActive: @MainActor () -> Bool = { NSApp.isActive }
    var reducesTransparency: @MainActor () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }
    /// The network is a personal hotspot or in Low Data Mode.
    var isNetworkLimited = false
    var displayOptionsObserver: NSObjectProtocol?

    static let alertsKey = "astrid.downloadAlerts"
    static let limitedNetworksKey = "astrid.downloadsOnLimitedNetworks"
}

extension WebSessionController {
    func handleMacCommand(_ command: String, _ payload: [String: WebJSON]?) async throws -> WebJSON? {
        switch command {
        case WebBridgeCommands.macDiscoverServers:
            let fields = try Self.requireObject(payload, allowed: ["active"])
            return try WebJSON.encode(discoverServers(try Self.boolField(fields, "active")))
        case WebBridgeCommands.macGetDownloadOptions:
            _ = try Self.validateObject(payload, allowed: [])
            return try WebJSON.encode(downloadOptions())
        case WebBridgeCommands.macSetDownloadOptions:
            let fields = try Self.requireObject(payload, allowed: ["sendsAlerts", "usesLimitedNetworks"])
            return try await WebJSON.encode(setDownloadOptions(fields))
        case WebBridgeCommands.macSetCanGoBack:
            let fields = try Self.requireObject(payload, allowed: ["canGoBack"])
            canGoBack = try Self.boolField(fields, "canGoBack")
            return nil
        default:
            throw WebBridgeError(.unknownCommand, "unknown command \"\(command)\"")
        }
    }

    // MARK: - Servers on the network

    private func discoverServers(_ active: Bool) -> WebDiscoveredServers {
        guard active else {
            mac.discovery.stop()
            return discoveredServers
        }
        mac.discovery.onChange = { [weak self] in
            guard let self else { return }
            emitEvent(WebBridgeEvents.macServersFound, discoveredServers)
        }
        mac.discovery.start()
        return discoveredServers
    }

    private var discoveredServers: WebDiscoveredServers {
        WebDiscoveredServers(mac.discovery.servers, isDenied: mac.discovery.isDenied)
    }

    // MARK: - Downloads

    func downloadOptions(alertsDenied: Bool = false) -> WebDownloadOptions {
        WebDownloadOptions(
            sendsAlerts: localPreferences.bool(forKey: MacFeatures.alertsKey),
            usesLimitedNetworks: localPreferences.bool(forKey: MacFeatures.limitedNetworksKey),
            alertsDenied: alertsDenied)
    }

    private func setDownloadOptions(_ fields: [String: WebJSON]) async throws -> WebDownloadOptions {
        if fields["usesLimitedNetworks"] != nil {
            localPreferences.set(
                try Self.boolField(fields, "usesLimitedNetworks"), forKey: MacFeatures.limitedNetworksKey)
            applyNetworkLimit()
        }
        guard fields["sendsAlerts"] != nil else { return downloadOptions() }
        var sendsAlerts = try Self.boolField(fields, "sendsAlerts")
        var isDenied = false
        // Asked only when the viewer turns alerts on, never at launch.
        if sendsAlerts, await !mac.alerts.requestPermission() {
            sendsAlerts = false
            isDenied = true
        }
        localPreferences.set(sendsAlerts, forKey: MacFeatures.alertsKey)
        return downloadOptions(alertsDenied: isDenied)
    }

    func noteDownloadNetwork(isLimited: Bool) {
        mac.isNetworkLimited = isLimited
        applyNetworkLimit()
    }

    /// Transfers wait on a hotspot or in Low Data Mode unless the viewer said
    /// otherwise.
    func applyNetworkLimit() {
        downloadsManager?.setHeldForNetwork(
            mac.isNetworkLimited && !localPreferences.bool(forKey: MacFeatures.limitedNetworksKey))
    }

    func noteDownloadsSettled(_ outcomes: DownloadOutcomes) {
        guard localPreferences.bool(forKey: MacFeatures.alertsKey), !mac.isAppActive(),
              let alert = DownloadAlert(outcomes) else { return }
        mac.alerts.post(alert)
    }

    // MARK: - Display settings

    func observeDisplayOptions() {
        guard mac.displayOptionsObserver == nil else { return }
        mac.displayOptionsObserver = workspaceNotifications.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.emitSnapshotIfChanged() }
        }
    }

    func stopMacFeatures() {
        mac.discovery.stop()
        if let observer = mac.displayOptionsObserver { workspaceNotifications.removeObserver(observer) }
        mac.displayOptionsObserver = nil
    }
}
